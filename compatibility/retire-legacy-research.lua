-- Old research IDs and effects must survive upgrades. Keep their recipes
-- intact for forces that already researched them, but do not offer a
-- second competing progression to new players.
local technologies = data.raw.technology
local recipes = data.raw.recipe

for _, name in ipairs({
    "refrigerater", "logistic-refrigerater", "preservation-warehouse-tech",
    "preservation-wagon", "preservation-fast-inserter",
    "preservation-long-inserter-tech", "preservation-bulk-inserter-tech",
    "preservation-platform-warehouse",
}) do
    local technology = technologies[name]
    if technology then
        technology.hidden = true
        technology.enabled = false
    end
end

-- Platform bays have no Mk replacement: they keep their existing item and
-- entity IDs. The old research and recipes use a legacy warehouse input.
-- Give the visible research new recipe IDs with the new freezer input, so
-- existing researched recipes (and assembler/blueprint recipe IDs) stay
-- exactly as they were and new forces need no hidden technology.
local old = technologies["preservation-platform-warehouse"]
if old then
    local technology = table.deepcopy(old)
    technology.name = "cold-chain-platform-freezing"
    technology.localised_name = {"technology-name.preservation-platform-warehouse"}
    technology.hidden = false
    technology.enabled = true
    technology.prerequisites = {"cold-chain-freezing", "space-platform"}
    technology.effects = {}

    local freezer = data.raw.container["freezing-py-warehouse-basic"]
        and "freezing-py-warehouse-basic" or "freezing-warehouse"
    for _, effect in ipairs(old.effects) do
        local original = effect.recipe
        local recipe = table.deepcopy(recipes[original])
        recipe.name = original == "preservation-platform-warehouse"
            and "cold-chain-freezing-cargo-bay" or "cold-chain-freezing-unloading-bay"
        recipe.localised_name = {"recipe-name." .. original}
        for _, ingredient in ipairs(recipe.ingredients) do
            if ingredient.name == "preservation-warehouse" then
                ingredient.name = freezer
            end
        end
        if original == "preservation-platform-unloading-bay" then
            technology.prerequisites[#technology.prerequisites + 1] = "landing-pad-unloading-bay"
        end
        data:extend({recipe})
        technology.effects[#technology.effects + 1] = {type = "unlock-recipe", recipe = recipe.name}
    end
    data:extend({technology})
end
