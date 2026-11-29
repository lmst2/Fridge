-- Thermal variants shared by the data stage and runtime.
-- Ordinary item, recipe and entity IDs coincide for these supported machines.
-- Keep the legacy 1.1.0 IDs separate: their rates and recipes are unchanged.
local thermal = {}

-- Only these passive tiers are active. The powered freezer stays staged.
thermal.active_tiers = 3

thermal.tiers = {
    { id = "cold-chain-refrigeration-mk1", rate_key = "mk1", rate = 5,  count = 50 },
    { id = "cold-chain-refrigeration-mk2", rate_key = "mk2", rate = 10, count = 100 },
    { id = "cold-chain-refrigeration-mk3", rate_key = "mk3", rate = 20, count = 200 },
    { id = "cold-chain-freezing", rate_key = "warehouse", rate = 0, count = 1500 },
}

thermal.equipment = {
    { ordinary = "inserter",               type = "inserter",           kind = "inserter",  units = 1 },
    { ordinary = "long-handed-inserter",   type = "inserter",           kind = "inserter",  units = 1 },
    { ordinary = "fast-inserter",          type = "inserter",           kind = "inserter",  units = 1 },
    { ordinary = "bulk-inserter",          type = "inserter",           kind = "inserter",  units = 2 },
    { ordinary = "stack-inserter",         type = "inserter",           kind = "inserter",  units = 4, mod = "space-age" },
    { ordinary = "steel-chest",            type = "container",          kind = "container", units = 4 },
    { ordinary = "passive-provider-chest", type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "requester-chest",        type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "buffer-chest",           type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "cargo-wagon",            type = "cargo-wagon",         kind = "container", units = 8 },
    { ordinary = "py-warehouse-basic",     type = "container",          kind = "container", units = 24, mod = "pyindustry", freezing = true },
}

function thermal.variant_name(equipment, tier)
    if tier == 4 then return "freezing-" .. equipment.ordinary end
    return "refrigerated-" .. equipment.ordinary .. "-mk" .. tier
end

function thermal.unit_name(tier)
    return "cold-chain-cooling-unit-mk" .. tier
end

return thermal
