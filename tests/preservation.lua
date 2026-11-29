--- Integration tests for the preservation runtime.
--
-- These tests run inside Factorio through Factorio Test. Space Age is enabled
-- by factorio-test.json so yumako provides a known spoilable item.
--
-- The rate-history tests change the config snapshot directly. Script-written
-- runtime settings do not raise the player-only setting-changed event; this
-- exercises category-specific rate boundaries without changing saved settings
-- or forcing an early inventory visit.

local config = require("script.config")
local executor = require("script.executor")
local scheduler = require("script.scheduler")
local cold = require("script.cold")

local SPOILABLE_ITEM = "yumako"
local DEFAULT_RATES = {
    fridge = 5,
    wagon = 10,
    inserter = 20,
    warehouse = 0,
    platform = 0,
}
local WAREHOUSE_POWER_THRESHOLD = 1200000
local WAREHOUSE_POWER_CAPACITY = 3000000000

assert(prototypes.item[SPOILABLE_ITEM]
    and prototypes.item[SPOILABLE_ITEM].get_spoil_ticks() > 0,
    "The preservation tests require Space Age and its yumako item")

local fixtures = {}
local platforms = {}
local next_position = 0

local function register_fixture(entity)
    fixtures[#fixtures + 1] = {
        entity = entity,
        unit_number = entity.unit_number,
    }
    return entity
end

local function create_entity(name)
    next_position = next_position + 1
    local surface = game.surfaces.nauvis
    local target = { x = next_position * 12, y = 0 }
    local position = surface.find_non_colliding_position(name, target, 32, 1)
    if not position then
        -- The benchmark creates enough fixtures to leave the test scenario's
        -- initially generated area. Generate the target chunk before retrying.
        surface.request_to_generate_chunks(target, 1)
        surface.force_generate_chunk_requests()
        position = surface.find_non_colliding_position(name, target, 32, 1)
    end
    assert(position, "Could not find a position for " .. name)

    local entity = surface.create_entity {
        name = name,
        position = position,
        force = game.forces.player,
        raise_built = true,
    }
    assert(entity, "Could not create " .. name)
    return register_fixture(entity)
end

local function create_warehouse()
    local warehouse = create_entity("preservation-warehouse")
    local proxy = game.surfaces.nauvis.find_entity(
        "warehouse-power-proxy", warehouse.position)
    assert(proxy, "Building a preservation warehouse did not create its power proxy")
    register_fixture(proxy)
    return warehouse, proxy
end

local function create_platform()
    local platform = game.forces.player.create_space_platform {
        name = "preservation-test-" .. game.tick .. "-" .. (#platforms + 1),
        planet = "nauvis",
        starter_pack = {
            name = "space-platform-starter-pack",
            quality = "normal",
        },
    }
    assert(platform, "Could not create the test space platform")

    local hub = platform.apply_starter_pack(true)
    assert(hub, "Could not apply the test platform starter pack")
    platforms[#platforms + 1] = platform
    return platform, hub
end

local function extend_platform(platform, first_x, last_x)
    local tiles = {}
    for x = first_x, last_x do
        for y = -2, 1 do
            tiles[#tiles + 1] = {
                name = "space-platform-foundation",
                position = { x = x, y = y },
            }
        end
    end
    platform.surface.set_tiles(tiles, false, false, false, false)
end

local function create_platform_bay(platform, name, position, quality)
    local bay = platform.surface.create_entity {
        name = name,
        position = position,
        quality = quality or "normal",
        force = game.forces.player,
        raise_built = true,
    }
    assert(bay, "Could not create platform cargo bay " .. name)
    assert(bay.cargo_bay_connection_owner == platform.hub,
        "Test cargo bay did not connect to its platform hub")
    return register_fixture(bay)
end

--- Create rolling stock without a build event, so on_train_created must track it.
local function create_preservation_wagon(name)
    local surface = game.surfaces.nauvis
    local x, y = 1001, 81

    for rail_x = x - 20, x + 20, 2 do
        local rail = surface.create_entity {
            name = "straight-rail",
            position = { x = rail_x, y = y },
            direction = defines.direction.east,
            force = game.forces.player,
        }
        assert(rail, "Could not create test rail at " .. rail_x)
        register_fixture(rail)
    end

    local wagon = surface.create_entity {
        name = name or "preservation-wagon",
        position = { x = x, y = y },
        direction = defines.direction.east,
        force = game.forces.player,
    }
    assert(wagon, "Could not create preservation wagon on the test rail")
    register_fixture(wagon)

    local locomotive = surface.create_entity {
        name = "locomotive",
        position = { x = x + 6, y = y },
        direction = defines.direction.east,
        force = game.forces.player,
    }
    assert(locomotive, "Could not create test locomotive")
    register_fixture(locomotive)

    return wagon
end

local function fill_inventory(inventory)
    local filled = 0
    for i = 1, #inventory do
        local stack = inventory[i]
        if not stack.valid_for_read then
            assert(stack.set_stack { name = SPOILABLE_ITEM, count = 1 },
                "Could not fill inventory slot " .. i)
            stack.spoil_tick = game.tick + 10000
            filled = filled + 1
        end
    end
    return filled
end

local function probe_for(unit_number)
    local probes = storage.probes or {}
    for i = 1, #probes do
        local probe = probes[i]
        if probe.uid == unit_number then return i, probe end
    end
end

local function add_spoilable_at(inventory, index)
    local stack = inventory[index]
    assert(stack and stack.set_stack { name = SPOILABLE_ITEM, count = 1 },
        "Could not put the test item into inventory slot " .. index)
    stack.spoil_tick = game.tick + 10000
    return stack
end

local function add_spoilable(inventory)
    assert(inventory, "Entity has no chest inventory")
    assert(inventory.insert { name = SPOILABLE_ITEM, count = 1 } == 1,
        "Could not insert the test item")

    local stack
    for i = 1, #inventory do
        local candidate = inventory[i]
        if candidate.valid_for_read and candidate.name == SPOILABLE_ITEM then
            stack = candidate
            break
        end
    end

    assert(stack, "Inserted test item could not be found in the inventory")
    stack.spoil_tick = game.tick + 10000
    return stack
end

local function reset_rates()
    config.rates = {
        fridge = DEFAULT_RATES.fridge,
        wagon = DEFAULT_RATES.wagon,
        inserter = DEFAULT_RATES.inserter,
        warehouse = DEFAULT_RATES.warehouse,
        platform = DEFAULT_RATES.platform,
    }
end

local function set_rate(key, rate)
    local previous = {}
    for name, value in pairs(config.rates) do
        previous[name] = value
    end
    config.rates[key] = rate
    executor.record_rate_change(game.tick, previous, config.rates)
end

local function destroy_fixture(fixture)
    local entity = fixture.entity
    if entity.valid then
        entity.destroy { raise_destroy = true }
    end

    local unit_number = fixture.unit_number
    if unit_number then
        executor.probe_remove(unit_number)
        for _, key in pairs(scheduler.chunk_keys(unit_number)) do
            executor.forget(key)
            scheduler.queue_remove(key)
        end
    end
end

describe("preservation runtime", function()
    before_each(function()
        fixtures = {}
        platforms = {}
        next_position = 0
        reset_rates()
        config.skip_unchanged = false
        executor.reset_rate_history(game.tick)
    end)

    after_each(function()
        for i = #fixtures, 1, -1 do
            destroy_fixture(fixtures[i])
        end
        for i = #platforms, 1, -1 do
            if platforms[i].valid then platforms[i].destroy(1) end
        end
        local upgrade_unit = storage.preservation_upgrade_test_unit
        if upgrade_unit then
            local entity = game.get_entity_by_unit_number(upgrade_unit)
            if entity and entity.valid then
                entity.destroy { raise_destroy = true }
            end
            storage.preservation_upgrade_test_unit = nil
        end
        reset_rates()
        config.skip_unchanged = false
        executor.reset_rate_history(game.tick)
    end)

    test("cold history integrates intermediate temperature changes conservatively", function()
        local state = cold.new(100, 0, 0)
        local a = {cold_state = state, cold_seen = 0}
        local b = {cold_state = state, cold_seen = 0}
        cold.sample(state, 100, 1)
        assert(cold.recovery(a, 1) == 0, "Cooling credited an earlier warm tick")
        for tick = 2, 6 do cold.sample(state, 100, tick) end
        cold.sample(state, 0, 7)
        cold.sample(state, 100, 8)
        assert(cold.recovery(a, 7) == 5, "Intermediate outage was lost")
        assert(cold.recovery(b, 8) == 5, "Independent chunk baseline was lost")
        cold.sample(state, 50, 9)
        cold.sample(state, 50, 10)
        assert(cold.recovery(a, 2) == 1 and cold.recovery(b, 2) == 1)
        cold.sample(state, 100, 20)
        assert(cold.recovery(a, 10) == 0, "Unobserved interval gained preservation")
        cold.sample(state, 100, 21, true)
        assert(cold.recovery(a, 1) == 0 and state.level == 0, "Unheated proxy preserved items")
    end)

    test("native warehouse buffer charges and discharges without script-written energy", function()
        local warehouse = create_entity("freezing-warehouse")
        local proxy = assert(warehouse.surface.find_entity(config.COLD_PROXY_NAME, warehouse.position))
        register_fixture(proxy)
        local entry = assert(scheduler.entry_for(warehouse.unit_number))
        local state = assert(entry.cold_state)
        for _, key in ipairs(scheduler.chunk_keys(warehouse.unit_number)) do
            assert(scheduler.entry_for(key).cold_state == state, "Inventory chunks do not share cold state")
        end
        assert(proxy.energy == 0 and state.level == 0, "New freezers must start warm")
        local p, surface = warehouse.position, warehouse.surface
        local pole = surface.create_entity {
            name = "substation", position = {x = p.x + 5, y = p.y},
            force = warehouse.force,
        }
        assert(pole, "Could not place power test substation")
        register_fixture(pole)
        local generator = surface.create_entity {
            name = "electric-energy-interface", position = {x = p.x + 8, y = p.y},
            force = warehouse.force,
        }
        assert(generator, "Could not create power test source")
        register_fixture(generator)
        generator.power_production = 100000000
        generator.power_usage = 0
        generator.energy = generator.electric_buffer_size
        proxy.energy = 0

        after_ticks(60, function()
            local charge = proxy.energy
            assert(math.abs(charge - 20000000) < 1000000, "Unexpected native charge: " .. charge)
            assert(state.level > 0 and state.level < 0.01, "Native cold state did not follow energy")
            proxy.energy = proxy.electric_buffer_size
            local inv = warehouse.get_inventory(defines.inventory.chest)
            local stack = add_spoilable_at(inv, #inv)
            after_ticks(60, function()
                local full = proxy.energy
                assert(full == proxy.electric_buffer_size, "Powered buffer did not stay full")
                assert(state.level == 1, "Full charge is not full preservation")
                local baseline = stack.spoil_tick
                generator.destroy()
                after_ticks(60, function()
                    local loss = full - proxy.energy
                    log(("COLD-NATIVE charge-J/s=%g full-J=%g loss-J/s=%g"):format(charge, full, loss))
                    assert(math.abs(loss - 10000000) < 1000000, "Unexpected discharge rate")
                    assert(state.level < 1 and state.level > 0.99, "Cold did not decay gradually")
                    assert(stack.spoil_tick > baseline, "Outage discarded residual cold")
                end)
            end)
        end)
    end)

    test("a refrigerator slows spoilage after its first inventory baseline", function()
        local fridge = create_entity("refrigerater")
        local stack = add_spoilable(fridge.get_inventory(defines.inventory.chest))

        after_ticks(22, function()
            local baseline = stack.spoil_tick
            after_ticks(22, function()
                assert(stack.valid_for_read, "The test item unexpectedly spoiled")
                assert(stack.spoil_tick > baseline,
                    "A refrigerator did not extend the item's spoil tick")
            end)
        end)
    end)

    test("an item inserted into an empty slot is not preserved before it is observed", function()
        local fridge = create_entity("refrigerater")

        -- Let the empty inventory be visited and let its count probe establish
        -- a zero-item baseline before inserting the test item.
        after_ticks(35, function()
            local stack = add_spoilable(
                fridge.get_inventory(defines.inventory.chest))
            local inserted_spoil_tick = stack.spoil_tick

            after_ticks(7, function()
                assert(stack.spoil_tick == inserted_spoil_tick,
                    "A newly observed item received retroactive preservation")

                after_ticks(22, function()
                    assert(stack.spoil_tick > inserted_spoil_tick,
                        "Preservation did not resume after the new item became the baseline")
                end)
            end)
        end)
    end)

    test("a count-changed stack becomes a new baseline before preservation resumes", function()
        local fridge = create_entity("refrigerater")

        -- Isolate the slot-signature path. The count probe has its own
        -- expedited-arrival behaviour, which is covered separately.
        executor.probe_remove(fridge.unit_number)

        local stack = add_spoilable(fridge.get_inventory(defines.inventory.chest))

        after_ticks(22, function()
            -- Changing the count models a merge without depending on the
            -- engine's rules for merging items with different freshness.
            stack.count = stack.count + 1
            local changed_spoil_tick = stack.spoil_tick

            after_ticks(22, function()
                assert(stack.spoil_tick == changed_spoil_tick,
                    "A count-changed stack received retroactive preservation")

                after_ticks(22, function()
                    assert(stack.spoil_tick > changed_spoil_tick,
                        "Preservation did not resume after the changed stack became the baseline")
                end)
            end)
        end)
    end)

    test("rate history applies each rate to its own part of an elapsed interval", function()
        local fridge = create_entity("refrigerater")
        local stack = add_spoilable(fridge.get_inventory(defines.inventory.chest))

        after_ticks(22, function()
            local baseline = stack.spoil_tick

            set_rate("fridge", 1)
            after_ticks(5, function()
                set_rate("fridge", DEFAULT_RATES.fridge)
                after_ticks(14, function()
                    local recovered = stack.spoil_tick - baseline
                    assert(recovered >= 10 and recovered <= 14,
                        "Expected only the rate-5 portions of the interval to be recovered; got "
                            .. recovered .. " ticks")
                end)
            end)
        end)
    end)

    test("the legacy shared rate migrates to wagon and inserter settings only once", function()
        local previous_fridge = settings.global["fridge-freeze-rate"].value
        local previous_wagon = settings.global["fridge-wagon-freeze-rate"].value
        local previous_inserter = settings.global["fridge-inserter-freeze-rate"].value
        local previous_version = storage.preservation_rate_settings_version

        settings.global["fridge-freeze-rate"] = { value = 7 }
        settings.global["fridge-wagon-freeze-rate"] = { value = 20 }
        settings.global["fridge-inserter-freeze-rate"] = { value = 20 }
        storage.preservation_rate_settings_version = nil

        assert(config.migrate_legacy_rates(),
            "The legacy preservation settings were not migrated")
        assert(settings.global["fridge-wagon-freeze-rate"].value == 7,
            "The old shared rate was not copied to preservation wagons")
        assert(settings.global["fridge-inserter-freeze-rate"].value == 7,
            "The old shared rate was not copied to preservation inserters")

        settings.global["fridge-wagon-freeze-rate"] = { value = 9 }
        assert(not config.migrate_legacy_rates(),
            "The legacy settings migration ran more than once")
        assert(settings.global["fridge-wagon-freeze-rate"].value == 9,
            "A later migration overwrote a player's wagon setting")

        settings.global["fridge-freeze-rate"] = { value = previous_fridge }
        settings.global["fridge-wagon-freeze-rate"] = { value = previous_wagon }
        settings.global["fridge-inserter-freeze-rate"] = { value = previous_inserter }
        storage.preservation_rate_settings_version = previous_version
        config.refresh()
    end)

    test("new saves keep their independently configured wagon and inserter rates", function()
        local previous_fridge = settings.global["fridge-freeze-rate"].value
        local previous_wagon = settings.global["fridge-wagon-freeze-rate"].value
        local previous_inserter = settings.global["fridge-inserter-freeze-rate"].value
        local previous_version = storage.preservation_rate_settings_version

        storage.preservation_rate_settings_version = nil
        config.initialize_rate_settings()
        settings.global["fridge-freeze-rate"] = { value = 7 }
        settings.global["fridge-wagon-freeze-rate"] = { value = 13 }
        settings.global["fridge-inserter-freeze-rate"] = { value = 17 }

        assert(not config.migrate_legacy_rates(),
            "A new save incorrectly ran the legacy shared-rate migration")
        assert(settings.global["fridge-wagon-freeze-rate"].value == 13,
            "A new save's wagon setting was overwritten")
        assert(settings.global["fridge-inserter-freeze-rate"].value == 17,
            "A new save's inserter setting was overwritten")

        settings.global["fridge-freeze-rate"] = { value = previous_fridge }
        settings.global["fridge-wagon-freeze-rate"] = { value = previous_wagon }
        settings.global["fridge-inserter-freeze-rate"] = { value = previous_inserter }
        storage.preservation_rate_settings_version = previous_version
        config.refresh()
    end)

    test("rate 1 means normal spoilage while rate 0 fully preserves a powered warehouse", function()
        set_rate("fridge", 1)
        set_rate("warehouse", 0)

        local fridge = create_entity("refrigerater")
        local warehouse, proxy = create_warehouse()
        proxy.energy = WAREHOUSE_POWER_CAPACITY
        assert(proxy.energy > WAREHOUSE_POWER_THRESHOLD,
            "The test warehouse proxy could not be powered")

        local fridge_stack = add_spoilable(
            fridge.get_inventory(defines.inventory.chest))
        local warehouse_stack = add_spoilable(
            warehouse.get_inventory(defines.inventory.chest))

        after_ticks(22, function()
            local fridge_baseline = fridge_stack.spoil_tick
            local warehouse_baseline = warehouse_stack.spoil_tick

            after_ticks(22, function()
                assert(fridge_stack.spoil_tick == fridge_baseline,
                    "An ordinary refrigerator preserved items at rate 1")
                assert(warehouse_stack.spoil_tick > warehouse_baseline,
                    "A powered warehouse with rate 0 did not fully preserve its contents")
            end)
        end)
    end)

    test("a warehouse power outage is not counted as powered preservation time", function()
        local warehouse, proxy = create_warehouse()
        proxy.energy = WAREHOUSE_POWER_CAPACITY
        assert(proxy.energy > WAREHOUSE_POWER_THRESHOLD,
            "The test warehouse proxy could not be powered")

        local stack = add_spoilable(
            warehouse.get_inventory(defines.inventory.chest))

        after_ticks(3, function()
            local baseline = stack.spoil_tick
            proxy.energy = 0

            after_ticks(10, function()
                proxy.energy = WAREHOUSE_POWER_CAPACITY

                -- The next ordinary inventory visit is still ahead. If the
                -- outage interval was incorrectly credited, the item will
                -- already have received preservation by this point.
                after_ticks(10, function()
                    assert(stack.spoil_tick == baseline,
                        "The warehouse credited preservation across its power outage")

                    after_ticks(12, function()
                        assert(stack.spoil_tick > baseline,
                            "Preservation did not resume after warehouse power was restored")
                    end)
                end)
            end)
        end)
    end)

    test("each equipment category uses its own preservation rate", function()
        set_rate("fridge", 1)
        set_rate("wagon", 5)
        set_rate("inserter", 0)
        set_rate("warehouse", 0)
        set_rate("platform", 1)

        local fridge = create_entity("refrigerater")
        local wagon = create_preservation_wagon()
        local inserter = create_entity("preservation-fast-inserter")
        local warehouse, proxy = create_warehouse()
        proxy.energy = WAREHOUSE_POWER_CAPACITY

        local platform, hub = create_platform()
        extend_platform(platform, 4, 7)
        create_platform_bay(
            platform, "preservation-platform-warehouse", { x = 6, y = 0 }, "normal")
        local inventory = hub.get_inventory(defines.inventory.hub_main)
        local first_bonus_slot = hub.prototype.get_inventory_size(
            defines.inventory.hub_main, hub.quality.name) + 1

        local fridge_entry = scheduler.entry_for(fridge.unit_number)
        local wagon_entry = scheduler.entry_for(wagon.unit_number)
        local inserter_entry = scheduler.entry_for(inserter.unit_number)
        local warehouse_entry = scheduler.entry_for(warehouse.unit_number)
        local platform_entry = scheduler.entry_for(scheduler.platform_key(platform.surface.name))
        assert(fridge_entry and fridge_entry.rate_key == "fridge",
            "Refrigerators were not assigned their independent rate")
        assert(wagon_entry and wagon_entry.rate_key == "wagon",
            "Preservation wagons were not assigned their independent rate")
        assert(inserter_entry and inserter_entry.rate_key == "inserter",
            "Preservation inserters were not assigned their independent rate")
        assert(warehouse_entry and warehouse_entry.rate_key == "warehouse",
            "Freezing warehouses were not assigned their independent rate")
        assert(platform_entry and platform_entry.rate_key == "platform",
            "Space Age storage was not assigned its independent rate")

        local fridge_stack = add_spoilable(fridge.get_inventory(defines.inventory.chest))
        local wagon_stack = add_spoilable(
            wagon.get_inventory(defines.inventory.cargo_wagon))
        local held_stack = inserter.held_stack
        assert(held_stack.set_stack { name = SPOILABLE_ITEM, count = 1 },
            "Could not put the test item into the inserter hand")
        held_stack.spoil_tick = game.tick + 10000
        local warehouse_stack = add_spoilable(
            warehouse.get_inventory(defines.inventory.chest))
        local platform_stack = add_spoilable_at(inventory, first_bonus_slot)

        local entries = {
            fridge_entry, wagon_entry, inserter_entry, warehouse_entry, platform_entry,
        }
        for _, entry in ipairs(entries) do
            executor.process_entry(entry, game.tick)
            -- Keep the scheduler from visiting these entries before the
            -- controlled second pass below.
            scheduler.schedule_at(entry, game.tick, 1000)
        end

        local fridge_baseline = fridge_stack.spoil_tick
        local wagon_baseline = wagon_stack.spoil_tick
        local inserter_baseline = held_stack.spoil_tick
        local warehouse_baseline = warehouse_stack.spoil_tick
        local platform_baseline = platform_stack.spoil_tick

        after_ticks(22, function()
            for _, entry in ipairs(entries) do
                executor.process_entry(entry, game.tick)
            end

            assert(fridge_stack.spoil_tick == fridge_baseline,
                "The refrigerator did not use its rate-1 setting")
            assert(wagon_stack.spoil_tick > wagon_baseline
                and wagon_stack.spoil_tick < wagon_baseline + 22,
                "The wagon did not use its independent rate-5 setting")
            assert(held_stack.spoil_tick > inserter_baseline,
                "The inserter did not use its rate-0 full-preservation setting")
            assert(warehouse_stack.spoil_tick > warehouse_baseline,
                "The powered warehouse did not use its rate-0 full-preservation setting")
            assert(platform_stack.spoil_tick == platform_baseline,
                "Space Age storage did not use its independent rate-1 setting")
        end)
    end)

    test("a preservation inserter slows spoilage in its held stack", function()
        local inserter = create_entity("preservation-fast-inserter")
        local held_stack = inserter.held_stack
        assert(held_stack.set_stack { name = SPOILABLE_ITEM, count = 1 },
            "Could not put the test item into the inserter hand")
        held_stack.spoil_tick = game.tick + 10000

        after_ticks(22, function()
            local baseline = held_stack.spoil_tick
            after_ticks(22, function()
                assert(held_stack.valid_for_read, "The inserter's test item unexpectedly spoiled")
                assert(held_stack.spoil_tick > baseline,
                    "A preservation inserter did not extend its held item's spoil tick")
            end)
        end)
    end)

    test("new logistic chest tiers preserve quality-scaled tail slots", function()
        local entries, stacks, baselines = {}, {}, {}
        local start = game.tick
        for _, ordinary in ipairs({"storage-chest", "active-provider-chest"}) do
            for tier = 1, 3 do
                local name = "refrigerated-" .. ordinary .. "-mk" .. tier
                local surface = game.surfaces.nauvis
                next_position = next_position + 1
                local position = assert(surface.find_non_colliding_position(name,
                    {x = next_position * 12, y = 0}, 32, 1))
                local entity = register_fixture(assert(surface.create_entity{
                    name = name, position = position, quality = "rare",
                    force = game.forces.player, raise_built = true,
                }))
                local inv = entity.get_inventory(defines.inventory.chest)
                assert(#inv == prototypes.entity[ordinary].get_inventory_size(
                    defines.inventory.chest, "rare"))
                local stack = add_spoilable_at(inv, #inv)
                executor.probe_remove(entity.unit_number)
                local keys = scheduler.chunk_keys(entity.unit_number)
                assert(#keys > 1, "Rare chest did not exercise chunking")
                for _, key in ipairs(keys) do
                    local entry = scheduler.entry_for(key)
                    assert(executor.process_entry(entry, start) <= config.MAX_ENTRY_SLOTS)
                    scheduler.schedule_at(entry, start, 1000)
                end
                entries[#entries + 1] = scheduler.entry_for(keys[#keys])
                stacks[#stacks + 1] = stack
                baselines[#baselines + 1] = stack.spoil_tick
            end
        end
        after_ticks(100, function()
            local now = game.tick
            for i, entry in ipairs(entries) do
                local rate = entry.fixed_rate
                assert(entry.last == start)
                executor.process_entry(entry, now)
                local aged = math.floor(now / rate) - math.floor(start / rate)
                assert(stacks[i].spoil_tick == baselines[i] + now - start - aged,
                    entry.entity.name .. ": wrong tail-slot recovery")
            end
        end)
    end)

    test("fixed Mk tiers preserve chests, inserter hands and train-discovered wagons", function()
        local entries, stacks, baselines, rates, chest_counts, chest_work = {}, {}, {}, {}, {}, {}
        local start = game.tick

        local function add(entity, stack, tier)
            local entry = assert(scheduler.entry_for(entity.unit_number), "New variant untracked")
            local rate = ({5, 10, 20})[tier]
            assert(entry.fixed_rate == rate and entry.rate_key == "mk" .. tier,
                "Wrong fixed rate on " .. entity.name)
            executor.probe_remove(entity.unit_number)
            local cost = executor.process_entry(entry, start)
            scheduler.schedule_at(entry, start, 1000)
            entries[#entries + 1] = entry
            stacks[#stacks + 1] = stack
            baselines[#baselines + 1] = stack.spoil_tick
            rates[#rates + 1] = rate
            return cost
        end

        local ordinary = create_entity("steel-chest")
        assert(not scheduler.entry_for(ordinary.unit_number),
            "Ordinary equipment was automatically upgraded or tracked")
        for tier = 1, 3 do
            local chest = create_entity("refrigerated-steel-chest-mk" .. tier)
            local chest_stack = add_spoilable(chest.get_inventory(defines.inventory.chest))
            chest_counts[tier] = #scheduler.chunk_keys(chest.unit_number)
            chest_work[tier] = add(chest, chest_stack, tier)

            local inserter = create_entity("refrigerated-inserter-mk" .. tier)
            local held = inserter.held_stack
            assert(held.set_stack {name = SPOILABLE_ITEM, count = 1})
            held.spoil_tick = start + 10000
            assert(add(inserter, held, tier) == 1, "Inserter cost more than one slot")
        end
        local wagon = create_preservation_wagon("refrigerated-cargo-wagon-mk2")
        add(wagon, add_spoilable(wagon.get_inventory(defines.inventory.cargo_wagon)), 2)
        assert(chest_counts[1] == chest_counts[2] and chest_counts[2] == chest_counts[3],
            "Thermal tier multiplied the number of queue entries")
        assert(chest_work[1] == chest_work[2] and chest_work[2] == chest_work[3],
            "Same equipment capacity incurred different scan costs")

        after_ticks(50, function()
            -- Change every legacy rate mid-interval; fixed tiers bypass the
            -- history and must keep exactly their original recovery.
            set_rate("fridge", 1)
            set_rate("inserter", 1)
            set_rate("wagon", 1)
            after_ticks(50, function()
                local now = game.tick
                for i, entry in ipairs(entries) do
                    assert(entry.last == start, "Unexpected scheduler visit")
                    executor.process_entry(entry, now)
                    local aged = math.floor(now / rates[i]) - math.floor(start / rates[i])
                    local expected = baselines[i] + (now - start) - aged
                    assert(stacks[i].spoil_tick == expected,
                        entry.entity.name .. ": fixed recovery mismatch")
                end
            end)
        end)
    end)

    test("a platform preserves only the ranges allocated to connected freezing bays", function()
        local platform, hub = create_platform()
        extend_platform(platform, 4, 15)

        local freezing_legendary = create_platform_bay(
            platform, "preservation-platform-warehouse", { x = 6, y = 0 }, "legendary")
        local ordinary = create_platform_bay(
            platform, "cargo-bay", { x = 10, y = 0 }, "normal")
        local freezing_normal = create_platform_bay(
            platform, "preservation-platform-warehouse", { x = 14, y = 0 }, "normal")

        local bays = hub.get_cargo_bays()
        table.sort(bays, function(a, b) return a.unit_number < b.unit_number end)
        assert(#bays == 3, "Expected three connected cargo bays on the test platform")

        local inventory = hub.get_inventory(defines.inventory.hub_main)
        local base_size = hub.prototype.get_inventory_size(
            defines.inventory.hub_main, hub.quality.name)
        local cursor = base_size
        local ranges = {}
        local total_bonus = 0
        for _, bay in ipairs(bays) do
            local capacity = bay.prototype.get_inventory_size_bonus(bay.quality.name)
            ranges[bay.unit_number] = { from = cursor + 1, to = cursor + capacity }
            cursor = cursor + capacity
            if bay.name == "preservation-platform-warehouse" then
                total_bonus = total_bonus + capacity
            end
        end

        assert(#inventory == cursor,
            "Hub inventory size did not match its base size plus connected bay bonuses")
        assert(ranges[freezing_legendary.unit_number].to
            - ranges[freezing_legendary.unit_number].from + 1 == 50,
            "Legendary freezing bay did not contribute its quality-scaled 50 slots")
        assert(ranges[ordinary.unit_number].to
            - ranges[ordinary.unit_number].from + 1 == 20,
            "Ordinary cargo bay did not contribute 20 slots")
        assert(ranges[freezing_normal.unit_number].to
            - ranges[freezing_normal.unit_number].from + 1 == 20,
            "Normal freezing bay did not contribute 20 slots")

        local entry = scheduler.entry_for(scheduler.platform_key(platform.surface.name))
        assert(entry and entry.work == total_bonus,
            "The platform's initial scheduler workload did not include its freezing-bay slots")

        local base_stack = add_spoilable_at(inventory, 1)
        local first_stack = add_spoilable_at(
            inventory, ranges[freezing_legendary.unit_number].from)
        local ordinary_stack = add_spoilable_at(
            inventory, ranges[ordinary.unit_number].from)
        local last_stack = add_spoilable_at(
            inventory, ranges[freezing_normal.unit_number].from)

        after_ticks(22, function()
            local base_baseline = base_stack.spoil_tick
            local first_baseline = first_stack.spoil_tick
            local ordinary_baseline = ordinary_stack.spoil_tick
            local last_baseline = last_stack.spoil_tick

            after_ticks(22, function()
                assert(first_stack.spoil_tick > first_baseline,
                    "The legendary freezing bay's slots were not preserved")
                assert(last_stack.spoil_tick > last_baseline,
                    "The normal freezing bay's slots were not preserved")
                assert(base_stack.spoil_tick == base_baseline,
                    "The hub's original inventory was incorrectly preserved")
                assert(ordinary_stack.spoil_tick == ordinary_baseline,
                    "An ordinary cargo bay's slots were incorrectly preserved")
            end)
        end)
    end)

    test("a new item in a freezing platform bay is not preserved before its first observation", function()
        local platform, hub = create_platform()
        extend_platform(platform, 4, 7)
        create_platform_bay(
            platform, "preservation-platform-warehouse", { x = 6, y = 0 }, "normal")

        local inventory = hub.get_inventory(defines.inventory.hub_main)
        local first_bonus_slot = hub.prototype.get_inventory_size(
            defines.inventory.hub_main, hub.quality.name) + 1

        after_ticks(35, function()
            local stack = add_spoilable_at(inventory, first_bonus_slot)
            local inserted_spoil_tick = stack.spoil_tick

            after_ticks(7, function()
                assert(stack.spoil_tick == inserted_spoil_tick,
                    "A newly inserted platform item received retroactive preservation")

                after_ticks(22, function()
                    assert(stack.spoil_tick > inserted_spoil_tick,
                        "Platform preservation did not resume after the new item became its baseline")
                end)
            end)
        end)
    end)

    test("a same-count item replacement becomes a new baseline before preservation resumes", function()
        assert(prototypes.item.jellynut
            and prototypes.item.jellynut.get_spoil_ticks() > 0,
            "The replacement test requires the Space Age jellynut item")

        local fridge = create_entity("refrigerater")
        local inventory = fridge.get_inventory(defines.inventory.chest)
        local stack = add_spoilable(inventory)
        executor.probe_remove(fridge.unit_number)

        after_ticks(22, function()
            local entry = scheduler.entry_for(fridge.unit_number)
            assert(entry and entry.slot_state_ready,
                "The refrigerator did not establish its initial slot baseline")

            assert(stack.set_stack { name = "jellynut", count = 1 },
                "Could not replace the test stack with jellynut")
            stack.spoil_tick = game.tick + 10000
            local replacement_spoil_tick = stack.spoil_tick

            after_ticks(22, function()
                assert(stack.spoil_tick == replacement_spoil_tick,
                    "A replacement with a different item name received retroactive preservation")

                after_ticks(22, function()
                    assert(stack.spoil_tick > replacement_spoil_tick,
                        "Preservation did not resume after the replacement became the baseline")
                end)
            end)
        end)
    end)

    test("removing the last spoilable stack clears its slot baseline and deadline", function()
        local fridge = create_entity("refrigerater")
        local inventory = fridge.get_inventory(defines.inventory.chest)
        local stack = add_spoilable(inventory)
        executor.probe_remove(fridge.unit_number)

        local slot_index
        for i = 1, #inventory do
            if inventory[i].valid_for_read
                and inventory[i].name == SPOILABLE_ITEM then
                slot_index = i
                break
            end
        end
        assert(slot_index, "Could not find the inserted test stack")

        after_ticks(22, function()
            local entry = scheduler.entry_for(fridge.unit_number)
            assert(entry and entry.deadline,
                "The refrigerator did not record the test item's spoil deadline")

            stack.clear()

            after_ticks(22, function()
                assert(entry.deadline == nil,
                    "A removed item left a stale spoil deadline")
                assert(entry.slot_state[slot_index] == nil,
                    "A removed item left a stale slot baseline")
            end)
        end)
    end)

    test("a player fast-transfer event expedites the affected refrigerator", function()
        local fridge = create_entity("refrigerater")
        local entry = scheduler.entry_for(fridge.unit_number)

        after_ticks(35, function()
            assert(entry.slot_state_ready,
                "The refrigerator did not establish its empty-inventory baseline")

            local stack = add_spoilable(
                fridge.get_inventory(defines.inventory.chest))
            local inserted_spoil_tick = stack.spoil_tick
            local player = game.players[1]
            assert(player, "The Factorio Test save has no player")

            entry.count = 1
            scheduler.schedule_at(entry, game.tick, 100)
            script.raise_player_fast_transferred {
                player_index = player.index,
                entity = fridge,
                from_player = true,
                is_split = false,
            }

            assert(entry.due == game.tick,
                "The player fast-transfer event did not expedite the refrigerator")
            assert(entry.count == nil,
                "The player fast-transfer event did not invalidate the item-count baseline")

            after_ticks(1, function()
                assert(stack.spoil_tick == inserted_spoil_tick,
                    "The newly transferred item received retroactive preservation")

                after_ticks(22, function()
                    assert(stack.spoil_tick > inserted_spoil_tick,
                        "Preservation did not resume after the transferred item became the baseline")
                end)
            end)
        end)
    end)

    test("large-factory optimisation finds count-neutral replacements at its freshness-drift limit", function()
        assert(prototypes.item.jellynut
            and prototypes.item.jellynut.get_spoil_ticks() > 0,
            "The optimisation test requires the Space Age jellynut item")

        config.skip_unchanged = true
        local fridge = create_entity("refrigerater")
        local inventory = fridge.get_inventory(defines.inventory.chest)
        local stack = add_spoilable(inventory)
        executor.probe_remove(fridge.unit_number)

        after_ticks(22, function()
            local entry = scheduler.entry_for(fridge.unit_number)
            assert(entry and entry.slot_state_ready and entry.count == 1,
                "The refrigerator did not establish its initial optimisation baseline")
            assert(entry.deadline and entry.deadline > entry.last,
                "The refrigerator did not record the original spoil deadline")

            local slot_index
            for i = 1, #inventory do
                if inventory[i].valid_for_read
                    and inventory[i].name == SPOILABLE_ITEM then
                    slot_index = i
                    break
                end
            end
            assert(slot_index, "Could not find the original test stack")

            assert(stack.set_stack { name = "jellynut", count = 1 },
                "Could not replace the test stack with jellynut")
            stack.spoil_tick = game.tick + 10000
            local replacement_spoil_tick = stack.spoil_tick

            local last = entry.last
            local remaining = entry.deadline - last
            local last_skipped_tick = last
                + math.floor((remaining - 1) / config.SKIP_DRIFT)
            local first_full_walk_tick = last_skipped_tick + 1

            -- Probe the two sides of the threshold directly. This avoids
            -- waiting hundreds of game ticks just to test the boundary.
            executor.process_entry(entry, last_skipped_tick)
            assert(entry.last == last,
                "The optimisation performed a full walk before the drift limit")
            assert(entry.slot_state[slot_index].name == SPOILABLE_ITEM,
                "The skipped walk changed the previous slot baseline")

            executor.process_entry(entry, first_full_walk_tick)
            assert(entry.last == first_full_walk_tick,
                "The optimisation did not perform a full walk at the drift limit")
            assert(entry.slot_state[slot_index].name == "jellynut",
                "The full walk did not detect the count-neutral item replacement")
            assert(stack.spoil_tick == replacement_spoil_tick,
                "The replacement received preservation for time before it was observed")
        end)
    end)

    test("the inventory count probe expedites an unannounced insertion", function()
        local fridge = create_entity("refrigerater")
        local entry = scheduler.entry_for(fridge.unit_number)
        local probe_index, probe = probe_for(fridge.unit_number)
        assert(probe_index and probe,
            "The refrigerator did not receive an inventory count probe")

        -- This is the probe path used for inserter, robot and script deliveries.
        -- Insert directly so the test does not need to construct a logistic network.
        probe.baseline = 0
        entry.count = 1
        scheduler.schedule_at(entry, game.tick, 100)
        add_spoilable(fridge.get_inventory(defines.inventory.chest))

        storage.probe_cursor = probe_index
        storage.probe_acc = 1
        executor.run_probes(game.tick)

        assert(probe.baseline == 1,
            "The count probe did not update its baseline after the insertion")
        assert(entry.due == game.tick,
            "The count probe did not expedite the affected refrigerator")
        assert(entry.count == nil,
            "The count probe did not invalidate the item-count baseline")
    end)

    test("a preservation wagon is tracked through train creation and preserves its cargo", function()
        local wagon = create_preservation_wagon()
        local entry = scheduler.entry_for(wagon.unit_number)
        assert(entry and entry.kind == "container" and entry.rate_key == "wagon",
            "The train-created event did not register the preservation wagon with its own rate")

        local stack = add_spoilable(
            wagon.get_inventory(defines.inventory.cargo_wagon))

        after_ticks(22, function()
            local baseline = stack.spoil_tick
            after_ticks(22, function()
                assert(stack.spoil_tick > baseline,
                    "A tracked preservation wagon did not slow cargo spoilage")
            end)
        end)
    end)

    test("platform cargo-bay changes rebuild the connected layout and workload", function()
        local platform = create_platform()
        extend_platform(platform, 4, 15)

        create_platform_bay(
            platform, "preservation-platform-warehouse", { x = 6, y = 0 }, "normal")
        local entry = scheduler.entry_for(scheduler.platform_key(platform.surface.name))
        assert(entry and entry.work == 20 and entry.rate_key == "platform",
            "The first freezing bay did not establish its platform workload and rate")

        local first_signature = entry.bay_signature

        after_ticks(22, function()
            assert(entry.slot_state_ready,
                "The platform did not establish its initial slot baseline")

            local ordinary = create_platform_bay(
                platform, "cargo-bay", { x = 10, y = 0 }, "normal")
            assert(entry.bay_signature ~= first_signature,
                "Building an ordinary cargo bay did not refresh the platform layout")
            assert(#entry.connected_bays == 2 and entry.work == 20,
                "An ordinary cargo bay was not included in the layout without adding preservation work")
            assert(not entry.slot_state_ready,
                "Adding a cargo bay did not reset platform slot baselines")

            after_ticks(22, function()
                assert(entry.slot_state_ready,
                    "The platform did not establish a baseline after the layout change")

                create_platform_bay(
                    platform, "preservation-platform-warehouse", { x = 14, y = 0 }, "normal")
                local full_signature = entry.bay_signature
                assert(#entry.connected_bays == 3 and entry.work == 40,
                    "Adding a second freezing bay did not increase platform preservation work")
                assert(not entry.slot_state_ready,
                    "Adding a freezing bay did not reset platform slot baselines")

                after_ticks(22, function()
                    assert(entry.slot_state_ready,
                        "The platform did not establish a baseline after adding the second freezing bay")

                    ordinary.destroy { raise_destroy = true }

                    assert(entry.bay_signature ~= full_signature,
                        "Removing an ordinary cargo bay did not refresh the platform layout")
                    assert(#entry.connected_bays == 2 and #entry.bays == 2,
                        "The removed ordinary bay remained in the connected or freezing-bay lists")
                    assert(entry.work == 40,
                        "Removing an ordinary bay changed the freezing-bay workload")
                    assert(not entry.slot_state_ready,
                        "Removing a cargo bay did not reset platform slot baselines")
                end)
            end)
        end)
    end)

    test("an older saved preservation state resets timing baselines on reload", function()
        local fridge = create_entity("refrigerater")
        add_spoilable(fridge.get_inventory(defines.inventory.chest))

        after_ticks(22, function()
            local entry = scheduler.entry_for(fridge.unit_number)
            assert(entry and entry.slot_state_ready,
                "The refrigerator did not establish a slot baseline before the simulated upgrade")

            storage.preservation_upgrade_test_unit = fridge.unit_number
            storage.preservation_state_version = 1
        end)
    end).after_reload_mods(function()
        after_ticks(2, function()
            local unit_number = storage.preservation_upgrade_test_unit
            assert(unit_number, "The simulated upgrade lost its test entity identifier")

            local entry = scheduler.entry_for(unit_number)
            assert(storage.preservation_state_version == 4,
                "The old preservation state version was not migrated")
            assert(entry and entry.slot_state_ready == false,
                "The old preservation state retained a stale slot baseline")

            local entity = game.get_entity_by_unit_number(unit_number)
            if entity and entity.valid then
                entity.destroy { raise_destroy = true }
            end
            storage.preservation_upgrade_test_unit = nil
        end)
    end)

    test("scheduler workload stays bounded with 50 refrigerators and 10 powered warehouses", function()
        local unit_numbers = {}
        local expected_slots = 0

        for i = 1, 50 do
            local fridge = create_entity("refrigerater")
            local inventory = fridge.get_inventory(defines.inventory.chest)
            expected_slots = expected_slots + fill_inventory(inventory)
            unit_numbers[#unit_numbers + 1] = fridge.unit_number
        end

        for i = 1, 10 do
            local warehouse, proxy = create_warehouse()
            proxy.energy = WAREHOUSE_POWER_CAPACITY
            local inventory = warehouse.get_inventory(defines.inventory.chest)
            expected_slots = expected_slots + fill_inventory(inventory)
            unit_numbers[#unit_numbers + 1] = warehouse.unit_number
        end

        local function visit_all()
            local scanned = 0
            for _, unit_number in ipairs(unit_numbers) do
                for _, key in ipairs(scheduler.chunk_keys(unit_number)) do
                    local entry = scheduler.entry_for(key)
                    assert(entry, "A tracked inventory chunk disappeared from the scheduler")
                    assert(entry.to - entry.from + 1 <= config.MAX_ENTRY_SLOTS,
                        "A scheduler entry exceeded the configured slot limit")

                    entry.count = nil
                    local cost = executor.process_entry(entry, game.tick)
                    assert(cost <= config.MAX_ENTRY_SLOTS,
                        "An inventory visit exceeded the configured slot limit")
                    scanned = scanned + cost
                end
            end
            return scanned
        end

        assert(visit_all() == expected_slots,
            "The initial workload visit did not scan every inventory slot")

        local total_work = 0
        local total_demand = 0
        for _, entry in ipairs(storage.queue) do
            total_work = total_work + entry.work
            total_demand = total_demand + (entry.rate or 0)
        end
        assert(total_work == storage.total_work,
            "The scheduler's total-work counter diverged from its queue")
        assert(math.abs(total_demand - storage.demand) < 0.000001,
            "The scheduler's demand counter diverged from its queue")
        local period = scheduler.global_period()
        assert(period >= config.PERIOD_MIN and period <= config.PERIOD_MAX,
            "The global scheduler period escaped its configured bounds")

        -- Force a due burst through the real scheduler. A tick may spend its
        -- available credit plus at most one inventory entry.
        for _, unit_number in ipairs(unit_numbers) do
            for _, key in ipairs(scheduler.chunk_keys(unit_number)) do
                local entry = scheduler.entry_for(key)
                scheduler.expedite(entry, game.tick)
            end
        end

        local grant = storage.credit + storage.demand
        if grant > storage.demand then grant = storage.demand end
        local spent = 0
        local visits = 0
        scheduler.tick(game.tick, function(entry, tick)
            visits = visits + 1
            local cost = executor.process_entry(entry, tick)
            spent = spent + cost
            return cost
        end)
        assert(visits > 0, "The scheduler did not process any entries in the due burst")
        assert(spent <= math.max(grant, 0) + config.MAX_ENTRY_SLOTS,
            "The scheduler spent more than its available credit plus one entry")
        assert(math.abs(storage.credit - (grant - spent)) < 0.000001,
            "The scheduler did not carry the actual work cost into its credit")

        after_ticks(22, function()
            local profiler = helpers.create_profiler()
            local scanned = visit_all()
            profiler.stop()

            assert(scanned == expected_slots,
                "The steady-state workload did not scan every inventory slot")
            helpers.write_file("preservation-benchmark.txt", {
                "",
                "50 refrigerators, 10 powered warehouses, ",
                expected_slots,
                " slots: ",
                profiler,
            })
        end)
    end)

end)
