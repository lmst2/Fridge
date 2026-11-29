--- Native Factorio test, run only with the decay test fixture and --test-arg.
-- The same refrigerator and natural-control chest receive actual Py items
-- with equal remaining life. Measure when each stack really decays, not
-- merely whether its displayed freshness increases.
local config = require("script.config")
local research_test = require("tests.thermal_research")
local storage_test = require("tests.storage")
local executor = require("script.executor")
local scheduler = require("script.scheduler")

local ITEM_NAMES = {"acetaldehyde", "petri-dish-bacteria", "agar", "yotoi-fruit"}
local RATES = {1, 5, 10, 20}
-- Use partially aged stacks to keep the native run short enough for CI.
-- Report the loaded fresh lifespan too, so the tested rate can be interpreted
-- in terms of actual Py prototypes. 480 ticks = 8 game seconds remaining.
local REMAINING = 480
local state
local rate_index = 1

local function create(surface, name, x)
    surface.request_to_generate_chunks({x, 0}, 1)
    surface.force_generate_chunk_requests()
    local position = assert(surface.find_non_colliding_position(name, {x, 0}, 64, 1),
        "No position for " .. name)
    return assert(surface.create_entity{
        name = name, position = position, force = game.forces.player,
        raise_built = true,
    }, "Could not create " .. name)
end

local function begin()
    assert(settings.startup["py-enable-decay"].value, "Py decay must be enabled")
    if rate_index == 1 then
        research_test.run()
        storage_test.run()
        log("PY-DECAY storage matrix PASS")
        log("PY-DECAY research matrix PASS")
        assert(config.rates.fridge == 5 and config.rates.wagon == 10
            and config.rates.inserter == 20 and config.rates.warehouse == 0
            and config.rates.platform == 0, "Unexpected rates in the fresh Py save")
    end
    local rate = RATES[rate_index]
    local old_rates = {}
    for key, value in pairs(config.rates) do old_rates[key] = value end
    config.rates.fridge = rate
    executor.record_rate_change(game.tick, old_rates, config.rates)

    local surface = game.surfaces.nauvis
    local fridge = create(surface, "refrigerater", 0)
    local ordinary = create(surface, "steel-chest", 8)
    local start = game.tick
    local warm = ordinary.get_inventory(defines.inventory.chest)
    local cases = {}
    local function insert_stack(stack, name)
        assert(stack.set_stack{name = name, count = 1}, "Cannot insert " .. name)
        stack.spoil_tick = start + REMAINING
        assert(stack.spoil_tick == start + REMAINING, "Unexpected initial spoil tick")
    end
    for i, name in ipairs(ITEM_NAMES) do insert_stack(warm[i], name) end
    local function add_case(entity, fixed_rate, last_chunk)
        local inv = entity.get_inventory(defines.inventory.chest)
        local offset = last_chunk and (#inv - #ITEM_NAMES) or 0
        local keys = scheduler.chunk_keys(entity.unit_number)
        for _, key in ipairs(keys) do
            local entry = assert(scheduler.entry_for(key))
            assert(entry.fixed_rate == fixed_rate, "Wrong fixed tier on " .. entity.name)
            assert(entry.to - entry.from + 1 <= config.MAX_ENTRY_SLOTS,
                "Chunk exceeded scheduler work cap")
            assert(entry.kind == "container" and not entry.proxy,
                "Passive refrigeration created a powered warehouse proxy")
        end
        local records = {}
        for i, name in ipairs(ITEM_NAMES) do
            local proto = assert(prototypes.item[name], "Missing Py item " .. name)
            local fresh = proto.get_spoil_ticks()
            assert(fresh > REMAINING, name .. " is not an active spoilable Py item")
            insert_stack(inv[offset + i], name)
            local record = {name = name, fresh = fresh, slot = offset + i}
            if rate == 1 then
                -- Rate 1 bypasses inventory recovery entirely.
                record.first_seen = 0
                record.first_remaining = REMAINING
            end
            records[i] = record
        end
        cases[#cases + 1] = {entity = entity, inventory = inv, records = records, keys = keys}
    end
    add_case(fridge)
    if rate_index > 1 then
        local tier = rate_index - 1
        add_case(create(surface, "refrigerated-steel-chest-mk" .. tier, 16), rate)
        -- Exercise the last chunks of the inherited Full Py/PyHardMode
        -- warehouse capacity rather than measuring only the first chunk.
        add_case(create(surface, "refrigerated-py-warehouse-basic-mk" .. tier, 28),
            rate, true)
        -- Cover all new sizes and the actual logistic inventory path. Keep
        -- the cases spread out and use the last chunk of each large entity.
        for index, ordinary in ipairs({
            "storage-chest", "active-provider-chest", "py-shed-basic",
            "py-storehouse-basic", "py-deposit-basic", "py-warehouse-requester",
            "py-deposit-buffer",
        }) do
            add_case(create(surface, "refrigerated-" .. ordinary .. "-mk" .. tier,
                -16 * index), rate, true)
        end
    end
    state = {rate = rate, start = start, ordinary = ordinary, warm = warm, cases = cases}
end

local decay_done = false
local function observe()
    local tick = game.tick
    local s = state
    local elapsed = tick - s.start
    local all_decayed = true
    for _, case in ipairs(s.cases) do
        for i, record in ipairs(case.records) do
            local cold, warm = case.inventory[record.slot], s.warm[i]
            local chunk = math.floor((record.slot - 1) / config.MAX_ENTRY_SLOTS)
            local entry = assert(scheduler.entry_for(
                scheduler.chunk_key(case.entity.unit_number, chunk)), "Untracked cold storage")
            -- Initial inventory discovery is intentionally conservative.
            if not record.first_seen and entry.slot_state and entry.slot_state[record.slot] then
                assert(cold.valid_for_read and cold.name == record.name,
                    "Item decayed before first observation")
                record.first_seen = entry.last - s.start
                record.first_remaining = cold.spoil_tick - entry.last
            end
            if not record.warm_elapsed and (not warm.valid_for_read or warm.name ~= record.name) then
                record.warm_elapsed = elapsed
                assert(math.abs(elapsed - REMAINING) <= 1,
                    record.name .. ": natural decay did not match its initial spoil tick")
            end
            if not record.cold_elapsed and (not cold.valid_for_read or cold.name ~= record.name) then
                record.cold_elapsed = elapsed
                assert(record.first_seen, "Cold item decayed without a baseline")
                local nominal = record.first_seen + record.first_remaining * s.rate
                local tolerance = (config.PERIOD_MIN + 2) * s.rate
                assert(elapsed >= nominal - tolerance and elapsed <= nominal + 2,
                    string.format("%s %s at %dx: expiry %d, expected %d +/- %d",
                        case.entity.name, record.name, s.rate, elapsed, nominal, tolerance))
            end
            if not (record.cold_elapsed and record.warm_elapsed) then all_decayed = false end
        end
    end
    assert(elapsed <= REMAINING * s.rate + 2, "Item failed to decay within its expected lifetime")
    if not all_decayed then return end

    for _, case in ipairs(s.cases) do
        for _, record in ipairs(case.records) do
            log(string.format("PY-DECAY %s | %s | rate=%dx | fresh=%d ticks | normal=%d ticks | cold=%d ticks | first_seen=%d ticks | observed=%.2fx",
                case.entity.name, record.name, s.rate, record.fresh, record.warm_elapsed,
                record.cold_elapsed, record.first_seen, record.cold_elapsed / record.warm_elapsed))
        end
        case.entity.destroy{raise_destroy = true}
    end
    s.ordinary.destroy{raise_destroy = true}
    state = nil
    rate_index = rate_index + 1
    if rate_index > #RATES then
        log("PY-DECAY PASS: legacy rates, fixed Mk refrigerator/warehouse tiers, four real Py items and natural controls")
        decay_done = true
    end
end

-- Verify the actual new freezer's native power profile and the last
-- inventory chunk on both Full Py and PyHardMode.
local trial
local function cold_trial()
    local surface = game.surfaces.nauvis
    if not trial then
        local freezer = create(surface, "freezing-py-warehouse-basic", 60)
        local pos = freezer.position
        local proxy = assert(surface.find_entity(config.COLD_PROXY_NAME, pos))
        local entry = assert(scheduler.entry_for(freezer.unit_number))
        local inv = freezer.get_inventory(defines.inventory.chest)
        local keys = scheduler.chunk_keys(freezer.unit_number)
        assert(#keys > 1 and storage.warehouse_index[freezer.unit_number] == entry.key)
        for _, key in ipairs(keys) do
            assert(scheduler.entry_for(key).cold_state == entry.cold_state,
                "Powered warehouse allocated multiple cold states")
        end
        assert(proxy.energy == 0 and entry.cold_state.level == 0)
        local hard = script.active_mods["pyhardmode"] ~= nil
        local capacity = hard and 9000000000 or 3000000000
        local maintenance = hard and 15000000 or 10000000
        assert(proxy.electric_buffer_size == capacity, "Incorrect native thermal profile")
        local pole = assert(surface.create_entity{
            name = "substation", position = {x = pos.x + 5, y = pos.y},
            force = freezer.force,
        })
        local generator = assert(surface.create_entity{
            name = "electric-energy-interface", position = {x = pos.x + 8, y = pos.y},
            force = freezer.force,
        })
        generator.power_production = 100000000
        generator.power_usage = 0
        generator.energy = generator.electric_buffer_size
        trial = {start = game.tick, freezer = freezer, proxy = proxy, entry = entry,
            pole = pole, generator = generator, capacity = capacity, maintenance = maintenance,
            stack = inv[#inv]}
        return
    end
    local t = trial
    if t.done then return end
    local elapsed = game.tick - t.start
    local charge_ticks = math.ceil(t.capacity / (2 * t.maintenance) * 60)
    local warm_ticks = math.ceil(t.capacity / t.maintenance * 60)
    local outage_tick = charge_ticks + 120
    if elapsed == 60 then
        t.charge = t.proxy.energy
        assert(math.abs(t.charge - t.maintenance * 2) < t.maintenance * 0.15,
            "Wrong native charging power: " .. t.charge)
        assert(t.entry.cold_state.level > 0 and t.entry.cold_state.level < 0.02)
    elseif elapsed == charge_ticks + 60 then
        assert(t.proxy.energy >= t.capacity * 0.999, "Native freezer did not reach full cold on schedule")
        assert(t.entry.cold_state.level >= 0.999)
        assert(t.stack.set_stack{name = ITEM_NAMES[1], count = 1})
        t.stack.spoil_tick = game.tick + REMAINING
    elseif elapsed == outage_tick then
        assert(t.proxy.energy >= t.capacity * 0.999 and t.entry.cold_state.level >= 0.999)
        t.baseline = t.stack.spoil_tick
        t.generator.destroy()
    elseif elapsed == outage_tick + 60 then
        local loss = t.capacity - t.proxy.energy
        assert(math.abs(loss - t.maintenance) < t.maintenance * 0.15,
            "Wrong native thermal loss: " .. loss)
        assert(t.entry.cold_state.level < 1 and t.entry.cold_state.level > 0.99)
        assert(t.stack.valid_for_read and t.stack.spoil_tick > t.baseline,
            "Tail chunk stopped preserving immediately on power cut")
        t.loss = loss
    elseif elapsed == outage_tick + warm_ticks + 60 then
        assert(t.proxy.energy <= t.maintenance / 60 and t.entry.cold_state.level <= 0.001,
            "Native freezer did not warm to ambient on schedule")
        local pos = t.freezer.position
        t.generator = assert(surface.create_entity{
            name = "electric-energy-interface", position = {x = pos.x + 8, y = pos.y},
            force = t.freezer.force,
        })
        t.generator.power_production = 100000000
        t.generator.power_usage = 0
        t.generator.energy = t.generator.electric_buffer_size
    elseif elapsed == outage_tick + warm_ticks + 120 then
        assert(t.entry.cold_state.level > 0 and t.entry.cold_state.level < 0.02,
            "Freezer did not resume cooling after an outage")
        log(("PY-DECAY COLD PASS: capacity=%g J charge=%g J/s loss=%g J/s charge_ticks=%d warm_ticks=%d restored_temperature=%.3fC"):format(
            t.capacity, t.charge, t.loss, charge_ticks, warm_ticks, -100 * t.entry.cold_state.level))
        t.freezer.destroy{raise_destroy = true}
        t.pole.destroy()
        t.generator.destroy()
        t.done = true
    end
end

script.on_nth_tick(1, function()
    cold_trial()
    if not decay_done then
        if state then observe() else begin() end
    end
    if decay_done and trial.done then script.finish_test(true) end
end)
