-- FlipSide private dictionary touch offset; v2.2 contact recovery, dictionary geometry.
-- Applies to dictionary widgets of FlipSide cards and book reading.
-- v1.1: larger widget clearance and stable line-centre tracking with hysteresis.
-- v1.2: preserve the offset at page margins and screen corners.
-- v1.3: reduce dictionary vertical clearance by about 15-18%.
-- No settings, UI, or rendering changes.
-- Long-press as usual; slide down to create a gap, then drag to select.
-- The original selection handlers and callbacks remain responsible for everything
-- except the temporary Y coordinate of an active touch selection.
-- Independent implementation of a trailing touch point.

local M = { attach = function() end }
local Character = require("flipside_dictionary_char_selection")
local ok_device, Device = pcall(require, "device")
local ok_geom, Geom = pcall(require, "ui/geometry")
if not ok_device or not ok_geom or not Device.screen then return M end
if type(Device.isTouchDevice) ~= "function" or not Device:isTouchDevice() then return M end
local Screen = Device.screen
local ok_log, logger = pcall(require, "logger")
local unpack_args = unpack or table.unpack
local function pack(...) return { n = select("#", ...), ... } end
local function forward(fn, self, arg, ges, ...) return fn(self, arg, ges, ...) end
local function warn(msg)
    if ok_log and logger and logger.warn then logger.warn("Text Selection Offset:", msg) end
end
local function number(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end
local function point(ges)
    return type(ges) == "table" and not ges.from_keyselection and not ges.from_mousewheel
        and ges.pos and number(ges.pos.x) and number(ges.pos.y)
end
local function clamp(v, a, b) return math.max(a, math.min(b, v)) end
local function scaled(n)
    if type(Screen.scaleBySize) == "function" then return math.max(1, Screen:scaleBySize(n)) end
    return n
end
local function rectvalid(r)
    return r and number(r.x) and number(r.y) and number(r.w) and number(r.h) and r.w > 0 and r.h > 0
end

-- A one-sided elastic gap: no jump at long-press, downward movement first
-- creates clearance. Once established, it stays while moving either way.
-- Small physical reversal is absorbed to avoid jumping between adjacent lines.
local function begin(ges, line_height, kind)
    local h = number(line_height) and line_height > 0 and line_height or scaled(22)
    local gap = clamp(h * 1.2, scaled(20), scaled(54))
    return { start_x = ges.pos.x, start_y = ges.pos.y, raw_y = ges.pos.y, y = ges.pos.y,
        gap = gap, slack = math.min(gap * 0.12, scaled(4)), engaged = false,
        kind = kind }
end

local function move(s, raw_y)
    local dy = raw_y - s.raw_y
    if dy == 0 then return s.y end
    if not s.engaged then
        -- Until the finger has moved down far enough, keep the point at its
        -- original height. Moving upward first works as in native selection.
        if raw_y < s.y then s.y = raw_y end
        if raw_y - s.y >= s.gap then
            s.engaged = true
            s.y = raw_y - s.gap
        end
    else
        local distance = raw_y - s.y
        if distance > s.gap then
            s.y = raw_y - s.gap
        elseif distance < s.gap - s.slack then
            s.y = raw_y - (s.gap - s.slack)
        end
    end
    s.raw_y = raw_y
    return s.y
end

local function replace_y(ges, y)
    y = math.floor(y + 0.5)
    if y == ges.pos.y then return ges end
    local copy = {}
    for k, v in pairs(ges) do copy[k] = v end
    -- Do not mutate the native gesture or any nested position object.
    local p = {}
    if type(ges.pos) == "table" then for k, v in pairs(ges.pos) do p[k] = v end end
    p.x, p.y, p.w, p.h = ges.pos.x, y, ges.pos.w or 0, ges.pos.h or 0
    copy.pos = Geom:new(p)
    return copy
end

local function html_height(self, ges)
    local y = ges.pos.y - self.dimen.y
    local best, distance
    -- Already populated by native updateHighlight; never load/render a page.
    for _, line in ipairs(Character.rows(self) or self.page_boxes or {}) do
        if number(line.y0) and number(line.y1) and line.y1 > line.y0 then
            local d = math.abs(y - (line.y0 + line.y1) / 2)
            if not distance or d < distance then best, distance = line.y1 - line.y0, d end
        end
    end
    return best
end

-- Dictionary text can have very narrow rows. A continuous Y offset alone
-- makes even minor finger drift cross a row boundary. Cache the visible row
-- centres once per hold and use a Schmitt trigger between adjacent rows.
-- All coordinates below are local to the text widget, not the popup.
local function widget_rows(self, kind)
    local d = self.dimen
    local rows = {}
    if kind == "text" then
        local h = self.line_height_px
        if not number(h) or h < 2 then return rows end
        local count = math.ceil(d.h / h)
        if type(self.vertical_string_list) == "table" and number(self.virtual_line_num) then
            count = math.min(count, #self.vertical_string_list - self.virtual_line_num + 1)
        end
        for i = 1, count do
            local top, bottom = (i - 1) * h, math.min(i * h, d.h)
            if bottom - top >= 2 then
                rows[#rows + 1] = { top = top, bottom = bottom, y = (top + bottom) / 2 }
            end
        end
    else
        -- Native HTML selection has already populated these boxes. Never
        -- render, query MuPDF or modify its boxes from the patch.
        for _, line in ipairs(Character.rows(self) or self.page_boxes or {}) do
            if number(line.y0) and number(line.y1) and line.y1 > line.y0
                    and line.y1 > 0 and line.y0 < d.h and #line > 0 then
                local top, bottom = math.max(0, line.y0), math.min(d.h, line.y1)
                if bottom - top >= 2 then
                    rows[#rows + 1] = { top = top, bottom = bottom, y = (top + bottom) / 2 }
                end
            end
        end
        table.sort(rows, function(a, b) return a.y < b.y end)
        -- Same visual row may have multiple text runs. Keep one representative.
        for i = #rows, 2, -1 do
            local a, b = rows[i - 1], rows[i]
            if math.abs(a.y - b.y) <= math.min(a.bottom-a.top, b.bottom-b.top) * 0.35 then
                table.remove(rows, i)
            end
        end
    end
    return rows
end

local function widget_state(self, ges, h, kind)
    local s = begin(ges, h, kind)
    local d = self.dimen
    local rows = widget_rows(self, kind)
    local local_y = ges.pos.y - d.y
    local idx
    -- Match the native start-row rule: TextBox uses ceil(y / height),
    -- HTML uses the containing line (or preceding line in a vertical gap).
    if kind == "text" and #rows > 0 then
        idx = clamp(math.floor(local_y / self.line_height_px)+1, 1, #rows)
    else
        local best
        for i,r in ipairs(rows) do
            local distance=math.max(r.top-local_y,local_y-r.bottom,0)*1000+math.abs(local_y-r.y)
            if not best or distance<best then idx,best=i,distance end
        end
    end
    s.rows, s.row = rows, idx
    s.origin_y = d.y
    s.origin_page = self.page_number
    s.origin_virtual_line = self.virtual_line_num
    if idx then s.bias = rows[idx].y - local_y else s.bias = 0 end
    -- Clearance is physical/DPI-aware, not just a tiny dictionary font size.
    -- Slightly shorter clearance so intentional downward selection begins sooner.
    local line_h = number(h) and h > 0 and h or scaled(22)
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    s.kindle=kindle
    s.gap = kindle and clamp(line_h*1.35,scaled(24),scaled(48))
        or clamp(line_h * 1.95, scaled(40), scaled(70))
    -- Do not demand a gap larger than the available space on screen when
    -- the initial hold itself is close to the bottom edge.
    local available = Screen:getHeight() - 1 - ges.pos.y
    s.gap = math.max(1, math.min(s.gap, math.max(scaled(8), available - line_h)))
    s.slack = math.min(s.gap * 0.16, scaled(6))
    return s
end

local function stable_row(s, target)
    local rows, i = s.rows, s.row
    if not i or not rows[i] then return target end
    -- Require a deliberate vertical movement: a little beyond the next
    -- row's centre. Reverse movement has an independent threshold, so
    -- hovering near a boundary cannot oscillate between two lines.
    while i < #rows do
        local pitch = rows[i+1].y - rows[i].y
        local margin = s.kindle and math.min(pitch*0.20,scaled(4))
            or math.min(pitch * 0.65, math.max(pitch * 0.38, scaled(5)))
        if target < (rows[i].y + rows[i+1].y)/2 + margin then break end
        i = i + 1
    end
    while i > 1 do
        local pitch = rows[i].y - rows[i-1].y
        local margin = s.kindle and math.min(pitch*0.20,scaled(4))
            or math.min(pitch * 0.65, math.max(pitch * 0.38, scaled(5)))
        if target > (rows[i].y + rows[i-1].y)/2 - margin then break end
        i = i - 1
    end
    s.row = i
    return rows[i].y
end

local function widget_move(self, s, ges)
    local d = self.dimen
    if not rectvalid(d) then return ges end
    if s.origin_y ~= d.y or s.origin_page ~= self.page_number
            or s.origin_virtual_line ~= self.virtual_line_num then
        -- A rebuilt or scrolled widget must never use stale row coordinates.
        return ges
    end
    local raw = ges.pos.y
    local y = move(s, raw)
    if s.row then
        y = stable_row(s, y - d.y + s.bias) + d.y
        -- The screen edge is a deliberate end-of-content gesture. Do not
        -- compress the gap at the dictionary's bottom (the v1.0 problem).
        -- This also makes the last visible line reachable on a tall popup.
        if s.engaged and raw >= Screen:getHeight() - 2 and s.row < #s.rows then
            s.row = #s.rows
            y = d.y + s.rows[s.row].y
        end
    end
    -- TextBox uses ceil(y/line_height); avoid a virtual row zero.
    y = clamp(y, d.y + 1, math.max(d.y + 1, d.y + d.h - 1))
    return replace_y(ges, y)
end

-- Recover small hold_pan movements only for the single contact that began
-- a FlipSide dictionary selection. Adapted from Book Character Selection & Offset v2.2.
-- No detector-wide threshold changes or global hooks.
local function attach_dictionary_contact(state, ges, is_active)
    local detector=Device.input and Device.input.gesture_detector
    local contacts=detector and detector.active_contacts
    if type(contacts)~="table" then return false end
    local contact,count=nil,0
    for _,c in pairs(contacts) do
        if c.down and c.current_tev and c.current_tev.id~=-1 then
            contact=c; count=count+1
        end
    end
    if count~=1 or contact.buddy_contact or type(contact.holdState)~="function"
        or contact.state~=contact.holdState or type(contact.handlePan)~="function"
        or not contact.initial_tev or contact.ges_dec~=detector then return false end
    local native=contact.state
    local tev=contact.current_tev
    -- The event time is unchanged by screen-coordinate rotation.
    if ges.time and tev.timev and ges.time~=tev.timev then return false end
    local x,y=tev.x,tev.y
    local function restore(c)
        if c.state==state.contact_wrapper then c.state=native end
    end
    local function wrapped(c,...)
        local t=c.current_tev
        if not is_active()
            or not t or t.id==-1 or not c.down or c.buddy_contact then
            restore(c)
            return native(c,...)
        end
        local moved=t.x~=x or t.y~=y
        x,y=t.x,t.y
        local initial=c.initial_tev
        local threshold=detector.PAN_THRESHOLD
        -- Exactly the native holdState condition, except that it is no
        -- longer a requirement once a dictionary text hold has been recognized.
        -- Do not emit stationary events; native rate limiting is retained.
        if moved and initial and number(threshold) and number(t.x) and number(t.y)
            and number(initial.x) and number(initial.y)
            and math.abs(t.x-initial.x)<threshold and math.abs(t.y-initial.y)<threshold then
            local event=c:handlePan()
            if event and event.ges=="pan" then
                event.ges="hold_pan"
                state.recovered_moves=(state.recovered_moves or 0)+1
                return event
            end
            return event
        end
        return native(c,...)
    end
    state.contact_wrapper=wrapped
    state.restore_contact=function() restore(contact) end
    contact.state=wrapped
    return true
end
local function detach_dictionary_contact(state)
    if state and state.restore_contact then
        state.restore_contact()
        state.restore_contact=nil
    end
end

-- Per-widget wrappers. The character module runs inside these native handlers.
function M.attach(widget, kind)
    if rawget(widget, "_fs_touch_offset") then return end
    -- An external offset patch already owns the displacement, not the
    -- selection handles. Preserve its native gesture chain and add only
    -- passive marker painting and the existing release interception.
    local external_offset=widget._text_selection_offset_v1
    local start,pan,release,clear=widget.onHoldStartText,widget.onHoldPanText,
        widget.onHoldReleaseText,widget.clearHighlight
    -- Passive markers during the initial hold. The native text widget still
    -- owns the gesture, offsets, character indices and release callback.
    local live=false
    local live_previous={}
    local circle,free_circle
    local ok_handles,Handles=pcall(require,'flipside_selection_handles')
    local ok_ui,UI=pcall(require,'ui/uimanager')
    local function live_centers()
        local d=widget.dialog
        local bounds=widget.dimen
        if not live or not ok_handles or not d or d._dict_position_lock_v4_closed
                or (d._flipside_meaning_context~='card' and d._flipside_meaning_context~='reading')
                or d.is_wiki or d.is_wiki_fullpage or d.nt_text_selector_indicator or widget.editable
                or widget._fs_dict_key_selection or not widget.hold_start_pos
                or not widget.highlight_text_selection or not rectvalid(bounds) then return end
        local member=kind=='html' and 'htmlbox_widget' or 'text_widget'
        local scroll=d.text_widget
        if not scroll or scroll[member]~=widget then scroll=kind=='html' and d.shw_widget or d.stw_widget end
        if not scroll or scroll[member]~=widget then return end
        local rects=widget.highlight_rects
        if not rects or #rects==0 then return end
        local function absolute(r)
            local top,bot=math.max(0,r.y),math.min(bounds.h,r.y+r.h)
            if bot<=top then return end
            return {x=bounds.x+r.x,y=bounds.y+top,w=r.w,h=bot-top}
        end
        return Handles.centers(absolute(rects[1]),absolute(rects[#rects]))
    end
    local function live_rects()
        local rects={}
        local a,b=live_centers()
        if a or b then
            local radius=Handles.radius()+2
            local function add(c)
                if not c then return end
                local x,y=math.max(0,math.floor(c.x-radius)),math.max(0,math.floor(c.y-radius))
                local right=math.min(Screen:getWidth(),math.ceil(c.x+radius+1))
                local bottom=math.min(Screen:getHeight(),math.ceil(c.y+radius+1))
                if right>x and bottom>y then
                    rects[table.concat({x,y,right,bottom},':')]={x=x,y=y,w=right-x,h=bottom-y}
                end
            end
            add(a);add(b)
        end
        return rects
    end
    local function changed_live(add)
        local now=live_rects()
        for k,r in pairs(live_previous) do if not now[k] then add(r) end end
        for k,r in pairs(now) do if not live_previous[k] then add(r) end end
        live_previous=now
    end
    local function dirty_live()
        if not ok_ui then return end
        local x,y,right,bottom
        changed_live(function(r)
            x=math.min(x or r.x,r.x);y=math.min(y or r.y,r.y)
            right=math.max(right or r.x+r.w,r.x+r.w);bottom=math.max(bottom or r.y+r.h,r.y+r.h)
        end)
        if x then
            local d=widget.dialog
            if d and not d._dict_position_lock_v4_closed then
                UI:setDirty(d,'ui',Geom:new{x=x,y=y,w=right-x,h=bottom-y})
            end
        end
    end
    local function stop_live()
        live=false
        dirty_live()
        if free_circle then free_circle();circle,free_circle=nil,nil end
    end
    local dialog=widget.dialog
    if ok_handles and dialog and type(dialog.paintTo)=='function' then
        -- Per-popup painter, after the native definition and buttons. The
        -- current widget may be replaced when changing dictionary results.
        if not dialog._fs_live_selection_paint then
            local native_paint=dialog.paintTo
            dialog.paintTo=function(self,bb,...)
                local result=pack(native_paint(self,bb,...))
                if self._fs_live_selection_draw then self._fs_live_selection_draw(bb) end
                return unpack_args(result,1,result.n)
            end
            dialog._fs_live_selection_paint=true
        end
        dialog._fs_live_selection_draw=function(bb)
            local a,b=live_centers()
            if not a and not b then return end
            local ok,err=pcall(function()
                if not circle then circle,free_circle=Handles.painter() end
                if a then circle(bb,a) end
                if b then circle(bb,b) end
            end)
            if not ok then stop_live();warn('Live selection markers unavailable: '..tostring(err)) end
        end
    end
    local function capture_selection(self,arg,text,duration,lo,hi,source)
        local dialog=self.dialog
        if not dialog or (dialog._flipside_meaning_context~='card' and dialog._flipside_meaning_context~='reading')
                or dialog.is_wiki or dialog.is_wiki_fullpage then
            return arg(text,duration,lo,hi,source)
        end
        -- OFF still permits native nested single-word lookups.
        if dialog._flipside_native_lookup and dialog.lookupDictionaryOrWikipedia==dialog._flipside_native_lookup
                and type(text)=='string' and not text:find('%s') then
            return arg(text,duration,lo,hi,source)
        end
        local data={text=text,duration=duration,lo=lo,hi=hi,source=source}
        local ok,opened=pcall(function()
            local spec=Character.handle_spec(self,kind,arg,data)
            return spec and require('flipside_selection_handles')(spec)
        end)
        if ok and opened then return end
        if not ok then warn('Selection handles unavailable: '..tostring(opened)) end
        return arg(text,duration,lo,hi,source)
    end
    if external_offset then
        if type(release)~='function' then return end
        if type(start)=='function' and type(pan)=='function' then
            widget.onHoldStartText=function(self,arg,ges,...)
                stop_live();live=not not point(ges)
                local result=pack(forward(start,self,arg,ges,...))
                if not result[1] then stop_live() else live=not not point(ges);dirty_live() end
                return unpack_args(result,1,result.n)
            end
            widget.onHoldPanText=function(self,arg,ges,...)
                local result=pack(forward(pan,self,arg,ges,...));dirty_live()
                return unpack_args(result,1,result.n)
            end
        end
        if type(clear)=='function' then
            widget.clearHighlight=function(self,...)
                local result=pack(clear(self,...));stop_live()
                return unpack_args(result,1,result.n)
            end
        end
        widget.onHoldReleaseText=function(self,arg,ges,...)
            stop_live()
            if type(arg)~='function' or not point(ges) then return forward(release,self,arg,ges,...) end
            return forward(release,self,function(...)
                return capture_selection(self,arg,...)
            end,ges,...)
        end
        local free=widget.free
        if type(free)=='function' then
            widget.free=function(self,...)
                if kind~='text' or select(1,...)~=false then stop_live() end
                return free(self,...)
            end
        end
        widget._fs_touch_offset=true
        return
    end
    if type(start)~="function" or type(pan)~="function" or type(release)~="function"
            or type(clear)~="function" then warn("Unsupported selection API"); return end
    local state
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    local native_redraw=widget.redrawHighlight
    local pending_redraw
    local last_rects={}
    local function paint_selection(self)
        if not self.highlight_text_selection or not rectvalid(self.dimen) then return native_redraw(self) end
        local d=self.dimen
        local now={}
        local function snapshot(r)
            local x,y=math.max(0,math.floor(r.x)),math.max(0,math.floor(r.y))
            local right,bottom=math.min(d.w,math.ceil(r.x+r.w)),math.min(d.h,math.ceil(r.y+r.h))
            if right>x and bottom>y then
                local k=table.concat({x,y,right,bottom},':')
                now[k]={x=d.x+x,y=d.y+y,w=right-x,h=bottom-y}
            end
        end
        for _,r in ipairs(self.highlight_rects or {}) do snapshot(r) end
        local x,y,right,bottom
        local function add(r)
            x=math.min(x or r.x,r.x);y=math.min(y or r.y,r.y)
            right=math.max(right or r.x+r.w,r.x+r.w);bottom=math.max(bottom or r.y+r.h,r.y+r.h)
        end
        for k,r in pairs(last_rects) do if not now[k] then add(r) end end
        for k,r in pairs(now) do if not last_rects[k] then add(r) end end
        last_rects=now
        changed_live(add)
        if not x and state and state.panned then return end
        if kind=='html' and self.freeBb then self:freeBb()
        elseif kind=='text' and self._updateLayout then self:_updateLayout(false)
        else return native_redraw(self) end
        -- Use the full text region on initial hold/clear or geometry change.
        if not x or not state or not state.panned then add({x=d.x,y=d.y,w=d.w,h=d.h}) end
        x=math.max(0,x-2);y=math.max(0,y-2)
        right=math.min(Screen:getWidth(),right+2);bottom=math.min(Screen:getHeight(),bottom+2)
        if right>x and bottom>y then UI:setDirty(self.dialog or 'all','ui',Geom:new{x=x,y=y,w=right-x,h=bottom-y}) end
    end
    local function cancel_redraw()
        if pending_redraw then UI:unschedule(pending_redraw);pending_redraw=nil end
    end
    local function flush_redraw()
        if not pending_redraw then return end
        cancel_redraw()
        if Screen.refreshWaitForLast then pcall(Screen.refreshWaitForLast,Screen) end
        paint_selection(widget)
    end
    if kindle and ok_ui and UI.scheduleIn and UI.unschedule and type(native_redraw)=='function' then
        widget.redrawHighlight=function(self,...)
            -- The character range is calculated immediately by native hold-pan.
            -- Only the visual update is coalesced; release flushes the last range.
            if state and state.panned then
                if not pending_redraw then
                    local owner=state
                    local function frame()
                        if pending_redraw~=frame then return end
                        pending_redraw=nil
                        if state~=owner or not self.hold_start_pos or not self.dialog
                            or self.dialog._dict_position_lock_v4_closed then return end
                        if Screen.refreshWaitForLast then pcall(Screen.refreshWaitForLast,Screen) end
                        paint_selection(self)
                    end
                    pending_redraw=frame;UI:scheduleIn(0.09,frame)
                end
                return
            end
            cancel_redraw()
            if self.hold_start_pos and not self._fs_dict_key_selection then
                if Screen.refreshWaitForLast then pcall(Screen.refreshWaitForLast,Screen) end
                return paint_selection(self)
            end
            last_rects={}
            return native_redraw(self,...)
        end
    end
    local function reset_state()
        cancel_redraw()
        detach_dictionary_contact(state)
        state=nil
        stop_live()
    end
    local function active(self)
        local d=self.dialog
        return d and (d._flipside_meaning_context=="card" or d._flipside_meaning_context=="reading")
            and not d.is_wiki and not d.is_wiki_fullpage
            and self.hold_start_pos and self.highlight_text_selection and not self.editable
            and not d.nt_text_selector_indicator
    end
    local function newstate(self,ges)
        if not active(self) or not rectvalid(self.dimen) then return end
        if kind=="text" and self.line_num_to_image and self.line_num_to_image[self.virtual_line_num] then return end
        local h=kind=="text" and self.line_height_px or html_height(self,ges)
        return widget_state(self,ges,h,kind)
    end
    local function adjusted(self,ges)
        if not state or not point(ges) or not active(self) then return ges end
        local ok,result=pcall(widget_move,self,state,ges)
        if ok then return result end
        reset_state()
        warn("Offset disabled for current gesture: "..tostring(result))
        return ges
    end
    widget.onHoldStartText=function(self,arg,ges,...)
        reset_state()
        Character.reset(self)
        self._fs_dict_key_selection=ges and ges.from_keyselection or nil
        if self._fs_dict_key_selection then return forward(start,self,arg,ges,...) end
        live=not not point(ges)
        local result=pack(start(self,arg,ges,...))
        if point(ges) then
            local ok,s=pcall(newstate,self,ges)
            if ok then
                state=s
                if s and result[1] then
                    local dialog=self.dialog
                    local function contact_active()
                        if state~=s or not active(self) or self.dialog~=dialog
                                or dialog._dict_position_lock_v4_closed then return false end
                        local member=kind=="html" and "htmlbox_widget" or "text_widget"
                        local scroll=dialog.text_widget or (kind=="html" and dialog.shw_widget or dialog.stw_widget)
                        return scroll and scroll[member]==self
                    end
                    local attached_ok,attached=pcall(attach_dictionary_contact,s,ges,contact_active)
                    if not attached_ok then warn("Dictionary contact recovery unavailable: "..tostring(attached)) end
                end
            else warn("Start fallback: "..tostring(s)) end
        end
        if not result[1] or not active(self) then stop_live()
        else live=not not point(ges);dirty_live() end
        return unpack_args(result,1,result.n)
    end
    widget.onHoldPanText=function(self,arg,ges,...)
        if state and point(ges) then
            state.panned=true
            state.last_raw_x,state.last_raw_y=ges.pos.x,ges.pos.y
        end
        local g=adjusted(self,ges)
        if state and point(g) then state.last_adjusted=g end
        local result=pack(forward(pan,self,arg,g,...))
        if not kindle or not ok_ui or not UI.scheduleIn or not UI.unschedule or type(native_redraw)~='function' then dirty_live() end
        -- Previously only HoldRelease could create the scrolling session.
        -- Hand it the existing hold as soon as it reaches a scrollable edge.
        -- Native popup gestures must not turn pages or discard the anchor.
        if result[1] and state and active(self) and point(ges) and point(g) and rectvalid(self.dimen) then
            local d=self.dimen
            local near_edge=ges.pos.y<=d.y+scaled(36) or ges.pos.y>=d.y+d.h-scaled(36)
            if near_edge then
                local ok,err=pcall(function()
                    local dialog=self.dialog
                    local release_events=dialog.ges_events and dialog.ges_events.HoldReleaseText
                    local callback=release_events and release_events.args
                    if type(callback)~='function' then return end
                    local spec,side=Character.initial_handle_spec(self,kind,callback)
                    if not spec or not spec.edge or not spec.canScroll then return end
                    local dir=spec.edge(g.pos,ges.pos,side)
                    if dir==0 or not spec.canScroll(side,dir) then return end
                    -- Release our per-contact wrapper before the overlay owns it.
                    flush_redraw()
                    reset_state()
                    local opened=require('flipside_selection_handles')(spec,{side=side,raw=ges.pos,pos=g.pos})
                    if opened then
                        -- Native text positions refer to the old viewport. The
                        -- session now owns document-relative endpoints instead.
                        self.hold_start_pos=nil;self.hold_end_pos=nil;self.hold_start_time=nil
                        if self.unscheduleClearHighlightAndRedraw then self:unscheduleClearHighlightAndRedraw() end
                    end
                end)
                if not ok then warn('Initial selection scroll unavailable: '..tostring(err)) end
            end
        end
        return unpack_args(result,1,result.n)
    end
    widget.onHoldReleaseText=function(self,arg,ges,...)
        if ges and ges.from_keyselection then
            local result=pack(release(self,arg,ges,...))
            self._fs_dict_key_selection=nil
            return unpack_args(result,1,result.n)
        end
        if state and state.panned then
            if kindle and state.last_adjusted and point(ges)
                    and ((ges.pos.x==state.start_x and ges.pos.y==state.start_y)
                        or (ges.pos.x==state.last_raw_x and ges.pos.y==state.last_raw_y)) then
                -- Keep the native release metadata, only restore the last computed position.
                local copy={};for k,v in pairs(ges) do copy[k]=v end
                copy.pos=state.last_adjusted.pos;ges=copy
            else ges=adjusted(self,ges) end
        end
        if not kindle then flush_redraw();reset_state() end
        if type(arg)~="function" or not point(ges) then
            flush_redraw();reset_state();return forward(release,self,arg,ges,...)
        end
        local function capture(text,duration,lo,hi,source)
            if kindle then flush_redraw();reset_state() end
            return capture_selection(self,arg,text,duration,lo,hi,source)
        end
        local result=pack(forward(release,self,capture,ges,...))
        if kindle then flush_redraw();reset_state() end
        return unpack_args(result,1,result.n)
    end
    widget.clearHighlight=function(self,...)
        local result=pack(clear(self,...))
        if not active(self) then reset_state() end
        return unpack_args(result,1,result.n)
    end
    local free=widget.free
    if type(free)=="function" then
        widget.free=function(self,...)
            -- TextBoxWidget:free(false) releases only the current bitmap during
            -- an ordinary redraw/scroll; it does not terminate a touch gesture.
            if kind~='text' or select(1,...)~=false then
                reset_state()
                Character.reset(self)
            end
            return free(self,...)
        end
    end
    widget._fs_touch_offset=true
end
return M
