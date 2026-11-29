-- Grandfather only known historical recipe unlocks, not new thermal research.
-- Native technology effects retain all unchanged legacy recipes automatically.
-- A force's grant survives technology-effect resets, but not a force reset
-- or destruction. As in Factorio, a force merge retains destination research.
local legacy = {}

local grants = {
    ["preservation-long-inserter"] = {
        source = "preservation-fast-inserter", normal = "preservation-long-inserter-tech",
    },
    ["preservation-bulk-inserter"] = {
        source = "preservation-fast-inserter", normal = "preservation-bulk-inserter-tech",
    },
    ["preservation-platform-warehouse"] = {
        source = "space-platform", normal = "preservation-platform-warehouse",
    },
}

local function researched(force, name)
    local tech = force.technologies[name]
    return tech and tech.researched or false
end

-- A new save (or a 1.1.0 save) must not inherit grandfathered access merely
-- because it researched the fast inserter. The actual old mod version is
-- supplied by Factorio, including when several releases are skipped.
function legacy.migrate(event)
    if storage.legacy_recipe_access then return end
    storage.legacy_recipe_access = {}

    local change = event and event.mod_changes["pyColdChainLogistics"]
    local version = change and change.old_version
    if not version then return end
    local major, minor = version:match("^(%d+)%.(%d+)%.")
    major, minor = tonumber(major), tonumber(minor)
    if not (major and minor) then return end
    local before_split = major == 0 or (major == 1 and minor == 0)
    local before_platform_tech = major == 0 and minor < 3

    for _, force in pairs(game.forces) do
        for name, grant in pairs(grants) do
            local eligible = name == "preservation-platform-warehouse"
                and before_platform_tech or name ~= "preservation-platform-warehouse" and before_split
            if eligible and force.recipes[name] and force.technologies[grant.normal]
                and researched(force, grant.source) then
                local access = storage.legacy_recipe_access[force.index] or {}
                access[name] = true
                storage.legacy_recipe_access[force.index] = access
            end
        end
    end
end

function legacy.sync(force)
    local access = storage.legacy_recipe_access and storage.legacy_recipe_access[force.index]
    if not access then return end
    for name in pairs(access) do
        local grant = grants[name]
        local recipe = force.recipes[name]
        if recipe then
            local enabled = researched(force, grant.source) or researched(force, grant.normal)
            if recipe.enabled ~= enabled then recipe.enabled = enabled end
        end
    end
end

function legacy.forget(index)
    if storage.legacy_recipe_access then storage.legacy_recipe_access[index] = nil end
end

return legacy
