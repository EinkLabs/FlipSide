-- Position only requested review overlays; no global UIManager patch.
local M = {}
-- Review gear panels must clear the entire footer, starting at Delete card.
-- Intersect each real template envelope with the measured card band. The
-- plain style has no frame; its bounded layout is marked separately.
function M.settingsBounds(screen, card, interior, controls)
    if not card or not card.y or not card.h then return nil end
    local sw,sh=screen:getWidth(),screen:getHeight()
    local clearance=math.max(1,screen:scaleBySize(24))
    local top=math.max(0,math.ceil(card.y))
    local bottom=math.min(sh,math.floor(card.y+card.h))
    if controls and controls.y then bottom=math.min(bottom,math.floor(controls.y)) end
    bottom=bottom-clearance
    local left=math.max(0,math.ceil(card.x or 0))
    local right=math.min(sw,math.floor((card.x or 0)+(card.w or sw)))
    local function intersect(rect)
        local x=math.max(left,math.ceil(rect.x))
        local y=math.max(top,math.ceil(rect.y))
        local r=math.min(right,math.floor(rect.x+rect.w))
        local b=math.min(bottom,math.floor(rect.y+rect.h))
        if r<=x or b<=y then return nil end
        return {x=x,y=y,w=r-x,h=b-y}
    end
    if not interior then
        local width=math.floor(math.min(sw*.91,screen:scaleBySize(650)))
        local rect=intersect({x=math.floor((sw-width)/2),y=top,w=width,h=bottom-top})
        if rect then rect.plain=true end
        return rect
    end
    local bounds=intersect(interior)
    local alternatives={}
    for _,rect in ipairs(interior.alternatives or {}) do
        local candidate=intersect(rect)
        if candidate then alternatives[#alternatives+1]=candidate end
    end
    if not bounds then bounds=table.remove(alternatives,1) end
    if bounds and #alternatives>0 then bounds.alternatives=alternatives end
    return bounds
end
function M.top(screen_h, panel_h, bounds)
    local natural = math.max(0, math.floor((screen_h - panel_h) / 2))
    if type(bounds) ~= "table" or type(bounds.y) ~= "number" or type(bounds.h) ~= "number" then
        return natural, false
    end
    local first = math.max(0, math.ceil(bounds.y))
    local last = math.min(screen_h, math.floor(bounds.y + bounds.h))
    if last <= first or panel_h > last - first then
        -- Oversized panels retain native screen centering instead of clipping.
        return natural, false
    end
    -- Match the main/settings menu: prefer the physical screen center.
    -- Clamp only as far as necessary to keep clear of review controls.
    return math.max(first, math.min(natural, last - panel_h)), true
end
-- Largest usable band centered on the physical drawable screen. If the
-- safe area is strongly asymmetric, prefer legible controls in that area.
-- Callers choose this only for the Kindle review-menu layout.
function M.centeredBounds(size, safe)
    local center = size.h / 2
    local h = math.floor(2 * math.min(center-safe.y, safe.y+safe.h-center))
    if h < 1 or h < safe.h * .65 then return safe end
    return {x=safe.x, y=math.ceil(center-h/2), w=safe.w, h=h}
end
function M.reviewTop(screen_h, panel_h)
    local api = package.loaded["flipside_flashcards_menu_api"]
    local bounds
    if api and type(api.getMenuSafeBounds) == "function" then
        local ok, rect = pcall(api.getMenuSafeBounds)
        if ok then bounds = rect end
    end
    return M.top(screen_h, panel_h, bounds)
end
function M.centerNative(dialog, screen_h)
    local movable = dialog and dialog.movable
    if not movable or not movable.setMovedOffset or not movable[1] then return false end
    local panel_h = movable[1]:getSize().h
    local top, fits = M.reviewTop(screen_h, panel_h)
    if not fits then return false end
    movable:setMovedOffset(require("ui/geometry"):new{
        x = 0, y = top - math.floor((screen_h - panel_h) / 2),
    })
    return true
end
return M
