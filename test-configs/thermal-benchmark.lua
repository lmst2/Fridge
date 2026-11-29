-- Injected into temporary 1.1.0 and candidate trees by CI, never shipped.
-- Measure the real scheduler/executor under identical fully loaded workloads.
local scheduler = require("script.scheduler")
local executor = require("script.executor")
local config = require("script.config")
local case = script.test_arg:sub(#"benchmark-" + 1)
local tier = tonumber(case:match("^mk(%d)$"))
local new_freezer = tier or case:match("^freezer%-")
local large = case == "legacy-large" or case == "freezer-large"
local fridges, warehouses = large and 200 or 50, large and 40 or 10
local fridge_name = tier and ("refrigerated-steel-chest-mk" .. tier) or "refrigerater"
local warehouse_name = new_freezer and "freezing-warehouse" or "preservation-warehouse"
local proxy_name = new_freezer and "cold-chain-power-proxy" or "warehouse-power-proxy"
local warmup, duration = 360, 1200
local meter, started, slots, entries, states
local original_tick, original_power = scheduler.tick, executor.check_warehouse_power
local original_process = executor.process_entry

-- The two timer objects accumulate just the real preservation calls; the
-- same instrumentation is installed in both revisions. Never read timing
-- values in Lua or use machine-dependent timing thresholds.
function executor.check_warehouse_power(tick)
    if meter then meter.power.restart() end
    original_power(tick)
    if meter then meter.power.stop() end
end

function executor.process_entry(entry, tick)
    local before = entry.last
    local cost = original_process(entry, tick)
    if meter then
        meter.work = meter.work + cost
        meter.tick_work = meter.tick_work + cost
        if cost > 0 then
            meter.gap = math.max(meter.gap, tick - before)
            meter.visits = meter.visits + 1
        end
    end
    return cost
end

function scheduler.tick(tick, process)
    if not meter then return original_tick(tick, process) end
    local grant = math.min(storage.credit + storage.demand, storage.demand)
    meter.tick_work = 0
    meter.scheduler.restart()
    original_tick(tick, process)
    meter.scheduler.stop()
    assert(meter.tick_work <= math.max(grant, 0) + config.MAX_ENTRY_SLOTS + 0.000001,
        "Actual tick work exceeded the scheduler credit bound")
    meter.max_work = math.max(meter.max_work, meter.tick_work)
    meter.ticks = meter.ticks + 1
end

local function setup()
    local surface = game.surfaces.nauvis
    surface.request_to_generate_chunks({x = 50, y = 50}, 5)
    surface.force_generate_chunk_requests()
    local area = {{-8, -8}, {112, 112}}
    for _, obstacle in ipairs(surface.find_entities_filtered{
        area = area, type = {"tree", "simple-entity", "cliff"},
    }) do obstacle.destroy() end
    local tiles = {}
    for x = -8, 111 do
        for y = -8, 111 do tiles[#tiles + 1] = {name = "grass-1", position = {x, y}} end
    end
    surface.set_tiles(tiles, true)
    slots = 0
    local function place(name, x, y)
        local entity = assert(surface.create_entity{
            name = name, position = {x, y}, force = game.forces.player, raise_built = true,
        }, "Failed to place " .. name)
        local inv = entity.get_inventory(defines.inventory.chest)
        for i = 1, #inv do assert(inv[i].set_stack{name = "yumako", count = 1}) end
        slots = slots + #inv
        return entity
    end
    for i = 0, fridges - 1 do
        place(fridge_name, (i % 20) * 3, math.floor(i / 20) * 3)
    end
    for i = 0, warehouses - 1 do
        local entity = place(warehouse_name, (i % 10) * 9, 36 + math.floor(i / 10) * 9)
        local proxy = assert(surface.find_entity(proxy_name, entity.position))
        proxy.energy = 3000000000
        -- No external supply: the old buffer stays above its threshold
        -- during the sample and the new freezer gradually warms.
    end
    started = game.tick
end

script.on_nth_tick(1, function()
    if not started then setup(); return end
    local elapsed = game.tick - started
    if elapsed == warmup then
        entries = #storage.queue
        assert(storage.total_work == slots, "Initial slot work does not match placed inventories")
        local unique, samples = {}, 0
        for _, entry in pairs(storage.queue) do
            if entry.cold_state then unique[entry.cold_state] = true end
        end
        states = 0
        for _ in pairs(unique) do states = states + 1 end
        for _ in pairs(storage.warehouse_index) do samples = samples + 1 end
        assert(samples == warehouses, "Expected one power sample per warehouse")
        assert(states == (new_freezer and warehouses or 0), "Expected one cold state per new freezer")
        assert(#storage.probes == (config.probes_on and fridges + warehouses or 0), "Unexpected probe count")
        meter = {scheduler = helpers.create_profiler(true), power = helpers.create_profiler(true),
            work = 0, max_work = 0, visits = 0, gap = 0, ticks = 0}
    elseif elapsed == warmup + duration then
        assert(meter.ticks == duration, "Incorrect profiling window")
        assert(#storage.queue == entries and storage.total_work == slots, "Queue/work changed during fixture")
        assert(meter.visits > entries and meter.gap <= config.PERIOD_MAX + 60, "Inventory refresh starved")
        local line = ("BENCH %s | fridges=%d | warehouses=%d | slots=%d | queue=%d | cold_states=%d | work_per_tick=%.3f | max_work=%d | max_gap=%d | visits=%d"):format(
            case, fridges, warehouses, slots, entries, states, meter.work / meter.ticks,
            meter.max_work, meter.gap, meter.visits)
        log(line)
        helpers.write_file("benchmark-" .. case .. ".txt", {"", line, "\nScheduler total (1200 ticks): ", meter.scheduler,
            "\nPower pass total (1200 ticks): ", meter.power, "\n"})
        script.finish_test(true)
    end
end)
