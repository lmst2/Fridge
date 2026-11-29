-- Shared native research scenario, run in all five CI configurations.
local thermal = require("script.thermal")
local research_test = {}

local function check_matrix(force)
    local ready = true
    for tier = 1, thermal.active_tiers do
        local tech = force.technologies[thermal.tiers[tier].id]
        local unit = force.recipes[thermal.unit_name(tier)]
        assert(tech and tech.enabled and unit and not unit.hidden,
            "Passive thermal research or unit is unavailable")
        ready = ready and tech.researched and unit.enabled
        for _, equipment in ipairs(thermal.equipment) do
            local recipe = force.recipes[thermal.variant_name(equipment, tier)]
            if recipe then
                local ordinary = assert(force.recipes[equipment.ordinary])
                assert(recipe.enabled == (ready and ordinary.enabled),
                    force.name .. ": wrong conditional unlock for " .. recipe.name)
                assert(not recipe.hidden, "Generated passive recipe is hidden")
            elseif prototypes.entity[thermal.variant_name(equipment, tier)] then
                error("Variant entity has no force recipe")
            end
        end
    end
    local tech = assert(force.technologies["cold-chain-freezing"])
    assert(tech.enabled)
    local freezer = force.recipes["freezing-py-warehouse-basic"] or force.recipes["freezing-warehouse"]
    local mk3 = force.recipes["refrigerated-py-warehouse-basic-mk3"] or force.recipes["refrigerated-steel-chest-mk3"]
    assert(freezer and not freezer.hidden)
    assert(freezer.enabled == (ready and tech.researched and mk3.enabled),
        "Powered freezer bypassed its technology or equipment gate")
end

local function set_tech(force, name, researched)
    local technology = assert(force.technologies[name], "Missing technology: " .. name)
    technology.researched = researched
    check_matrix(force)
end

function research_test.run()
    local a = game.create_force("cold-chain-research-equipment-first")
    local b = game.create_force("cold-chain-research-thermal-first")
    local mk1, mk2, mk3 = thermal.tiers[1].id, thermal.tiers[2].id, thermal.tiers[3].id
    local fast = "fast-inserter"
    local names = {}
    for tier = 1, 3 do
        names[tier] = "refrigerated-fast-inserter-mk" .. tier
    end

    -- Retired technology is hidden at the prototype level and disabled on
    -- a fresh force. Its original recipes must not be automatically granted.
    local hidden = prototypes.get_technology_filtered{{filter = "hidden"}}
    for _, name in ipairs{
        "refrigerater", "logistic-refrigerater", "preservation-warehouse-tech",
        "preservation-wagon", "preservation-fast-inserter",
        "preservation-long-inserter-tech", "preservation-bulk-inserter-tech",
        "preservation-platform-warehouse",
    } do
        local technology = a.technologies[name]
        if technology then
            assert(hidden[name] and not technology.enabled and not technology.researched,
                "Retired technology is visible or enabled: " .. name)
            for _, effect in pairs(technology.prototype.effects) do
                if effect.type == "unlock-recipe" then
                    assert(not a.recipes[effect.recipe].enabled, "Legacy recipe leaked: " .. effect.recipe)
                end
            end
        end
    end
    check_matrix(a)
    check_matrix(b)
    assert(not a.recipes[fast].enabled and not b.recipes[fast].enabled,
        "Fresh test forces already have fast inserters")

    -- Both research orders use real engine research events, not a call to
    -- the synchronizer. Scripted research permits out-of-order prerequisites.
    set_tech(a, fast, true)
    assert(a.recipes[fast].enabled and not a.recipes[names[1]].enabled)
    assert(not b.recipes[fast].enabled)
    set_tech(a, mk1, true)
    assert(a.recipes[names[1]].enabled and not a.recipes[names[2]].enabled)
    assert(not b.recipes[names[1]].enabled, "Research leaked to another force")

    set_tech(b, mk1, true)
    assert(not b.recipes[names[1]].enabled)
    set_tech(b, fast, true)
    assert(b.recipes[names[1]].enabled, "Thermal-first order did not unlock")

    -- Higher research alone must not bypass the missing preceding tier.
    set_tech(a, "cold-chain-freezing", true)
    set_tech(a, mk3, true)
    assert(not a.recipes[names[3]].enabled)
    set_tech(a, mk2, true)
    assert(a.recipes[names[2]].enabled and a.recipes[names[3]].enabled)

    a.reset_technology_effects()
    check_matrix(a)
    assert(a.recipes[names[3]].enabled, "Technology effects reset lost conditional access")
    set_tech(a, fast, false)
    for _, name in ipairs(names) do assert(not a.recipes[name].enabled) end
    set_tech(a, fast, true)
    set_tech(a, mk1, false)
    for _, name in ipairs(names) do assert(not a.recipes[name].enabled) end
    set_tech(a, mk1, true)
    check_matrix(b)

    -- Check the late ordinary recipe gate independently of technology names.
    -- Reconstruct the actual producers from the final loaded tech effects.
    local ordinary_names = {}
    for _, equipment in ipairs(thermal.equipment) do
        if a.recipes[thermal.variant_name(equipment, 1)] then
            ordinary_names[equipment.ordinary] = true
        end
    end
    local producers = {}
    for _, technology in pairs(a.technologies) do
        for _, effect in pairs(technology.prototype.effects or {}) do
            if effect.type == "unlock-recipe" and ordinary_names[effect.recipe] then
                producers[effect.recipe] = technology.name
            end
        end
    end
    -- Research each real equipment gate. All supported recipes have an
    -- ordinary recipe enabled by default or an actual unlock effect.
    for _, equipment in ipairs(thermal.equipment) do
        if a.recipes[thermal.variant_name(equipment, 1)] then
            if not a.recipes[equipment.ordinary].enabled then
                local producer = assert(producers[equipment.ordinary],
                    "No producer tech for " .. equipment.ordinary)
                set_tech(a, producer, true)
            end
            assert(a.recipes[thermal.variant_name(equipment, 1)].enabled,
                "Late ordinary unlock did not enable its Mk1: " .. equipment.ordinary)
        end
    end

    local freezer = a.recipes["freezing-py-warehouse-basic"] or a.recipes["freezing-warehouse"]
    assert(freezer.enabled, "Freezing research and ordinary equipment should enable freezer")
    set_tech(a, "cold-chain-freezing", false)
    assert(not freezer.enabled)
    set_tech(a, "cold-chain-freezing", true)
    assert(freezer.enabled)

    if script.active_mods["space-age"] then
        local platform = assert(a.technologies["cold-chain-platform-freezing"])
        assert(platform.enabled and not hidden[platform.name])
        for _, recipe in ipairs{"cold-chain-freezing-cargo-bay", "cold-chain-freezing-unloading-bay"} do
            if a.recipes[recipe] then assert(not a.recipes[recipe].enabled) end
        end
        set_tech(a, platform.name, true)
        assert(a.recipes["cold-chain-freezing-cargo-bay"].enabled)
        if a.recipes["cold-chain-freezing-unloading-bay"] then
            assert(a.recipes["cold-chain-freezing-unloading-bay"].enabled)
        end
        assert(not a.recipes["preservation-platform-warehouse"].enabled)
        a.reset_technology_effects()
        assert(a.recipes["cold-chain-freezing-cargo-bay"].enabled)
        assert(not a.recipes["preservation-platform-warehouse"].enabled)
    end

    -- Repeat the ordinary-first order for the entire equipment matrix,
    -- not only fast inserters. This catches the late logistics/warehouse
    -- gates and verifies that higher tiers respect the cumulative chain.
    b.reset()
    for ordinary in pairs(ordinary_names) do
        if not b.recipes[ordinary].enabled then
            set_tech(b, assert(producers[ordinary]), true)
        end
    end
    check_matrix(b)
    for tier = 1, thermal.active_tiers do
        set_tech(b, thermal.tiers[tier].id, true)
        for _, equipment in ipairs(thermal.equipment) do
            if ordinary_names[equipment.ordinary] then
                assert(b.recipes[thermal.variant_name(equipment, tier)].enabled,
                    "Ordinary-first unlock failed: " .. equipment.ordinary)
            end
        end
    end

    -- Reset and merge are separate lifecycle events; assert the resulting
    -- force's actual recipe state rather than assuming merge semantics.
    b.reset()
    check_matrix(b)
    assert(not b.recipes[names[1]].enabled)
    game.merge_forces(a, b)
    check_matrix(b)
    b.reset()
    game.merge_forces(b, game.forces.neutral)
end

return research_test
