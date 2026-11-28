#!/usr/bin/env python3
"""Preview or update the Py Cold Chain Logistics Mod Portal information."""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path
from urllib.parse import urlparse

import requests


ROOT = Path(__file__).resolve().parents[1]
INFO_PATH = ROOT / "info.json"
METADATA_PATH = ROOT / "mod-portal" / "metadata.json"
DESCRIPTION_PATH = ROOT / "mod-portal" / "description.md"

EDIT_DETAILS_URL = "https://mods.factorio.com/api/v2/mods/edit_details"
API_KEY_ENVIRONMENT_VARIABLE = "FACTORIO_MOD_PORTAL_EDIT_API_KEY"

VALID_CATEGORIES = {
    "content",
    "overhaul",
    "tweaks",
    "utilities",
    "scenarios",
    "mod-packs",
    "localizations",
    "internal",
}
VALID_LICENSES = {
    "default_mit",
    "default_gnugplv3",
    "default_gnulgplv3",
    "default_mozilla2",
    "default_apache2",
    "default_unlicense",
}


def fail(message: str) -> None:
    print(f"Error: {message}", file=sys.stderr)
    raise SystemExit(1)


def read_json(path: Path) -> dict:
    try:
        with path.open("r", encoding="utf-8") as file:
            value = json.load(file)
    except FileNotFoundError:
        fail(f"Required file does not exist: {path.relative_to(ROOT)}")
    except json.JSONDecodeError as error:
        fail(f"Invalid JSON in {path.relative_to(ROOT)}: {error}")

    if not isinstance(value, dict):
        fail(f"{path.relative_to(ROOT)} must contain a JSON object.")

    return value


def build_payload() -> tuple[str, dict, list[tuple[str, str]]]:
    info = read_json(INFO_PATH)
    metadata = read_json(METADATA_PATH)

    mod_name = info.get("name")
    if not isinstance(mod_name, str) or not mod_name.strip():
        fail("info.json does not contain a valid mod name.")

    try:
        description = DESCRIPTION_PATH.read_text(encoding="utf-8").strip()
    except FileNotFoundError:
        fail("Required file does not exist: mod-portal/description.md")

    if not description:
        fail("mod-portal/description.md is empty.")

    required_fields = {
        "title",
        "summary",
        "category",
        "tags",
        "license",
        "source_url",
    }
    missing_fields = required_fields - metadata.keys()
    unknown_fields = metadata.keys() - required_fields

    if missing_fields:
        fail("metadata.json is missing: " + ", ".join(sorted(missing_fields)))
    if unknown_fields:
        fail("metadata.json contains unsupported fields: " + ", ".join(sorted(unknown_fields)))

    title = metadata["title"]
    summary = metadata["summary"]
    category = metadata["category"]
    tags = metadata["tags"]
    license_id = metadata["license"]
    source_url = metadata["source_url"]

    if not isinstance(title, str) or not 1 <= len(title.strip()) <= 250:
        fail("title must contain between 1 and 250 characters.")
    if not isinstance(summary, str) or len(summary) > 500:
        fail("summary must be a string of no more than 500 characters.")
    if not isinstance(category, str) or category not in VALID_CATEGORIES:
        fail(f"Unsupported Mod Portal category: {category!r}")
    if not isinstance(license_id, str) or license_id not in VALID_LICENSES:
        fail(f"Unsupported Mod Portal licence: {license_id!r}")
    if (
        not isinstance(tags, list)
        or not tags
        or any(not isinstance(tag, str) or not tag.strip() for tag in tags)
        or len(tags) != len(set(tags))
    ):
        fail("tags must be a non-empty list of unique, non-empty strings.")

    parsed_source_url = urlparse(source_url) if isinstance(source_url, str) else None
    if (
        parsed_source_url is None
        or parsed_source_url.scheme != "https"
        or not parsed_source_url.netloc
        or len(source_url) > 256
    ):
        fail("source_url must be a valid HTTPS URL no longer than 256 characters.")

    payload = {
        "mod": mod_name,
        "title": title.strip(),
        "summary": summary,
        "description": description,
        "category": category,
        "tags": tags,
        "license": license_id,
        "source_url": source_url,
    }

    # The Mod Portal accepts repeated form fields for tags.
    form_fields = [
        ("mod", mod_name),
        ("title", title.strip()),
        ("summary", summary),
        ("description", description),
        ("category", category),
        ("license", license_id),
        ("source_url", source_url),
    ]
    form_fields.extend(("tags", tag) for tag in tags)

    return mod_name, payload, form_fields


def preview(mod_name: str, payload: dict) -> None:
    print("PREVIEW ONLY — no request has been sent to the Factorio Mod Portal.")
    print(f"Mod: {mod_name}")
    print()
    print(json.dumps(payload, indent=2, ensure_ascii=False))


def publish(mod_name: str, form_fields: list[tuple[str, str]]) -> None:
    api_key = os.environ.get(API_KEY_ENVIRONMENT_VARIABLE)
    if not api_key:
        fail(
            f"{API_KEY_ENVIRONMENT_VARIABLE} is not set. "
            "Add a Factorio API key with the ModPortal: Edit Mods permission "
            "as a GitHub Actions secret."
        )

    headers = {"Authorization": f"Bearer {api_key}"}
    response = None

    for attempt in range(3):
        try:
            response = requests.post(
                EDIT_DETAILS_URL,
                data=form_fields,
                headers=headers,
                timeout=(10, 30),
            )
        except requests.RequestException as error:
            if attempt == 2:
                fail(f"Could not contact the Factorio Mod Portal: {error}")
            delay = 2 ** (attempt + 1)
            print(f"Request failed; retrying in {delay} seconds.", file=sys.stderr)
            time.sleep(delay)
            continue

        if response.status_code == 429 or 500 <= response.status_code <= 599:
            if attempt == 2:
                break

            retry_after = response.headers.get("Retry-After")
            try:
                delay = max(1, min(30, int(retry_after)))
            except (TypeError, ValueError):
                delay = 2 ** (attempt + 1)

            print(
                f"Mod Portal returned HTTP {response.status_code}; "
                f"retrying in {delay} seconds.",
                file=sys.stderr,
            )
            time.sleep(delay)
            continue

        break

    if response is None:
        fail("The Mod Portal request did not produce a response.")

    try:
        result = response.json()
    except ValueError:
        fail(f"Mod Portal returned HTTP {response.status_code} without a JSON response.")

    if not response.ok or result.get("success") is not True:
        detail = result.get("message") or result.get("error") or response.text
        fail(f"Mod Portal update failed (HTTP {response.status_code}): {detail}")

    print(f"Successfully updated the Mod Portal information for {mod_name}.")
    if result.get("url"):
        print(f"Mod Portal API response: {result['url']}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Preview or publish the repository's Mod Portal listing information."
    )
    parser.add_argument(
        "--publish",
        action="store_true",
        help="Send the information to the live Mod Portal. Without this flag, only preview.",
    )
    args = parser.parse_args()

    mod_name, payload, form_fields = build_payload()

    if args.publish:
        publish(mod_name, form_fields)
    else:
        preview(mod_name, payload)


if __name__ == "__main__":
    main()
