"""Assert Py progression against the actual Factorio data-stage output."""

import argparse
import json
from collections import defaultdict
from pathlib import Path

SCIENCE = [
    "automation-science-pack", "py-science-pack-1", "logistic-science-pack",
    "py-science-pack-2", "chemical-science-pack", "py-science-pack-3",
]
# Technology -> (number of cumulative science packs, exact unlocked recipes).
EXPECTED = {
    "refrigerater": (2, ["refrigerater"]),
    "preservation-wagon": (2, ["preservation-wagon"]),
    "preservation-long-inserter-tech": (2, ["preservation-long-inserter"]),
    "preservation-fast-inserter": (3, ["preservation-fast-inserter"]),
    "logistic-refrigerater": (3, [
        "logistic-refrigerater-passive-provider",
        "logistic-refrigerater-requester", "logistic-refrigerater-buffer",
    ]),
    "preservation-bulk-inserter-tech": (4, ["preservation-bulk-inserter"]),
    "preservation-warehouse-tech": (6, ["preservation-warehouse"]),
}

CAPACITIES = [
    ("container", "refrigerater", "steel-chest"),
    ("container", "preservation-warehouse", "py-warehouse-basic"),
    ("cargo-wagon", "preservation-wagon", "cargo-wagon"),
    *[("logistic-container", "logistic-refrigerater-" + kind, kind + "-chest")
      for kind in ("passive-provider", "requester", "buffer")],
]

def name(entry):
    return entry["name"] if isinstance(entry, dict) else entry[0]


# Candidate inputs are intentionally explicit: we are designing a small
# thermal progression, not trying to enumerate every item in the modpack.
THERMAL_EQUIPMENT = [
    "inserter", "long-handed-inserter", "fast-inserter", "bulk-inserter",
    "steel-chest", "passive-provider-chest", "requester-chest", "buffer-chest",
    "cargo-wagon", "py-warehouse-basic",
]
THERMAL_MATERIALS = [
    "engine-unit", "electric-engine-unit", "electronic-circuit",
    "advanced-circuit", "processing-unit", "plastic-bar", "rubber",
    "steel-plate", "copper-plate", "aluminium-plate", "titanium-plate",
    "niobium-plate", "small-parts-01", "small-parts-02", "mechanical-parts-01", "mechanical-parts-02",
    "electronics-mk01", "electronics-mk02", "fan", "pump", "heat-exchanger",
    "heating-system", "cryocooler", "cryostat", "cooling-system", "battery-mk01",
]
# Latest acceptable research gates for the agreed first design. The actual
# variant recipe and full prerequisite assertions belong to the prototype batch.
THERMAL_EQUIPMENT_GATES = dict(zip(THERMAL_EQUIPMENT, (
    1, 2, 3, 4, 1, 3, 3, 3, 2, 2,
)))
THERMAL_MATERIAL_GATES = {
    "engine-unit": 2, "electronic-circuit": 2, "plastic-bar": 2,
    "pump": 3, "rubber": 3, "niobium-plate": 3,
    "electric-engine-unit": 4, "advanced-circuit": 4,
    "heat-exchanger": 6, "processing-unit": 6,
}
PY_SCIENCE_RANK = {pack: rank for rank, pack in enumerate(
    SCIENCE + ["production-science-pack", "py-science-pack-4",
               "utility-science-pack", "space-science-pack"], start=1)}
PY_SCIENCE_RANK["military-science-pack"] = 3


def audit_thermal_inputs(recipes, unlocks, producers, ancestors, science):
    # Report the actual final prototype data. Research tier is a lower
    # bound: a machine, feedstock or alternative producer can add further
    # constraints. Unknown packs are not silently treated as early research.
    tech_ranks = {}

    def tech_rank(technology):
        if technology not in tech_ranks:
            packs = set().union(*(science(t) for t in
                                 {technology} | ancestors(technology)))
            tech_ranks[technology] = max(
                (PY_SCIENCE_RANK.get(p, 99) for p in packs), default=0)
        return tech_ranks[technology]

    def recipe_gate(recipe_name):
        if recipes[recipe_name].get("enabled", True):
            return 0, "enabled by default"
        technologies = sorted(unlocks[recipe_name], key=lambda t: (tech_rank(t), t))
        if not technologies:
            return 99, "no visible research unlock"
        rank = tech_rank(technologies[0])
        return rank, ", ".join(t for t in technologies if tech_rank(t) == rank)

    def rank_label(rank):
        labels = ["start", "automation", "Py1", "logistic", "Py2",
                  "chemical", "Py3", "production", "Py4", "utility", "space"]
        return labels[rank] if rank < len(labels) else "unknown"

    def describe_ingredient(item):
        if isinstance(item, dict):
            return f"{item.get('amount', '?')} {name(item)}"
        return f"{item[1]} {name(item)}"

    print("\nTHERMAL INPUT AUDIT — nominal research gates from final prototypes")
    print("These are research bounds, not proof of full production-chain access.")
    for label, items in (("Equipment", THERMAL_EQUIPMENT),
                         ("Materials", THERMAL_MATERIALS)):
        print(f"\n{label}")
        for item in items:
            routes = sorted(producers[item], key=lambda r: (recipe_gate(r)[0], r))
            if not routes:
                print(f"  {item}: no visible producer found")
                continue
            best = recipe_gate(routes[0])[0]
            # Prefer the recipe with the canonical equipment/item ID, plus
            # up to two other earliest routes for alternative Py processes.
            selected = ([item] if item in routes else [])
            selected += [r for r in routes if r not in selected
                         and recipe_gate(r)[0] == best][:2]
            if not selected:
                selected = routes[:1]
            for recipe_name in selected:
                recipe = recipes[recipe_name]
                rank, gate = recipe_gate(recipe_name)
                ingredients = ", ".join(describe_ingredient(i)
                                        for i in recipe.get("ingredients", []))
                print(f"  {item}: {rank_label(rank)} | {recipe_name} | "
                      f"{gate} | {ingredients}")

    for item, tier in THERMAL_EQUIPMENT_GATES.items():
        assert item in producers[item], f"{item}: ordinary recipe missing"
        rank, gate = recipe_gate(item)
        assert rank <= tier, (item, rank_label(rank), gate, rank_label(tier))
    for item, tier in THERMAL_MATERIAL_GATES.items():
        assert any(recipe_gate(r)[0] <= tier for r in producers[item]), (
            item, f"no known producer by {rank_label(tier)}")
    print("PASS: thermal design equipment and material research-gate bounds.")


def check(data):
    technologies, recipes = data["technology"], data["recipe"]
    unlocks, visible_unlocks, producers = defaultdict(set), defaultdict(set), defaultdict(set)
    for tech_name, tech in technologies.items():
        for effect in tech.get("effects", []):
            if effect["type"] == "unlock-recipe":
                unlocks[effect["recipe"]].add(tech_name)
                if tech.get("enabled", True) and not tech.get("hidden", False):
                    visible_unlocks[effect["recipe"]].add(tech_name)
    for recipe_name, recipe in recipes.items():
        if recipe.get("hidden", False):
            continue
        for product in recipe.get("results", []):
            if isinstance(product, dict) and product.get("type", "item") != "item":
                continue
            producers[name(product)].add(recipe_name)

    def ancestors(tech_name):
        seen = set()
        pending = list(technologies[tech_name].get("prerequisites", []))
        while pending:
            prereq = pending.pop()
            if prereq not in seen:
                seen.add(prereq)
                pending.extend(technologies[prereq].get("prerequisites", []))
        return seen

    def science(tech_name):
        return {name(p) for p in technologies[tech_name].get("unit", {}).get("ingredients", [])}

    for tech_name, (tier, recipe_names) in EXPECTED.items():
        tech = technologies[tech_name]
        assert tech.get("hidden") and not tech.get("enabled", True), tech_name
        packs = science(tech_name)
        assert packs == set(SCIENCE[:tier]), (tech_name, packs)
        prereqs = ancestors(tech_name)
        assert tech_name not in prereqs, f"Cycle at {tech_name}"
        for prereq in prereqs:
            assert science(prereq) <= packs, (tech_name, prereq, science(prereq) - packs)
        actual = {effect["recipe"] for effect in tech["effects"]
                  if effect["type"] == "unlock-recipe"}
        assert actual == set(recipe_names), (tech_name, actual)
        for recipe_name in recipe_names:
            recipe = recipes[recipe_name]
            assert not recipe.get("enabled", True), f"{recipe_name} available before research"
            assert unlocks[recipe_name] == {tech_name}, (recipe_name, unlocks[recipe_name])
            for ingredient in recipe["ingredients"]:
                item = name(ingredient)
                assert any(
                    recipes[producer].get("enabled", True) or unlocks[producer] & prereqs
                    for producer in producers[item]
                    if any(name(p) == item for p in recipes[producer]["results"])
                ), f"{recipe_name}: {item} has no producer unlocked by its prerequisites"
            print(f"PASS {recipe_name}: {', '.join(SCIENCE[:tier])}; "
                  f"ingredients: {', '.join(name(i) for i in recipe['ingredients'])}")

    # Verify the earlier recipes remain free of late-game components, and
    # each logistic upgrade actually consumes its ordinary counterpart.
    assert {name(i) for i in recipes["refrigerater"]["ingredients"]} == {
        "steel-chest", "engine-unit", "electronic-circuit", "plastic-bar"}
    assert {name(i) for i in recipes["preservation-wagon"]["ingredients"]} == {
        "cargo-wagon", "refrigerater", "electronic-circuit"}
    for kind in ("passive-provider", "requester", "buffer"):
        assert {name(i) for i in recipes["logistic-refrigerater-" + kind]["ingredients"]} == {
            kind + "-chest", "refrigerater", "electronic-circuit"}
    for prototype_type, target, source in CAPACITIES:
        actual = data[prototype_type][target]["inventory_size"]
        expected = data[prototype_type][source]["inventory_size"]
        assert actual == expected, (target, actual, expected)
        print(f"PASS {target}: {actual} slots, matching {source}")
    print("PASS: 7 technologies, 9 recipe unlocks and ingredient prerequisites, "
          "and 6 inherited capacities.")
    audit_thermal_inputs(recipes, visible_unlocks, producers, ancestors, science)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("data", type=Path)
    args = parser.parse_args()
    check(json.loads(args.data.read_text(encoding="utf-8")))
