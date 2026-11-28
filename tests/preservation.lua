--- Integration tests for the preservation runtime.
--
-- These tests run inside Factorio through Factorio Test. Space Age is enabled
-- by factorio-test.json so yumako provides a known spoilable item.
--
-- The rate-history test changes the config snapshot directly. Script-written
-- runtime settings do not raise the player-only setting-changed event; this
-- exercises multiple rate boundaries inside one scheduler interval without
-- changing the saved setting or forcing an early inventory visit.

local config = require("script.config")
local executor = require("script.executor")
local scheduler = require("script.scheduler")

local SPOILABLE_ITEM = "yumako"
local DEFAULT_RATE = 20
local WAREHOUSE_POWER_THRESHOLD = 1200000
local WAREHOUSE_POWER_CAPACITY = 3000000000

assert(prototypes.item[SPOILABLE_ITEM]
    and prototypes.item[SPOILABLE_ITEM].get_spoil_ticks() > 0,
    "The preservation tests require Space Age and its yumako item")

local fixtures
local platforms
local next_position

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

local function set_rate(rate)
    local previous = config.freeze_rates
    config.freeze_rates = rate
    executor.record_rate_change(game.tick, previous, rate)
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
        config.freeze_rates = DEFAULT_RATE
        executor.reset_rate_history(game.tick)
    end)

    after_each(function()
        for i = #fixtures, 1, -1 do
            destroy_fixture(fixtures[i])
        end
        for i = #platforms, 1, -1 do
            if platforms[i].valid then platforms[i].destroy(1) end
        end
        config.freeze_rates = DEFAULT_RATE
        executor.reset_rate_history(game.tick)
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

            set_rate(1)
            after_ticks(5, function()
                set_rate(DEFAULT_RATE)
                after_ticks(14, function()
                    local recovered = stack.spoil_tick - baseline
                    assert(recovered >= 10 and recovered <= 16,
                        "Expected only the rate-20 portions of the interval to be recovered; got "
                            .. recovered .. " ticks")
                end)
            end)
        end)
    end)

    test("rate 1 disables ordinary slowdown but does not disable a full-freeze warehouse", function()
        set_rate(1)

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
                    "A powered full-freeze warehouse stopped preserving at rate 1")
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
end)
