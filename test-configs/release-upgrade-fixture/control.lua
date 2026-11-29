-- The actual historical source creates a populated save. The candidate
-- loads it without replacing the entities, then saves and reloads it again.
-- Never distributed with the mod.
local rates = {
    ["fridge-freeze-rate"] = 7,
    ["fridge-wagon-freeze-rate"] = 11,
    ["fridge-inserter-freeze-rate"] = 17,
    ["fridge-warehouse-freeze-rate"] = 3,
    ["fridge-platform-freeze-rate"] = 4,
}
local new_storage = {"active-provider-chest", "storage-chest"}
if script.active_mods["pyindustry"] then
    for _, family in ipairs{"shed", "storehouse", "warehouse", "deposit"} do
        for _, role in ipairs{"basic", "passive-provider", "active-provider", "storage", "requester", "buffer"} do
            if family ~= "warehouse" or role ~= "basic" then
                new_storage[#new_storage + 1] = "py-" .. family .. "-" .. role
            end
        end
    end
end

local legacy_techs = {
    "refrigerater", "logistic-refrigerater", "preservation-wagon",
    "preservation-fast-inserter", "preservation-long-inserter-tech",
    "preservation-bulk-inserter-tech", "preservation-warehouse-tech",
    "preservation-platform-warehouse",
}
local legacy_recipes = {
    "refrigerater", "logistic-refrigerater-passive-provider",
    "logistic-refrigerater-requester", "logistic-refrigerater-buffer",
    "preservation-wagon", "preservation-fast-inserter", "preservation-long-inserter",
    "preservation-bulk-inserter", "preservation-stack-inserter",
    "preservation-warehouse", "preservation-platform-warehouse",
    "preservation-platform-unloading-bay",
}

local function create(surface, name, x, y, quality)
    local pos = assert(surface.find_non_colliding_position(name, {x, y}, 16, 1),
        "No position for " .. name)
    return assert(surface.create_entity{
        name = name, position = pos, quality = quality,
        force = game.forces.player, raise_built = true,
    }, "Could not create " .. name)
end

local function record(entity)
    storage.entities[#storage.entities + 1] = {
        entity = entity, unit = entity.unit_number,
        name = entity.name, quality = entity.quality.name,
    }
    return entity
end

local function stack_of(slot)
    if slot.inventory then
        return slot.entity.get_inventory(slot.inventory)[slot.index]
    end
    return slot.entity.held_stack
end

local function fill(entity, inventory, index)
    local slot = {entity = entity, inventory = inventory, index = index}
    local stack = stack_of(slot)
    assert(stack.set_stack{name = storage.item, count = 1})
    if storage.item ~= "iron-plate" then
        local life = prototypes.item[storage.item].get_spoil_ticks()
        stack.spoil_tick = game.tick + math.min(2000, life - 5)
    end
    storage.slots[#storage.slots + 1] = slot
    return slot
end

local function warehouse(surface, x, y)
    local entity = record(create(surface, "preservation-warehouse", x, y))
    local proxy = assert(surface.find_entity("warehouse-power-proxy", entity.position))
    proxy.energy = 1000000000
    storage.warehouses[#storage.warehouses + 1] = {entity = entity}
    local inv = entity.get_inventory(defines.inventory.chest)
    fill(entity, defines.inventory.chest, 1)
    fill(entity, defines.inventory.chest, #inv)
end

local function research(force, name)
    local tech = force.technologies[name]
    if tech then tech.researched = true end
end

local function make_train(surface)
    local x, y = 101, -65
    surface.request_to_generate_chunks({x = x, y = y}, 1)
    surface.force_generate_chunk_requests()
    for rx = x - 20, x + 20, 2 do
        assert(surface.create_entity{
            name = "straight-rail", position = {x = rx, y = y},
            direction = defines.direction.east, force = game.forces.player,
        })
    end
    local wagon = record(assert(surface.create_entity{
        name = "preservation-wagon", position = {x = x, y = y},
        direction = defines.direction.east, force = game.forces.player,
        raise_built = true,
    }))
    record(assert(surface.create_entity{
        name = "locomotive", position = {x = x + 6, y = y},
        direction = defines.direction.east, force = game.forces.player,
    }))
    wagon.train.manual_mode = true
    assert(#wagon.train.carriages == 2, "Test train did not connect")
    storage.wagon = wagon
    fill(wagon, defines.inventory.cargo_wagon, 1)
end

local function make_platform()
    local platform = assert(game.forces.player.create_space_platform {
        name = "legacy-migration-platform", planet = "nauvis",
        starter_pack = {name = "space-platform-starter-pack", quality = "normal"},
    })
    local hub = record(assert(platform.apply_starter_pack(true)))
    local tiles = {}
    for x = 4, 7 do
        for y = -2, 1 do
            tiles[#tiles + 1] = {name = "space-platform-foundation", position = {x = x, y = y}}
        end
    end
    platform.surface.set_tiles(tiles, false, false, false, false)
    local bay = record(assert(platform.surface.create_entity{
        name = "preservation-platform-warehouse", position = {x = 6, y = 0},
        force = game.forces.player, quality = "rare", raise_built = true,
    }))
    assert(bay.cargo_bay_connection_owner == hub)
    storage.platform_bay, storage.hub = bay, hub
    local base = hub.prototype.get_inventory_size(defines.inventory.hub_main, hub.quality.name)
    fill(hub, defines.inventory.hub_main, base + 1)
end

script.on_init(function()
    local version = script.active_mods.pyColdChainLogistics
    assert(version == "1.0.2" or version == "1.1.0" or version == "1.2.0", "Fixture must initialise with a published release")
    storage.old_version = version
    for name, value in pairs(rates) do
        if settings.global[name] then
            assert(settings.global[name].value == value, "Incorrect historical fixture rate: " .. name)
        end
    end

    storage.entities, storage.slots, storage.warehouses = {}, {}, {}
    storage.item = "iron-plate"
    for _, name in ipairs{"acetaldehyde", "petri-dish-bacteria", "agar", "yotoi-fruit", "yumako"} do
        local proto = prototypes.item[name]
        if proto and proto.get_spoil_ticks() > 600 then storage.item = name; break end
    end
    if script.active_mods.pyalternativeenergy or script.active_mods["space-age"] then
        assert(storage.item ~= "iron-plate", "Spoilage must be enabled in the migration fixture")
    end

    local surface = game.surfaces.nauvis
    surface.request_to_generate_chunks({x = 40, y = 24}, 3)
    surface.force_generate_chunk_requests()
    -- Use deterministic, collision-free ground for the populated factory.
    -- Map randomness must not cause a migration test to fail at construction.
    local area = {{-8, -8}, {96, 72}}
    for _, obstacle in ipairs(surface.find_entities_filtered{
        area = area, type = {"tree", "simple-entity", "cliff"},
    }) do obstacle.destroy() end
    local tiles = {}
    for x = -8, 95 do
        for y = -8, 71 do tiles[#tiles + 1] = {name = "grass-1", position = {x = x, y = y}} end
    end
    surface.set_tiles(tiles, true)
    local quality = script.active_mods["space-age"] and "rare" or nil
    local fridge = record(create(surface, "refrigerater", 0, 0, quality))
    storage.fridge = fill(fridge, defines.inventory.chest, 1)
    warehouse(surface, 12, 0)
    research(game.forces.player, "logistic-system")
    research(game.forces.player, "logistic-robotics")
    local requester = record(create(surface, "logistic-refrigerater-requester", 24, 0))
    local point = assert(requester.get_requester_point())
    local section = point.get_section(1) or point.add_section()
    section.set_slot(1, {value = {type = "item", name = "iron-plate", quality = "normal",
        comparator = "="}, min = 12})
    local request = section.get_slot(1)
    assert(request.value and request.value.name == "iron-plate" and request.min == 12,
        "Could not create the historical logistic request")
    storage.requester = requester
    fill(requester, defines.inventory.chest, 1)

    local inserter = record(create(surface, "preservation-fast-inserter", 36, 0))
    -- No electrical network or drop target: keep the held stack in place.
    fill(inserter)
    make_train(surface)
    if script.active_mods["space-age"] then make_platform() end

    storage.blueprint_inv = game.create_inventory(1)
    local blueprint = storage.blueprint_inv[1]
    assert(blueprint.set_stack{name = "blueprint", count = 1})
    blueprint.set_blueprint_entities{
        {entity_number = 1, name = "refrigerater", position = {x = 0, y = 0}},
        {entity_number = 2, name = "preservation-warehouse", position = {x = 5, y = 0}},
        {entity_number = 3, name = "preservation-fast-inserter", position = {x = 0, y = 2}},
    }

    -- A populated 1.1.0 factory containing many queue entries and warehouse chunks.
    if version == "1.1.0" then
        for i = 1, 49 do
            local entity = record(create(surface, "refrigerater", (i % 10) * 7, 16 + math.floor(i / 10) * 7))
            fill(entity, defines.inventory.chest, 1)
        end
        for i = 1, 9 do warehouse(surface, i * 8, 60) end
    end

    local ready = game.forces.player
    for _, name in ipairs(legacy_techs) do research(ready, name) end
    for _, name in ipairs{"rubber", "bulk-inserter", "basic-electronics"} do research(ready, name) end
    local waiting = game.create_force("upgrade-prerequisites-missing")
    research(waiting, "preservation-fast-inserter")
    game.create_force("upgrade-unresearched")

    if version == "1.2.0" then
        -- Use the published 1.2.0 source with Mk1/Mk2 already researched.
        -- Unlock ordinary storage through the real final technology effects,
        -- since its research gates differ between the tested mod packs.
        local wanted = {}
        for _, name in ipairs(new_storage) do wanted[name] = true end
        wanted["requester-chest"] = true
        for _, tech in pairs(ready.technologies) do
            for _, effect in pairs(tech.prototype.effects or {}) do
                if effect.type == "unlock-recipe" and wanted[effect.recipe] then
                    tech.researched = true
                end
            end
        end
        for name in pairs(wanted) do
            assert(ready.recipes[name].enabled, "Missing historical ordinary storage " .. name)
        end
        research(ready, "cold-chain-refrigeration-mk1")
        research(ready, "cold-chain-refrigeration-mk2")
        assert(ready.recipes["refrigerated-requester-chest-mk2"].enabled)
        local mk_requester = record(create(surface, "refrigerated-requester-chest-mk2",
            48, 0, quality))
        storage.mk_requester = mk_requester
        local point = assert(mk_requester.get_requester_point())
        local section = point.get_section(1) or point.add_section()
        section.set_slot(1, {value = {type = "item", name = "iron-plate",
            quality = "normal", comparator = "="}, min = 7})
        fill(mk_requester, defines.inventory.chest, #mk_requester.get_inventory(defines.inventory.chest))
        -- A different force has thermal research but no ordinary storage
        -- access; it must not receive the player's new recipes.
        research(waiting, "cold-chain-refrigeration-mk1")
    end
end)

local function snapshot()
    storage.snapshot_tick = game.tick
    for _, slot in ipairs(storage.slots) do
        local stack = stack_of(slot)
        assert(stack.valid_for_read and stack.name == storage.item, "Fixture item decayed before snapshot")
        slot.name, slot.count, slot.spoil_tick = stack.name, stack.count, stack.spoil_tick
        slot.quality = stack.quality.name
    end
    for _, w in ipairs(storage.warehouses) do
        w.energy = assert(w.entity.surface.find_entity("warehouse-power-proxy", w.entity.position)).energy
    end
    if storage.new_freezer then
        storage.new_energy = assert(storage.new_freezer.surface.find_entity(
            "cold-chain-power-proxy", storage.new_freezer.position)).energy
    end
    storage.earned = {}
    for _, name in ipairs{"player", "upgrade-prerequisites-missing", "upgrade-unresearched"} do
        local force = game.forces[name]
        local state = {technologies = {}, recipes = {}}
        for _, tech in ipairs(legacy_techs) do
            if force.technologies[tech] and force.technologies[tech].researched then state.technologies[tech] = true end
        end
        for _, recipe in ipairs(legacy_recipes) do
            if force.recipes[recipe] and force.recipes[recipe].enabled then state.recipes[recipe] = true end
        end
        storage.earned[name] = state
    end
end

local function verify(upgrading)
    assert(script.active_mods.pyColdChainLogistics ~= storage.old_version, "Old mod still loaded")
    assert(game.tick >= storage.snapshot_tick and game.tick <= storage.snapshot_tick + 3, "Save snapshot timing changed")
    for name, value in pairs(rates) do
        local expected = value
        if storage.old_version == "1.0.2" then
            if name == "fridge-wagon-freeze-rate" or name == "fridge-inserter-freeze-rate" then expected = 7 end
            if name == "fridge-warehouse-freeze-rate" or name == "fridge-platform-freeze-rate" then expected = 0 end
        end
        assert(settings.global[name].value == expected, "Configured rate changed: " .. name)
    end
    for _, rec in ipairs(storage.entities) do
        assert(rec.entity.valid and rec.entity.unit_number == rec.unit
            and rec.entity.name == rec.name and rec.entity.quality.name == rec.quality,
            "Entity identity or quality lost: " .. rec.name)
    end
    for _, slot in ipairs(storage.slots) do
        local stack = stack_of(slot)
        assert(stack.valid_for_read and stack.name == slot.name and stack.count == slot.count
            and stack.quality.name == slot.quality, "Inventory item lost or changed")
        -- A save is taken at the end of a tick and the test resumes on the
        -- next tick. No refresh should be granted for an unobserved interval.
        if upgrading and storage.old_version ~= "1.2.0" then
            assert(stack.spoil_tick == slot.spoil_tick, "Spoil tick reset across configuration")
        else
            -- Normal reload keeps the timing state; if a scheduled visit
            -- falls on the first loaded tick, its legitimate recovery applies.
            assert(stack.spoil_tick >= slot.spoil_tick and stack.spoil_tick <= slot.spoil_tick + 300,
                "Spoil tick reset across reload")
        end
    end
    for _, w in ipairs(storage.warehouses) do
        local proxy = assert(w.entity.surface.find_entity("warehouse-power-proxy", w.entity.position))
        assert(math.abs(w.energy - proxy.energy) <= 500000, "Warehouse charge changed excessively")
        assert(#w.entity.surface.find_entities_filtered{name = "warehouse-power-proxy", position = w.entity.position} == 1,
            "Duplicate warehouse power proxy")
    end
    if not upgrading then
        local freezer = assert(storage.new_freezer)
        local proxy = assert(freezer.surface.find_entity("cold-chain-power-proxy", freezer.position))
        assert(math.abs(proxy.energy - storage.new_energy) <= 500000,
            "New freezer charge changed across a normal reload")
        assert(proxy.energy > 0 and proxy.energy < proxy.electric_buffer_size,
            "New freezer did not retain partial cold")
        assert(#freezer.surface.find_entities_filtered{name = "cold-chain-power-proxy", position = freezer.position} == 1,
            "Duplicate new freezer proxy")
    end
    assert(#storage.wagon.train.carriages == 2 and storage.wagon.train.manual_mode, "Train configuration changed")
    if storage.platform_bay then assert(storage.platform_bay.cargo_bay_connection_owner == storage.hub) end
    local slot = assert(storage.requester.get_requester_point().get_section(1).get_slot(1))
    assert(slot.value.name == "iron-plate" and slot.min == 12, "Logistic request changed")
    if storage.mk_requester then
        local req = storage.mk_requester.get_requester_point().get_section(1).get_slot(1)
        assert(req.value.name == "iron-plate" and req.min == 7, "Mk logistic request changed")
    end
    local bp = storage.blueprint_inv[1].get_blueprint_entities()
    assert(#bp == 3 and bp[1].name == "refrigerater" and bp[2].name == "preservation-warehouse"
        and bp[3].name == "preservation-fast-inserter", "Legacy blueprint changed")

    for name, state in pairs(storage.earned) do
        local force = game.forces[name]
        for tech in pairs(state.technologies) do
            assert(force.technologies[tech].researched, "Earned technology lost: " .. name .. " " .. tech)
        end
        for recipe in pairs(state.recipes) do
            assert(force.recipes[recipe].enabled, "Earned recipe lost: " .. name .. " " .. recipe)
        end
        for tier = 1, 3 do
            local earned = storage.old_version == "1.2.0" and
                ((name == "player" and tier <= 2) or (name == "upgrade-prerequisites-missing" and tier == 1))
            assert(force.technologies["cold-chain-refrigeration-mk" .. tier].researched == earned,
                "Previously earned thermal research changed")
            for _, ordinary in ipairs(new_storage) do
                local recipe = assert(force.recipes["refrigerated-" .. ordinary .. "-mk" .. tier])
                local expected = earned and force.recipes[ordinary].enabled
                assert(recipe.enabled == expected, "Incorrect migrated storage recipe " .. name .. " " .. recipe.name)
                if storage.old_version == "1.2.0" and name == "player" and tier <= 2 then
                    assert(recipe.enabled, "Previously researched storage upgrade not unlocked: " .. recipe.name)
                end
            end
        end
        assert(not force.technologies["cold-chain-freezing"].researched, "Unearned freezing research")
        local platform = force.technologies["cold-chain-platform-freezing"]
        if platform then
            assert(not platform.researched and not force.recipes["cold-chain-freezing-cargo-bay"].enabled,
                "Unearned platform freezing research")
        end
    end
    local early = game.forces["upgrade-unresearched"]
    assert(not early.recipes["preservation-fast-inserter"].enabled, "Recipe leaked to an unresearched force")
    local waiting = game.forces["upgrade-prerequisites-missing"]
    if script.active_mods.pyalternativeenergy then
        for _, name in ipairs{"preservation-long-inserter", "preservation-bulk-inserter"} do
            assert(not waiting.technologies[name .. "-tech"].researched, "Granted unearned split research")
            assert(waiting.recipes[name].enabled == (storage.old_version == "1.0.2"), "Incorrect grandfathered access")
        end
    end
    log(("RELEASE-UPGRADE verified %s tick=%d entities=%d slots=%d charged-warehouses=%d"):format(
        storage.old_version, game.tick, #storage.entities, #storage.slots, #storage.warehouses))
end

if script.test_arg == "release-reload" then
    script.on_nth_tick(1, function()
        verify(false)
        if script.active_mods.pyalternativeenergy then
            local waiting = game.forces["upgrade-prerequisites-missing"]
            local function check_access(expected)
                for _, name in ipairs{"preservation-long-inserter", "preservation-bulk-inserter"} do
                    assert(waiting.recipes[name].enabled == expected, "Incorrect legacy entitlement lifecycle")
                end
            end
            waiting.technologies["preservation-fast-inserter"].researched = false
            check_access(false)
            waiting.technologies["preservation-fast-inserter"].researched = true
            check_access(storage.old_version == "1.0.2")
            waiting.reset()
            waiting.technologies["preservation-fast-inserter"].researched = true
            check_access(false)
        end
        log("RELEASE-RELOAD PASS: " .. storage.old_version)
        script.finish_test(true)
    end)
else
    -- --test-save suppresses autosaves. Run the historical source and the
    -- candidate in a local headless server, which can write genuine saves.
    script.on_nth_tick(1, function()
        if not game.is_multiplayer() then return end

        if script.active_mods.pyColdChainLogistics == storage.old_version then
            if game.tick == 120 then
                snapshot()
                game.server_save("legacy-upgrade-ready")
                log("RELEASE-SEED PASS: " .. storage.old_version)
            end
        elseif not storage.checked then
            verify(true)
            storage.checked = game.tick
            storage.initial_spoil_tick = stack_of(storage.fridge).spoil_tick
            local name = prototypes.entity["freezing-py-warehouse-basic"] and "freezing-py-warehouse-basic" or "freezing-warehouse"
            local freezer = record(create(game.surfaces.nauvis, name, 84, 0))
            local proxy = assert(freezer.surface.find_entity("cold-chain-power-proxy", freezer.position))
            proxy.energy = proxy.electric_buffer_size / 2
            storage.new_freezer = freezer
            fill(freezer, defines.inventory.chest, #freezer.get_inventory(defines.inventory.chest))

            -- Recipe entitlements must survive the engine's effect reset.
            local waiting = game.forces["upgrade-prerequisites-missing"]
            waiting.reset_technology_effects()
            if script.active_mods.pyalternativeenergy then
                for _, name in ipairs{"preservation-long-inserter", "preservation-bulk-inserter"} do
                    assert(waiting.recipes[name].enabled == (storage.old_version == "1.0.2"))
                end
            end
        elseif game.tick == storage.checked + 100 then
            if storage.item ~= "iron-plate" then
                assert(stack_of(storage.fridge).spoil_tick > storage.initial_spoil_tick, "Preservation did not resume")
            end
            snapshot()
            game.server_save("legacy-upgrade-migrated")
            log("RELEASE-UPGRADE PASS: " .. storage.old_version)
        end
    end)
end
