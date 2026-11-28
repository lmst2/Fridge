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
        next_position = 0
        config.freeze_rates = DEFAULT_RATE
        executor.reset_rate_history(game.tick)
    end)

    after_each(function()
        for i = #fixtures, 1, -1 do
            destroy_fixture(fixtures[i])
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
end)
