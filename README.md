# Py Cold Chain Logistics

[![Factorio Tests](https://github.com/gbjnewman/pyColdChainLogistics/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/gbjnewman/pyColdChainLogistics/actions/workflows/test.yml)

Refrigeration and preservation logistics for spoilable items in Factorio. The mod adds preservation to storage, logistic networks, rail transport, inserters, and Space Age cargo handling.

[Factorio Mod Portal](https://mods.factorio.com/mod/pyColdChainLogistics)

## Features

- **Refrigeration Mk1, Mk2 and Mk3** — equipment slows spoilage by 5×, 10× and 20× respectively, without a separate refrigeration power supply.
- **Equipment-based progression** — research a refrigeration tier once. Every supported inserter, chest, logistic chest, cargo wagon, Py storage building or optional AAI loader becomes eligible for that tier when its ordinary recipe is unlocked; either research order works. Each upgraded machine uses its preceding tier and tier-appropriate cooling units.
- **Powered deep freezing** — a separate late-game technology unlocks deep-freezing warehouses. Their cold builds up gradually while supplied with electricity; spoilage stops at −100°C and resumes gradually as they warm during an outage.
- **Space Age cargo handling** — freezing cargo bays and, where supported, freezing unloading bays preserve only their allocated bonus slots in a platform hub. New construction follows the Freezing research chain.
- **Preservation scheduler** — inventory and held-stack work is distributed across ticks; powered freezers share a single thermal state across all their inventory chunks.

**Storage coverage:** steel chests and all five ordinary logistic chest roles (passive provider, active provider, storage, requester and buffer). With PyIndustry, all four storage sizes (shed, storehouse, warehouse and deposit) support Mk1–Mk3 in basic and all five logistic versions. The refrigerated equipment inherits the ordinary inventory capacity, quality scaling and logistics behavior. The standard cooling costs per tier are 4 units for a chest, 8 for a shed, 16 for a storehouse, 24 for a warehouse and 32 for a deposit; the ordinary recipe still pays for the base equipment and its logistics hardware.

## Refrigeration and freezing

| Research | Spoilage slowdown | Full Py science stage* | Standard science stage* |
|---|---:|---|---|
| Refrigeration Mk1 | 5× | Py1 | Logistic |
| Refrigeration Mk2 | 10× | Logistic | Chemical |
| Refrigeration Mk3 | 20× | Py2 | Production |
| Freezing | Up to stopped | Py3 | Utility |

\* Actual research costs and prerequisites include those of the required materials and equipment in the loaded mod pack.

For example, after researching Mk1 and ordinary inserters, you can craft a refrigerated yellow inserter. If you later unlock bulk inserters, their Mk1 version becomes available automatically. Mk2 and Mk3 extend the same progression. Chest and wagon capacities, inserter speeds and other ordinary equipment properties are inherited from the final prototypes, including quality and compatibility changes. Passive refrigeration does not change the ordinary machine's own electrical requirements.

Deep freezing is available for the Py basic warehouse (or a standalone warehouse without PyIndustry). At 0°C items spoil normally, at −50°C they last twice as long, at −90°C ten times as long, at −95°C twenty times as long, and at −100°C spoilage stops. At default settings a fully supplied freezer draws up to 30 MW while cooling, then needs 10 MW to maintain cold. Cooling from ambient takes approximately 150 game seconds; warming without power takes 300. PyHardMode increases capacity to 9 GJ and maintenance to 15 MW, with approximately 300 seconds to cool and 600 to warm. Native heat requirements still apply on freezing planets.

### Existing saves

All previously placed 1.1.0 and earlier equipment and previously earned research and recipe access are retained. Superseded research is hidden from the normal technology tree; follow Refrigeration Mk1–Mk3 and Freezing for new progression. Previously unlocked legacy recipes remain craftable. The existing rates (including custom settings), inventories, quality, blueprints, logistics requests and warehouse charge are retained. Legacy equipment continues using the original category-specific settings rather than automatically changing into a new Mk variant; no new research is granted automatically. The new Mk rates are fixed at their named tiers; the powered deep freezer follows its temperature rather than the legacy warehouse preservation-rate setting.

Space Age freezing bays preserve only their allocated quality-adjusted ranges. Connected ordinary cargo bays advance the allocation, so freezing bays separated by ordinary bays retain distinct, non-consecutive ranges. The hub's native inventory and ranges allocated to ordinary bays are not preserved.

### AAI Loaders (optional)

With AAI Loaders 0.3.0 or later installed in lubricated or expensive mode, each available mechanical loader speed supports Refrigeration Mk1–Mk3. Unlock the ordinary loader and the refrigeration tier to craft its upgrade. Lubricated variants still require AAI's lubricant supply. AAI graphics-only mode adds no refrigerated loaders.

The scheduler preserves confirmed resident stacks on each loader's local transport lines; ordinary connected belts are never preserved. This is most useful for backed-up loaders. Items that move through between scheduled visits may receive less than the nominal 5×/10×/20× slowdown, especially on fast loaders. No continuous connected-belt scan is performed.

## Known limitations

- **Space Age slot allocation is a mod convention:** Factorio exposes one shared hub inventory and connected cargo-bay capacities, but no bay-to-slot ownership mapping. This mod assigns each connected bay a contiguous range in ascending entity unit-number order. The allocation is deterministic, but it is not a game-defined ownership boundary.

## In-game settings

Settings are available in Factorio's Mod settings. The five category rates below apply only to legacy equipment and Space Age storage; they do not modify the new Mk tiers or deep-freezing temperature curve. Capacity settings for legacy equipment may be hidden when Pyanodons compatibility supplies the corresponding capacity. New Mk equipment inherits ordinary prototype capacities.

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
| Power Consumption | 10 MW | Base freezing warehouse maintenance power. New deep freezers draw up to three times maintenance while cooling; PyHardMode multiplies maintenance by 1.5. |
| Power Capacity | 3000 MJ | Base stored energy; new deep freezers represent fully cold at this charge (tripled in PyHardMode). |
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
- **Full Pyanodons / PyHardMode:** new refrigeration research follows Py1, logistic science and Py2, with separate freezing at Py3. An individual recipe also requires the ordinary equipment recipe; ingredient and science prerequisites follow the final loaded technology tree. Previously earned legacy recipes remain usable; retired research is hidden. For Py's optional decay mechanics, enable PyAE's `py-enable-decay` startup setting.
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

The additional full Py and PyHardMode configurations (`test-configs/py` and `test-configs/pyhard`) pin their complete mod sets. Because loading full Py exceeds the test CLI's fixed startup deadline, CI uses the native Factorio prototype dump to assert science tiers, recipe ingredient unlocks and inherited capacities, then verifies that a new save can be created with each pack. A CI-only test fixture enables PyAE's optional `py-enable-decay` startup setting; native Factorio then runs a focused refrigerator expiry test on four actual Py items at 1×, 5×, 10× and 20×, comparing against ordinary steel chests. The decay report records loaded item lifetimes, measured decay times and the first inventory observation delay for legacy refrigerators and new Mk chest, warehouse, shed, storehouse, deposit and logistic storage variants, including tail chunks of large inventories. These are focused progression, decay and freezer checks, not the full Space Age runtime suite under Py.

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

All five configurations create saves using the actual 1.0.2, 1.1.0 and 1.2.0 sources, upgrade to the candidate and reload. The 1.2.0 fixture checks that previously earned Mk research and ordinary recipe unlocks grant new storage recipes without granting unearned tiers or losing equipment/requests. These tests assert legacy identities, configured rates, inventory contents, spoil ticks, quality, requests, trains, blueprints, charge and earned research. A new partially cooled freezer is included in the reload. Full Py and PyHardMode also run actual native cooling, outage and recovery cycles. The Space Age benchmark compares the tagged 1.1.0 scheduler and current scheduler using identical fully loaded 50/10 and 200/40 refrigerator/warehouse workloads, plus matched new-freezer workloads at both sizes and equal equipment counts for each new tier. Logs and artifacts report actual slot work per tick, queue size, refresh latency, native scheduler and power-pass profiler time, and one thermal state per freezer.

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

The tracked listing describes the candidate redesign. Publish the listing only after the corresponding mod release is live. The **Update Mod Portal Information** workflow is manually triggered from GitHub Actions. Its default mode previews the information without sending anything. Select **Publish** only when you want to update the live listing. This workflow changes listing information only; it does not upload a mod release.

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
