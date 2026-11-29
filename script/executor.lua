--- The executor: every Lua<->C++ inventory crossing the mod makes.
--
-- A visit is one fused pass: it reads each stack once and, in that same pass,
-- rewrites its spoil tick, learns the range's earliest deadline and counts the
-- real cost to bill the scheduler. Reading and writing are not split into
-- separate passes - measured, a second pass re-pays the LuaItemStack creation
-- per slot and costs ~60% more than doing both at once.
--
-- Two properties make visiting safe at any time. Recovery is derived from the
-- time actually elapsed since an entry was last visited, but it is applied only
-- to stacks whose slot signature still matches the previous visit. A changed
-- stack becomes the new baseline without receiving recovery for the interval
-- before it was observed. And a visit is charged what it really cost rather
-- than a prediction. The scheduler permits at most one due entry beyond the
-- available credit and carries that overrun forward as negative credit.
--
-- @module script.executor

local config = require("script.config")
local scheduler = require("script.scheduler")

local floor = math.floor

local FRESHNESS_MARGIN = config.FRESHNESS_MARGIN
local SKIP_DRIFT = config.SKIP_DRIFT

local executor = {}

---- Stack handle cache ----

-- Indexing an inventory (`inv[i]`) creates a fresh LuaItemStack userdata each
-- time; measured, that creation is ~40% of a fused walk and all of its GC
-- churn. A slot handle stays valid as long as its inventory does, so they are
-- built once and reused across walks: 2.10 -> 1.04 us per slot.
--
-- Keyed by entry key - one array per slot range - and filled lazily INSIDE
-- the walk, one slot as it is examined. That way creation is billed as part
-- of the visit that needed it, a capped walk builds handles only as far as
-- it actually reached, and no visit can build more than it walks, whichever
-- chunk of a large container comes due first. alive() drops dead entities
-- before any walk, and a valid entity implies valid handles. Module-local
-- and rebuilt lazily after every load - handles must never reach `storage`.
local stack_handles = {}

-- LuaInventory handles, same lifecycle, same keys (entry.key for walk
-- entries, unit_number for container probes). Each get_inventory call is a
-- method LOOKUP, and in this engine every method lookup mints a fresh
-- ~90-byte closure besides the ~60-byte inventory userdata; cached, the
-- steady state pays neither.
local inv_handles = {}

--- The cached inventory handle for this key, revalidated on every use.
local function inv_for(key, entity, inventory)
    local inv = inv_handles[key]
    if inv and inv.valid then return inv end
    inv = entity.get_inventory(inventory)
    inv_handles[key] = inv
    return inv
end

--- The (lazily filled) handle array for one entry's slot range.
local function stacks_for(key)
    local stacks = stack_handles[key]
    if not stacks then
        stacks = {}
        stack_handles[key] = stacks
    end
    return stacks
end

--- Drop one entry's cached handles (its entity was removed or replaced).
function executor.forget(key)
    if key then
        stack_handles[key] = nil
        inv_handles[key] = nil
    end
end

---- Prototype cache ----

local spoilable = {}   -- name -> boolean, for the probes' contents filter
local bay_bonus = {}   -- bay prototype -> quality name -> slots it grants

function executor.init_cache()
    stack_handles = {}
    inv_handles = {}
    spoilable = {}
    bay_bonus = {}
    local worst_quality = 1
    local ok = pcall(function()
        for _, quality in pairs(prototypes.quality) do
            local multiplier = quality.spoil_ticks_multiplier
            if multiplier < worst_quality then worst_quality = multiplier end
        end
    end)
    if not ok then worst_quality = 1 end

    -- The shortest spoil life in this game, quality-adjusted: the number the
    -- config derives the discovery guarantee from. nil when nothing spoils.
    local min_spoil
    for _, proto in pairs(prototypes.item) do
        local ticks = proto.get_spoil_ticks()
        if ticks > 0 and (not min_spoil or ticks < min_spoil) then
            min_spoil = ticks
        end
    end
    if min_spoil and worst_quality < 1 then
        min_spoil = floor(min_spoil * worst_quality)
    end
    config.set_min_spoil(min_spoil)
end

---- Preserving stacks ----

--- Push one stack's spoil time back, never past brand new.
--
-- The "brand new" ceiling needs the item's full spoil life - which depends
-- on its prototype AND its quality. Asking for either allocates: reading
-- `stack.prototype` or `stack.quality` mints a ~60-byte userdata per call,
-- which at scale made the garbage collector sweep the whole retained handle
-- set every few hundred ticks. The life is instead derived from two FREE
-- number reads: spoil_percent tells how far along the item is, so
-- remaining / (1 - percent) IS the full life, exact across every quality
-- and mod (verified to zero error against get_spoil_ticks). No prototype
-- cache, no quality detection, no per-slot allocation.
--
-- @param stack LuaItemStack, already known to be valid_for_read
-- @return number|nil The tick it will now spoil on, or nil if it cannot spoil
local function preserve_stack(stack, recover, tick)
    local current = stack.spoil_tick
    if current <= 0 then return nil end

    local share = 1 - stack.spoil_percent
    if share > 0 then
        local limit = tick + floor((current - tick) / share + 0.5)
            - FRESHNESS_MARGIN
        if current < limit then
            local extended = current + recover
            current = extended < limit and extended or limit
            stack.spoil_tick = current
        end
    end
    return current
end

--- Walk one slot range of an inventory, preserving what can spoil.
--
-- The earliest spoil tick falls out of values the pass reads anyway, so every
-- kind reports it and the scheduler shortens the period of whatever holds
-- something close to dying. For freezers that keeps the no-spoil promise; for
-- refrigerators and wagons it makes a dying item's last stretch exact - the
-- slowdown must be applied before the raw spoil tick arrives, or the item
-- dies early inside a working fridge.
--
-- @param stacks Cached per-slot handles covering [from, to]
-- @param from,to Slot range this entry owns (a large inventory is split)
-- @param cap Optional limit on how many stacks are preserved
-- @return number Slots examined - the visit's real cost
-- @return number|nil Earliest tick anything in range spoils
local function walk(inv, stacks, from, to, recover, tick, cap,
                    slot_state, slot_state_ready)
    if inv.is_empty() then
        if slot_state then
            for i = from, to do slot_state[i] = nil end
        end
        return 1
    end

    local scanned, preserved = to - from + 1, 0
    local deadline

    -- The body of preserve_stack, inlined. A Lua call per slot measured at 39%
    -- of this loop's total cost - the walk is the one place in the mod where
    -- that is worth the duplicated lines. See preserve_stack for why the
    -- ceiling comes from spoil_percent and not the prototype.
    --
    -- A slot only receives recovery when its signature (item name, stack count
    -- and spoil tick) matches the previous visit. A changed stack may contain
    -- items inserted after that visit, so it becomes the new baseline without
    -- receiving recovery for that interval.
    local ceiling = tick - FRESHNESS_MARGIN

    for i = from, to do
        local stack = stacks[i]
        if stack == nil then
            stack = inv[i]
            stacks[i] = stack
        end

        if stack.valid_for_read then
            local spoils_at = stack.spoil_tick
            if spoils_at > 0 then
                local previous = slot_state and slot_state[i]
                local unchanged = not slot_state or
                    (slot_state_ready and previous
                     and previous.name == stack.name
                     and previous.count == stack.count
                     and previous.spoil_tick == spoils_at)

                if unchanged then
                    local share = 1 - stack.spoil_percent
                    if share > 0 and spoils_at < ceiling
                        + floor((spoils_at - tick) / share + 0.5) then
                        local limit = ceiling
                            + floor((spoils_at - tick) / share + 0.5)
                        local extended = spoils_at + recover
                        spoils_at = extended < limit and extended or limit
                        stack.spoil_tick = spoils_at
                    end
                end

                if slot_state then
                    local state = previous
                    if not state then
                        state = {}
                        slot_state[i] = state
                    end
                    state.name = stack.name
                    state.count = stack.count
                    state.spoil_tick = spoils_at
                end
            else
                spoils_at = nil
                if slot_state then slot_state[i] = nil end
            end

            if spoils_at then
                if not deadline or spoils_at < deadline then
                    deadline = spoils_at
                end
                preserved = preserved + 1
                if cap and preserved >= cap then
                    scanned = i - from + 1
                    break
                end
            end
        elseif slot_state then
            slot_state[i] = nil
        end
    end
    return scanned, deadline
end

---- Processing one entry ----

--- Ticks of spoilage to undo, given how long since this entry's last visit.
--
-- Deriving recovery from elapsed time rather than a fixed per-pass constant is
-- what lets the scheduler visit whenever it has budget: visited after 60 ticks
-- an entry gets exactly twice the nudge of one visited after 30, so the
-- effective spoil rate is identical either way. Counting whole rate boundaries
-- crossed makes the slowed rate exact without carrying a remainder.
local RATE_KEYS = { "fridge", "wagon", "inserter", "warehouse", "platform" }

local RATE_KEY_BY_KIND = {
    container = "fridge",
    inserter = "inserter",
    warehouse = "warehouse",
    platform = "platform",
}

local cold = require("script.cold")
local space_age = script.active_mods["space-age"] ~= nil

local function rate_for(entry)
    if entry.cold_state then return 0 end -- always maintain slot baselines
    return entry.fixed_rate or config.rates[entry.rate_key or RATE_KEY_BY_KIND[entry.kind]]
end

local function copy_rates(rates)
    local copy = {}
    for i = 1, #RATE_KEYS do
        local key = RATE_KEYS[i]
        copy[key] = rates[key]
    end
    return copy
end

local function rates_equal(a, b)
    if not (a and b) then return false end
    for i = 1, #RATE_KEYS do
        local key = RATE_KEYS[i]
        if a[key] ~= b[key] then return false end
    end
    return true
end

local function recovery_at_rate(from_tick, to_tick, rate)
    local elapsed = to_tick - from_tick
    if elapsed <= 0 or rate == 1 then return 0 end
    if rate == 0 then return elapsed end

    local aged = floor(to_tick / rate) - floor(from_tick / rate)
    return elapsed - aged
end

--- Preserve the rates that applied to each category during an elapsed interval.
-- Runtime setting changes are recorded as tick/rate-snapshot boundaries.
function executor.reset_rate_history(tick)
    storage.preservation_rate_history = {
        { tick = tick, rates = copy_rates(config.rates) },
    }
    storage.freeze_rate_history = nil
end

function executor.record_rate_change(tick, old_rates, new_rates)
    local history = storage.preservation_rate_history
    if not history or #history == 0 then
        history = {
            { tick = 0, rates = copy_rates(old_rates or config.rates) },
        }
        storage.preservation_rate_history = history
    end

    -- Discard transitions older than every entry's last visit. Keep the rate
    -- snapshot that was active at the oldest outstanding visit as the baseline.
    local earliest = tick
    for _, entry in pairs(storage.queue or {}) do
        if entry.last and entry.last < earliest then
            earliest = entry.last
        end
    end

    local keep = 1
    for i = 2, #history do
        if history[i].tick <= earliest then
            keep = i
        else
            break
        end
    end

    if keep > 1 then
        local trimmed = {}
        for i = keep, #history do
            trimmed[#trimmed + 1] = history[i]
        end
        history = trimmed
        storage.preservation_rate_history = history
    end

    local last = history[#history]
    if last.tick == tick then
        last.rates = copy_rates(new_rates)
    else
        history[#history + 1] = {
            tick = tick,
            rates = copy_rates(new_rates),
        }
    end
end

function executor.ensure_rate_history(tick)
    local history = storage.preservation_rate_history
    if not history or #history == 0 then
        executor.reset_rate_history(tick)
    elseif not rates_equal(history[#history].rates, config.rates) then
        executor.record_rate_change(tick, history[#history].rates, config.rates)
    end
end

--- Ticks of spoilage to undo, given how long since this entry's last visit.
-- Rate changes split the interval so a new setting is never applied
-- retrospectively. Each entry uses its own category's rate.
local function recovery_for(entry, elapsed, tick)
    if entry.cold_state then return cold.recovery(entry, elapsed) end
    local from_tick = tick - elapsed
    -- The new thermal tiers have immutable rates, so their visits need not
    -- consult the legacy settings history at all.
    if entry.fixed_rate then
        return recovery_at_rate(from_tick, tick, entry.fixed_rate)
    end
    local key = entry.rate_key or RATE_KEY_BY_KIND[entry.kind]
    local history = storage.preservation_rate_history
    if not history or #history == 0 then
        return recovery_at_rate(from_tick, tick, config.rates[key])
    end

    local rate = history[1].rates[key]
    local cursor = from_tick
    local recover = 0

    for i = 2, #history do
        local change = history[i]
        if change.tick <= cursor then
            rate = change.rates[key]
        elseif change.tick < tick then
            recover = recover + recovery_at_rate(cursor, change.tick, rate)
            cursor = change.tick
            rate = change.rates[key]
        else
            break
        end
    end

    return recover + recovery_at_rate(cursor, tick, rate)
end

---- Space Age platform slots ----

local PRESERVATION_BAYS = {
    ["preservation-platform-warehouse"] = true,
    ["preservation-platform-unloading-bay"] = true,
}

--- How many slots a cargo bay adds to its hub, adjusted for its own quality.
-- Cached per prototype and quality; neither can change without a reload.
local function bay_capacity(bay)
    local quality = bay.quality
    local name = quality and quality.name or "normal"
    local by_quality = bay_bonus[bay.name]
    if not by_quality then
        by_quality = {}
        bay_bonus[bay.name] = by_quality
    end
    local bonus = by_quality[name]
    if bonus == nil then
        bonus = bay.prototype.get_inventory_size_bonus(name) or 0
        by_quality[name] = bonus
    end
    return bonus
end

--- Allocate deterministic hub inventory ranges to connected cargo bays.
--
-- Factorio exposes one shared hub inventory, not separate bay inventories or
-- per-slot bay ownership. The mod therefore defines an allocation policy:
-- connected bays are ordered by unit_number (creation order), then each bay's
-- quality-adjusted capacity receives a contiguous block after the hub's native
-- inventory. Ordinary bays advance the cursor but are not preserved; freezing
-- bays contribute ranges to the walk. This keeps their ranges separate when
-- ordinary bays sit between them.
--
-- @return array ranges, number of slots to walk, string bay-layout signature
local function platform_ranges(hub, inventory_size, connected_bays)
    local quality = hub.quality
    local base_size = hub.prototype.get_inventory_size(
        defines.inventory.hub_main, quality and quality.name or "normal")
    if not base_size then return {}, 0, "" end

    local ranges = {}
    local work = 0
    local cursor = base_size + 1
    local signature = {}
    local bays = connected_bays or hub.get_cargo_bays()
    if not connected_bays then
        table.sort(bays, function(a, b) return a.unit_number < b.unit_number end)
    end

    for _, bay in ipairs(bays) do
        if bay.valid and bay.cargo_bay_connection_owner == hub then
            local bay_quality = bay.quality
            local quality_name = bay_quality and bay_quality.name or "normal"
            local capacity = bay_capacity(bay)

            signature[#signature + 1] = table.concat({
                bay.unit_number, bay.name, quality_name, capacity,
            }, ":")

            if capacity > 0 then
                local from = cursor
                local to = cursor + capacity - 1
                if inventory_size and from <= inventory_size then
                    if to > inventory_size then to = inventory_size end
                    if PRESERVATION_BAYS[bay.name] then
                        ranges[#ranges + 1] = { from = from, to = to }
                        work = work + to - from + 1
                    end
                end
                cursor = cursor + capacity
            end
        end
    end

    return ranges, work, table.concat(signature, "|")
end

--- Estimate the platform entry's initial scheduler workload and layout.
function executor.platform_work(hub, connected_bays)
    local inv = hub.get_inventory(defines.inventory.hub_main)
    if not inv then return 1, "" end
    local _, work, signature = platform_ranges(hub, #inv, connected_bays)
    return work > 0 and work or 1, signature
end

--- Find what an entry preserves, and how much of it.
-- @return LuaInventory|nil, number|nil The inventory and its stack cap/ranges,
--   or nil if this entry has nothing to do right now
local function contents_of(entry)
    local kind = entry.kind

    if kind == "platform" then
        local bays = entry.bays
        local hub = entry.entity
        if not (hub and hub.valid) then
            local surface = game.surfaces[entry.surface]
            hub = surface and surface.platform and surface.platform.hub
            entry.entity = hub
            -- A replaced hub is a new entity: its predecessor's slot handles
            -- can never be valid again.
            executor.forget(entry.key)
        end
        if not hub then return nil end

        for i = #bays, 1, -1 do
            if not (bays[i] and bays[i].valid
                and bays[i].cargo_bay_connection_owner == hub) then
                bays[i] = bays[#bays]
                bays[#bays] = nil
            end
        end
        if #bays == 0 then return nil end

        local inv = inv_for(entry.key, hub, defines.inventory.hub_main)
        local ranges = platform_ranges(hub, #inv, entry.connected_bays)
        if #ranges == 0 then return nil end
        return inv, ranges
    end

    if kind == "warehouse" and not entry.cold_state
        and entry.proxy.energy <= config.WAREHOUSE_ENERGY then
        return nil  -- unpowered: its contents spoil normally
    end

    return inv_for(entry.key, entry.entity, entry.inventory)
end

--- Is this entry still real? Cleans up after itself if not.
local function alive(entry)
    if entry.kind == "platform" then
        local hub = entry.entity
        if not (hub and hub.valid) then
            local surface = game.surfaces[entry.surface]
            hub = surface and surface.platform and surface.platform.hub
            entry.entity = hub
            executor.forget(entry.key)
        end
        if hub and hub.valid then
            local bays = entry.bays or {}
            entry.bays = bays
            for i = #bays, 1, -1 do
                local bay = bays[i]
                if not (bay and bay.valid
                    and bay.cargo_bay_connection_owner == hub) then
                    bays[i] = bays[#bays]
                    bays[#bays] = nil
                end
            end
            if #bays > 0 then return true end
        end
    else
        local entity = entry.entity
        if entity and entity.valid then
            if entry.kind ~= "warehouse" then return true end
            local proxy = entry.proxy
            if proxy and proxy.valid then return true end
        elseif entry.proxy and entry.proxy.valid then
            entry.proxy.destroy()
        end
    end
    executor.forget(entry.key)
    scheduler.queue_remove(entry.key)
    return false
end

--- Preserve one entry's contents. Returns the slots the visit actually cost.
local function process(entry, tick)
    if not alive(entry) then return 0 end

    local inv, cap = contents_of(entry)
    if not inv then
        -- Nothing to preserve: an unpowered warehouse, a platform without a
        -- hub. Do not bank the elapsed time - a warehouse that lost power must
        -- not retroactively freeze everything when it comes back. `work` keeps
        -- the full-walk figure: it is what a visit *might* cost, and shrinking
        -- it would let a base-wide power cut collapse the whole budget.
        entry.last = tick
        if entry.primed then
            -- Steady state: forget what it held, so nothing stale keeps a
            -- long-dead warehouse looking urgent.
            entry.deadline, entry.count = nil, nil
            scheduler.schedule(entry, tick)
        else
            -- Never read since (re)creation: this is a transient, not a
            -- verdict. A rebuilt or freshly built proxy may still be
            -- charging, and a rebuild-seeded deadline may be genuinely
            -- urgent - "cannot preserve right now" must not become "no
            -- hurry to look again". Keep the knowledge and retry fast
            -- until the first real read settles the entry's state.
            scheduler.schedule_at(entry, tick, config.PERIOD_MIN)
        end
        return 1
    end

    -- Large factory optimisation. Asking the game how many items a container
    -- holds is one question; reading five hundred slots is five hundred. If
    -- the answer has not moved, the previous reading still stands and the walk
    -- can wait. `last` is left alone, so whichever visit does walk recovers
    -- the whole skipped interval at once.
    --
    -- What is lost meanwhile is display: an untouched spoil_tick means the
    -- freshness bar really does drain until the next walk snaps it back. So
    -- skipping is bounded by that drift rather than by time - at most
    -- 1/SKIP_DRIFT of what the contents had left when they were last read.
    -- Long-lived goods coast for thousands of ticks; something with a minute
    -- to live is barely deferred at all, and anything near spoiling is not
    -- deferred, which is what keeps the freezer's promise intact.
    --
    -- This optional optimisation uses total item count as its cheap change
    -- signal. A count-neutral replacement can therefore wait until the next
    -- full walk; it is off by default.
    if config.skip_unchanged and entry.count and entry.deadline then
        local drift = tick - entry.last
        if drift * SKIP_DRIFT < entry.deadline - entry.last
            and inv.get_item_count() == entry.count then
            scheduler.schedule(entry, tick)
            return 1
        end
    end

    local slot_state
    if entry.kind == "container" or entry.kind == "warehouse"
        or entry.kind == "platform" then
        slot_state = entry.slot_state
        if not slot_state then
            slot_state = {}
            entry.slot_state = slot_state
            entry.slot_state_ready = false
        end
    end

    local elapsed = tick - entry.last
    if elapsed > 0 then entry.last = tick end

    local rate = rate_for(entry)
    local recover = elapsed > 0 and recovery_for(entry, elapsed, tick) or 0
    if recover <= 0 and rate == 1
        and not (slot_state and not entry.slot_state_ready) then
        entry.deadline = nil
        scheduler.schedule(entry, tick)
        return 0
    end

    local scanned, deadline
    if entry.kind == "platform" then
        scanned = 0
        for _, range in ipairs(cap) do
            local cost, range_deadline = walk(
                inv, stacks_for(entry.key), range.from, range.to,
                recover, tick, nil, slot_state, entry.slot_state_ready)
            scanned = scanned + cost
            if range_deadline and (not deadline or range_deadline < deadline) then
                deadline = range_deadline
            end
        end
        if scanned < 1 then scanned = 1 end
    else
        local to = entry.to or #inv
        scanned, deadline = walk(inv, stacks_for(entry.key),
                                 entry.from or 1, to,
                                 recover, tick, cap,
                                 slot_state, entry.slot_state_ready)
    end
    if slot_state then entry.slot_state_ready = true end
    scheduler.set_work(entry, scanned)
    entry.deadline = deadline
    entry.primed = true
    entry.seen = nil  -- retired flag; clear it out of older saves
    if config.skip_unchanged then entry.count = inv.get_item_count() end

    scheduler.schedule(entry, tick)
    return scanned
end

--- Preserve an inserter's held stack. One slot, no inventory to resolve.
-- The held stack's spoil tick doubles as the entry's deadline, so a blocked
-- hand holding something short-lived is revisited before it can die there.
local function process_inserter(entry, tick)
    if not alive(entry) then return 0 end

    local elapsed = tick - entry.last
    if elapsed > 0 then entry.last = tick end

    local held = entry.entity.held_stack
    local spoils_at
    local unchanged = false

    if held and held.valid_for_read then
        local spoil_tick = held.spoil_tick
        if spoil_tick > 0 then
            spoils_at = spoil_tick
            local previous = entry.stack_state
            unchanged = entry.stack_state_ready and previous
                and previous.name == held.name
                and previous.count == held.count
                and previous.spoil_tick == spoils_at
        end
    end

    local rate = rate_for(entry)
    local recover = elapsed > 0 and recovery_for(entry, elapsed, tick) or 0
    if recover > 0 and unchanged then
        entry.deadline = preserve_stack(held, recover, tick)
    elseif spoils_at and rate ~= 1 then
        -- A newly arrived or changed stack gets no recovery for the interval
        -- before it was observed, but its real deadline still drives the queue.
        entry.deadline = spoils_at
    else
        entry.deadline = nil
    end

    if spoils_at then
        local state = entry.stack_state
        if not state then
            state = {}
            entry.stack_state = state
        end
        state.name = held.name
        state.count = held.count
        state.spoil_tick = held.spoil_tick
    else
        entry.stack_state = nil
    end
    entry.stack_state_ready = true

    scheduler.schedule(entry, tick)
    return 1
end

--- Preserve only items observed in the same local loader lane and position.
-- Moving items can pass between visits; never credit a new arrival for the
-- whole elapsed interval. Loader line handles are ephemeral and are not
-- stored in the scheduler. No connected transport belt is walked.
local function process_loader(entry, tick)
    if not alive(entry) then return 0 end

    local entity = entry.entity
    local elapsed = tick - entry.last
    entry.last = tick
    local recover = elapsed > 0 and recovery_for(entry, elapsed, tick) or 0
    if entry.loader_direction ~= entity.direction
        or entry.loader_type ~= entity.loader_type then
        entry.line_state = nil
        entry.loader_direction, entry.loader_type = entity.direction, entity.loader_type
    end
    local lanes = entry.line_state or {}
    entry.line_state = lanes
    local work, deadline = 0, nil
    for lane = 1, entity.get_max_transport_line_index() do
        local line = entity.get_transport_line(lane)
        local previous = lanes[lane] or {}
        lanes[lane] = previous
        local count = #line
        work = work + 1 + count
        for index = 1, count do
            local stack = line[index]
            local spoils_at = stack.valid_for_read and stack.spoil_tick or 0
            if spoils_at > 0 then
                local position = line.get_item_position(index)
                local quality = stack.quality.name
                local state = previous[index]
                if recover > 0 and state
                    and state.position == position and state.name == stack.name
                    and state.count == stack.count and state.quality == quality
                    and state.spoil_tick == spoils_at then
                    preserve_stack(stack, recover, tick)
                    spoils_at = stack.spoil_tick
                end
                state = state or {}
                state.position, state.name, state.count = position, stack.name, stack.count
                state.quality, state.spoil_tick = quality, spoils_at
                previous[index] = state
                if not deadline or spoils_at < deadline then deadline = spoils_at end
            else
                previous[index] = false
            end
        end
        for index = count + 1, #previous do previous[index] = nil end
    end

    entry.deadline = deadline
    scheduler.set_work(entry, work)
    scheduler.schedule(entry, tick)
    return work
end

--- Sample every tracked warehouse's energy buffer. A transition resets every
-- chunk's elapsed-time baseline, so a power cut and restoration between normal
-- inventory visits cannot be mistaken for continuous powered operation.
function executor.check_warehouse_power(tick)
    local index = storage.warehouse_index
    if not index then return end

    for uid, key in pairs(index) do
        local entry = scheduler.entry_for(key)
        local proxy = entry and entry.proxy

        if not (proxy and proxy.valid) then
            index[uid] = nil
        elseif entry.cold_state then
            local state = entry.cold_state
            -- On a freezing planet the native proxy must still be heated.
            local frozen = space_age and proxy.frozen or false
            cold.sample(state, proxy.energy, tick, frozen)
            local degrees = math.floor(state.level * 100)
            if (degrees ~= state.displayed or frozen ~= state.frozen) and entry.entity.valid then
                state.displayed, state.frozen = degrees, frozen
                entry.entity.custom_status = {
                    diode = degrees == 100 and defines.entity_status_diode.green
                        or defines.entity_status_diode.yellow,
                    label = frozen and {"cold-chain.heating-required"}
                        or {"cold-chain.temperature", -degrees},
                }
            end
        else
            local powered = proxy.energy > config.WAREHOUSE_ENERGY
            if entry.powered == nil then
                entry.powered = powered
            elseif entry.powered ~= powered then
                entry.powered = powered
                local keys = scheduler.chunk_keys(uid)
                for i = 1, #keys do
                    local chunk = scheduler.entry_for(keys[i])
                    if chunk then
                        chunk.last = tick
                        chunk.deadline = nil
                        chunk.count = nil
                        scheduler.expedite(chunk, tick)
                    end
                end
            end
        end
    end
end

---- Probes ----
--
-- One cheap question per tracked entity: has anything new arrived since the
-- last look? A count that went UP means something was inserted by an
-- inserter, robot or script - the paths no event covers - so the entity's
-- walk entries are pulled forward to learn the newcomer's deadline within
-- the reaction window instead of a full heartbeat. The inventory walk also
-- compares per-slot signatures, so detectable count-neutral replacements
-- are caught when the slot is next visited. Probes are the fast path, not the
-- correctness mechanism.
--
-- Probes are deliberately NOT queue entries. A trip through the due-order
-- heap costs ~25us of machinery - pop, dispatch, billing, reschedule -
-- before any work happens: fine print under a 50-slot walk, a 3x markup on
-- a single cheap question. Every probe shares one fixed period and unit
-- cost, so they live in a flat ring instead: a cursor walks the array at
-- size/window probes per tick with no heap traffic at all. Their budget
-- share is still charged - global_period subtracts it - and the window
-- widens automatically past a quarter of the budget (scheduler.probe_window).
--
-- probe = { entity, inventory, uid }   an ordinary container
--       | { surface }                  a platform hub
-- plus `baseline`, the count at the last look, refreshed whether or not it
-- fired, so steady feeding cannot re-trigger it forever.

--- Register a probe watching an entity or a platform surface. Idempotent.
function executor.probe_add(probe)
    local probes, index = storage.probes, storage.probe_index
    if not probes then return end  -- save predates the ring; rebuild syncs it
    local key = probe.uid or probe.surface
    if index[key] then return end
    probes[#probes + 1] = probe
    index[key] = #probes
end

--- Drop the probe watching this unit_number or surface name, if any.
function executor.probe_remove(key)
    inv_handles[key] = nil
    local probes, index = storage.probes, storage.probe_index
    if not probes then return end
    local position = index[key]
    if not position then return end

    index[key] = nil
    local last = #probes
    if position ~= last then
        probes[position] = probes[last]
        index[probes[position].uid or probes[position].surface] = position
    end
    probes[last] = nil
    if storage.probe_cursor and storage.probe_cursor > #probes then
        storage.probe_cursor = 1
    end
end

--- Follow a surface rename for the probe watching it, if any.
function executor.probe_rename_surface(old_name, new_name)
    local index = storage.probe_index
    if not index then return end
    if not index[old_name] then return end
    if index[new_name] then
        -- Same policy as the queue merge: the renamed probe's baseline is
        -- the current one, so the stale holder of the name goes.
        executor.probe_remove(new_name)
    end
    -- Re-read the position: the removal above may have swapped the ring.
    local position = index[old_name]
    index[old_name] = nil
    index[new_name] = position
    storage.probes[position].surface = new_name
end

--- Ask one probe its question. Returns false when its target is gone.
local function check_probe(probe, tick)
    local count

    if probe.surface then
        -- The platform hub: plates and ore churn through it constantly, so a
        -- raw count would fire every window. One get_contents call instead,
        -- summing only names that can spoil.
        local target = scheduler.entry_for(scheduler.platform_key(probe.surface))
        if not target then return false end
        local inv = contents_of(target)
        if inv then
            count = 0
            local contents = inv.get_contents()
            for i = 1, #contents do
                local item = contents[i]
                local name = item.name
                local can_spoil = spoilable[name]
                if can_spoil == nil then
                    can_spoil = prototypes.item[name].get_spoil_ticks() > 0
                    spoilable[name] = can_spoil
                end
                if can_spoil then count = count + item.count end
            end
        end
        if count and probe.baseline and count > probe.baseline then
            target.count = nil
            scheduler.expedite(target, tick)
        end
    else
        local entity = probe.entity
        if not (entity and entity.valid) then return false end
        count = inv_for(probe.uid, entity, probe.inventory).get_item_count()
        if probe.baseline and count > probe.baseline then
            -- Every chunk, staggered a tick apart: the newcomer could sit in
            -- any slot, and the merge that absorbed it could have shifted any
            -- stack's spoil time. Chunks already due sooner are left alone.
            local keys = scheduler.chunk_keys(probe.uid)
            for i = 1, #keys do
                local chunk = scheduler.entry_for(keys[i])
                if chunk then
                    chunk.count = nil
                    scheduler.expedite(chunk, tick + i - 1)
                end
            end
        end
    end

    probe.baseline = count
    return true
end

--- Advance the probe ring: size/window questions per tick, fractional pace
-- carried in probe_acc, dead targets swapped out as the cursor meets them.
function executor.run_probes(tick)
    local probes = storage.probes
    if not probes or #probes == 0 then return end

    local due = (storage.probe_acc or 0) + #probes / scheduler.probe_window()
    local cursor = storage.probe_cursor or 1
    while due >= 1 do
        due = due - 1
        if cursor > #probes then cursor = 1 end
        local probe = probes[cursor]
        if check_probe(probe, tick) then
            cursor = cursor + 1
        else
            -- The swap put an unvisited probe at `cursor`; do not advance.
            executor.probe_remove(probe.uid or probe.surface)
        end
        if #probes == 0 then break end
    end
    storage.probe_acc = due
    storage.probe_cursor = cursor
end

--- Visit one due entry, whatever its kind. The scheduler's tick callback.
function executor.process_entry(entry, tick)
    local kind = entry.kind
    if kind == "inserter" then
        return process_inserter(entry, tick)
    elseif kind == "loader" then
        return process_loader(entry, tick)
    elseif kind == "probe" then
        -- Probes briefly lived in the queue during development; sweep any
        -- stragglers out of saves from that window.
        scheduler.queue_remove(entry.key)
        return 1
    end
    return process(entry, tick)
end

return executor
