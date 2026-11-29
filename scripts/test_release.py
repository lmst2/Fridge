"""Release packaging and upload checks; no test contacts the Mod Portal."""

import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

import requests

import release


def response(payload, status=200):
    result = Mock()
    result.status_code = status
    result.ok = status < 400
    result.json.return_value = payload
    return result


class ReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        cls.output = Path(cls.work.name)
        cls.info = json.loads((release.ROOT / "info.json").read_text(encoding="utf-8"))
        cls.version = cls.info["version"]
        cls.name = cls.info["name"]
        cls.changelog = (release.ROOT / "changelog.txt").read_text(encoding="utf-8")
        cls.archive = release.prepare(output=cls.output, expected_version=cls.version)

    @classmethod
    def tearDownClass(cls):
        cls.work.cleanup()

    def test_archive_contents_and_reproducibility(self):
        folder = f"{self.name}_{self.version}/"
        with zipfile.ZipFile(self.archive) as bundle:
            self.assertIsNone(bundle.testzip())
            paths = [member.removeprefix(folder) for member in bundle.namelist()]
            self.assertTrue(all(member.startswith(folder) for member in bundle.namelist()))
            self.assertTrue(release.ROOT_FILES.issubset(paths))
            self.assertIn("tests/preservation.lua", paths)
            self.assertTrue(all(p in release.ROOT_FILES or p.split("/")[0] in release.RUNTIME_DIRS
                                for p in paths))
            for member, path in zip(bundle.namelist(), paths):
                self.assertEqual(bundle.read(member), (release.ROOT / path).read_bytes())

        before = self.archive.read_bytes()
        release.prepare(output=self.output, expected_version=self.version)
        self.assertEqual(self.archive.read_bytes(), before)
        self.assertTrue((self.output / "release-notes.md").read_text(encoding="utf-8").strip())

    def test_version_must_match_metadata(self):
        with self.assertRaisesRegex(ValueError, "does not match info.json"):
            release.release_info(self.info, self.changelog, "999.999.999")

    def test_changelog_must_match_metadata(self):
        with self.assertRaisesRegex(ValueError, "newest changelog"):
            release.release_info(self.info, self.changelog.replace(
                f"Version: {self.version}", "Version: 999.999.999", 1))

    @patch.dict(os.environ, {release.KEY_NAME: "test-key"})
    @patch("requests.post")
    @patch("requests.get")
    def test_upload_existing_version(self, get, post):
        get.return_value = response({"releases": [{
            "version": self.version, "sha1": hashlib.sha1(self.archive.read_bytes()).hexdigest(),
        }]})
        release.upload(self.archive, self.version)
        post.assert_not_called()

    @patch("requests.post")
    @patch("requests.get")
    def test_reject_different_zip_for_existing_version(self, get, post):
        get.return_value = response({"releases": [{"version": self.version, "sha1": "different"}]})
        with self.assertRaisesRegex(ValueError, "already exists with a different ZIP"):
            release.upload(self.archive, self.version)
        post.assert_not_called()

    @patch("requests.post")
    @patch("requests.get")
    def test_reject_older_version(self, get, post):
        major = int(self.version.split(".")[0]) + 1
        get.return_value = response({"releases": [{"version": f"{major}.0.0", "sha1": "different"}]})
        with self.assertRaisesRegex(ValueError, "newer version"):
            release.upload(self.archive, self.version)
        post.assert_not_called()

    @patch.dict(os.environ, {release.KEY_NAME: ""})
    @patch("requests.post")
    @patch("requests.get")
    def test_missing_key_stops_upload(self, get, post):
        get.return_value = response({"releases": []})
        with self.assertRaisesRegex(ValueError, "Missing FACTORIO"):
            release.upload(self.archive, self.version)
        post.assert_not_called()

    @patch.dict(os.environ, {release.KEY_NAME: "test-key"})
    @patch("requests.post")
    @patch("requests.get")
    def test_upload_exact_artifact(self, get, post):
        get.return_value = response({"releases": []})
        url = "https://mods.factorio.com/upload/test"

        def send(endpoint, **kwargs):
            if endpoint.endswith("/init_upload"):
                self.assertEqual(kwargs["headers"]["Authorization"], "Bearer test-key")
                self.assertEqual(kwargs["files"]["mod"], (None, self.name))
                return response({"upload_url": url})
            self.assertEqual(endpoint, url)
            self.assertNotIn("headers", kwargs)
            filename, stream, content_type = kwargs["files"]["file"]
            self.assertEqual(filename, self.archive.name)
            self.assertEqual(content_type, "application/zip")
            self.assertEqual(stream.read(), self.archive.read_bytes())
            return response({"success": True})

        post.side_effect = send
        release.upload(self.archive, self.version)
        self.assertEqual(post.call_count, 2)

    @patch.dict(os.environ, {release.KEY_NAME: "test-key"})
    @patch("requests.post")
    @patch("requests.get")
    def test_upload_error_stops_release(self, get, post):
        get.return_value = response({"releases": []})
        post.side_effect = [
            response({"upload_url": "https://mods.factorio.com/upload/test"}),
            response({"error": "InvalidModUpload"}, 400),
        ]
        with self.assertRaisesRegex(ValueError, "InvalidModUpload"):
            release.upload(self.archive, self.version)

    @patch.dict(os.environ, {release.KEY_NAME: "test-key"})
    @patch("requests.post")
    @patch("requests.get")
    def test_transport_failure_does_not_print_upload_url(self, get, post):
        get.return_value = response({"releases": []})
        post.side_effect = [
            response({"upload_url": "https://mods.factorio.com/upload/test"}),
            requests.Timeout("temporary upload URL"),
        ]
        with self.assertRaisesRegex(ValueError, "^Mod Portal request failed"):
            release.upload(self.archive, self.version)


if __name__ == "__main__":
    unittest.main()
