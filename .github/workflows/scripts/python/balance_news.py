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

The announcement is also edited without a new message when something it says is
no longer true: a deployment that was planned has happened or left the pull
request out, a label was removed, or a release shipped the change.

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
        Start the pull request job of each pull request whose update is due or
        whose announcement is outdated.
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
from collections import Counter
from datetime import datetime, timedelta
from difflib import SequenceMatcher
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
# after that, which usually takes less than this, and could still fail
ROLLOUT = timedelta(minutes=10)

# A deployment that didn't report a result this long after its planned time is
# taken as failed, and the next one is shown as planned. GitHub has started
# scheduled deployments up to 19 hours late
GRACE = timedelta(hours=24)

# The changed lines of a changelog that an update shows, and how long they can be
MAX_CHANGES = 5
MAX_CHANGE = 300
MAX_CHANGES_TEXT = 2500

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
SILENT = 1 << 12  # no push notification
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
UPDATE_COLOR, MERGED_COLOR, CLOSED_COLOR = 0x1F6FEB, 0x8957E5, 0x6E7681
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
    blocks = [part for block in blocks for part in (
        [block[i:i + MAX_GALLERY] for i in range(0, len(block), MAX_GALLERY)] if isinstance(block, list) else [block])]
    for i, block in enumerate(blocks):
        limit = room if i == len(blocks) - 1 else room - len(more)
        # One is kept for `more`
        left = most - count(parts) - 1
        if left < (3 if isinstance(block, tuple) else 1):
            return [*parts, text_block(more)]
        if isinstance(block, list):
            parts.append({"type": GALLERY, "items": [
                {"media": {"url": media}, **({"description": alt[:MAX_DESCRIPTION]} if alt else {})}
                for media, alt in block]})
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

    def post(self, message, thread_name=None, thread=None, silent=False):
        """Returns (channel id, message id). A new forum post's channel is its thread"""
        if not self.live:
            self._print(f"new{' silent' if silent else ''} post{' in thread ' + thread if thread else ''}"
                        f"{' titled ' + repr(thread_name) if thread_name else ''}", shown(message))
            return None, None
        body = {**message, "flags": IS_COMPONENTS | (SILENT if silent else 0), "allowed_mentions": NO_MENTIONS}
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
    return (f"📣 [Announced in the balance news on Discord]({jump(data['channel'], data['message'])}). Changes are posted "
            f"there after {QUIET.total_seconds() / 3600:g} hours without another one, merging and closing right away.")


def forum_comment(data):
    return (f"💬 [Comments here are copied to the balance forum on Discord]({jump(data['thread'])}). "
            "Replies there aren't copied back.")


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
                                       *([text_block(tail)] if tail else [])])]}


def next_deployment(cfg, after):
    """The first deployment that includes a change made at `after`: the stage
    run copies the change to the staging branch, the deployment after it ships it"""
    return next_cron(cfg["deploy_cron"], next_cron(cfg["stage_cron"], after))


def upcoming(cfg, after, at):
    """The first deployment with a change made at `after` that can still come"""
    t = next_deployment(cfg, after)
    while t + GRACE < at:
        t = next_deployment(cfg, t)
    return t


def version(cfg):
    return f"{VERSIONS[cfg['label']][0]} {cfg['name']}"


def staging_data(cfg, comments):
    """What staging.py recorded in its status comment about the deployments of a
    pull request, and the link of that comment"""
    found = [c for c in comments if c["user"]["login"] == staging.BOT and c["body"].startswith(staging.status_marker(cfg))]
    comment = max(found, key=lambda c: c["id"]) if found else None
    match = staging.DATA_RE.search(comment["body"]) if comment else None
    return (json.loads(match[1]), comment["html_url"]) if match else ({}, "")


def version_lines(config, data, comments, at):
    """A line for each version that has or will have the change. `data` is the
    state of the pull request, see `compose`"""
    lines = []
    for cfg in config:
        label = cfg["label"]
        if data["status"] == "open" and label not in data["testing"]:
            continue
        staged, _ = staging_data(cfg, comments)
        deployed, left_out = staged.get("deployed"), staged.get("left_out")
        entered = parse_time((data.get("entered") or {}).get(label) or data["changed"])
        # Another commit counts when it was staged after the change. A deployment can
        # follow a push and still have the commit that was staged before it
        if deployed and (deployed["sha"] in (data["shown"]["head"], data.get("head"))
                         or parse_time(deployed["since"]) > next_cron(cfg["stage_cron"], entered)):
            lines.append(f"{version(cfg)} since {stamp(parse_time(deployed['since']))}")
        elif label in (data.get("on") or {}):
            since = data["on"][label]
            lines.append(f"{version(cfg)} since {stamp(parse_time(since))}" if since else f"{version(cfg)} already has it")
        elif data["status"] == "open" and left_out and parse_time(left_out["at"]) > entered:
            lines.append(f"{version(cfg)} left out: {left_out['reason']}")
        else:
            lines.append(f"{version(cfg)} planned {stamp(upcoming(cfg, entered, at))}")
    return lines


def tested_lines(config, comments, until):
    """For how long each version had a pull request. A deployment that is still
    live is counted until the pull request was closed"""
    tested = []
    for cfg in config:
        data, url = staging_data(cfg, comments)
        periods = [(p["from"], p["to"]) for p in data.get("history", [])]
        if data.get("deployed") and data["deployed"]["since"] < iso(until):
            periods.append((data["deployed"]["since"], iso(until)))
        seconds = sum((parse_time(end) - parse_time(start)).total_seconds() for start, end in periods)
        if seconds:
            tested.append(f"{version(cfg)} tested for [{staging.duration(seconds)}](<{url}>)")
    return tested or ["Never deployed for testing"]


def closing_comment(gh, pr, comments):
    """The link of the comment that was written with GitHub's button to close with
    a comment, which creates it right before the closing"""
    by = (gh.api(f"repos/{REPO}/issues/{pr['number']}").get("closed_by") or {}).get("login")
    closed = parse_time(pr["closed_at"])
    found = [c for c in comments if c["user"]["login"] == by and abs(closed - parse_time(c["created_at"])) <= timedelta(seconds=30)]
    return found[-1]["html_url"] if found else ""


def status_lines(config, data, comments, at):
    """What happened to a pull request, then a line for each version"""
    if data["status"] == "closed":
        reason = f" ([reason](<{data['reason']}>))" if data.get("reason") else ""
        return [f"**Closed without merging**{reason}", *tested_lines(config, comments, parse_time(data["closed"]))]
    if data["status"] == "merged" and data.get("release"):
        return [f"**Merged:** {LIVE_SYMBOL} live game since version {data['release']}"]
    lines = version_lines(config, data, comments, at)
    if data["status"] == "merged":
        return [f"**Merged:** {LIVE_SYMBOL} live game with the next release", *lines]
    return ["**Testing**" if lines else "**Not in testing**", *lines]


def color_of(status, testing):
    if status == "merged":
        return MERGED_COLOR
    if status == "closed":
        return CLOSED_COLOR
    # FAF Beta is first, because the balance team tests there
    return next((color for label, (_, color) in VERSIONS.items() if label in testing), CLOSED_COLOR)


def pr_url(number):
    return f"{REPO_URL}/pull/{number}"


def pr_name(number, title, data=None):
    """The title with its links: the announcement and the pull request"""
    link = f"[announcement]({jump(data['channel'], data['message'])}), " if data and data.get("message") else ""
    return f"{title} ({link}[#{number}](<{pr_url(number)}>))"


def compose(pr, data, config, comments, snippet, at):
    """The announcement as it should read at `at`, and the part of it that says the
    status. Depends only on GitHub and `data`, so that any later job can compare it
    with what the channel shows. From `data`: the `status` and `testing` labels, the
    title and commit that are `shown`, when each version got the change (`entered`),
    and for a merged pull request which ones have it (`on`) and the version of the
    `release`"""
    status = "\n".join(status_lines(config, data, comments, at))
    tail = []
    if data["status"] == "open":
        tail.append(f"-# Feedback: [comment on GitHub](<{pr_url(pr['number'])}>) before it's merged")
    if data.get("updated"):
        tail.append(f"-# Last updated {stamp(parse_time(data['updated']), 'R')}")
    head = "\n".join([pr_name(pr["number"], f"**{data['shown']['title']}**"), status])
    return news_message(color_of(data["status"], data["testing"]), head, snippet, "\n".join(tail),
                        f"{pr_url(pr['number'])}/files"), status


def update_message(pr, data, config, comments, reasons, at, commits="", old_title="", changes=None):
    """The message below the announcement that says what changed"""
    announced = jump(data["channel"], data["message"])
    what = []
    if "snippet" in reasons and not changes:
        what.append(f"[new changelog]({announced})")
    if "commits" in reasons:
        what.append(f"[new commits](<{commits}>)")
    if "title" in reasons:
        what.append(f'title (was "{old_title}")' if old_title else "title")
    status = status_lines(config, data, comments, at)
    if data["status"] == "open" and "testing" not in reasons:
        status = status[1:]
    parts = ["\n".join([pr_name(pr["number"], f"**{pr['title']}**", data), *([f"**Updated:** {', '.join(what)}"] if what else []), *status])]
    if changes:
        hidden = len(changes) - MAX_CHANGES
        parts.append(changed_text(changes[:MAX_CHANGES]) + (f"\n-# {hidden} more in the [announcement]({announced})" if hidden > 0 else ""))
    color = UPDATE_COLOR if data["status"] == "open" else color_of(data["status"], [])
    return {"components": [box(color, [text_block(part) for part in parts])]}


def changelog_entries(snippet):
    """The lines of a changelog as (heading, text), or None if it has parts that
    can't be compared line by line. A line in a list includes the lines above it
    that it belongs to, such as `Main gun: Damage: 10 -> 12`"""
    entries, heading, above = [], "", []
    for block in snippet_blocks(snippet):
        if not isinstance(block, str) or "```" in block:
            return None
        for line in block.split("\n"):
            indent, bullet, text = re.match(r"(\s*)([-*] |\d+\. )?(.*)", line).groups()
            text = text.strip()
            if not text:
                continue
            if re.fullmatch(r"(#+ .*|\*\*[^*]+\*\*:?( \(\w+\))?:?)", text):
                heading, above = text, []
                continue
            above = [(i, t) for i, t in above if bullet and i < len(indent)]
            if text.endswith(":"):
                above.append((len(indent), text))
            else:
                entries.append((heading, " ".join([*(t for _, t in above), text])))
    return entries


def changelog_changes(old, new):
    """The differences between two versions of a changelog as (heading, text).
    Empty when they can't be shown line by line. Moved lines and links to more
    pull requests aren't differences"""
    before, after = changelog_entries(old), changelog_entries(new)
    if not before or not after:
        return []

    def plain(entry):
        text = re.sub(r"\(?\[#\d+\]\(<[^>]*>\)[,)]*", "", entry[1])
        return entry[0], " ".join(text.split()).rstrip(" .")

    def value(entry):
        """(heading and name, value) of a line such as `Damage: 10 -> 12`"""
        name, colon, text = entry[1].rpartition(": ")
        return ((entry[0], name), text) if colon and len(text) < 100 else (None, "")

    kept = Counter(map(plain, before)) & Counter(map(plain, after))

    def changed(entries):
        left, found = Counter(kept), []
        for entry in entries:
            if left[plain(entry)]:
                left[plain(entry)] -= 1
            else:
                found.append(entry)
        return found

    removed, changes = changed(before), []
    for entry in changed(after):
        name, text = value(entry)
        other = next((r for r in removed if name and value(r)[0] == name), None)
        if other:
            was = value(other)[1]
            start, arrow, _ = text.rpartition(" -> ")
            if arrow and was.startswith(start + arrow):
                was = was[len(start + arrow):]
            note = f"instead of {was}"
        else:
            other = next((r for r in removed if r[0] == entry[0] and not value(r)[0]
                          and SequenceMatcher(None, r[1], entry[1]).ratio() > 0.5), None)
            note = "reworded" if other else "added"
        if other:
            removed.remove(other)
        changes.append((entry[0], f"{entry[1]} ({note})"))
    changes += [(heading, f"{text} (removed)") for heading, text in removed]
    # The announcement has the long ones
    first = changes[:MAX_CHANGES]
    fits = all(len(text) <= MAX_CHANGE for _, text in first) and len(changed_text(first)) <= MAX_CHANGES_TEXT
    return changes if fits else []


def changed_text(changes):
    lines, last = [], ""
    for heading, text in changes:
        if heading != last:
            lines.append(heading or "**Other**")
        lines.append(f"- {text}")
        last = heading
    return "\n".join(lines)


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


def pr_snippet(gh, number, sha):
    """The balance changelog snippets that the pull request adds or changes, read
    through the API as they are at one of its commits. The code of the pull
    request is never checked out"""
    pages = gh._run(["api", "--paginate", "--slurp", f"repos/{REPO}/pulls/{number}/files?per_page=100"])
    names = sorted(f["filename"] for page in pages for f in page if SNIPPET_RE.match(f["filename"]) and f["status"] != "removed")
    texts = []
    for name in names:
        try:
            texts.append(base64_text(gh.api(f"repos/{REPO}/contents/{name}?ref={sha}")["content"]))
        except RuntimeError as error:
            # Added by a later commit
            if "HTTP 404" not in str(error):
                raise
    return "\n\n".join(t.strip() for t in texts)


def base64_text(data):
    return base64.b64decode(data).decode("utf-8")


def digest(text):
    return hashlib.sha256((text or "").encode("utf-8")).hexdigest()[:16]


def announce(gh, news, pr, data, config, comments, snippet, at):
    """Posts the announcement. Returns the state to save"""
    message, said = compose(pr, data, config, comments, snippet, at)
    channel, posted = news.post(message)
    return {**data, **rendered(message, said), "channel": channel, "message": posted}


def rendered(message, status):
    """What the channel shows, to find out later whether it is still right. The
    hourly job compares only the status, which it can compose without requests"""
    return {"rendered": digest(json.dumps(message, sort_keys=True)), "said": digest(status)}


def post_update(gh, news, pr, data, config, comments, snippet, reasons, at, commits="", old_title="", changes=None):
    """Edits the announcement and posts the update that links to it. When the
    announcement is gone, posts it again instead. Returns the state to save"""
    message, said = compose(pr, {**data, "updated": iso(at)}, config, comments, snippet, at)
    if not news.edit(data["message"], message):
        return announce(gh, news, pr, {**data, "updated": None}, config, comments, snippet, at)
    # Only what can be played or was decided interrupts people
    silent = data["status"] == "open" and "testing" not in reasons
    _, posted = news.post(update_message(pr, data, config, comments, reasons, at, commits, old_title, changes), silent=silent)
    return {**data, **rendered(message, said), "updated": iso(at), "outcome": posted if data["status"] == "merged" else None}


def shown_state(pr, testing):
    """What the channel says about a pull request, to compare the next update with"""
    return {"head": pr["head"]["sha"], "title": pr["title"], "testing": testing}


def released_in(gh, branch, sha):
    """Whether a branch contains a commit"""
    try:
        return gh.api(f"repos/{REPO}/compare/{sha}...{branch}?per_page=1")["status"] in ("ahead", "identical")
    except RuntimeError as error:
        # The branch doesn't exist, or shares nothing with it
        if "HTTP 404" not in str(error):
            raise
        return False


def where_merged(gh, config, pr, data, since):
    """`data` with the versions that have a merged pull request, read from their
    deploy branches. `since` is recorded for the ones it didn't list yet"""
    on = dict(data.get("on") or {})
    for cfg in config:
        if cfg["label"] not in on and released_in(gh, deploy_branch(cfg), pr["merge_commit_sha"]):
            on[cfg["label"]] = since
    data = {**data, "on": on}
    if released_in(gh, "deploy/faf", pr["merge_commit_sha"]):
        content = gh.api(f"repos/{REPO}/contents/lua/version.lua?ref=deploy/faf")["content"]
        data["release"] = VERSION_RE.search(base64_text(content))[1]
    return data


def refresh(gh, news, config, number, at):
    """Edits the announcement when it no longer says what is true: after a
    deployment or release, a removed label, or a reopening. Doesn't show changes
    that wait for their update"""
    state = State(gh, number).load()
    data = state.data
    if not data.get("message") or data.get("release"):
        return False
    pr = gh.api(f"repos/{REPO}/pulls/{number}")
    if pr_status(pr) != data["status"]:
        # The job of that change comes next
        return False
    if data["status"] == "merged":
        # Deployments and releases start this job right after they happen
        data = where_merged(gh, config, pr, data, iso(at))
    # A snippet that was added or renamed since isn't there under its name yet
    snippet = pr_snippet(gh, number, data["shown"]["head"]) or pr_snippet(gh, number, pr["head"]["sha"])
    if data.get("pending") and digest(snippet) != data.get("snippet"):
        # The shown one was removed or replaced, and the update comes soon
        return False
    message, said = compose(pr, data, config, state.comments, snippet, at)
    new = rendered(message, said)
    if all(data.get(key) == new[key] for key in new):
        return False
    changed = data.get("rendered") != new["rendered"]
    if changed:
        if not news.edit(data["message"], message) and data["status"] == "open" and data["testing"]:
            # The next deployment news links to it
            data = announce(gh, news, pr, {**data, "updated": None}, config, state.comments, snippet, at)
            new = {}
        if data.get("outcome"):
            news.edit(data["outcome"], update_message(pr, data, config, state.comments, [], at))
    state.save({**data, **new}, news_comment(data), news.live)
    return changed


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
    new = {**seen, "shown": shown_state(pr, testing), "entered": dict.fromkeys((c["label"] for c in config), iso(since)),
           "changed": iso(at), "pending": []}
    if status == "closed":
        new.update(closed=pr["closed_at"], reason=closing_comment(gh, pr, state.comments))
    elif status == "merged" and (not data.get("message") or data.get("status") not in ("merged", None)):
        # Labeled or handled after a deployment, whose time isn't known here
        new = where_merged(gh, config, pr, new, None)

    if not data.get("message"):
        if status == "closed" or (status == "open" and not testing):
            return "not announced"
        if status == "merged" and at - since > MERGED_NEWS_AGE:
            return "not announced"
        snippet = pr_snippet(gh, number, pr["head"]["sha"])
        new = announce(gh, news, pr, {**new, "snippet": digest(snippet), "announced": iso(at)}, config, state.comments, snippet, at)
        state.save(new, news_comment(new) if news.live else "", news.live)
        return "announced"

    if status != "open":
        # A pull request that was recorded as closed can still be merged: its
        # reopening isn't recorded when the merge follows before that job ran
        if data.get("status") in (status, "merged"):
            return "already final"
        snippet = pr_snippet(gh, number, pr["head"]["sha"])
        posted = post_update(gh, news, pr, {**data, **new}, config, state.comments, snippet, [], at)
        state.save(posted, news_comment(posted), news.live)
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
    entered = dict(data.get("entered") or {})
    entered.update({label: iso(at) for label in testing if label not in (data.get("testing") or [])})
    state.save({**seen, "pending": sorted(reasons), "changed": iso(at), "entered": entered}, news_comment(data), news.live)
    return "pending"


def due(gh, config, at=None, unreadable=None):
    """The open pull requests that are announced and need their job: they have a
    pending change and were quiet for long enough, or a deployment or its failure
    changed their status. Pull requests whose state can't be read are added to
    `unreadable`"""
    at = at or now()
    pages = gh._run(["api", "--paginate", "--slurp", f"repos/{REPO}/pulls?state=open&per_page=100"])
    numbers = []
    for pr in (p for page in pages for p in page):
        if not any(label in labels_of(pr) for label in NEWS_LABELS):
            continue
        try:
            state = State(gh, pr["number"]).load()
        except (RuntimeError, ValueError) as error:
            if unreadable is not None:
                unreadable.append(pr["number"])
            print(f"::error::Could not read the news state of #{pr['number']}: {error}", file=sys.stderr)
            continue
        data = state.data
        if not data.get("message") or data.get("status") != "open":
            continue
        if (data.get("pending") and at - parse_time(data["changed"]) >= QUIET
                or data["said"] != digest("\n".join(status_lines(config, data, state.comments, at)))):
            numbers.append(pr["number"])
    return numbers


def run_flush(gh, config, at=None):
    """Starts the jobs of all updates that are due, then fails if the state of a
    pull request can't be read, so that a lasting problem is noticed"""
    unreadable = []
    started = dispatch(gh, due(gh, config, at, unreadable))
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
    """The pull request job: records what changed, posts the update if it is due,
    and corrects the announcement"""
    at = at or now()
    result = sync_pr(gh, news, config, number, at)
    if result in ("not news", "not announced", "announced", "merged", "closed"):
        return result
    if flush_pr(gh, news, config, number, at):
        return "updated"
    return f"{result}, corrected" if refresh(gh, news, config, number, at) else result


def flush_pr(gh, news, config, number, at):
    data = State(gh, number).load().data
    if not data.get("message") or not data.get("pending") or data.get("status") != "open":
        return False
    if at - parse_time(data["changed"]) < QUIET:
        return False
    # Read before the pull request, so that the comparison below also finds a
    # commit that was pushed while the snippet was read
    snippet = pr_snippet(gh, number, data["head"])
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
    # For a version that was added, the time of its label counts instead
    entered = dict(data.get("entered") or {})
    if reasons - {"testing"}:
        entered = dict.fromkeys((c["label"] for c in config), data["changed"])
    changes = []
    if "snippet" in reasons and shown:
        changes = changelog_changes(pr_snippet(gh, number, shown["head"]), snippet)
    new = {**state.data, "shown": current, "entered": entered, "pending": [], "snippet": digest(snippet)}
    posted = post_update(gh, news, pr, new, config, state.comments, snippet, reasons, at, commits, (shown or {}).get("title"), changes)
    state.save(posted, news_comment(posted), news.live)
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
    head = "\n".join(rows + [f"{version(cfg)} only if deployed by hand before {restaged}"])
    snippets = pushed_snippets(commits)
    changes = f"{REPO_URL}/compare/{git_out('rev-parse', commits[0]['sha'] + '^')}...{newest}"
    tail = f"[All changes](<{changes}>)" if len(commits) > 1 else ""
    channel, message = news.post(news_message(VERSIONS[cfg["label"]][1], head, snippets, tail, changes), silent=True)
    if news.live:
        gh.api(f"repos/{REPO}/commits/{newest}/comments", "POST",
               {"body": f"{MARKER}\n📣 [Announced in the balance news on Discord]({jump(channel, message)}) "
                        f"for `{cfg['branch']}`."})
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

    sections, outdated = {kind: [] for kind in SECTIONS}, []
    for number in sorted(set(included) | set(before) | set(merged)):
        if number in included and before.get(number) == included[number]:
            continue
        if number in merged:
            kind = "Merged" if number in before else "New"
        elif number not in included:
            kind = "Removed"
        elif number in before:
            kind = "Updated"
        else:
            kind = "New"
        pr = gh.api(f"repos/{REPO}/pulls/{number}")
        if not any(label in labels_of(pr) for label in NEWS_LABELS):
            continue
        state = State(gh, number).load()
        note = ""
        if number in merged:
            if kind == "Merged" and before[number] != pr["head"]["sha"]:
                kind = "Updated"
            note = "" if kind == "Merged" else ": merged"
        elif kind == "Removed":
            left_out = staging_data(cfg, state.comments)[0].get("left_out")
            reason = ("closed" if pr_status(pr) == "closed" else "testing label removed" if cfg["label"] not in labels_of(pr)
                      else left_out["reason"] if left_out else "")
            note = f": {reason}" if reason else ""
        sections[kind].append(f"- {pr_name(number, pr['title'], state.data)}{note}")
        if state.data.get("message"):
            outdated.append(number)

    exclude = [previous if have_previous else None, "origin/develop"]
    for commit in manual_commits(staging_sha, exclude):
        if commit_snippet(commit["sha"]):
            sections["New"].append(f"- {fit_title(commit['title'])} ([`{commit['sha'][:7]}`](<{commit_url(commit['sha'])}>))")

    titles = {"Removed": f"Removed from {cfg['name']}", "Merged": "Merged, coming to the live game"}
    sections = {f"{SECTIONS[kind]} **{titles.get(kind, kind)}**": rows for kind, rows in sections.items() if rows}
    if not sections:
        return {}
    tail = f"[Full changelog](<{CHANGELOG_URL}{deploy_branch(cfg).removeprefix('deploy/')}>)"
    post_sections(news, VERSIONS[cfg["label"]][1], f"{VERSIONS[cfg['label']][0]} **{cfg['name']} deployed**, {playable(at)}", sections, tail)
    # Their announcements don't have this deployment yet. The hourly job finds the
    # open pull requests that aren't listed
    dispatch(gh, outdated)
    return sections


def deploy_branch(cfg):
    return "deploy/" + cfg["deploy_workflow"].removeprefix("deploy-").removesuffix(".yaml")


def playable(at):
    """Stays true, unlike a time from now"""
    return f"playable from about {stamp(at + ROLLOUT, 't')}"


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
    for i, texts in enumerate(messages):
        news.post({"components": [box(color, [
            text_block(text) for text in ([head] if i == 0 else []) + texts + ([tail] if i == len(messages) - 1 else [])])]})


def release_commits(new, old):
    """The commits of `new` that are not in `old`, oldest first, as (sha, title,
    pull request or None)"""
    commits = []
    for sha, message in log_commits("--reverse", new, f"^{old}"):
        title = subject_of(message)
        match = MERGED_SUBJECT_RE.search(title)
        commits.append((sha, title[:match.start()].strip() if match else title, int(match[1]) if match else None))
    return commits


def release_news(gh, news, released, previous, at=None):
    """Posts the balance changes of a live release: the commits since the
    previous release that have a balance snippet or whose pull request has a
    balance label. Either one can be missing on a balance change"""
    if not available(previous):
        raise RuntimeError(f"The previous release {previous or '(none)'} is not available, no news is posted")
    # A hotfix can ship a commit that was cherry-picked from develop, which the
    # next release contains again as a different commit
    shipped = {number for _, _, number in release_commits(previous, released) if number}
    rows, outdated = [], []
    for sha, title, number in release_commits(released, previous):
        if number in shipped:
            # Its announcement only finds this commit, not the one of the hotfix
            if State(gh, number).load().data.get("message"):
                outdated.append(number)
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
        if data.get("message"):
            outdated.append(number)
    if not rows:
        dispatch(gh, outdated)
        return []
    number = VERSION_RE.search(git_out("show", f"{released}:lua/version.lua"))[1]
    post_sections(news, MERGED_COLOR, f"{LIVE_SYMBOL} **Game version {number} released**, {playable(at or now())}", {"": rows},
                  f"[Full changelog](<{CHANGELOG_URL}{number}#balance>)")
    # Their announcements say that they are in the next release
    dispatch(gh, outdated)
    return rows


#endregion

#region Issues


# In GitHub's colors
CLOSED = {"completed": ("Closed as completed", MERGED_COLOR), "not_planned": ("Closed as not planned", CLOSED_COLOR),
          "duplicate": ("Closed as duplicate", CLOSED_COLOR)}
REOPENED = ("Reopened", 0x238636)


def forum_message(user, text, url):
    """A message with the name and picture of a GitHub user, and their text with
    its images and videos in place"""
    tail = f"-# Replies here don't reach GitHub. [Reply to {user['login']} there](<{url}>)"
    # Without the line and the tail
    parts = layout(to_blocks(text, REPO), MAX_COMPONENTS_TEXT - len(tail), MAX_COMPONENTS - 2, f"[… more on GitHub](<{url}>)")
    # Discord refuses webhook names that contain these
    name = re.sub("discord|clyde", lambda m: m[0][0] + "*" + m[0][2:], user["login"], flags=re.I)
    return {"username": f"{name} (GitHub)", "avatar_url": user["avatar_url"],
            "components": [*parts, *([{"type": SEPARATOR}] if parts else []), text_block(tail)]}


def idea_message(issue):
    return forum_message(issue["user"], issue.get("body"), issue["html_url"])


def comment_message(comment):
    return forum_message(comment["user"], comment["body"], comment["html_url"])


def state_message(issue):
    what, color = REOPENED
    if issue["state"] == "closed":
        what, color = CLOSED.get(issue.get("state_reason"), ("Closed", MERGED_COLOR))
    return {"components": [box(color, [text_block(f"**{what}** ([#{issue['number']}](<{issue['html_url']}>))")])]}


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
    try:
        for comment in sorted(state.comments, key=lambda c: c["id"]):
            # Also skips the comment of this workflow
            if comment["id"] <= data.get("comment", 0) or comment["user"]["type"] == "Bot":
                continue
            try:
                forum.post(comment_message(comment), thread=data["thread"])
            except RuntimeError as error:
                if "failed: 400" not in str(error):
                    raise
                # Discord would refuse it every time, and hold back the later ones
                print(f"::error::Could not copy comment {comment['id']} of #{number}: {error}", file=sys.stderr)
            state.save({"comment": comment["id"]}, forum_comment(data), forum.live)
            result.append(f"comment {comment['id']}")
        if issue["state"] != data.get("state"):
            forum.post(state_message(issue), thread=data["thread"])
            state.save({"state": issue["state"]}, forum_comment(data), forum.live)
            result.append(issue["state"])
    except RuntimeError as error:
        # Unknown channel: deleted by a moderator
        if '"code": 10003' not in str(error):
            raise
        result.append("the forum post is gone")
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
        print(run_flush(gh, config))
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
