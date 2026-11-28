--- Compatibility checks that run with and without Space Age.

local config = require("script.config")

test("the refrigeration mod loads in the selected game configuration", function()
    assert(prototypes.entity["refrigerater"],
        "The refrigeration entity prototype is missing")
    assert(config.freeze_rates and config.freeze_rates >= 1,
        "The runtime preservation-rate setting was not loaded")
    assert(config.SLOT_BUDGET and config.SLOT_BUDGET > 0,
        "The scheduler slot budget was not loaded")

    if script.active_mods["space-age"] then
        assert(prototypes.item["yumako"]
            and prototypes.item["yumako"].get_spoil_ticks() > 0,
            "The Space Age test configuration did not load its spoilable item")
    else
        assert(not prototypes.item["yumako"],
            "The base-game-only test configuration unexpectedly loaded Space Age content")
    end
end)
