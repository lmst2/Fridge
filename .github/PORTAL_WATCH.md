# Factorio Mod Portal discussion monitoring

## Scope

The GitHub workflow in this repository currently watches the **original upstream `Fridge` mod discussion page**:

`https://mods.factorio.com/mod/Fridge/discussion`

The current project has a separate listing at [Py Cold Chain Logistics](https://mods.factorio.com/mod/pyColdChainLogistics). The workflow explicitly passes `--mod Fridge` and `--maintainer LightningMaster`, so it does not currently mirror discussion activity from the `pyColdChainLogistics` listing. This may be intentional upstream monitoring; the target should be confirmed before changing it. See [TODO.txt](../TODO.txt).

## How it runs

Periodic polling was moved to the maintainer's local machine, according to the comment in `.github/workflows/portal-watch.yml`. The local agent and its schedule are outside this repository.

The GitHub Actions workflow is now **manual-only**. It has a `workflow_dispatch` trigger and no cron schedule. It remains available as a manual fallback and for refreshing the saved baseline.

Run it from **Actions → Watch mod portal discussions → Run workflow**.

## How the repository workflow works

1. `watch_discussion.py` fetches the server-rendered discussion list for the configured mod and parses thread IDs, titles, tags, reply counts, authors, and ISO timestamps.
2. It compares the current list with `.github/state/discussion.json`. New threads and threads with a changed last-message timestamp are emitted as changed activity.
3. Replies whose last message is from the configured maintainer are ignored.
4. `sync_issues.py` creates one GitHub issue per portal thread. It records the portal thread ID in the issue body so later replies comment on the same issue instead of creating duplicates. Existing issues are reopened when new activity arrives.
5. The workflow commits the updated discussion snapshot so later runs compare against it.

The GitHub issues are a pointer to the portal thread, not a replacement for it. The portal remains the source of truth for the discussion.

## Inputs and manual baseline

- `baseline_only = false` (the default) files or updates issues for changed threads.
- `baseline_only = true` refreshes `.github/state/discussion.json` without filing issues. Use this when deliberately establishing a new baseline.

The state file is committed to the repository. If it is removed or reset, the next normal run can treat every thread on the watched page as new.

## Reading a thread

`watch_discussion.py` reads the thread list, not the message bodies. `.github/scripts/fetch_thread.py` fetches an individual thread and prints its messages as plain text:

```bat
python .github/scripts/fetch_thread.py "https://mods.factorio.com/mod/Fridge/discussion/<thread-id>"
```

## Limits

- The workflow mirrors new activity into GitHub issues; it does not post replies to the Mod Portal.
- The watcher depends on the portal's rendered HTML structure. If the page layout changes and no threads can be parsed, the script exits with an error rather than silently reporting no activity.
- The local polling agent is not implemented or scheduled by the GitHub Actions workflow in this repository.
