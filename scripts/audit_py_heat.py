"""Report actual heat mechanics from the pinned mod pack's final prototypes."""
import json
import re
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text())
units = {"": 1, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12}


def quantity(value):
    if isinstance(value, (int, float)):
        return value
    m = re.fullmatch(r"([0-9.eE+-]+)\s*([kMGT]?)[JW]", value or "")
    return float(m[1]) * units[m[2]] if m else 0


def report(kind, name, heat, power, producer):
    start = heat.get("default_temperature", 15)
    working = heat.get("min_working_temperature", 15)
    specific = quantity(heat.get("specific_heat"))
    watts = quantity(power)
    seconds = max(0, working - start) * specific / watts if watts else 0
    print(f"PY-HEAT {kind}/{name}: initial={start}C working={working}C "
          f"max={heat.get('max_temperature')}C specific={specific:g}J/C "
          f"power={watts:g}W {'ideal warmup' if producer else 'equivalent consumption'}={seconds:.2f}s")


for name, proto in sorted(data.get("reactor", {}).items()):
    if proto.get("heat_buffer"):
        report("reactor", name, proto["heat_buffer"], proto.get("consumption"), True)

for kind in ("assembling-machine", "furnace", "boiler", "generator", "mining-drill"):
    for name, proto in sorted(data.get(kind, {}).items()):
        heat = proto.get("energy_source", {})
        if heat.get("type") == "heat":
            report(kind, name, heat, proto.get("energy_usage", proto.get("energy_consumption")), False)
