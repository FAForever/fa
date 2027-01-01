"""Tests of balance_news.py. Run with `python -m unittest test_balance_news` in
this directory. GitHub and Discord are replaced by fakes; the staging tests use
a scratch git repository."""

import base64
import copy
import os
import random
import re
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import balance_news as bn  # noqa: E402
import staging  # noqa: E402
from discord_markdown import convert, cut, to_blocks  # noqa: E402

REPO = staging.REPO
T0 = datetime(2026, 12, 14, 12, 0, tzinfo=timezone.utc)  # a Monday
CONFIG = staging.load_config()
BETA, DEVELOP = (c["label"] for c in CONFIG)
SNIPPET = "{% unit xsb2401 %}\nYolona Oss: Experimental Missile Launcher\n{% endunit %}\nCheaper Yolona (#7437).\n- Mass Cost: 1 -> 2"


def check_message(message):
    """The limits of Discord"""
    assert "discord" not in message.get("username", "").lower() and len(message.get("username", "")) <= 80
    parts = [p for part in message["components"] for p in (part, *part.get("components", []))]
    assert 0 < len(parts) <= 40, len(parts)
    texts = [p["content"] for p in parts if p["type"] == bn.TEXT]
    assert all(texts) and sum(map(len, texts)) <= 4000, sum(map(len, texts))
    assert all(1 <= len(p["items"]) <= 10 for p in parts if p["type"] == bn.GALLERY)


class FakeDiscord(bn.Discord):
    def __init__(self):
        super().__init__("https://discord.test/webhook", "fake")
        self.posts, self.edits, self.next_id, self.deleted, self.silent = [], [], 100, set(), []

    @property
    def live(self):
        return True

    def post(self, message, thread_name=None, thread=None, silent=False):
        check_message(message)
        self.next_id += 1
        self.silent.append(silent)
        self.posts.append({"content": bn.shown(message), "message": message, "thread_name": thread_name, "thread": thread,
                           "id": str(self.next_id)})
        channel = str(self.next_id) if thread_name else "900"
        return channel, str(self.next_id)

    def edit(self, message_id, message):
        check_message(message)
        self.edits.append((message_id, bn.shown(message)))
        return message_id not in self.deleted


def user(login):
    return {"login": login, "html_url": f"https://github.com/{login}", "avatar_url": f"https://avatars.test/{login}",
            "type": "Bot" if login.endswith("[bot]") else "User"}


class FakeGitHub:
    def __init__(self):
        self.prs, self.issues, self.comments_of, self.snippets = {}, {}, {}, {}
        self.commit_comments = {}
        self.snippets_at = {}
        self.closed_by = None
        self.next_comment = 1
        self.broken = set()
        self.dispatched = []
        self.force_pushed = False
        self.deployed = {}  # the merged pull requests on each deploy branch
        self.version = 3841
        self.while_reading = None  # called when a snippet is read

    def add_pr(self, number, labels=(), state="open", merged=False, head="a" * 40, title=None):
        self.prs[number] = {"number": number, "title": title or f"Change {number}", "state": state,
                            "merged": merged, "merged_at": staging.iso(T0) if merged else None, "body": "", "merge_commit_sha": f"merge{number}",
                            "labels": [{"name": n} for n in labels], "head": {"sha": head}}
        return self.prs[number]

    def _run(self, args):
        path = args[-1]
        if path.startswith(f"repos/{REPO}/pulls?state=open"):
            return [[p for p in self.prs.values() if p["state"] == "open"]]
        number = int(path.split("/pulls/")[1].split("/")[0])
        files = [{"filename": f"changelog/snippets/balance.{number}.md", "status": "added",
                  }] if number in self.snippets else []
        return [files]

    def api(self, path, method="GET", body=None):
        if path.endswith("/balance-news.yaml/dispatches"):
            assert method == "POST" and body["ref"] == "develop"
            self.dispatched.append(f"pr={body['inputs']['pr']}")
            return None
        if "/compare/merge" in path:
            number, branch = re.search(r"/compare/merge(\d+)\.\.\.(.*)\?", path).groups()
            return {"status": "ahead" if int(number) in self.deployed.get(branch, ()) else "diverged"}
        if "/contents/lua/version.lua" in path:
            return {"content": base64.b64encode(f"local Version = '{self.version}'\n".encode()).decode()}
        if "/compare/" in path:
            if self.force_pushed:
                raise RuntimeError("HTTP 404")
            return {"status": "ahead"}
        if "/commits/" in path:
            sha = path.split("/commits/")[1].split("/")[0]
            if method == "POST":
                self.commit_comments.setdefault(sha, []).append({"body": body["body"], "user": {"login": staging.BOT}})
            return self.commit_comments.get(sha, [])
        if "/contents/changelog/" in path:
            number, sha = re.search(r"balance\.(\d+)\.md\?ref=(.*)", path).groups()
            if self.while_reading:
                self.while_reading()
            # A commit has the snippet that was there when it was first read
            text = self.snippets_at.setdefault((int(number), sha), self.snippets[int(number)])
            return {"content": base64.b64encode(text.encode()).decode()}
        if "/pulls/" in path:
            number = int(path.rsplit("/", 1)[1])
            if number in self.broken:
                raise RuntimeError("HTTP 500")
            closed = {"closed_at": staging.iso(T0)} if self.prs[number]["state"] == "closed" else {}
            return {**copy.deepcopy(self.prs[number]), **closed}
        if "/issues/" in path and int(path.rsplit("/", 1)[1]) in self.prs:
            return {"closed_by": self.closed_by}
        if "/issues/" in path:
            return copy.deepcopy(self.issues[int(path.rsplit("/", 1)[1])])
        raise AssertionError(path)

    def add_issue(self, number, labels=(bn.IDEA_LABEL,), body="An idea", title=None):
        self.issues[number] = {"number": number, "title": title or f"Idea {number}", "state": "open", "body": body,
                               "html_url": f"https://github.com/{REPO}/issues/{number}", "user": user("author"),
                               "labels": [{"name": n} for n in labels]}
        return self.issues[number]

    def comments(self, number):
        return copy.deepcopy(self.comments_of.get(number, []))

    def create_comment(self, number, body, login=staging.BOT):
        comment = {"id": self.next_comment, "body": body, "user": user(login), "created_at": staging.iso(T0),
                   "html_url": f"https://github.com/{REPO}/issues/{number}#issuecomment-{self.next_comment}"}
        self.next_comment += 1
        self.comments_of.setdefault(number, []).append(comment)
        return comment

    def edit_comment(self, comment_id, body):
        for comments in self.comments_of.values():
            for c in comments:
                if c["id"] == comment_id:
                    c["body"] = body


def flush(gh, news, config, at):
    """What the hourly job and the pull request jobs it starts do together"""
    return [n for n in bn.due(gh, config, at) if bn.run_pr(gh, news, config, n, at) == "updated"]


def data_of(gh, number):
    return bn.State(gh, number).load().data


class MessageTests(unittest.TestCase):
    def test_unit_tags_become_bold_names(self):
        text = bn.shown(bn.news_message(0, "head", SNIPPET, "", "u"))
        self.assertTrue(text.startswith("head\n**Yolona Oss: Experimental Missile Launcher** (xsb2401)"))
        self.assertNotIn("{%", text)
        self.assertIn("- Mass Cost: 1 -> 2", text)
        self.assertEqual(bn.snippet_blocks("**a**\n**{% unit X1 %}A{% endunit %}:** {% unit X2 %}B{% endunit %}"),
                         ["**a**\n**A (X1):** **B** (X2)"])

    def test_long_snippets_are_cut(self):
        url = "https://example.test"
        table = "a|b\n-|-\n" + "\n".join(f"R{i}|" + "z" * 90 for i in range(99))
        rows = table.split("\n")
        for snippet in ("\n".join(f"- line {i} " + "x" * 80 for i in range(100)), table, "\n".join(rows[:12]) + "\n\n" + "y" * 5000,
                        "\n".join(rows[:42]), ("\n".join(rows[:4]) + "\n\n") * 12):
            message = bn.news_message(0, "head", snippet, "tail", url)
            check_message(message)
            self.assertTrue(bn.shown(message).endswith(f"[… full changelog](<{url}>)\ntail"))

    def test_tables(self):
        wide = "a|b|c\n-|-|-\nU|" + "x" * 40 + "|1\nV|y|z"
        rows = ["**U**\nb: " + "x" * 40 + "\nc: 1", "**V**\nb: y\nc: z"]
        line = {"type": bn.SEPARATOR}
        u, v = map(bn.text_block, rows)
        self.assertEqual(bn.layout(["t", tuple(rows), "e"], 999, 40, "m"),
                         [bn.text_block("t"), bn.box(None, [u, line, v]), bn.text_block("e")])
        # A box can't contain a box
        message = bn.news_message(5, "h", wide, "", "u")
        self.assertEqual(message, {"components": [bn.box(5, [bn.text_block("h"), line, u, line, v])]})
        message = bn.news_message(5, "h", f"s\n\n{wide}\n\ne", "t", "u")
        self.assertEqual([p.get("content", "") for p in message["components"][0]["components"]],
                         ["h", "", "s", "", rows[0], "", rows[1], "", "e", "t"])
        many = bn.layout([tuple(f"r{i}" for i in range(30))], 999, 40, "m")
        self.assertEqual(len(many[0]["components"]), 1)

    def test_colors_follow_the_status(self):
        for status, testing, color in (("open", [BETA, DEVELOP], 0xFBCA04), ("open", [DEVELOP], 0x0E8A16),
                                       ("merged", [], 0x8957E5), ("closed", [], 0x6E7681), ("closed", [BETA], 0x6E7681), ("open", [], 0x6E7681)):
            self.assertEqual(bn.color_of(status, testing), color)
        self.assertEqual(set(bn.VERSIONS), {c["label"] for c in CONFIG})

    def data(self, status="open", testing=(BETA,), **k):
        return {"channel": "9", "message": "7", "status": status, "testing": list(testing), "changed": staging.iso(T0),
                "shown": {"title": "Old", "head": "a" * 40}, "closed": staging.iso(T0 + timedelta(days=17)), **k}

    def test_updates_say_what_changed(self):
        pr = {"number": 1, "title": "New"}
        link, name = f"https://discord.com/channels/{bn.GUILD}/9/7", f"[#1](<{bn.pr_url(1)}>)"

        def text(reasons, changes=None, **k):
            return bn.shown(bn.update_message(pr, self.data(**k), CONFIG, [], reasons, T0, "u", "Old", changes)).split("\n")
        self.assertEqual(text({"commits", "snippet", "title"}), [
            f"**New** ([announcement]({link}), {name})",
            f'**Updated:** [new changelog]({link}), [new commits](<u>), title (was "Old")', "🟡 FAF Beta planned <t:1798844400:f>"])
        self.assertEqual(text({"commits", "snippet"}, [("**U**", f"{i}") for i in range(7)])[1:], [
            "**Updated:** [new commits](<u>)", "🟡 FAF Beta planned <t:1798844400:f>", "**U**", *(f"- {i}" for i in range(5)),
            f"-# 2 more in the [announcement]({link})"])
        self.assertEqual(text({"testing"})[1:], ["**Testing**", "🟡 FAF Beta planned <t:1798844400:f>"])
        merged = text((), status="merged", testing=())
        self.assertEqual(merged[1], "**Merged:** 🟣 live game with the next release")
        self.assertRegex("\n".join(merged[2:]), r"^🟡 FAF Beta planned .*\n🟢 FAF Develop planned .*$")
        self.assertEqual(text((), status="closed", reason="r")[1:], ["**Closed without merging** ([reason](<r>))", "Never deployed for testing"])

    def comment(self, number, cfg, data):
        return {"id": number, "user": user(staging.BOT), "html_url": f"https://c.test/{number}",
                "body": f"{staging.status_marker(cfg)}\n<!-- staging-data: {staging.encode(data)} -->\ntext"}

    def day(self, n):
        return staging.iso(T0 + timedelta(days=n))

    def test_the_testing_history_of_closed_pull_requests(self):
        beta, develop = CONFIG
        day, comment = self.day, self.comment
        comments = [comment(1, beta, {"history": [{"sha": "a", "from": day(0), "to": day(14)}], "deployed": {"since": day(14)}}),
                    comment(2, develop, {"deployed": None}), {**comment(3, develop, {"deployed": {"since": day(0)}}), "user": user("someone")}]
        self.assertEqual(bn.tested_lines(CONFIG, comments, T0 + timedelta(days=17)),
                         ["🟡 FAF Beta tested for [2 weeks and 3 days](<https://c.test/1>)"])
        self.assertEqual(bn.tested_lines(CONFIG, comments[1:], T0), ["Never deployed for testing"])

    def test_versions_say_what_really_happened(self):
        develop = CONFIG[1]
        thursday = datetime(2026, 12, 17, 21, 0, tzinfo=timezone.utc)
        planned, since = "🟢 FAF Develop planned ", "🟢 FAF Develop since "
        head, old = "a" * 40, "b" * 40
        for staged, at, expected in (
                (None, T0, planned + bn.stamp(thursday)),
                (None, thursday + timedelta(hours=19), planned + bn.stamp(thursday)),  # may run late
                (None, thursday + timedelta(hours=25), planned + bn.stamp(thursday + timedelta(days=7))),  # failed
                ({"deployed": {"sha": head, "since": self.day(3)}}, thursday, since + bn.stamp(T0 + timedelta(days=3))),
                ({"deployed": {"sha": head, "since": self.day(-3)}}, thursday, since + bn.stamp(T0 - timedelta(days=3))),
                # Another commit than the one that the announcement shows: deployed before it, after it but staged
                # before it, and staged after it
                ({"deployed": {"sha": old, "since": self.day(-3)}}, T0, planned + bn.stamp(thursday)),
                ({"deployed": {"sha": old, "since": self.day(3)}}, thursday, planned + bn.stamp(thursday)),
                ({"deployed": {"sha": old, "since": staging.iso(thursday)}}, thursday, since + bn.stamp(thursday)),
                ({"left_out": {"reason": "merge conflict", "at": self.day(3)}}, thursday, "🟢 FAF Develop left out: merge conflict"),
                ({"left_out": {"reason": "merge conflict", "at": self.day(-3)}}, T0, planned + bn.stamp(thursday))):
            with self.subTest(staged=staged, at=at):
                comments = [self.comment(1, develop, staged)] if staged else []
                self.assertEqual(bn.version_lines(CONFIG, self.data(testing=[DEVELOP]), comments, at), [expected])

    def test_long_headings_are_left_to_the_announcement(self):
        old, new = (f"**{'x' * 4100}**\n- Damage: 1 -> {value}" for value in (2, 3))
        self.assertEqual(bn.changelog_changes(old, new), [])

    def test_many_images_are_split_over_galleries(self):
        parts = bn.layout([[(f"https://x.test/{i}.png", "") for i in range(23)]], 4000, 10, "more")
        self.assertEqual([len(part["items"]) for part in parts], [10, 10, 3])

    def test_changed_lines_of_a_changelog(self):
        old = ("- Text about it (#1).\n\n  **{% unit u1 %}Tank{% endunit %}:**\n\n  - Main gun:\n    - Damage: 10 -> 12\n    - Range: 20 -> 22\n"
               "  - Speed: 3\n  - Gone: 1 -> 2")
        new = ("- Text about it (#1, #2).\n\n  **{% unit u1 %}Tank{% endunit %}:**\n\n  - Speed: 4\n  - Main gun:\n    - Range: 20 -> 22\n"
               "    - Damage: 11 -> 13\n    - Rate: 1 -> 2\n  - Extra words")
        unit = "**Tank (u1):**"
        self.assertEqual(bn.changelog_changes(old, new), [
            (unit, "Speed: 4 (instead of 3)"), (unit, "Main gun: Damage: 11 -> 13 (instead of 10 -> 12)"),
            (unit, "Main gun: Rate: 1 -> 2 (added)"), (unit, "Extra words (added)"), (unit, "Gone: 1 -> 2 (removed)")])
        self.assertEqual(bn.changelog_changes("- A: 1 -> 2\n- B: 1 -> 2", "- B: 1 -> 2\n- A: 1 -> 3"), [("", "A: 1 -> 3 (instead of 2)")])
        self.assertEqual(bn.changelog_changes("The tank is faster now.", "The tank is much faster now."), [("", "The tank is much faster now. (reworded)")])
        # The link to the announcement is shown instead
        for before, after in (("", "a"), ("a", ""), ("a", "a|b\n-|-\nc|d"), ("a", "b" * 400), (old, old)):
            self.assertEqual(bn.changelog_changes(before, after), [])

    def test_next_deployment_waits_for_the_stage_run(self):
        develop = next(c for c in CONFIG if c["label"] == DEVELOP)
        # Staged Thursday 20:00, deployed Thursday 21:00 (both UTC)
        self.assertEqual(bn.next_deployment(develop, T0), datetime(2026, 12, 17, 21, 0, tzinfo=timezone.utc))
        after_stage = datetime(2026, 12, 17, 20, 30, tzinfo=timezone.utc)
        self.assertEqual(bn.next_deployment(develop, after_stage), datetime(2026, 12, 24, 21, 0, tzinfo=timezone.utc))

class PullRequestTests(unittest.TestCase):
    def setUp(self):
        self.gh, self.news = FakeGitHub(), FakeDiscord()
        self.gh.snippets[1] = SNIPPET

    def sync(self, at):
        return bn.sync_pr(self.gh, self.news, CONFIG, 1, at)

    def test_unlabeled_pull_requests_are_ignored(self):
        self.gh.add_pr(1, [BETA])
        self.assertEqual(self.sync(T0), "not news")
        self.assertEqual(self.news.posts, [])

    def test_review_alone_is_not_news(self):
        self.gh.add_pr(1, ["balance: needs review"])
        self.assertEqual(self.sync(T0), "not announced")
        self.assertEqual(self.news.posts, [])

    def test_testing_label_announces_and_updates_wait_for_quiet(self):
        pr = self.gh.add_pr(1, ["balance: community interest", BETA])
        self.assertEqual(self.sync(T0), "announced")
        self.assertIn("**Yolona Oss", self.news.posts[0]["content"])
        self.assertIn("\n**Testing**\n🟡 FAF Beta planned <t:", self.news.posts[0]["content"])
        self.assertTrue(self.news.posts[0]["content"].endswith(f"-# Feedback: [comment on GitHub](<{bn.pr_url(1)}>) before it's merged"))
        self.assertIn("discord.com/channels/", self.gh.comments_of[1][0]["body"])

        self.assertEqual(self.sync(T0), "unchanged")
        pr["head"]["sha"] = "b" * 40
        self.gh.snippets[1] = SNIPPET.replace("1 -> 2", "1 -> 3")
        self.assertEqual(self.sync(T0 + timedelta(hours=1)), "pending")
        self.assertEqual(self.sync(T0 + timedelta(hours=2)), "unchanged")

        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=24)), [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=25, minutes=1)), [1])
        update = self.news.posts[-1]["content"]
        self.assertIn(f"**Updated:** [new commits](<{bn.pr_url(1)}/files/{'a' * 40}..{'b' * 40}>)\n", update)
        self.assertTrue(update.endswith("(xsb2401)\n- Mass Cost: 1 -> 3 (instead of 2)"), update)
        self.assertEqual(self.news.silent, [False, True])
        self.assertIn("1 -> 3", self.news.edits[-1][1])
        self.assertEqual(data_of(self.gh, 1)["pending"], [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(days=3)), [])

    def test_new_commits_link_works_after_a_force_push(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        for at, head in ((1, "b"), (2, "c")):
            pr["head"]["sha"] = head * 40
            self.sync(T0 + timedelta(hours=at))
        self.gh.force_pushed = True
        flush(self.gh, self.news, CONFIG, T0 + timedelta(days=2))
        # Since the last post, not since the last push
        self.assertIn(f"/compare/{'a' * 40}..{'c' * 40}", self.news.posts[-1]["content"])

    def test_a_change_that_is_undone_is_not_posted(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA], title="A")
        self.sync(T0)
        for at, title in ((1, "B"), (2, "A")):
            pr["title"] = title
            self.assertEqual(self.sync(T0 + timedelta(hours=at)), "pending")
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(days=2)), [])
        self.assertEqual((len(self.news.posts), bn.due(self.gh, CONFIG, T0 + timedelta(days=9))), (1, []))

    def test_state_from_before_the_shown_fields(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        state = bn.State(self.gh, 1).load()
        del state.data["shown"]
        state.save({}, "", True)
        pr.update(title="B", head={"sha": "b" * 40})
        self.sync(T0 + timedelta(hours=1))
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(days=2)), [1])
        self.assertIn(f"**Updated:** [new commits](<{bn.pr_url(1)}/commits>), title", self.news.posts[-1]["content"])

    def test_each_change_restarts_the_quiet_period(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0 + timedelta(hours=1))
        pr["head"]["sha"] = "c" * 40
        self.assertEqual(self.sync(T0 + timedelta(hours=23)), "pending")
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=26)), [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=47, minutes=1)), [1])

    def test_updates_estimate_from_the_change_not_the_flush(self):
        develop = next(c for c in CONFIG if c["label"] == DEVELOP)
        pr = self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        change = datetime(2026, 12, 17, 19, 0, tzinfo=timezone.utc)  # before Thursday's stage run
        self.sync(change - timedelta(days=1))
        pr["head"]["sha"] = "b" * 40
        self.sync(change)
        flushed = change + timedelta(days=1)
        thursday = bn.next_deployment(develop, change)
        self.gh.create_comment(1, f"{staging.status_marker(develop)}\n<!-- staging-data: " + staging.encode(
            {"deployed": {"sha": "b" * 40, "since": staging.iso(thursday)}}) + " -->")
        flush(self.gh, self.news, CONFIG, flushed)
        self.assertIn(f"since {bn.stamp(thursday)}", self.news.edits[-1][1])
        self.assertIn(f"since {bn.stamp(thursday)}", self.news.posts[-1]["content"])

    def test_reopening_is_recorded_so_a_later_merge_is_posted(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr.update(state="closed", labels=[{"name": "balance: needs review"}])
        self.assertEqual(self.sync(T0 + timedelta(hours=1)), "closed")
        pr.update(state="open")
        self.assertEqual(self.sync(T0 + timedelta(hours=2)), "reopened")
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0 + timedelta(hours=3)), "merged")

    def test_a_merge_right_after_reopening_is_posted(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr.update(state="closed")
        self.assertEqual(self.sync(T0), "closed")
        # The merge's job replaced the waiting job of the reopening
        pr.update(merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0), "merged")
        self.assertEqual(self.sync(T0), "already final")

    def test_merge_waiting_for_the_update_is_posted_as_the_merge(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0 + timedelta(hours=1))
        at = T0 + timedelta(days=2)
        self.assertEqual(bn.due(self.gh, CONFIG, at), [1])
        # Merged before the started job runs: the job posts the merge, not the update
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(bn.run_pr(self.gh, self.news, CONFIG, 1, at), "merged")
        self.assertIn("**Merged:** 🟣", self.news.posts[-1]["content"])
        self.assertEqual(bn.run_pr(self.gh, self.news, CONFIG, 1, at), "already final")
        self.assertEqual(data_of(self.gh, 1)["status"], "merged")

    def test_the_hourly_job_only_starts_pull_request_jobs(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0 + timedelta(hours=1))
        posts = len(self.news.posts)
        with mock.patch.object(staging, "LIVE", True):
            self.assertEqual(bn.dispatch(self.gh, bn.due(self.gh, CONFIG, T0 + timedelta(days=2))), [1])
        self.assertEqual(self.gh.dispatched, ["pr=1"])
        self.assertEqual(len(self.news.posts), posts)

    def test_one_failing_dispatch_does_not_block_the_others(self):
        started = []

        def api(path, method, body):
            if body["inputs"]["pr"] == "1":
                raise RuntimeError("HTTP 500")
            started.append(body["inputs"]["pr"])

        self.gh.api = api
        with mock.patch.object(staging, "LIVE", True), self.assertRaisesRegex(RuntimeError, "#1"):
            bn.dispatch(self.gh, [1, 2])
        self.assertEqual(started, ["2"])

    def test_one_unreadable_state_does_not_block_the_others(self):
        for number in (1, 2):
            pr = self.gh.add_pr(number, ["balance: needs review", BETA])
            bn.sync_pr(self.gh, self.news, CONFIG, number, T0)
            pr["head"]["sha"] = "b" * 40
            bn.sync_pr(self.gh, self.news, CONFIG, number, T0)
        comments = self.gh.comments

        def broken(number):
            if number == 1:
                raise RuntimeError("HTTP 500")
            return comments(number)

        with mock.patch.object(self.gh, "comments", broken):
            self.assertEqual(bn.due(self.gh, CONFIG, T0 + timedelta(days=2)), [2])
        # Damaged metadata doesn't stop the others either, but the job fails
        self.gh.comments_of[1][0]["body"] = f"{bn.MARKER}\n<!-- balance-news-data: {{broken}} -->"
        with mock.patch.object(staging, "LIVE", True), self.assertRaisesRegex(RuntimeError, "#1$"):
            bn.run_flush(self.gh, CONFIG, T0 + timedelta(days=2))
        self.assertEqual(self.gh.dispatched, ["pr=2"])

    def test_removing_the_testing_label_stops_updates(self):
        pr = self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        self.sync(T0)
        pr["head"]["sha"] = "c" * 40
        self.sync(T0 + timedelta(hours=1))
        pr["labels"] = [{"name": "balance: needs review"}]
        self.assertEqual(self.sync(T0 + timedelta(hours=2)), "stopped")
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(days=2)), [])
        self.assertEqual(len(self.news.posts), 1)

    def run_pr(self, at):
        return bn.run_pr(self.gh, self.news, CONFIG, 1, at)

    def test_a_removed_label_and_a_reopening_correct_the_announcement(self):
        review = [{"name": "balance: needs review"}]
        pr = self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        self.run_pr(T0)
        pr["title"] = "Not posted yet"
        pr["labels"] = review
        self.assertEqual(self.run_pr(T0 + timedelta(hours=1)), "stopped, corrected")
        self.assertIn("**Change 1** ", self.news.edits[-1][1])
        self.assertIn("\n**Not in testing**\n", self.news.edits[-1][1])
        pr.update(state="closed")
        self.assertEqual(self.run_pr(T0 + timedelta(hours=2)), "closed")
        self.assertIn("**Closed without merging**\nNever deployed", self.news.edits[-1][1])
        pr.update(state="open")
        self.assertEqual(self.run_pr(T0 + timedelta(hours=3)), "reopened, corrected")
        self.assertIn("**Not in testing**", self.news.edits[-1][1])
        pr["labels"] = review + [{"name": BETA}]
        self.assertEqual(self.run_pr(T0 + timedelta(hours=4)), "pending, corrected")
        self.assertIn("**Testing**\n🟡", self.news.edits[-1][1])
        self.assertEqual(len(self.news.posts), 2)
        edits = len(self.news.edits)
        self.assertEqual(self.run_pr(T0 + timedelta(hours=5)), "unchanged")
        self.assertEqual(len(self.news.edits), edits)

    def test_a_deployment_corrects_the_announcement(self):
        develop = CONFIG[1]
        self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        self.run_pr(T0)
        deployment = bn.next_deployment(develop, T0)
        # Nothing is known yet at the planned time. GitHub starts it hours late
        for hours in (-1, 0, 19):
            self.assertEqual(bn.due(self.gh, CONFIG, deployment + timedelta(hours=hours)), [])

        def staged(at, **data):
            self.gh.create_comment(1, f"{staging.status_marker(develop)}\n<!-- staging-data: {staging.encode(data)} -->")
            self.assertEqual(bn.due(self.gh, CONFIG, at), [1])
            self.assertEqual(self.run_pr(at), "unchanged, corrected")
            self.assertEqual(bn.due(self.gh, CONFIG, at + timedelta(hours=1)), [])
            return self.news.edits[-1][1]
        late, week = deployment + timedelta(hours=19), timedelta(days=7)
        self.assertIn("🟢 FAF Develop left out: no approved commit",
                      staged(late, left_out={"reason": "no approved commit", "at": staging.iso(late)}))
        self.assertIn(f"🟢 FAF Develop since {bn.stamp(late + week)}",
                      staged(late + week, deployed={"sha": "a" * 40, "since": staging.iso(late + week)}))
        self.assertIn("🟢 FAF Develop left out: merge conflict",
                      staged(late + 2 * week, deployed=None, left_out={"reason": "merge conflict", "at": staging.iso(late + 2 * week)}))
        self.assertEqual(len(self.news.posts), 1)

    def test_a_removed_snippet_stays_until_the_update(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.gh.snippets[1] = SNIPPET
        self.run_pr(T0)
        pr["head"]["sha"] = "b" * 40
        del self.gh.snippets[1]
        self.assertEqual(self.run_pr(T0 + timedelta(hours=1)), "pending")
        self.assertEqual(self.news.edits, [])
        self.assertEqual(self.run_pr(T0 + timedelta(hours=26)), "updated")
        self.assertNotIn("Mass Cost: 1 -> 2", self.news.edits[-1][1])

    def test_a_deleted_announcement_is_posted_again_when_it_changes(self):
        develop = CONFIG[1]
        self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        self.run_pr(T0)
        first = str(self.news.next_id)
        self.news.deleted.add(first)
        at = bn.next_deployment(develop, T0)
        self.gh.create_comment(1, f"{staging.status_marker(develop)}\n<!-- staging-data: " + staging.encode(
            {"deployed": {"sha": "a" * 40, "since": staging.iso(at)}}) + " -->")
        self.assertEqual(self.run_pr(at), "unchanged, corrected")
        self.assertIn("🟢 FAF Develop since", self.news.posts[-1]["content"])
        self.assertNotEqual(bn.State(self.gh, 1).load().data["message"], first)
        self.assertEqual((self.run_pr(at), len(self.news.posts)), ("unchanged", 2))

    def test_a_renamed_snippet_stays_in_the_announcement(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.gh.snippets[1] = SNIPPET
        self.run_pr(T0)
        pr["head"]["sha"] = "b" * 40
        api = self.gh.api

        def renamed(path, *args):
            if path.endswith(f"balance.1.md?ref={'a' * 40}"):
                raise RuntimeError("HTTP 404")
            return api(path, *args)
        with mock.patch.object(self.gh, "api", renamed):
            self.run_pr(T0 + timedelta(hours=1))
        self.assertEqual(self.news.edits, [])

    def test_a_missed_deployment_is_planned_again(self):
        self.gh.add_pr(1, ["balance: needs review", DEVELOP])
        self.run_pr(T0)
        deployment = bn.next_deployment(CONFIG[1], T0)
        late = deployment + timedelta(hours=25)
        self.assertEqual(self.run_pr(late), "unchanged, corrected")
        self.assertIn(bn.stamp(deployment + timedelta(days=7)), self.news.edits[-1][1])
        self.assertEqual(bn.due(self.gh, CONFIG, late), [])

    def test_deployments_and_the_release_correct_a_merge(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.run_pr(T0)
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.run_pr(T0), "merged")
        outcome = self.news.posts[-1]["id"]
        self.assertEqual(self.run_pr(T0), "already final")
        self.gh.deployed["deploy/fafdevelop"] = {1}
        at = T0 + timedelta(days=4)
        self.assertEqual(self.run_pr(at), "already final, corrected")
        for message, text in self.news.edits[-2:]:
            self.assertRegex(text, rf"with the next release\n🟡 FAF Beta planned .*\n🟢 FAF Develop since {bn.stamp(at)}")
        self.gh.deployed["deploy/faf"] = {1}
        self.assertEqual(self.run_pr(T0 + timedelta(days=9)), "already final, corrected")
        self.assertEqual([m for m, _ in self.news.edits[-2:]], [data_of(self.gh, 1)["message"], outcome])
        for _, text in self.news.edits[-2:]:
            self.assertIn("**Merged:** 🟣 live game since version 3841", text)
            self.assertNotIn("FAF Beta", text)
        self.gh.version = 3842
        self.assertEqual(self.run_pr(T0 + timedelta(days=99)), "already final")
        self.assertEqual(len(self.news.posts), 2)

    def test_a_closing_links_the_comment_written_with_it(self):
        for number, author, minutes, linked in ((1, "maintainer", 0, True), (2, "someone", 0, False), (3, "maintainer", 5, False)):
            pr = self.gh.add_pr(number, ["balance: needs review", BETA])
            bn.run_pr(self.gh, self.news, CONFIG, number, T0)
            comment = self.gh.create_comment(number, "Replaced by #7400", author)
            comment["created_at"] = staging.iso(T0 - timedelta(minutes=minutes))
            pr.update(state="closed")
            self.gh.closed_by = user("maintainer")
            self.assertEqual(bn.run_pr(self.gh, self.news, CONFIG, number, T0), "closed")
            text = self.news.posts[-1]["content"]
            self.assertEqual(f"**Closed without merging** ([reason](<{comment['html_url']}>))" in text, linked)
            self.assertNotIn("Replaced", text)
            self.assertNotIn("maintainer", text)

    def test_merge_is_posted_right_away_once(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0 + timedelta(minutes=5)), "merged")
        self.assertIn("live game with the next release", self.news.posts[-1]["content"])
        self.assertEqual(self.sync(T0 + timedelta(minutes=6)), "already final")
        self.assertEqual(len(self.news.posts), 2)

    def test_merging_an_unannounced_pull_request_announces_it(self):
        self.gh.add_pr(1, ["balance: needs review"], state="closed", merged=True)
        self.assertEqual(self.sync(T0), "announced")
        self.assertIn("**Merged:** 🟣 live game with the next release\n🟡 FAF Beta planned", self.news.posts[0]["content"])

    def test_a_change_during_the_job_waits_for_its_own_quiet_period(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0)
        pr["title"] = "Edited while the update job runs"
        later = T0 + timedelta(days=2)
        self.assertFalse(bn.flush_pr(self.gh, self.news, CONFIG, 1, later))
        self.assertEqual(len(self.news.posts), 1)
        self.assertEqual(self.sync(later), "pending")
        self.assertEqual(flush(self.gh, self.news, CONFIG, later + timedelta(hours=23)), [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, later + timedelta(hours=24)), [1])

    def test_a_commit_while_the_snippet_is_read_waits_too(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0)
        self.gh.while_reading = lambda: pr["head"].update(sha="c" * 40)
        later = T0 + timedelta(days=2)
        self.assertFalse(bn.flush_pr(self.gh, self.news, CONFIG, 1, later))
        self.assertEqual((len(self.news.posts), self.news.edits), (1, []))
        self.assertEqual(self.sync(later), "pending")
        self.assertEqual(flush(self.gh, self.news, CONFIG, later + timedelta(hours=24)), [1])

    def test_only_canonical_numbers_are_accepted(self):
        self.assertEqual(bn.item_number("7462"), 7462)
        for text in ("07462", "+7462", " 7462", "7_462", "0", "x"):
            with self.assertRaises(ValueError):
                bn.item_number(text)

    def test_an_old_merge_is_not_news(self):
        self.gh.add_pr(1, ["balance: needs review"], state="closed", merged=True)
        self.assertEqual(self.sync(T0 + timedelta(days=8)), "not announced")
        self.assertEqual(self.news.posts, [])

    def test_a_merge_labeled_later_estimates_from_the_merge(self):
        self.gh.add_pr(1, ["balance: needs review"], state="closed", merged=True)
        self.assertEqual(self.sync(T0 + timedelta(days=6)), "announced")
        text = self.news.posts[0]["content"]
        self.assertIn(bn.stamp(bn.next_deployment(CONFIG[0], T0)), text)
        # That deployment is over and the change isn't on its branch
        self.assertIn(bn.stamp(bn.next_deployment(CONFIG[1], T0) + timedelta(days=7)), text)

    def test_a_merge_labeled_after_a_deployment_that_has_it(self):
        self.gh.add_pr(1, ["balance: needs review"], state="closed", merged=True)
        self.gh.deployed["deploy/fafdevelop"] = {1}
        self.assertEqual(self.sync(T0 + timedelta(days=6)), "announced")
        self.assertIn("🟢 FAF Develop already has it", self.news.posts[0]["content"])

    def test_a_deleted_announcement_is_posted_again(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        old = data_of(self.gh, 1)["message"]
        self.news.deleted.add(old)
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0), "merged")
        self.assertIn("**Merged:** 🟣", self.news.posts[-1]["content"])
        data = data_of(self.gh, 1)
        self.assertNotEqual(data["message"], old)
        self.assertIn(f"/{data['message']}", self.gh.comments_of[1][0]["body"])

    def test_only_a_missing_message_counts_as_deleted(self):
        discord = bn.Discord("https://discord.test/webhook", "test")
        for error, result in ((None, True), ("Discord PATCH failed: 404 {}", False)):
            with mock.patch.object(staging, "LIVE", True), \
                    mock.patch.object(discord, "_request", side_effect=error and RuntimeError(error)):
                self.assertIs(discord.edit("1", {"components": []}), result)
        with mock.patch.object(staging, "LIVE", True), \
                mock.patch.object(discord, "_request", side_effect=RuntimeError("Discord PATCH failed: 500 ")):
            with self.assertRaises(RuntimeError):
                discord.edit("1", {"components": []})

    def test_dry_run_writes_no_comment(self):
        self.gh.add_pr(1, ["balance: needs review", BETA])
        dry = bn.Discord("", "dry")
        bn.sync_pr(self.gh, dry, CONFIG, 1, T0)
        self.assertEqual(self.gh.comments(1), [])
        self.assertEqual(len(dry.printed), 1)


class MarkdownTests(unittest.TestCase):
    """What GitHub renders and Discord doesn't, or renders as something else"""

    def check(self, *cases):
        for github, discord in cases:
            with self.subTest(github):
                self.assertEqual(re.sub("[\1\2]", "", convert(github, "o/r")), discord)

    def test_a_hostile_comment_is_converted_quickly(self):
        start = time.monotonic()
        for text in ("<summary>" + " " * 65000, "<summary>" * 7000, " " * 65000 + "</summary>"):
            convert(text, REPO)
        self.assertLess(time.monotonic() - start, 20)
        self.assertEqual(convert("<summary>\n a b </summary>c", REPO), "**a b**\nc")

    def test_code_written_as_a_tag_is_left_alone(self):
        self.assertEqual(convert("<code>#12 @author</code> and <kbd>a</kbd> `#1`", REPO), "`#12 @author` and `a` `#1`")
        self.assertNotIn("\0", convert("<code>a `#1` b</code>", REPO))

    def test_a_list_after_a_paragraph_in_an_item(self):
        text = "- Unit\n\n  Text\n\n  - A:\n    - x\n\n    More\n\n    - y\n  - B:\n    - z"
        self.assertEqual(convert(text, REPO).split("\n")[-3:], ["- y", "- B:", "  - z"])

    def test_what_both_render_is_kept(self):
        same = "# A\n### B\n**b** *i* _i_ ~~s~~ ***bi*** `c`\n- a\n  - b\n1. c\n> q\nsnake__case__name 2*3 C# a@b.c"
        self.check((same, same))

    def test_quotes(self):
        self.check((">a", "> a"), ("> a\n>\n> b", "> a\n> \n> b"), ("> > a", "> a"), (">>> a", "> a"),
                   ("> [!NOTE]\n> a", "> **Note**\n> a"))

    def test_blocks(self):
        self.check(("#### A", "### A"), ("A\n===\nB\n---\nc", "# A\n## B\nc"), ("a\n\n---\n\nb", "a\n\nb"),
                   ("- [ ] a\n- [x] b", "- ☐ a\n- ☑ b"), ("+ a", "- a"), ("-# a", "\\-# a"),
                   ("- a\n---\nb", "- a\n\nb"))

    def test_tables(self):
        self.check(("|a|`b`|\n|-|-:|\n|**long one**|2|\n|[x](https://t.test)|\nend",
                    "```\n| a        |   b |\n|----------|-----|\n| long one |   2 |\n| x        |     |\n```\nend"))
        self.assertEqual(to_blocks("t\n\na|b|c\n-|-|-\nU|" + "x" * 40 + " #1|\n`V`|y|z\n\ne", "o/r"), [
            "t", ("**U**\nb: " + "x" * 40 + " [#1](<https://github.com/o/r/issues/1>)", "**V**\nb: y\nc: z"), "e"])

    def test_lists(self):
        self.check(("- a\n\n  **B:**\n\n  - c\n    - d\n\n      e\n\n    - f", "- a\n\n  **B:**\n\n- c\n  - d\n\n    e\n\n- f"),
                   ("- a\n\n  - b\n\n- c", "- a\n  - b\n\n- c"), ("- a\n  b\n  - c", "- a\n  b\n  - c"),
                   ("> - a\n>   - b", "> - a\n>   - b"), ("a\n   1. b\n   2. c", "a\n1. b\n2. c"))

    def test_characters_with_another_meaning(self):
        self.check(("__b__ and ||c||", r"**b** and \|\|c\|\|"))

    def test_html(self):
        self.check(("a<!-- x\ny -->b", "ab"), ("a<br>b", "a\nb"), ("<b>a</b> <kbd>K</kbd>", "**a** `K`"),
                   ("<details><summary>S</summary>\n\na\n</details>", "**S**\n\na"),
                   ('<img width="1" alt="A" src="https://i.test/1">', "[image: A](<https://i.test/1>)"),
                   ("a <b and <t:1:R>", "a <b and <t:1:R>"))

    def test_links(self):
        self.check(("![A](https://i.test/1)", "[image: A](<https://i.test/1>)"),
                   ("![image](https://i.test/1)", "[image](<https://i.test/1>)"),
                   ('[a [b]](https://t.test/ "T")', "[a [b]](<https://t.test/>)"),
                   ("[![A](https://i.test/1)](https://t.test)", "[A](<https://t.test>)"),
                   ("[https://t.test](https://t.test)", "<https://t.test>"),
                   ("https://t.test/__a__/#12 <https://t.test>", "<https://t.test/__a__/#12> <https://t.test>"))

    def test_images_and_videos_are_previewed(self):
        asset = "https://github.com/user-attachments/assets/1-2"
        self.check((f"![A]({asset})", f"[image: A]({asset})"), (f"a\n{asset}\nb", f"a\n[video]({asset})\nb"),
                   ("![A](https://i.test/1.PNG?x)", "[image: A](https://i.test/1.PNG?x)"),
                   (f"![image]({asset})\n![B]({asset})\n```\nc\n```\n{asset}\nhttps://i.test/1.png",
                    f"[image]({asset})\n[image: B]({asset})\n```\nc\n```\n[video]({asset})\n[image](https://i.test/1.png)"),
                   ("(https://t.test/a), https://t.test/b.", "(<https://t.test/a>), <https://t.test/b>."),
                   ("https://t.test/a_(b)", "<https://t.test/a_(b)>"))

    def test_references(self):
        self.check(("(#12), a/b#3", "([#12](<https://github.com/o/r/issues/12>)), [a/b#3](<https://github.com/a/b/issues/3>)"),
                   ("@a-b, a@b.c, @x/team", "[@a-b](<https://github.com/a-b>), a@b.c, @x/team"),
                   ("[see #12 by @a](https://t.test)", "[see #12 by @a](<https://t.test>)"))

    def test_space_below_code(self):
        self.check(("a\n\n```\n\nb\n```\n\nc", "a\n\n```\n\nb\n```\nc"), ("a|b\n-|-\n\nc", "```\n| a   | b   |\n|-----|-----|\n```\nc"))

    def test_code_is_kept(self):
        self.check(("`#1 @a __b__ ||c|| <br>`", "`#1 @a __b__ ||c|| <br>`"),
                   ("```lua\n#1 @a\n#### b\n\n\n```\n#1", "```lua\n#1 @a\n#### b\n\n```\n[#1](<https://github.com/o/r/issues/1>)"),
                   ("~~~\na\n~~~", "```\na\n```"), ("```\na", "```\na\n```"))

    def test_cutting_leaves_nothing_open(self):
        self.assertEqual(cut("short", 10, "more"), "short")
        for text in ("```\n" + "code\n" * 99 + "```", "word [a long link](<https://t.test/x>) " * 20, "x" * 500, "[a b](<u>)\n" * 90):
            for limit in range(60, 200):
                short = cut(text, limit, "[more](<u>)")
                self.assertLessEqual(len(short), limit)
                self.assertEqual(short.count("```") % 2, 0)
                self.assertEqual(short.count("["), short.count(">)"), short)
                self.assertTrue(short.endswith("\n[more](<u>)"))


class IssueTests(unittest.TestCase):
    def setUp(self):
        self.gh, self.forum = FakeGitHub(), FakeDiscord()
        self.issue = self.gh.add_issue(5, body="x" * 9000, title="[Balance Idea]: Tight ASF formation")

    def sync(self):
        return bn.sync_issue(self.gh, self.forum, 5)

    def test_forum_post_and_state_changes(self):
        self.assertEqual(self.sync(), "posted")
        post = self.forum.posts[0]
        self.assertEqual(post["thread_name"], self.issue["title"])
        self.assertTrue(post["content"].startswith("xx"))
        self.assertEqual((post["message"]["username"], post["message"]["avatar_url"]),
                         ("author (GitHub)", "https://avatars.test/author"))
        self.assertIn("more on GitHub", post["content"])
        self.assertEqual(self.sync(), "unchanged")
        self.issue.update(state="closed", state_reason="not_planned", closed_by=user("maintainer"))
        self.assertEqual(self.sync(), "closed")
        self.assertIn("**Closed as not planned** ([#5](<https://github.com/FAForever/fa/issues/5>))", self.forum.posts[-1]["content"])
        self.assertEqual(self.forum.posts[-1]["thread"], data_of(self.gh, 5)["thread"])
        self.issue.update(state="open", state_reason="reopened")
        self.assertEqual(self.sync(), "open")
        self.assertIn("Reopened", self.forum.posts[-1]["content"])

    def test_comments_are_cross_posted_once_and_before_the_closing(self):
        self.gh.create_comment(5, "Before the label", "a")
        self.sync()
        self.gh.create_comment(5, "Reply to #7 " + "y" * 5000, "maintainer")
        self.gh.create_comment(5, "Summary", "coderabbitai[bot]")
        self.issue.update(state="closed", state_reason="completed")
        self.sync()
        self.assertEqual(self.sync(), "unchanged")
        first, before, reply, closed = [p["content"] for p in self.forum.posts]
        self.assertIn("Before the label", before)
        self.assertIn("issues/7>)", reply)
        self.assertIn("-# Replies here don't reach GitHub. [Reply to maintainer there](<", reply)
        self.assertIn("Closed as completed", closed)

    def test_images_and_videos_are_in_place(self):
        asset = "https://github.com/user-attachments/assets/"
        text = f"a\n![A]({asset}1)\n\n  - b ![image]({asset}2) ![B]({asset}3)\n{asset}4\n```\n{asset}5\n```"
        self.assertEqual(to_blocks(text, "o/r"), [
            "a", [(f"{asset}1", "A")], f"- b [image]({asset}2) [image: B]({asset}3)", [(f"{asset}2", ""), (f"{asset}3", "B")],
            [(f"{asset}4", "")], f"```\n{asset}5\n```"])
        self.issue["body"] = f"![A]({asset}1)\nb"
        self.sync()
        gallery, b, separator, tail = self.forum.posts[0]["message"]["components"]
        self.assertEqual(gallery["items"], [{"media": {"url": f"{asset}1"}, "description": "A"}])
        self.assertEqual((b["content"], separator["type"]), ("b", bn.SEPARATOR))

    def test_long_posts_fit(self):
        image = "![A](https://github.com/user-attachments/assets/1)\n"
        # The fake checks the limits
        for body in ("", image * 60, ("word " * 60 + "\n" + image) * 30, *("x" * n + "\n" + image + "y" * 500 for n in range(3600, 3850, 7)), image * 35 + "z" * 5000):
            for login in ("author", "Discord-Clyde", "a" * 39):
                self.gh.add_issue(7, body=body)["user"] = user(login)
                self.gh.comments_of.pop(7, None)
                bn.sync_issue(self.gh, self.forum, 7)
                post = self.forum.posts[-1]
                self.assertEqual("more on GitHub" in post["content"], len(body) > 1000)
                self.assertIn("Replies here don't reach GitHub", post["content"])

    def test_a_refused_comment_does_not_hold_back_the_others(self):
        self.sync()
        first, second = (self.gh.create_comment(5, text, "someone")["id"] for text in ("refused", "fine"))
        post = self.forum.post

        def refuse(message, **k):
            if "refused" in bn.shown(message):
                raise RuntimeError("Discord POST failed: 400 {}")
            return post(message, **k)
        with mock.patch.object(self.forum, "post", refuse):
            self.assertEqual(self.sync(), f"comment {first}, comment {second}")
        self.assertIn("fine", self.forum.posts[-1]["content"])
        self.assertEqual(self.sync(), "unchanged")

    def test_a_deleted_forum_post(self):
        self.sync()
        gone = 'Discord POST failed: 404 {"message": "Unknown Channel", "code": 10003}'
        with mock.patch.object(self.forum, "post", side_effect=RuntimeError(gone)):
            self.issue.update(state="closed", state_reason="completed")
            self.assertEqual(self.sync(), "the forum post is gone")
        for other in ("500", '404 {"message": "Unknown Webhook", "code": 10015}'):
            failing = mock.patch.object(self.forum, "post", side_effect=RuntimeError(f"Discord POST failed: {other}"))
            with self.subTest(other), failing, self.assertRaises(RuntimeError):
                self.sync()

    def test_other_issues_are_ignored(self):
        self.gh.add_issue(6, ["type: bug"])
        self.assertEqual(bn.sync_issue(self.gh, self.forum, 6), "not an idea")


class Crash(Exception):
    """A job that stopped at a request, before or after it took effect"""


class Simulation:
    """Random events on GitHub, run through the jobs like the workflow does:
    the runs of one item one after another, with only the newest one waiting.
    Events also happen between the requests of a running job, and jobs crash
    before or after a request that writes. Discord and GitHub are fakes, so it
    doesn't cover triggers, permissions, or what the real services accept"""

    number = 1

    def __init__(self, seed, crashes):
        self.random = random.Random(seed)
        self.gh, self.news = FakeGitHub(), FakeDiscord()
        self.at, self.crashes = T0, 0
        self.event_rate, self.crash_rate = 0.05, 0.04 if crashes else 0
        self.waiting = self.running = self.working = False
        self.log = []
        for target, name, writes in ((self.gh, "api", False), (self.gh, "comments", False), (self.gh, "_run", False),
                                     (self.gh, "create_comment", True), (self.gh, "edit_comment", True),
                                     (self.news, "post", True), (self.news, "edit", True)):
            setattr(target, name, self.request(getattr(target, name), writes))

    def request(self, call, writes):
        def run(*args, **kwargs):
            if not self.running:
                return call(*args, **kwargs)
            if self.random.random() < self.event_rate:
                self.running = False
                self.event()
                self.running = True
            crash = writes and self.random.random() < self.crash_rate and self.random.choice(("before", "after"))
            if crash != "before":
                result = call(*args, **kwargs)
            if crash:
                self.crashes += 1
                self.log.append(f"crash {crash} {call.__name__}")
                raise Crash
            return result
        return run

    def trigger(self):
        """The `if` of the job is evaluated with the labels at the event"""
        if self.triggers():
            self.waiting = True

    def work(self):
        while self.waiting:
            self.waiting, self.running, self.working = False, True, True
            try:
                self.log.append(f"run: {self.job()}")
            except Crash:
                pass
            self.running = self.working = False

    def play(self, steps=40):
        for _ in range(steps):
            self.event()
            # Otherwise the next event replaces the waiting run
            if self.random.random() < 0.7:
                self.work()
            self.check()
        # A run without a crash catches up on everything
        self.crash_rate = self.event_rate = 0
        self.settle()
        self.check()


class IssueSimulation(Simulation):
    def __init__(self, seed, crashes):
        super().__init__(seed, crashes)
        self.issue = self.gh.add_issue(1)
        self.written = []
        self.trigger()

    def triggers(self):
        return bn.IDEA_LABEL in bn.labels_of(self.issue)

    def job(self):
        return bn.sync_issue(self.gh, self.news, 1)

    def event(self):
        kind = self.random.choice(("comment", "comment", "bot", "state", "label"))
        self.log.append(kind)
        if kind == "comment":
            self.written.append(f"text {len(self.written)}.")
            self.gh.create_comment(1, self.written[-1], "someone")
        elif kind == "bot":
            # Ignored by the `if` of the job
            self.gh.create_comment(1, "bot text", "coderabbitai[bot]")
            return
        elif kind == "state":
            closed = self.issue["state"] == "open"
            self.issue.update(state="closed" if closed else "open", state_reason="completed" if closed else "reopened")
        else:
            self.issue["labels"] = [] if self.issue["labels"] else [{"name": bn.IDEA_LABEL}]
        self.trigger()

    def settle(self):
        self.issue.update(state="open", labels=[{"name": bn.IDEA_LABEL}])
        self.trigger()
        self.work()
        if self.random.random() < 0.5:
            self.issue.update(state="closed", state_reason="completed")
            self.trigger()
            self.work()
        texts = [p["content"] for p in self.news.posts]
        threads = [p for p in self.news.posts if p["thread_name"]]
        assert len(threads) - 1 <= self.crashes, "too many threads"
        posted = [t.split("\n")[0] for t in texts if t.startswith("text ")]
        assert list(dict.fromkeys(posted)) == self.written, "comments are missing or out of order"
        assert len(posted) - len(self.written) <= self.crashes, "comments are repeated without a crash"
        states = [t for t in texts if "Closed as" in t or "Reopened" in t]
        # Not after a crash: when a job crashes between posting the closing and
        # saving it, and the issue is reopened before the next job, nothing says so
        if not self.crashes:
            assert ("Closed as" in (states or [""])[-1]) == (self.issue["state"] == "closed"), "wrong state"
            assert all(("Closed as" in t) == (i % 2 == 0) for i, t in enumerate(states)), "states repeat"

    def check(self):
        for post in self.news.posts:
            assert "bot text" not in post["content"], "a bot's comment was posted"
        threads = {p["thread"] for p in self.news.posts if p["thread"]}
        assert len(threads) <= 1, "messages in different threads"


class PullRequestSimulation(Simulation):
    def __init__(self, seed, crashes):
        super().__init__(seed, crashes)
        self.pr = self.gh.add_pr(1, ["balance: needs review"])
        self.gh.snippets[1] = "text 0."
        self.count, self.changed = 0, T0
        self.trigger()

    def triggers(self):
        return any(label in bn.NEWS_LABELS for label in bn.labels_of(self.pr))

    def job(self):
        posts, before = len(self.news.posts), self.changed
        result = bn.run_pr(self.gh, self.news, CONFIG, 1, self.at)
        for post in self.news.posts[posts:]:
            if "**Updated:** " in post["content"]:
                assert self.at - before >= bn.QUIET, "an update was posted before the quiet period"
        return result

    def event(self):
        kinds = ["commit", "title", "testing", "testing", "news", "state", "merge", "deploy", "wait", "wait", "wait"]
        kind = self.random.choice(kinds)
        if self.working and kind == "wait":
            return
        self.log.append(kind)
        self.count += 1
        pr = self.pr
        if kind == "wait":
            self.at += timedelta(hours=self.random.choice((1, 5, 23, 24, 25, 60)))
            self.hourly()
            return
        if kind == "deploy":
            self.deploy()
            return
        if pr["merged"] and kind in ("commit", "state", "merge"):
            return
        if kind == "commit":
            pr["head"]["sha"] = f"{self.count:040x}"
            self.gh.snippets[1] = f"text {self.count}."
        elif kind == "title":
            pr["title"] = f"Title {self.count}"
        elif kind in ("testing", "news"):
            name = self.random.choice((BETA, DEVELOP)) if kind == "testing" else "balance: needs review"
            had = {"name": name} in pr["labels"]
            pr["labels"] = [n for n in pr["labels"] if n["name"] != name] + ([] if had else [{"name": name}])
            self.waiting = self.waiting or self.triggers()
            return
        elif kind == "state":
            pr["state"] = "closed" if pr["state"] == "open" else "open"
        elif self.random.random() < 0.3 and pr["state"] == "open":
            pr.update(state="closed", merged=True, merged_at=staging.iso(self.at))
        else:
            return
        if kind in ("commit", "title"):
            # Labels and states can change back before a job sees them
            self.changed = self.at
        self.trigger()

    def deploy(self):
        """A deployment of a test version, or a release. Those start the job of a
        merged pull request, an open one is found by the hourly job"""
        if self.pr["merged"]:
            branch = self.random.choice(("deploy/fafbeta", "deploy/fafdevelop", "deploy/faf"))
            self.gh.deployed.setdefault(branch, set()).add(1)
            self.trigger()
        elif self.pr["state"] == "open":
            cfg = self.random.choice(CONFIG)
            if cfg["label"] in bn.labels_of(self.pr):
                data = self.random.choice(({"deployed": {"sha": self.pr["head"]["sha"], "since": staging.iso(self.at)}},
                                           {"left_out": {"reason": "merge conflict", "at": staging.iso(self.at)}}))
                self.gh.create_comment(1, f"{staging.status_marker(cfg)}\n<!-- staging-data: {staging.encode(data)} -->")

    def hourly(self):
        if bn.due(self.gh, CONFIG, self.at):
            self.waiting = True

    def settle(self):
        if {"name": "balance: needs review"} not in self.pr["labels"]:
            self.pr["labels"].append({"name": "balance: needs review"})
        self.trigger()
        self.work()
        for _ in range(3):
            self.at += timedelta(hours=25)
            self.hourly()
            self.work()
        data = data_of(self.gh, 1)
        assert not (data.get("pending") and data["status"] == "open"), "an update is still due"
        if not data.get("message"):
            assert self.pr["state"] == "closed" or not self.testing(), "not announced"
            return
        shown = next((c for m, c in reversed(self.news.edits) if m == data["message"]), None) or next(
            p["content"] for p in self.news.posts if p["id"] == data["message"])
        if self.pr["merged"]:
            assert "**Merged:**" in shown, "the merge is missing"
            released = 1 in self.gh.deployed.get("deploy/faf", ())
            assert ("live game since version 3841" if released else "with the next release") in shown, "the release is wrong"
            for cfg in CONFIG if not released else ():
                if 1 in self.gh.deployed.get(bn.deploy_branch(cfg), ()):
                    assert f"{cfg['name']} planned" not in shown, "a deployment is missing"
        elif self.pr["state"] == "closed":
            assert "**Closed without merging**" in shown, "the closing is missing"
        elif not self.crashes:
            # See the state of issues above: the same after a crash
            assert ("**Testing**" if self.testing() else "**Not in testing**") in shown, "the testing is wrong"
        if self.pr["state"] == "open" and self.testing() and not self.crashes:
            assert self.pr["title"] in shown, "an old title"
            assert self.gh.snippets[1] in shown, "an old snippet"
            for cfg in CONFIG:
                deployed = bn.staging_data(cfg, self.gh.comments(1))[0].get("deployed")
                if cfg["label"] in bn.labels_of(self.pr) and deployed and deployed["sha"] == self.pr["head"]["sha"]:
                    assert f"{cfg['name']} since" in shown, "a deployment is missing"

    def testing(self):
        return any(label in (BETA, DEVELOP) for label in bn.labels_of(self.pr))

    def check(self):
        posts = [p["content"] for p in self.news.posts]
        merges = [t for t in posts if "**Merged:**" in t]
        assert len(merges) <= 1 + self.crashes, "a merge was posted twice"
        announced = [t for t in posts if "[announcement](" not in t]
        assert len(announced) <= 1 + self.crashes, "announced twice"


class SimulationTests(unittest.TestCase):
    """BALANCE_NEWS_SEEDS=5000 plays more of them, and a failure names the seed"""

    def play(self, simulation):
        for seed in range(int(os.environ.get("BALANCE_NEWS_SEEDS", "300"))):
            for crashes in (False, True):
                sim = simulation(seed, crashes)
                try:
                    sim.play()
                except Exception as error:
                    raise AssertionError(f"seed {seed}, crashes {crashes}: {error!r}\n" + "\n".join(sim.log[-40:])) from error

    def test_issues(self):
        self.play(IssueSimulation)

    def test_pull_requests(self):
        self.play(PullRequestSimulation)


class ScratchRepository(unittest.TestCase):
    """A scratch git repository on develop, which is also origin/develop"""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cwd = os.getcwd()
        os.chdir(self.tmp.name)
        self.git("init", "-q", "-b", "develop")
        self.git("config", "user.email", "t@example.test")
        self.git("config", "user.name", "Test")
        self.commit("base", "base.txt")
        self.git("update-ref", "refs/remotes/origin/develop", "HEAD")

    def tearDown(self):
        os.chdir(self.cwd)
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()

    def commit(self, message, path, content="x"):
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        Path(path).write_text(f"{content}\n{message}\n", encoding="utf-8")
        self.git("add", path)
        self.git("commit", "-q", "-m", message)
        return self.git("rev-parse", "HEAD")


class StagingTests(ScratchRepository):
    """A staging branch made like staging.py makes it, with commits pushed by
    hand on top"""

    def setUp(self):
        super().setUp()
        self.previous = self.staged(10)
        self.git("update-ref", "refs/heads/previous", self.previous)
        # The next stage run: develop got a merged balance PR, PR 10 was
        # dropped, PR 11 is new
        self.git("checkout", "-q", "develop")
        self.commit("Merged balance change (#12)", "merged.txt")
        self.commit("Merged other change (#13)", "other.txt")
        self.git("update-ref", "refs/remotes/origin/develop", "HEAD")
        self.staged(11)
        self.staged_merge(14)
        self.manual_plain = self.commit("Manual tweak", "tweak.txt")
        self.manual_balance = self.commit("Manual balance fix", "changelog/snippets/balance.manual.md", "Faster T1 tanks")
        self.staging = self.git("rev-parse", "HEAD")
        self.git("update-ref", "refs/remotes/origin/staging/fafbeta", self.staging)

    def staged(self, number):
        self.git("checkout", "-q", "--detach")
        Path(f"staged{number}.txt").write_text("x", encoding="utf-8")
        self.git("add", ".")
        self.git("commit", "-q", "-m", f"Change {number} (#{number})", "-m",
                 f"Staged from {staging.REPO_URL}/pull/{number} at {'d' * 40}")
        return self.git("rev-parse", "HEAD")

    def staged_merge(self, number):
        """A pull request staged with a merge commit, like staging.py does for
        pull requests that share commits. Its own commits are not hand pushes"""
        top = self.git("rev-parse", "HEAD")
        self.git("checkout", "-q", "-b", f"pr{number}", "refs/remotes/origin/develop")
        self.commit(f"PR {number} work", f"changelog/snippets/balance.{number}.md", "PR snippet")
        head = self.git("rev-parse", "HEAD")
        self.git("checkout", "-q", "--detach", top)
        self.git("merge", "-q", "--no-ff", head, "-m", f"Merge #{number}: Change {number}", "-m",
                 f"Staged from {staging.REPO_URL}/pull/{number} at {head}")

    def test_manual_commits_skip_staged_ones(self):
        commits = bn.manual_commits(self.staging, ["origin/develop"])
        self.assertEqual([c["sha"] for c in commits], [self.manual_plain, self.manual_balance])
        self.assertEqual(bn.commit_snippet(self.manual_plain), "")
        self.assertIn("Faster T1 tanks", bn.commit_snippet(self.manual_balance))

    def test_schedule_announces_manual_commits_once(self):
        gh, news = FakeGitHub(), FakeDiscord()
        cfg = CONFIG[0]
        posted = bn.announce_staging(gh, news, cfg, T0)
        self.assertEqual(posted, [self.manual_plain, self.manual_balance])
        self.assertEqual(len(news.posts), 1)
        content = news.posts[0]["content"]
        self.assertIn("Manual tweak", content)
        self.assertIn("\nFaster T1 tanks", content)
        # The stage run on the 1st at 22:00 replaces the branch
        self.assertIn(f"🟡 FAF Beta only if deployed by hand before {bn.stamp(datetime(2027, 1, 1, 22, 0, tzinfo=timezone.utc))}", content)
        self.assertIn("discord.com/channels/", gh.commit_comments[self.manual_balance][0]["body"])
        self.assertEqual(bn.announce_staging(gh, news, cfg, T0), [])
        self.assertEqual(bn.announce_staging(gh, news, CONFIG[1], T0), [])  # no such branch here

    def test_a_pushed_branch_is_one_post(self):
        gh, news, cfg = FakeGitHub(), FakeDiscord(), CONFIG[0]
        bn.announce_staging(gh, news, cfg, T0)
        long = "\n".join("z" * 90 for _ in range(40))  # the fake checks the length limit
        shas = [self.commit(f"wip {i} " + "y" * 300, "changelog/snippets/balance.wip.md", long) for i in range(12)]
        self.git("update-ref", "refs/remotes/origin/staging/fafbeta", "HEAD")
        self.assertEqual(bn.announce_staging(gh, news, cfg, T0), shas)  # not the ones announced before
        self.assertEqual(len(news.posts), 2)
        self.assertIn(f"{12 - bn.MAX_COMMITS} older commits", news.posts[1]["content"])
        self.assertIn(f"/compare/{self.staging}...{shas[-1]}", news.posts[1]["content"])
        self.assertEqual(bn.announce_staging(gh, news, cfg, T0), [])

    def test_pushed_snippets_are_quoted_as_they_ended_up(self):
        gh, news, cfg = FakeGitHub(), FakeDiscord(), CONFIG[0]
        for text in ("100 -> 200", "100 -> 150", "100 -> 120"):
            self.commit(f"Set {text}", "changelog/snippets/balance.9.md", text)
        self.commit("Try", "changelog/snippets/balance.8.md", "removed later")
        self.git("rm", "-q", "changelog/snippets/balance.8.md")
        self.commit("Drop it", "unrelated.txt")
        self.git("update-ref", "refs/remotes/origin/staging/fafbeta", "HEAD")
        bn.announce_staging(gh, news, cfg, T0)
        lines = news.posts[0]["content"].splitlines()
        self.assertIn("100 -> 120", lines)
        self.assertNotIn("100 -> 200", lines)
        self.assertNotIn("removed later", lines)

    def test_commits_on_both_branches_are_announced_for_both(self):
        gh, news = FakeGitHub(), FakeDiscord()
        self.git("update-ref", "refs/remotes/origin/staging/fafdevelop", self.staging)
        for _ in range(2):
            for cfg in CONFIG:
                bn.announce_staging(gh, news, cfg, T0)
        self.assertEqual([cfg["name"] in p["content"] for cfg, p in zip(CONFIG, news.posts)], [True, True])
        self.assertEqual(len(news.posts), 2)

    def test_short_posts_link_all_changes_too(self):
        gh, news, cfg = FakeGitHub(), FakeDiscord(), CONFIG[0]
        bn.announce_staging(gh, news, cfg, T0)
        shas = [self.commit(f"wip {i}", "wip.txt") for i in range(8)]
        self.git("update-ref", "refs/remotes/origin/staging/fafbeta", "HEAD")
        bn.announce_staging(gh, news, cfg, T0)
        self.assertIn("1 older commit, and:", news.posts[1]["content"])
        self.assertIn(f"/compare/{self.staging}...{shas[-1]}", news.posts[1]["content"])

    def test_an_unknown_previous_deployment_fails(self):
        self.git("tag", "unknown", self.previous)
        with self.assertRaisesRegex(RuntimeError, "not available"):
            bn.deployment_news(FakeGitHub(), FakeDiscord(), CONFIG[0], self.staging, "unknown", T0)

    def test_unavailable_previous_deployment_fails(self):
        with self.assertRaisesRegex(RuntimeError, "not available"):
            bn.deployment_news(FakeGitHub(), FakeDiscord(), CONFIG[0], self.staging, "e" * 40, T0)

    def test_deployment_news_lists_balance_changes(self):
        gh, news = FakeGitHub(), FakeDiscord()
        gh.add_pr(10, ["balance: needs review"])
        gh.add_pr(11, ["balance: community interest"])
        gh.add_pr(12, ["balance: needs review"], state="closed", merged=True)
        gh.add_pr(13, [], state="closed", merged=True)
        gh.add_pr(14, ["balance: needs review"])
        gh.create_comment(11, f"{bn.MARKER}\n<!-- balance-news-data: {staging.encode({'channel': '900', 'message': '7'})} -->")
        with mock.patch.object(staging, "LIVE", True):
            rows = bn.deployment_news(gh, news, CONFIG[0], self.staging, self.previous, T0)
        self.assertEqual(gh.dispatched, ["pr=11"])  # has an announcement to correct
        self.assertEqual(rows, {
            "🆕 **New**": [
                f"- Change 11 ([announcement](https://discord.com/channels/{bn.GUILD}/900/7), [#11](<{bn.pr_url(11)}>))",
                f"- Change 12 ([#12](<{bn.pr_url(12)}>)): merged",  # wasn't tested on this version
                f"- Change 14 ([#14](<{bn.pr_url(14)}>))",
                f"- Manual balance fix ([`{self.manual_balance[:7]}`](<{bn.commit_url(self.manual_balance)}>))"],
            "❌ **Removed from FAF Beta**": [f"- Change 10 ([#10](<{bn.pr_url(10)}>)): testing label removed"]})
        self.assertTrue(news.posts[0]["content"].startswith(
            f"🟡 **FAF Beta deployed**, playable from about {bn.stamp(T0 + timedelta(minutes=10), 't')}\n🆕 **New**\n"))
        self.assertIn("[Full changelog](<https://faforever.github.io/fa/changelog/fafbeta>)", news.posts[0]["content"])

    def test_deployment_news_says_why_a_change_is_gone(self):
        def rows(**k):
            gh = FakeGitHub()
            for number in (11, 12, 13, 14):
                gh.add_pr(number)
            gh.add_pr(10, ["balance: needs review", BETA], **k)
            data = {"left_out": {"reason": "merge conflict", "at": staging.iso(T0)}}
            gh.create_comment(10, f"{staging.status_marker(CONFIG[0])}\n<!-- staging-data: {staging.encode(data)} -->")
            return bn.deployment_news(gh, FakeDiscord(), CONFIG[0], self.staging, self.previous, T0)["❌ **Removed from FAF Beta**"]
        name = f"- Change 10 ([#10](<{bn.pr_url(10)}>))"
        self.assertEqual(rows(), [f"{name}: merge conflict"])
        self.assertEqual(rows(state="closed"), [f"{name}: closed"])

    def test_a_merge_of_a_tested_change(self):
        self.git("checkout", "-q", "develop")
        self.commit("Change 10 (#10)", "ten.txt")
        self.git("update-ref", "refs/remotes/origin/develop", "HEAD")
        merged = self.staged(15)
        data = staging.encode({"channel": "900", "message": "7"})
        for head, section, note in (("d", "🟣 **Merged, coming to the live game**", ""), ("e", "🔄 **Updated**", ": merged")):
            gh = FakeGitHub()
            for number in (12, 13, 15):
                gh.add_pr(number)
            gh.add_pr(10, ["balance: needs review"], state="closed", merged=True, head=head * 40)
            gh.create_comment(10, f"{bn.MARKER}\n<!-- balance-news-data: {data} -->")
            with mock.patch.object(staging, "LIVE", True):
                found = bn.deployment_news(gh, FakeDiscord(), CONFIG[0], merged, self.previous, T0)
            self.assertEqual([row.endswith(f"[#10](<{bn.pr_url(10)}>)){note}") for row in found.pop(section)], [True])
            self.assertEqual((found, gh.dispatched), ({}, ["pr=10"]))

    def test_nothing_changed_posts_nothing(self):
        news = FakeDiscord()
        self.assertEqual(bn.deployment_news(FakeGitHub(), news, CONFIG[0], self.previous, self.previous, T0), {})
        self.assertEqual(news.posts, [])


class ReleaseTests(ScratchRepository):
    """Releases are built on develop, with one deployment commit on top"""

    def setUp(self):
        super().setUp()
        self.gh, self.news = FakeGitHub(), FakeDiscord()
        self.commit("Bump game version to 1", "lua/version.lua", "local Version = '1'")
        self.released = self.git("rev-parse", "HEAD")
        self.live = self.deploy()

    def deploy(self):
        self.git("checkout", "-q", "--detach")
        live = self.commit("Post-process deployment", "deployed.txt")
        self.git("checkout", "-q", "develop")
        return live

    def test_lists_changes_with_a_label_or_a_snippet(self):
        self.gh.add_pr(20, ["balance: needs review"], state="closed", merged=True)
        self.gh.add_pr(21, [], state="closed", merged=True)
        self.gh.add_pr(22, [], state="closed", merged=True)
        data = staging.encode({"channel": "900", "message": "7"})
        self.gh.create_comment(20, f"{bn.MARKER}\n<!-- balance-news-data: {data} -->")
        self.commit("Labeled (#20)", "a.txt")
        self.commit("Only a snippet (#21)", "changelog/snippets/balance.21.md")
        self.commit("Neither (#22)", "b.txt")
        direct = self.commit("No pull request", "changelog/snippets/balance.direct.md")
        # The release deletes the snippets, which must not count as a change
        self.git("rm", "-q", "-r", "changelog/snippets")
        Path("lua").mkdir(exist_ok=True)
        released = self.commit("Changelog 2 (#22)", "lua/version.lua", "local Version = '2'")
        self.assertEqual(bn.release_news(self.gh, self.news, released, self.live), [
            f"- Labeled ([announcement](https://discord.com/channels/{bn.GUILD}/900/7), [#20](<{bn.pr_url(20)}>))",
            f"- Only a snippet ([#21](<{bn.pr_url(21)}>))",
            f"- No pull request ([`{direct[:7]}`](<{bn.commit_url(direct)}>))",
        ])
        self.assertRegex(self.news.posts[0]["content"], r"^🟣 \*\*Game version 2 released\*\*, playable from about <t:\d+:t>\n- ")
        self.assertIn("/changelog/2#balance", self.news.posts[0]["content"])

    def test_a_cherry_picked_hotfix_is_not_listed_again(self):
        self.gh.add_pr(30, ["balance: needs review"], state="closed", merged=True)
        self.commit("Other work", "c.txt")
        fix = self.commit("Fix (#30)", "d.txt")
        self.git("checkout", "-q", "--detach", self.released)
        self.git("cherry-pick", fix)
        hotfix = self.git("rev-parse", "HEAD")
        hotfix_live = self.deploy()
        self.assertEqual(len(bn.release_news(self.gh, self.news, hotfix, self.live)), 1)
        # Only its announcement is corrected
        self.gh.create_comment(30, f"{bn.MARKER}\n<!-- balance-news-data: {staging.encode({'message': '5'})} -->")
        with mock.patch.object(staging, "LIVE", True):
            self.assertEqual(bn.release_news(self.gh, self.news, self.git("rev-parse", "develop"), hotfix_live), [])
        self.assertEqual(self.gh.dispatched, ["pr=30"])

    def test_control_characters_in_commit_messages(self):
        self.gh.add_pr(40, ["balance: needs review"], state="closed", merged=True)
        sha = self.commit("Odd \x1e\x1f\x1c\x0b\u2028 title (#40)\n\nBody \x1e\x1f", "f.txt")
        self.assertEqual([(c[0], c[2]) for c in bn.release_commits(sha, self.live)], [(sha, 40)])
        self.assertEqual([c["sha"] for c in bn.manual_commits(sha, [self.live])], [sha])
        self.assertEqual(len(bn.release_news(self.gh, self.news, sha, self.live)), 1)

    def test_a_marker_quoted_in_another_bot_comment_is_ignored(self):
        data = staging.encode({"channel": "900", "message": "666"})
        self.gh.create_comment(41, f"Status of {bn.MARKER}\n<!-- balance-news-data: {data} -->")
        state = bn.State(self.gh, 41).load()
        self.assertEqual((state.id, state.data), (None, {}))

    def test_a_release_without_balance_changes_posts_nothing(self):
        self.commit("Refactor", "e.txt")
        self.assertEqual(bn.release_news(self.gh, self.news, self.git("rev-parse", "HEAD"), self.live), [])
        self.assertEqual(self.news.posts, [])

    def test_an_unavailable_previous_release_fails(self):
        for previous in ("", "e" * 40):
            with self.assertRaisesRegex(RuntimeError, "not available"):
                bn.release_news(self.gh, self.news, self.released, previous)

    def test_long_commit_titles_are_cut(self):
        sha = self.commit("t" * 2001, "changelog/snippets/balance.long.md")
        bn.release_news(self.gh, self.news, sha, self.live)  # the fake checks the length limit
        self.assertIn(bn.commit_url(sha), self.news.posts[0]["content"])

    def test_long_lists_are_split(self):
        rows = [f"- Change {i} " + "x" * 90 for i in range(60)]
        bn.post_sections(self.news, 0, "head", {"": rows}, "tail")  # the fake checks the length limit
        text = "\n".join(p["content"] for p in self.news.posts)
        self.assertEqual(text, "\n".join(["head", *rows, "tail"]))
        # A list that is split repeats its heading, which never ends a message
        self.news.posts.clear()
        bn.post_sections(self.news, 0, "head", {"A:": rows, "B:": rows}, "tail")
        self.assertGreater(len(self.news.posts), 2)
        for post in self.news.posts:
            parts = post["message"]["components"][0]["components"]
            lists = [p["content"] for p in parts if p.get("content") not in (None, "head", "tail")]
            self.assertTrue(all(t.startswith(("A:\n- ", "B:\n- ")) for t in lists), lists)
        text = "\n".join(p["content"] for p in self.news.posts)
        self.assertEqual([line for line in text.split("\n") if line.startswith("- ")], rows + rows)


if __name__ == "__main__":
    unittest.main()
