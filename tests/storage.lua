-- Check the actual placed storage entities, including their quality-adjusted
-- inventories, logistic requests and bounded passive scheduler registration.
local config = require("script.config")
local scheduler = require("script.scheduler")
local thermal = require("script.thermal")

local storage_test = {}

function storage_test.run()
    local surface = game.surfaces.nauvis
    surface.request_to_generate_chunks({0, 0}, 2)
    surface.force_generate_chunk_requests()
    local qualities = {"normal"}
    if script.active_mods["quality"] and prototypes.quality.rare then
        qualities[#qualities + 1] = "rare"
    end
    for _, equipment in ipairs(thermal.equipment) do
        if equipment.type == "container" or equipment.type == "logistic-container" then
            if not equipment.mod or script.active_mods[equipment.mod] then
                local ordinary = assert(prototypes.entity[equipment.ordinary])
                for tier = 1, thermal.active_tiers do
                    local name = thermal.variant_name(equipment, tier)
                    assert(prototypes.entity[name], "Missing storage variant " .. name)
                    for _, quality in ipairs(qualities) do
                        local pos = assert(surface.find_non_colliding_position(name, {0, 0}, 48, 1))
                        local entity = assert(surface.create_entity{
                            name = name, position = pos, quality = quality,
                            force = game.forces.player, raise_built = true,
                        })
                        local inv = assert(entity.get_inventory(defines.inventory.chest))
                        assert(#inv == ordinary.get_inventory_size(defines.inventory.chest, quality),
                            "Capacity mismatch " .. name .. " " .. quality)
                        local keys = scheduler.chunk_keys(entity.unit_number)
                        assert(#keys == math.ceil(#inv / config.MAX_ENTRY_SLOTS), "Wrong chunk count " .. name)
                        local next_slot = 1
                        for _, key in ipairs(keys) do
                            local entry = assert(scheduler.entry_for(key))
                            assert(entry.from == next_slot and entry.to <= #inv
                                and entry.to - entry.from + 1 <= config.MAX_ENTRY_SLOTS,
                                "Wrong inventory range " .. name)
                            assert(entry.kind == "container" and entry.fixed_rate == thermal.tiers[tier].rate
                                and not entry.proxy, "Wrong storage descriptor " .. name)
                            next_slot = entry.to + 1
                        end
                        assert(next_slot == #inv + 1, "Tail slots untracked " .. name)
                        if equipment.ordinary:match("requester") or equipment.ordinary:match("buffer") then
                            local point = assert(entity.get_requester_point(), "Missing requester point " .. name)
                            local section = point.get_section(1) or point.add_section()
                            section.set_slot(1, {value = {type = "item", name = "iron-plate",
                                quality = "normal", comparator = "="}, min = 12})
                            local request = section.get_slot(1)
                            assert(request.value and request.value.name == "iron-plate" and request.min == 12,
                                "Logistic request rejected " .. name)
                        end
                        local uid = entity.unit_number
                        entity.destroy{raise_destroy = true}
                        assert(#scheduler.chunk_keys(uid) == 0, "Stale storage entries " .. name)
                    end
                end
            end
        end
    end
end

return storage_test
