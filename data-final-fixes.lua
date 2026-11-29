
-- Pyanodons capacity compatibility.
--
-- Copy final prototype capacities instead of maintaining separate values.
-- PyIndustry is supported independently of PyAlienLife: its warehouse
-- capacity is inherited whenever PyIndustry is installed.
--
-- The refrigerator, logistic refrigerator, and preservation-wagon capacity
-- adjustments below apply when both PyAlienLife and PyPostProcessing are
-- installed. In that configuration, other mods such as PyHardMode may have
-- already modified the vanilla chest prototypes.
--
-- Without the relevant Pyanodons mods, the mod keeps its own capacities.

-- Copy a storage capacity from one entity to another.
local function inherit_capacity(target_type, target_name,
                                source_type, source_name,
                                field)

    field = field or "inventory_size"

    local target = data.raw[target_type]
        and data.raw[target_type][target_name]

    local source = data.raw[source_type]
        and data.raw[source_type][source_name]

    assert(target, "Fridge: missing target " .. target_name)
    assert(source, "Fridge: missing source " .. source_name)

    assert(
        type(source[field]) == "number",
        "Fridge: missing capacity field on " .. source_name
    )

    target[field] = source[field]
end

-- PyIndustry can be installed without PyAlienLife. Its warehouse capacity
-- is independent of the full Pyanodons chest-capacity compatibility below.
if mods["pyindustry"] then
    inherit_capacity(
        "container", "preservation-warehouse",
        "container", "py-warehouse-basic"
    )
end

if mods["pyalienlife"] and mods["pypostprocessing"] then
    -- Basic refrigerator: match the steel chest.
    inherit_capacity(
        "container", "refrigerater",
        "container", "steel-chest"
    )

    -- Logistic refrigerators: match their equivalent chests.
    inherit_capacity(
        "logistic-container", "logistic-refrigerater-passive-provider",
        "logistic-container", "passive-provider-chest"
    )

    inherit_capacity(
        "logistic-container", "logistic-refrigerater-requester",
        "logistic-container", "requester-chest"
    )

    inherit_capacity(
        "logistic-container", "logistic-refrigerater-buffer",
        "logistic-container", "buffer-chest"
    )

    -- Preservation wagon: match the normal cargo wagon.
    inherit_capacity(
        "cargo-wagon", "preservation-wagon",
        "cargo-wagon", "cargo-wagon"
    )

    -- Space platform storage uses inventory_size_bonus instead.
    -- These prototypes are only created with Space Age.
    if mods["space-age"] then
        inherit_capacity(
            "cargo-bay", "preservation-platform-warehouse",
            "cargo-bay", "cargo-bay",
            "inventory_size_bonus"
        )

        -- The unloading bay is optional in the upstream mod.
        local bays = data.raw["cargo-bay"]

        if bays and bays["preservation-platform-unloading-bay"] then
            inherit_capacity(
                "cargo-bay", "preservation-platform-unloading-bay",
                "cargo-bay", "landing-pad-unloading-bay",
                "inventory_size_bonus"
            )
        end
    end

    require("compatibility.py-progression")
end

-- Thermal prototypes are generated for every supported configuration.
require("compatibility.thermal-prototypes")

-- Retire the old research tree only after all compatibility prototypes exist.
require("compatibility.retire-legacy-research")
