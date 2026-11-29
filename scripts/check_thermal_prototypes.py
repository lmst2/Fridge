"""Check the generated thermal prototypes against actual loaded Factorio data."""

import argparse
import json
from collections import defaultdict
from pathlib import Path

EQUIPMENT = {
    "inserter": ("inserter", 1),
    "long-handed-inserter": ("inserter", 1),
    "fast-inserter": ("inserter", 1),
    "bulk-inserter": ("inserter", 2),
    "steel-chest": ("container", 4),
    "passive-provider-chest": ("logistic-container", 4),
    "active-provider-chest": ("logistic-container", 4),
    "storage-chest": ("logistic-container", 4),
    "requester-chest": ("logistic-container", 4),
    "buffer-chest": ("logistic-container", 4),
    "cargo-wagon": ("cargo-wagon", 8),
}

PY_STORAGE = {
    f"py-{family}-{role}": ("container" if role == "basic" else "logistic-container", units)
    for family, units in (("shed", 8), ("storehouse", 16), ("warehouse", 24), ("deposit", 32))
    for role in ("basic", "passive-provider", "active-provider", "storage", "requester", "buffer")
}

PY_PACKS = [
    ["automation-science-pack", "py-science-pack-1"],
    ["logistic-science-pack"], ["py-science-pack-2"],
    ["chemical-science-pack", "py-science-pack-3"],
]
BASE_PACKS = [
    ["automation-science-pack", "logistic-science-pack"],
    ["chemical-science-pack"], ["production-science-pack"],
    ["utility-science-pack"],
]
MECHANICAL_FIELDS = (
    "collision_box", "collision_mask", "selection_box", "inventory_size",
    "logistic_mode", "trash_inventory_size", "max_logistic_slots", "inventory_type",
    "rotation_speed", "extension_speed",
    "energy_per_movement", "energy_per_rotation", "energy_source",
    "pickup_position", "insert_position", "stack_size_bonus",
    "max_health", "heating_energy", "surface_conditions",
)


TIER_TINTS = (
    (0.7, 0.9, 1), (0.35, 0.7, 1),
    (0.65, 0.4, 1), (0.35, 0.95, 0.95),
)


def colour(tint=None):
    if tint is None:
        return (1, 1, 1, 1)
    if isinstance(tint, dict):
        channels = [tint.get(c, 0) for c in "rgb"]
        alpha = tint.get("a")
    else:
        channels = tint[:3]
        alpha = tint[3] if len(tint) > 3 else None
    scale = 255 if max(*channels, alpha or 0) > 1 else 1
    return (*[c / scale for c in channels], 1 if alpha is None else alpha / scale)


def check_icons(source, layers, tier):
    original = source.get("icons") or [{"icon": source["icon"]}]
    assert len(layers) == len(original) + 1, layers
    assert layers[-1]["icon"].endswith(f"thermal-mk{tier}.png"), layers
    assert colour(layers[-1].get("tint")) == (1, 1, 1, 1), layers[-1]
    for before, after in zip(original, layers[:-1]):
        assert before["icon"] == after["icon"], (before, after)
        expected = tuple(a * b for a, b in zip(colour(before.get("tint")), (*TIER_TINTS[tier - 1], 1)))
        actual = colour(after.get("tint"))
        assert all(abs(a - b) < 1e-5 for a, b in zip(actual, expected)), (after, expected)


def quantities(entries):
    return {e["name"]: e["amount"] for e in entries}


def check(data, full_py, industry, space_age):
    recipes, tech = data["recipe"], data["technology"]
    items = {**data["item"], **data.get("item-with-entity-data", {})}
    equipment = dict(EQUIPMENT)
    if industry:
        equipment.update(PY_STORAGE)
    if space_age:
        equipment["stack-inserter"] = ("inserter", 4)

    expected = {}
    for ordinary, (kind, units) in equipment.items():
        for tier in range(1, 4):
            expected[f"refrigerated-{ordinary}-mk{tier}"] = (ordinary, kind, units, tier)
        if ordinary == "py-warehouse-basic":
            expected["freezing-py-warehouse-basic"] = (ordinary, kind, units, 4)

    actual = {n for n in items if n.startswith("refrigerated-") and
              n.endswith(("-mk1", "-mk2", "-mk3"))}
    if "freezing-py-warehouse-basic" in items:
        actual.add("freezing-py-warehouse-basic")
    assert actual == set(expected), (actual - set(expected), set(expected) - actual)

    for variant, (ordinary, kind, units, tier) in expected.items():
        base, entity = data[kind][ordinary], data[kind][variant]
        assert all(base.get(k) == entity.get(k) for k in MECHANICAL_FIELDS), (
            variant, [k for k in MECHANICAL_FIELDS if base.get(k) != entity.get(k)])
        assert entity["minable"]["result"] == variant, variant
        assert items[variant]["place_result"] == variant, variant
        assert items[variant]["stack_size"] == items[ordinary]["stack_size"], variant
        check_icons(items[ordinary], items[variant]["icons"], tier)
        check_icons(items[ordinary], entity["icons"], tier)
        if items[ordinary].get("dark_background_icons"):
            check_icons({"icons": items[ordinary]["dark_background_icons"]},
                        items[variant]["dark_background_icons"], tier)
        assert entity["localised_name"] == items[variant]["localised_name"]
        assert entity["localised_description"] == items[variant]["localised_description"]
        recipe = recipes[variant]
        assert not recipe.get("enabled", True), variant
        assert not recipe.get("hidden", False), variant
        required_tech = f"cold-chain-refrigeration-mk{tier}" if tier < 4 else "cold-chain-freezing"
        assert recipe.get("alternative_unlock_methods") == [required_tech], variant
        assert quantities(recipe["results"]) == {variant: 1}, variant
        prior = ordinary if tier == 1 else f"refrigerated-{ordinary}-mk{tier-1}"
        inputs = {prior: 1}
        if tier < 4:
            inputs[f"cold-chain-cooling-unit-mk{tier}"] = units
        else:
            inputs.update({"heat-exchanger": 2, "processing-unit": 2,
                           "electric-engine-unit": 4})
        assert quantities(recipe["ingredients"]) == inputs, variant
        next_upgrade = None
        if kind != "cargo-wagon":
            if tier < 3:
                next_upgrade = f"refrigerated-{ordinary}-mk{tier+1}"
            elif tier == 3 and ordinary == "py-warehouse-basic":
                next_upgrade = "freezing-py-warehouse-basic"
        assert entity.get("next_upgrade") == next_upgrade, variant
        if next_upgrade:
            assert entity["fast_replaceable_group"] == data[kind][next_upgrade]["fast_replaceable_group"]

    # Legacy research remains present with unchanged effects, but it no
    # longer appears in the visible progression or unlocks on fresh forces.
    retired = {
        "refrigerater", "logistic-refrigerater", "preservation-warehouse-tech",
        "preservation-wagon", "preservation-fast-inserter",
        "preservation-long-inserter-tech", "preservation-bulk-inserter-tech",
        "preservation-platform-warehouse",
    } & tech.keys()
    for name in retired:
        assert tech[name]["hidden"] and not tech[name].get("enabled", True), name
        for effect in tech[name].get("effects", []):
            if effect["type"] == "unlock-recipe":
                assert not recipes[effect["recipe"]].get("enabled", True), effect
    for name, technology in tech.items():
        if not technology.get("hidden", False) and technology.get("enabled", True):
            assert not retired.intersection(technology.get("prerequisites", [])), name

    if space_age:
        platform = tech["cold-chain-platform-freezing"]
        assert not platform.get("hidden", False) and platform.get("enabled", True)
        assert {"cold-chain-freezing", "space-platform"} <= set(platform["prerequisites"])
        freezer = "freezing-py-warehouse-basic" if industry else "freezing-warehouse"
        bays = {"preservation-platform-warehouse": ("cold-chain-freezing-cargo-bay", "cargo-bay")}
        if "preservation-platform-unloading-bay" in recipes:
            bays["preservation-platform-unloading-bay"] = (
                "cold-chain-freezing-unloading-bay", "landing-pad-unloading-bay")
            assert "landing-pad-unloading-bay" in platform["prerequisites"]
        assert {e["recipe"] for e in platform["effects"]} == {v[0] for v in bays.values()}
        for old, (new, ordinary) in bays.items():
            assert quantities(recipes[old]["ingredients"]) == {
                "preservation-warehouse": 1, ordinary: 1}
            assert quantities(recipes[new]["ingredients"]) == {freezer: 1, ordinary: 1}
            assert quantities(recipes[new]["results"]) == {old: 1}
            assert not recipes[new].get("enabled", True)
        print("PASS visible Space Age freezing bays use the new freezer and retain legacy recipes.")
    print(f"PASS {len(retired)} retired research prototypes are hidden and disabled by default.")

    # Each tier's research must grant access to its actual manufacturing
    # materials, and the equipment recipes must have no static unlocks yet.
    unlocks, producers = defaultdict(set), defaultdict(set)
    for name, t in tech.items():
        for effect in t.get("effects", []):
            if effect["type"] == "unlock-recipe":
                unlocks[effect["recipe"]].add(name)
    for name, r in recipes.items():
        if r.get("hidden", False):
            continue
        for result in r.get("results", []):
            if result.get("type", "item") == "item":
                producers[result["name"]].add(name)

    def ancestors(name):
        pending, seen = list(tech[name].get("prerequisites", [])), set()
        while pending:
            p = pending.pop()
            if p not in seen:
                seen.add(p)
                pending.extend(tech[p].get("prerequisites", []))
        return seen

    def science(name):
        return {i[0] for i in tech[name].get("unit", {}).get("ingredients", [])}

    def unlocked_ingredient(ingredient, prior_tech):
        return any(recipes[r].get("enabled", True) or unlocks[r] & prior_tech
                   for r in producers[ingredient])

    components = [
        {"engine-unit": 1, "electronic-circuit": 2, "plastic-bar": 10},
        {"pump": 1, "rubber": 4, "niobium-plate": 2} if full_py else
        {"pump": 1, "plastic-bar": 4, "battery": 2},
        {"electric-engine-unit": 1, "advanced-circuit": 1, "niobium-plate": 4}
        if full_py else
        {"electric-engine-unit": 1, "advanced-circuit": 1, "low-density-structure": 4},
    ]
    packs, previous = set(), None
    for tier, tier_packs in enumerate(PY_PACKS if full_py else BASE_PACKS, 1):
        packs.update(tier_packs)
        tech_name = f"cold-chain-refrigeration-mk{tier}" if tier < 4 else "cold-chain-freezing"
        t = tech[tech_name]
        assert not t.get("hidden", False), tech_name
        assert t.get("enabled", True), tech_name
        check_icons(items["refrigerater"], t["icons"], tier)
        prior = ancestors(tech_name)
        assert not prior.intersection(retired), tech_name
        assert tech_name not in prior and (previous is None or previous in prior), tech_name
        assert science(tech_name) == packs, (tech_name, science(tech_name), packs)
        assert all(science(p) <= packs for p in prior), tech_name
        if tier < 4:
            unit = f"cold-chain-cooling-unit-mk{tier}"
            check_icons({"icon": "__pyColdChainLogistics__/graphics/icon/cooling-unit.png"},
                        items[unit]["icons"], tier)
            r = recipes[unit]
            assert not r.get("enabled", True) and not r.get("hidden", False)
            assert quantities(r["results"]) == {unit: 4}
            assert quantities(r["ingredients"]) == components[tier-1]
            assert unlocks[unit] == {tech_name}, (unit, unlocks[unit])
            for item in components[tier-1]:
                assert unlocked_ingredient(item, prior), (tech_name, item)
        else:
            for item in ("heat-exchanger", "processing-unit", "electric-engine-unit"):
                assert unlocked_ingredient(item, prior), (tech_name, item)
        print(f"PASS {tech_name}: {', '.join(sorted(packs))}")
        previous = tech_name

    for name in expected:
        assert not unlocks[name], (name, unlocks[name])

    # The ordinary equipment gate must be real, visible and independent of
    # thermal research. Verify it against the final loaded technology tree.
    for ordinary, (kind, units) in equipment.items():
        if kind not in ("container", "logistic-container"):
            continue
        base_recipe = recipes[ordinary]
        gates = sorted(t for t in unlocks[ordinary]
                       if not tech[t].get("hidden", False) and tech[t].get("enabled", True))
        assert base_recipe.get("enabled", True) or gates, (ordinary, "No ordinary equipment unlock")
        print(f"STORAGE {ordinary}: {data[kind][ordinary]['inventory_size']} slots, "
              f"{units} cooling units, ordinary gate: {', '.join(gates) or 'default'}; "
              f"ordinary ingredients: {quantities(base_recipe['ingredients'])}")

    if not industry:
        name = "freezing-warehouse"
        assert items[name]["place_result"] == name
        check_icons(items["preservation-warehouse"], items[name]["icons"], 4)
        check_icons(items["preservation-warehouse"], data["container"][name]["icons"], 4)
        if items["preservation-warehouse"].get("dark_background_icons"):
            check_icons({"icons": items["preservation-warehouse"]["dark_background_icons"]},
                        items[name]["dark_background_icons"], 4)
        assert data["container"][name]["inventory_size"] == data["container"]["preservation-warehouse"]["inventory_size"]
        assert not recipes[name].get("enabled", True) and not recipes[name].get("hidden", False)
        assert quantities(recipes[name]["ingredients"]) == {
            "refrigerated-steel-chest-mk3": 4, "heat-exchanger": 2,
            "processing-unit": 2, "electric-engine-unit": 4}
        assert recipes[name]["alternative_unlock_methods"] == ["cold-chain-freezing"]
        assert not unlocks[name]
    name = "freezing-py-warehouse-basic" if industry else "freezing-warehouse"
    proxy = data["roboport"]["cold-chain-power-proxy"]
    assert proxy["collision_box"] == data["container"][name]["collision_box"]
    assert proxy["heating_energy"] == data["roboport"]["warehouse-power-proxy"]["heating_energy"] if space_age else True
    print(f"PASS {len(expected)} generated equipment variants, recipes, mechanical fields and upgrade paths.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("--full-py", action="store_true")
    parser.add_argument("--industry", action="store_true")
    parser.add_argument("--space-age", action="store_true")
    args = parser.parse_args()
    check(json.loads(args.data.read_text(encoding="utf-8")),
          args.full_py, args.industry or args.full_py, args.space_age)
