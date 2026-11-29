#!/usr/bin/env bash
# Run both revisions on the same runner and same Factorio installation.
set -euo pipefail
dir="$(realpath "$1")"
root="$(git rev-parse --show-toplevel)"
previous=a68e9c1f4c05dade9f70f8312c2198096bb6c5ad
git fetch --no-tags --depth=1 origin "$previous"
mkdir -p "$dir/benchmark-old" "$dir/benchmark-new"
git archive "$previous" | tar -x -C "$dir/benchmark-old"
git archive HEAD | tar -x -C "$dir/benchmark-new"
python - "$dir/mods/mod-list.json" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
data = json.loads(p.read_text())
for mod in data["mods"]:
    if mod["name"] in ("factorio-test", "py-cold-chain-release-upgrade-test"):
        mod["enabled"] = False
p.write_text(json.dumps(data))
PY
rm -f "$dir/mods/mod-settings.dat"
for revision in old new; do
    source="$dir/benchmark-$revision"
    cp "$root/test-configs/thermal-benchmark.lua" "$source/tests/thermal-benchmark.lua"
    printf '\nif script.test_arg and script.test_arg:match("^benchmark-") then require("tests.thermal-benchmark") end\n' >> "$source/control.lua"
    ln -sfn "$source" "$dir/mods/pyColdChainLogistics"
    factorio --create "$dir/benchmark-$revision.zip" --map-gen-seed 12345 --mod-directory "$dir/mods" -c "$dir/config.ini"
    cases=(legacy-small legacy-large)
    if [[ "$revision" == new ]]; then cases+=(freezer-small freezer-large mk1 mk2 mk3); fi
    for case in "${cases[@]}"; do
        factorio --test-save "$dir/benchmark-$revision.zip" --test-arg "benchmark-$case" --test-ticks 1800 --mod-directory "$dir/mods" -c "$dir/config.ini" | tee "$dir/benchmark-$revision-$case.log"
        grep -F "BENCH $case |" "$dir/benchmark-$revision-$case.log"
        cp "$dir/script-output/benchmark-$case.txt" "$dir/benchmark-$revision-$case.txt"
        cat "$dir/benchmark-$revision-$case.txt"
    done
done
python - "$dir" <<'PY'
import re, sys
from pathlib import Path
directory = Path(sys.argv[1])
def read(revision, name):
    return {key: float(value) for key, value in re.findall(
        r"(\w+)=([\d.]+)", (directory / f"benchmark-{revision}-{name}.txt").read_text())}
for name in ("legacy-small", "legacy-large"):
    old, new = read("old", name), read("new", name)
    for key in ("fridges", "warehouses", "slots", "queue", "cold_states"):
        assert old[key] == new[key], (name, key, old, new)
    assert new["work_per_tick"] <= old["work_per_tick"] * 1.02, (name, old, new)
    assert new["max_gap"] <= old["max_gap"] + 20, (name, old, new)
for size in ("small", "large"):
    old, freezer = read("new", f"legacy-{size}"), read("new", f"freezer-{size}")
    for key in ("fridges", "warehouses", "slots", "queue"):
        assert old[key] == freezer[key], (size, key, old, freezer)
    assert freezer["cold_states"] == freezer["warehouses"], (size, freezer)
    assert freezer["work_per_tick"] <= old["work_per_tick"] * 1.02, (size, old, freezer)
    assert freezer["max_gap"] <= old["max_gap"] + 20, (size, old, freezer)
tiers = [read("new", f"mk{i}") for i in (1, 2, 3)]
for other in tiers[1:]:
    for key in ("fridges", "warehouses", "slots", "queue", "cold_states"):
        assert other[key] == tiers[0][key], (key, tiers)
print("BENCH COMPARISON PASS")
PY
ln -sfn "$root" "$dir/mods/pyColdChainLogistics"
