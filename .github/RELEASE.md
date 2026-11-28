# Releasing to the Factorio Mod Portal

The repository has a manual GitHub Actions workflow that builds Factorio 2.0 and 2.1 packages, updates the version and changelog, creates Git tags, and can upload the selected package or packages to the [Factorio Mod Portal](https://mods.factorio.com/mod/pyColdChainLogistics).

Workflow: [`.github/workflows/release.yml`](workflows/release.yml).

## Setup

The required repository secret is `FACTORIO_MOD_PLATFORM_KEY`: a Factorio Mod Portal API key with upload/publish rights. Add it under **Settings → Secrets and variables → Actions**.

The changelog draft uses GitHub Models through `actions/ai-inference@v1` and the workflow's `GITHUB_TOKEN` with `models: read` permission. The current model is `openai/gpt-4o`; no separate model API key is configured.

Factorio expects the changelog file to be named `changelog.txt` in lowercase and in Factorio's changelog format.

## Running a release

Open **Actions → Release to Factorio Mod Portal → Run workflow**.

| Input | Meaning |
|---|---|
| `bump` | `patch`, `minor`, or `major`; applied to the version in `info.json` unless `custom_version` is supplied. |
| `custom_version` | An exact `X.Y.Z` version. Overrides `bump`. |
| `publish_to_portal` | Upload the selected package or packages to the Mod Portal. Default: on. |
| `factorio_branch` | Which package to upload: `both`, `2.0`, or `2.1`. Default: `both`. |
| `skip_changelog` | Do not generate a new entry; use the committed `changelog.txt` as-is. The file is still validated. |
| `dry_run` | Build and generate the changelog without committing, tagging, pushing, or publishing. |

### Important behaviour

- The workflow **always builds both packages**, even when `factorio_branch` selects only one for upload.
- The Factorio 2.0 package receives the bumped version. The Factorio 2.1 package receives the next patch version after it.
- Each package has an exact `factorio_version` and matching minimum `base` dependency: `2.0` / `base >= 2.0.2`, or `2.1` / `base >= 2.1.2`.
- Both version tags are created and pushed on a non-dry run, even when only one package is selected for upload.
- `publish_to_portal = false` skips the portal upload only. It does **not** prevent the version/changelog commit or tag pushes. Use `dry_run = true` when you want no repository or portal changes.
- The workflow creates Git tags; it does not create a GitHub Release entry.

Run a dry run first and inspect both zip artifacts and the generated changelog before publishing.

## Version allocation: known issue

The current allocation needs to be corrected before relying on repeated default patch releases. For example, if the bumped version is `1.0.3`, the workflow builds Factorio 2.0 as `1.0.3` and Factorio 2.1 as `1.0.4`, but commits `1.0.3` to `info.json`. The next default patch bump therefore starts at `1.0.4`, reusing the version already assigned to the previous Factorio 2.1 package. The Mod Portal rejects a duplicate version.

This documentation records the current behaviour; it does not fix the release workflow. See the release section of [TODO.txt](../TODO.txt). Do not assume another default patch release is safe until version allocation has been corrected or an explicit version is chosen that avoids the collision.

## Changelog generation

The release process is intended to produce one release entry covering all changes since the previous release baseline.

1. `bump_version.py` calculates the next `X.Y.Z` version from `info.json`, or validates an explicitly supplied version.
2. `collect_changes.sh` finds the newest reachable Git tag with `git describe --tags --abbrev=0`. Commits after that tag are collected for the release entry.
3. If no tag is found, the script falls back to the full Git history.
4. Contributor-written entries above the last released version in `changelog.txt` are extracted as draft reference material.
5. GitHub Models drafts category and bullet text. It is asked to ignore repository-only changes and credit human contributors where appropriate.
6. `assemble_changelog.py` creates the Factorio header and indentation. If the model output is unusable, it falls back to contributor draft notes, then raw commit subjects.
7. `validate_changelog.py` checks the final file. An invalid changelog fails the workflow.

**Baseline status:** at the time this document was updated, the repository had no Git tags. The next generated changelog will therefore consider the full history unless an initial baseline tag is created first. See [TODO.txt](../TODO.txt).

## What the workflow does

1. Computes the base version and the two package versions.
2. Collects changes and generates a changelog entry unless `skip_changelog` is enabled.
3. Validates `changelog.txt`.
4. Writes the base version to `info.json`.
5. Builds and checks both zip packages.
6. Uploads the zip files as a GitHub Actions artifact.
7. Unless this is a dry run, commits `info.json` and `changelog.txt`, creates both version tags, and pushes the commit and tags.
8. Unless this is a dry run or `publish_to_portal` is disabled, uploads the package selected by `factorio_branch`.

Package names follow this pattern:

- `<mod>_<version>_factorio-2.0.zip`
- `<mod>_<version>_factorio-2.1.zip`

## Scripts

| File | Role |
|---|---|
| `.github/scripts/bump_version.py` | Calculate or write the `X.Y.Z` version in `info.json`. |
| `.github/scripts/collect_changes.sh` | Select the tag baseline and collect commits, contributors, and draft changelog entries. |
| `.github/scripts/extract_drafts.py` | Extract unreleased draft entries from `changelog.txt` for reuse as reference material. |
| `.github/scripts/assemble_changelog.py` | Assemble model or fallback text into a Factorio-format entry. |
| `.github/scripts/validate_changelog.py` | Validate the final changelog format. |
| `.github/scripts/publish_portal.sh` | Upload a package using the Mod Portal v2 release API. |

## Security

The API key grants publishing rights to the mod. If it has been exposed in a chat, email, log, or shared screen, rotate it at [factorio.com/profile](https://factorio.com/profile) and update the `FACTORIO_MOD_PLATFORM_KEY` repository secret.
