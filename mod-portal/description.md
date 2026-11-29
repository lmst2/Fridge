# Py Cold Chain Logistics

Refrigeration and cold-chain logistics for spoilable items in Factorio 2.1. Preserve items throughout your factory, from storage and automated handling to rail transport and Space Age platforms.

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

With AAI Loaders 0.3.0 or later in lubricated or expensive mode, ordinary loaders have Mk1–Mk3 refrigerated variants. Lubricated variants still require AAI's lubricant supply. Graphics-only mode adds no variants. Preservation is applied to confirmed resident stacks on the loader's own transport lines; ordinary connected belts are unaffected. Items that pass through between scheduler observations may receive less than the nominal preservation rate.

## Settings and compatibility

Legacy equipment and Space Age storage retain their independent configurable preservation rates (0 stops spoilage; 1 is normal; 2–100 slows by the selected factor). New Mk rates and deep-freezer temperature-based preservation are independent of those settings. Other settings control legacy capacities, power, processing budgets, refresh intervals and optional large-factory optimisation.

- **Factorio 2.1** — current supported game version.
- **Space Age** — optional. Adds the freezing cargo bay and, when the required prototype is available, the freezing unloading bay.
- **Pyanodons and PyHardMode** — when the relevant Pyanodons compatibility mods are installed, refrigerator capacities are inherited from the corresponding vanilla chest prototypes. With PyIndustry installed, the freezing warehouse inherits the Py warehouse capacity. Capacities are read from the final prototypes, so changes made by PyHardMode to those prototypes are inherited.
- **Full Pyanodons / PyHardMode:** refrigeration research follows Py1, logistic science and Py2, with deep freezing at Py3; each equipment variant also requires its ordinary recipe. Enable PyAE's `py-enable-decay` startup setting if you want Py spoilage.
- **Factorio-Tiberium** — optional. Outside the full Py progression, when its fuel-cell prototype is available, the refrigerator recipe uses the Tiberium fuel cell instead of the uranium fuel cell.

The mod includes migrations for saves coming from Cold Chain Rework and for the preservation-inserter rename. Back up saves before changing between related mods or making a major mod change.

## Origins and credits

This is an independent fork and continuation, not an official collaboration with or endorsement by the upstream projects or contributors.

- **LightningMaster** — creator of the original Fridge / Cold Chain Logistics mod and its refrigeration mechanics.
- **PyBren** — created the Pyanodons adaptation and maintains Py Cold Chain Logistics.
- **Kabury** — creator of Cold Chain Rework, a subsequent fork with Pyanodons compatibility and balancing work.
- **Upstream Fridge contributors** — contributed preservation features, fixes and performance improvements incorporated into this continuation.

The current project draws on code, fixes, compatibility work and ideas from those development lines. Original copyright and licence notices are retained.

For version-specific changes, fixes and compatibility updates, see the **Changelog** tab.

License: MIT.
