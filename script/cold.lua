-- Native electrical charge is the magnitude of cold, not literal heat.
-- One state per powered freezer, shared by all its inventory chunks.
local cold = {}

function cold.level(energy, capacity, frozen)
    if frozen or capacity <= 0 then return 0 end
    return math.max(0, math.min(1, energy / capacity))
end

function cold.new(capacity, energy, tick)
    return {
        capacity = capacity, level = cold.level(energy, capacity),
        total = 0, tick = tick,
    }
end

-- A sample is taken on the existing warehouse power pass, before visits.
-- Use the colder interval's LOWER preservation bound, so a rapid change
-- never credits time before it happened. Unknown/missed ticks get no credit.
function cold.sample(state, energy, tick, frozen)
    local level = cold.level(energy, state.capacity, frozen)
    if tick == state.tick + 1 then
        state.total = state.total + math.min(state.level, level)
    end
    state.level, state.tick = level, tick
end

-- Each chunk consumes only the integrated recovery since its own last walk.
-- Round cumulative recovery rather than rounding each interval independently.
function cold.recovery(entry, elapsed)
    local total = math.floor(entry.cold_state.total)
    local recover = math.max(0, math.min(elapsed, total - entry.cold_seen))
    entry.cold_seen = total
    return recover
end

return cold
