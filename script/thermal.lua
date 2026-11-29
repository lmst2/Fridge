-- Thermal variants shared by the data stage and runtime.
-- Ordinary item, recipe and entity IDs coincide for these supported machines.
-- Keep the legacy 1.1.0 IDs separate: their rates and recipes are unchanged.
local thermal = {}

-- Three passive tiers, followed by powered deep freezing.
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
    { ordinary = "active-provider-chest",  type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "storage-chest",          type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "requester-chest",        type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "buffer-chest",           type = "logistic-container", kind = "container", units = 4 },
    { ordinary = "cargo-wagon",            type = "cargo-wagon",         kind = "container", units = 8 },
}

-- PyIndustry has four explicit storage families, each with ordinary and
-- five logistic counterparts. Cooling costs follow the relative building
-- costs (20/40/60/80 steel in the original basic recipes), keeping the
-- existing warehouse's 24 units. PyHard capacity reductions do not make
-- refrigeration hardware cheaper; logistics hardware is paid by the base
-- equipment recipe. Only the basic warehouse can be deep-frozen.
for _, family in ipairs({
    {name = "shed", units = 8},
    {name = "storehouse", units = 16},
    {name = "warehouse", units = 24},
    {name = "deposit", units = 32},
}) do
    for _, role in ipairs({"basic", "passive-provider", "active-provider", "storage", "requester", "buffer"}) do
        thermal.equipment[#thermal.equipment + 1] = {
            ordinary = "py-" .. family.name .. "-" .. role,
            type = role == "basic" and "container" or "logistic-container",
            kind = "container",
            units = family.units, mod = "pyindustry",
            freezing = family.name == "warehouse" and role == "basic",
        }
    end
end

-- AAI discovers its native loader family by name and companion pipe.
-- Collect only available ordinary AAI loader-1x1 prototypes, once per stage.
-- Exclude our own variants on runtime reinitialisation.
function thermal.add_aai_loaders(entities)
    local existing, names = {}, {}
    for _, equipment in ipairs(thermal.equipment) do
        existing[equipment.ordinary] = true
    end
    for name, entity in pairs(entities or {}) do
        if entity.type == "loader-1x1" and name:match("^aai%-.*loader$")
            and not name:match("%-cold%-chain%-mk%d%-loader$")
            and not existing[name] then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        thermal.equipment[#thermal.equipment + 1] = {
            ordinary = name, type = "loader-1x1", kind = "loader",
            units = 2, mod = "aai-loaders",
        }
    end
end

function thermal.variant_name(equipment, tier)
    if equipment.kind == "loader" then
        -- Retain AAI's aai-...-loader naming contract.
        return (equipment.ordinary:gsub("%-loader$", "-cold-chain-mk" .. tier .. "-loader"))
    end
    if tier == 4 then return "freezing-" .. equipment.ordinary end
    return "refrigerated-" .. equipment.ordinary .. "-mk" .. tier
end

function thermal.unit_name(tier)
    return "cold-chain-cooling-unit-mk" .. tier
end

return thermal
