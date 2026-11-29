#!/usr/bin/env python3
"""Audit the built candidate ZIP, including thermal assets and translations."""
import json
from pathlib import Path
import re
import sys
import zipfile

root = Path(__file__).resolve().parents[1]
info = json.loads((root / "info.json").read_text())
prefix = f"{info['name']}_{info['version']}/"
archive = Path(sys.argv[1])
with zipfile.ZipFile(archive) as bundle:
    assert bundle.testzip() is None
    names = set(bundle.namelist())
    required = {
        "control.lua", "info.json", "script/thermal.lua", "script/cold.lua",
        "script/thermal-unlocks.lua", "script/legacy.lua",
        "compatibility/thermal-prototypes.lua", "graphics/icon/cooling-unit.png",
        *(f"graphics/icon/thermal-mk{i}.png" for i in range(1, 5)),
    }
    assert {prefix + name for name in required} <= names, "Missing runtime thermal files"
    assert not any(name.removeprefix(prefix).split("/")[0] in {
        "test-configs", "scripts", "mod-portal", ".github", "build"
    } for name in names), "A development-only directory entered the release ZIP"

    def cold_strings(path):
        text = bundle.read(prefix + path).decode("utf-8")
        section = text.split("[cold-chain]", 1)[1].split("\n[", 1)[0]
        lines = [line.split("=", 1) for line in section.splitlines()
                 if line.strip() and not line.startswith(";")]
        assert len(lines) == len({key for key, _ in lines}), f"Duplicate keys: {path}"
        return {key: sorted(re.findall(r"__\d+__", value)) for key, value in lines}

    english = cold_strings("locale/en/base.cfg")
    required_keys = {
        "refrigerated-variant", "freezing-variant", "refrigeration", "freezing",
        "cooling-unit", "cooling-unit-description", "refrigeration-description",
        "freezing-description", "freezing-warehouse", "freezing-unlock",
        "temperature", "heating-required", "conditional-unlock", "conditional-recipe",
    }
    assert required_keys <= english.keys(), "Incomplete English thermal locale"
    locales = sorted((root / "locale").glob("*/base.cfg"))
    for path in locales:
        relative = path.relative_to(root).as_posix()
        assert cold_strings(relative) == english, f"Thermal locale keys or placeholders differ: {relative}"
    print(f"THERMAL ZIP AUDIT PASS: {len(names)} files, {len(locales)} locales, {len(english)} keys each")
