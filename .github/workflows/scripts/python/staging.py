#!/usr/bin/env python3
"""Stages pull requests that are labeled for testing and keeps a status comment
on each of them.

Pull requests with the label of a staging branch are squash merged on top of
`develop`, in order of pull request number. Pull requests that share commits
with another labeled pull request, for example because one was merged into the
other to resolve a conflict between them, are merged with a merge commit
instead so that the shared history lets the resolution apply. Pull requests
that do not merge cleanly are left out.

Only approved commits are staged. Adding the label approves the commit that the
pull request is at in that moment. Later commits of authors without write
access are approved by ticking the checkbox in the status comment.

The status comment of each pull request shows three things:

- the deployment: what is live, or why the last deployment failed
- the queue: when the next deployment is due and which commit it includes, which
  is the staged one from the stage run until the deployment
- the actionable items: approvals and merge conflicts, with a checkmark when
  there is nothing to do

All state lives in hidden metadata of the status comment. After the label is
removed or the pull request is merged, the comment shows the periods that each
commit was deployed.

Usage (the configuration is read from ../staging-labels.json):

    staging.py stage  <staging branch> [--push]
        Merge the labeled pull requests on top of the current commit, move HEAD
        to the result and optionally force push it to the staging branch.
    staging.py check  <staging branch>
        Merge in memory only and refresh the status comments.
    staging.py record <staging branch>
        Record what the triggering event changed: a label that was added or
        removed, a push, a pull request that was closed or retargeted, or a
        ticked approval checkbox.
    staging.py deploy <staging branch> --result success|tests|failed
                      [--staging SHA] [--deployed SHA] [--previous SHA] [--manual-by LOGIN]
        Record the outcome of a deployment, then check.
    staging.py labels
        Create the configured labels that do not exist yet.
    staging.py matrix
        Print the configuration of the staging branches that the triggering
        event concerns, as JSON for a workflow matrix.

Requires git 2.38 or later, a full clone that has `origin/develop` and `gh`
authenticated through GH_TOKEN. Comments are only written when running in
GitHub Actions, locally they are printed instead. When single pull requests could
not be updated, the others are and the command exits with an error.
"""

import argparse
import contextlib
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import traceback
from datetime import datetime, timedelta, timezone
from functools import partial
from pathlib import Path
from urllib.parse import quote

CONFIG_PATH = Path(__file__).resolve().parents[1] / "staging-labels.json"
SNIPPET_VERIFY = Path(__file__).resolve().parents[1] / "bash" / "changelog-verify.sh"
SNIPPET_GUIDE = "https://faforever.github.io/fa/development/changelog#format-of-a-snippet"
WORKFLOWS_PATH = Path(__file__).resolve().parents[2]
CRON_RE = re.compile(r"""^\s*-\s*cron:\s*["']?([^"'\n#]+)""", re.M)
BOT = os.environ.get("STAGING_BOT", "github-actions[bot]")
REPO = os.environ.get("GITHUB_REPOSITORY", "FAForever/fa")
REPO_URL = f"{os.environ.get('GITHUB_SERVER_URL', 'https://github.com')}/{REPO}"
# Increases with each run and stays the same when a run is started again
RUN_ID = int(os.environ.get("GITHUB_RUN_ID", "0"))
RUN_URL = f"{REPO_URL}/actions/runs/{RUN_ID}"
LIVE = os.environ.get("GITHUB_ACTIONS") == "true"

MAX_CONFLICT_LINES = 30
MAX_LINE_LENGTH = 160
# Files and complaints listed in a comment, GitHub refuses comments above 65536 characters
MAX_LISTED = 20
# Seconds to wait before confirming that a status write was not overwritten by
# a parallel run, which reads and writes the comment within a fraction of that
CONFIRM_DELAY = float(os.environ.get("STAGING_CONFIRM_DELAY", "10"))
# Seconds to wait before each new attempt of a request that failed on the side of GitHub
RETRY_DELAYS = (2, 10)
# Number of write tokens kept in a status comment
REVISIONS_KEPT = 20

DATA_RE = re.compile(r"<!-- staging-data: (\{.*?\}) -->", re.S)
STAGED_RE = re.compile(r"^Staged from \S+/pull/(\d+) at ([0-9a-f]{40})$", re.M)
CHECKED_RE = re.compile(r"^- \[[xX]\] Approve \[`[0-9a-f]+`\]\(\S+/pull/\d+/commits/([0-9a-f]{40})\)", re.M)
REVERT_RE = re.compile(r"^This reverts commit ([0-9a-f]{40})\b", re.M)
CONFLICT_INFO_RE = re.compile(r"^(\d{6}) ([0-9a-f]{40}) ([123])\t(.*)$")
ANNOTATION_RE = re.compile(r"^::(?:error|warning|notice)[^:]*::")

LEFT_OUT_REASONS = {
    "conflict": "merge conflict",
    "unapproved": "no approved commit",
    "missing": "the approved commit no longer exists",
    "snippet": "invalid changelog snippet",
    "error": "GitHub did not answer while it was checked",
    "unmergeable": "git can not merge it",
    "taken out": "it was taken out of the staging branch by hand",
}

#region Time


def parse_time(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def iso(t):
    return t.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


_now = None


def now():
    """The time of this run, fixed so that all comments agree"""
    global _now
    if _now is None:
        override = os.environ.get("STAGING_NOW")
        _now = parse_time(override) if override else datetime.now(timezone.utc).replace(microsecond=0)
    return _now


def next_cron(expr, after):
    """The next time after `after` that matches a cron expression of the form
    `minute hour day-of-month month day-of-week` with numbers or `*`"""
    minute, hour, dom, month, dow = expr.split()
    day = after.date()
    for _ in range(400):
        if ((dom == "*" or int(dom) == day.day)
                and (month == "*" or int(month) == day.month)
                and (dow == "*" or int(dow) % 7 == day.isoweekday() % 7)):
            t = datetime(day.year, day.month, day.day, int(hour), int(minute), tzinfo=timezone.utc)
            if t > after:
                return t
        day += timedelta(days=1)
    raise ValueError(f"No time matches {expr}")


def run_id(result):
    """The run that wrote a result into the metadata, some have it as a link"""
    run = (result or {}).get("run")
    return None if run is None else int(str(run).rsplit("/", 1)[-1])


def due(gh, cfg, kind, data):
    """When the next scheduled run of the `stage` or `deploy` workflow is due.
    GitHub starts scheduled runs up to many hours late, each workflow on its
    own, so a time that has passed is still due until its run has finished, or
    until the metadata of the status comment has its result"""
    cron = cfg[f"{kind}_cron"]
    results = {"stage": ["staged"], "deploy": ["deployed", "left_out", "failed"]}
    runs = {k: gh.last_scheduled_run(cfg[f"{k}_workflow"], {run_id(data.get(field)) for field in fields})
            for k, fields in results.items()}
    # With only one of the two, their order would be wrong
    t = next_cron(cron, parse_time(runs[kind]) if all(runs.values()) else now())
    # A run that never started is given up once the next one is due
    while next_cron(cron, t) <= now():
        t = next_cron(cron, t)
    return t


def static_time(t):
    t = parse_time(t) if isinstance(t, str) else t
    return f"{t:%a} {t.day} {t:%b %Y %H:%M} UTC"


def relative_time(t):
    """Rendered by GitHub as for example 'in 6 days' or '2 hours ago', with the
    full time on hover. GitHub only keeps the datetime attribute"""
    t = parse_time(t) if isinstance(t, str) else t
    return f'<relative-time datetime="{iso(t)}">{t:%a} {t.day} {t:%b %H:%M} UTC</relative-time>'


def plural(count, word):
    return f"{count} {word}{'' if count == 1 else 's'}"


def duration(seconds):
    days = int(seconds // 86400)
    if seconds < 3600:
        return plural(max(1, int(seconds // 60)), "minute")
    if days == 0:
        return plural(int(seconds // 3600), "hour")
    weeks, days = divmod(days, 7)
    parts = ([plural(weeks, "week")] if weeks else []) + ([plural(days, "day")] if days else [])
    return " and ".join(parts)


#endregion

#region Failures

# What went wrong for single pull requests, main() ends the job as failed
failures = []


@contextlib.contextmanager
def guarded(pr):
    """Reports an error in the update of one pull request without stopping the
    updates of the ones after it"""
    try:
        yield
    except Exception as error:
        traceback.print_exc()
        message = f"{type(error).__name__}: {error}"
        failures.append(f"#{pr}: {message}")
        text = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        print(f"::error title=The status of #{pr} could not be updated::{text}")


#endregion

#region Git and GitHub


def git(*args, ok=(0,), stdin=None):
    result = subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8",
                            errors="replace", input=stdin)
    if result.returncode not in ok:
        raise RuntimeError(f"git {' '.join(args)} failed ({result.returncode}): {result.stderr.strip()}")
    return result


def git_out(*args):
    return git(*args).stdout.strip()


def commit_available(sha):
    if git("cat-file", "-e", f"{sha}^{{commit}}", ok=(0, 1, 128)).returncode == 0:
        return True
    return git("fetch", "--quiet", "origin", sha, ok=(0, 1, 128)).returncode == 0


def count_commits(old, new):
    return int(git_out("rev-list", "--count", f"{old}..{new}"))


def is_ancestor(old, new):
    return git("merge-base", "--is-ancestor", old, new, ok=(0, 1)).returncode == 0


def share_commits(a, b, base):
    """Whether two commits share commits that are not in `base`. After merges
    in both directions there are several merge bases, one of them can be on
    `base` while another is not"""
    bases = git("merge-base", "--all", a, b, ok=(0, 1)).stdout.split()
    return any(not is_ancestor(shared, base) for shared in bases)


def git_request(*args):
    """The output of a git command that asks the remote, which can fail"""
    for delay in (*RETRY_DELAYS, None):
        try:
            return git_out(*args)
        except RuntimeError:
            if delay is None:
                raise
            time.sleep(delay)


def pull_heads():
    """{commit: pull requests} of the latest commit of every pull request, also
    of closed ones"""
    heads = {}
    for line in git_request("ls-remote", "origin", "refs/pull/*/head").splitlines():
        sha, ref = line.split("\t")
        heads.setdefault(sha, []).append(int(ref.split("/")[2]))
    return heads


class GitHub:
    """Thin wrapper around `gh` so that tests can replace it"""

    def __init__(self):
        self._access = {}
        self._scheduled = {}

    def _run(self, args, body=None):
        for delay in (*RETRY_DELAYS, None):
            result = subprocess.run(["gh", *args], capture_output=True, text=True, encoding="utf-8",
                                    input=json.dumps(body) if body is not None else None)
            if result.returncode == 0:
                return json.loads(result.stdout) if result.stdout.strip() else None
            # Another attempt does not change a refusal (4xx), a POST that failed
            # may still have created something, and a PATCH has the text of a
            # comment that may have changed since, see Status.save
            if delay is None or "POST" in args or "PATCH" in args or re.search(r"HTTP 4\d\d", result.stderr):
                raise RuntimeError(f"gh {' '.join(args)} failed: {result.stderr.strip()}")
            time.sleep(delay)

    def api(self, path, method="GET", body=None):
        args = ["api", "-X", method, path] + (["--input", "-"] if body is not None else [])
        return self._run(args, body)

    def list_prs(self, label):
        # All pages, so that no labeled pull request is silently left out
        pages = self._run(["api", "--paginate", "--slurp", f"repos/{REPO}/pulls?state=open&base=develop&per_page=100"])
        prs = [p for page in pages for p in page if label in [lbl["name"] for lbl in p["labels"]]]
        return sorted(({"number": p["number"], "author": p["user"]["login"], "title": p["title"],
                        "head": p["head"]["sha"]} for p in prs), key=lambda p: p["number"])

    def comments(self, pr):
        pages = self._run(["api", "--paginate", "--slurp", f"repos/{REPO}/issues/{pr}/comments"])
        return [comment for page in pages for comment in page]

    def recent_comments(self, since):
        """The comments on all pull requests and issues that changed since a time"""
        pages = self._run(["api", "--paginate", "--slurp", f"repos/{REPO}/issues/comments?since={since}&per_page=100"])
        return [{**comment, "pr": int(comment["issue_url"].rsplit("/", 1)[1])} for page in pages for comment in page]

    def get_comment(self, comment_id):
        """The comment, or None when it was deleted. Other errors are raised so
        that a temporary failure does not create a second status comment"""
        try:
            return self.api(f"repos/{REPO}/issues/comments/{comment_id}")
        except RuntimeError as error:
            if "HTTP 404" in str(error):
                return None
            raise

    def pull_request(self, pr):
        """The current state of a pull request, which an event can be behind on"""
        p = self.api(f"repos/{REPO}/pulls/{pr}")
        return {"open": p["state"] == "open", "base": p["base"]["ref"], "labels": [label["name"] for label in p["labels"]],
                "merged_at": p.get("merged_at")}

    def last_scheduled_run(self, workflow, reported):
        """When the last run that the schedule of a workflow started was
        created. Runs in progress only count when they are this run or one of
        those that `reported` a result: a run started by hand can finish while
        a scheduled one waits. None when there is none or when GitHub does not
        answer"""
        if workflow not in self._scheduled:
            runs = []
            try:
                runs = self.api(f"repos/{REPO}/actions/workflows/{workflow}/runs?event=schedule&per_page=10")["workflow_runs"]
            except RuntimeError as error:
                print(f"::warning title=The last run of {workflow} is unknown::Status comments show the next time of its schedule")
                print(error)
            self._scheduled[workflow] = runs
        return next((r["created_at"] for r in self._scheduled[workflow]
                     if r["status"] == "completed" or r["id"] == RUN_ID or r["id"] in reported), None)

    def create_comment(self, pr, body):
        return self.api(f"repos/{REPO}/issues/{pr}/comments", "POST", {"body": body})

    def edit_comment(self, comment_id, body):
        return self.api(f"repos/{REPO}/issues/comments/{comment_id}", "PATCH", {"body": body})

    def delete_comment(self, comment_id):
        self.api(f"repos/{REPO}/issues/comments/{comment_id}", "DELETE")

    def remove_label(self, pr, label):
        self.api(f"repos/{REPO}/issues/{pr}/labels/{quote(label)}", "DELETE")

    def write_access(self, user):
        """Raises when GitHub does not answer, which neither grants nor denies access"""
        if user not in self._access:
            try:
                permission = self.api(f"repos/{REPO}/collaborators/{user}/permission")["permission"]
            except RuntimeError as error:
                # GitHub answers with 404 for accounts that do not exist
                if "HTTP 404" not in str(error):
                    raise
                permission = "none"
            self._access[user] = permission in ("admin", "maintain", "write")
        return self._access[user]

    def labels(self):
        return [label["name"] for label in self._run(["label", "list", "--repo", REPO, "--limit", "500", "--json", "name"])]

    def create_label(self, name, color, description):
        try:
            self._run(["label", "create", name, "--repo", REPO, "--color", color, "--description", description])
        except RuntimeError as error:
            # Another job may have created it in the meantime
            if "already exists" not in str(error):
                raise


#endregion

#region Status comment


# Metadata that records an event as {"at": time of the event, ...}
EVENT_FIELDS = ("approved", "labeled_by", "pushed", "staged")


def encode(data):
    # A double dash would end the HTML comment, JSON can escape it
    return json.dumps(data, separators=(",", ":"), sort_keys=True).replace("--", "-\\u002d")


def status_marker(cfg):
    """How the status comments of a staging branch start. The text below it can
    quote a pull request, so a marker anywhere else means nothing"""
    return f"<!-- staging-status: {cfg['branch']} -->"


class Status:
    """The status comment of one pull request for one staging branch"""

    def __init__(self, gh, cfg, pr, author=None):
        self.gh, self.cfg, self.pr, self.author = gh, cfg, pr, author
        self.marker = status_marker(cfg)
        self.id, self.body, self.url, self.data = None, "", None, {}
        self.stale = []

    def _read(self, comment):
        self.id, self.body, self.url = comment["id"], comment["body"], comment["html_url"]
        match = DATA_RE.search(self.body)
        self.data = json.loads(match.group(1)) if match else {}

    def load(self):
        # The newest comment is the current one. Older ones remain when deleting
        # them failed after a repost, they are deleted on the next save
        found = [c for c in self.gh.comments(self.pr) if c["user"]["login"] == BOT and c["body"].startswith(self.marker)]
        if found:
            self._read(max(found, key=lambda c: c["id"]))
            self.stale = [c["id"] for c in found if c["id"] != self.id]
        return self

    def _delete_stale(self):
        for comment_id in self.stale:
            try:
                self.gh.delete_comment(comment_id)
            except RuntimeError as error:
                print(f"Could not delete the outdated status comment {comment_id}: {error}")
        self.stale = []

    def save(self, updates, notify=None, attempt=0, again=None):
        """Merges the updates into the metadata, which is read again first so
        that fields written by a parallel run are kept, and writes the comment.
        A run that writes between that read and the write is handled by
        `confirm_writes`.

        An event does not replace a later one of the same kind, because jobs can
        finish in any order and can be run again.

        `notify` is (key, users, reason). It deletes and reposts the comment to
        mention the users, once per key. Returns the URL of the comment.

        When the comment changed since it was loaded, or the write fails or is
        lost, `again` is called with the number of the next attempt instead of
        writing the same updates, which may no longer be right after what another
        run wrote. The last attempt writes them even when the comment changed, so
        that nothing is lost."""
        if LIVE:
            known = self.data
            fresh = self.gh.get_comment(self.id) if self.id else None
            if fresh:
                self._read(fresh)
            else:
                # Another run may have created or reposted it in the meantime
                self.id, self.data = None, {}
                self.load()
            if again and self.data != known and attempt < len(RETRY_DELAYS):
                return again(attempt=attempt + 1)

        for field in EVENT_FIELDS:
            known, new = self.data.get(field), updates.get(field)
            if known and new and known["at"] > new["at"]:
                updates = {k: v for k, v in updates.items() if k != field}
        # Of two approvals in the same second, the one of what is offered counts
        known, new = self.data.get("approved"), updates.get("approved")
        if known and new and known["at"] == new["at"] and known["sha"] != new["sha"] != (self.data.get("check") or {}).get("approve"):
            updates = {k: v for k, v in updates.items() if k != "approved"}
        self.data.update(updates)
        # Each write adds a token to the ones it read. A write that is missing
        # later was overwritten by a run that read the comment before it
        token = os.urandom(4).hex()
        self.data["revisions"] = (self.data.get("revisions") or [])[-(REVISIONS_KEPT - 1):] + [token]
        mention = ""
        if notify and notify[0] != self.data.get("notified"):
            key, users, reason = notify
            self.data["notified"] = key
            users = sorted({u for u in users if u and u != BOT and not u.endswith("[bot]")})
            mentions = " ".join("@" + u for u in users)
            mention = f"\n\n🔔 {mentions}: {reason}" if users else f"\n\n🔔 {reason}"
        else:
            notify = None

        body = f"{self.marker}\n<!-- staging-data: {encode(self.data)} -->\n{render(self)}{mention}\n"

        if not LIVE:
            print(f"--- Status comment of #{self.pr}{' (reposted)' if notify else ''} ---\n{body}", file=sys.stderr)
            return f"{REPO_URL}/pull/{self.pr}"

        if self.id and not notify:
            if body != self.body:
                try:
                    self._read(self.gh.edit_comment(self.id, body))
                except RuntimeError as error:
                    gone = "HTTP 404" in str(error)
                    if attempt == len(RETRY_DELAYS) or not gone and re.search(r"HTTP 4\d\d", str(error)):
                        raise
                    if not gone:
                        time.sleep(RETRY_DELAYS[attempt])
                    # Another run may have changed or reposted it since it was
                    # read, so the next attempt reads it again
                    return again(attempt=attempt + 1) if again else self.save(updates, attempt=attempt + 1)
        else:
            # The old comment is only deleted once its replacement exists, so
            # that a failed request never loses the approval and the history
            if self.id:
                self.stale.append(self.id)
            self._read(self.gh.create_comment(self.pr, body))
        self._delete_stale()
        unconfirmed.append((self, token, dict(updates), again))
        return self.url


# Writes of this run as (status, token, updates, again), see confirm_writes
unconfirmed = []


def confirm_writes(rounds=3, only=None):
    """Writes the updates of this run again where a parallel run overwrote them.

    Two runs that read a status comment before either writes it would otherwise
    keep only the fields of the one that writes last. Called by the commands
    that write fields which the next check does not compute again, `only` names
    them when there are others."""
    for _ in range(rounds):
        if not unconfirmed:
            return
        pending = unconfirmed[:]
        unconfirmed.clear()
        time.sleep(CONFIRM_DELAY)
        for status, token, updates, again in pending:
            with guarded(status.pr):
                # The newest comment counts, a parallel run may have reposted it
                status.id, status.data = None, {}
                status.load()
                if token not in (status.data.get("revisions") or []):
                    print(f"A parallel run overwrote the status of #{status.pr}, writing it again")
                    again() if again else status.save({k: v for k, v in updates.items() if not only or k in only})
    unconfirmed.clear()


def pr_link(pr):
    # GitHub adds a cross-reference to the timeline of the other pull request
    # for #123 and for plain links, but not for links through redirect.github.com
    return f"[#{pr}](https://redirect.github.com/{REPO}/pull/{pr})"


def pr_commit(pr, sha):
    return f"[`{sha[:7]}`]({REPO_URL}/pull/{pr}/commits/{sha})"


def deploy_commit(sha):
    return f"[`{sha[:7]}`]({REPO_URL}/commit/{sha})"


def end_of_testing(data):
    """Why a pull request is no longer labeled for testing"""
    if data.get("final") == "merged":
        return "merged into `develop`"
    if data.get("final") == "closed":
        return "closed"
    removed = data.get("removed") or {}
    how = "retargeted away from `develop`" if removed.get("retargeted") else "removed from staging"
    return f"{how} by {removed['by']}" if removed.get("by") else how


def render(status):
    data, name, pr = status.data, status.cfg["name"], status.pr
    deployed, staged = data.get("deployed"), data.get("staged") or {}
    deploy_due, stage_due = due(status.gh, status.cfg, "deploy", data), due(status.gh, status.cfg, "stage", data)
    # Without a stage run before it, the next deployment has what is staged.
    # Otherwise the stage run merges all labeled pull requests again
    is_staged = deploy_due < stage_due
    goes_live = is_staged and staged.get("sha")
    if data.get("final") == "merged" or not (data.get("labeled") or deployed or goes_live):
        return render_history(status)

    lines = []
    failed, left_out = data.get("failed"), data.get("left_out")
    live = f" · {pr_commit(pr, deployed['sha'])} from {relative_time(deployed['at'])} is still live" if deployed else ""
    if failed:
        lines.append(f"❌ Deploying to {name} failed {relative_time(failed['at'])}: {failed['reason']} ([run]({failed['run']})){live}")
    elif left_out:
        lines.append(f"❌ Left out of the {name} deployment {relative_time(left_out['at'])}: {left_out['reason']}")
    elif deployed:
        by = f" manually by {deployed['by']}" if deployed.get("by") else ""
        since = f" · first deployed {relative_time(deployed['since'])}" if deployed["since"] != deployed["at"] else ""
        lines.append(f"✅ Deployed{by} to {name} {relative_time(deployed['at'])} with "
                     f"{pr_commit(pr, deployed['sha'])} as {deploy_commit(deployed['deploy_sha'])}{since}")
    else:
        lines.append(f"🌐 Not yet deployed to {name}")

    check = data.get("check") or {}
    state = check.get("state")
    # Worded so that it is still right when the time passes before the run starts
    next_deploy = f"next deployment, due {relative_time(deploy_due)}"
    if not data.get("labeled"):
        why = end_of_testing(data)
        why = why[0].upper() + why[1:]
        if goes_live:
            lines.append(f"🕒 {why} after it was staged, the {next_deploy}, still includes {pr_commit(pr, staged['sha'])}")
        else:
            lines.append(f"🕒 {why}, no longer included in the {next_deploy}")
    elif is_staged:
        if staged.get("sha"):
            lines.append(f"🕒 Staged with {pr_commit(pr, staged['sha'])} for the {next_deploy}")
        else:
            missing = "it is not on the staging branch" if staged and not staged["state"] else "it was not staged in time"
            reason = LEFT_OUT_REASONS.get(staged.get("state"), missing)
            lines.append(f"❌ Not in the {next_deploy}: {reason}")
        # The commit is only shown when it is included
        if state and (state != staged.get("state") or state == "clean" and check["sha"] != staged["sha"]):
            following = next_cron(status.cfg["deploy_cron"], max(now(), deploy_due))
            lines.append(render_queue(pr, check, f"deployment after it, due {relative_time(following)}"))
    else:
        lines.append(render_queue(pr, check, next_deploy))

    text = "\\\n".join(lines)
    if not data.get("labeled"):
        return text
    if data.get("checking"):
        return f"{text}\n\n⏳ Checking for merge conflicts…"

    items, before_stage = [], f"before the next staging run, due {relative_time(stage_due)}"
    if check.get("approve"):
        items.append(f"- [ ] Approve {pr_commit(pr, check['approve'])} for staging ({check['approve_note']})")
    conflict = check.get("conflict")
    if conflict:
        cause = "`develop`" if conflict["cause"] == "develop" else ", ".join(pr_link(p) for p in conflict["cause"])
        items.append(f"- Resolve the merge conflict with {cause} {before_stage}, otherwise this pull request is left out")
    if check.get("snippets"):
        report = "; ".join(f"`{line}`" for line in check["snippets"][:3])
        items.append(f"- Fix the [changelog snippet]({SNIPPET_GUIDE}) {before_stage}, otherwise this pull "
                     f"request is left out. The changelog check reports: {report}")
    for other in check.get("conflicted_by", []):
        items.append(f"- {pr_link(other)} conflicts with this pull request and is left out until it is resolved there")

    if state == "unmergeable":
        items.append("- Base this pull request on `develop`, for example with `git rebase`. Git can not merge a branch that has no history in common with it")

    if not items:
        return f"{text}\n\n{'⏳ The next check tries again' if state == 'error' else '✅ No action needed'}"
    text += "\n\n⚠️ Action needed:\n\n" + "\n".join(items)
    if conflict:
        text += "\n\n" + render_conflict(conflict)
    return text


def render_queue(pr, check, deployment):
    """What a deployment includes according to the latest check"""
    state = check.get("state")
    if state in LEFT_OUT_REASONS:
        return f"❌ Not in the {deployment}: {LEFT_OUT_REASONS[state]}"
    if state != "clean":
        return f"🕒 Waits for the {deployment}"
    delta = f" ({check['delta']})" if check.get("delta") else ""
    return f"🕒 {deployment[0].upper()}{deployment[1:]}, includes {pr_commit(pr, check['sha'])}{delta}"


def render_conflict(conflict):
    if conflict["cause"] == "develop":
        commands = "git fetch origin develop\ngit merge origin/develop"
        advice = "Merge `develop` into this pull request and resolve the conflicts."
    else:
        commands = "\n".join(f"git fetch origin pull/{p}/head\ngit merge FETCH_HEAD" for p in conflict["cause"])
        advice = ("Merge the other pull request into this one and resolve the conflicts, or remove the label from one of them. "
                  "Pull requests that share commits are staged with a merge commit so that the resolution applies.")
    return (f"Red is what is staged before this pull request, green is this pull request:\n\n{conflict['lines']}\n\n"
            f"<details><summary>How to resolve</summary>\n\n{advice}\n\n```sh\n{commands}\n# resolve the conflicts, commit and push\n```\n\n</details>")


def render_history(status):
    data, name, pr, end = status.data, status.cfg["name"], status.pr, end_of_testing(status.data)
    history = data.get("history", [])
    if not history:
        return f"🧪 Not deployed to {name} before this pull request was {end}"

    total = sum((parse_time(p["to"]) - parse_time(p["from"])).total_seconds() for p in history)
    lines = [f"🧪 Tested in {name} for {duration(total)} before this pull request was {end}", ""]
    for period in history:
        seconds = (parse_time(period["to"]) - parse_time(period["from"])).total_seconds()
        lines.append(f"- {pr_commit(pr, period['sha'])} from {static_time(period['from'])} "
                     f"to {static_time(period['to'])} ({duration(seconds)})")
    return "\n".join(lines)


def close_period(data, until):
    """Moves the current deployment into the history, unless it started later or
    is already there: a parallel run can write a deployment again that another
    run has just closed"""
    deployed = data.get("deployed")
    history = list(data.get("history", []))
    closed = [(period["sha"], period["from"]) for period in history]
    if deployed and deployed["since"] <= until and (deployed["sha"], deployed["since"]) not in closed:
        history.append({"sha": deployed["sha"], "from": deployed["since"], "to": until})
    return {"deployed": None, "history": history}


def missed_removal(gh, status):
    """The updates for a pull request that is not listed with the label while
    its status comment does not show that, or shows it as deployed: the job that
    records it failed, or it was merged after it lost its label"""
    data = status.data
    if not data.get("labeled") and not data.get("deployed"):
        # A merged one that is still on the staging branch is already recorded
        if data.get("final") == "merged" or not (data.get("staged") or {}).get("sha"):
            return {}
    current = gh.pull_request(status.pr)
    if stageable(status.cfg, current):
        return {}
    if current["merged_at"]:
        # Tested as part of develop from then on
        return {"labeled": False, "checking": False, "final": "merged", **close_period(data, current["merged_at"])}
    if not data.get("labeled"):
        return {}
    return {"labeled": False, "checking": False, **({} if current["open"] else {"final": "closed"})}


def unlisted(gh, cfg, listed):
    """The pull requests that are not listed with the label while their status
    comment shows them as labeled, staged, or deployed. The staging branch does
    not name all of them: they can be left out or taken out by hand"""
    marker, found = status_marker(cfg), set()
    try:
        # Each stage and deploy run repeats this, so the last months are enough
        comments = gh.recent_comments(iso(now() - timedelta(days=70)))
    except RuntimeError as error:
        print(f"Could not look for outdated status comments: {error}")
        return found
    for comment in comments:
        if comment["pr"] not in listed and comment["user"]["login"] == BOT and comment["body"].startswith(marker):
            match = DATA_RE.search(comment["body"])
            data = json.loads(match[1]) if match else {}
            if data.get("labeled") or data.get("deployed") or (data.get("staged") or {}).get("sha"):
                found.add(comment["pr"])
    return found


#endregion

#region Merging


def merge(ours, theirs):
    """Merges without a working tree. Returns the tree and, when it conflicts,
    the conflicting files as {path: {stage: blob}}"""
    result = git("merge-tree", "--write-tree", "--no-messages", ours, theirs, ok=(0, 1))
    lines = result.stdout.splitlines()
    if result.returncode == 0:
        return lines[0], None
    files = {}
    for line in lines[1:]:
        match = CONFLICT_INFO_RE.match(line)
        if match:
            files.setdefault(match[4], {})[int(match[3])] = match[2]
    return lines[0], files


def blob(sha):
    return subprocess.run(["git", "cat-file", "blob", sha], capture_output=True).stdout


def conflict_lines(files):
    """Only the conflicting lines, without context or headers, as one diff
    block per file"""
    out, used, hidden = [], 0, 0
    for path, stages in sorted(files.items())[:MAX_LISTED]:
        if 2 not in stages or 3 not in stages:
            what = ("deleted before this pull request, which changes it" if 2 not in stages
                    else "changed before this pull request, which deletes it")
            out.append(f"`{path}`: {what}")
            continue

        contents = [blob(stages[k]) if k in stages else b"" for k in (2, 1, 3)]
        if any(b"\0" in c for c in contents):
            out.append(f"`{path}`: binary file")
            continue

        with tempfile.TemporaryDirectory() as tmp:
            paths = []
            for name, content in zip(("ours", "base", "theirs"), contents):
                paths.append(os.path.join(tmp, name))
                Path(paths[-1]).write_bytes(content)
            merged = git("merge-file", "-p", "-L", "staged", "-L", "base", "-L", "pr", *paths, ok=range(0, 128)).stdout

        hunks, hunk, side = [], [], None
        for line in merged.splitlines():
            line = line.rstrip("\r")
            if line.startswith("<<<<<<< staged"):
                side, hunk = "-", []
            elif line == "=======" and side == "-":
                side = "+"
            elif line.startswith(">>>>>>> pr") and side == "+":
                hunks.append(hunk)
                side = None
            elif side:
                hunk.append(side + (line if len(line) <= MAX_LINE_LENGTH else line[:MAX_LINE_LENGTH] + "…"))

        shown = []
        for hunk in hunks:
            if used + len(hunk) > MAX_CONFLICT_LINES:
                hidden += len(hunk)
                continue
            if shown:
                shown.append("")
            shown += hunk
            used += len(hunk)
        if shown:
            fence = "````" if any("```" in line for line in shown) else "```"
            out.append(f"`{path}`\n{fence}diff\n" + "\n".join(shown) + f"\n{fence}")
        elif hunks:
            out.append(f"`{path}`")
    if hidden:
        out.append(f"{plural(hidden, 'more conflicting line')} not shown")
    if len(files) > MAX_LISTED:
        out.append(f"{plural(len(files) - MAX_LISTED, 'more conflicting file')} not shown")
    return "\n\n".join(out) if out else "The conflicting files could not be determined"


def snippet_errors(tree, before):
    """Runs changelog-verify.sh the way the changelog workflow does, in
    changelog/snippets, on the changelog files that a merge adds or changes
    between two trees. Files that were already there are left out, so that an
    invalid snippet on develop neither hides nor blames a pull request. The
    files are written without touching the working tree and only read by the
    script from develop. Returns what the script complains about, or None when
    it passes"""
    changed = [path for path in git("diff", "-z", "--name-only", "--no-renames", "--diff-filter=AM",
                                    before, tree, "--", "changelog").stdout.split("\0") if path]
    if not changed:
        return None
    with tempfile.TemporaryDirectory() as tmp:
        for entry in filter(None, git("ls-tree", "-r", "-z", tree, "--", *changed).stdout.split("\0")):
            meta, path = entry.split("\t", 1)
            mode, kind, sha = meta.split()
            # The changelog workflow can not run when the folders themselves
            # are replaced, for example by a link
            if path in ("changelog", "changelog/snippets"):
                return [f"{path} must be a folder"]
            target = Path(tmp, path)
            target.parent.mkdir(parents=True, exist_ok=True)
            # Links and submodules are written as empty files, so that the
            # script still checks their names without following them
            regular = kind == "blob" and mode in ("100644", "100755")
            target.write_bytes(blob(sha) if regular else b"")
        snippets = Path(tmp, "changelog", "snippets")
        snippets.mkdir(parents=True, exist_ok=True)
        result = subprocess.run(["bash", str(SNIPPET_VERIFY)], cwd=snippets, capture_output=True,
                                text=True, encoding="utf-8", errors="replace")
    if result.returncode == 0:
        return None
    # Annotations of the script are reduced to their message
    lines = [ANNOTATION_RE.sub("", line.strip()) for line in (result.stdout + result.stderr).splitlines()
             if line.strip() and not line.strip().startswith("- Verified")]
    return lines[:MAX_LISTED] or [f"{SNIPPET_VERIFY.name} failed"]


def effective_commits(sha):
    """[(commit, message)] of the first parent history of a commit down to
    `develop`, newest first, without the commits that a later one reverts. A
    revert that is reverted itself has no effect. The first parent history
    leaves out the commits that a merge commit brings in from a pull request"""
    found, reverted = [], set()
    # Separated by NUL, the only character that a message can not contain
    log = git("log", "-z", "--first-parent", "--format=%H%n%B", sha, "^origin/develop").stdout
    for entry in filter(None, log.split("\0")):
        commit, _, message = entry.partition("\n")
        if commit in reverted:
            continue
        # Written by `git revert`
        reverted.update(REVERT_RE.findall(message))
        found.append((commit, message))
    return found


def staged_prs(sha, heads=None):
    """{pull request: commit} of what a staging or deployment commit has on top
    of `develop`: the commits of a stage run and, given the `pull_heads`, the
    pull requests whose branch was pushed to the staging branch by hand.
    Staging commits never reach `develop`, so commits that are pushed by hand
    on top of them or that a deployment adds do not hide them"""
    found = {}
    for commit, message in effective_commits(sha):
        match = STAGED_RE.search(message)
        if match:
            found.setdefault(int(match[1]), match[2])
        for pr in (heads or {}).get(commit, []):
            found.setdefault(pr, commit)
    return found


def contained_commit(sha, head):
    """The newest commit of a pull request in a branch that was pushed to the
    staging branch by hand, for when the pull request received commits since.
    None when a stage run made the branch: a pull request that was branched off
    an older staging branch has commits of that branch.

    A branch that was rewritten since is not recognized. Neither is one that
    received commits and then lost its label, its status keeps the deployment"""
    commits = effective_commits(sha)
    if any(STAGED_RE.search(message) for _, message in commits):
        return None
    own = set(git_out("rev-list", head, "^origin/develop").split())
    return next((commit for commit, _ in commits if commit in own), None)


def included_prs(sha, labeled):
    """`staged_prs` with the branches that were pushed by hand, given the latest
    commits of the labeled pull requests as {pull request: commit}"""
    included = staged_prs(sha, pull_heads())
    for n, head in sorted(labeled.items()):
        if n not in included and commit_available(head):
            commit = contained_commit(sha, head)
            # A commit that several pull requests share is attributed to the
            # first one, the later ones are usually based on it
            if commit and commit not in included.values():
                included[n] = commit
    return included


def fetch_staging(cfg):
    """The commit of the staging branch, None when the branch does not exist"""
    # The pattern makes a branch that does not exist no error
    branch = cfg["branch"]
    git_request("fetch", "--quiet", "--prune", "origin", f"+refs/heads/{branch}*:refs/remotes/origin/{branch}*")
    return git("rev-parse", "--quiet", "--verify", f"origin/{branch}", ok=(0, 1)).stdout.strip() or None


def previous_result(staged, tip):
    """Keeps the result of the last stage run when the branch gets another
    commit, because a deployment that is in progress can have it. As the field
    of the new record, which is empty when no result is known"""
    if staged and staged["tip"] != tip and staged["state"]:
        return {"previous": {k: staged[k] for k in ("tip", "at", "state")}}
    previous = (staged or {}).get("previous")
    return {"previous": previous} if previous else {}


def staged_by_run(status, state, sha, tip):
    """What a stage run records about a pull request"""
    return {"state": state, "sha": sha, "tip": tip, "at": iso(now()), "run": RUN_ID, **previous_result(status.data.get("staged"), tip)}


def staged_now(status, tip, included, known=None):
    """What the staging branch has of a pull request, given its commit and the
    `included_prs`. The branch tells which commit, also after changes by hand.
    Why there is none is only known from the stage run that made the branch.

    Keeps the time of that run, so that this does not replace what a later stage
    run writes in the meantime. `known` is the result of a stage run, by default
    the last one"""
    known, sha = known or status.data.get("staged"), included.get(status.pr)
    if known and known["tip"] != tip:
        made = tip and commit_available(known["tip"]) and is_ancestor(known["tip"], tip)
        # A stage run that left out everything pushed a commit of develop, which
        # branches of later develop commits have too
        if made and is_ancestor(known["tip"], "origin/develop"):
            made = git_out("merge-base", tip, "origin/develop") == known["tip"]
        if not made:
            known = {"tip": tip, "at": known["at"], "state": None, **previous_result(known, tip)}
    if sha:
        return {"tip": tip, "at": "", **(known or {}), "state": "clean", "sha": sha}
    if not known:
        return None
    return {**known, "state": "taken out" if known["state"] == "clean" else known["state"], "sha": None}


def deployed_state(status, tip, included):
    """The state of a pull request in the stage run that made a deployment. The
    branch may have been staged again since the deployment started"""
    previous = (status.data.get("staged") or {}).get("previous")
    state = (staged_now(status, tip, included) or {}).get("state")
    return state or previous and staged_now(status, tip, included, previous)["state"]


#endregion

#region Commands


def load_event():
    path = os.environ.get("GITHUB_EVENT_PATH")
    event = json.loads(Path(path).read_text(encoding="utf-8")) if path and Path(path).exists() else {}
    return os.environ.get("GITHUB_EVENT_NAME", ""), event


def relevant(cfg, name, event):
    """Whether an event concerns the label of this staging branch"""
    if name == "pull_request_target":
        # Only what targets develop is staged. A pull request that is retargeted
        # away has another base now
        if event["pull_request"]["base"]["ref"] != "develop" and event["action"] != "edited":
            return False
        if event["action"] == "edited" and "base" not in (event.get("changes") or {}):
            return False
        if (event.get("label") or {}).get("name") == cfg["label"]:
            return True
        return cfg["label"] in [label["name"] for label in event["pull_request"]["labels"]]
    if name == "issue_comment":
        return event["comment"]["body"].startswith(status_marker(cfg))
    return True


def event_time(name, event):
    """When an event happened. Unlike the time of the job, it is the same when
    the job is late or is run again"""
    return iso(parse_time(event["comment" if name == "issue_comment" else "pull_request"]["updated_at"]))


def stageable(cfg, pull_request):
    """Whether a pull request is staged, given its current state"""
    return pull_request["open"] and pull_request["base"] == "develop" and cfg["label"] in pull_request["labels"]


def record(gh, cfg, name, event, attempt=0):
    """Records what an event changed, before the check runs. Jobs can finish in
    any order and can be run again, so an event that is outdated by now changes
    nothing"""
    if not relevant(cfg, name, event) or name not in ("issue_comment", "pull_request_target"):
        return
    label, t = cfg["label"], event_time(name, event)

    if name == "issue_comment":
        comment, sender = event["comment"], event["sender"]["login"]
        if comment["user"]["login"] != BOT or sender == BOT or "pull_request" not in event["issue"]:
            return
        old = (event.get("changes") or {}).get("body", {}).get("from", "")
        ticked = set(CHECKED_RE.findall(comment["body"])) - set(CHECKED_RE.findall(old))
        if not ticked:
            return
        status = Status(gh, cfg, event["issue"]["number"], event["issue"]["user"]["login"]).load()
        offered = (status.data.get("check") or {}).get("approve")
        if offered in ticked and gh.write_access(sender):
            status.save({"approved": {"sha": offered, "by": sender, "at": t}, "checking": True})
        else:
            # Writing the comment again clears the checkbox
            print(f"{sender} can not approve {', '.join(ticked)}: no write access or not the commit that is offered")
            status.save({})
        return

    pr, action, sender = event["pull_request"], event["action"], event["sender"]["login"]
    labels = [label["name"] for label in pr["labels"]]
    status = Status(gh, cfg, pr["number"], pr["user"]["login"]).load()
    # The state of the pull request may have changed by the time of another attempt
    save = partial(status.save, attempt=attempt, again=partial(record, gh, cfg, name, event))
    approver = (status.data.get("approved") or {}).get("by")
    current = gh.pull_request(pr["number"])
    # A removal that is already recorded, or a later one
    removal_known = (status.data.get("removed") or {}).get("at", "") >= t

    if action == "labeled" and event["label"]["name"] == label:
        if not stageable(cfg, current):
            return
        updates = {"labeled": True, "removed": None, "final": None, "checking": True, "labeled_by": {"by": sender, "at": t}}
        # Triage members can add labels too, only write access approves
        if gh.write_access(sender):
            updates["approved"] = {"sha": pr["head"]["sha"], "by": sender, "at": t}
        save(updates)

    elif action == "unlabeled" and event["label"]["name"] == label:
        # Removing the label of a merged pull request is part of closing it
        if sender == BOT or pr.get("merged") or not status.id or label in current["labels"] or removal_known:
            return
        save({"labeled": False, "removed": {"by": sender, "at": t}, "checking": False},
             (f"removed:{t}", {status.author, approver} - {sender},
              f"{sender} removed this pull request from staging"))

    elif action == "edited":
        if stageable(cfg, current):
            # Retargeted to develop, which does not approve anything
            save({"labeled": True, "removed": None, "final": None, "checking": True})
        # Also when it was closed since, which starts no job with another base
        elif current["base"] != "develop" and status.data.get("labeled") and not removal_known:
            save({"labeled": False, "removed": {"by": sender, "at": t, "retargeted": True}, "checking": False},
                 (f"removed:{t}", {status.author, approver} - {sender},
                  f"{sender} retargeted this pull request away from `develop`, so it is no longer staged"))

    elif action == "closed" and (label in labels or status.data.get("labeled")):
        if pr.get("merged"):
            merged_at = pr.get("merged_at") or t
            try:
                # First, because `save` can record the event again
                if label in current["labels"]:
                    gh.remove_label(pr["number"], label)
            finally:
                save({"labeled": False, "final": "merged", "checking": False, **close_period(status.data, merged_at)})
        elif not current["open"]:
            save({"labeled": False, "final": "closed", "removed": {"by": sender, "at": t}, "checking": False})

    elif action in ("synchronize", "reopened") and label in labels and stageable(cfg, current):
        updates = {"labeled": True, "removed": None, "final": None, "checking": True}
        if action == "synchronize":
            updates["pushed"] = {"by": sender, "at": t, "sha": pr["head"]["sha"]}
        save(updates)


def mentions(status, c, author):
    """Whom to notify of the result of a check, as (notify, updates) for `save`.

    The record job stores who labeled the pull request and who pushed to it, so
    that any later run answers them when the check of that event was replaced.
    What was answered is stored in fields of its own, so that an event that is
    recorded during the check is not lost"""
    data, conflict, snippets = status.data, c.get("conflict"), c.get("snippets")
    if c["state"] == "error":
        return None, {}
    before, approver = data.get("check") or {}, (data.get("approved") or {}).get("by")
    new_conflict = conflict and conflict["key"] != (before.get("conflict") or {}).get("key")
    found, updates = [], {}

    labeled = data.get("labeled_by")
    if labeled and labeled["at"] != data.get("labeled_told"):
        updates["labeled_told"] = labeled["at"]
        found.append((f"labeled:{labeled['at']}", [labeled["by"]], "the check for staging finished"))

    # A check of another commit is followed by one of the pushed commit
    pushed, by_push = data.get("pushed"), False
    if pushed and pushed["sha"] == c["latest"] and pushed["at"] != data.get("pushed_told"):
        updates["pushed_told"] = pushed["at"]
        # While the push waits for approval, the result is that of an older commit
        by_push = not c.get("approve")
        # A check that saw the commit before the push was recorded told nobody
        if by_push and snippets and (snippets != before.get("snippets") or before.get("latest") == c["latest"]):
            found.append((f"snippet:{c['latest']}", [pushed["by"]], "the latest push has an invalid changelog snippet"))
        elif c.get("approve") and approver:
            found.append((f"approve:{c['latest']}", [approver], "new commits are waiting for approval"))

    if new_conflict and by_push:
        found.append((f"conflict:{conflict['key']}", [pushed["by"]], "the latest push conflicts with what is staged"))
    elif new_conflict and "labeled_told" not in updates:
        found.append((f"conflict:{conflict['key']}", [author, approver], "a new merge conflict appeared"))
    elif conflict and by_push and pushed["by"] != author and before.get("latest") == c["latest"]:
        # A check that saw it before the push was recorded told the author
        found.append((f"pushed:{pushed['at']}", [pushed["by"]], "the latest push conflicts with what is staged"))

    if not found:
        return None, updates
    keys, users, reasons = zip(*found)
    return ("|".join(keys), [user for group in users for user in group], "; ".join(reasons)), updates


def report_check(gh, cfg, status, c, author, staged):
    """Writes the result of a check and what is staged to a status comment and
    returns its URL"""
    if c["state"] == "error":
        # Keeps what is known, so that the next check does not report it as new
        c = {**(status.data.get("check") or {}), **c}
    deployed = status.data.get("deployed")
    if c["state"] == "clean" and deployed and commit_available(deployed["sha"]):
        ahead, behind = count_commits(deployed["sha"], c["sha"]), count_commits(c["sha"], deployed["sha"])
        if ahead and behind:
            c["delta"] = f"{plural(ahead, 'new commit')}, {plural(behind, 'removed commit')}"
        elif ahead or behind:
            c["delta"] = plural(ahead, "new commit") if ahead else f"{plural(behind, 'commit')} behind"
        else:
            c["delta"] = "already deployed"

    # The label state belongs to the record job, which may have changed it
    # since the pull requests were listed. Pull requests that were labeled
    # before status comments existed are marked here. A removal that was
    # recorded while the label was added again is undone, after asking for
    # the current state, because record jobs can finish in any order
    notify, updates = mentions(status, c, author)
    updates.update(check=c, checking=False)
    if staged:
        updates["staged"] = staged
    if "labeled" not in status.data:
        updates["labeled"] = True
    elif status.data["labeled"] is False and not status.data.get("final") and stageable(cfg, gh.pull_request(status.pr)):
        updates.update(labeled=True, removed=None)
    return status.save(updates, notify)


def push_staging(gh, cfg, listed):
    """Pushes HEAD to the staging branch and updates the pull requests that were
    staged before or are shown as such, and are no longer labeled. Returns the
    pushed commit"""
    branch = cfg["branch"]
    old, tip = git("rev-parse", "--quiet", "--verify", f"origin/{branch}", ok=(0, 1)).stdout.strip(), git_out("rev-parse", "HEAD")
    git("push", "origin", f"HEAD:refs/heads/{branch}", "--force")

    def take_out(n, attempt=0):
        status = Status(gh, cfg, n).load()
        if status.id:
            status.save({**missed_removal(gh, status), "staged": staged_by_run(status, "unlabeled", None, tip)},
                        attempt=attempt, again=partial(take_out, n))

    for n in sorted((set(staged_prs(old) if old else {}) | unlisted(gh, cfg, listed)) - set(listed)):
        with guarded(n):
            take_out(n)
    return tip


def read_staging(cfg, labeled):
    """The commit of the staging branch and its `included_prs`, None when git
    does not answer. The job then fails, but the checks are still reported"""
    try:
        tip = fetch_staging(cfg)
        return tip, included_prs(tip, labeled) if tip else {}
    except RuntimeError as error:
        failures.append(f"{cfg['branch']}: {error}")
        print("::error title=The staging branch could not be read::Status comments may show outdated staged commits")
        print(error)
        return None


def load_unlisted(gh, cfg, listed):
    statuses = []
    for n in sorted(unlisted(gh, cfg, listed)):
        with guarded(n):
            statuses.append(Status(gh, cfg, n).load())
    return statuses


def refresh_unlisted(gh, cfg, statuses, labeled, on_branch):
    """Corrects the pull requests that lost their label, given `load_unlisted`
    and what `read_staging` returned after it for the `labeled` ones"""
    def refresh_again(n, attempt=0):
        status = Status(gh, cfg, n).load()
        refresh(status, read_staging(cfg, labeled), attempt)

    def refresh(status, on_branch, attempt=0):
        updates = missed_removal(gh, status)
        staged = staged_now(status, *on_branch) if on_branch else None
        if staged and staged != status.data.get("staged"):
            updates["staged"] = staged
        if updates:
            status.save(updates, attempt=attempt, again=partial(refresh_again, status.pr))

    for status in statuses:
        with guarded(status.pr):
            refresh(status, on_branch)


def check(gh, cfg, mode="check", push=False, event=("", {})):
    """Merges all labeled pull requests and refreshes their status comments"""
    name, payload = event
    if not relevant(cfg, name, payload):
        print(f"The event does not concern {cfg['label']}")
        return
    label = cfg["label"]
    summary = open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a", encoding="utf-8")
    summary.write(f"### Pull requests labeled `{label}`\n")

    prs = gh.list_prs(label)
    base = git_out("rev-parse", "HEAD")
    head = base
    if not prs:
        summary.write("No pull requests found\n")
        print("No pull requests found")
        # The staging branch still follows develop
        if mode == "stage" and push:
            push_staging(gh, cfg, [])
        else:
            others = load_unlisted(gh, cfg, [])
            refresh_unlisted(gh, cfg, others, {}, read_staging(cfg, {}))
        return

    # The heads are taken from the fetch, the listed heads may be outdated
    git("fetch", "--quiet", "origin", *[f"+pull/{p['number']}/head:refs/staging/pull/{p['number']}" for p in prs])

    # Decide which commit of each pull request is staged
    statuses, picks, checks = {}, {}, {}
    for p in prs:
        n = p["number"]
        latest = p["head"] = git_out("rev-parse", f"refs/staging/pull/{n}")
        c = checks[n] = {"latest": latest}
        trusted = None
        with guarded(n):
            status = statuses[n] = Status(gh, cfg, n, p["author"]).load()
            trusted = gh.write_access(p["author"])
        if trusted is None:
            # Without an answer nothing is known to be approved
            c["state"] = "error"
            continue
        approved = (status.data.get("approved") or {}).get("sha")
        if trusted:
            picks[n] = latest
        elif not approved:
            c.update(state="unapproved", approve=latest, approve_note="no commit is approved yet")
        elif commit_available(approved):
            picks[n] = approved
            if approved != latest:
                if is_ancestor(approved, latest):
                    note = plural(count_commits(approved, latest), "new commit")
                else:
                    note = f"the branch was rewritten since {approved[:7]}"
                c.update(approve=latest, approve_note=f"{note}, [compare]({REPO_URL}/pull/{n}/files/{approved}..{latest})")
        else:
            c.update(state="missing", missing=approved, approve=latest,
                     approve_note=f"the approved commit {approved[:7]} no longer exists")

    # Pull requests that share commits beyond develop with another labeled pull request
    related = {n: [] for n in picks}
    for a in picks:
        for b in picks:
            if a < b and share_commits(picks[a], picks[b], base):
                related[a].append(b)
                related[b].append(a)

    # Merge in order of pull request number. Conflicts are attributed to
    # develop or to the pull requests merged before that touch the same files
    staged_files, conflicted_by = {}, {n: [] for n in picks}
    titles = {p["number"]: p["title"] for p in prs}
    # A changelog snippet that the changelog workflow rejects would fail the
    # whole deployment, so a pull request that adds one is left out
    for n, sha in picks.items():
        try:
            tree, files = merge(head, sha)
        except RuntimeError as error:
            print(error)
            checks[n].update(state="unmergeable", sha=sha)
            continue
        if files is None:
            invalid = snippet_errors(tree, head)
            if invalid:
                checks[n].update(state="snippet", sha=sha, snippets=invalid)
                continue
            trailer = f"Staged from {REPO_URL}/pull/{n} at {sha}"
            if related[n]:
                shares = ", ".join(f"#{o}" for o in related[n])
                head = git_out("commit-tree", tree, "-p", head, "-p", sha, "-m", f"Merge #{n}: {titles[n]}",
                               "-m", f"Merged instead of squashed because it shares commits with {shares}", "-m", trailer)
            else:
                head = git_out("commit-tree", tree, "-p", head, "-m", f"{titles[n]} (#{n})", "-m", trailer)
            staged_files[n] = set(git_out("diff", "--name-only", f"{base}...{sha}").splitlines())
            checks[n]["state"], checks[n]["sha"] = "clean", sha
            continue

        develop_files = merge(base, sha)[1]
        if develop_files is not None:
            cause, files = "develop", develop_files
        else:
            cause = [o for o, touched in staged_files.items() if touched & set(files)]
            for o in cause:
                conflicted_by[o].append(n)
        lines = conflict_lines(files)
        key = hashlib.sha1(json.dumps([cause, sorted(files), lines]).encode()).hexdigest()[:12]
        checks[n].update(state="conflict", sha=sha, conflict={"cause": cause, "files": sorted(files)[:MAX_LISTED], "lines": lines, "key": key})

    if mode == "stage":
        git("reset", "--quiet", "--hard", head)
    pushed = mode == "stage" and push
    if pushed:
        tip = push_staging(gh, cfg, checks)
    else:
        # After the status comments were read, so that the branch is not older
        others = load_unlisted(gh, cfg, checks)
        heads = {p["number"]: p["head"] for p in prs}
        on_branch = read_staging(cfg, heads)
        refresh_unlisted(gh, cfg, others, heads, on_branch)

    conflicts, snippets, unapproved, unmergeable = [], [], [], []
    for p in prs:
        n, c = p["number"], checks[p["number"]]
        c["conflicted_by"] = conflicted_by.get(n, [])
        url = f"{REPO_URL}/pull/{n}"
        with guarded(n):
            # Without the status comment that could not be read, a new one
            # would lose the approval and the history
            if n in statuses:
                staged = (staged_by_run(statuses[n], c["state"], c["sha"] if c["state"] == "clean" else None, tip) if pushed
                          else staged_now(statuses[n], *on_branch) if on_branch else None)
                url = report_check(gh, cfg, statuses[n], c, p["author"], staged)

        line = f"[#{n}]({REPO_URL}/pull/{n}): {p['title']}"
        if c.get("state") == "clean":
            summary.write(f"- Staged {line}\n" if mode == "stage" else f"- Merges cleanly {line}\n")
        elif c.get("state") == "conflict":
            conflicts.append(f"#{n} {p['title']}: {url}")
            summary.write(f"- Left out {line} due to a [merge conflict]({url})\n")
        elif c.get("state") == "snippet":
            snippets.append(f"#{n} {p['title']}: {url}")
            summary.write(f"- Left out {line} due to an [invalid changelog snippet]({url})\n")
        elif c.get("state") == "unmergeable":
            unmergeable.append(f"#{n} {p['title']}: {url}")
            summary.write(f"- Left out {line} because [git can not merge it]({url})\n")
        elif c.get("state") == "error":
            summary.write(f"- Left out {line} because GitHub did not answer, see the log of this run\n")
        else:
            unapproved.append(f"#{n} {p['title']}: {url}")
            summary.write(f"- Left out {line} because it has [no approved commit]({url})\n")
        print(f"#{n}: {c.get('state')}")

    annotate(conflicts, "merge conflict", "merge conflicts")
    annotate(snippets, "invalid changelog snippet", "invalid changelog snippets")
    annotate(unmergeable, "pull request that git can not merge", "pull requests that git can not merge")
    annotate(unapproved, "pull request without approved commit", "pull requests without approved commit")


def annotate(lines, singular, plural_text):
    if not lines:
        return
    title = f"{len(lines)} {singular if len(lines) == 1 else plural_text}"
    message = "%0A".join(line.replace("%", "%25") for line in lines)
    print(f"::warning title={title}::{message}")


def deploy(gh, cfg, result, staging, deployed_sha, previous, manual_by):
    """Records the outcome of a deployment on every pull request it concerns"""
    branch, label, t = cfg["branch"], cfg["label"], iso(now())
    if result == "success" and deployed_sha and commit_available(deployed_sha):
        # The same when the report is run again
        t = iso(parse_time(git_out("show", "--no-patch", "--format=%cI", deployed_sha)))
    deploy_branch = branch.replace("staging/", "deploy/", 1)
    live = git_request("ls-remote", "origin", f"refs/heads/{deploy_branch}").split("\t")[0]
    outdated = result == "success" and live not in ("", deployed_sha)
    if outdated:
        print(f"{deploy_branch} has a later deployment than the one of this report")
    staging = staging or fetch_staging(cfg)
    labeled = {p["number"]: p for p in gh.list_prs(label)}
    listed = {n: p["head"] for n, p in labeled.items()}
    included = included_prs(staging, listed)
    before = staged_prs(previous, pull_heads()) if previous and commit_available(previous) else {}

    def load(n):
        return Status(gh, cfg, n, labeled.get(n, {}).get("author")).load()

    def read_branch():
        # After the status comments were read, so that the branch is not older.
        # It may have been staged again since this deployment started
        tip = fetch_staging(cfg)
        return tip, included if tip == staging else included_prs(tip, listed) if tip else {}

    def report_again(n, attempt=0):
        status = load(n)
        report(n, status, *read_branch(), attempt)

    def report(n, status, tip, on_branch, attempt=0):
        if not status.id and n not in labeled:
            return
        fixes = missed_removal(gh, status) if n not in labeled else {}
        staged = staged_now(status, tip, on_branch)
        if staged != status.data.get("staged"):
            fixes["staged"] = staged
        data, notify, updates = {**status.data, **fixes}, None, {}
        deployed = data.get("deployed")
        # Reports can finish in any order and can be run again. This one may also
        # have been overtaken since it looked at the deploy branch
        reported = [(data.get(field) or {}).get("at", "") for field in ("deployed", "left_out")]
        later = max(reported + [period["to"] for period in data.get("history", [])]) > t
        # The merge ended the testing
        if data.get("final") == "merged" or outdated or result == "success" and later:
            pass
        elif result == "success":
            if n in included:
                sha = included[n]
                updates = close_period(data, t) if deployed and deployed["sha"] != sha else {}
                since = deployed["since"] if deployed and deployed["sha"] == sha else t
                updates.update(deployed={"sha": sha, "deploy_sha": deployed_sha, "at": t, "by": manual_by or None, "since": since, "run": RUN_ID},
                               failed=None, left_out=None)
            else:
                updates = {**close_period(data, t), "failed": None}
                if data.get("labeled"):
                    # From the stage run that made this deployment, the pull
                    # request may have changed since
                    state = deployed_state(status, staging, included)
                    reason = LEFT_OUT_REASONS.get(state, "it was not on the staging branch")
                    updates["left_out"] = {"reason": reason, "at": t, "run": RUN_ID}
                    if state == "conflict":
                        approver = (data.get("approved") or {}).get("by")
                        notify = (f"left-out:{staging}", [status.author, approver],
                                  "this pull request was left out of the deployment because of a merge conflict")
        # Not when this report was started again after a later deployment
        elif n in included and all((data.get(field) or {}).get("run", 0) <= RUN_ID for field in ("deployed", "left_out")):
            reason = "tests failed" if result == "tests" else "the deploy run failed"
            updates = {"failed": {"reason": reason, "at": t, "run": RUN_URL}}
        updates = {**fixes, **updates}
        if updates:
            status.save(updates, notify, attempt=attempt, again=partial(report_again, n))

    statuses = {}
    for n in sorted(set(included) | set(before) | set(labeled) | unlisted(gh, cfg, labeled)):
        with guarded(n):
            statuses[n] = load(n)
    tip, on_branch = read_branch()
    for n, status in statuses.items():
        with guarded(n):
            report(n, status, tip, on_branch)

    # Before the check, which computes its own fields again each time
    confirm_writes()

    # The next deployment moved, refresh the queue of all labeled pull requests
    check(gh, cfg)


def labels(gh, config):
    existing = {name.lower() for name in gh.labels()}
    for cfg in config:
        # An existing label is left alone so that manual edits are preserved
        if cfg["label"].lower() not in existing:
            gh.create_label(cfg["label"], cfg["color"], cfg["description"])
            print(f"Created label {cfg['label']}")


def workflow_cron(file):
    """The first schedule of a workflow, read with a regular expression
    because PyYAML is not guaranteed to be installed"""
    path = WORKFLOWS_PATH / file
    match = CRON_RE.search(path.read_text(encoding="utf-8"))
    if not match:
        raise ValueError(f"No schedule found in {path}")
    return match[1].strip()


def load_config():
    """The staging configuration. The display name is the label without its
    prefix and the schedules are read from the workflows so that they can not
    drift apart"""
    config = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    for cfg in config:
        cfg["name"] = cfg["label"].split(": ", 1)[-1]
        cfg["stage_cron"] = workflow_cron(cfg["stage_workflow"])
        cfg["deploy_cron"] = workflow_cron(cfg["deploy_workflow"])
    return config


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("command", choices=["stage", "check", "record", "deploy", "labels", "matrix"])
    parser.add_argument("branch", nargs="?")
    parser.add_argument("--push", action="store_true")
    parser.add_argument("--result", choices=["success", "tests", "failed"])
    parser.add_argument("--staging", default="")
    parser.add_argument("--deployed", default="")
    parser.add_argument("--previous", default="")
    parser.add_argument("--manual-by", default="")
    args = parser.parse_args(argv)

    config = load_config()
    gh = GitHub()
    if args.command == "labels":
        return labels(gh, config)
    if args.command == "matrix":
        event = load_event()
        print(json.dumps([c for c in config if relevant(c, *event)], separators=(",", ":")))
        return

    cfg = next((c for c in config if c["branch"] == args.branch), None)
    if cfg is None:
        parser.error(f"No label is configured for {args.branch} in {CONFIG_PATH}")

    if args.command == "stage":
        check(gh, cfg, "stage", args.push)
        # The next check computes the other fields again
        confirm_writes(only=("staged",))
    elif args.command == "check":
        check(gh, cfg, event=load_event())
    elif args.command == "record":
        name, event = load_event()
        try:
            record(gh, cfg, name, event)
        finally:
            # A merge is also recorded when removing its label fails
            confirm_writes()
    elif args.command == "deploy":
        if not args.result:
            parser.error("deploy requires --result")
        deploy(gh, cfg, args.result, args.staging, args.deployed, args.previous, args.manual_by)

    if failures:
        sys.exit("Not everything could be updated:\n" + "\n".join(failures))


if __name__ == "__main__":
    main()

#endregion
