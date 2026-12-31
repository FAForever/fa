#!/usr/bin/env python3
"""Posts balance news to Discord and cross-posts balance idea issues to the
Discord balance forum.

Change news: a pull request with a balance label is announced in the balance
news channel when it is merged or labeled for testing on FAF Beta or FAF
Develop. The announcement quotes its balance changelog snippet and says which
deployment it is expected in. Later changes (new commits, a new title, another
testing label) are collected and posted as a short update that links to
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
from discord_markdown import cut, to_blocks  # noqa: E402
from staging import REPO, REPO_URL, STAGED_RE, encode, git_out, iso, next_cron, now, parse_time  # noqa: E402

NEWS_LABELS = ("balance: needs review", "balance: community interest")
IDEA_LABEL = "balance: community interest"
QUIET = timedelta(hours=float(os.environ.get("BALANCE_NEWS_QUIET_HOURS", "24")))
GUILD = os.environ.get("DISCORD_GUILD_ID", "197033481883222026")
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

# Discord: don't ping anyone named in a title
NO_MENTIONS = {"parse": []}

# Discord's layout components, which a webhook can send without a bot. See
# https://docs.discord.com/developers/components/reference
IS_COMPONENTS = 1 << 15
TEXT, GALLERY, SEPARATOR, CONTAINER = 10, 12, 14, 17
MAX_COMPONENTS_TEXT = 4000
MAX_COMPONENTS = 40
MAX_GALLERY = 10
MAX_DESCRIPTION = 1024

# The edge of a box says what kind of news it is, a circle before a name which version
# of the game. News about one version has its color at the edge, which is the one of
# its testing label
VERSIONS = {"Testing: FAF Beta": ("🟡", 0xFBCA04), "Testing: FAF Develop": ("🟢", 0x0E8A16)}
LIVE_SYMBOL = "🟣"
UPDATE_COLOR, MERGED_COLOR, CLOSED_COLOR = 0x1F6FEB, 0x8957E5, 0xDA3633
SECTIONS = {"New": "🆕", "Updated": "🔄", "Removed": "❌", "Merged": LIVE_SYMBOL}


#region Discord


def text_block(content):
    return {"type": TEXT, "content": content}


def box(color, parts):
    return {"type": CONTAINER, "components": parts, **({} if color is None else {"accent_color": color})}


def count(parts):
    """How many components they are to Discord. It counts a gallery as one"""
    return sum(1 + len(part.get("components", [])) for part in parts)


def layout(blocks, room, most, more, in_box=False):
    """The blocks of `to_blocks` as at most `most` components with at most `room`
    characters. When they don't fit, the last one is the text `more`. A box can't
    contain a box, so there a table is only separated by lines"""
    parts, line = [], {"type": SEPARATOR}
    for i, block in enumerate(blocks):
        limit = room if i == len(blocks) - 1 else room - len(more)
        # One is kept for `more`
        left = most - count(parts) - 1
        if left < (3 if isinstance(block, tuple) else 1):
            return [*parts, text_block(more)]
        if isinstance(block, list):
            parts.append({"type": GALLERY, "items": [
                {"media": {"url": media}, **({"description": alt[:MAX_DESCRIPTION]} if alt else {})}
                for media, alt in block[:MAX_GALLERY]]})
            continue
        if isinstance(block, str):
            if len(block) > limit:
                # A few words of a paragraph aren't worth showing
                cuts = room - len(more) > 200
                return [*parts, text_block(cut(block, min(room, len(block) - 1), more) if cuts else more)]
            parts.append(text_block(block))
            room -= len(block)
            continue
        rows, fits = list(block), len("\n\n".join(block)) <= limit
        while not fits and rows and len("\n\n".join(rows)) > room - len(more):
            rows.pop()
        if rows:
            text = "\n\n".join(rows)
            room -= len(text)
            # Lines between the rows, unless there are too many of them
            texts = [text_block(row) for row in rows] if 2 * len(rows) + 1 <= left else [text_block(text)]
            table = [part for row in texts for part in (line, row)][1:]
            if in_box:
                parts += [*([line] if parts and parts[-1] != line else []), *table, line]
            else:
                parts.append(box(None, table))
        if not fits:
            return [*parts, text_block(more)]
    return parts


def shown(message):
    """The text of a message"""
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

    def post(self, message, thread_name=None, thread=None):
        """Returns (channel id, message id). A new forum post's channel is its thread"""
        if not self.live:
            self._print(f"new post{' in thread ' + thread if thread else ''}"
                        f"{' titled ' + repr(thread_name) if thread_name else ''}", shown(message))
            return None, None
        body = {**message, "flags": IS_COMPONENTS, "allowed_mentions": NO_MENTIONS}
        if thread_name:
            body["thread_name"] = thread_name[:MAX_THREAD_NAME]
        url = f"{self.url}?wait=true&with_components=true" + (f"&thread_id={thread}" if thread else "")
        posted = self._request("POST", url, body)
        return posted["channel_id"], posted["id"]

    def edit(self, message_id, message):
        """Returns whether the message still exists for this webhook"""
        if not self.live:
            self._print(f"edit of {message_id}", shown(message))
            return True
        try:
            # Without the content of a message from before this used components
            self._request("PATCH", f"{self.url}/messages/{message_id}?with_components=true", {
                "content": None, **message, "flags": IS_COMPONENTS, "allowed_mentions": NO_MENTIONS})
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
    return (f"📣 Announced in the [balance news channel on Discord]({jump(data['channel'], data['message'])}).\n\n"
            f"Changes to this pull request are posted there {QUIET.total_seconds() / 3600:g} hours after "
            "it was last changed, while it's labeled for testing. Merging or closing it is posted right away.")


def forum_comment(data):
    return f"💬 Issue discussion is synced to a [balance forum post on Discord]({jump(data['thread'])})."


#endregion

#region Messages


def snippet_blocks(text):
    """A changelog snippet for `layout`. Unit tags become the unit's name in bold
    with its blueprint id"""
    def unit(m):
        # The tag can be inside bold text
        bold = "" if m.string[m.string.rfind("\n", 0, m.start()) + 1:m.start()].count("**") % 2 else "**"
        return f"{bold}{' '.join(m[2].split())}{bold} ({m[1]})"
    text = UNIT_RE.sub(unit, text or "")
    return to_blocks(TAG_RE.sub("", text), REPO)


def news_message(color, head, snippet, tail, more_url):
    """A box with the head, the changelog snippet, and the tail"""
    parts = layout(snippet_blocks(snippet), MAX_COMPONENTS_TEXT - len(head) - len(tail), MAX_COMPONENTS - 5,
                   f"[… full changelog](<{more_url}>)", in_box=True)
    line = {"type": SEPARATOR}
    if parts and parts[-1] == line:
        parts.pop()
    return {"components": [box(color, [text_block(head), *([line, *parts] if parts else []),
                                       *([line, text_block(tail)] if tail else [])])]}


def next_deployment(cfg, after):
    """The first deployment that includes a change made at `after`: the stage
    run copies the change to the staging branch, the deployment after it ships it"""
    return next_cron(cfg["deploy_cron"], next_cron(cfg["stage_cron"], after))


def version(cfg):
    return f"{VERSIONS[cfg['label']][0]} {cfg['name']}"


def status_line(config, status, testing, at, tested=""):
    """The status, and since when each version has the change"""
    if status == "closed":
        return "Closed" + (f"\n{tested}" if tested else "")
    versions = [f"{version(c)} from {stamp(next_deployment(c, at))}"
                for c in config if status == "merged" or c["label"] in testing]
    if status == "merged":
        return f"Merged: {', '.join(versions)}, {LIVE_SYMBOL} live game from the next release"
    return f"Testing: {', '.join(versions)}" if versions else "Not in testing"


def tested_line(config, comments, until):
    """For how long each version had a pull request, from the status comments of
    staging.py, which list the tested commits. A deployment that is still live is
    counted until the pull request was closed"""
    tested = []
    for cfg in config:
        found = [c for c in comments if c["user"]["login"] == staging.BOT and c["body"].startswith(staging.status_marker(cfg))]
        match = staging.DATA_RE.search(max(found, key=lambda c: c["id"])["body"]) if found else None
        if not match:
            continue
        data = json.loads(match[1])
        periods = [(p["from"], p["to"]) for p in data.get("history", [])]
        if data.get("deployed") and data["deployed"]["since"] < iso(until):
            periods.append((data["deployed"]["since"], iso(until)))
        seconds = sum((parse_time(end) - parse_time(start)).total_seconds() for start, end in periods)
        if seconds:
            url = max(found, key=lambda c: c["id"])["html_url"]
            tested.append(f"{version(cfg)} for [{staging.duration(seconds)}](<{url}>)")
    return f"Tested: {', '.join(tested)}" if tested else "Never deployed for testing"


def color_of(status, testing):
    if status != "open":
        return MERGED_COLOR if status == "merged" else CLOSED_COLOR
    # FAF Beta is first, because the balance team tests there
    return next((color for label, (_, color) in VERSIONS.items() if label in testing), UPDATE_COLOR)


def pr_url(number):
    return f"{REPO_URL}/pull/{number}"


def pr_name(number, title, data=None):
    """The title with its links: the announcement, which Discord shows as a button
    with the channel's name, and the pull request"""
    link = f"{jump(data['channel'], data['message'])}, " if data and data.get("message") else ""
    return f"{title} ({link}[#{number}](<{pr_url(number)}>))"


def announcement(pr, config, status, testing, snippet, at, updated=None, tested=""):
    return news_message(color_of(status, testing), f"{pr_name(pr['number'], '**' + pr['title'] + '**')}\n"
                        f"Status - {status_line(config, status, testing, at, tested)}", snippet,
                        f"-# Last updated {stamp(updated, 'R')}" if updated else "", f"{pr_url(pr['number'])}/files")


def update_message(pr, data, config, status, testing, reasons, at, commits="", tested=""):
    changes = []
    if "snippet" in reasons:
        changes.append(f"[new changelog]({jump(data['channel'], data['message'])})")
    if "commits" in reasons:
        changes.append(f"[new commits](<{commits}>)")
    if "title" in reasons:
        old = (data.get("shown") or {}).get("title")
        changes.append(f'title changed from "{old}" to "{pr["title"]}"' if old else "new title")
    lines = [pr_name(pr["number"], f"**{pr['title']}**", data), *([f"Updated: {', '.join(changes)}"] if changes else [])]
    if status != "open" or "testing" in reasons:
        lines.append(status_line(config, status, testing, at, tested))
    return {"components": [box(UPDATE_COLOR if status == "open" else color_of(status, testing), [text_block("\n".join(lines))])]}


def commits_url(gh, number, old, new):
    """The changes of the new commits only. The page of the pull request can't show
    them after a force push, which removes the old commit from it"""
    if not old:
        return f"{pr_url(number)}/commits"
    try:
        added = gh.api(f"repos/{REPO}/compare/{old}...{new}?per_page=1")["status"] == "ahead"
    except RuntimeError:
        added = False
    return f"{pr_url(number)}/files/{old}..{new}" if added else f"{REPO_URL}/compare/{old}..{new}"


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


def post_update(news, pr, data, config, status, testing, snippet, reasons, since, at, commits="", tested=""):
    """Edits the announcement and posts the update that links to it. When the
    announcement is gone, posts it again instead. Returns the state to save"""
    shown = {"shown": shown_state(pr, testing)}
    if news.edit(data["message"], announcement(pr, config, status, testing, snippet, since, at, tested)):
        news.post(update_message(pr, data, config, status, testing, reasons, since, commits, tested))
        return shown
    channel, message = news.post(announcement(pr, config, status, testing, snippet, since, tested=tested))
    return {**shown, "channel": channel, "message": message}


def shown_state(pr, testing):
    """What the channel says about a pull request, to compare the next update with"""
    return {"head": pr["head"]["sha"], "title": pr["title"], "testing": testing}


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
        new = {**seen, "channel": channel, "message": message, "snippet": digest(snippet), "shown": shown_state(pr, testing),
               "changed": iso(at), "pending": [], "announced": iso(at)}
        state.save(new, news_comment(new) if news.live else "", news.live)
        return "announced"

    if status != "open":
        # A pull request that was recorded as closed can still be merged: its
        # reopening isn't recorded when the merge follows before that job ran
        if data.get("status") in (status, "merged"):
            return "already final"
        snippet = pr_snippet(gh, number)
        tested = tested_line(config, state.comments, parse_time(pr["closed_at"])) if status == "closed" else ""
        posted = post_update(news, pr, data, config, status, testing, snippet, [], since, at, tested=tested)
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
    shown, current = data.get("shown"), shown_state(pr, testing)
    names = {"head": "commits", "title": "title", "testing": "testing"}
    reasons = {names[key] for key in names if current[key] != shown[key]} if shown else set(data["pending"])
    if digest(snippet) != data.get("snippet"):
        reasons.add("snippet")
    if not reasons:
        # Everything was changed back
        state.save({"pending": []}, news_comment(state.data), news.live)
        return False
    commits = commits_url(gh, number, shown and shown["head"], current["head"]) if "commits" in reasons else ""
    # The deployment that the change makes it into follows from when it was made,
    # not from when the quiet period ended
    since = parse_time(data["changed"])
    posted = post_update(news, pr, data, config, "open", testing, snippet, reasons, since, at, commits)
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
    head = "\n".join(rows + [f"Status - Testing: {version(cfg)}, only if it's deployed before {restaged}"])
    snippets = pushed_snippets(commits)
    changes = f"{REPO_URL}/compare/{git_out('rev-parse', commits[0]['sha'] + '^')}...{newest}"
    tail = f"[All changes](<{changes}>)" if len(commits) > 1 else ""
    channel, message = news.post(news_message(VERSIONS[cfg["label"]][1], head, snippets, tail, changes))
    if news.live:
        gh.api(f"repos/{REPO}/commits/{newest}/comments", "POST",
               {"body": f"{MARKER}\n📣 Announced for `{cfg['branch']}` in the [balance news channel on "
                        f"Discord]({jump(channel, message)})."})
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

    sections = {kind: [] for kind in SECTIONS}
    for number in sorted(set(included) | set(before) | set(merged)):
        if number in included and before.get(number) == included[number]:
            continue
        if number in merged:
            kind = "Merged"
        elif number not in included:
            kind = "Removed"
        elif number in before:
            kind = "Updated"
        else:
            kind = "New"
        pr = gh.api(f"repos/{REPO}/pulls/{number}")
        if not any(label in labels_of(pr) for label in NEWS_LABELS):
            continue
        data = State(gh, number).load().data
        sections[kind].append(f"- {pr_name(number, pr['title'], data)}")

    exclude = [previous if have_previous else None, "origin/develop"]
    for commit in manual_commits(staging_sha, exclude):
        if commit_snippet(commit["sha"]):
            sections["New"].append(f"- {fit_title(commit['title'])} ([`{commit['sha'][:7]}`](<{commit_url(commit['sha'])}>))")

    sections = {f"{SECTIONS[kind]} {kind}:": rows for kind, rows in sections.items() if rows}
    if not sections:
        return {}
    name = cfg["deploy_workflow"].removeprefix("deploy-").removesuffix(".yaml")
    head = (f"**{cfg['name']} is being updated** {stamp(at)}, {ROLLOUT}. "
            "Balance changes since the last deployment:")
    tail = f"[Full changelog](<{CHANGELOG_URL}{name}>)"
    post_sections(news, VERSIONS[cfg["label"]][1], head, sections, tail)
    return sections


def post_sections(news, color, head, sections, tail):
    """Posts lists with their headings, split over several messages where they
    exceed Discord's limit. A split list repeats its heading"""
    room = MAX_COMPONENTS_TEXT - len(head) - len(tail)
    messages = [[]]
    for heading, rows in sections.items():
        start = True
        for row in rows:
            first = f"{heading}\n{row}" if heading else row
            if messages[-1] and sum(len(text) + 1 for text in messages[-1]) + len(first) > room:
                messages.append([])
                start = True
            if start:
                messages[-1].append(first)
            else:
                messages[-1][-1] += f"\n{row}"
            start = False
    line = {"type": SEPARATOR}
    for i, texts in enumerate(messages):
        news.post({"components": [box(color, [
            *([text_block(head), line] if i == 0 else []), *map(text_block, texts),
            *([line, text_block(tail)] if i == len(messages) - 1 else [])])]})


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
        rows.append(f"- {pr_name(number, title, data)}")
    if not rows:
        return []
    number = VERSION_RE.search(git_out("show", f"{released}:lua/version.lua"))[1]
    post_sections(news, MERGED_COLOR, f"**Game version {number} is being released**, {ROLLOUT}. Balance changes:", {"": rows},
                  f"[Full changelog](<{CHANGELOG_URL}{number}#balance>)")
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
    # Without the head, the line, and the tail
    parts = layout(to_blocks(text, REPO), MAX_COMPONENTS_TEXT - len(head) - len(tail) - 1, MAX_COMPONENTS - 3,
                   f"[… more on GitHub](<{url}>)")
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
    return {"components": [box(color, [
        text_block(f"### {what}\n[GitHub issue #{issue['number']}](<{issue['html_url']}>){by}")])]}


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
