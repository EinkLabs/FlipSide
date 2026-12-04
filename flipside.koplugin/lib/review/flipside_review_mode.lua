-- Only the explicit Practice/Due preference. Independent from the SRS DB,
-- collection recovery, global reader settings flushes and cloud sync.
local M = {}
-- Retain the last verified choice for the lifetime of this KOReader process.
-- nil means no known choice; false is an explicit Due selection.
local last_choice
local function openSettings()
    local dir = require("datastorage"):getSettingsDir() .. "/flipside"
    return require("luasettings"):open(dir .. "/review_mode.lua"), dir
end
local function logFailure(message, err)
    require("logger").warn("FlipSide review mode: " .. message, tostring(err))
end
function M.read(legacy, key)
    local ok, saved = pcall(function()
        local file = openSettings()
        return file:readSetting("practice")
    end)
    if not ok then logFailure("local preference unavailable", saved) end
    if type(last_choice) == "boolean" then
        -- Closing/reopening a card session must not accept a missing or stale
        -- preference (including LuaSettings' fallback to an older backup).
        if not ok or saved ~= last_choice then
            M.write(legacy, key, last_choice)
        end
        return last_choice
    end
    if ok and type(saved) == "boolean" then
        last_choice = saved
        return saved
    end
    -- Existing installations retain the value saved before this update.
    local previous = legacy:readSetting(key)
    if type(previous) == "boolean" then
        M.write(legacy, key, previous) -- one-time migration of explicit choice
        return previous
    end
    return false
end
function M.write(legacy, key, practice)
    assert(type(practice) == "boolean")
    local ok, err = pcall(function()
        local dir = require("datastorage"):getSettingsDir() .. "/flipside"
        require("util").makePath(dir)
        local file = openSettings()
        file:saveSetting("practice", practice)
        if file:flush() == false then error("flush failed") end
        local verified = openSettings()
        if verified:readSetting("practice") ~= practice then
            error("preference not verified on disk")
        end
    end)
    if not ok then logFailure("could not save local preference", err); return false end
    last_choice = practice
    -- Keep the old setting compatible with older plugin versions. The
    -- verified local file is authoritative, even if a host flush fails.
    local mirrored, mirror_err = pcall(function()
        legacy:saveSetting(key, practice)
        if legacy:flush() == false then error("legacy flush failed") end
    end)
    if not mirrored then logFailure("could not mirror legacy preference", mirror_err) end
    return true
end
return M
