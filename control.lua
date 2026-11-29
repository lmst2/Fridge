--- Fridge Mod Control Script
-- Preservation mechanics for refrigerators, warehouses and related entities:
-- everything this mod tracks slows or stops the spoilage of what it holds.
--
-- Three files share the work. `script/scheduler.lua` owns *when*: the entry
-- queue, the due-order heap, adaptive periods and the per-tick slot budget.
-- `script/executor.lua` owns *what*: every inventory read and write, one fused
-- pass per visit. `script/config.lua` owns every constant and setting. This
-- file only wires them to the game: which prototypes are tracked, and what
-- each event does to the queue.
--
-- @module control
-- @author LightningMaster
-- @license MIT
-- @copyright 2025

local config = require("script.config")
local scheduler = require("script.scheduler")
local executor = require("script.executor")
local thermal = require("script.thermal")
local unlocks = require("script.thermal-unlocks")
local cold = require("script.cold")
local legacy = require("script.legacy")

local floor = math.floor

local PRESERVATION_STATE_VERSION = 4

---- Tracked entities ----

-- One descriptor per prototype this mod preserves. Everything else derives
-- from this table: the surface scan, the event filter, and what a new entity
-- becomes when built. A name cannot be handled by one and missed by another.
--
--   kind         how the entry is processed
--   inventory    which inventory to walk
--   rate_key     which legacy setting or thermal tier controls it
--   fixed_rate   immutable Mk rate (nil for configurable legacy equipment)
local TRACKED = {}

local function describe(names, spec)
    for _, name in pairs(names) do
        TRACKED[name] = spec
    end
end

describe({ "refrigerater",
           "logistic-refrigerater-passive-provider",
           "logistic-refrigerater-requester",
           "logistic-refrigerater-buffer" },
         { kind = "container", rate_key = "fridge",
           inventory = defines.inventory.chest })

describe({ "preservation-wagon" },
         { kind = "container", rate_key = "wagon",
           inventory = defines.inventory.cargo_wagon })

describe({ "preservation-fast-inserter",
           "preservation-long-inserter",
           "preservation-bulk-inserter",
           "preservation-stack-inserter" },
         { kind = "inserter", rate_key = "inserter" })

describe({ "preservation-warehouse" },
         { kind = "warehouse", rate_key = "warehouse",
           inventory = defines.inventory.chest })

-- Freezing cargo bays and unloading bays do not hold items themselves; they
-- grant capacity to the platform hub, which is what actually gets preserved.
describe({ "preservation-platform-warehouse",
           "preservation-platform-unloading-bay" },
         { kind = "bay" })

-- Build descriptors once. No equipment/technology lookup occurs on tick.
-- Powered freezing uses a native electrical buffer and integrated recovery.
local function describe_thermal_equipment()
    for _, equipment in ipairs(thermal.equipment) do
        local inventory
        if equipment.type == "cargo-wagon" then
            inventory = defines.inventory.cargo_wagon
        elseif equipment.kind == "container" then
            inventory = defines.inventory.chest
        end
        for tier = 1, thermal.active_tiers do
            local spec = thermal.tiers[tier]
            TRACKED[thermal.variant_name(equipment, tier)] = {
                kind = equipment.kind,
                inventory = inventory,
                rate_key = spec.rate_key,
                fixed_rate = spec.rate,
            }
        end
        if equipment.freezing then
            TRACKED[thermal.variant_name(equipment, 4)] = {
                kind = "warehouse", inventory = inventory, cold = true,
            }
        end
    end
end
TRACKED["freezing-warehouse"] = {
    kind = "warehouse", inventory = defines.inventory.chest, cold = true,
}

--- Rebuild one platform entry from the hub's actual connected cargo bays.
-- The hub API excludes disconnected bays and distinguishes platform hubs from
-- cargo landing pads. Ordinary cargo bays are retained in the capacity layout,
-- even though only this mod's freezing bays are added to the preservation list.
local function refresh_platform(hub, tick, excluded_bay)
    if not (hub and hub.valid and hub.type == "space-platform-hub") then return end

    local connected_bays = {}
    for _, bay in ipairs(hub.get_cargo_bays()) do
        if bay ~= excluded_bay and bay.valid
            and bay.cargo_bay_connection_owner == hub then
            connected_bays[#connected_bays + 1] = bay
        end
    end
    table.sort(connected_bays, function(a, b) return a.unit_number < b.unit_number end)

    local preservation_bays = {}
    for _, bay in ipairs(connected_bays) do
        local spec = TRACKED[bay.name]
        if spec and spec.kind == "bay" then
            preservation_bays[#preservation_bays + 1] = bay
        end
    end

    local surface_name = hub.surface.name
    local key = scheduler.platform_key(surface_name)
    local entry = scheduler.entry_for(key)

    if #preservation_bays == 0 then
        if entry then
            executor.probe_remove(surface_name)
            executor.forget(entry.key)
            scheduler.queue_remove(entry.key)
        end
        return
    end

    local work, signature = executor.platform_work(hub, connected_bays)
    local now = tick or game.tick

    if entry then
        local layout_changed = entry.bay_signature ~= signature
        entry.entity = hub
        entry.rate_key = "platform"
        entry.bays = preservation_bays
        entry.connected_bays = connected_bays
        entry.bay_signature = signature
        if layout_changed then
            -- A connected bay was added, removed, or changed quality. Its
            -- slot range may have shifted, so discard the old slot baselines.
            entry.slot_state = {}
            entry.slot_state_ready = false
            entry.last = now
            entry.deadline = nil
            entry.count = nil
            entry.primed = false
            executor.forget(entry.key)
            scheduler.expedite(entry, now)
        end
        scheduler.set_work(entry, work)
    else
        scheduler.queue_add {
            key = key,
            kind = "platform",
            rate_key = "platform",
            entity = hub,
            surface = surface_name,
            bays = preservation_bays,
            connected_bays = connected_bays,
            slot_state = {},
            slot_state_ready = false,
            bay_signature = signature,
            work = work,
        }
    end

    if config.probes_on then
        executor.probe_add { surface = surface_name }
    end
end

--- The tracked names that exist in this game, as a find_entities_filtered list.
-- The stack inserter needs Space Age and the unloading bay additionally needs
-- Factorio 2.1; filtering on the prototype covers both without version guards.
local function tracked_names()
    local present = {}
    for name in pairs(TRACKED) do
        if prototypes.entity[name] then present[#present + 1] = name end
    end
    table.sort(present)  -- pairs() order is not stable across saves
    return present
end

---- Runtime events ----

--- Start tracking an entity, creating whatever it needs to work.
local function track(entity)
    local spec = TRACKED[entity.name]
    if not spec then return end

    if spec.kind == "bay" then
        local hub = entity.cargo_bay_connection_owner
        if hub and hub.valid then refresh_platform(hub, game.tick) end
        return
    end

    if not spec.inventory then
        local entry = {
            key = entity.unit_number,
            kind = spec.kind,
            rate_key = spec.rate_key,
            fixed_rate = spec.fixed_rate,
            entity = entity,
            stack_state_ready = spec.kind == "inserter",
            work = spec.kind == "loader" and 2 or nil,
        }
        scheduler.queue_add(entry)
        return
    end

    local proxy, cold_state
    if spec.kind == "warehouse" then
        proxy = entity.surface.create_entity {
            name = spec.cold and config.COLD_PROXY_NAME or config.PROXY_NAME,
            position = entity.position,
            force = entity.force,
        }
        if not proxy then return end
        if spec.cold then
            proxy.energy = 0
            cold_state = cold.new(proxy.electric_buffer_size, 0, game.tick)
        end
    end

    -- Split a large inventory into one entry per slot range, so no single visit
    -- can cost more than MAX_ENTRY_SLOTS however big the container is.
    local inv = entity.get_inventory(spec.inventory)
    local slots = inv and #inv or 1
    local max_slots = config.MAX_ENTRY_SLOTS
    for chunk = 0, floor((slots - 1) / max_slots) do
        local from = chunk * max_slots + 1
        local to = from + max_slots - 1
        local entry = {
            key = scheduler.chunk_key(entity.unit_number, chunk),
            kind = spec.kind,
            rate_key = spec.rate_key,
            fixed_rate = spec.fixed_rate,
            entity = entity,
            uid = entity.unit_number,
            proxy = proxy,
            cold_state = cold_state,
            cold_seen = cold_state and 0 or nil,
            inventory = spec.inventory,
            from = from,
            to = to < slots and to or slots,
        }
        if spec.kind == "container" or spec.kind == "warehouse" then
            entry.slot_state = {}
            entry.slot_state_ready = true
        end
        if spec.kind == "warehouse" and not cold_state and from == 1 then
            entry.powered = proxy.energy > config.WAREHOUSE_ENERGY
        end
        scheduler.queue_add(entry)
    end

    if config.probes_on then
        executor.probe_add {
            entity = entity,
            inventory = spec.inventory,
            uid = entity.unit_number,
        }
    end
end

--- @function OnEntityCreated
-- on_entity_cloned reports the new entity as `destination`; without it a
-- cloned freezer was never tracked.
local function OnEntityCreated(event)
    local entity = event.created_entity or event.entity or event.destination
    if not (entity and entity.valid) then return end

    local spec = TRACKED[entity.name]
    if spec then
        track(entity)
    elseif entity.type == "cargo-bay" then
        -- A newly connected ordinary bay can bring an older freezing bay into
        -- the hub's connected set, so refresh on every cargo-bay construction.
        local hub = entity.cargo_bay_connection_owner
        if hub and hub.valid then refresh_platform(hub, event.tick) end
    end
end

--- @function OnTrainCreated
-- Rolling stock can appear without any build event. Subsurface carries a train
-- through a tunnel by create_entity-ing a copy of each carriage on the far
-- surface and destroy()-ing the original, and neither half raises one, so a
-- preservation wagon came out the other end untracked and silently stopped
-- preserving its cargo from its first transit onwards.
local function OnTrainCreated(event)
    local train = event.train
    if not (train and train.valid) then return end
    for _, carriage in pairs(train.carriages) do
        -- Chunk 0 keeps the bare unit_number, so that is what to test for.
        if carriage.valid and TRACKED[carriage.name]
            and not scheduler.entry_for(carriage.unit_number) then
            track(carriage)
        end
    end
end

--- @function OnEntityRemoved
local function OnEntityRemoved(event)
    local entity = event.entity
    if not (entity and entity.valid) then return end

    if entity.type == "cargo-bay" then
        local hub = entity.cargo_bay_connection_owner
        if not (hub and hub.valid and hub.type == "space-platform-hub") then
            local platform = entity.surface.platform
            hub = platform and platform.hub
        end
        if hub and hub.valid then
            refresh_platform(hub, event.tick, entity)
        end
        return
    end

    local spec = TRACKED[entity.name]
    if not spec then return end

    local entry = scheduler.entry_for(entity.unit_number)
    if entry and entry.proxy and entry.proxy.valid then entry.proxy.destroy() end
    executor.probe_remove(entity.unit_number)
    for _, key in pairs(scheduler.chunk_keys(entity.unit_number)) do
        executor.forget(key)
        scheduler.queue_remove(key)
    end
end

--- Re-check a container a player just moved items in or out of.
--
-- Nothing tells a mod that an item entered a chest, so a stack put into a
-- freezer is invisible until that container's next visit. Drop one in with
-- less life left than that and it spoils inside a working freezer. Player
-- transfers are observable though, and rare enough to act on directly: one
-- player action touches one container, where priming in bulk would hand back
-- the very stall this scheduler exists to avoid.
--
-- `last` is deliberately untouched. The executor compares slot signatures
-- on the next walk and does not preserve a changed stack for the interval
-- before it was observed.
--
-- @function OnPlayerMovedItems
local function OnPlayerMovedItems(event)
    local entity = event.entity
    if not (entity and entity.valid and entity.unit_number) then return end

    -- Every chunk, since the stack could have landed in any slot, and every
    -- kind - a nearly-spoiled stack dropped into a refrigerator needs its
    -- deadline learned just as urgently as one dropped into a freezer.
    -- Dropping the item count also stops the large-factory skip
    -- short-circuiting the very visit that was asked for.
    for _, key in pairs(scheduler.chunk_keys(entity.unit_number)) do
        local entry = scheduler.entry_for(key)
        if entry then
            entry.count = nil
            scheduler.expedite(entry, event.tick)
        end
    end
end

--- Reset timing data when code is updated without an info.json version change.
-- This also covers development copies where Factorio does not raise
-- on_configuration_changed for a same-version source edit.
local function reset_preservation_timing(tick)
    executor.reset_rate_history(tick)
    for _, entry in pairs(storage.queue) do
        entry.last = tick
        entry.count = nil
        if entry.kind == "container" or entry.kind == "warehouse"
            or entry.kind == "platform" then
            entry.slot_state = {}
            entry.slot_state_ready = false
        elseif entry.kind == "loader" then
            entry.line_state = nil
        elseif entry.kind == "inserter" then
            entry.stack_state = nil
            entry.stack_state_ready = false
        end
        if entry.cold_state then
            local state = entry.cold_state
            if entry.from == 1 then
                state.total, state.tick = 0, tick
                local proxy = entry.proxy
                state.level = proxy and proxy.valid
                    and cold.level(proxy.energy, state.capacity) or 0
            end
            entry.cold_seen = 0
        elseif entry.kind == "warehouse" then
            local proxy = entry.proxy
            entry.powered = proxy and proxy.valid
                and proxy.energy > config.WAREHOUSE_ENERGY or false
        end
    end
end

--- @function OnTick
local function OnTick(event)
    -- The state-version check below also covers development updates where
    -- Factorio does not raise on_configuration_changed for a same-version edit.
    -- Run the setting migration here as well, so an old save never silently
    -- keeps the new wagon and inserter settings at their defaults.
    if config.migrate_legacy_rates() then
        config.refresh()
    end

    scheduler.init_state()
    local history = storage.preservation_rate_history
    if storage.preservation_state_version ~= PRESERVATION_STATE_VERSION
        or not history or #history == 0 then
        storage.preservation_state_version = PRESERVATION_STATE_VERSION
        reset_preservation_timing(event.tick)
    end
    executor.ensure_rate_history(event.tick)
    executor.check_warehouse_power(event.tick)
    if config.probes_on then executor.run_probes(event.tick) end
    scheduler.tick(event.tick, executor.process_entry)
end

--- @function OnSurfaceRenamed
-- Platform entries and their probes are keyed by surface name; follow it.
local function OnSurfaceRenamed(event)
    scheduler.rename_surface(event.old_name, event.new_name)
    executor.probe_rename_surface(event.old_name, event.new_name)
    -- The hub's handles were cached under the old entry key - still valid but
    -- unreachable there - and whatever DIED holding the new name may have
    -- left its handles under the key we are about to occupy: stale handles
    -- read valid_for_read=false and silently skip every slot. Drop both
    -- sides; the next walk rebuilds the small array.
    executor.forget(scheduler.platform_key(event.old_name))
    executor.forget(scheduler.platform_key(event.new_name))
end

--- Match the probe ring to config.probes_on.
--
-- probes_on only changes at load boundaries in practice (it depends on which
-- prototypes can spoil), but a save from before the ring existed needs its
-- tables created, and probe_add is idempotent, so re-syncing is always safe.
local function sync_probes()
    storage.probes = storage.probes or {}
    storage.probe_index = storage.probe_index or {}
    if not config.probes_on then
        storage.probes, storage.probe_index = {}, {}
        storage.probe_acc, storage.probe_cursor = 0, 1
        return
    end

    for _, entry in pairs(storage.queue) do
        if entry.kind == "platform" then
            executor.probe_add { surface = entry.surface }
        elseif entry.inventory and entry.entity and entry.entity.valid then
            executor.probe_add {
                entity = entry.entity,
                inventory = entry.inventory,
                uid = entry.uid or entry.entity.unit_number,
            }
        end
    end
end

--- @function OnSettingsChanged
local function OnSettingsChanged(event)
    local previous_rates = config.rates
    config.refresh()

    local rates_changed = false
    for key, rate in pairs(config.rates) do
        if previous_rates[key] ~= rate then
            rates_changed = true
            break
        end
    end

    if rates_changed then
        local tick = event and event.tick or game.tick
        executor.record_rate_change(tick, previous_rates, config.rates)
        for _, entry in pairs(storage.queue) do
            entry.count = nil
            scheduler.expedite(entry, tick)
        end
    end

    sync_probes()
end

---- Initialisation ----

--- Rebuild the queue from scratch by scanning every surface.
--
-- Retain deadlines, last-visit ticks and slot signatures across ordinary
-- configuration changes. A storage-schema migration resets timing baselines
-- because older saves have no slot signatures or rate history. Warehouse
-- timing always restarts because its power proxy is recreated.
local function init_entities(reset_timing)
    local memory = {}
    if storage.queue then
        for _, entry in pairs(storage.queue) do
            if entry.kind ~= "probe" then
                memory[entry.key] = {
                    deadline = entry.deadline,
                    last = entry.last,
                    slot_state = entry.slot_state,
                    slot_state_ready = entry.slot_state_ready,
                    stack_state = entry.stack_state,
                    stack_state_ready = entry.stack_state_ready,
                    bay_signature = entry.bay_signature,
                }
                -- Preserve the charge of an existing warehouse when its
                -- power proxy is rebuilt. Only its first chunk owns it.
                if entry.kind == "warehouse" and entry.from == 1
                    and entry.proxy and entry.proxy.valid then
                    memory[entry.key].warehouse_energy = entry.proxy.energy
                end
            end
        end
    end

    scheduler.reset_state()

    local names = tracked_names()
    if #names == 0 then return end

    for _, surface in pairs(game.surfaces) do
        local entities = surface.find_entities_filtered { name = names }
        -- Pre-queue saves (or a missing queue entry) can still have a charged
        -- native proxy. Recover that charge before clearing the old proxies.
        for _, entity in pairs(entities) do
            local spec = TRACKED[entity.name]
            if spec.kind == "warehouse" then
                local known = memory[entity.unit_number]
                if not known or known.warehouse_energy == nil then
                    local proxy = surface.find_entity(
                        spec.cold and config.COLD_PROXY_NAME or config.PROXY_NAME, entity.position)
                    if proxy and proxy.force == entity.force then
                        known = known or {}
                        known.warehouse_energy = proxy.energy
                        memory[entity.unit_number] = known
                    end
                end
            end
        end
        for _, proxy in pairs(surface.find_entities_filtered { name = {config.PROXY_NAME, config.COLD_PROXY_NAME} }) do
            proxy.destroy()
        end
        for _, entity in pairs(entities) do
            track(entity)
        end
    end

    local now = game.tick
    for _, entry in pairs(storage.queue) do
        local known = memory[entry.key]
        if known then
            entry.deadline = known.deadline

            if entry.kind == "warehouse" then
                if known.warehouse_energy ~= nil and entry.proxy and entry.proxy.valid then
                    entry.proxy.energy = math.min(known.warehouse_energy,
                        entry.proxy.electric_buffer_size)
                end
                if reset_timing or not known.slot_state_ready then
                    entry.slot_state = {}
                    entry.slot_state_ready = false
                else
                    entry.slot_state = known.slot_state or {}
                    entry.slot_state_ready = true
                end
                -- The power proxy was recreated above. Start a new power
                -- interval rather than crediting time before that proxy existed.
                entry.last = now
                if entry.cold_state then
                    if entry.from == 1 then
                        local state = entry.cold_state
                        state.level = cold.level(entry.proxy.energy, state.capacity)
                        state.total, state.tick = 0, now
                    end
                    entry.cold_seen = 0
                else
                    entry.powered = entry.proxy and entry.proxy.valid
                        and entry.proxy.energy > config.WAREHOUSE_ENERGY or false
                end

            elseif entry.kind == "container" then
                if reset_timing or not known.slot_state_ready then
                    entry.slot_state = {}
                    entry.slot_state_ready = false
                    entry.last = now
                else
                    entry.slot_state = known.slot_state or {}
                    entry.slot_state_ready = true
                    if known.last and known.last < entry.last then
                        entry.last = known.last
                    end
                end

            elseif entry.kind == "platform" then
                if reset_timing or not known.slot_state_ready
                    or known.bay_signature ~= entry.bay_signature then
                    entry.slot_state = {}
                    entry.slot_state_ready = false
                    entry.last = now
                else
                    entry.slot_state = known.slot_state or {}
                    entry.slot_state_ready = true
                    if known.last and known.last < entry.last then
                        entry.last = known.last
                    end
                end

            elseif entry.kind == "inserter" then
                if reset_timing or not known.stack_state_ready then
                    entry.stack_state = nil
                    entry.stack_state_ready = false
                    entry.last = now
                else
                    entry.stack_state = known.stack_state
                    entry.stack_state_ready = true
                    if known.last and known.last < entry.last then
                        entry.last = known.last
                    end
                end

            elseif reset_timing then
                entry.last = now
            elseif known.last and known.last < entry.last then
                entry.last = known.last
            end

            if known.deadline then
                local when = known.deadline - config.SAFETY
                if when < now then when = now end
                scheduler.expedite(entry, when)
            end
        end
    end
end

--- Initialise or migrate the preservation timing data stored in the save.
-- The first version with slot snapshots and rate history cannot reconstruct
-- those values for existing entries, so it starts their timing baseline now.
local function migrate_storage()
    local history = storage.preservation_rate_history
    local history_missing = not history or #history == 0

    if storage.preservation_state_version == PRESERVATION_STATE_VERSION then
        executor.ensure_rate_history(game.tick)
        return history_missing
    end

    storage.preservation_state_version = PRESERVATION_STATE_VERSION
    executor.reset_rate_history(game.tick)
    return true
end

local function init_events()
    if script.active_mods["aai-loaders"] then
        thermal.add_aai_loaders(prototypes.get_entity_filtered{{filter = "type", type = "loader-1x1"}})
    end
    describe_thermal_equipment()
    config.refresh()
    executor.init_cache()

    local filter = {}
    for _, name in pairs(tracked_names()) do
        filter[#filter + 1] = { filter = "name", name = name }
    end
    -- Track ordinary cargo bays too: they can connect or disconnect a freezing
    -- bay and shift the slot ranges contributed by bays later in the chain.
    filter[#filter + 1] = { filter = "type", type = "cargo-bay" }

    for _, event in pairs {
        defines.events.on_built_entity,                 -- player built
        defines.events.on_entity_cloned,                -- copied
        defines.events.on_robot_built_entity,           -- robot built
        defines.events.on_space_platform_built_entity,  -- space platform
        defines.events.script_raised_built,             -- script created
        defines.events.script_raised_revive,            -- revived
    } do
        script.on_event(event, OnEntityCreated, filter)
    end

    for _, event in pairs {
        defines.events.on_player_mined_entity,          -- player removed
        defines.events.on_robot_mined_entity,           -- robot removed
        defines.events.on_space_platform_mined_entity,  -- space platform
        defines.events.on_entity_died,                  -- destroyed
        defines.events.script_raised_destroy,           -- script removed
    } do
        script.on_event(event, OnEntityRemoved, filter)
    end

    -- The only item movement into a container a mod can observe. Unfiltered
    -- because both carry an arbitrary entity; the handler drops anything it is
    -- not already tracking in one lookup.
    script.on_event(defines.events.on_player_fast_transferred, OnPlayerMovedItems)
    script.on_event(defines.events.on_gui_closed, OnPlayerMovedItems)

    script.on_event(defines.events.on_tick, OnTick)
    -- The only notice a mod gets that rolling stock exists when whatever built
    -- it raised no build event. Unfiltered: the event carries no entity to
    -- filter on, and the handler drops a train of untracked carriages in one
    -- lookup each.
    script.on_event(defines.events.on_train_created, OnTrainCreated)
    script.on_event(defines.events.on_surface_renamed, OnSurfaceRenamed)
    script.on_event(defines.events.on_runtime_mod_setting_changed, OnSettingsChanged)
    unlocks.register_events()
end

---- Lifecycle ----

-- Transfer previously earned inserter research to the split Py technologies
-- only when their new prerequisites have already been researched. This runs
-- once on upgrade, not every time a configuration changes.
local function migrate_py_inserter_research()
    if storage.py_inserter_research_migrated then return end
    for _, force in pairs(game.forces) do
        local technologies = force.technologies
        local long = technologies["preservation-long-inserter-tech"]
        local bulk = technologies["preservation-bulk-inserter-tech"]
        if not (long and bulk) then return end
        if technologies["preservation-fast-inserter"].researched then
            for _, technology in ipairs({long, bulk}) do
                local ready = true
                for _, prerequisite in pairs(technology.prerequisites) do
                    if not prerequisite.researched then ready = false; break end
                end
                if ready then technology.researched = true end
            end
        end
    end
    storage.py_inserter_research_migrated = true
end


script.on_load(init_events)

script.on_init(function()
    config.initialize_rate_settings()
    legacy.migrate()
    migrate_py_inserter_research()
    scheduler.init_state()
    init_events()
    local reset_timing = migrate_storage()
    init_entities(reset_timing)
    unlocks.sync_all()
end)

script.on_configuration_changed(function(event)
    legacy.migrate(event)
    config.migrate_legacy_rates()
    migrate_py_inserter_research()
    config.refresh()
    scheduler.init_state()
    init_events()
    local reset_timing = migrate_storage()
    init_entities(reset_timing)
    unlocks.sync_all()
end)

-- Register the regression suite only when Factorio Test is enabled. It is not
-- a runtime dependency and has no effect in an ordinary game.
if script.active_mods["factorio-test"] then
    local test_files = { "tests.compatibility" }
    if script.active_mods["space-age"] then
        test_files[#test_files + 1] = "tests.preservation"
    end
    require("__factorio-test__/init")(test_files)
end

-- Native headless Py decay experiment; the normal runtime never registers it.
if script.active_mods["py-cold-chain-decay-test"] and script.test_arg == "py-decay" then
    require("tests.py_decay")
end
