local names = {"aai-loader", "aai-cold-chain-mk1-loader", "aai-cold-chain-mk2-loader", "aai-cold-chain-mk3-loader"}
local mode = settings.startup["aai-loaders-mode"].value
local part = "pccl-loader-test-spoilable"

local function research(force, ordinary)
    for _, technology in pairs(force.technologies) do
        for _, effect in pairs(technology.prototype.effects or {}) do
            if effect.type == "unlock-recipe" and effect.recipe == ordinary then
                technology.researched = true
                return
            end
        end
    end
    assert(force.recipes[ordinary].enabled, "no ordinary recipe research")
end

local function check_research()
    local a = game.create_force("aai-equipment-first")
    local b = game.create_force("aai-thermal-first")
    local function unlock(force,tier)
        force.technologies["cold-chain-refrigeration-mk"..tier].researched = true
    end
    -- Fast loader has a gated ordinary recipe in the base game.
    local ordinary, mk1 = "aai-fast-loader", "aai-fast-cold-chain-mk1-loader"
    assert(not a.recipes[mk1].enabled and not b.recipes[mk1].enabled)
    research(a,ordinary)
    assert(a.recipes[ordinary].enabled and not a.recipes[mk1].enabled)
    unlock(a,1)
    assert(a.recipes[mk1].enabled and not b.recipes[mk1].enabled)
    unlock(b,1)
    assert(b.recipes[mk1].enabled == b.recipes[ordinary].enabled)
    research(b,ordinary)
    assert(b.recipes[mk1].enabled)
    unlock(a,3)
    assert(not a.recipes["aai-fast-cold-chain-mk3-loader"].enabled)
    unlock(a,2)
    assert(a.recipes["aai-fast-cold-chain-mk3-loader"].enabled)
    a.reset_technology_effects()
    assert(a.recipes["aai-fast-cold-chain-mk3-loader"].enabled)
    log("AAI-TEST PASS: research orders, cumulative tiers, and reset")
end

local function pipes(test)
    if not prototypes.entity[test.loader.name.."-pipe"] then return {} end
    return test.loader.surface.find_entities_filtered{
        name=test.loader.name.."-pipe", position=test.loader.position, radius=1.5}
end

local function snapshot(entity)
    local line = entity.get_transport_line(1)
    assert(#line > 0, "expected backed-up lane")
    local stack = line[1]
    assert(stack.name == part)
    return {count=#line, position=line.get_item_position(1), spoil_tick=stack.spoil_tick}
end

local function report(tick)
    local transferred
    for i, test in ipairs(storage.tests) do
        local companion = pipes(test)
        assert(#companion == (mode == "lubricated" and 1 or 0), "wrong AAI companion count")
        local count = test.loader.get_transport_line(1).get_item_count() + test.loader.get_transport_line(2).get_item_count()
        local belt_count = test.belt.get_transport_line(1).get_item_count() + test.belt.get_transport_line(2).get_item_count()
        local chest_count = test.chest.get_item_count(part)
        if tick == 60 and mode == "lubricated" then
            assert(count + belt_count == 0 and chest_count == 100, "loader moved without lubricant")
            local fluid = companion[1].get_fluid_filter(1)
            test.fluid = fluid and fluid.name or "lubricant"
            test.fill = companion[1].insert_fluid{name=test.fluid,amount=10}
            assert(test.fill > 0)
        elseif tick == 180 then
            assert(chest_count < 100, "loader did not transfer")
            if mode == "lubricated" then
                assert(companion[1].get_fluid_count(test.fluid) < test.fill, "loader did not consume lubricant")
            end
            transferred = transferred or chest_count
            assert(chest_count == transferred, "variant throughput differs")
            test.first, test.belt_first = snapshot(test.loader), snapshot(test.belt)
        elseif tick == 780 then
            local last, belt_last = snapshot(test.loader), snapshot(test.belt)
            assert(last.count == test.first.count and last.position == test.first.position, "loader not stationary")
            assert(belt_last.spoil_tick == test.belt_first.spoil_tick, "ordinary belt preserved")
            local gained = last.spoil_tick - test.first.spoil_tick
            local expected = i == 1 and 0 or 600 * (1 - 1 / ({5,10,20})[i-1])
            log("AAI-TEST preservation "..test.loader.name.." gained="..gained.." expected="..expected)
            -- Sampling phases differ by up to a scheduler period. Check
            -- positive recovery and distinguish ordinary loader behaviour.
            if i == 1 then assert(gained == 0)
            else assert(gained >= expected-150 and gained <= expected+150, "wrong stationary recovery") end
        end
    end
    if tick == 780 then
        log("AAI-TEST PASS: throughput, stationary preservation, and ordinary belt isolation")
    end
end

script.on_init(function()
    if mode == "graphics-only" then
        for _,name in ipairs(names) do
            if name ~= "aai-loader" then assert(not prototypes.entity[name]) end
        end
        log("AAI-TEST PASS: graphics-only mode")
        return
    end
    check_research()
    local surface=game.surfaces[1]
    surface.request_to_generate_chunks({0,0},1)
    surface.force_generate_chunk_requests()
    local tiles={}
    for x=-2,7 do for y=-2,16 do tiles[#tiles+1]={name="landfill",position={x,y}} end end
    surface.set_tiles(tiles,true)
    storage.tests={}
    for i,name in ipairs(names) do
        local y=i*3+0.5
        local chest=assert(surface.create_entity{name="steel-chest",position={0.5,y},force="player"})
        chest.insert{name=part,count=100,spoil_percent=0.5}
        local belt=assert(surface.create_entity{name="transport-belt",position={2.5,y},direction=defines.direction.east,force="player"})
        local loader=assert(surface.create_entity{name=name,position={1.5,y},direction=defines.direction.east,type="output",force="player",raise_built=true})
        storage.tests[i]={chest=chest,belt=belt,loader=loader}
    end
end)

script.on_event(defines.events.on_tick,function(e)
    if mode ~= "graphics-only" and (e.tick==60 or e.tick==180 or e.tick==780) then report(e.tick) end
end)
