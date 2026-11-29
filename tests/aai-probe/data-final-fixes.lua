local mode = settings.startup["aai-loaders-mode"].value
local loaders = data.raw["loader-1x1"]
local count = 0
for name, loader in pairs(loaders) do
    if name:match("^aai%-.*loader$") and not name:match("%-cold%-chain%-mk%d%-loader$") then
        local ordinary = data.raw.item[name]
        if ordinary and ordinary.place_result == name and data.raw.recipe[name] and not data.raw.recipe[name].hidden then
            count = count + 1
            for tier=1,3 do
                local variant = (name:gsub("%-loader$", "-cold-chain-mk"..tier.."-loader"))
                if mode == "graphics-only" then
                    assert(not loaders[variant], "graphics-only variant leaked")
                else
                    local entity = assert(loaders[variant], variant)
                    local recipe = assert(data.raw.recipe[variant], variant)
                    assert(entity.speed == loader.speed, "wrong mechanical speed")
                    assert(entity.filter_count == loader.filter_count, "wrong filter count")
                    assert(entity.max_belt_stack_size == loader.max_belt_stack_size, "wrong stack size")
                    assert(data.raw.item[variant].place_result == variant)
                    assert(entity.minable.result == variant)
                    assert(not recipe.enabled and not recipe.hidden)
                    local previous = tier == 1 and name or (name:gsub("%-loader$", "-cold-chain-mk"..(tier-1).."-loader"))
                    assert(recipe.ingredients[1].name == previous)
                    assert(recipe.ingredients[2].name == "cold-chain-cooling-unit-mk"..tier)
                    assert(entity.next_upgrade == (tier < 3 and (name:gsub("%-loader$", "-cold-chain-mk"..(tier+1).."-loader")) or nil))
                    local pipe = data.raw["storage-tank"][name.."-pipe"]
                    local variant_pipe = data.raw["storage-tank"][variant.."-pipe"]
                    assert((pipe ~= nil) == (variant_pipe ~= nil), "wrong companion pipe")
                end
            end
        end
    end
    if mode == "graphics-only" then assert(not name:match("%-cold%-chain%-mk%d%-loader$")) end
end
if mode ~= "graphics-only" then
    assert(count >= 3, "ordinary loader tiers missing")
    if mods["space-age"] then assert(loaders["aai-turbo-cold-chain-mk3-loader"]) end
end
log("AAI-TEST PASS: prototype matrix mode="..mode.." ordinary="..count)
