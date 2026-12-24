"""Tests of balance_news.py. Run with `python -m unittest test_balance_news` in
this directory. GitHub and Discord are replaced by fakes; the staging tests use
a scratch git repository."""

import base64
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import balance_news as bn  # noqa: E402
import staging  # noqa: E402

REPO = staging.REPO
T0 = datetime(2026, 12, 14, 12, 0, tzinfo=timezone.utc)  # a Monday
CONFIG = staging.load_config()
BETA, DEVELOP = (c["label"] for c in CONFIG)
SNIPPET = "{% unit xsb2401 %}\nYolona Oss: Experimental Missile Launcher\n{% endunit %}\nCheaper Yolona (#7437).\n- Mass Cost: 1 -> 2"


class FakeDiscord(bn.Discord):
    def __init__(self):
        super().__init__("https://discord.test/webhook", "fake")
        self.posts, self.edits, self.next_id, self.deleted = [], [], 100, set()

    @property
    def live(self):
        return True

    def post(self, content, thread_name=None, thread=None):
        assert len(content) <= bn.MAX_MESSAGE, len(content)
        self.next_id += 1
        self.posts.append({"content": content, "thread_name": thread_name, "thread": thread})
        channel = str(self.next_id) if thread_name else "900"
        return channel, str(self.next_id)

    def edit(self, message, content, thread=None):
        assert len(content) <= bn.MAX_MESSAGE
        self.edits.append((message, content))
        return message not in self.deleted


class FakeGitHub:
    def __init__(self):
        self.prs, self.issues, self.comments_of, self.snippets = {}, {}, {}, {}
        self.commit_comments = {}
        self.next_comment = 1
        self.broken = set()
        self.dispatched = []
        self.while_reading = None  # called when a snippet is read

    def add_pr(self, number, labels=(), state="open", merged=False, head="a" * 40, title=None):
        self.prs[number] = {"number": number, "title": title or f"Change {number}", "state": state,
                            "merged": merged, "merged_at": staging.iso(T0) if merged else None,
                            "labels": [{"name": n} for n in labels], "head": {"sha": head}}
        return self.prs[number]

    def _run(self, args):
        path = args[-1]
        if path.startswith(f"repos/{REPO}/pulls?state=open"):
            return [[p for p in self.prs.values() if p["state"] == "open"]]
        number = int(path.split("/pulls/")[1].split("/")[0])
        files = [{"filename": f"changelog/snippets/balance.{number}.md", "status": "added",
                  "contents_url": f"https://api.github.com/repos/{REPO}/contents/snippet{number}"}] \
            if number in self.snippets else []
        return [files]

    def api(self, path, method="GET", body=None):
        if path.endswith("/balance-news.yaml/dispatches"):
            assert method == "POST" and body["ref"] == "develop"
            self.dispatched.append(f"pr={body['inputs']['pr']}")
            return None
        if "/commits/" in path:
            sha = path.split("/commits/")[1].split("/")[0]
            if method == "POST":
                self.commit_comments.setdefault(sha, []).append({"body": body["body"], "user": {"login": staging.BOT}})
            return self.commit_comments.get(sha, [])
        if "/contents/snippet" in path:
            number = int(path.rsplit("snippet", 1)[1])
            if self.while_reading:
                self.while_reading()
            return {"content": base64.b64encode(self.snippets[number].encode()).decode()}
        if "/pulls/" in path:
            number = int(path.rsplit("/", 1)[1])
            if number in self.broken:
                raise RuntimeError("HTTP 500")
            return self.prs[number]
        if "/issues/" in path:
            return self.issues[int(path.rsplit("/", 1)[1])]
        raise AssertionError(path)

    def comments(self, number):
        return self.comments_of.get(number, [])

    def create_comment(self, number, body):
        comment = {"id": self.next_comment, "body": body, "user": {"login": staging.BOT}}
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
    return [n for n in bn.due(gh, at) if bn.run_pr(gh, news, config, n, at) == "updated"]


def data_of(gh, number):
    return bn.State(gh, number).load().data


class MessageTests(unittest.TestCase):
    def test_unit_tags_become_bold_names(self):
        quote = bn.render_snippet(SNIPPET)
        self.assertTrue(quote.startswith("> **Yolona Oss: Experimental Missile Launcher** (xsb2401)"))
        self.assertNotIn("{%", quote)
        self.assertIn("> - Mass Cost: 1 -> 2", quote)

    def test_long_snippets_are_cut_by_lines(self):
        quote = "\n".join(f"> line {i} " + "x" * 80 for i in range(100))
        message = bn.fit("head", quote, "tail", "https://example.test")
        self.assertLessEqual(len(message), bn.MAX_MESSAGE)
        self.assertIn("[full snippet](<https://example.test>)", message)
        self.assertTrue(message.endswith("tail"))

    def test_next_deployment_waits_for_the_stage_run(self):
        develop = next(c for c in CONFIG if c["label"] == DEVELOP)
        # Staged Thursday 20:00, deployed Thursday 21:00 (both UTC)
        self.assertEqual(bn.next_deployment(develop, T0), datetime(2026, 12, 17, 21, 0, tzinfo=timezone.utc))
        after_stage = datetime(2026, 12, 17, 20, 30, tzinfo=timezone.utc)
        self.assertEqual(bn.next_deployment(develop, after_stage), datetime(2026, 12, 24, 21, 0, tzinfo=timezone.utc))

    def test_expected_wording(self):
        self.assertIn("live with the next release", bn.expected(CONFIG, "merged", [], T0))
        self.assertEqual(bn.expected(CONFIG, "closed", [], T0), "Closed without merging")
        self.assertIn("FAF Beta on <t:", bn.expected(CONFIG, "open", [BETA], T0))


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
        self.assertIn("FAF Beta on", self.news.posts[0]["content"])
        self.assertIn("discord.com/channels/", self.gh.comments_of[1][0]["body"])

        self.assertEqual(self.sync(T0), "unchanged")
        pr["head"]["sha"] = "b" * 40
        self.gh.snippets[1] = SNIPPET.replace("1 -> 2", "1 -> 3")
        self.assertEqual(self.sync(T0 + timedelta(hours=1)), "pending")
        self.assertEqual(self.sync(T0 + timedelta(hours=2)), "unchanged")

        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=24)), [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(hours=25, minutes=1)), [1])
        update = self.news.posts[-1]["content"]
        self.assertIn("new commits, changelog snippet changed", update)
        self.assertIn("[announcement](https://discord.com/channels/", update)
        self.assertIn("1 -> 3", self.news.edits[-1][1])
        self.assertEqual(data_of(self.gh, 1)["pending"], [])
        self.assertEqual(flush(self.gh, self.news, CONFIG, T0 + timedelta(days=3)), [])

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
        flush(self.gh, self.news, CONFIG, change + timedelta(days=1))
        thursday = bn.stamp(bn.next_deployment(develop, change))
        self.assertIn(thursday, self.news.posts[-1]["content"])
        self.assertIn(thursday, self.news.edits[-1][1])

    def test_reopening_is_recorded_so_a_later_merge_is_posted(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr.update(state="closed", labels=[{"name": "balance: needs review"}])
        self.assertEqual(self.sync(T0 + timedelta(hours=1)), "closed")
        pr.update(state="open")
        self.assertEqual(self.sync(T0 + timedelta(hours=2)), "reopened")
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0 + timedelta(hours=3)), "merged")

    def test_merge_waiting_for_the_update_is_posted_as_the_merge(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0 + timedelta(hours=1))
        at = T0 + timedelta(days=2)
        self.assertEqual(bn.due(self.gh, at), [1])
        # Merged before the started job runs: the job posts the merge, not the update
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(bn.run_pr(self.gh, self.news, CONFIG, 1, at), "merged")
        self.assertIn("Merged: in", self.news.posts[-1]["content"])
        self.assertEqual(bn.run_pr(self.gh, self.news, CONFIG, 1, at), "already final")
        self.assertEqual(data_of(self.gh, 1)["status"], "merged")

    def test_the_hourly_job_only_starts_pull_request_jobs(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr["head"]["sha"] = "b" * 40
        self.sync(T0 + timedelta(hours=1))
        posts = len(self.news.posts)
        with mock.patch.object(staging, "LIVE", True):
            self.assertEqual(bn.dispatch(self.gh, bn.due(self.gh, T0 + timedelta(days=2))), [1])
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
            self.assertEqual(bn.due(self.gh, T0 + timedelta(days=2)), [2])
        # Damaged metadata doesn't stop the others either, but the job fails
        self.gh.comments_of[1][0]["body"] = f"{bn.MARKER}\n<!-- balance-news-data: {{broken}} -->"
        with mock.patch.object(staging, "LIVE", True), self.assertRaisesRegex(RuntimeError, "#1$"):
            bn.run_flush(self.gh, T0 + timedelta(days=2))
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

    def test_merge_is_posted_right_away_once(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0 + timedelta(minutes=5)), "merged")
        self.assertIn("live with the next release", self.news.posts[-1]["content"])
        self.assertEqual(self.sync(T0 + timedelta(minutes=6)), "already final")
        self.assertEqual(len(self.news.posts), 2)

    def test_merging_an_unannounced_pull_request_announces_it(self):
        self.gh.add_pr(1, ["balance: needs review"], state="closed", merged=True)
        self.assertEqual(self.sync(T0), "announced")
        self.assertIn("Merged: in FAF Develop on", self.news.posts[0]["content"])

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
        self.assertIn(bn.stamp(bn.next_deployment(CONFIG[1], T0)), self.news.posts[0]["content"])

    def test_a_deleted_announcement_is_posted_again(self):
        pr = self.gh.add_pr(1, ["balance: needs review", BETA])
        self.sync(T0)
        old = data_of(self.gh, 1)["message"]
        self.news.deleted.add(old)
        pr.update(state="closed", merged=True, merged_at=staging.iso(T0))
        self.assertEqual(self.sync(T0), "merged")
        self.assertIn("Merged: in", self.news.posts[-1]["content"])
        data = data_of(self.gh, 1)
        self.assertNotEqual(data["message"], old)
        self.assertIn(f"/{data['message']}", self.gh.comments_of[1][0]["body"])

    def test_only_a_missing_message_counts_as_deleted(self):
        discord = bn.Discord("https://discord.test/webhook", "test")
        for error, result in ((None, True), ("Discord PATCH failed: 404 {}", False)):
            with mock.patch.object(staging, "LIVE", True), \
                    mock.patch.object(discord, "_request", side_effect=error and RuntimeError(error)):
                self.assertIs(discord.edit("1", "x"), result)
        with mock.patch.object(staging, "LIVE", True), \
                mock.patch.object(discord, "_request", side_effect=RuntimeError("Discord PATCH failed: 500 ")):
            with self.assertRaises(RuntimeError):
                discord.edit("1", "x")

    def test_dry_run_writes_no_comment(self):
        self.gh.add_pr(1, ["balance: needs review", BETA])
        dry = bn.Discord("", "dry")
        bn.sync_pr(self.gh, dry, CONFIG, 1, T0)
        self.assertEqual(self.gh.comments(1), [])
        self.assertEqual(len(dry.printed), 1)


class IssueTests(unittest.TestCase):
    def test_forum_post_and_state_changes(self):
        gh, forum = FakeGitHub(), FakeDiscord()
        gh.issues[5] = {"title": "[Balance Idea]: Tight ASF formation", "state": "open", "body": "x" * 5000,
                        "html_url": "https://github.com/x/5", "labels": [{"name": bn.IDEA_LABEL}]}
        self.assertEqual(bn.sync_issue(gh, forum, 5), "posted")
        self.assertEqual(forum.posts[0]["thread_name"], gh.issues[5]["title"])
        self.assertEqual(bn.sync_issue(gh, forum, 5), "unchanged")
        gh.issues[5].update(state="closed", state_reason="not_planned")
        self.assertEqual(bn.sync_issue(gh, forum, 5), "closed")
        self.assertIn("not planned", forum.posts[-1]["content"])
        self.assertEqual(forum.posts[-1]["thread"], forum.posts[0]["thread"] or "101")

    def test_other_issues_are_ignored(self):
        gh = FakeGitHub()
        gh.issues[6] = {"title": "Bug", "state": "open", "labels": [{"name": "type: bug"}]}
        self.assertEqual(bn.sync_issue(gh, FakeDiscord(), 6), "not an idea")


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
        self.assertIn("> Faster T1 tanks", content)
        # The stage run on the 1st at 22:00 replaces the branch
        self.assertIn(f"staged again on {bn.stamp(datetime(2027, 1, 1, 22, 0, tzinfo=timezone.utc))}", content)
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
        quote = [line for line in news.posts[0]["content"].splitlines() if line.startswith(">")]
        self.assertIn("> 100 -> 120", quote)
        self.assertNotIn("> 100 -> 200", quote)
        self.assertNotIn("> removed later", quote)

    def test_commits_on_both_branches_are_announced_for_both(self):
        gh, news = FakeGitHub(), FakeDiscord()
        self.git("update-ref", "refs/remotes/origin/staging/fafdevelop", self.staging)
        for _ in range(2):
            for cfg in CONFIG:
                bn.announce_staging(gh, news, cfg, T0)
        self.assertEqual([cfg["branch"] in p["content"] for cfg, p in zip(CONFIG, news.posts)], [True, True])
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
        rows = bn.deployment_news(gh, news, CONFIG[0], self.staging, self.previous, T0)
        self.assertEqual(rows, [
            f"- Dropped: Change 10 ([#10](<{bn.pr_url(10)}>))",
            f"- New: Change 11 ([#11](<{bn.pr_url(11)}>)) · [announcement](https://discord.com/channels/{bn.GUILD}/900/7)",
            f"- Merged: Change 12 ([#12](<{bn.pr_url(12)}>))",
            f"- New: Change 14 ([#14](<{bn.pr_url(14)}>))",
            f"- Pushed by hand: Manual balance fix ([`{self.manual_balance[:7]}`](<{bn.commit_url(self.manual_balance)}>))",
        ])
        self.assertIn("[Full changelog](<https://faforever.github.io/fa/changelog/fafbeta>)", news.posts[0]["content"])

    def test_nothing_changed_posts_nothing(self):
        news = FakeDiscord()
        self.assertEqual(bn.deployment_news(FakeGitHub(), news, CONFIG[0], self.previous, self.previous, T0), [])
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
            f"- Labeled ([#20](<{bn.pr_url(20)}>)) · [announcement](https://discord.com/channels/{bn.GUILD}/900/7)",
            f"- Only a snippet ([#21](<{bn.pr_url(21)}>))",
            f"- No pull request ([`{direct[:7]}`](<{bn.commit_url(direct)}>))",
        ])
        self.assertIn("Game version 2 is being released", self.news.posts[0]["content"])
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
        self.assertEqual(bn.release_news(self.gh, self.news, self.git("rev-parse", "develop"), hotfix_live), [])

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
        bn.post_rows(self.news, "head", rows, "tail")  # the fake checks the length limit
        text = "\n".join(p["content"] for p in self.news.posts)
        self.assertEqual(text, "\n".join(["head", *rows, "tail"]))


if __name__ == "__main__":
    unittest.main()
