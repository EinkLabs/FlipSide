-- FlipSide generated monochrome SVG icon storage.
-- Runtime icons belong in private settings/cache, never in the KOReader root.
-- Does not move/remove any existing user files or modify plugin assets.
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local M = {}
local hidden = {}
local function hide_from_gallery(dir)
    if hidden[dir] then return true end
    local Device = require("device")
    if not (Device.isAndroid and Device:isAndroid()) then return true end
    if lfs.attributes(dir, "mode") ~= "directory" then return false end
    local marker = dir .. "/.nomedia"
    local mode = lfs.attributes(marker, "mode")
    if mode == "file" then hidden[dir] = true; return true end
    if mode ~= nil then return false end
    -- Append mode never truncates an existing marker. No images are touched.
    local f, err = io.open(marker, "ab")
    if not f then logger.warn("FlipSide: cannot create .nomedia:", err); return false end
    local ok, close_err = f:close()
    if not ok then logger.warn("FlipSide: cannot close .nomedia:", close_err); return false end
    hidden[dir] = true
    return true
end

local function try_hide(dir)
    local ok, result = pcall(hide_from_gallery, dir)
    if not ok then logger.warn("FlipSide: gallery exclusion failed:", result) end
    return ok and result
end
local root = DataStorage:getSettingsDir() .. "/flipside"
local icon_dir = root .. "/cache/icons"

-- Called at startup for existing assets and generated icons. The cache is
-- not created solely for the marker; path() handles its first actual use.
function M.ensureGalleryExclusion()
    local Loader = require("lib.core.flipside_loader")
    try_hide(Loader.resource("assets/icons"))
    try_hide(icon_dir)
end

local function ensure_directory(dir)
    local mode = lfs.attributes(dir, "mode")
    if mode == "directory" then return true end
    if mode ~= nil then return false end
    local ok = lfs.mkdir(dir)
    return ok or lfs.attributes(dir, "mode") == "directory"
end

function M.path(name)
    -- Filenames are internal constants or a safe decimal badge; no arbitrary paths.
    if type(name) ~= "string" or not name:match("^[%w_%-]+%.svg$") then
        error("Invalid FlipSide icon name")
    end
    if not (ensure_directory(root) and ensure_directory(root .. "/cache")
            and ensure_directory(icon_dir)) then
        -- Existing caller handles a failed io.open and uses its prior fallback.
        logger.warn("FlipSide: cannot create private icon cache directory:", icon_dir)
    else
        try_hide(icon_dir)
    end
    return icon_dir .. "/" .. name
end

return M
