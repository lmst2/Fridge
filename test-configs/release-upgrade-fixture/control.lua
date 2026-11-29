-- A save created with the 1.0.2 source is loaded with the new release candidate.
-- This fixture is never enabled or included in the distributed mod.
local function create(surface, name, x)
    local pos = assert(surface.find_non_colliding_position(name, {x, 0}, 64, 1))
    return assert(surface.create_entity{
        name = name, position = pos, force = game.forces.player, raise_built = true,
    })
end

script.on_init(function()
    assert(script.active_mods.pyColdChainLogistics == "1.0.2",
        "Upgrade fixture must initialise on the previous release")
    assert(settings.global["fridge-freeze-rate"].value == 7, "Wrong legacy test rate")
    local surface = game.surfaces.nauvis
    local fridge = create(surface, "refrigerater", 0)
    local warehouse = create(surface, "preservation-warehouse", 12)
    local item = script.active_mods.pyalternativeenergy and "acetaldehyde" or "yumako"
    local proto = prototypes.item[item]
    if script.active_mods.pyalternativeenergy then
        assert(proto and proto.get_spoil_ticks() > 0, "Py test item must have spoilage enabled")
    elseif not (proto and proto.get_spoil_ticks() > 0) then
        item = "iron-plate"
    end
    for _, entity in ipairs{fridge, warehouse} do
        local stack = entity.get_inventory(defines.inventory.chest)[1]
        assert(stack.set_stack{name = item, count = 1})
        if item ~= "iron-plate" then stack.spoil_tick = game.tick + 600 end
    end
    local proxy = assert(surface.find_entity("warehouse-power-proxy", warehouse.position))
    proxy.energy = 1000000000
    storage.fridge = fridge
    storage.warehouse = warehouse
    storage.item = item
    storage.energy = proxy.energy

    if script.active_mods.pyalternativeenergy then
        -- One force has already met the new requirements, while the other has
        -- the previous shared unlock but not the new prerequisite technologies.
        local ready = game.forces.player
        for _, name in ipairs{"refrigerater", "rubber", "bulk-inserter",
            "basic-electronics", "preservation-fast-inserter"} do
            ready.technologies[name].researched = true
        end
        local waiting = game.create_force("upgrade-prerequisites-missing")
        waiting.technologies["preservation-fast-inserter"].researched = true
    end
end)

if script.test_arg == "release-upgrade" then
    script.on_nth_tick(1, function()
        if not storage.checked then
            assert(script.active_mods.pyColdChainLogistics ~= "1.0.2", "Old mod still loaded")
            assert(settings.global["fridge-freeze-rate"].value == 7,
                "Configured fridge rate was reset on upgrade")
            assert(settings.global["fridge-wagon-freeze-rate"].value == 7,
                "Legacy wagon rate was not migrated")
            assert(settings.global["fridge-inserter-freeze-rate"].value == 7,
                "Legacy inserter rate was not migrated")
            assert(settings.global["fridge-warehouse-freeze-rate"].value == 0,
                "Warehouse rate changed on upgrade")
            for _, entity in ipairs{storage.fridge, storage.warehouse} do
                assert(entity.valid and entity.get_inventory(defines.inventory.chest)[1].name == storage.item,
                    "An existing storage entity or its contents was lost")
            end
            local proxy = assert(storage.warehouse.surface.find_entity(
                "warehouse-power-proxy", storage.warehouse.position))
            assert(math.abs(storage.energy - proxy.energy) <= 500000,
                "Warehouse charge changed excessively during the upgrade")
            log("RELEASE-UPGRADE warehouse energy before=" .. storage.energy .. " after=" .. proxy.energy)
            if script.active_mods.pyalternativeenergy then
                for _, name in ipairs{"preservation-long-inserter", "preservation-bulk-inserter"} do
                    local player = game.forces.player
                    assert(player.technologies[name .. "-tech"].researched and player.recipes[name].enabled,
                        "Previously earned inserter research did not migrate: " .. name)
                    local waiting = game.forces["upgrade-prerequisites-missing"]
                    assert(not waiting.technologies[name .. "-tech"].researched and not waiting.recipes[name].enabled,
                        "Migration granted unearned inserter research: " .. name)
                end
            end
            storage.checked = game.tick
            storage.initial_spoil_tick = storage.fridge.get_inventory(defines.inventory.chest)[1].spoil_tick
        elseif game.tick >= storage.checked + 80 then
            local stack = storage.fridge.get_inventory(defines.inventory.chest)[1]
            assert(stack.valid_for_read and stack.name == storage.item, "Existing fridge contents were lost")
            if storage.item ~= "iron-plate" then
                assert(stack.spoil_tick > storage.initial_spoil_tick, "Preservation did not resume after upgrade")
            end
            log("RELEASE-UPGRADE PASS: configured rates, existing entities and contents, and applicable research")
            script.finish_test(true)
        end
    end)
end
