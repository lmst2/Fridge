# Py Cold Chain Logistics

Refrigeration and cold-chain logistics for spoilable items in Factorio 2.1. Preserve items throughout your factory, from storage and automated handling to rail transport and Space Age platforms.

## Features

- **Refrigerators** — slow item spoilage by 20× by default. The preservation rate is configurable.
- **Logistic refrigerators** — passive-provider, requester and buffer variants for automated storage and distribution.
- **Freezing warehouse** — large, powered storage that stops spoilage while operating. Its power consumption and stored energy capacity are configurable.
- **Preservation wagon** — refrigerated cargo transport that slows spoilage during rail journeys.
- **Preservation inserters** — fast, long-handed and bulk variants keep spoilable items fresh while held. A stack variant is available with Space Age.
- **Space Age cargo handling** — a freezing cargo bay and, where supported, a freezing unloading bay add bonus capacity to the platform hub. Factorio exposes one shared hub inventory, so this mod assigns connected bays deterministic ranges in ascending entity unit-number order. Only ranges allocated to this mod's freezing bays are preserved; the hub's original slots and ordinary cargo-bay ranges are not. Quality-scaled capacities and bays separated by ordinary cargo bays are accounted for.
- **Distributed preservation processing** — preservation work is spread across ticks using a workload budget and refresh intervals, rather than processing every tracked inventory in one tick.

## Preservation settings

The **Freezing Rate** setting controls the spoilage slowdown for refrigerators, logistic refrigerators, preservation wagons and preservation inserters. Its default is 20.

Additional settings control storage capacities, freezing-warehouse power, the preservation workload budget, refresh intervals, how quickly machine-fed items are detected, and an optional large-factory optimisation. These are available in Factorio's Mod settings.

A freezing warehouse stops spoilage while it has power. If it runs out of power, its contents spoil normally. On Space Age platforms, this mod allocates the shared hub inventory to connected cargo bays in entity unit-number order and preserves only the ranges assigned to its freezing bays. This is a deterministic mod-defined allocation, not a separate inventory for each bay.

## Compatibility

- **Factorio 2.1** — current supported game version.
- **Space Age** — optional. Adds the freezing cargo bay and, when the required prototype is available, the freezing unloading bay.
- **Pyanodons and PyHardMode** — when the relevant Pyanodons compatibility mods are installed, refrigerator capacities are inherited from the corresponding vanilla chest prototypes. With PyIndustry installed, the freezing warehouse inherits the Py warehouse capacity. Capacities are read from the final prototypes, so changes made by PyHardMode to those prototypes are inherited.
- **Factorio-Tiberium** — optional. When its fuel-cell prototype is available, the refrigerator recipe uses the Tiberium fuel cell instead of the uranium fuel cell.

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
