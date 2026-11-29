"""Exercise release preparation against temporary Git histories, without publishing."""

from datetime import date
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

from prepare_release import SEPARATOR, latest_portal_version, next_version, prepare_next
from release import release_info


PREVIOUS = "1.2.3"
DATE = date(2026, 11, 29)
OLD_CHANGELOG = f"{SEPARATOR}\nVersion: {PREVIOUS}\nDate: 2026-11-01\n  Changes:\n    - Previous release.\n"


class PrepareReleaseTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Release test")
        self.git("config", "user.email", "release-test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.write("info.json", json.dumps({
            "name": "pyColdChainLogistics", "version": PREVIOUS, "factorio_version": "2.1",
        }, indent=2) + "\n")
        self.write("changelog.txt", OLD_CHANGELOG)
        self.write("control.lua", "-- previous release\n")
        self.commit("Previous release")
        self.git("tag", f"v{PREVIOUS}")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root,
                                       stderr=subprocess.STDOUT, text=True).strip()

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content, encoding="utf-8")

    def commit(self, title):
        self.git("add", ".")
        self.git("commit", "-m", title)

    def test_semantic_version_bumps(self):
        self.assertEqual(next_version(PREVIOUS, "patch"), "1.2.4")
        self.assertEqual(next_version(PREVIOUS, "minor"), "1.3.0")
        self.assertEqual(next_version(PREVIOUS, "major"), "2.0.0")

    def test_changelog_from_player_facing_commits(self):
        self.write("control.lua", "-- new fridge\n")
        self.commit("Add refrigeration upgrade (#21)")
        self.write("script/executor.lua", "-- fix")
        self.write("tests/runtime.lua", "-- regression")
        self.commit("fix: preserve warehouse energy (#22)")
        self.write("script/executor.lua", "-- speedup")
        self.commit("perf: reduce scheduler overhead (#23)")
        self.write("locale/en/base.cfg", "[item-name]\nfoo=Bar\n")
        self.commit("Improve translations (#24)")
        self.write("README.md", "Documentation")
        self.commit("Document testing (#25)")
        self.write("tests/runtime.lua", "-- more tests")
        self.commit("Expand test coverage (#26)")

        self.assertEqual(prepare_next(self.root, "minor", PREVIOUS, DATE), "1.3.0")
        info = json.loads((self.root / "info.json").read_text())
        changelog = (self.root / "changelog.txt").read_text()
        self.assertEqual(release_info(info, changelog)[:2], ("pyColdChainLogistics", "1.3.0"))
        self.assertTrue(changelog.endswith(OLD_CHANGELOG))
        generated = changelog[:-len(OLD_CHANGELOG)]
        self.assertIn("Date: 2026-11-29", generated)
        self.assertIn("Features:\n    - Add refrigeration upgrade.", generated)
        self.assertIn("Changes:\n    - Improve translations.", generated)
        self.assertIn("Optimizations:\n    - Reduce scheduler overhead.", generated)
        self.assertIn("Bugfixes:\n    - Preserve warehouse energy.", generated)
        self.assertNotIn("Document testing", generated)
        self.assertNotIn("Expand test coverage", generated)

    def test_pending_release_is_preserved(self):
        before = [(self.root / path).read_bytes() for path in ("info.json", "changelog.txt")]
        self.assertEqual(prepare_next(self.root, "major", "1.2.2", DATE), PREVIOUS)
        self.assertEqual(before, [(self.root / path).read_bytes() for path in ("info.json", "changelog.txt")])

    def test_portal_ahead_fails_without_edits(self):
        with self.assertRaisesRegex(ValueError, "older than"):
            prepare_next(self.root, "patch", "1.3.0", DATE)
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_no_runtime_changes_fails_without_edits(self):
        self.write("README.md", "Documentation")
        self.commit("Update documentation")
        with self.assertRaisesRegex(ValueError, "No player-facing changes"):
            prepare_next(self.root, "patch", PREVIOUS, DATE)
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_manual_release_uses_version_introduction_commit(self):
        self.git("tag", "-d", f"v{PREVIOUS}")
        self.write("control.lua", "-- fix")
        self.commit("Fix preservation")
        info = json.loads((self.root / "info.json").read_text())
        info["dependencies"] = ["base >= 2.1.2"]
        self.write("info.json", json.dumps(info, indent=2) + "\n")
        self.commit("Adjust dependencies")
        prepare_next(self.root, "patch", PREVIOUS, DATE)
        changelog = (self.root / "changelog.txt").read_text()
        self.assertIn("Fix preservation.", changelog)
        self.assertIn("Adjust dependencies.", changelog)

    def test_tag_excludes_changes_before_the_actual_release(self):
        self.git("tag", "-d", f"v{PREVIOUS}")
        self.write("control.lua", "-- changes already published")
        self.commit("Fix already released")
        self.git("tag", f"v{PREVIOUS}")
        self.write("control.lua", "-- next change")
        self.commit("Fix upcoming")
        prepare_next(self.root, "patch", PREVIOUS, DATE)
        changelog = (self.root / "changelog.txt").read_text()
        self.assertNotIn("Fix already released", changelog)
        self.assertIn("Fix upcoming.", changelog)

    @patch("prepare_release.requests.get")
    def test_portal_latest_version_is_numeric(self, get):
        response = Mock(status_code=200)
        response.json.return_value = {"releases": [
            {"version": "1.2.9"}, {"version": "0.4.0"}, {"version": "1.2.10"},
        ]}
        get.return_value = response
        self.assertEqual(latest_portal_version("pyColdChainLogistics"), "1.2.10")


if __name__ == "__main__":
    unittest.main()
