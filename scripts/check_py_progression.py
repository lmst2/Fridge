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


def check(data):
    technologies, recipes = data["technology"], data["recipe"]
    unlocks, producers = defaultdict(set), defaultdict(set)
    for tech_name, tech in technologies.items():
        if not tech.get("enabled", True) or tech.get("hidden", False):
            continue
        for effect in tech.get("effects", []):
            if effect["type"] == "unlock-recipe":
                unlocks[effect["recipe"]].add(tech_name)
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


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("data", type=Path)
    args = parser.parse_args()
    check(json.loads(args.data.read_text(encoding="utf-8")))
