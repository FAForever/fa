#!/usr/bin/env python3
"""Posts balance news to Discord and cross-posts balance idea issues to the
Discord balance forum.

Change news: a pull request with a balance label is announced in the balance
news channel when it is merged or labeled for testing on FAF Beta or FAF
Develop. The announcement quotes its balance changelog snippet and says which
deployment it is expected in. Later changes (new commits, a new title, another
testing label) are collected and posted as a one-line update that links back to
the announcement once the pull request has been quiet for a day. The
announcement itself is edited to the latest snippet. Merging or closing the
pull request is posted right away. Removing all testing labels stops the
updates; the next deployment news mentions it.

Deployment news: after a deployment of FAF Beta or FAF Develop, the balance
pull requests that it added, updated or dropped since the previous deployment,
and the commits pushed by hand to the staging branch that have a balance
snippet, are listed with links to their announcements.

Release news: after a deployment of FAF, the changes since the previous release
that have a balance label or a balance snippet are listed with links to their
announcements and to the patch notes. A release without any posts nothing.

Manual staging commits: commits pushed by hand to a staging branch are
announced in one post by the next hourly run, quoting their balance snippets.
Commits that are replaced before that run are not announced.

Balance ideas: an issue with the community interest label gets a post in the
balance forum. Its comments, closing, and reopening are posted in that thread.

The state of each pull request or issue lives in hidden metadata of a comment
by this workflow, which also links the Discord message.

Usage (staging branches and schedules are read like staging.py does):

    balance_news.py pr <number>
        Compare the pull request with its recorded state and post what changed,
        including its update once it has been quiet for a day.
    balance_news.py issue <number>
        Cross-post the issue to the forum, and its new comments, closing, or
        reopening to its thread.
    balance_news.py staging
        Announce commits pushed by hand to the staging branches.
    balance_news.py flush
        Start the pull request job of each pull request whose update is due.
    balance_news.py deployment <staging branch> --staging SHA --previous SHA
        Post the deployment news.
    balance_news.py release --staging SHA --previous SHA
        Post the release news.

Messages go to the webhooks in DISCORD_BALANCE_NEWS_WEBHOOK and
DISCORD_BALANCE_FORUM_WEBHOOK. Without the webhook, or outside GitHub Actions,
messages are printed and no comment is written.
"""

import argparse
import base64
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import staging  # noqa: E402  (shares the GitHub wrapper, schedules and git helpers)
from discord_markdown import cut, quote, to_blocks, to_discord  # noqa: E402
from staging import REPO, REPO_URL, STAGED_RE, encode, git_out, iso, next_cron, now, parse_time  # noqa: E402

NEWS_LABELS = ("balance: needs review", "balance: community interest")
IDEA_LABEL = "balance: community interest"
QUIET = timedelta(hours=float(os.environ.get("BALANCE_NEWS_QUIET_HOURS", "24")))
GUILD = os.environ.get("DISCORD_GUILD_ID", "197033481883222026")
MAX_MESSAGE = 2000
MAX_THREAD_NAME = 100
CHANGELOG_URL = "https://faforever.github.io/fa/changelog/"

MARKER = "<!-- balance-news -->"
DATA_RE = re.compile(r"<!-- balance-news-data: (\{.*?\}) -->", re.S)
SNIPPET_RE = re.compile(r"^changelog/snippets/balance\.[^/]+\.md$")
UNIT_RE = re.compile(r"\{%\s*unit\s+(\w+)\s*%\}\s*(.*?)\s*\{%\s*endunit\s*%\}", re.S)
TAG_RE = re.compile(r"\{%.*?%\}", re.S)
VERSION_RE = re.compile(r"^local Version = ['\"](\d+)['\"]", re.M)
MERGED_SUBJECT_RE = re.compile(r"\(#(\d+)\)$")

# The news is posted after the push to the deploy branch. The server deploys it
# after that, and could still fail
ROLLOUT = "usually available within 10 minutes"

# The commits pushed by hand to a staging branch that one post lists
MAX_COMMITS = 7

# A pull request that was merged longer ago is not announced any more, so that
# relabeling or editing an old one isn't news
MERGED_NEWS_AGE = timedelta(days=7)

# Discord: don't ping anyone named in a title, and don't unfurl GitHub links
NO_MENTIONS = {"parse": []}
SUPPRESS_EMBEDS = 1 << 2

# Discord's layout components, which a webhook can send without a bot. See
# https://docs.discord.com/developers/components/reference
IS_COMPONENTS = 1 << 15
TEXT, GALLERY, SEPARATOR, CONTAINER = 10, 12, 14, 17
MAX_COMPONENTS_TEXT = 4000
MAX_COMPONENTS = 40
MAX_GALLERY = 10
MAX_DESCRIPTION = 1024


#region Discord


def text_block(content):
    return {"type": TEXT, "content": content}


def shown(message):
    """The text of a message, which is either a string or has components"""
    if isinstance(message, str):
        return message
    lines = []
    for part in message["components"]:
        if part["type"] == TEXT:
            lines.append(part["content"])
        elif part["type"] == GALLERY:
            lines += [f"[media: {item['media']['url']}]" for item in part["items"]]
        elif part["type"] == CONTAINER:
            lines.append(shown(part))
    return "\n".join(lines)


class Discord:
    """Posts and edits messages of one webhook. Without a URL it prints them"""

    def __init__(self, url, name):
        self.url, self.name = url, name
        self.printed = []

    @property
    def live(self):
        return bool(self.url) and staging.LIVE

    def _request(self, method, url, body):
        data = json.dumps(body).encode("utf-8")
        for _ in range(5):
            request = urllib.request.Request(url, data=data, method=method, headers={
                "Content-Type": "application/json", "User-Agent": "FAForever-fa-balance-news"})
            try:
                with urllib.request.urlopen(request, timeout=30) as response:
                    text = response.read().decode("utf-8")
                    return json.loads(text) if text else None
            except urllib.error.HTTPError as error:
                if error.code != 429:
                    raise RuntimeError(f"Discord {method} failed: {error.code} {error.read().decode('utf-8', 'replace')}")
                time.sleep(float(json.loads(error.read() or b"{}").get("retry_after", 1)))
        raise RuntimeError(f"Discord {method} was rate limited five times")

    def _print(self, what, content):
        text = f"--- {self.name}: {what} ---\n{content}\n"
        self.printed.append((what, content))
        print(text, file=sys.stderr)
        summary = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a", encoding="utf-8") as f:
                f.write(f"#### {self.name}: {what}\n\n```\n{content}\n```\n\n")

    def post(self, content, thread_name=None, thread=None):
        """Posts a text, or a message with components. Returns (channel id, message
        id). A new forum post's channel is its thread"""
        if not self.live:
            self._print(f"new post{' in thread ' + thread if thread else ''}"
                        f"{' titled ' + repr(thread_name) if thread_name else ''}", shown(content))
            return None, None
        body = {"content": content, "flags": SUPPRESS_EMBEDS} if isinstance(content, str) else {
            **content, "flags": IS_COMPONENTS}
        body["allowed_mentions"] = NO_MENTIONS
        if thread_name:
            body["thread_name"] = thread_name[:MAX_THREAD_NAME]
        url = f"{self.url}?wait=true" + ("" if isinstance(content, str) else "&with_components=true") + (f"&thread_id={thread}" if thread else "")
        message = self._request("POST", url, body)
        return message["channel_id"], message["id"]

    def edit(self, message, content, thread=None):
        """Returns whether the message still exists for this webhook"""
        if not self.live:
            self._print(f"edit of {message}", content)
            return True
        url = f"{self.url}/messages/{message}" + (f"?thread_id={thread}" if thread else "")
        try:
            self._request("PATCH", url, {"content": content, "allowed_mentions": NO_MENTIONS})
        except RuntimeError as error:
            # Deleted by a moderator, or posted by a webhook that was replaced
            if "failed: 404" not in str(error):
                raise
            return False
        return True


def jump(channel, message=None):
    return f"https://discord.com/channels/{GUILD}/{channel}" + (f"/{message}" if message else "")


def stamp(t, style="f"):
    return f"<t:{int(t.timestamp())}:{style}>"


#endregion

#region State comment


def is_news_comment(comment):
    """Only at the start: the bot's other comments can quote text from a pull
    request, which could contain the marker"""
    return comment["user"]["login"] == staging.BOT and comment["body"].startswith(MARKER)


class State:
    """The comment of one pull request or issue that links its Discord message
    and holds the state in hidden metadata"""

    def __init__(self, gh, number):
        self.gh, self.number = gh, number
        self.id, self.data, self.comments = None, {}, []

    def load(self):
        self.comments = self.gh.comments(self.number)
        found = [c for c in self.comments if is_news_comment(c)]
        if found:
            comment = max(found, key=lambda c: c["id"])
            self.id = comment["id"]
            match = DATA_RE.search(comment["body"])
            self.data = json.loads(match.group(1)) if match else {}
        return self

    def save(self, updates, text, live):
        """Writes the comment only when the Discord message was really posted,
        so that a dry run never claims an announcement"""
        self.data.update(updates)
        body = f"{MARKER}\n<!-- balance-news-data: {encode(self.data)} -->\n{text}\n"
        if not live:
            print(f"--- Comment on #{self.number} ---\n{body}", file=sys.stderr)
            return
        if self.id:
            self.gh.edit_comment(self.id, body)
        else:
            self.id = self.gh.create_comment(self.number, body)["id"]


def news_comment(data):
    return (f"📣 Announced in the balance news channel on Discord: {jump(data['channel'], data['message'])}\n\n"
            f"Changes to this pull request are posted there {QUIET.total_seconds() / 3600:g} hours after "
            "it was last changed, while it's labeled for testing. Merging or closing it is posted right away.")


def forum_comment(data):
    return f"💬 Discussed in the balance forum on Discord: {jump(data['thread'])}"


#endregion

#region Messages


def render_snippet(text):
    """A changelog snippet as a Discord quote. Unit tags become the unit's name
    in bold with its blueprint id"""
    text = UNIT_RE.sub(lambda m: f"**{' '.join(m[2].split())}** ({m[1]})", text)
    text = TAG_RE.sub("", text).strip()
    return quote(to_discord(text, REPO))


def fit(head, quote, tail, more_url):
    """Joins the parts of a message, cutting the quote by whole lines so that the
    message fits Discord's limit"""
    parts = [p for p in (head, quote, tail) if p]
    message = "\n".join(parts)
    if len(message) <= MAX_MESSAGE:
        return message
    cut = f"> … [full snippet](<{more_url}>)"
    budget = MAX_MESSAGE - len(head) - len(tail) - len(cut) - 3
    lines, used = [], 0
    for line in quote.splitlines():
        if used + len(line) + 1 > budget:
            break
        lines.append(line)
        used += len(line) + 1
    return "\n".join(p for p in (head, "\n".join(lines + [cut]), tail) if p)


def next_deployment(cfg, after):
    """The first deployment that includes a change made at `after`: the stage
    run copies the change to the staging branch, the deployment after it ships it"""
    return next_cron(cfg["deploy_cron"], next_cron(cfg["stage_cron"], after))


def expected(config, status, testing, at):
    if status == "merged":
        times = sorted((next_deployment(c, at), c["name"]) for c in config)
        targets = ", ".join(f"{name} on {stamp(t)}" for t, name in times)
        return f"Merged: in {targets}, and live with the next release"
    if status == "closed":
        return "Closed without merging"
    by_label = {c["label"]: c for c in config}
    targets = [f"{by_label[l]['name']} on {stamp(next_deployment(by_label[l], at))}" for l in testing if l in by_label]
    return f"Testing: expected in {', '.join(targets)}" if targets else "Not labeled for testing"


def pr_url(number):
    return f"{REPO_URL}/pull/{number}"


def announcement(pr, config, status, testing, snippet, at, updated=None):
    head = f"**{pr['title']}** ([#{pr['number']}](<{pr_url(pr['number'])}>))\n{expected(config, status, testing, at)}"
    tail = f"-# Last updated {stamp(updated, 'R')}" if updated else ""
    return fit(head, render_snippet(snippet) if snippet else "", tail, f"{pr_url(pr['number'])}/files")


UPDATE_WORDS = {"commits": "new commits", "title": "new title", "testing": "testing labels changed",
                "snippet": "changelog snippet changed"}


def update_line(pr, data, config, status, testing, reasons, at):
    link = jump(data["channel"], data["message"])
    if status in ("merged", "closed"):
        what = expected(config, status, testing, at)
    else:
        changed = ", ".join(UPDATE_WORDS[r] for r in sorted(reasons)) or "updated"
        what = f"Updated ({changed}). {expected(config, status, testing, at)}"
    return f"**{pr['title']}** ([#{pr['number']}](<{pr_url(pr['number'])}>)) · {what} · [announcement]({link})"


#endregion

#region Pull requests


def pr_status(pr):
    return "merged" if pr.get("merged") or pr.get("merged_at") else ("closed" if pr["state"] == "closed" else "open")


def labels_of(pr):
    return [label["name"] for label in pr["labels"]]


def pr_snippet(gh, number):
    """The balance changelog snippets that the pull request adds or changes, read
    through the API at its latest commit. The code of the pull request is never
    checked out"""
    pages = gh._run(["api", "--paginate", "--slurp", f"repos/{REPO}/pulls/{number}/files?per_page=100"])
    files = [f for page in pages for f in page if SNIPPET_RE.match(f["filename"]) and f["status"] != "removed"]
    texts = []
    for f in sorted(files, key=lambda f: f["filename"]):
        content = gh.api(f["contents_url"].split("api.github.com/", 1)[-1])
        texts.append(base64_text(content["content"]))
    return "\n\n".join(t.strip() for t in texts)


def base64_text(data):
    return base64.b64decode(data).decode("utf-8")


def digest(text):
    return hashlib.sha256((text or "").encode("utf-8")).hexdigest()[:16]


def post_update(news, pr, data, config, status, testing, snippet, reasons, since, at):
    """Edits the announcement and posts the update that links to it. When the
    announcement is gone, posts it again instead. Returns the state to save"""
    if news.edit(data["message"], announcement(pr, config, status, testing, snippet, since, updated=at)):
        news.post(update_line(pr, data, config, status, testing, reasons, since))
        return {}
    channel, message = news.post(announcement(pr, config, status, testing, snippet, since))
    return {"channel": channel, "message": message}


def sync_pr(gh, news, config, number, at=None):
    """Compares a pull request with its recorded state and posts what is due"""
    at = at or now()
    pr = gh.api(f"repos/{REPO}/pulls/{number}")
    labels = labels_of(pr)
    if not any(label in labels for label in NEWS_LABELS):
        return "not news"
    status = pr_status(pr)
    testing = sorted(c["label"] for c in config if c["label"] in labels) if status == "open" else []
    state = State(gh, number).load()
    data = state.data
    # A merged pull request can be labeled or edited later, which doesn't change
    # the deployments it is in
    since = parse_time(pr["merged_at"]) if status == "merged" else at
    seen = {"head": pr["head"]["sha"], "title": pr["title"], "testing": testing, "status": status}

    if not data.get("message"):
        if status == "closed" or (status == "open" and not testing):
            return "not announced"
        if status == "merged" and at - since > MERGED_NEWS_AGE:
            return "not announced"
        snippet = pr_snippet(gh, number)
        channel, message = news.post(announcement(pr, config, status, testing, snippet, since))
        new = {**seen, "channel": channel, "message": message, "snippet": digest(snippet),
               "changed": iso(at), "pending": [], "announced": iso(at)}
        state.save(new, news_comment(new) if news.live else "", news.live)
        return "announced"

    if status != "open":
        # A pull request that was recorded as closed can still be merged: its
        # reopening isn't recorded when the merge follows before that job ran
        if data.get("status") in (status, "merged"):
            return "already final"
        snippet = pr_snippet(gh, number)
        posted = post_update(news, pr, data, config, status, testing, snippet, [], since, at)
        state.save({**seen, **posted, "pending": [], "changed": iso(at)}, news_comment({**data, **posted}), news.live)
        return status

    # Compared with the recorded fields, not the pending reasons, so that each
    # change restarts the quiet period, also one whose reason is already pending
    changed = set()
    if pr["head"]["sha"] != data.get("head"):
        changed.add("commits")
    if pr["title"] != data.get("title"):
        changed.add("title")
    if testing != data.get("testing"):
        changed.add("testing")
    reopened = data.get("status") != "open"
    if not changed and not reopened:
        return "unchanged"
    if not testing:
        # Removing the testing labels stops the updates, the next deployment
        # news says that it was dropped
        state.save({**seen, "pending": []}, news_comment(data), news.live)
        return "reopened" if reopened and not changed else "stopped"
    reasons = set(data.get("pending") or []) | changed
    state.save({**seen, "pending": sorted(reasons), "changed": iso(at)}, news_comment(data), news.live)
    return "pending"


def due(gh, at=None, unreadable=None):
    """The open pull requests whose update is due: announced, with a pending
    change, and quiet for long enough. Pull requests whose state can't be read
    are added to `unreadable`"""
    at = at or now()
    pages = gh._run(["api", "--paginate", "--slurp", f"repos/{REPO}/pulls?state=open&per_page=100"])
    numbers = []
    for pr in (p for page in pages for p in page):
        if not any(label in labels_of(pr) for label in NEWS_LABELS):
            continue
        try:
            data = State(gh, pr["number"]).load().data
        except (RuntimeError, ValueError) as error:
            if unreadable is not None:
                unreadable.append(pr["number"])
            print(f"::error::Could not read the news state of #{pr['number']}: {error}", file=sys.stderr)
            continue
        if (data.get("message") and data.get("pending") and data.get("status") == "open"
                and at - parse_time(data["changed"]) >= QUIET):
            numbers.append(pr["number"])
    return numbers


def run_flush(gh, at=None):
    """Starts the jobs of all updates that are due, then fails if the state of a
    pull request can't be read, so that a lasting problem is noticed"""
    unreadable = []
    started = dispatch(gh, due(gh, at, unreadable))
    if unreadable:
        raise RuntimeError(f"Could not read the news state of {', '.join(f'#{n}' for n in unreadable)}")
    return started


def dispatch(gh, numbers):
    """Starts the pull request job of each pull request, which posts its update.
    The update is posted there rather than here so that it runs in the same
    concurrency group as the events of that pull request, one after another"""
    failed = []
    for number in numbers:
        if not staging.LIVE:
            print(f"Would start the news job of #{number}", file=sys.stderr)
            continue
        try:
            gh.api(f"repos/{REPO}/actions/workflows/balance-news.yaml/dispatches", "POST",
                   {"ref": "develop", "inputs": {"pr": str(number)}})
        except RuntimeError as error:
            print(f"::error::Could not start the news job of #{number}: {error}", file=sys.stderr)
            failed.append(number)
    if failed:
        raise RuntimeError(f"Could not start the news jobs of {', '.join(f'#{n}' for n in failed)}")
    return numbers


def run_pr(gh, news, config, number, at=None):
    """The pull request job: records what changed, then posts the update if it
    is due"""
    at = at or now()
    result = sync_pr(gh, news, config, number, at)
    if result in ("not news", "not announced", "already final", "merged", "closed"):
        return result
    return "updated" if flush_pr(gh, news, config, number, at) else result


def flush_pr(gh, news, config, number, at):
    data = State(gh, number).load().data
    if not data.get("message") or not data.get("pending") or data.get("status") != "open":
        return False
    if at - parse_time(data["changed"]) < QUIET:
        return False
    # Read before the pull request, so that the comparison below also finds a
    # commit that was pushed while the snippet was read
    snippet = pr_snippet(gh, number)
    pr = gh.api(f"repos/{REPO}/pulls/{number}")
    state = State(gh, number).load()
    if pr_status(pr) != "open":
        return False
    testing = sorted(c["label"] for c in config if c["label"] in labels_of(pr))
    if (pr["head"]["sha"], pr["title"], testing) != (data.get("head"), data.get("title"), data.get("testing")):
        # Changed since sync_pr recorded it. The job of that change comes next
        # and restarts the quiet period
        return False
    reasons = set(data["pending"])
    if digest(snippet) != data.get("snippet"):
        reasons.add("snippet")
    # The deployment that the change makes it into follows from when it was made,
    # not from when the quiet period ended
    since = parse_time(data["changed"])
    posted = post_update(news, pr, data, config, "open", testing, snippet, reasons, since, at)
    state.save({**posted, "pending": [], "snippet": digest(snippet)}, news_comment({**state.data, **posted}), news.live)
    return True


#endregion

#region Staging branches


def log_commits(*args):
    """(sha, message) of the commits of a first parent `git log`. Separated by
    NUL, the only character that a commit message can't contain"""
    log = git_out("log", "-z", "--first-parent", "--format=%H%n%B", *args)
    return [(sha, message.strip()) for sha, _, message in (e.partition("\n") for e in log.split("\0")) if sha]


def subject_of(message):
    return message.split("\n", 1)[0].strip()


def manual_commits(after, exclude):
    """Commits of `after` that are not in any of `exclude` and were not made by
    the stage workflow, oldest first"""
    excluded = [f"^{ref}" for ref in exclude if ref and set(ref) != {"0"} and staging.commit_available(ref)]
    # First parent only: a staging merge commit's other parent is the pull
    # request's own history, which was not pushed by hand
    commits = []
    for sha, message in log_commits("--reverse", "--no-merges", after, *excluded):
        if not STAGED_RE.search(message):
            commits.append({"sha": sha, "title": subject_of(message) or sha[:7]})
    return commits


def snippet_names(sha):
    names = git_out("diff-tree", "--no-commit-id", "--name-only", "--diff-filter=AM", "-r", "--root", sha).split()
    return {n for n in names if SNIPPET_RE.match(n)}


def commit_snippet(sha):
    return "\n\n".join(git_out("show", f"{sha}:{n}").strip() for n in sorted(snippet_names(sha)))


def pushed_snippets(commits):
    """The balance snippets that the commits add or change, as they are at the
    newest one, so without earlier versions and removed snippets"""
    newest = commits[-1]["sha"]
    kept = set(git_out("ls-tree", "-r", "--name-only", newest, "--", "changelog/snippets").splitlines())
    names = set().union(*(snippet_names(c["sha"]) for c in commits)) & kept
    return "\n\n".join(git_out("show", f"{newest}:{n}").strip() for n in sorted(names))


def commit_url(sha):
    return f"{REPO_URL}/commit/{sha}"


def announce_staging(gh, news, cfg, at=None):
    """Announces the commits pushed by hand to a staging branch that were not
    announced yet, in one post. Runs on the schedule from develop rather than on
    the push, whose workflow would come from the staging branch, which includes
    the staged pull requests. A comment on the newest commit records that it and
    the commits below it were announced for this branch. When a force push
    removes that commit, the commits that are left are announced again"""
    at = at or now()
    ref = f"origin/{cfg['branch']}"
    if not staging.commit_available(ref):
        return []
    commits = []
    for commit in reversed(manual_commits(ref, ["origin/develop"])):
        comments = gh.api(f"repos/{REPO}/commits/{commit['sha']}/comments") or []
        if any(is_news_comment(c) and f"`{cfg['branch']}`" in c["body"] for c in comments):
            break
        commits.insert(0, commit)
    if not commits:
        return []
    newest = commits[-1]["sha"]
    rows = [f"**{fit_title(c['title'])}** ([`{c['sha'][:7]}`](<{commit_url(c['sha'])}>))" for c in commits[-MAX_COMMITS:]]
    if len(commits) > MAX_COMMITS:
        rows.insert(0, f"{staging.plural(len(commits) - MAX_COMMITS, 'older commit')}, and:")
    # The stage run replaces the branch, so the scheduled deployment after it
    # doesn't include them
    restaged = stamp(next_cron(cfg["stage_cron"], at))
    head = "\n".join(rows + [f"Pushed to {cfg['branch']} by hand: only in {cfg['name']} if it's deployed before the "
                             f"branch is staged again on {restaged}"])
    snippets = pushed_snippets(commits)
    changes = f"{REPO_URL}/compare/{git_out('rev-parse', commits[0]['sha'] + '^')}...{newest}"
    tail = f"[All changes](<{changes}>)" if len(commits) > 1 else ""
    channel, message = news.post(fit(head, render_snippet(snippets) if snippets else "", tail, changes))
    if news.live:
        gh.api(f"repos/{REPO}/commits/{newest}/comments", "POST",
               {"body": f"{MARKER}\n📣 Announced for `{cfg['branch']}` in the balance news channel on Discord: "
                        f"{jump(channel, message)}"})
    return [c["sha"] for c in commits]


def fit_title(title, limit=100):
    return title if len(title) <= limit else f"{title[:limit - 1]}…"


def staged_in(sha):
    """{pull request: head commit} of the commits that the stage workflow made
    on top of develop. Unlike staging.staged_prs, commits pushed by hand on top
    don't hide them"""
    found = {}
    for _, message in log_commits(sha, "^origin/develop"):
        match = STAGED_RE.search(message)
        if match:
            found.setdefault(int(match[1]), match[2])
    return found


def develop_base(sha):
    """The develop commit that a staging or deployment commit was built on.
    Develop is never force pushed, so it is the merge base with develop"""
    return git_out("merge-base", sha, "origin/develop") or None


def available(sha):
    """Only for a full commit hash: the workflows pass another text when they
    couldn't look up the previous deployment, which could be the name of a tag"""
    return bool(re.fullmatch(r"[0-9a-f]{40}", sha)) and staging.commit_available(sha)


def deployment_news(gh, news, cfg, staging_sha, previous, at=None):
    """Posts what changed for balance since the previous deployment"""
    at = at or now()
    if previous and not available(previous):
        # Comparing with nothing would report every staged pull request as new
        raise RuntimeError(f"The previous deployment {previous} is not available, no news is posted")
    have_previous = bool(previous)
    included = staged_in(staging_sha)
    before = staged_in(previous) if have_previous else {}

    merged = {}
    new_base = develop_base(staging_sha)
    old_base = develop_base(previous) if have_previous else None
    if new_base and old_base and new_base != old_base:
        for sha, message in log_commits(f"{old_base}..{new_base}"):
            match = MERGED_SUBJECT_RE.search(subject_of(message))
            if match:
                merged[int(match[1])] = sha

    rows = []
    for number in sorted(set(included) | set(before) | set(merged)):
        if number in included and before.get(number) == included[number]:
            continue
        if number in merged:
            kind = "Merged"
        elif number not in included:
            kind = "Dropped"
        elif number in before:
            kind = "Updated"
        else:
            kind = "New"
        pr = gh.api(f"repos/{REPO}/pulls/{number}")
        if not any(label in labels_of(pr) for label in NEWS_LABELS):
            continue
        data = State(gh, number).load().data
        link = f" · [announcement]({jump(data['channel'], data['message'])})" if data.get("message") else ""
        rows.append(f"- {kind}: {pr['title']} ([#{number}](<{pr_url(number)}>)){link}")

    exclude = [previous if have_previous else None, "origin/develop"]
    for commit in manual_commits(staging_sha, exclude):
        if commit_snippet(commit["sha"]):
            rows.append(f"- Pushed by hand: {fit_title(commit['title'])} ([`{commit['sha'][:7]}`](<{commit_url(commit['sha'])}>))")

    if not rows:
        return []
    name = cfg["deploy_workflow"].removeprefix("deploy-").removesuffix(".yaml")
    head = (f"**{cfg['name']} is being updated** {stamp(at)}, {ROLLOUT}. "
            "Balance changes since the last deployment:")
    tail = f"[Full changelog](<{CHANGELOG_URL}{name}>)"
    post_rows(news, head, rows, tail)
    return rows


def post_rows(news, head, rows, tail):
    """Posts a list, split over several messages where it exceeds Discord's limit"""
    messages, current = [], head
    for row in rows:
        if len(current) + len(row) + len(tail) + 2 > MAX_MESSAGE:
            messages.append(current)
            current = ""
        current = f"{current}\n{row}" if current else row
    messages.append(f"{current}\n{tail}")
    for message in messages:
        news.post(message)


def release_commits(new, old):
    """The commits of `new` that are not in `old`, oldest first, as (sha, title,
    pull request or None)"""
    commits = []
    for sha, message in log_commits("--reverse", new, f"^{old}"):
        title = subject_of(message)
        match = MERGED_SUBJECT_RE.search(title)
        commits.append((sha, title[:match.start()].strip() if match else title, int(match[1]) if match else None))
    return commits


def release_news(gh, news, released, previous):
    """Posts the balance changes of a live release: the commits since the
    previous release that have a balance snippet or whose pull request has a
    balance label. Either one can be missing on a balance change"""
    if not available(previous):
        raise RuntimeError(f"The previous release {previous or '(none)'} is not available, no news is posted")
    # A hotfix can ship a commit that was cherry-picked from develop, which the
    # next release contains again as a different commit
    shipped = {number for _, _, number in release_commits(previous, released) if number}
    rows = []
    for sha, title, number in release_commits(released, previous):
        if number in shipped:
            continue
        # A pull request's title has at most 256 characters, a commit's any number
        title = fit_title(title, 256)
        if not commit_snippet(sha):
            if not number or not any(label in labels_of(gh.api(f"repos/{REPO}/pulls/{number}")) for label in NEWS_LABELS):
                continue
        if not number:
            rows.append(f"- {title} ([`{sha[:7]}`](<{commit_url(sha)}>))")
            continue
        data = State(gh, number).load().data
        link = f" · [announcement]({jump(data['channel'], data['message'])})" if data.get("message") else ""
        rows.append(f"- {title} ([#{number}](<{pr_url(number)}>)){link}")
    if not rows:
        return []
    version = VERSION_RE.search(git_out("show", f"{released}:lua/version.lua"))[1]
    post_rows(news, f"**Game version {version} is being released**, {ROLLOUT}. Balance changes:", rows,
              f"[Patch notes](<{CHANGELOG_URL}{version}#balance>)")
    return rows


#endregion

#region Issues


# In GitHub's colors
CLOSED = {"completed": ("🟣 Closed as completed", 0x8957E5), "not_planned": ("⚪ Closed as not planned", 0x6E7681),
          "duplicate": ("⚪ Closed as duplicate", 0x6E7681)}
REOPENED = ("🟢 Reopened", 0x238636)


def profile(user):
    return f"[@{user['login']}](<{user['html_url']}>)"


def forum_message(user, head, text, url, tail):
    """A message with the name and picture of a GitHub user, and their text with
    its images and videos in place"""
    more = f"[… more on GitHub](<{url}>)"
    parts, room = [], MAX_COMPONENTS_TEXT - len(head) - len(tail) - 2
    blocks = to_blocks(text, REPO)
    for i, block in enumerate(blocks):
        # Leaves room for the head, `more`, the separator and the tail. A gallery
        # with its items counts as one component
        full = len(parts) >= MAX_COMPONENTS - 4
        limit = room if i == len(blocks) - 1 else room - len(more)
        if full or (isinstance(block, str) and len(block) > limit):
            # A few words of a paragraph aren't worth showing
            cuts = not full and room - len(more) > 200
            parts.append(text_block(cut(block, min(room, len(block) - 1), more) if cuts else more))
            break
        if isinstance(block, str):
            parts.append(text_block(block))
            room -= len(block)
        else:
            parts.append({"type": GALLERY, "items": [
                {"media": {"url": media}, **({"description": alt[:MAX_DESCRIPTION]} if alt else {})}
                for media, alt in block[:MAX_GALLERY]]})
    if parts and parts[0]["type"] == TEXT:
        parts[0] = text_block(f"{head}\n{parts[0]['content']}")
    else:
        parts.insert(0, text_block(head))
    # Discord refuses webhook names that contain these
    name = re.sub("discord|clyde", lambda m: m[0][0] + "*" + m[0][2:], user["login"], flags=re.I)
    return {"username": f"{name} (GitHub)", "avatar_url": user["avatar_url"],
            "components": [*parts, {"type": SEPARATOR}, text_block(tail)]}


def idea_message(issue):
    url = issue["html_url"]
    return forum_message(issue["user"], f"[GitHub issue #{issue['number']}](<{url}>)", issue.get("body"), url,
                         f"-# Cross-posted from GitHub: @{issue['user']['login']} doesn't see replies here. "
                         f"[Comment on the issue](<{url}>) to reach them.")


def comment_message(comment):
    url = comment["html_url"]
    return forum_message(comment["user"], f"[Commented on GitHub](<{url}>)", comment["body"], url,
                         f"-# Cross-posted from GitHub: @{comment['user']['login']} doesn't see replies here. "
                         f"[Reply on the issue](<{url}>) to reach them.")


def state_message(issue):
    by = ""
    what, color = REOPENED
    if issue["state"] == "closed":
        what, color = CLOSED.get(issue.get("state_reason"), ("🟣 Closed", 0x8957E5))
        by = f" by {profile(issue['closed_by'])}" if issue.get("closed_by") else ""
    return {"components": [{"type": CONTAINER, "accent_color": color, "components": [
        text_block(f"### {what}\n[GitHub issue #{issue['number']}](<{issue['html_url']}>){by}")]}]}


def sync_issue(gh, forum, number):
    """Compares an issue with its recorded state and posts what is missing in its
    thread: the comments after the last cross-posted one, then its closing or
    reopening. The state is saved after each message, so that a run that fails
    repeats at most the message it failed at. Later edits of the issue and its
    comments are not posted, the messages link to them"""
    issue = gh.api(f"repos/{REPO}/issues/{number}")
    if "pull_request" in issue or IDEA_LABEL not in labels_of(issue):
        return "not an idea"
    state = State(gh, number).load()
    data = state.data
    result = []
    if not data.get("thread"):
        if issue["state"] != "open":
            return "closed"
        thread, _ = forum.post(idea_message(issue), thread_name=issue["title"])
        new = {"thread": thread, "state": "open", "comment": 0}
        state.save(new, forum_comment(new) if forum.live else "", forum.live)
        result.append("posted")
    for comment in sorted(state.comments, key=lambda c: c["id"]):
        # Also skips the comment of this workflow
        if comment["id"] <= data.get("comment", 0) or comment["user"]["type"] == "Bot":
            continue
        forum.post(comment_message(comment), thread=data["thread"])
        state.save({"comment": comment["id"]}, forum_comment(data), forum.live)
        result.append(f"comment {comment['id']}")
    if issue["state"] != data.get("state"):
        forum.post(state_message(issue), thread=data["thread"])
        state.save({"state": issue["state"]}, forum_comment(data), forum.live)
        result.append(issue["state"])
    return ", ".join(result) or "unchanged"


#endregion


def item_number(text):
    """The number of a pull request or issue. Only as GitHub writes it, because
    the workflow names the concurrency group after the text"""
    if not re.fullmatch(r"[1-9][0-9]*", text or ""):
        raise ValueError(f"Not a pull request or issue number: {text!r}")
    return int(text)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("command", choices=["pr", "issue", "staging", "flush", "deployment", "release"])
    parser.add_argument("target", nargs="?")
    parser.add_argument("--staging", default="")
    parser.add_argument("--previous", default="")
    args = parser.parse_args(argv)

    config = staging.load_config()
    gh = staging.GitHub()
    news = Discord(os.environ.get("DISCORD_BALANCE_NEWS_WEBHOOK", ""), "Balance news")
    forum = Discord(os.environ.get("DISCORD_BALANCE_FORUM_WEBHOOK", ""), "Balance forum")

    if args.command == "pr":
        print(run_pr(gh, news, config, item_number(args.target)))
    elif args.command == "issue":
        print(sync_issue(gh, forum, item_number(args.target)))
    elif args.command == "flush":
        print(run_flush(gh))
    elif args.command == "staging":
        print({c["branch"]: announce_staging(gh, news, c) for c in config})
    elif args.command == "release":
        print(release_news(gh, news, args.staging, args.previous))
    else:
        cfg = next((c for c in config if c["branch"] == args.target), None)
        if cfg is None:
            parser.error(f"No label is configured for {args.target}")
        print(deployment_news(gh, news, cfg, args.staging, args.previous))


if __name__ == "__main__":
    main()
