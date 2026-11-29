-- Synchronize only the explicit supported equipment variants, and only
-- when a force's research/recipe state may have changed. There is no tick
-- handler and no per-force cache that could become stale across saves.
local thermal = require("script.thermal")
local legacy = require("script.legacy")

local unlocks = {}

function unlocks.sync(force)
    if not (force and force.valid) then return end
    legacy.sync(force)
    local technologies, recipes = force.technologies, force.recipes

    -- Require the whole thermal chain, including the cooling-unit unlocks.
    -- A script can reverse a lower tier without reversing its successors.
    local ready = {}
    local previous_ready = true
    for tier = 1, thermal.active_tiers do
        local technology = technologies[thermal.tiers[tier].id]
        local component = recipes[thermal.unit_name(tier)]
        previous_ready = previous_ready and technology and technology.researched
            and component and component.enabled or false
        ready[tier] = previous_ready
    end

    local freezing = technologies[thermal.tiers[4].id]
    local freezing_ready = ready[3] and freezing and freezing.researched or false
    for _, equipment in ipairs(thermal.equipment) do
        local ordinary = recipes[equipment.ordinary]
        local equipment_ready = ordinary and ordinary.enabled or false
        for tier = 1, thermal.active_tiers do
            local recipe = recipes[thermal.variant_name(equipment, tier)]
            if recipe then
                local enabled = equipment_ready and ready[tier]
                if recipe.enabled ~= enabled then recipe.enabled = enabled end
            end
        end
        if equipment.freezing then
            local recipe = recipes[thermal.variant_name(equipment, 4)]
            if recipe then recipe.enabled = equipment_ready and freezing_ready end
        end
    end
    local standalone = recipes["freezing-warehouse"]
    if standalone then
        local mk3 = recipes["refrigerated-steel-chest-mk3"]
        standalone.enabled = freezing_ready and mk3 and mk3.enabled or false
    end
end

function unlocks.sync_all()
    for _, force in pairs(game.forces) do unlocks.sync(force) end
end

function unlocks.register_events()
    script.on_event({
        defines.events.on_research_finished,
        defines.events.on_research_reversed,
    }, function(event) unlocks.sync(event.research.force) end)
    script.on_event({
        defines.events.on_force_created,
        defines.events.on_technology_effects_reset,
    }, function(event) unlocks.sync(event.force) end)
    script.on_event(defines.events.on_force_reset, function(event)
        legacy.forget(event.force.index)
        unlocks.sync(event.force)
    end)
    script.on_event(defines.events.on_forces_merged, function(event)
        legacy.forget(event.source_index)
        unlocks.sync(event.destination)
    end)
    script.on_event(defines.events.on_game_created_from_scenario, unlocks.sync_all)
end

return unlocks
