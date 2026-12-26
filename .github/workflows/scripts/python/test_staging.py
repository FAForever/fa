"""Tests of staging.py. Run with `python -m unittest test_staging` in this
directory. GitHub is replaced by a fake; the pull requests are staged by
`staging.py stage` itself in a scratch clone of a scratch origin."""

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import staging  # noqa: E402

CONFIG = staging.load_config()[0]


def run(*args, cwd, env=None):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True,
                          env={**os.environ, **(env or {})}).stdout.strip()


@contextlib.contextmanager
def quiet():
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        yield


class FakeGitHub:
    """Every author has write access and no pull request has a status comment yet"""

    def __init__(self, prs):
        self.prs = prs

    def list_prs(self, label):
        return [dict(p) for p in self.prs]

    def comments(self, pr):
        return []

    def write_access(self, user):
        return True

    def pull_request(self, pr):
        return {"open": True, "base": "develop", "labels": [CONFIG["label"]], "merged_at": None}

    def last_scheduled_run(self, workflow, seen):
        return None

    def recent_comments(self, since):
        return []


class ScratchRepository(unittest.TestCase):
    """A scratch origin and a clone of it, which is the working directory"""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        tmp = Path(self._tmp.name)
        self.origin, self.repo = tmp / "origin.git", tmp / "clone"
        self.saved = []

        # Status comments are printed instead of written, also in GitHub Actions
        self._env = {k: os.environ.pop(k) for k in ("GITHUB_STEP_SUMMARY",) if k in os.environ}
        self._live, staging.LIVE = staging.LIVE, False
        self._save = staging.Status.save
        test = self

        def save(status, updates, notify=None, **options):
            test.saved.append((status.pr, dict(updates)))
            return self._save(status, updates, notify, **options)

        staging.Status.save = save
        self._cwd = os.getcwd()

        run("init", "--quiet", "--bare", "--initial-branch=develop", str(self.origin), cwd=tmp)
        run("init", "--quiet", "--initial-branch=develop", str(self.repo), cwd=tmp)
        for key, value in (("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")):
            run("config", key, value, cwd=self.repo)
        run("remote", "add", "origin", str(self.origin), cwd=self.repo)
        self.commit("base.txt", "develop")
        # The staging branch exists on origin, as it does on GitHub
        run("push", "--quiet", "origin", "develop", f"develop:refs/heads/{CONFIG['branch']}", cwd=self.repo)
        run("fetch", "--quiet", "origin", cwd=self.repo)
        os.chdir(self.repo)

    def tearDown(self):
        os.chdir(self._cwd)
        staging.Status.save = self._save
        staging.LIVE = self._live
        os.environ.update(self._env)
        self._tmp.cleanup()

    def commit(self, path, text, message=None, date=None):
        (self.repo / path).write_text(text, encoding="utf-8")
        run("add", path, cwd=self.repo)
        run("commit", "--quiet", "-m", message or f"Change {path}", cwd=self.repo, env=self.dated(date))
        return run("rev-parse", "HEAD", cwd=self.repo)

    @staticmethod
    def dated(date):
        return {"GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date} if date else {}

    def pull_request(self, number, path, base="develop"):
        """A pull request branch with one commit, published as refs/pull/N/head"""
        run("switch", "--quiet", "--detach", base, cwd=self.repo)
        sha = self.commit(path, f"pull request {number}")
        run("push", "--quiet", "origin", f"{sha}:refs/pull/{number}/head", cwd=self.repo)
        run("switch", "--quiet", "develop", cwd=self.repo)
        return {"number": number, "author": "author", "title": f"Pull request {number}", "head": sha}

    def stage(self, prs):
        """Runs `staging.py stage <branch> --push` the way the stage workflow does"""
        # The stage workflow checks out develop; detached here so that the
        # reset to the staged commits leaves the local develop branch alone
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", "origin/develop", cwd=self.repo)
        with quiet():
            staging.check(FakeGitHub(prs), CONFIG, "stage", push=True)
        return run("rev-parse", "HEAD", cwd=self.repo)

    def push_by_hand(self, path):
        """A commit pushed on top of the staging branch"""
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", f"origin/{CONFIG['branch']}", cwd=self.repo)
        sha = self.commit(path, "by hand", "Cherry-picked by hand")
        run("push", "--quiet", "origin", f"HEAD:{CONFIG['branch']}", cwd=self.repo)
        return sha

    def revert(self, commit, *options):
        """Reverts a commit of the staging branch by hand"""
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", f"origin/{CONFIG['branch']}", cwd=self.repo)
        run("revert", "--no-edit", *options, commit, cwd=self.repo)
        run("push", "--quiet", "origin", f"HEAD:{CONFIG['branch']}", cwd=self.repo)
        return run("rev-parse", "HEAD", cwd=self.repo)


class StagedPrsTest(ScratchRepository):

    def test_staged_tip(self):
        a, b = self.pull_request(1, "a.txt"), self.pull_request(2, "b.txt")
        tip = self.stage([a, b])
        self.assertEqual(staging.staged_prs(tip), {1: a["head"], 2: b["head"]})

    def test_commit_pushed_by_hand_on_top(self):
        a, b = self.pull_request(1, "a.txt"), self.pull_request(2, "b.txt")
        self.stage([a, b])
        tip = self.push_by_hand("hand.txt")
        self.assertEqual(staging.staged_prs(tip), {1: a["head"], 2: b["head"]})

    def test_deployment_commits_on_top_of_a_commit_pushed_by_hand(self):
        a = self.pull_request(1, "a.txt")
        self.stage([a])
        self.push_by_hand("hand.txt")
        # The commits that the deploy workflow adds before pushing deploy/<name>
        self.commit("version.txt", "commit", "Post-process deployment")
        tip = self.commit("changelog.txt", "changelog", "Add changelog")
        self.assertEqual(staging.staged_prs(tip), {1: a["head"]})

    def test_merge_commit_of_related_pull_requests(self):
        a = self.pull_request(1, "a.txt")
        # Shares the commit of #1, so both are merged instead of squashed
        b = self.pull_request(2, "b.txt", base=a["head"])
        tip = self.stage([a, b])
        self.assertTrue(run("log", "-1", "--format=%s", tip, cwd=self.repo).startswith("Merge #2:"))
        self.assertEqual(staging.staged_prs(tip), {1: a["head"], 2: b["head"]})

    def test_merge_commit_brings_in_an_older_staging_branch(self):
        # #2 and #3 were branched from a staging branch that had #1 in it, so
        # the second parent of their merge commits holds the staged commit of
        # #1, which is no longer labeled
        a = self.pull_request(1, "a.txt")
        old_tip = self.stage([a])
        b = self.pull_request(2, "b.txt", base=old_tip)
        c = self.pull_request(3, "c.txt", base=b["head"])
        tip = self.stage([b, c])
        self.assertTrue(run("log", "-1", "--format=%s", tip, cwd=self.repo).startswith("Merge #3:"))
        self.assertEqual(staging.staged_prs(tip), {2: b["head"], 3: c["head"]})

    def test_develop_moved_on(self):
        a = self.pull_request(1, "a.txt")
        tip = self.stage([a])
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("later.txt", "develop moved on")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        run("fetch", "--quiet", "origin", cwd=self.repo)
        self.assertEqual(staging.staged_prs(tip), {1: a["head"]})

    def test_nothing_staged(self):
        tip = self.stage([])
        self.assertEqual(staging.staged_prs(tip), {})

    def test_deploy_reports_pull_requests_below_a_commit_pushed_by_hand(self):
        a = self.pull_request(1, "a.txt")
        prs = [a]
        self.stage(prs)
        tip = self.push_by_hand("hand.txt")
        self.saved.clear()
        with quiet():
            staging.deploy(FakeGitHub(prs), CONFIG, "success", tip, "d" * 40, "", "")
        deployed = [updates for pr, updates in self.saved if pr == 1 and "deployed" in updates]
        self.assertEqual(len(deployed), 1)
        self.assertIsNotNone(deployed[0]["deployed"], "recorded as not deployed")
        self.assertEqual(deployed[0]["deployed"]["sha"], a["head"])
        self.assertIsNone(deployed[0]["left_out"])

    def test_reverted_by_hand(self):
        a, b = self.pull_request(1, "a.txt"), self.pull_request(2, "b.txt")
        tip = self.stage([a, b])
        self.assertEqual(staging.staged_prs(self.revert(f"{tip}~1")), {2: b["head"]})

    def test_commit_without_a_message(self):
        a = self.pull_request(1, "a.txt")
        self.stage([a])
        run("commit", "--quiet", "--allow-empty", "--allow-empty-message", "-m", "", cwd=self.repo)
        self.assertEqual(staging.staged_prs("HEAD"), {1: a["head"]})
        run("switch", "--quiet", "--detach", "develop", cwd=self.repo)
        run("commit", "--quiet", "--allow-empty", "--allow-empty-message", "-m", "", cwd=self.repo)
        self.assertEqual(staging.staged_prs("HEAD"), {})

    def test_message_with_separators(self):
        a = self.pull_request(1, "a.txt")
        self.stage([a])
        run("commit", "--quiet", "--allow-empty", "-m", "one\x1etwo\x1fthree\n\nfour", cwd=self.repo)
        self.assertEqual(staging.staged_prs("HEAD"), {1: a["head"]})

    def test_failed_request_for_the_heads_is_tried_again(self):
        self.pull_request(1, "a.txt")
        heads, git_out, failed = staging.pull_heads(), staging.git_out, [RuntimeError("git ls-remote failed")]
        def fail_once(*args):
            if failed:
                raise failed.pop()
            return git_out(*args)
        with mock.patch.object(staging, "git_out", fail_once), mock.patch.object(staging.time, "sleep"):
            self.assertEqual(staging.pull_heads(), heads)

    def test_revert_that_is_reverted(self):
        a = self.pull_request(1, "a.txt")
        revert = self.revert(self.stage([a]))
        self.assertEqual(staging.staged_prs(self.revert(revert)), {1: a["head"]})

    def test_reverted_merge_commit(self):
        a = self.pull_request(1, "a.txt")
        b = self.pull_request(2, "b.txt", base=a["head"])
        tip = self.stage([a, b])
        self.assertEqual(staging.staged_prs(self.revert(tip, "-m", "1")), {1: a["head"]})

    def test_develop_with_a_cherry_pick_replaces_the_staged_pull_requests(self):
        self.stage([self.pull_request(1, "a.txt")])
        b = self.pull_request(2, "b.txt")
        run("switch", "--quiet", "--detach", "develop", cwd=self.repo)
        run("cherry-pick", "--no-ff", b["head"], cwd=self.repo, env=self.dated("1700000000 +0000"))
        self.assertEqual(staging.staged_prs(run("rev-parse", "HEAD", cwd=self.repo), staging.pull_heads()), {})


class CommentingGitHub:
    """Keeps pull requests and status comments. `unreachable` holds the users
    whose access and the pull requests whose comments GitHub does not answer for"""

    def __init__(self):
        self.prs, self.stored, self.unreachable, self.readers, self.count = {}, {}, set(), set(), 0
        self.runs, self.in_progress = {}, {}

    def last_scheduled_run(self, workflow, reported):
        """Runs that `in_progress` maps to the time of the run before and their
        own id count when they reported a result"""
        last = self.runs.get(workflow)
        before, run = self.in_progress.get(workflow, (last, None))
        return last if run in reported else before

    def _answer(self, what):
        if what in self.unreachable:
            raise RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)")

    def list_prs(self, label):
        return [{"number": n, "author": p["author"], "title": f"Pull request {n}", "head": p["head"]}
                for n, p in sorted(self.prs.items())
                if p["open"] and p["base"] == "develop" and label in p["labels"]]

    def pull_request(self, pr):
        p = self.prs[pr]
        return {"open": p["open"], "base": p["base"], "labels": list(p["labels"]), "merged_at": p.get("merged_at")}

    def comments(self, pr):
        return [dict(c) for c in self.stored.values() if c["pr"] == pr]

    def recent_comments(self, since):
        self._answer("recent comments")
        return [dict(c) for c in self.stored.values()]

    def get_comment(self, comment_id):
        return dict(self.stored[comment_id]) if comment_id in self.stored else None

    def _write(self, comment_id, pr, body):
        self._answer(pr)
        if len(body) > 65536:
            raise RuntimeError("gh api failed: gh: Validation Failed (HTTP 422)")
        self.stored[comment_id] = {"id": comment_id, "pr": pr, "body": body, "html_url": f"comment {comment_id}",
                                   "user": {"login": staging.BOT}}
        return dict(self.stored[comment_id])

    def create_comment(self, pr, body):
        self.count += 1
        return self._write(self.count, pr, body)

    def edit_comment(self, comment_id, body):
        if comment_id not in self.stored:
            raise RuntimeError("gh api failed: gh: Not Found (HTTP 404)")
        return self._write(comment_id, self.stored[comment_id]["pr"], body)

    def delete_comment(self, comment_id):
        del self.stored[comment_id]

    def remove_label(self, pr, label):
        self.prs[pr]["labels"].remove(label)

    def write_access(self, user):
        self._answer(user)
        return user not in self.readers


class StatusTest(ScratchRepository):
    """Runs the jobs of the workflows one by one, in the order that a test needs.
    Everybody has write access, except the authors of the pull requests"""

    def setUp(self):
        super().setUp()
        self.gh, self.minutes = CommentingGitHub(), 0
        staging.LIVE = True
        for name, value in (("CONFIRM_DELAY", 0), ("RETRY_DELAYS", (0, 0)), ("_now", None)):
            patch = mock.patch.object(staging, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        staging.failures.clear()
        staging.unconfirmed.clear()
        self.wait()

    def wait(self, minutes=1):
        self.minutes += minutes
        staging._now = staging.parse_time("2026-11-20T10:00:00Z") + staging.timedelta(minutes=self.minutes)

    def open(self, number, path, base="develop", trusted=False):
        pr = self.pull_request(number, path, base)
        self.gh.prs[number] = {"author": f"author{number}", "head": pr["head"], "labels": [], "open": True, "base": "develop"}
        if not trusted:
            self.gh.readers.add(f"author{number}")
        return pr["head"]

    def push(self, number, path, text):
        """Adds a commit to a pull request"""
        run("switch", "--quiet", "--detach", self.gh.prs[number]["head"], cwd=self.repo)
        sha = self.commit(path, text)
        run("push", "--quiet", "--force", "origin", f"{sha}:refs/pull/{number}/head", cwd=self.repo)
        self.gh.prs[number]["head"] = sha
        return sha

    def event(self, number, action, sender="maintainer", label=None, merged=False, changes=None):
        """The event of what just happened to a pull request"""
        self.wait()
        p = self.gh.prs[number]
        payload = {"action": action, "sender": {"login": sender}, "pull_request": {
            "number": number, "user": {"login": p["author"]}, "head": {"sha": p["head"]}, "base": {"ref": p["base"]},
            "labels": [{"name": name} for name in p["labels"]], "updated_at": staging.iso(staging.now()),
            "merged": merged, "merged_at": staging.iso(staging.now()) if merged else None}}
        if label:
            payload["label"] = {"name": label}
        if changes:
            payload["changes"] = changes
        return "pull_request_target", payload

    def add_label(self, number, sender="maintainer"):
        self.gh.prs[number]["labels"].append(CONFIG["label"])
        return self.event(number, "labeled", sender, CONFIG["label"])

    def drop_label(self, number, sender="maintainer"):
        self.gh.prs[number]["labels"].remove(CONFIG["label"])
        return self.event(number, "unlabeled", sender, CONFIG["label"])

    def tick(self, number, sha, sender="maintainer"):
        """The event of ticking the checkbox that approves a commit"""
        self.wait()
        comment = self.comment(number)
        box = f"- [ ] Approve {staging.pr_commit(number, sha)}"
        return "issue_comment", {
            "action": "edited", "sender": {"login": sender}, "issue": {"number": number, "user": {"login": "author"}, "pull_request": {}},
            "comment": {**comment, "body": f"{comment['body']}\n{box.replace('[ ]', '[x]')} for", "updated_at": staging.iso(staging.now())},
            "changes": {"body": {"from": comment["body"]}}}

    def record(self, event):
        with quiet():
            staging.record(self.gh, CONFIG, *event)

    def check(self, event=("push", {}), mode="check"):
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", "origin/develop", cwd=self.repo)
        with quiet():
            staging.check(self.gh, CONFIG, mode, mode == "stage", event)

    def handle(self, event):
        self.record(event)
        self.check(event)

    def stage_labeled(self):
        self.wait()
        self.check(mode="stage")
        return run("rev-parse", "HEAD", cwd=self.repo)

    def deploy(self, tip, previous="", result="success"):
        self.wait()
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", "origin/develop", cwd=self.repo)
        with quiet():
            staging.deploy(self.gh, CONFIG, result, tip, "d" * 40, previous, "")

    def comment(self, number):
        found = self.gh.comments(number)
        self.assertEqual(len(found), 1, f"status comments of #{number}")
        return found[0]

    def data(self, number):
        return json.loads(staging.DATA_RE.search(self.comment(number)["body"])[1])

    def text(self, number):
        return self.comment(number)["body"].split("-->\n", 2)[2]


class OutdatedEventsTest(StatusTest):

    def test_label_recorded_after_its_removal(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.handle(self.drop_label(1))
        labeled = self.add_label(1)
        removed = self.drop_label(1, "other")
        self.record(removed)
        self.record(labeled)
        self.assertFalse(self.data(1)["labeled"])
        self.assertIn("removed from staging by other", self.text(1))

    def test_push_recorded_after_the_label_was_removed(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.push(1, "a.txt", "more")
        pushed = self.event(1, "synchronize", "author1")
        self.record(self.drop_label(1))
        self.record(pushed)
        self.assertFalse(self.data(1)["labeled"])

    def test_old_label_event_does_not_restore_its_approval(self):
        self.open(1, "a.txt")
        labeled = self.add_label(1)
        self.handle(labeled)
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        self.record(self.tick(1, new))
        self.assertEqual(self.data(1)["approved"]["sha"], new)
        self.wait()
        self.record(labeled)
        self.assertEqual(self.data(1)["approved"]["sha"], new)

    def test_old_removal_does_not_replace_a_later_one(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        first = self.drop_label(1, "first")
        self.record(first)
        self.handle(self.add_label(1))
        self.record(self.drop_label(1, "second"))
        comment = self.comment(1)["id"]
        self.record(first)
        self.assertEqual(self.data(1)["removed"]["by"], "second")
        self.assertEqual(self.comment(1)["id"], comment, "mentioned again")

    def test_closed_recorded_after_reopening(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        closed = self.event(1, "closed")
        self.gh.prs[1]["open"] = True
        self.record(self.event(1, "reopened"))
        self.record(closed)
        self.assertTrue(self.data(1)["labeled"])

    def overwrite(self, number, body):
        """What a run does that read the comment before the last write"""
        self.gh.stored[self.comment(number)["id"]]["body"] = body

    def test_overwritten_label_is_not_written_again_after_its_removal(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.handle(self.drop_label(1))
        before = self.comment(1)["body"]
        labeled = self.add_label(1)
        staging.unconfirmed.clear()
        self.record(labeled)
        self.gh.prs[1]["labels"].clear()
        self.overwrite(1, before)
        with quiet():
            staging.confirm_writes()
        self.assertFalse(self.data(1)["labeled"])

    def test_overwritten_approval_is_written_again(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        before = self.comment(1)["body"]
        staging.unconfirmed.clear()
        self.record(self.tick(1, new))
        self.overwrite(1, before)
        with quiet():
            staging.confirm_writes()
        self.assertEqual(self.data(1)["approved"]["sha"], new)

    def test_commands_confirm_their_writes(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        tip, before = self.stage_labeled(), self.comment(1)["body"]
        save = staging.Status.save

        def overwritten(status, updates, notify=None, **options):
            save(status, updates, notify, **options)
            staging.Status.save = save
            self.overwrite(1, before)

        event = Path(self._tmp.name) / "event.json"
        name, payload = self.drop_label(1)
        event.write_text(json.dumps(payload), encoding="utf-8")
        self.addCleanup(setattr, staging.Status, "save", save)
        staging.Status.save = overwritten
        with mock.patch.object(staging, "GitHub", lambda: self.gh), quiet(), \
                mock.patch.dict(os.environ, {"GITHUB_EVENT_PATH": str(event), "GITHUB_EVENT_NAME": name}):
            staging.main(["record", CONFIG["branch"]])
        self.assertFalse(self.data(1)["labeled"])

        # A label that was removed again by the time that its write is confirmed
        name, payload = self.add_label(1)
        event.write_text(json.dumps(payload), encoding="utf-8")
        before = self.comment(1)["body"]

        def overwritten_and_removed(status, updates, notify=None, **options):
            overwritten(status, updates, notify, **options)
            self.gh.prs[1]["labels"].clear()

        staging.Status.save = overwritten_and_removed
        with mock.patch.object(staging, "GitHub", lambda: self.gh), quiet(), \
                mock.patch.dict(os.environ, {"GITHUB_EVENT_PATH": str(event), "GITHUB_EVENT_NAME": name}):
            staging.main(["record", CONFIG["branch"]])
        self.assertFalse(self.data(1)["labeled"])

        before = self.comment(1)["body"]
        staging.Status.save = overwritten
        self.deploy(tip)
        self.assertIsNotNone(self.data(1).get("deployed"))

    def test_repost_by_a_parallel_run(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        old = self.comment(1)
        removed = self.drop_label(1)
        # Between the read and the write of the record job, and after its write
        def repost():
            self.gh.stored.pop(self.comment(1)["id"])
            self.gh.create_comment(1, old["body"])
        edit = self.gh.edit_comment
        def edit_after_repost(comment_id, body):
            self.gh.edit_comment = edit
            repost()
            return edit(comment_id, body)
        self.gh.edit_comment = edit_after_repost
        with quiet():
            staging.Status(self.gh, CONFIG, 1).load().save({"checking": True})
        self.assertTrue(self.data(1)["checking"])

        staging.unconfirmed.clear()
        self.record(removed)
        self.gh.create_comment(1, old["body"])
        with quiet():
            staging.confirm_writes()
        self.assertFalse(staging.Status(self.gh, CONFIG, 1).load().data["labeled"])

    def test_overwritten_approval_does_not_replace_a_later_one(self):
        first = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        status = staging.Status(self.gh, CONFIG, 1).load()
        later = {"sha": "b" * 40, "by": "other", "at": "2027-01-01T00:00:00Z"}
        status.save({"approved": later})
        status.save({"approved": {"sha": first, "by": "maintainer", "at": "2026-12-01T00:00:00Z"}})
        self.assertEqual(self.data(1)["approved"], later)


class ParallelWritesTest(StatusTest):
    """What another run writes between two requests of a run"""

    def approve_during(self, request, before):
        """Records the approval of a push during a request of another run, which
        gets no answer when the approval came `before` it was done"""
        def interrupted(*args):
            setattr(self.gh, request, original)
            with quiet():
                staging.Status(self.gh, CONFIG, 1).load().save({"approved": self.approval})
            if before:
                raise RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)")
            return original(*args)
        original = getattr(self.gh, request)
        setattr(self.gh, request, interrupted)

    def test_edit_that_fails_does_not_undo_an_approval(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.approval = {"sha": self.push(1, "a.txt", "more"), "by": "maintainer", "at": "2026-12-01T00:00:00Z"}
        status = staging.Status(self.gh, CONFIG, 1).load()
        self.approve_during("edit_comment", True)
        with quiet(), mock.patch.object(staging.time, "sleep"):
            status.save({"checking": True})
        self.assertEqual(self.data(1)["approved"], self.approval)
        self.assertTrue(self.data(1)["checking"])

    def test_edit_that_keeps_failing(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        status = staging.Status(self.gh, CONFIG, 1).load()
        failed = mock.Mock(side_effect=RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)"))
        with mock.patch.object(self.gh, "edit_comment", failed), mock.patch.object(staging.time, "sleep"), \
                self.assertRaises(RuntimeError):
            status.save({"checking": True})
        self.assertEqual(failed.call_count, 3)

    def fail_edit(self, meanwhile=lambda: None):
        """The next edit gets no answer, after what another run did `meanwhile`"""
        def failed(*args):
            self.gh.edit_comment = edit
            meanwhile()
            raise RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)")
        edit, self.gh.edit_comment = self.gh.edit_comment, failed

    def test_label_whose_edit_fails_during_its_removal(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.handle(self.drop_label(1))
        labeled = self.add_label(1)
        self.fail_edit(lambda: self.record(self.drop_label(1, "other")))
        self.record(labeled)
        self.assertFalse(self.data(1)["labeled"])
        self.assertEqual(self.data(1)["removed"]["by"], "other")

    def test_closing_whose_edit_fails_during_the_reopening(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        closed = self.event(1, "closed")
        def reopen():
            self.gh.prs[1]["open"] = True
            self.record(self.event(1, "reopened"))
        self.fail_edit(reopen)
        self.record(closed)
        self.assertTrue(self.data(1)["labeled"])
        self.assertIsNone(self.data(1)["final"])

    def test_merge_whose_edit_fails(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        self.fail_edit()
        # GitHub answers with 404 when the label is removed twice
        with mock.patch.object(self.gh, "remove_label", mock.Mock(side_effect=self.gh.remove_label)) as remove:
            self.record(self.event(1, "closed", merged=True))
        self.assertEqual(remove.call_count, 1)
        self.assertEqual(self.data(1)["final"], "merged")

    def test_record_whose_edits_keep_failing(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        failed = mock.Mock(side_effect=RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)"))
        with mock.patch.object(self.gh, "edit_comment", failed), self.assertRaises(RuntimeError):
            self.record(self.event(1, "closed"))
        self.assertEqual(failed.call_count, 3)

    def test_merge_during_a_report(self):
        for lost in ("failed", "overwritten"):
            with self.subTest(lost):
                n = len(self.gh.prs) + 1
                head = self.open(n, f"{n}.txt")
                self.handle(self.add_label(n))
                tip = self.stage_labeled()
                def merge():
                    self.gh.prs[n]["open"] = False
                    self.record(self.event(n, "closed", merged=True))
                if lost == "failed":
                    self.fail_edit(merge)
                else:
                    # The job of the merge read the comment before the report wrote it
                    edit = self.gh.edit_comment
                    def overwritten(comment_id, body):
                        self.gh.edit_comment = edit
                        merge()
                        merged, answer = self.comment(n)["body"], edit(comment_id, body)
                        edit(comment_id, merged)
                        return answer
                    self.gh.edit_comment = overwritten
                self.deploy(tip)
                self.assertFalse(self.data(n).get("deployed"))
                self.assertEqual(self.data(n)["final"], "merged")

    def before_the_save(self, meanwhile):
        """Runs `meanwhile` when the next save reads the comment again"""
        def changed(*args):
            self.gh.get_comment = original
            meanwhile()
            return original(*args)
        original, self.gh.get_comment = self.gh.get_comment, changed

    def test_merge_before_a_report_is_saved(self):
        head = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        tip = self.stage_labeled()
        self.deploy(tip)
        self.wait(60)
        self.gh.prs[1]["open"] = False
        self.before_the_save(lambda: self.record(self.event(1, "closed", merged=True)))
        self.deploy(tip)
        self.assertFalse(self.data(1)["deployed"])
        self.assertEqual([period["sha"] for period in self.data(1)["history"]], [head])

    def test_removal_before_a_label_is_saved(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.handle(self.drop_label(1))
        labeled = self.add_label(1)
        # Posts a new comment to mention the author
        self.before_the_save(lambda: self.record(self.drop_label(1, "other")))
        self.record(labeled)
        self.assertFalse(self.data(1)["labeled"])
        self.assertEqual(self.data(1)["removed"]["by"], "other")
        self.assertEqual(len(self.gh.comments(1)), 1)

    def test_first_comment_and_removal_before_a_label_is_saved(self):
        self.open(1, "a.txt")
        labeled, write_access = self.add_label(1), self.gh.write_access
        def label_and_remove(user):
            self.gh.write_access = write_access
            self.record(labeled)
            self.record(self.drop_label(1, "other"))
            return write_access(user)
        self.gh.write_access = label_and_remove
        self.record(labeled)
        self.assertFalse(self.data(1)["labeled"])
        self.assertEqual(len(self.gh.comments(1)), 1)

    def test_comment_that_changes_before_every_save(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        original, calls = self.gh.get_comment, []
        def busy(comment_id):
            calls.append(comment_id)
            self.gh.get_comment = original
            with quiet():
                staging.Status(self.gh, CONFIG, 1).load().save({"check": {"state": "clean", "sha": str(len(calls))}})
            self.gh.get_comment = busy
            return original(comment_id)
        self.gh.get_comment = busy
        self.record(self.event(1, "closed"))
        self.gh.get_comment = original
        self.assertEqual(len(calls), 3)
        self.assertEqual(self.data(1)["final"], "closed")
        self.assertEqual(self.data(1)["check"]["sha"], "3")

    def test_merge_whose_label_is_not_removed(self):
        head = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.deploy(self.stage_labeled())
        self.wait(60)
        self.gh.prs[1]["open"] = False
        merged = self.event(1, "closed", merged=True)
        failed = mock.Mock(side_effect=RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)"))
        with mock.patch.object(self.gh, "remove_label", failed), self.assertRaises(RuntimeError):
            self.record(merged)
        known = self.data(1)
        self.assertEqual(known["final"], "merged")
        self.assertFalse(known["deployed"])
        self.assertEqual([(period["sha"], period["to"]) for period in known["history"]],
                         [(head, staging.event_time(*merged))])
        # The job is run again
        self.record(merged)
        self.assertNotIn(CONFIG["label"], self.gh.prs[1]["labels"])
        self.assertEqual(self.data(1)["history"], known["history"])

    def test_overwritten_merge_whose_label_is_not_removed(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.gh.prs[1]["open"] = False
        merged, before, edit = self.event(1, "closed", merged=True), self.comment(1)["body"], self.gh.edit_comment
        def overwritten(comment_id, body):
            """Another run that read the comment before writes it right after"""
            self.gh.edit_comment = edit
            written = edit(comment_id, body)
            edit(comment_id, before)
            return written
        self.gh.edit_comment = overwritten
        failed = mock.Mock(side_effect=RuntimeError("gh api failed: gh: Bad Gateway (HTTP 502)"))
        with mock.patch.object(self.gh, "remove_label", failed), mock.patch.object(staging, "GitHub", lambda: self.gh), \
                mock.patch.object(staging, "load_event", lambda: merged), quiet(), self.assertRaises(RuntimeError):
            staging.main(["record", CONFIG["branch"]])
        self.assertEqual(self.data(1)["final"], "merged")
        self.assertFalse(self.data(1)["labeled"])

    def test_first_label_during_a_check(self):
        head = self.open(1, "a.txt")
        labeled = self.add_label(1)
        original = self.gh.write_access
        def label_meanwhile(user):
            # The check has looked for the comment by now
            self.gh.write_access = original
            self.record(labeled)
            return original(user)
        self.gh.write_access = label_meanwhile
        self.check()
        self.assertEqual(self.data(1)["approved"]["sha"], head)

    def test_two_ticks_in_one_second(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        first = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        old = staging.Status(self.gh, CONFIG, 1).load()
        second = self.push(1, "a.txt", "even more")
        self.handle(self.event(1, "synchronize", "author1"))
        ticked = self.tick(1, second)
        self.record(ticked)
        with quiet():
            old.save({"approved": {"sha": first, "by": "maintainer", "at": self.data(1)["approved"]["at"]}})
        self.assertEqual(self.data(1)["approved"]["sha"], second)

    def test_later_tick_in_the_same_second(self):
        first = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        second = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        ticked = self.tick(1, second)
        with quiet():
            staging.Status(self.gh, CONFIG, 1).load().save(
                {"approved": {"sha": first, "by": "other", "at": ticked[1]["comment"]["updated_at"]}})
        self.record(ticked)
        self.assertEqual(self.data(1)["approved"]["sha"], second)


class ApprovalTest(StatusTest):
    """A commit is only staged when somebody with write access approved it"""

    def staged(self):
        return staging.staged_prs(self.stage_labeled())

    def test_label_of_a_member_without_write_access(self):
        self.gh.readers.add("triage")
        self.open(1, "a.txt")
        self.handle(self.add_label(1, "triage"))
        self.assertNotIn("approved", self.data(1))
        self.assertEqual(self.staged(), {})

    def test_label_while_github_does_not_answer(self):
        head = self.open(1, "a.txt")
        self.gh.unreachable.add("maintainer")
        labeled = self.add_label(1)
        with self.assertRaises(RuntimeError):
            self.record(labeled)
        self.assertEqual(self.staged(), {})
        # Running the job again records it
        self.gh.unreachable.clear()
        self.record(labeled)
        self.assertEqual(self.staged(), {1: head})

    def test_unknown_access_of_an_author_leaves_only_that_pull_request_out(self):
        self.open(1, "a.txt", trusted=True)
        b = self.open(2, "b.txt")
        self.handle(self.add_label(1))
        self.handle(self.add_label(2))
        self.push(1, "a.txt", "more")
        self.gh.unreachable.add("author1")
        self.assertEqual(self.staged(), {2: b})
        self.assertIn("GitHub did not answer", self.text(1))
        self.assertEqual(len(staging.failures), 1)

    def test_pull_request_that_quotes_the_marker_of_another_branch(self):
        other = staging.load_config()[1]
        self.gh.readers.add("triage")
        self.open(1, "base.txt")
        self.push(1, "base.txt", f"<!-- staging-status: {other['branch']} -->")
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("base.txt", "develop moved on")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.handle(self.add_label(1))
        self.assertIn(staging.status_marker(other), self.text(1))
        self.assertEqual(staging.Status(self.gh, other, 1).load().data, {})
        self.gh.prs[1]["labels"].append(other["label"])
        with quiet():
            staging.record(self.gh, other, *self.event(1, "labeled", "triage", other["label"]))
        self.assertNotIn("approved", staging.Status(self.gh, other, 1).load().data)
        self.assertEqual(staging.Status(self.gh, CONFIG, 1).load().data["approved"]["by"], "maintainer")

    def test_tick_of_a_commit_that_is_not_offered(self):
        first = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        seen = self.push(1, "a.txt", "seen")
        self.handle(self.event(1, "synchronize", "author1"))
        ticked = self.tick(1, seen)
        self.push(1, "a.txt", "not seen")
        self.handle(self.event(1, "synchronize", "author1"))
        self.record(ticked)
        self.assertEqual(self.staged(), {1: first})

    def test_tick_without_write_access(self):
        first = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        self.record(self.tick(1, new, "author1"))
        self.assertEqual(self.staged(), {1: first})


class FailedRequestsTest(StatusTest):

    def test_failed_comment_does_not_stop_the_later_ones(self):
        for n in (1, 2):
            self.open(n, f"{n}.txt")
            self.handle(self.add_label(n))
        self.gh.unreachable.add(1)
        tip = self.stage_labeled()
        self.assertEqual(len(staging.failures), 1)
        self.deploy(tip)
        self.assertIn("✅ Deployed", self.text(2))
        self.assertTrue(all(f.startswith("#1:") for f in staging.failures))

    def test_job_ends_as_failed(self):
        self.open(1, "1.txt")
        self.handle(self.add_label(1))
        for unreachable, expected in ((set(), None), ({1}, SystemExit)):
            self.gh.unreachable = unreachable
            self.wait()
            self.push(1, "1.txt", str(unreachable))
            run("fetch", "--quiet", "origin", cwd=self.repo)
            run("switch", "--quiet", "--detach", "origin/develop", cwd=self.repo)
            with self.subTest(unreachable=unreachable), mock.patch.object(staging, "GitHub", lambda: self.gh), \
                    mock.patch.dict(os.environ, {"GITHUB_EVENT_PATH": "", "GITHUB_EVENT_NAME": "push"}), quiet():
                if expected:
                    with self.assertRaises(expected) as raised:
                        staging.main(["check", CONFIG["branch"]])
                    self.assertTrue(raised.exception.code)
                else:
                    staging.main(["check", CONFIG["branch"]])

    def test_branch_without_common_history(self):
        self.open(1, "a.txt")
        b = self.open(2, "b.txt")
        run("switch", "--quiet", "--orphan", "unrelated", cwd=self.repo)
        self.commit("c.txt", "unrelated")
        self.push_head(1)
        for n in (1, 2):
            self.handle(self.add_label(n))
        self.assertEqual(staging.staged_prs(self.stage_labeled()), {2: b})
        self.assertIn("git can not merge it", self.text(1))
        self.assertIn("Base this pull request on `develop`", self.text(1))
        self.assertEqual(staging.failures, [])

    def test_comment_of_a_conflict_in_many_files_fits(self):
        paths = [f"units/a_long_folder_name/a_long_file_name_{i:03}.bp" for i in range(800)]
        def write(text):
            for path in paths:
                (self.repo / path).write_text(text, encoding="utf-8")
            run("add", "-A", cwd=self.repo)
            run("commit", "--quiet", "-m", text, cwd=self.repo)
        (self.repo / "units/a_long_folder_name").mkdir(parents=True)
        write("base")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.open(1, "a.txt")
        run("switch", "--quiet", "--detach", self.gh.prs[1]["head"], cwd=self.repo)
        write("pull request")
        self.push_head(1)
        run("switch", "--quiet", "develop", cwd=self.repo)
        write("develop")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.handle(self.add_label(1))
        self.assertEqual(staging.failures, [])
        self.assertIn("780 more conflicting files not shown", self.text(1))

    def push_head(self, number):
        sha = self.gh.prs[number]["head"] = run("rev-parse", "HEAD", cwd=self.repo)
        run("push", "--quiet", "--force", "origin", f"HEAD:refs/pull/{number}/head", cwd=self.repo)
        return sha


class RequestsTest(unittest.TestCase):
    """The answers of `gh`"""

    def ask(self, *answers, request=lambda gh: gh.write_access("user")):
        results = [subprocess.CompletedProcess([], 1 if "HTTP" in a else 0, "" if "HTTP" in a else a, a) for a in answers]
        with mock.patch.object(staging.subprocess, "run", side_effect=results) as gh, \
                mock.patch.object(staging.time, "sleep"):
            try:
                return request(staging.GitHub()), gh.call_count
            except RuntimeError as error:
                return error, gh.call_count

    def test_permissions(self):
        for permission, access in (("admin", True), ("write", True), ("read", False), ("none", False)):
            self.assertEqual(self.ask(json.dumps({"permission": permission})), (access, 1))

    def test_unknown_user_has_no_access(self):
        self.assertEqual(self.ask("gh: user is not a user (HTTP 404)"), (False, 1))

    def test_failed_request_is_tried_again(self):
        self.assertEqual(self.ask("gh: Bad Gateway (HTTP 502)", '{"permission": "write"}'), (True, 2))

    def test_last_scheduled_run(self):
        def last(*answers, reported=()):
            with quiet():
                return self.ask(*answers, request=lambda gh: gh.last_scheduled_run("stage.yaml", reported))[0]
        def runs(*found):
            return json.dumps({"workflow_runs": [{"id": n, "status": status, "created_at": f"2026-{n:02}-02T17:10:14Z"} for n, status in found]})
        self.assertEqual(last(runs((12, "completed"), (11, "completed"))), "2026-12-02T17:10:14Z")
        self.assertEqual(last(runs((12, "in_progress"), (11, "completed"))), "2026-11-02T17:10:14Z")
        self.assertEqual(last(runs((12, "in_progress"), (11, "completed")), reported={12}), "2026-12-02T17:10:14Z")
        self.assertEqual(last(runs((12, "in_progress"), (11, "completed")), reported={13}), "2026-11-02T17:10:14Z", "another run reported")
        with mock.patch.object(staging, "RUN_ID", 12):
            self.assertEqual(last(runs((12, "in_progress"), (11, "completed"))), "2026-12-02T17:10:14Z")
        self.assertIsNone(last('{"workflow_runs": []}'))
        self.assertIsNone(last("gh: Resource not accessible (HTTP 403)"))

    def test_recent_comments(self):
        found = self.ask('[[{"issue_url": "https://api.github.com/repos/FAForever/fa/issues/7", "body": "a"}], []]',
                         request=lambda gh: gh.recent_comments("2026-10-01T00:00:00Z"))[0]
        self.assertEqual([(c["pr"], c["body"]) for c in found], [(7, "a")])

    def test_failed_request_is_no_answer(self):
        answer, count = self.ask(*["gh: Bad Gateway (HTTP 502)"] * 3)
        self.assertIsInstance(answer, RuntimeError)
        self.assertEqual(count, 3)
        self.assertIsInstance(self.ask("gh: Resource not accessible (HTTP 403)")[0], RuntimeError)

    def test_edit_is_not_repeated_with_the_same_text(self):
        # The comment may have changed since, Status.save reads it again
        self.assertEqual(self.ask("gh: Bad Gateway (HTTP 502)", request=lambda gh: gh.edit_comment(1, "text"))[1], 1)

    def test_comment_is_not_created_twice(self):
        answer, count = self.ask("gh: Bad Gateway (HTTP 502)", request=lambda gh: gh.create_comment(1, "text"))
        self.assertIsInstance(answer, RuntimeError)
        self.assertEqual(count, 1)


class RelatedTest(StatusTest):

    def test_resolution_applies_after_both_merged_develop(self):
        # With the commit of develop as the newer merge base, `git merge-base`
        # prints only that one
        start = 1796100000
        def date(offset):
            return f"{start + offset} +0000"
        def at(sha):
            run("switch", "--quiet", "--detach", sha, cwd=self.repo)
        def publish(number):
            sha = run("rev-parse", "HEAD", cwd=self.repo)
            run("push", "--quiet", "--force", "origin", f"{sha}:refs/pull/{number}/head", cwd=self.repo)
            self.gh.prs.setdefault(number, {"author": "a", "labels": [CONFIG["label"]], "open": True, "base": "develop"})["head"] = sha
            return sha

        at("develop")
        self.commit("base.txt", "one", date=date(0))
        a = publish(1)
        at("develop")
        self.commit("base.txt", "two", date=date(1))
        subprocess.run(["git", "merge", "--quiet", a], cwd=self.repo, capture_output=True)
        self.commit("base.txt", "one and two", "Resolve", date=date(2))
        b = publish(2)
        run("switch", "--quiet", "develop", cwd=self.repo)
        moved = self.commit("other.txt", "develop", date=date(500))
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        for number, sha in ((1, a), (2, b)):
            at(sha)
            run("merge", "--quiet", "--no-edit", moved, cwd=self.repo, env=self.dated(date(900)))
            publish(number)
        heads = [self.gh.prs[n]["head"] for n in (1, 2)]
        self.assertEqual(len(run("merge-base", "--all", *heads, cwd=self.repo).split()), 2)
        self.assertEqual(staging.staged_prs(self.stage_labeled()), dict(zip((1, 2), heads)))


class PushedByHandTest(StatusTest):
    """Reports of deployments of a staging branch that was changed by hand"""

    def force_push(self, sha):
        run("push", "--quiet", "--force", "origin", f"{sha}:refs/heads/{CONFIG['branch']}", cwd=self.repo)
        return sha

    def test_revert_on_top_of_the_staged_commits(self):
        for n in (1, 2):
            self.open(n, f"{n}.txt")
            self.handle(self.add_label(n))
        first = self.stage_labeled()
        self.deploy(first)
        tip = self.revert(f"{first}~1")
        self.deploy(tip, previous=first)
        self.assertIn("it was taken out of the staging branch by hand", self.text(1))
        self.assertEqual(len(self.data(1)["history"]), 1)
        self.assertIn("✅ Deployed", self.text(2))

    def test_branch_of_a_labeled_pull_request(self):
        head = self.open(1, "a.txt")
        self.open(2, "b.txt")
        self.handle(self.add_label(1))
        self.handle(self.add_label(2))
        self.stage_labeled()
        self.deploy(self.force_push(head))
        self.assertEqual(self.data(1)["deployed"]["sha"], head)
        self.assertIn("it was not on the staging branch", self.text(2))

    def test_branch_that_another_pull_request_is_based_on(self):
        head = self.open(1, "a.txt")
        self.open(2, "b.txt", base=head)
        for n in (1, 2):
            self.handle(self.add_label(n))
        self.deploy(self.force_push(head))
        self.assertEqual(self.data(1)["deployed"]["sha"], head)
        self.assertIsNone(self.data(2)["deployed"])
        # Also when the pushed commit is no longer the latest one
        for text in ("more", "and more"):
            self.push(1, "a.txt", text)
        self.deploy(head)
        self.assertEqual(self.data(1)["deployed"]["sha"], head)
        self.assertIsNone(self.data(2)["deployed"])

    def test_report_that_is_run_again(self):
        self.open(1, "a.txt")
        self.open(2, "a.txt")
        for n in (1, 2):
            self.handle(self.add_label(n))
        tip, before = self.stage_labeled(), self.comment(2)["id"]
        self.deploy(tip)
        comment = self.comment(2)["id"]
        self.assertNotEqual(comment, before, "not mentioned")
        self.deploy(tip)
        self.assertEqual(self.comment(2)["id"], comment, "mentioned again")

    def test_branch_that_received_commits_since(self):
        head = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.force_push(head)
        self.push(1, "a.txt", "more")
        self.deploy(head)
        self.assertEqual(self.data(1)["deployed"]["sha"], head)

    def test_branch_whose_label_was_removed_before_the_next_deployment(self):
        head = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.deploy(self.force_push(head))
        self.handle(self.drop_label(1))
        self.deploy(self.stage_labeled(), previous=head)
        self.assertIsNone(self.data(1)["deployed"])
        self.assertIn("🧪 Tested", self.text(1))

    def test_branch_based_on_an_older_staging_branch_is_not_deployed(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        tip = self.stage_labeled()
        self.open(2, "b.txt", base=tip)
        self.handle(self.add_label(2))
        self.deploy(tip)
        self.assertIsNone(self.data(2)["deployed"])


class RetargetTest(StatusTest):

    def retarget(self, number, base):
        old, self.gh.prs[number]["base"] = self.gh.prs[number]["base"], base
        return self.event(number, "edited", changes={"base": {"ref": {"from": old}}})

    def test_away_from_develop_and_back(self):
        first = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.handle(self.retarget(1, "other"))
        self.assertFalse(self.data(1)["labeled"])
        self.assertIn("retargeted away from `develop` by maintainer", self.text(1))
        self.assertIn("@author1", self.text(1))
        self.push(1, "a.txt", "not approved")
        self.assertFalse(staging.relevant(CONFIG, *self.event(1, "synchronize", "author1")))
        self.handle(self.retarget(1, "develop"))
        self.assertTrue(self.data(1)["labeled"])
        self.assertEqual(staging.staged_prs(self.stage_labeled()), {1: first})

    def test_check_that_listed_the_pull_request_before(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        listed = self.gh.list_prs(CONFIG["label"])
        self.record(self.retarget(1, "other"))
        with mock.patch.object(self.gh, "list_prs", lambda label: listed):
            self.check()
        self.assertFalse(self.data(1)["labeled"])

    def test_closed_before_the_retargeting_is_recorded(self):
        for n, merged_at in ((1, None), (2, "2026-11-20T12:00:00Z")):
            self.open(n, f"{n}.txt")
            self.handle(self.add_label(n))
            retargeted = self.retarget(n, "other")
            self.gh.prs[n].update(open=False, merged_at=merged_at)
            # The closed event has another base and starts no job
            self.handle(retargeted)
            self.assertFalse(self.data(n)["labeled"])
            self.assertIn("retargeted away from `develop`", self.text(n))

    def test_edited_description(self):
        self.open(1, "a.txt")
        self.gh.prs[1]["labels"].append(CONFIG["label"])
        self.assertFalse(staging.relevant(CONFIG, *self.event(1, "edited", changes={"body": {"from": "old"}})))


class RepeatedReportTest(StatusTest):

    def test_time_of_the_deployment(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        tip = self.stage_labeled()
        run("switch", "--quiet", "--detach", tip, cwd=self.repo)
        deployed = self.commit("version.txt", "deployed", date="2026-11-20T11:00:00Z")
        self.wait(600)
        with quiet():
            staging.deploy(self.gh, CONFIG, "success", tip, deployed, "", "")
        self.assertEqual(self.data(1)["deployed"]["at"], "2026-11-20T11:00:00Z")
        self.assertEqual(self.data(1)["deployed"]["since"], "2026-11-20T11:00:00Z")

    def report(self, tip, date, previous=""):
        """The report of a deployment that was committed at a date"""
        run("switch", "--quiet", "--detach", tip, cwd=self.repo)
        deployed = self.commit("version.txt", date, date=date)
        with quiet():
            staging.deploy(self.gh, CONFIG, "success", tip, deployed, previous, "")

    def test_older_report_after_a_later_one(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        first = self.stage_labeled()
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        self.report(self.stage_labeled(), "2026-11-20T12:00:00Z", first)
        self.report(first, "2026-11-20T11:00:00Z")
        self.assertEqual(self.data(1)["deployed"]["sha"], new)
        self.assertFalse(self.data(1).get("history"))

    def test_later_report_before_an_older_one_is_saved(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        first = self.stage_labeled()
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        second, get_comment = self.stage_labeled(), self.gh.get_comment
        def report_later_one(comment_id):
            self.gh.get_comment = get_comment
            self.report(second, "2026-11-20T12:00:00Z", first)
            return get_comment(comment_id)
        self.gh.get_comment = report_later_one
        self.report(first, "2026-11-20T11:00:00Z")
        self.assertEqual(self.data(1)["deployed"]["sha"], new)
        self.assertFalse(self.data(1).get("history"))

    def test_older_report_after_one_that_left_it_out(self):
        for labeled in (True, False):
            with self.subTest(labeled=labeled):
                n = len(self.gh.prs) + 1
                self.open(n, f"{n}.txt")
                self.handle(self.add_label(n))
                first = self.stage_labeled()
                self.report(first, "2026-11-20T11:00:00Z")
                second = self.revert(first)
                if not labeled:
                    self.handle(self.drop_label(n))
                self.report(second, "2026-11-20T12:00:00Z", first)
                known = self.data(n)["history"]
                self.assertEqual(len(known), 1)
                self.report(first, "2026-11-20T11:00:00Z")
                self.assertFalse(self.data(n)["deployed"])
                self.assertEqual(self.data(n)["history"], known)

    def test_never_deployed_and_left_out_by_a_later_report(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        first = self.stage_labeled()
        self.report(self.revert(first), "2026-11-20T12:00:00Z")
        self.report(first, "2026-11-20T11:00:00Z")
        self.assertFalse(self.data(1)["deployed"])
        self.assertEqual(self.data(1)["left_out"]["at"], "2026-11-20T12:00:00Z")

    def test_report_after_the_merge(self):
        head = self.open(1, "a.txt")
        self.handle(self.add_label(1))
        tip = self.stage_labeled()
        self.deploy(tip)
        self.gh.prs[1]["open"] = False
        self.handle(self.event(1, "closed", merged=True))
        self.deploy(tip)
        self.assertFalse(self.data(1)["deployed"])
        self.assertEqual([period["sha"] for period in self.data(1)["history"]], [head])


class ReplacedCheckTest(StatusTest):
    """GitHub drops a queued check when a newer one is queued"""

    def test_label(self):
        self.open(1, "a.txt")
        self.record(self.add_label(1))
        self.check()
        self.assertIn("🔔 @maintainer: the check for staging finished", self.text(1))
        comment = self.comment(1)["id"]
        self.check()
        self.assertEqual(self.comment(1)["id"], comment, "mentioned again")

    def test_push_that_needs_approval(self):
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        self.push(1, "a.txt", "more")
        self.record(self.event(1, "synchronize", "author1"))
        self.check()
        self.assertIn("🔔 @maintainer: new commits are waiting for approval", self.text(1))

    def develop_conflict(self):
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("base.txt", "develop moved on")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)

    def test_conflict_that_a_change_to_develop_causes(self):
        self.open(1, "base.txt")
        self.handle(self.add_label(1))
        self.develop_conflict()
        self.check()
        self.assertIn("🔔 @author1 @maintainer: a new merge conflict appeared", self.text(1))
        comment = self.comment(1)["id"]
        # Not new after a check that got no answer
        self.gh.unreachable.add("author1")
        self.check()
        self.assertIn("GitHub did not answer", self.text(1))
        self.gh.unreachable.clear()
        with quiet():
            staging.Status(self.gh, CONFIG, 1).load().save({"notified": "something else"})
        self.check()
        self.assertEqual(self.comment(1)["id"], comment, "mentioned again")

    def test_push_that_fixes_the_conflict_of_the_approved_commit(self):
        self.open(1, "base.txt")
        self.handle(self.add_label(1))
        self.develop_conflict()
        self.check()
        self.push(1, "base.txt", "develop moved on")
        self.handle(self.event(1, "synchronize", "author1"))
        self.assertIn("🔔 @maintainer: new commits are waiting for approval", self.text(1))

    def test_push_that_waits_while_the_approved_commit_conflicts(self):
        self.open(1, "base.txt")
        self.handle(self.add_label(1))
        self.develop_conflict()
        self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "pusher"))
        self.assertIn("🔔 @author1 @maintainer: new commits are waiting for approval; a new merge conflict appeared", self.text(1))

    def test_conflict_that_another_check_saw_first(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        self.develop_conflict()
        self.push(1, "base.txt", "conflict")
        self.check()
        self.assertIn("🔔 @author1 @maintainer: a new merge conflict appeared", self.text(1))
        self.handle(self.event(1, "synchronize", "pusher"))
        self.assertIn("🔔 @pusher: the latest push conflicts with what is staged", self.text(1))
        comment = self.comment(1)["id"]
        self.check()
        self.assertEqual(self.comment(1)["id"], comment, "mentioned again")

    def test_conflict_of_the_author_that_another_check_saw_first(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        self.develop_conflict()
        self.push(1, "base.txt", "conflict")
        self.check()
        comment = self.comment(1)["id"]
        self.handle(self.event(1, "synchronize", "author1"))
        self.assertEqual(self.comment(1)["id"], comment, "mentioned again")

    def test_snippet_that_another_check_saw_first(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        run("switch", "--quiet", "--detach", self.gh.prs[1]["head"], cwd=self.repo)
        (self.repo / "changelog/snippets").mkdir(parents=True)
        self.push(1, "changelog/snippets/category.1.md", "not valid")
        self.check()
        self.assertNotIn("🔔 @author1", self.text(1))
        self.handle(self.event(1, "synchronize", "author1"))
        self.assertIn("🔔 @author1: the latest push has an invalid changelog snippet", self.text(1))

    def test_push_after_the_check_fetched(self):
        # The running check still sees the commit before the push
        self.open(1, "a.txt")
        self.handle(self.add_label(1))
        head = self.push(1, "a.txt", "more")
        pushed = self.event(1, "synchronize", "author1")
        run("push", "--quiet", "--force", "origin", f"{head}~1:refs/pull/1/head", cwd=self.repo)
        self.record(pushed)
        self.check()
        self.assertNotIn("waiting for approval", self.text(1))
        run("push", "--quiet", "--force", "origin", f"{head}:refs/pull/1/head", cwd=self.repo)
        self.check()
        self.assertIn("waiting for approval", self.text(1))

    def test_label_and_push(self):
        self.open(1, "a.txt")
        self.record(self.add_label(1, "labeler"))
        self.push(1, "base.txt", "conflict")
        self.record(self.event(1, "synchronize", "author1"))
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("base.txt", "develop moved on")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.gh.readers.discard("author1")
        self.check()
        self.assertIn("@author1 @labeler: the check for staging finished; the latest push conflicts", self.text(1))

    def test_comment_from_before_events_were_recorded(self):
        head = self.open(1, "a.txt")
        self.gh.prs[1]["labels"].append(CONFIG["label"])
        old = {"approved": {"at": "2026-11-20T03:50:30Z", "by": "maintainer", "sha": head},
               "check": {"conflicted_by": [], "latest": head, "sha": head, "state": "clean"}, "checking": False, "final": None,
               "labeled": True, "notified": "labeled:2026-11-20T03:50:30Z", "removed": None, "revisions": ["74a6b3a0"]}
        self.gh.create_comment(1, f"<!-- staging-status: {CONFIG['branch']} -->\n<!-- staging-data: {staging.encode(old)} -->\n")
        self.check()
        self.assertNotIn("🔔", self.text(1))
        self.assertIn("🕒 Next deployment, due", self.text(1))
        self.assertEqual({k: v for k, v in self.data(1).items() if k != "revisions"},
                         {k: v for k, v in old.items() if k != "revisions"})
        self.deploy(self.stage_labeled())
        self.assertIn("✅ Deployed", self.text(1))


class ScheduleTest(StatusTest):
    """The stage run is due on the 1st at 22:00, the deployment at 23:00"""

    def setUp(self):
        super().setUp()
        self.at("2026-11-20T10:00:00Z")
        self.started("stage", "2026-11-02T01:09:31Z")
        self.started("deploy", "2026-11-02T02:09:48Z")

    def at(self, time):
        start = staging.parse_time("2026-11-20T10:00:00Z")
        self.minutes = int((staging.parse_time(time) - start).total_seconds() // 60) - 1
        self.wait()

    def started(self, kind, time):
        self.gh.runs[CONFIG[f"{kind}_workflow"]] = time

    def scheduled_stage(self, time="2026-12-02T17:10:00Z"):
        self.at(time)
        self.started("stage", time)
        return self.stage_labeled()

    def scheduled_deploy(self, tip, time="2026-12-02T18:01:00Z", **options):
        self.at(time)
        self.started("deploy", time)
        self.deploy(tip, **options)

    def push_by_hand(self, sha, branch=CONFIG["branch"]):
        run("push", "--quiet", "--force", "origin", f"{sha}:refs/heads/{branch}", cwd=self.repo)
        return sha

    def queue(self, number):
        """The lines below the deployment, without links and times"""
        text = self.text(number).strip()
        text = staging.re.sub(r"<relative-time[^>]*>(.*?)</relative-time>", r"\1", text)
        lines = staging.re.sub(r"\]\([^)]*\)", "]", text).split("\n\n")[0].split("\\\n")
        return lines[1:]

    def labeled(self, *numbers):
        heads = []
        for n in numbers:
            heads.append(self.open(n, f"{n}.txt"))
            self.handle(self.add_label(n))
        return heads


class StagedUntilDeployedTest(ScheduleTest):
    """What the comments say between a stage run and its deployment"""

    def test_label_removed_after_the_stage_run(self):
        head, = self.labeled(1)
        tip = self.scheduled_stage()
        self.handle(self.drop_label(1))
        self.assertEqual(self.queue(1), [f"🕒 Removed from staging by maintainer after it was staged, the next deployment, "
                                         f"due Tue 1 Dec 23:00 UTC, still includes [`{head[:7]}`]"])
        self.scheduled_deploy(tip)
        self.assertEqual(self.data(1)["deployed"]["sha"], head)
        self.assertEqual(self.queue(1), ["🕒 Removed from staging by maintainer, no longer included in the next deployment, due Fri 1 Jan 23:00 UTC"])
        self.scheduled_stage("2027-01-02T10:00:00Z")
        self.scheduled_deploy(run("rev-parse", f"origin/{CONFIG['branch']}", cwd=self.repo), "2027-01-02T11:00:00Z", previous=tip)
        self.assertIn("🧪 Tested", self.text(1))

    def test_label_removed_before_the_next_stage_run(self):
        self.labeled(1)
        self.scheduled_deploy(self.scheduled_stage())
        self.handle(self.drop_label(1))
        self.scheduled_stage("2027-01-02T10:00:00Z")
        self.assertEqual(self.queue(1), ["🕒 Removed from staging by maintainer, no longer included in the next deployment, due Fri 1 Jan 23:00 UTC"])

    def test_push_after_the_stage_run(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        old = self.gh.prs[1]["head"]
        tip = self.scheduled_stage()
        self.assertEqual(self.queue(1), [f"🕒 Staged with [`{old[:7]}`] for the next deployment, due Tue 1 Dec 23:00 UTC"])
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        self.assertEqual(self.queue(1), [f"🕒 Staged with [`{old[:7]}`] for the next deployment, due Tue 1 Dec 23:00 UTC",
                                         f"🕒 Deployment after it, due Fri 1 Jan 23:00 UTC, includes [`{new[:7]}`]"])
        self.scheduled_deploy(tip)
        self.assertEqual(self.queue(1), [f"🕒 Next deployment, due Fri 1 Jan 23:00 UTC, includes [`{new[:7]}`] (1 new commit)"])

    def test_label_added_after_the_stage_run(self):
        self.labeled(1)
        self.scheduled_stage()
        head, = self.labeled(2)
        self.assertEqual(self.queue(2), ["❌ Not in the next deployment, due Tue 1 Dec 23:00 UTC: it was not staged in time",
                                         f"🕒 Deployment after it, due Fri 1 Jan 23:00 UTC, includes [`{head[:7]}`]"])

    def test_runs_that_start_late(self):
        head, = self.labeled(1)
        fresh = [f"🕒 Next deployment, due Tue 1 Dec 23:00 UTC, includes [`{head[:7]}`]"]
        self.at("2026-12-02T10:00:00Z")
        self.check()
        self.assertEqual(self.queue(1), fresh, "neither run started")
        # The deploy run can start first, it deploys what was staged before
        self.started("deploy", "2026-12-02T10:30:00Z")
        self.at("2026-12-02T11:00:00Z")
        self.check()
        after = [line.replace("Tue 1 Dec", "Fri 1 Jan") for line in fresh]
        self.assertEqual(self.queue(1), after, "deploy run started first")
        self.scheduled_stage()
        self.assertEqual(self.queue(1), after, "staged again before the next deployment")

    def test_schedule_without_an_answer(self):
        head, = self.labeled(1)
        self.gh.runs.clear()
        self.at("2026-12-01T10:00:00Z")
        self.check()
        self.assertEqual(self.queue(1), [f"🕒 Next deployment, due Tue 1 Dec 23:00 UTC, includes [`{head[:7]}`]"])

    def test_schedule_with_one_answer(self):
        head, = self.labeled(1)
        del self.gh.runs[CONFIG["stage_workflow"]]
        self.at("2026-12-02T10:00:00Z")
        self.check()
        self.assertEqual(self.queue(1), [f"🕒 Next deployment, due Fri 1 Jan 23:00 UTC, includes [`{head[:7]}`]"])

    def test_same_conflict_is_shown_once(self):
        for n in (1, 2):
            self.open(n, "a.txt")
            self.handle(self.add_label(n))
        self.scheduled_stage()
        self.assertEqual(self.queue(2), ["❌ Not in the next deployment, due Tue 1 Dec 23:00 UTC: merge conflict"])

    def test_reverted_by_hand(self):
        head, = self.labeled(1)
        tip = self.revert(self.scheduled_stage())
        self.check()
        self.assertEqual(self.queue(1), ["❌ Not in the next deployment, due Tue 1 Dec 23:00 UTC: it was taken out of the staging branch by hand",
                                         f"🕒 Deployment after it, due Fri 1 Jan 23:00 UTC, includes [`{head[:7]}`]"])
        self.revert(tip)
        self.check()
        self.assertEqual(self.queue(1), [f"🕒 Staged with [`{head[:7]}`] for the next deployment, due Tue 1 Dec 23:00 UTC"])

    def test_branch_pushed_by_hand(self):
        head, = self.labeled(1)
        self.scheduled_stage()
        self.push_by_hand(head)
        self.check()
        self.assertEqual(self.queue(1), [f"🕒 Staged with [`{head[:7]}`] for the next deployment, due Tue 1 Dec 23:00 UTC"])
        # Commits after it was pushed
        self.push(1, "1.txt", "more")
        self.check()
        self.assertIn(f"🕒 Staged with [`{head[:7]}`]", self.queue(1)[0])

    def test_events_before_the_stage_run_is_completed(self):
        heads = self.labeled(1, 2)
        self.gh.in_progress[CONFIG["stage_workflow"]] = self.gh.runs[CONFIG["stage_workflow"]], staging.RUN_ID
        self.scheduled_stage()
        self.push(1, "1.txt", "more")
        self.gh.readers.clear()
        self.handle(self.event(1, "synchronize", "author1"))
        self.handle(self.drop_label(2))
        self.assertIn(f"🕒 Staged with [`{heads[0][:7]}`]", self.queue(1)[0])
        self.assertIn(f"still includes [`{heads[1][:7]}`]", self.queue(2)[0])

    def test_stage_run_by_hand_while_the_scheduled_one_waits(self):
        self.labeled(1)
        self.gh.in_progress[CONFIG["stage_workflow"]] = self.gh.runs[CONFIG["stage_workflow"]], 500
        self.started("stage", "2026-12-02T17:10:00Z")
        self.at("2026-12-02T17:20:00Z")
        self.stage_labeled()
        head = self.push(1, "1.txt", "more")
        self.gh.readers.clear()
        self.handle(self.event(1, "synchronize", "author1"))
        # The scheduled run still stages the push before the deployment
        self.assertEqual(self.queue(1), [f"🕒 Next deployment, due Tue 1 Dec 23:00 UTC, includes [`{head[:7]}`]"])

    def test_failed_deploy_run_before_it_is_completed(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.gh.in_progress[CONFIG["deploy_workflow"]] = self.gh.runs[CONFIG["deploy_workflow"]], staging.RUN_ID
        self.scheduled_deploy(tip, result="tests")
        self.check()
        self.assertIn("due Fri 1 Jan 23:00 UTC", self.queue(1)[0])

    def test_event_before_the_deploy_run_is_completed(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.gh.in_progress[CONFIG["deploy_workflow"]] = self.gh.runs[CONFIG["deploy_workflow"]], staging.RUN_ID
        self.scheduled_deploy(tip)
        self.handle(self.drop_label(1))
        self.assertEqual(self.queue(1), ["🕒 Removed from staging by maintainer, no longer included in the next deployment, due Fri 1 Jan 23:00 UTC"])

    def test_reverted_by_hand_then_label_removed(self):
        # Without and with another labeled pull request
        for numbers in ((1,), (2, 3)):
            with self.subTest(numbers):
                self.labeled(*numbers)
                self.revert(self.scheduled_stage())
                self.handle(self.drop_label(numbers[-1]))
                self.assertIn("🧪 Not deployed to FAF Beta before this pull request was removed from staging", self.text(numbers[-1]))

    def test_reason_below_a_commit_pushed_by_hand(self):
        self.open(1, "base.txt")
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("base.txt", "changed")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.handle(self.add_label(1))
        run("switch", "--quiet", "--detach", self.scheduled_stage(), cwd=self.repo)
        self.push_by_hand(self.commit("hand.txt", "by hand"))
        self.check()
        self.assertEqual(self.queue(1), ["❌ Not in the next deployment, due Tue 1 Dec 23:00 UTC: merge conflict"])

    def test_staging_branch_can_not_be_read(self):
        head, = self.labeled(1)
        self.scheduled_stage()
        with mock.patch.object(staging, "pull_heads", side_effect=RuntimeError("git ls-remote failed")):
            self.check()
        self.assertTrue(staging.failures)
        self.assertEqual(self.data(1)["check"]["state"], "clean")
        self.assertEqual(self.data(1)["staged"]["sha"], head)

    def test_run_that_never_started(self):
        self.at("2027-01-01T23:30:00Z")
        self.assertEqual(staging.iso(staging.due(self.gh, CONFIG, "deploy", {})), "2027-01-01T23:00:00Z")


class ReportOfStagedTest(ScheduleTest):
    """What a deployment reports about what was staged for it"""

    def test_reason_comes_from_the_stage_run(self):
        self.open(1, "a.txt")
        self.open(2, "a.txt", trusted=True)
        for n in (1, 2):
            self.handle(self.add_label(n))
        tip = self.scheduled_stage()
        # Fixed after the stage run
        run("switch", "--quiet", "--detach", "develop", cwd=self.repo)
        self.gh.prs[2]["head"] = self.commit("b.txt", "fixed")
        run("push", "--quiet", "--force", "origin", f"{self.gh.prs[2]['head']}:refs/pull/2/head", cwd=self.repo)
        self.handle(self.event(2, "synchronize", "author2"))
        self.assertIn("Not in the next deployment, due Tue 1 Dec 23:00 UTC: merge conflict", self.queue(2)[0])
        # Labeled after the stage run, with a conflict
        self.open(3, "a.txt")
        self.handle(self.add_label(3))
        self.scheduled_deploy(tip)
        self.assertEqual(self.data(2)["left_out"]["reason"], "merge conflict")
        self.assertEqual(self.data(3)["left_out"]["reason"], "it was not on the staging branch")

    def test_staged_again_before_the_report(self):
        for n in (1, 2):
            self.open(n, "a.txt")
            self.handle(self.add_label(n))
        tip = self.scheduled_stage()
        # Without the first one, the second one has no conflict
        self.handle(self.drop_label(1))
        self.wait()
        self.stage_labeled()
        self.assertEqual(self.data(2)["staged"]["state"], "clean")
        self.scheduled_deploy(tip)
        self.assertEqual(self.data(2)["left_out"]["reason"], "merge conflict")
        self.assertEqual(self.data(2)["notified"], f"left-out:{tip}")
        self.assertEqual(self.data(2)["staged"]["state"], "clean")

    def conflict_then_pushed_by_hand(self, meanwhile=lambda: None):
        """The report of a deployment whose branch was replaced after it started"""
        for n in (1, 2):
            self.open(n, "a.txt")
            self.handle(self.add_label(n))
        tip = self.scheduled_stage()
        meanwhile()
        run("switch", "--quiet", "--detach", "develop", cwd=self.repo)
        self.push_by_hand(self.commit("other.txt", "by hand"))
        self.check()
        self.assertIsNone(self.data(2)["staged"]["state"])
        self.scheduled_deploy(tip)
        self.assertEqual(self.data(2)["left_out"]["reason"], "merge conflict")
        self.assertEqual(self.data(2)["notified"], f"left-out:{tip}")
        return tip

    def test_pushed_by_hand_before_the_report(self):
        tip = self.conflict_then_pushed_by_hand()
        # The next stage run has no result of the commit pushed by hand to keep
        self.stage_labeled()
        self.assertEqual(self.data(2)["staged"]["previous"]["tip"], tip)

    def test_pushed_by_hand_twice_before_the_report(self):
        def push_another():
            run("switch", "--quiet", "--detach", "develop", cwd=self.repo)
            self.push_by_hand(self.commit("first.txt", "by hand"))
            self.check()
        self.conflict_then_pushed_by_hand(push_another)

    def test_reverted_after_the_stage_run(self):
        self.labeled(1)
        self.scheduled_deploy(self.revert(self.scheduled_stage()))
        self.assertEqual(self.data(1)["left_out"]["reason"], "it was taken out of the staging branch by hand")

    def test_merged_after_the_stage_run(self):
        self.labeled(1)
        first = self.scheduled_stage()
        self.scheduled_deploy(first)
        tip = self.scheduled_stage("2027-01-02T10:00:00Z")
        self.gh.prs[1].update(open=False)
        self.at("2027-01-02T10:30:00Z")
        self.handle(self.event(1, "closed", merged=True))
        merged = self.text(1)
        self.assertIn("before this pull request was merged into `develop`", merged)
        self.scheduled_deploy(tip, "2027-01-02T11:00:00Z", previous=first)
        self.scheduled_deploy(self.scheduled_stage("2027-02-02T10:00:00Z"), "2027-02-02T11:00:00Z", previous=tip)
        self.assertEqual(self.text(1), merged)
        self.assertEqual([p["to"] for p in self.data(1)["history"]], ["2027-01-02T10:31:00Z"])

    def test_merged_pull_request_is_not_written_by_every_check(self):
        self.labeled(1)
        self.scheduled_stage()
        self.gh.prs[1].update(open=False, merged_at=staging.iso(staging.now()))
        self.handle(self.event(1, "closed", merged=True))
        self.assertTrue(self.data(1)["staged"]["sha"])
        with mock.patch.object(self.gh, "_write", wraps=self.gh._write) as write:
            for _ in range(3):
                self.check()
        self.assertEqual(write.call_count, 0)

    def test_closed_after_the_stage_run(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.gh.prs[1].update(open=False)
        self.handle(self.event(1, "closed"))
        self.assertIn("🕒 Closed after it was staged, the next deployment", self.text(1))
        self.scheduled_deploy(tip)
        self.assertIn("🕒 Closed, no longer included in the next deployment", self.text(1))

    def test_removal_whose_job_failed(self):
        heads = self.labeled(1, 2, 3)
        tip = self.scheduled_stage()
        self.drop_label(1)
        self.gh.prs[2].update(open=False, merged_at="2026-12-02T17:20:00Z")
        self.gh.prs[3].update(open=False)
        self.scheduled_deploy(tip)
        self.assertEqual([self.data(n)["labeled"] for n in (1, 2, 3)], [False] * 3)
        self.assertEqual(self.data(1)["deployed"]["sha"], heads[0])
        self.assertIn("merged into `develop`", self.text(2))
        self.assertIn("🕒 Closed, no longer", self.text(3))

    def test_failed_deployment(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.scheduled_deploy(tip, result="tests")
        self.assertIn("tests failed", self.text(1))
        self.assertIn("due Fri 1 Jan 23:00 UTC", self.queue(1)[0])

    def test_staging_branch_replaced_by_hand(self):
        self.labeled(1)
        self.scheduled_stage()
        run("push", "--quiet", "--force", "origin", f"develop:{CONFIG['branch']}", cwd=self.repo)
        self.check()
        self.assertIn("due Tue 1 Dec 23:00 UTC: it is not on the staging branch", self.queue(1)[0])

    def test_staging_branch_that_was_deleted(self):
        self.labeled(1)
        self.scheduled_stage()
        run("push", "--quiet", "origin", "--delete", CONFIG["branch"], cwd=self.repo)
        self.check()
        self.assertIn("Not in the next deployment", self.queue(1)[0])
        self.stage_labeled()
        self.assertIn("🕒 Staged with", self.queue(1)[0])

    def test_stage_run_during_a_check(self):
        self.labeled(1)
        self.scheduled_stage()
        status = staging.Status(self.gh, CONFIG, 1).load()
        outdated = {"staged": staging.staged_now(status, run("rev-parse", "develop", cwd=self.repo), {})}
        self.assertIsNone(outdated["staged"]["sha"])
        self.wait()
        self.push(1, "1.txt", "more")
        self.stage_labeled()
        staged = self.data(1)["staged"]
        status.save(outdated)
        self.assertEqual(self.data(1)["staged"], staged)


class DeployedDuringTheCorrectionTest(ScheduleTest):
    """A deployment that is reported while another job records a missed merge"""

    def correct(self, job):
        first, = self.labeled(1)
        tip = self.scheduled_stage()
        self.scheduled_deploy(tip)
        second = self.push(1, "1.txt", "more")
        self.gh.readers.clear()
        self.handle(self.event(1, "synchronize", "author1"))
        staged = self.scheduled_stage("2027-01-02T10:00:00Z")
        self.handle(self.drop_label(1))
        ask, calls = self.gh.pull_request, []
        def deploy_meanwhile(pr):
            if not calls:
                calls.append(True)
                self.scheduled_deploy(staged, "2027-01-02T11:00:00Z", previous=tip)
                self.gh.prs[1].update(open=False, merged_at="2027-01-02T11:30:00Z")
            return ask(pr)
        self.gh.pull_request = deploy_meanwhile
        job()
        self.assertTrue(calls)
        self.assertEqual([(p["sha"], p["to"]) for p in self.data(1)["history"]],
                         [(first, "2027-01-02T11:01:00Z"), (second, "2027-01-02T11:30:00Z")])
        self.assertFalse(self.data(1)["deployed"])

    def test_check(self):
        self.correct(self.check)

    def test_stage_run(self):
        self.correct(self.stage_labeled)


class CorrectedReportTest(ScheduleTest):
    """Repeated reports, and status comments that a job left outdated"""

    def report(self, run_id, tip, time, live=None, **options):
        """The report of a deployment, which is live unless another one is"""
        self.push_by_hand(tip, CONFIG["branch"].replace("staging/", "deploy/"))
        with mock.patch.object(staging, "RUN_ID", run_id):
            self.at(time)
            with quiet():
                staging.deploy(self.gh, CONFIG, options.get("result", "success"), tip, live or tip, options.get("previous", ""), "")

    def test_report_that_is_run_again_after_a_later_deployment(self):
        self.open(1, "a.txt", trusted=True)
        self.handle(self.add_label(1))
        first = self.scheduled_stage()
        self.report(100, first, "2026-12-02T18:00:00Z")
        new = self.push(1, "a.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        second = self.scheduled_stage("2027-01-02T10:00:00Z")
        self.report(200, second, "2027-01-02T11:00:00Z", previous=first)
        self.labeled(2)
        for result in ("success", "failed"):
            with mock.patch.object(staging, "RUN_ID", 100), quiet():
                staging.deploy(self.gh, CONFIG, result, first, first, "", "")
            self.assertEqual(self.data(1)["deployed"]["sha"], new)
            self.assertFalse(self.data(1)["failed"])
            self.assertFalse(self.data(2).get("left_out"))

    def test_older_run_that_fails_after_a_later_one_deployed(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.report(200, tip, "2026-12-02T18:00:00Z")
        for result in ("tests", "failed"):
            self.report(100, tip, "2026-12-02T19:00:00Z", result=result)
            self.assertFalse(self.data(1)["failed"])
            self.assertIn("✅ Deployed", self.text(1))

    def test_older_run_that_deploys_after_a_later_one_failed(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.report(100, tip, "2026-12-02T18:00:00Z", result="tests")
        self.report(200, tip, "2026-12-02T19:00:00Z", result="tests")
        self.report(100, tip, "2026-12-02T20:00:00Z")
        self.assertIn("✅ Deployed", self.text(1))

    def test_failed_run_that_is_run_again_after_it_was_left_out(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.report(100, tip, "2026-12-02T18:00:00Z", result="tests")
        self.report(200, self.revert(tip), "2026-12-02T19:00:00Z")
        text = self.text(1)
        self.report(100, tip, "2026-12-02T20:00:00Z", result="tests")
        self.assertEqual(self.text(1), text)

    def test_merged_during_a_report(self):
        head, = self.labeled(1)
        tip = self.scheduled_stage()
        self.scheduled_deploy(tip)
        second = self.scheduled_stage("2027-01-02T10:00:00Z")
        fetch, calls = staging.fetch_staging, []
        def merge_meanwhile(cfg):
            if not calls:
                calls.append(True)
                self.gh.prs[1].update(open=False, merged_at="2027-01-02T10:30:00Z")
                self.record(self.event(1, "closed", merged=True))
            return fetch(cfg)
        with mock.patch.object(staging, "fetch_staging", merge_meanwhile):
            self.scheduled_deploy(second, "2027-01-02T11:00:00Z", previous=tip)
        self.scheduled_stage("2027-02-02T10:00:00Z")
        self.assertEqual([period["sha"] for period in self.data(1)["history"]], [head])
        self.assertFalse(self.data(1)["deployed"])

    def test_repeated_report_after_a_merge(self):
        head, = self.labeled(1)
        tip = self.scheduled_stage()
        self.scheduled_deploy(tip)
        self.gh.prs[1].update(open=False, merged_at="2026-12-02T18:30:00Z")
        self.handle(self.event(1, "closed", merged=True))
        merged = self.text(1)
        self.scheduled_deploy(tip, "2026-12-02T20:00:00Z")
        self.assertEqual(self.text(1), merged)
        self.scheduled_stage("2027-01-02T10:00:00Z")
        self.assertEqual([period["sha"] for period in self.data(1)["history"]], [head])

    def test_label_removed_after_a_push_to_a_branch_deployed_by_hand(self):
        head, = self.labeled(1)
        self.push_by_hand(head)
        self.scheduled_deploy(head)
        self.assertEqual(self.data(1)["deployed"]["sha"], head)
        self.push(1, "1.txt", "more")
        self.handle(self.event(1, "synchronize", "author1"))
        self.handle(self.drop_label(1))
        next_tip = self.scheduled_stage("2027-01-02T10:00:00Z")
        self.scheduled_deploy(next_tip, "2027-01-02T11:00:00Z", previous=head)
        self.assertFalse(self.data(1)["deployed"])
        self.assertIn("🧪 Tested in FAF Beta", self.text(1))

    def test_return_to_develop_saved_after_a_later_removal(self):
        def base(name):
            old, self.gh.prs[1]["base"] = self.gh.prs[1]["base"], name
            return self.event(1, "edited", changes={"base": {"ref": {"from": old}}})
        self.labeled(1)
        self.handle(base("other"))
        returned, ask = base("develop"), self.gh.pull_request
        def away_meanwhile(pr):
            # Between the question for the current state and the write
            answer = ask(pr)
            self.gh.pull_request = ask
            self.record(base("other"))
            return answer
        self.gh.pull_request = away_meanwhile
        self.record(returned)
        self.assertTrue(self.data(1)["labeled"])
        self.check(returned)
        self.assertFalse(self.data(1)["labeled"])
        self.assertFalse(self.data(1)["checking"])

    def test_label_removed_and_taken_out_by_hand(self):
        for take_out in (self.revert, lambda tip: self.push_by_hand(run("rev-parse", "origin/develop", cwd=self.repo))):
            with self.subTest(take_out):
                n = len(self.gh.prs) + 1
                self.labeled(n)
                tip = self.scheduled_stage()
                self.handle(self.drop_label(n))
                self.scheduled_deploy(take_out(tip))
                self.assertIn("🧪 Not deployed to FAF Beta before this pull request was removed from staging", self.text(n))
                self.started("deploy", "2026-11-02T02:09:48Z")

    def test_removal_of_a_left_out_pull_request_whose_job_failed(self):
        for n in (1, 2):
            self.open(n, "a.txt")
            self.handle(self.add_label(n))
        self.scheduled_deploy(self.scheduled_stage())
        self.drop_label(2)
        self.scheduled_stage("2027-01-02T10:00:00Z")
        self.assertIn("🧪 Not deployed", self.text(2))

    def test_left_out_pull_request_that_lost_its_label_is_not_mentioned(self):
        for n in (1, 2):
            self.open(n, "a.txt")
            self.handle(self.add_label(n))
        tip = self.scheduled_stage()
        self.drop_label(2)
        self.scheduled_deploy(tip)
        self.assertFalse(self.data(2).get("left_out"))

    def test_deployment_whose_report_was_lost(self):
        self.labeled(1)
        self.scheduled_deploy(self.scheduled_stage())
        self.handle(self.drop_label(1))
        lost = self.scheduled_stage("2027-01-02T10:00:00Z")
        self.scheduled_deploy(self.scheduled_stage("2027-02-02T10:00:00Z"), "2027-02-02T11:00:00Z", previous=lost)
        self.assertIn("🧪 Tested in FAF Beta", self.text(1))

    def test_outdated_comments_can_not_be_listed(self):
        self.gh.unreachable.add("recent comments")
        head, = self.labeled(1)
        self.scheduled_deploy(self.scheduled_stage())
        self.assertEqual(self.data(1)["deployed"]["sha"], head)

    def test_deployed_after_the_merge_by_the_old_script(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.scheduled_deploy(tip)
        self.gh.prs[1].update(open=False, labels=[], merged_at="2026-12-10T10:00:00Z")
        comment = self.comment(1)
        self.gh.stored[comment["id"]]["body"] = comment["body"].replace('"labeled":true', '"labeled":false,"final":"merged"')
        self.assertEqual(self.data(1)["final"], "merged")
        self.scheduled_stage("2027-01-02T10:00:00Z")
        self.assertIn("🧪 Tested in FAF Beta", self.text(1))
        self.assertEqual(self.data(1)["history"][0]["to"], "2026-12-10T10:00:00Z")

    def test_label_removed_then_merged_after_the_stage_run(self):
        self.labeled(1)
        tip = self.scheduled_stage()
        self.handle(self.drop_label(1))
        self.gh.prs[1].update(open=False, merged_at=staging.iso(staging.now()))
        self.handle(self.event(1, "closed", merged=True))
        self.scheduled_deploy(tip)
        self.assertIn("🧪 Not deployed to FAF Beta before this pull request was merged", self.text(1))

    def test_reason_of_an_older_stage_run_without_staged_commits(self):
        self.open(1, "base.txt")
        run("switch", "--quiet", "develop", cwd=self.repo)
        self.commit("base.txt", "changed")
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.handle(self.add_label(1))
        self.scheduled_stage()
        self.assertEqual(self.data(1)["staged"]["state"], "conflict")
        run("switch", "--quiet", "develop", cwd=self.repo)
        tip = self.push_by_hand(self.commit("other.txt", "newer"))
        run("push", "--quiet", "origin", "develop", cwd=self.repo)
        self.scheduled_deploy(tip)
        self.assertEqual(self.data(1)["left_out"]["reason"], "it was not on the staging branch")

    def test_stage_run_during_a_report(self):
        self.labeled(1)
        first = self.stage_labeled()
        self.at("2026-12-02T17:10:00Z")
        self.started("stage", "2026-12-02T17:10:00Z")
        listing, staged = self.gh.list_prs, []
        def stage_meanwhile(label):
            self.gh.list_prs = listing
            self.push(1, "1.txt", "more")
            self.gh.readers.clear()
            self.wait()
            self.check(mode="stage")
            staged.append(self.data(1)["staged"])
            return listing(label)
        self.gh.list_prs = stage_meanwhile
        self.deploy(first)
        self.assertEqual(self.data(1)["staged"], staged[0])
        self.assertEqual(staged[0]["sha"], self.gh.prs[1]["head"])

    def test_stage_run_whose_write_is_lost(self):
        self.open(1, "a.txt")
        self.open(2, "a.txt")
        for n in (1, 2):
            self.handle(self.add_label(n))
        self.at("2026-12-02T17:10:00Z")
        before, save, lost = self.comment(2)["body"], staging.Status.save, []
        def overwritten(status, updates, notify=None):
            url = save(status, updates, notify)
            if status.pr == 2 and not lost:
                lost.append(True)
                self.gh.stored[self.comment(2)["id"]]["body"] = before
            return url
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", "origin/develop", cwd=self.repo)
        with mock.patch.object(staging.Status, "save", overwritten), mock.patch.object(staging, "GitHub", lambda: self.gh), quiet():
            staging.main(["stage", CONFIG["branch"], "--push"])
        self.assertEqual(self.data(2)["staged"]["state"], "conflict")


if __name__ == "__main__":
    unittest.main()
