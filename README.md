# Py Cold Chain Logistics

[![Factorio Tests](https://github.com/gbjnewman/pyColdChainLogistics/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/gbjnewman/pyColdChainLogistics/actions/workflows/test.yml)

Refrigeration and preservation logistics for spoilable items in Factorio. The mod adds preservation to storage, logistic networks, rail transport, inserters, and Space Age cargo handling.

[Factorio Mod Portal](https://mods.factorio.com/mod/pyColdChainLogistics)

## Features

- **Refrigerators** — slow spoilage in ordinary storage. By default, items spoil at one fifth of the normal rate.
- **Logistic refrigerators** — passive-provider, requester, and buffer variants.
- **Freezing warehouse** — large, powered storage with its own configurable preservation rate. It preserves items only while its power system is operating.
- **Preservation wagon** — a cargo wagon that slows spoilage during rail transport.
- **Preservation inserters** — fast, long-handed, bulk, and stack variants that slow spoilage while holding items.
- **Space Age cargo handling** — freezing cargo bays and, where supported, freezing unloading bays receive a deterministic share of the platform hub's expanded inventory. Only ranges allocated to this mod's freezing bays are preserved.
- **Preservation scheduler** — preservation work is distributed across ticks using a workload budget and adaptive refresh intervals, rather than sweeping every tracked inventory in one tick.

## Preservation behaviour

Each equipment category has an independent preservation-rate setting:

- **Refrigerators and logistic refrigerators:** default 5.
- **Preservation wagons:** default 10.
- **Preservation inserters:** default 20.
- **Freezing warehouses:** default 0, but preservation only operates while the warehouse has power.
- **Space Age storage:** default 0, applied only to bonus slots allocated to this mod's freezing bays.

The scale is consistent across all five settings: **0** stops spoilage completely, **1** gives normal spoilage, and **2–100** slows spoilage by that factor. A setting change affects only its own equipment category. The new defaults apply when starting a game with default settings; configured rates are not forcibly reset. Saves upgrading from the legacy shared-rate version migrate their previous refrigerator rate to the new wagon and inserter settings.

Space Age freezing bays preserve only their allocated quality-adjusted ranges. Connected ordinary cargo bays advance the allocation, so freezing bays separated by ordinary bays retain distinct, non-consecutive ranges. The hub's native inventory and ranges allocated to ordinary bays are not preserved.

## Known limitations

- **Space Age slot allocation is a mod convention:** Factorio exposes one shared hub inventory and connected cargo-bay capacities, but no bay-to-slot ownership mapping. This mod assigns each connected bay a contiguous range in ascending entity unit-number order. The allocation is deterministic, but it is not a game-defined ownership boundary.

## In-game settings

Settings are available in Factorio's Mod settings. Capacity settings may be hidden when Pyanodons compatibility supplies the corresponding capacity.

| Setting | Default | Purpose |
|---|---:|---|
| Small Fridge Capacity | 24 slots | Capacity of the refrigerator and its logistic variants. |
| Large Fridge Capacity | 200 slots | Capacity of the freezing warehouse. |
| Space Freezing Warehouse Bonus Capacity | 20 slots | Additional platform-hub slots supplied by a freezing cargo bay. |
| Refrigerator Preservation Rate | 5 | Spoilage slowdown for refrigerators and logistic refrigerators. 0 stops spoilage; 1 is normal; 2–100 slow spoilage by that factor. |
| Preservation Wagon Rate | 10 | Spoilage slowdown inside preservation wagons. Same 0–100 scale. |
| Preservation Inserter Rate | 20 | Spoilage slowdown for items held by preservation inserters. Same 0–100 scale. |
| Freezing Warehouse Rate | 0 | Spoilage rate inside powered freezing warehouses. Unpowered warehouses do not preserve items. |
| Space Age Storage Rate | 0 | Spoilage rate in bonus slots allocated to this mod's freezing bays. |
| Power Consumption | 10 MW | Freezing warehouse power consumption. |
| Power Capacity | 3000 MJ | Freezing warehouse stored energy. |
| Preservation Budget per Tick | 200 slots | Target amount of inventory-slot work per tick. Lower values reduce the mod's steady processing cost; higher values refresh contents more often. |
| Longest Refresh Gap | 300 ticks | Maximum interval between full preservation passes over a tracked container. |
| Reaction Window | 30 ticks | How often the mod checks for items inserted by machines or robots. |
| Large Factory Optimisation | Off | Skips a full inventory scan when the item count has not changed. |

Large Factory Optimisation is off by default. Enabling it can reduce processing cost in large factories, but a removal and insertion that leave the item count unchanged can go unnoticed until the next full scan. A newly inserted item that is already close to spoiling may therefore spoil before it is detected. The in-game setting description explains this trade-off.

## Compatibility

- **Factorio 2.1:** this repository's current supported game version.
- **Space Age:** optional. Adds the freezing cargo bay and, when the required prototype is available, the freezing unloading bay.
- **PyIndustry:** supported without PyAlienLife. When PyIndustry is installed, the freezing warehouse inherits the capacity of `py-warehouse-basic`.
- **PyAlienLife and PyPostProcessing:** when both are installed, refrigerator and logistic refrigerator capacities follow the corresponding vanilla chest prototypes after other mods (including PyHardMode) have modified them. The preservation wagon follows the vanilla cargo wagon capacity. PyIndustry warehouse capacity inheritance applies independently when PyIndustry is also installed.
- **Full Pyanodons / PyHardMode:** progression follows the final Py science tree: basic refrigerators, preservation wagons and long-handed inserters at Py1; logistic refrigerators and fast inserters at logistic science; bulk inserters at Py2; powered freezing warehouses at Py3. The early recipes avoid nuclear fuel and higher-tier circuits; logistic refrigerators upgrade the corresponding ordinary chests. Existing inserter research is carried over to the split technologies when their new prerequisites are already researched. Power mechanics and capacities are unchanged. Partial Py installations retain their existing progression. For Py's optional decay mechanics, enable PyAE's `py-enable-decay` startup setting.
- **Factorio-Tiberium:** optional. Outside the full Py progression, when its fuel-cell prototype is available, the refrigerator recipe uses the Tiberium fuel cell instead of the uranium fuel cell.

The mod includes migrations for saves coming from Cold Chain Rework and for the preservation-inserter rename. Back up saves before changing between related mods or making a major mod change.

## Development

The maintainer's Windows test setup uses an isolated portable Factorio installation at `%USERPROFILE%\factorio-dev`. It keeps its own `config`, `data`, `mods`, and `saves` directories rather than using the Steam-managed mod directory.

The repository is linked into that installation with a Windows directory junction. From Command Prompt, with the repository checked out at `%USERPROFILE%\repos\github\pyColdChainLogistics`, create the junction once:

```bat
mklink /J "%USERPROFILE%\factorio-dev\mods\pyColdChainLogistics" "%USERPROFILE%\repos\github\pyColdChainLogistics"
```

The portable install uses these entries in its `config.ini`:

```ini
config-path=__PATH__executable__/../../config
use-system-read-write-data-directories=false
```

Launch the isolated game from its installation directory:

```bat
cd /d "%USERPROFILE%\factorio-dev"
bin\x64\factorio.exe
```

The junction points directly at the repository, so local testing reads the working tree without a separate copy or packaging step. If the repository is checked out elsewhere, change the second path in the `mklink` command.

### Automated regression tests

The repository uses [Factorio Test](https://github.com/GlassBricks/FactorioTest) to run integration tests inside the actual Factorio engine. CI runs the suite with Space Age, with the base game alone, and with standalone PyIndustry (without PyAlienLife). The Space Age suite covers refrigerator and wagon preservation, stack insertion/replacement/removal, player fast-transfer events, count-probe detection of unannounced insertions, preservation-rate history, warehouse power transitions, existing-save timing migration, scheduler workload bounds, and platform cargo-bay allocation and layout changes. A diagnostic profiler run exercises 50 refrigerators and 10 powered warehouses; its timing is saved as `script-output/preservation-benchmark.txt` in the workflow artifact, not used as a hardware-dependent pass/fail threshold.

The checked-in **factorio-test.json** configures the Space Age suite. **factorio-test-no-space-age.json** runs a base-game-only compatibility check; both root-level configurations share the repository-root **factorio-test.lock.json**. The standalone PyIndustry configuration is in **test-configs/pyindustry/factorio-test.json**, with its own **factorio-test.lock.json** to pin PyIndustry and its required dependencies separately. GitHub Actions uses the Factorio Test CLI 3.7.0 and Factorio headless 2.1.25.

The additional full Py and PyHardMode configurations (`test-configs/py` and `test-configs/pyhard`) pin their complete mod sets. Because loading full Py exceeds the test CLI's fixed startup deadline, CI uses the native Factorio prototype dump to assert science tiers, recipe ingredient unlocks and inherited capacities, then verifies that a new save can be created with each pack. A CI-only test fixture enables PyAE's optional `py-enable-decay` startup setting; native Factorio then runs a focused refrigerator expiry test on four actual Py items at 1×, 5×, 10× and 20×, comparing against ordinary steel chests. The decay report records loaded item lifetimes, measured decay times and the first inventory observation delay. These are focused progression and refrigerator checks, not the full preservation runtime suite under Py.

To run the suite locally, install Node.js 18 or later and the CLI:

```bat
npm install --global factorio-test-cli@3.7.0
factorio-test run --factorio-path "%USERPROFILE%\factorio-dev\bin\x64\factorio.exe"
```

The first run may need to download Factorio Test from the Mod Portal. If it is not already installed or cached, provide your Factorio account username and account token through the **FACTORIO_USERNAME** and **FACTORIO_TOKEN** environment variables. The account token is not the Mod Portal edit API key.

The **Factorio Tests** GitHub Actions workflow runs on pushes, pull requests, and manual dispatch. To let it download the test framework, add these two repository secrets under **Settings → Secrets and variables → Actions**:

- **FACTORIO_USERNAME** — your Factorio account username.
- **FACTORIO_TOKEN** — your Factorio account token from [factorio.com/profile](https://factorio.com/profile).

These are download credentials only. They are separate from **FACTORIO_MOD_PORTAL_EDIT_API_KEY**, which is used by the Mod Portal information workflow. Each workflow run also publishes a summary with the counts and individual results of the tests. Test logs and the JSON test report are uploaded as a workflow artifact.

The Full Py and PyHardMode jobs also create a save using the 1.0.2 source, then load it with the candidate. This exercises migration of configured preservation rates, existing inventory contents, warehouse charge and previously earned inserter research.

## Origins and credits

This is an independent fork and continuation, not an official collaboration with or endorsement by the upstream projects unless explicitly stated.

- **LightningMaster** — creator of the original Fridge / Cold Chain Logistics mod and its refrigeration mechanics.
- **Kabury** — creator of Cold Chain Rework, a subsequent fork with Pyanodons compatibility and balancing work.
- **PyBren** — Pyanodons adaptation and maintainer of Py Cold Chain Logistics.
- **Upstream Fridge contributors** — preservation features, fixes, and performance work incorporated into the current continuation.

The project draws on code, fixes, compatibility work, and ideas from those development lines. Original copyright and licence notices are retained.

## Project files

- [Changelog](changelog.txt) — version-by-version changes.
- [TODO](TODO.txt) — outstanding work and decisions.

## Mod Portal information

The public Mod Portal listing is maintained separately from this developer README:

- `mod-portal/metadata.json` — title, summary, category, tags, licence, and source repository.
- `mod-portal/description.md` — the long description shown on the Mod Portal.

The **Update Mod Portal Information** workflow is manually triggered from GitHub Actions. Its default mode previews the information without sending anything. Select **Publish** only when you want to update the live listing. This workflow changes listing information only; it does not upload a mod release.

To enable publishing:

1. Create a Factorio API key at [factorio.com/profile](https://factorio.com/profile) with the **ModPortal: Edit Mods** permission.
2. Add it to this repository under **Settings → Secrets and variables → Actions** as `FACTORIO_MOD_PORTAL_EDIT_API_KEY`.
3. Open **Actions → Update Mod Portal Information → Run workflow**. Leave **Publish** unchecked to preview, or check it to send the update.

The key needs no release-upload permission. Keep it in the GitHub Actions secret; do not commit it to the repository.

You can preview locally with:

```bat
python -m pip install -r scripts/requirements.txt
python scripts/update_mod_portal_info.py
```

## Releases

The current release target is Factorio 2.1. **Prepare Release** calculates the version and changelog; **Release Mod** packages and uploads the mod to the [Factorio Mod Portal](https://mods.factorio.com/mod/pyColdChainLogistics), then creates a matching GitHub release and tag. Releases are deliberate, not triggered by every merge.

### One-time setup

- Create an API key at [factorio.com/profile](https://factorio.com/profile) with the **ModPortal: Upload Mods** permission. Add it as the repository's `FACTORIO_MOD_PORTAL_UPLOAD_API_KEY` secret under **Settings → Secrets and variables → Actions**. This is separate from the download credentials and listing edit key.
- Under **Settings → Actions → General → Workflow permissions**, enable **Allow GitHub Actions to create and approve pull requests**. The preparation workflow uses its restricted GitHub token to open a PR; it does not approve or merge it.

### Release a version

1. Open **Actions → Prepare Release → Run workflow**, select `main`, and choose **patch**, **minor** or **major**. The workflow checks the published Mod Portal version, calculates the next version, generates a Factorio-format changelog from merged main commits since the previous release, and opens a preparation PR changing `info.json` and `changelog.txt`.
2. Review the generated PR. If GitHub asks you to **Approve workflows to run**, approve the checks, then merge after they pass. You can edit release notes in the PR if a commit title needs clarification. If opening the PR fails after the branch is pushed, check the Actions permission and open a PR from the existing release branch rather than overwriting it.
3. Open **Actions → Release Mod → Run workflow** on `main`. Leave **Publish** unchecked to preview the ZIP and release notes; check it to publish. The version is read automatically from `info.json` (an optional version confirmation is available). Publication requires successful Factorio Tests on the exact main commit and creates GitHub release `v<version>` with the same ZIP and changelog notes.

The previous release tag is the changelog boundary. For legacy/manual releases without a tag, preparation uses the commit that introduced the published version in `info.json`. Runtime and localisation changes appear in the generated changelog; documentation, release tooling and test-only changes do not. Commit/PR titles drive the wording and category, so use player-facing titles for gameplay changes. An already-prepared unpublished version is left unchanged: publish it before preparing the next version (including the existing 1.1.0).

The workflow rejects mismatched versions, missing changelog entries, older Portal versions and existing releases with a different ZIP. If the Portal upload succeeds but GitHub release creation fails, retry the same commit and version: the identical Portal ZIP is recognised and not uploaded twice. If a GitHub release or tag already exists, inspect it before retrying; the workflow never overwrites it.

To build a preview locally (Python 3.12 and Git):

```bat
python scripts/release.py prepare
```

The ZIP and release notes appear in `build/release/`. The Mod Portal listing description is still maintained separately by the **Update Mod Portal Information** workflow. Its older 0.4.0 upload for Factorio 2.0 is historical and is not maintained by this 2.1 source tree.

## Licence

MIT. See [LICENSE.txt](LICENSE.txt).
