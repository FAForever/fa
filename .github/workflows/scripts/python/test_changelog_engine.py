"""Tests of changelog_engine.py. Run with `python -m unittest test_changelog_engine`
in this directory. The releases of the engine are replaced by fakes; the last
test combines the notes with snippets using `changelog-combine.sh` itself."""

import contextlib
import io
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import changelog_engine as engine  # noqa: E402

COMBINE = Path(__file__).resolve().parent.parent / "bash" / "changelog-combine.sh"
SECTIONS = Path(__file__).resolve().parents[4] / "changelog" / "snippets" / "sections"


def release(name, published, notes=None):
    return {
        "name": name,
        "url": f"https://github.com/FAForever/scfa-re/releases/tag/{name}",
        "published": published,
        "assets": [{"name": engine.NOTES_FILE, "id": 1}],
        "notes": notes,
    }


def names(selected):
    return [entry["name"] for _, entry in selected]


def summary(category, *notes):
    return {"summary": [{"category": category, "notes": list(notes)}]}


RELEASES = [
    release("fafdevelop_2026.12.005_1", "2026-12-24"),
    release("fafbeta_2026.12.005_2", "2026-12-25"),
    release("fafdevelop_2026.12.010_3", "2026-12-30"),
    release("fafdevelop_2027.01.002_4", "2027-01-05"),
]


class SelectReleasesTest(unittest.TestCase):

    def test_faf_has_the_engine_of_faf_develop(self):
        expected = ["fafdevelop_2026.12.005_1", "fafdevelop_2026.12.010_3", "fafdevelop_2027.01.002_4"]
        self.assertEqual(names(engine.select_releases(RELEASES, "fafdevelop", set())), expected)
        self.assertEqual(names(engine.select_releases(RELEASES, "faf", set())), expected)

    def test_beta_stops_at_its_own_engine_version(self):
        self.assertEqual(names(engine.select_releases(RELEASES, "fafbeta", set())), ["fafbeta_2026.12.005_2"])

    def test_beta_includes_versions_that_only_develop_had(self):
        releases = [*RELEASES, release("fafbeta_2026.12.010_5", "2027-01-06")]
        self.assertEqual(names(engine.select_releases(releases, "fafbeta", set())),
                         ["fafbeta_2026.12.005_2", "fafbeta_2026.12.010_5"])
        releases = [entry for entry in releases if entry["name"] != "fafbeta_2026.12.005_2"]
        self.assertEqual(names(engine.select_releases(releases, "fafbeta", set())),
                         ["fafdevelop_2026.12.005_1", "fafbeta_2026.12.010_5"])

    def test_develop_includes_versions_that_only_beta_had(self):
        releases = [*RELEASES, release("fafbeta_2026.12.007_5", "2026-12-26")]
        self.assertIn("fafbeta_2026.12.007_5", names(engine.select_releases(releases, "fafdevelop", set())))

    def test_versions_of_an_earlier_patch_are_left_out(self):
        self.assertEqual(names(engine.select_releases(RELEASES, "faf", {"2026.12.005", "2026.12.010"})),
                         ["fafdevelop_2027.01.002_4"])

    def test_a_roll_back_removes_the_later_versions(self):
        releases = [*RELEASES, release("fafdevelop_2026.12.010_6", "2027-01-07")]
        self.assertEqual(names(engine.select_releases(releases, "fafdevelop", set())),
                         ["fafdevelop_2026.12.005_1", "fafdevelop_2026.12.010_6"])

    def test_versions_compare_as_numbers(self):
        releases = [release("fafdevelop_2026.12.1000_2", "2026-12-31"), release("fafdevelop_2026.12.999_1", "2026-12-30")]
        self.assertEqual(names(engine.select_releases(releases, "fafdevelop", set())),
                         ["fafdevelop_2026.12.999_1", "fafdevelop_2026.12.1000_2"])

    def test_no_engine_and_other_releases(self):
        releases = [release("2026.12.005", "2026-12-24"), release("fafdevelop_b8f962b5", "2026-12-24"),
                    release("fafdevelop_2026.12.005_1", None)]
        for deployment in engine.ENGINE_OF:
            self.assertEqual(engine.select_releases(releases, deployment, set()), [])


class CollectTest(unittest.TestCase):

    def collect(self, *releases):
        selected = [(engine.RELEASE_NAME.fullmatch(entry["name"])[2], entry) for entry in releases]
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            lines, links = engine.collect(selected, read=lambda entry: entry["notes"])
        return lines, [version for version, _ in links], output.getvalue()

    def test_categories_become_snippet_types(self):
        categories = ["Bug Fixes", "Balance", "Features", "Graphics", "AI", "Performance", "Other Changes", "Sound"]
        notes = {"summary": [{"category": category, "notes": [category]} for category in categories]}
        lines, _, _ = self.collect(release("fafdevelop_2026.12.005_1", "", notes))
        self.assertEqual(lines["fix"], ["- Bug Fixes (engine 2026.12.005)."])
        self.assertEqual(lines["other"], ["- Other Changes (engine 2026.12.005).", "- Sound (engine 2026.12.005)."])
        self.assertEqual(sorted(lines), ["ai", "balance", "features", "fix", "graphics", "other", "performance"])

    def test_a_note_is_one_line_with_the_version_before_the_full_stop(self):
        lines, _, _ = self.collect(release("fafdevelop_2026.12.005_1", "", summary("AI", "Caf\u00e9:\n  100 % done.")))
        self.assertEqual(lines["ai"], ["- Caf\u00e9: 100 % done (engine 2026.12.005)."])

    def test_unreadable_notes_do_not_affect_other_releases(self):
        lines, versions, output = self.collect(
            release("fafdevelop_2026.12.005_1", "", None),
            release("fafdevelop_2026.12.006_2", "", {"summary": [{"notes": ["No category."]}]}),
            release("fafdevelop_2026.12.007_3", "", {"summary": [{"category": "AI", "notes": None}]}),
            release("fafdevelop_2026.12.008_4", "", summary("AI", "Good.")),
        )
        self.assertEqual(lines, {"ai": ["- Good (engine 2026.12.008)."]})
        self.assertEqual(versions, ["2026.12.008"])
        self.assertEqual(output.count("::warning"), 2)

    def test_a_release_with_an_empty_summary_is_still_linked(self):
        lines, versions, _ = self.collect(release("fafdevelop_2026.12.005_1", "", {"summary": []}))
        self.assertEqual((lines, versions), ({}, ["2026.12.005"]))


class FailureTest(unittest.TestCase):

    def test_a_failing_gh_is_a_warning(self):
        failures = {
            "HTTP 502": subprocess.CalledProcessError(1, "gh", stderr="error\nHTTP 502\n"),
            "CalledProcessError": subprocess.CalledProcessError(1, "gh", stderr=" \n"),
            "TimeoutExpired": subprocess.TimeoutExpired("gh", engine.GH_TIMEOUT),
            "No such file": FileNotFoundError("No such file: gh"),
        }
        for expected, failure in failures.items():
            output = io.StringIO()
            with (self.subTest(expected), contextlib.redirect_stdout(output),
                  mock.patch.object(sys, "argv", ["changelog_engine.py", "faf"]),
                  mock.patch.object(engine.subprocess, "run", side_effect=failure)):
                engine.main()
            self.assertIn("::warning", output.getvalue())
            self.assertIn(expected, output.getvalue())

    def test_a_failure_of_one_release_keeps_the_others(self):
        good = release("fafdevelop_2026.12.006_2", "", summary("AI", "Good."))
        for failure in (subprocess.TimeoutExpired("gh", engine.GH_TIMEOUT), FileNotFoundError("No such file: gh")):
            read = mock.Mock(side_effect=[failure, good["notes"]])
            output = io.StringIO()
            with self.subTest(repr(failure)), contextlib.redirect_stdout(output):
                lines, _ = engine.collect([("2026.12.005", release("fafdevelop_2026.12.005_1", "")),
                                           ("2026.12.006", good)], read=read)
                self.assertEqual(lines, {"ai": ["- Good (engine 2026.12.006)."]})
                self.assertIn("::warning", output.getvalue())


class ChangelogTest(unittest.TestCase):

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp = Path(self._tmp.name)
        self.snippets, self.posts = self.tmp / "changelog" / "snippets", self.tmp / "docs" / "_posts"
        self.posts.mkdir(parents=True)
        shutil.copytree(SECTIONS, self.snippets / "sections")

    def combine(self):
        subprocess.run([shutil.which("bash"), COMBINE.as_posix(), "changelog-faf"], cwd=self.snippets, check=True, capture_output=True)
        output = self.snippets / "changelog-faf.md"
        return output.read_text(encoding="utf-8") if output.exists() else None

    def write(self, releases):
        selected = engine.select_releases(releases, "faf", engine.released_versions(self.posts))
        engine.write_snippets(self.snippets, *engine.collect(selected, read=lambda entry: entry["notes"]))

    def test_notes_follow_the_snippets_and_are_in_one_patch_only(self):
        first = release("fafdevelop_2026.12.005_1", "2026-12-24", summary("Bug Fixes", "Fix the engine."))
        second = release("fafdevelop_2026.12.006_2", "2026-12-31", summary("Performance", "Faster."))
        (self.snippets / "fix.7374.md").write_text("- Fix a unit (#7374).\n", encoding="utf-8")

        self.write([first])
        changelog = self.combine()
        self.assertIn("## Bug fixes\n\n- Fix a unit (#7374).\n\n- Fix the engine (engine 2026.12.005).\n", changelog)
        self.assertTrue(changelog.rstrip().endswith(f"- [2026.12.005]({first['url']})"), changelog)

        # The release of a patch adds the changelog to the posts and deletes the snippets
        (self.posts / "2026-12-28-3842.md").write_text(changelog, encoding="utf-8")
        for snippet in self.snippets.glob("*.md"):
            snippet.unlink()

        self.write([first, second])
        changelog = self.combine()
        self.assertNotIn("Fix the engine", changelog)
        self.assertNotIn("2026.12.005", changelog)
        self.assertIn("## Performance\n\n- Faster (engine 2026.12.006).\n", changelog)

    def test_without_engine_notes_nothing_is_added(self):
        self.write([])
        self.assertIsNone(self.combine())
        (self.snippets / "fix.7374.md").write_text("- Fix a unit (#7374).\n", encoding="utf-8")
        self.assertNotIn("Engine", self.combine())


if __name__ == "__main__":
    unittest.main()
