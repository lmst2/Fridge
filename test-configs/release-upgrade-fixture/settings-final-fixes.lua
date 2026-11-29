-- Historical settings are applied through their data-stage defaults. A
-- fixture cannot write runtime-global settings owned by another mod.
local version = mods.pyColdChainLogistics
if version == "1.0.2" or version == "1.1.0" or version == "1.2.0" then
    for name, value in pairs{
        ["fridge-freeze-rate"] = 7,
        ["fridge-wagon-freeze-rate"] = 11,
        ["fridge-inserter-freeze-rate"] = 17,
        ["fridge-warehouse-freeze-rate"] = 3,
        ["fridge-platform-freeze-rate"] = 4,
    } do
        local setting = data.raw["int-setting"][name]
        if setting then setting.default_value = value end
    end
end
