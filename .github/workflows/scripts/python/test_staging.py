"""Tests of staging.py. Run with `python -m unittest test_staging` in this
directory. GitHub is replaced by a fake; the pull requests are staged by
`staging.py stage` itself in a scratch clone of a scratch origin."""

import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import staging  # noqa: E402

CONFIG = staging.load_config()[0]


def run(*args, cwd):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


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

    def pr_labels(self, pr):
        return [CONFIG["label"]]


class StagedPrsTest(unittest.TestCase):

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        tmp = Path(self._tmp.name)
        self.origin, self.repo = tmp / "origin.git", tmp / "clone"
        self.saved = []

        # Status comments are printed instead of written, also in GitHub Actions
        self._env = {k: os.environ.pop(k) for k in ("GITHUB_STEP_SUMMARY",) if k in os.environ}
        self._live, staging.LIVE = staging.LIVE, False
        self._save = staging.Status.save
        test = self

        def save(status, updates, notify=None):
            test.saved.append((status.pr, dict(updates)))
            return self._save(status, updates, notify)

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

    def commit(self, path, text, message=None):
        (self.repo / path).write_text(text, encoding="utf-8")
        run("add", path, cwd=self.repo)
        run("commit", "--quiet", "-m", message or f"Change {path}", cwd=self.repo)
        return run("rev-parse", "HEAD", cwd=self.repo)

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
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            staging.check(FakeGitHub(prs), CONFIG, "stage", push=True)
        return run("rev-parse", "HEAD", cwd=self.repo)

    def push_by_hand(self, path):
        """A commit pushed on top of the staging branch"""
        run("fetch", "--quiet", "origin", cwd=self.repo)
        run("switch", "--quiet", "--detach", f"origin/{CONFIG['branch']}", cwd=self.repo)
        sha = self.commit(path, "by hand", "Cherry-picked by hand")
        run("push", "--quiet", "origin", f"HEAD:{CONFIG['branch']}", cwd=self.repo)
        return sha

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
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            staging.deploy(FakeGitHub(prs), CONFIG, "success", tip, "d" * 40, "", "")
        deployed = [updates for pr, updates in self.saved if pr == 1 and "deployed" in updates]
        self.assertEqual(len(deployed), 1)
        self.assertIsNotNone(deployed[0]["deployed"], "recorded as not deployed")
        self.assertEqual(deployed[0]["deployed"]["sha"], a["head"])
        self.assertIsNone(deployed[0]["left_out"])


if __name__ == "__main__":
    unittest.main()
