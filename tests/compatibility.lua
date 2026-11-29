--- Compatibility checks that run with and without Space Age.

local config = require("script.config")
local research_test = require("tests.thermal_research")
local storage_test = require("tests.storage")

test("the refrigeration mod loads in the selected game configuration", function()
    assert(prototypes.entity["refrigerater"],
        "The refrigeration entity prototype is missing")
    assert(config.rates
        and config.rates.fridge >= 0
        and config.rates.wagon >= 0
        and config.rates.inserter >= 0
        and config.rates.warehouse >= 0
        and config.rates.platform >= 0,
        "The five runtime preservation-rate settings were not loaded")
    assert(config.SLOT_BUDGET and config.SLOT_BUDGET > 0,
        "The scheduler slot budget was not loaded")

    if script.active_mods["pyindustry"] then
        assert(not script.active_mods["pyalienlife"],
            "The standalone PyIndustry test unexpectedly loaded PyAlienLife")
        assert(script.active_mods["pypostprocessing"],
            "PyIndustry did not load its required PyPostProcessing dependency")

        local py_warehouse = prototypes.entity["py-warehouse-basic"]
        local preservation_warehouse = prototypes.entity["preservation-warehouse"]
        assert(py_warehouse and preservation_warehouse,
            "The PyIndustry or preservation warehouse prototype is missing")

        local py_capacity = py_warehouse.get_inventory_size(defines.inventory.chest)
        local preservation_capacity = preservation_warehouse.get_inventory_size(
            defines.inventory.chest)
        assert(py_capacity and preservation_capacity == py_capacity,
            "The freezing warehouse did not inherit the standalone PyIndustry warehouse capacity")
    end

    if script.active_mods["space-age"] then
        assert(prototypes.item["yumako"]
            and prototypes.item["yumako"].get_spoil_ticks() > 0,
            "The Space Age test configuration did not load its spoilable item")
    else
        assert(not prototypes.item["yumako"],
            "The base-game-only test configuration unexpectedly loaded Space Age content")
    end
end)

test("default preservation rates match the equipment balance", function()
    for name, expected in pairs{
        ["fridge-freeze-rate"] = 5,
        ["fridge-wagon-freeze-rate"] = 10,
        ["fridge-inserter-freeze-rate"] = 20,
        ["fridge-warehouse-freeze-rate"] = 0,
        ["fridge-platform-freeze-rate"] = 0,
    } do
        local setting = assert(prototypes.mod_setting[name], "Missing setting: " .. name)
        assert(setting.default_value == expected, "Unexpected default: " .. name)
    end
end)


test("thermal equipment recipes follow actual per-force research in both orders", function()
    research_test.run()
end)

test("refrigerated storage inherits capacity, logistics and bounded passive chunks", function()
    storage_test.run()
end)
