-- Visual positioning shared by the four existing review templates.
-- Keep the measured widget tree and frame dimensions intact. Relocate only
-- painting, so the native text widgets keep their actual painted coordinates.
local Screen = require('device').screen
local M = {}
local function scale(n) return math.max(1, Screen:scaleBySize(n)) end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

function M.apply(center, content, width, height, progress, word, has_sentence, style)
    if not progress or content[1] ~= progress or type(content.paintTo) ~= 'function' then return end
    local total = content:getSize().h
    local natural_top = math.floor((height-total)/2)
    local prefix = progress:getSize().h
    local ph = prefix
    -- The first span separates the counter from the prompt. Keep it in the
    -- native group: removing it would affect the existing fitting algorithm.
    if content[2] then prefix=prefix+content[2]:getSize().h end
    local frame = center._flipside_frame_bounds
    local upper, lower = scale(8), height-scale(8)
    if frame then
        upper=frame.y+scale(12)
        lower=frame.y+frame.h-scale(12)
        if style=='circuit' then
            upper=frame.y+scale(24)
            lower=frame.y+frame.h-scale(24)
        elseif style=='classic' then
            local header=math.min(math.max(scale(30),math.floor(frame.w*.106)),math.floor(frame.h*.19))
            upper=frame.y+header+scale(5)
        end
    end
    local count = center._flipside_counter
    local move_native_counter = false
    if not count and not frame then
        -- Default has no outline. Use a virtual card area around the middle
        -- instead of pinning a short counter to the screen toolbar.
        local virtual_h=math.min(height-2*scale(8), math.floor(width*.93+.5))
        local target=math.max(upper,math.floor((height-virtual_h)/2)+scale(20))
        -- Never move a counter down, or separate it when there is no room.
        if target<natural_top and target+ph+scale(5)<=natural_top+prefix then
            count={y=target,h=ph,w=progress:getSize().w}
            move_native_counter=true
        end
    end
    local first=natural_top+(count and prefix or 0)
    local last=natural_top+total
    local safe_top=upper
    if count then safe_top=math.max(safe_top,count.y+count.h+scale(5)) end
    -- Do not make a pre-existing oversized layout worse. If the native
    -- layout already encroaches on an inset, keep that limit at its current
    -- position rather than introducing a new overlap or shrinking fonts.
    local min_shift=math.min(0, safe_top-first)
    local max_shift=math.max(0, lower-last)
    local wanted=0
    if word and not has_sentence then
        local word_offset=0
        for _,item in ipairs(content) do
            if item==word then break end
            word_offset=word_offset+item:getSize().h
        end
        local middle=frame and (frame.y+frame.h/2) or height/2
        wanted=math.floor(middle-(natural_top+word_offset+word:getSize().h/2)+.5)
    elseif has_sentence then
        wanted=-scale(16)
    end
    local offset=clamp(wanted,min_shift,max_shift)
    -- If a detached counter was already too close, don't move the prompt
    -- farther toward it. For a freshly relocated Default counter we have
    -- verified that the unshifted prompt is below it.
    if move_native_counter then
        local native=progress.paintTo
        if type(native)~='function' then return end
        local dy=count.y-natural_top-offset
        progress.paintTo=function(widget,bb,x,y)
            return native(widget,bb,x,y+dy)
        end
        center._flipside_counter=count
    end
    if offset~=0 then
        local native=content.paintTo
        content.paintTo=function(widget,bb,x,y)
            return native(widget,bb,x,y+offset)
        end
    end
    center._flipside_content_offset_y=offset
    if center._flipside_static_key then
        center._flipside_static_key=center._flipside_static_key..':prompt:'..offset
    end
end
return M
