#!/usr/bin/env bash
# Exercise historical source trees in real saved games. A test-only candidate
# version forces Factorio's real upgrade lifecycle even before release prep.
set -euo pipefail

dir="$(realpath "$1")"
root="$(git rev-parse --show-toplevel)"
candidate="$dir/upgrade-candidate"
mkdir -p "$candidate" "$dir/saves"
git archive HEAD | tar -x -C "$candidate"
python - "$candidate/info.json" "$dir/mods/mod-list.json" <<'PY'
import json
import sys
from pathlib import Path

info, mod_list = map(Path, sys.argv[1:])
data = json.loads(info.read_text())
if tuple(map(int, data["version"].split("."))) <= (1, 2, 0):
    data["version"] = "1.2.1"
info.write_text(json.dumps(data))
data = json.loads(mod_list.read_text())
mods = {entry["name"]: entry for entry in data["mods"]}
mods["factorio-test"] = {"name": "factorio-test", "enabled": False}
mods["py-cold-chain-release-upgrade-test"] = {
    "name": "py-cold-chain-release-upgrade-test", "enabled": True}
mod_list.write_text(json.dumps({"mods": list(mods.values())}))
PY
ln -sfn "$root/test-configs/release-upgrade-fixture" "$dir/mods/py-cold-chain-release-upgrade-test"

# The test runner deliberately suppresses autosaves. Generate and migrate
# the live save on a loopback-only headless server, then reload in test mode.
python - "$dir/upgrade-server-settings.json" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads((Path.home() / "factorio/data/server-settings.example.json").read_text())
data.update(name="Local migration test", visibility={"public": False, "lan": False},
            require_user_verification=False, auto_pause=False, autosave_interval=0)
Path(sys.argv[1]).write_text(json.dumps(data))
PY

save_on_server() {
    local input="$1" output="$2" logfile="$3" marker="$4"
    factorio --start-server "$input" --server-settings "$dir/upgrade-server-settings.json" \
        --bind 127.0.0.1 --port 34197 --mod-directory "$dir/mods" -c "$dir/config.ini" > "$logfile" 2>&1 &
    local pid=$!
    local completed=false
    for _ in $(seq 1 120); do
        if [[ -f "$output" ]] && unzip -tq "$output" > /dev/null 2>&1 && grep -q "$marker" "$logfile"; then
            completed=true
            break
        fi
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        if grep -q "Error while running event" "$logfile"; then break; fi
        sleep 1
    done
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" || true
    if [[ "$completed" != true ]]; then
        tail -100 "$logfile"
        ls -l "$dir/saves"
        return 1
    fi
    grep -E "RELEASE-(SEED|UPGRADE)" "$logfile"
}

for entry in "1.0.2 019b38553759d02c373eb653189fd6bdc2e2ff55" "1.1.0 a68e9c1f4c05dade9f70f8312c2198096bb6c5ad" "1.2.0 361c87adbabede45fe4a465480f21ed8a8ee162f"; do
    read -r version previous <<< "$entry"
    history="$dir/previous-$version"
    git fetch --no-tags --depth=1 origin "$previous"
    mkdir -p "$history"
    git archive "$previous" | tar -x -C "$history"
    ln -sfn "$history" "$dir/mods/pyColdChainLogistics"
    rm -f "$dir/mods/mod-settings.dat" "$dir/saves/legacy-upgrade-ready.zip" "$dir/saves/legacy-upgrade-migrated.zip"
    factorio --create "$dir/previous-$version-seed.zip" --mod-directory "$dir/mods" -c "$dir/config.ini"
    save_on_server "$dir/previous-$version-seed.zip" "$dir/saves/legacy-upgrade-ready.zip" "$dir/release-seed-$version.log" "RELEASE-SEED PASS: $version"

    ln -sfn "$candidate" "$dir/mods/pyColdChainLogistics"
    save_on_server "$dir/saves/legacy-upgrade-ready.zip" "$dir/saves/legacy-upgrade-migrated.zip" "$dir/release-upgrade-$version.log" "RELEASE-UPGRADE PASS: $version"

    factorio --test-save "$dir/saves/legacy-upgrade-migrated.zip" --test-arg release-reload --test-ticks 10 --mod-directory "$dir/mods" -c "$dir/config.ini" | tee "$dir/release-reload-$version.log"
    grep -q "RELEASE-RELOAD PASS: $version" "$dir/release-reload-$version.log"
done

ln -sfn "$root" "$dir/mods/pyColdChainLogistics"
