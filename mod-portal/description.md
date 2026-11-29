# Py Cold Chain Logistics

Refrigeration and cold-chain logistics for spoilable items in Factorio 2.1. Preserve items throughout your factory, from storage and automated handling to rail transport and Space Age platforms.

## Features

- **Refrigerators** — slow item spoilage by 5× by default. The preservation rate is configurable.
- **Logistic refrigerators** — passive-provider, requester and buffer variants for automated storage and distribution.
- **Freezing warehouse** — large, powered storage with a configurable preservation rate. Preservation operates only while the warehouse has power.
- **Preservation wagon** — refrigerated cargo transport that slows spoilage during rail journeys.
- **Preservation inserters** — fast, long-handed and bulk variants keep spoilable items fresh while held. A stack variant is available with Space Age.
- **Space Age cargo handling** — a freezing cargo bay and, where supported, a freezing unloading bay add bonus capacity to the platform hub. Factorio exposes one shared hub inventory, so this mod assigns connected bays deterministic ranges in ascending entity unit-number order. Only ranges allocated to this mod's freezing bays are preserved; the hub's original slots and ordinary cargo-bay ranges are not. Quality-scaled capacities and bays separated by ordinary cargo bays are accounted for.
- **Distributed preservation processing** — preservation work is spread across ticks using a workload budget and refresh intervals, rather than processing every tracked inventory in one tick.

## Preservation settings

Preservation rates are independently configurable for refrigerators and logistic refrigerators, preservation wagons, preservation inserters, powered freezing warehouses, and Space Age freezing-bay storage.

All five settings use the same scale: **0** stops spoilage completely, **1** gives normal spoilage, and **2–100** slows spoilage by that factor. The defaults are 5 for refrigerators, 10 for wagons, 20 for inserters, and 0 for freezing warehouses and Space Age storage. A freezing warehouse preserves items only while it has power.

Configured rates are not forcibly reset. Saves upgrading from the legacy shared-rate version migrate their previous shared rate to the new wagon and inserter settings. Additional settings control storage capacities, freezing-warehouse power, the preservation workload budget, refresh intervals, how quickly machine-fed items are detected, and an optional large-factory optimisation.

On Space Age platforms, this mod allocates the shared hub inventory to connected cargo bays in entity unit-number order and preserves only the ranges assigned to its freezing bays. This is a deterministic mod-defined allocation, not a separate inventory for each bay.

## Compatibility

- **Factorio 2.1** — current supported game version.
- **Space Age** — optional. Adds the freezing cargo bay and, when the required prototype is available, the freezing unloading bay.
- **Pyanodons and PyHardMode** — when the relevant Pyanodons compatibility mods are installed, refrigerator capacities are inherited from the corresponding vanilla chest prototypes. With PyIndustry installed, the freezing warehouse inherits the Py warehouse capacity. Capacities are read from the final prototypes, so changes made by PyHardMode to those prototypes are inherited.
- **Full Pyanodons / PyHardMode:** progression follows the final Py science tree: basic refrigerators, preservation wagons and long-handed inserters at Py1; logistic refrigerators and fast inserters at logistic science; bulk inserters at Py2; powered freezing warehouses at Py3. The early recipes avoid nuclear fuel and higher-tier circuits; logistic refrigerators upgrade the corresponding ordinary chests. Existing inserter research is carried over to the split technologies when their new prerequisites are already researched. Power mechanics and capacities are unchanged. Partial Py installations retain their existing progression. For Py's optional decay mechanics, enable PyAE's `py-enable-decay` startup setting.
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
