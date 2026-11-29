#!/usr/bin/env python3
"""Calculate the next mod version and write its Factorio changelog entry."""

import argparse
from datetime import date
import json
from pathlib import Path
import re
import subprocess

import requests

from release import PORTAL, ROOT, ROOT_FILES, RUNTIME_DIRS, VERSION_PATTERN, portal_response, release_info


SEPARATOR = "-" * 99
CATEGORIES = ("Features", "Changes", "Optimizations", "Bugfixes")


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, text=True, encoding="utf-8").strip()


def version_parts(version):
    if not VERSION_PATTERN.fullmatch(version):
        raise ValueError(f"Invalid version: {version}")
    return tuple(map(int, version.split(".")))


def next_version(version, bump):
    major, minor, patch = version_parts(version)
    parts = {
        "major": (major + 1, 0, 0),
        "minor": (major, minor + 1, 0),
        "patch": (major, minor, patch + 1),
    }[bump]
    return ".".join(map(str, parts))


def latest_portal_version(name):
    try:
        data = portal_response(requests.get(f"{PORTAL}/api/mods/{name}", timeout=30),
                               "Mod Portal version check")
    except requests.RequestException:
        raise ValueError("Could not check the published version; no files changed") from None
    versions = [entry["version"] for entry in data["releases"]]
    if not versions:
        raise ValueError("No previous Mod Portal release found")
    return max(versions, key=version_parts)


def previous_release_commit(root, version):
    tag = f"refs/tags/v{version}"
    if git(root, "tag", "--list", f"v{version}"):
        commit = git(root, "rev-parse", f"{tag}^{{commit}}")
        if subprocess.run(["git", "merge-base", "--is-ancestor", commit, "HEAD"],
                          cwd=root).returncode != 0:
            raise ValueError(f"Release tag v{version} is not in main's history")
        if json.loads(git(root, "show", f"{commit}:info.json"))["version"] != version:
            raise ValueError(f"Release tag v{version} does not match its info.json")
        return commit

    # Older/manual releases have no tag. Find where the current published
    # version was introduced, not the most recent edit to info.json.
    baseline = None
    for commit in git(root, "log", "--first-parent", "--format=%H", "--", "info.json").splitlines():
        if json.loads(git(root, "show", f"{commit}:info.json"))["version"] == version:
            baseline = commit
        elif baseline is not None:
            break
    if baseline is None:
        raise ValueError(f"Cannot find source history for published version {version}")
    print(f"No tag v{version}; using its version-introduction commit {baseline[:12]}")
    return baseline


def runtime_change(root, commit):
    paths = git(root, "diff", "--no-renames", "--name-only", f"{commit}^1", commit).splitlines()
    if any(path in ROOT_FILES - {"info.json", "changelog.txt", "LICENSE.txt"}
           or path.split("/")[0] in RUNTIME_DIRS - {"tests"} for path in paths):
        return True
    if "info.json" in paths:
        before = json.loads(git(root, "show", f"{commit}^1:info.json"))
        after = json.loads(git(root, "show", f"{commit}:info.json"))
        before.pop("version", None)
        after.pop("version", None)
        return before != after
    return False


def changelog_item(subject):
    # Squash-merged PR titles are the first-parent commit subjects.
    subject = re.sub(r"\s+\(#\d+\)$", "", " ".join(subject.split()))
    conventional = re.match(r"^(feat|fix|perf|refactor|docs|test|chore|ci|build)(?:\([^)]*\))?!?:\s*(.+)$",
                            subject, re.IGNORECASE)
    if conventional:
        kind, subject = conventional.groups()
        category = {"feat": "Features", "fix": "Bugfixes", "perf": "Optimizations"}.get(
            kind.lower(), "Changes")
    elif re.match(r"^(fix|correct|prevent|resolve|restore|repair)\b", subject, re.IGNORECASE):
        category = "Bugfixes"
    elif re.match(r"^(add|introduce|support|enable|implement)\b", subject, re.IGNORECASE):
        category = "Features"
    elif re.match(r"^(optimi[sz]e|speed up|improve performance|reduce overhead)\b",
                  subject, re.IGNORECASE):
        category = "Optimizations"
    else:
        category = "Changes"
    if not subject:
        raise ValueError("Empty release change description")
    subject = subject[0].upper() + subject[1:]
    return category, subject if subject.endswith((".", "!", "?")) else subject + "."


def changes_since(root, baseline):
    changes = {category: [] for category in CATEGORIES}
    for line in git(root, "log", "--first-parent", "--reverse", "--format=%H%x00%s",
                    f"{baseline}..HEAD").splitlines():
        commit, subject = line.split("\0", 1)
        if runtime_change(root, commit):
            category, item = changelog_item(subject)
            if item not in changes[category]:
                changes[category].append(item)
    return changes


def prepare_next(root, bump, published, release_date):
    info_path = root / "info.json"
    changelog_path = root / "changelog.txt"
    info = json.loads(info_path.read_text(encoding="utf-8"))
    changelog = changelog_path.read_text(encoding="utf-8")
    _, current, _ = release_info(info, changelog)

    if version_parts(current) > version_parts(published):
        print(f"Version {current} is already prepared (portal: {published}); release it first.")
        return current
    if version_parts(current) < version_parts(published):
        raise ValueError(f"Repository version {current} is older than the published version {published}")

    baseline = previous_release_commit(root, published)
    changes = changes_since(root, baseline)
    if not any(changes.values()):
        raise ValueError("No player-facing changes since the previous release")
    version = next_version(current, bump)
    lines = [SEPARATOR, f"Version: {version}", f"Date: {release_date.isoformat()}"]
    for category in CATEGORIES:
        if changes[category]:
            lines.append(f"  {category}:")
            lines.extend(f"    - {item}" for item in changes[category])
    new_changelog = "\n".join(lines) + "\n" + changelog
    info["version"] = version
    release_info(info, new_changelog, version)

    info_path.write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    changelog_path.write_text(new_changelog, encoding="utf-8")
    print(f"Prepared {version} from {published}")
    print("\n".join(lines))
    return version


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bump", choices=("patch", "minor", "major"))
    args = parser.parse_args()
    try:
        info = json.loads((ROOT / "info.json").read_text(encoding="utf-8"))
        prepare_next(ROOT, args.bump, latest_portal_version(info["name"]), date.today())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release preparation failed: {error}\n")


if __name__ == "__main__":
    main()
