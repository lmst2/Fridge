#!/usr/bin/env python3
"""Prepare the Factorio release archive and optionally upload it to the Mod Portal."""

import argparse
from datetime import date
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import urlparse
import zipfile


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "build" / "release"
PORTAL = "https://mods.factorio.com"
KEY_NAME = "FACTORIO_MOD_PORTAL_UPLOAD_API_KEY"
ROOT_FILES = {
    "info.json", "changelog.txt", "LICENSE.txt", "thumbnail.png",
    "settings.lua", "data.lua", "data-final-fixes.lua", "control.lua",
}
# The runtime loads tests only when the optional test fixtures are enabled.
RUNTIME_DIRS = {"compatibility", "graphics", "locale", "migrations", "script", "tests"}
VERSION_PATTERN = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")


def release_info(info, changelog, expected_version=None):
    name = info["name"]
    version = info["version"]
    if name != "pyColdChainLogistics" or not VERSION_PATTERN.fullmatch(version):
        raise ValueError("Invalid mod name or version in info.json")
    if expected_version is not None and expected_version != version:
        raise ValueError(f"Requested version {expected_version} does not match info.json ({version})")

    # Use the first, newest Factorio changelog entry as the GitHub release notes.
    sections = re.split(r"(?m)^-{3,}\s*$", changelog.strip())
    entries = [section.strip() for section in sections if section.strip()]
    lines = entries[0].splitlines() if entries else []
    if len(lines) < 4 or lines[0] != f"Version: {version}" or not lines[1].startswith("Date: "):
        raise ValueError(f"The newest changelog entry must describe version {version}")
    date.fromisoformat(lines[1][len("Date: "):])
    if not any(line.startswith("    - ") for line in lines[2:]):
        raise ValueError("The release changelog does not contain any changes")

    notes = []
    for line in lines[2:]:
        if line.startswith("  ") and not line.startswith("    "):
            notes.append("### " + line.strip().rstrip(":"))
            notes.append("")
        elif line.startswith("    - "):
            notes.append(line.strip())
        elif line.strip():
            notes.append("  " + line.strip())
    return name, version, "\n".join(notes) + "\n"


def prepare(root=ROOT, output=OUTPUT, expected_version=None):
    info = json.loads((root / "info.json").read_text(encoding="utf-8"))
    changelog = (root / "changelog.txt").read_text(encoding="utf-8")
    name, version, notes = release_info(info, changelog, expected_version)

    tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode("utf-8").split("\0")
    paths = sorted(p for p in tracked if p in ROOT_FILES or p.split("/")[0] in RUNTIME_DIRS)
    if not ROOT_FILES.issubset(paths):
        raise ValueError("Required runtime files are missing from the Git index")
    for path in paths:
        source = root / path
        if not source.is_file() or source.is_symlink():
            raise ValueError(f"Missing or non-regular runtime file: {path}")

    output.mkdir(parents=True, exist_ok=True)
    folder = f"{name}_{version}"
    archive = output / f"{folder}.zip"
    # Stable ordering, timestamps and file permissions make repeated builds
    # from the same checkout produce the same ZIP, including after a retry.
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as bundle:
        for path in paths:
            member = zipfile.ZipInfo(f"{folder}/{path}", (1980, 1, 1, 0, 0, 0))
            member.create_system = 3
            member.external_attr = 0o100644 << 16
            bundle.writestr(member, (root / path).read_bytes(),
                            compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(archive) as bundle:
        if bundle.testzip() is not None or bundle.namelist() != [f"{folder}/{p}" for p in paths]:
            raise ValueError("Release archive failed validation")
    (output / "release-notes.md").write_text(notes, encoding="utf-8")
    print(f"Prepared {archive.name} ({len(paths)} files, {archive.stat().st_size:,} bytes)")
    print(f"SHA-256: {hashlib.sha256(archive.read_bytes()).hexdigest()}")
    return archive


def portal_response(response, step):
    # Never print request headers or the temporary upload URL in an error.
    try:
        payload = response.json()
    except ValueError:
        raise ValueError(f"{step} returned invalid JSON (HTTP {response.status_code})") from None
    if not 200 <= response.status_code < 300 or not isinstance(payload, dict) or payload.get("error"):
        error = payload.get("error", "request failed") if isinstance(payload, dict) else "invalid response"
        raise ValueError(f"{step} failed (HTTP {response.status_code}): {error}")
    return payload


def upload(archive, expected_version=None):
    import requests

    # Verify the archive itself; publishing never rebuilds the preview package.
    with zipfile.ZipFile(archive) as bundle:
        if bundle.testzip() is not None:
            raise ValueError("Corrupt release archive")
        roots = {path.split("/")[0] for path in bundle.namelist()}
        if len(roots) != 1:
            raise ValueError("Release archive must contain exactly one mod directory")
        folder = roots.pop()
        info = json.loads(bundle.read(f"{folder}/info.json"))
        changelog = bundle.read(f"{folder}/changelog.txt").decode("utf-8")
    name, version, _ = release_info(info, changelog, expected_version)
    if folder != f"{name}_{version}" or archive.name != f"{folder}.zip":
        raise ValueError("Release archive name does not match info.json")

    # An interrupted release can be retried without uploading an existing
    # version again. Never silently accept a different archive for that version.
    digest = hashlib.sha1(archive.read_bytes()).hexdigest()
    try:
        releases = portal_response(requests.get(f"{PORTAL}/api/mods/{name}", timeout=30),
                                   "Mod Portal version check")["releases"]
        for release in releases:
            if release["version"] == version:
                if release.get("sha1") != digest:
                    raise ValueError(f"Mod Portal version {version} already exists with a different ZIP")
                print(f"Mod Portal already has the identical {version} ZIP; skipping upload")
                return
        if any(tuple(map(int, release["version"].split("."))) > tuple(map(int, version.split(".")))
               for release in releases):
            raise ValueError(f"Mod Portal already has a newer version than {version}")

        key = os.environ.get(KEY_NAME)
        if not key:
            raise ValueError(f"Missing {KEY_NAME}; create an Upload Mods API key first")
        initial = portal_response(requests.post(
            f"{PORTAL}/api/v2/mods/releases/init_upload",
            headers={"Authorization": f"Bearer {key}"},
            files={"mod": (None, name)}, timeout=30, allow_redirects=False,
        ), "Initialise upload")
        url = urlparse(initial["upload_url"])
        if url.scheme != "https" or not url.hostname or url.username or url.password:
            raise ValueError("Mod Portal returned an invalid upload URL")
        with archive.open("rb") as file:
            result = portal_response(requests.post(
                initial["upload_url"], files={"file": (archive.name, file, "application/zip")},
                timeout=180, allow_redirects=False,
            ), "Upload release")
        if result.get("success") is not True:
            raise ValueError("Mod Portal did not confirm the upload")
    except requests.RequestException:
        raise ValueError("Mod Portal request failed; check the portal before retrying") from None
    print(f"Mod Portal confirmed release {version}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    package = sub.add_parser("prepare", help="Build and validate a local ZIP; never publishes")
    package.add_argument("--version", help="Require this exact version in info.json")
    publish = sub.add_parser("upload", help="Publish an existing ZIP to the Mod Portal")
    publish.add_argument("archive", type=Path)
    publish.add_argument("--version", required=True)
    args = parser.parse_args()
    try:
        if args.command == "prepare":
            prepare(expected_version=args.version)
        else:
            upload(args.archive, args.version)
    except (ValueError, KeyError, OSError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release failed: {error}\n")


if __name__ == "__main__":
    main()
