-- FlipSide private dictionary character selection, Dictionary adaptation of Book Character Selection & Offset v2.2.
-- Instance methods only: never replace KOReader widget classes.
-- Applies only to dictionary definitions: HTML (MuPDF) and plain text (TextBoxWidget).
-- Remove previous versions before installing. No global word-boundary or dictionary data changes.
local M = {}
local Geom = require("ui/geometry")
local ok_log, logger = pcall(require, "logger")
local warned = {}
local function warn_once(key, message)
    if warned[key] then return end
    warned[key] = true
    if ok_log and logger.warn then logger.warn("FlipSide dictionary selection v2.2:", message) end
end
local function in_dictionary(widget, kind)
    local d = widget.dialog
    if not d or d.is_wiki or d.is_wiki_fullpage
            or (d._flipside_meaning_context ~= "card" and d._flipside_meaning_context ~= "reading") then return false end
    -- Accept both KOReader's dedicated widget member and its active text_widget.
    -- Some releases/plugins keep only the latter.
    local member = kind == "html" and "htmlbox_widget" or "text_widget"
    local scroll = kind == "html" and d.shw_widget or d.stw_widget
    if scroll and scroll[member] == widget then return true end
    if d.text_widget and d.text_widget[member] == widget then
        return d.dictionary ~= nil or d.results ~= nil or d.is_html ~= nil
    end
    return false
end

-- Expand only the word touched at the beginning of a gesture. Punctuation
-- is not part of the anchor unless it is an internal apostrophe or hyphen.
local function rune(s)
    if type(s) ~= "string" or s == "" then return end
    local a,b,c,d = s:byte(1,4)
    if a < 128 then return a end
    if a < 224 and b then return (a-192)*64+b-128 end
    if a < 240 and b and c then return (a-224)*4096+(b-128)*64+c-128 end
    if a < 248 and b and c and d then return (a-240)*262144+(b-128)*4096+(c-128)*64+d-128 end
end
local function word_char(s)
    local c = rune(s)
    if not c then return false end
    -- Latin, Greek, Cyrillic and common alphabetic scripts; leave symbols,
    -- punctuation, whitespace and standalone CJK glyphs individually selectable.
    return (c>=48 and c<=57) or (c>=65 and c<=90) or (c>=97 and c<=122)
        or (c>=0xC0 and c<=0x2AF and c~=0xD7 and c~=0xF7)
        or (c>=0x300 and c<=0x36F) or (c>=0x370 and c<=0x52F and c~=0x37E and c~=0x387)
        or (c>=0x1E00 and c<=0x1FFF)
end
local function joiner(s)
    return s == "'" or s == "’" or s == "-" or s == "‐" or s == "‑"
end
local function anchor_bounds(i, first, last, char_at, separated)
    local function connected(a,b)
        return a>=first and b<=last and not separated(b)
    end
    local function part(n)
        if n<first or n>last then return false end
        local c=char_at(n)
        return word_char(c) or (joiner(c) and connected(n-1,n) and connected(n,n+1)
            and word_char(char_at(n-1)) and word_char(char_at(n+1)))
    end
    if not part(i) then return i,i end
    local a,b=i,i
    while connected(a-1,a) and part(a-1) do a=a-1 end
    while connected(b,b+1) and part(b+1) do b=b+1 end
    return a,b
end

-- Stable, non-overlapping hit cells. Actual whitespace geometry is independent
-- of its touch interval. No direction-dependent state or mandatory intermediate step.
local function cells_for(glyphs, scale)
    local cells={}
    for i,g in ipairs(glyphs) do
        if g.x1>g.x0 then
            local text=g.text or ""
            local narrow=(text==" " or not word_char(text)) and g.x1-g.x0<scale(12)
            cells[#cells+1]={i=i,x0=g.x0,x1=g.x1,center=(g.x0+g.x1)/2,narrow=narrow}
        end
    end
    table.sort(cells,function(a,b) if a.center==b.center then return a.i<b.i end return a.center<b.center end)
    -- Reserve a positive interval on both sides of every distinct glyph
    -- centre. A neighbouring space must never consume a slash's hit cell.
    for i=1,#cells-1 do
        local a,b=cells[i],cells[i+1]
        local span=b.center-a.center
        local cut=(a.x1+b.x0)/2
        if a.narrow and not b.narrow then cut=math.max(cut,a.center+scale(6))
        elseif b.narrow and not a.narrow then cut=math.min(cut,b.center-scale(6))
        elseif a.narrow and b.narrow then cut=(a.center+b.center)/2 end
        a.right=math.max(a.center+span*0.25,math.min(b.center-span*0.25,cut))
    end
    return cells
end
local function cell_hit(cells,x)
    for _,c in ipairs(cells) do if not c.right or x<c.right then return c.i end end
end
local ok_device,Device=pcall(require,"device")
local function scale(n)
    local s=ok_device and Device.screen
    return s and s.scaleBySize and math.max(1,s:scaleBySize(n)) or n
end
local plain_cache=setmetatable({}, {__mode="k"})
function M.reset(widget) plain_cache[widget]=nil end

-- Plain-text dictionary: use the glyph positions already produced by KOReader.
-- Do not invoke getSelectedWordIndices or _findWordEdge.
local function line_at(w, y)
    if not w.line_height_px or w.line_height_px <= 0 then return end
    local lines = w.vertical_string_list
    if not lines or #lines == 0 then return end
    local n = math.floor(math.max(0,y) / w.line_height_px) + (w.virtual_line_num or 1)
    n = math.max(1, math.min(n, #lines))
    return lines[n]
end
local function plain_map(w,line,shaped)
    if not line then return end
    local entry=plain_cache[w]
    if not entry then entry={};plain_cache[w]=entry end
    local map=entry[line]
    if not map then
        local glyphs,by_index={},{}
        local function add(i,a,b)
            if type(i)~="number" or type(a)~="number" or type(b)~="number" or b<=a then return end
            local text=w.charlist and w.charlist[i]
            if not text and shaped and w._xtext then text=w._xtext:getText(i,i) end
            local prev=by_index[i]
            if prev then prev.x0=math.min(prev.x0,a);prev.x1=math.max(prev.x1,b)
            else
                local glyph={index=i,x0=a,x1=b,text=text}
                glyphs[#glyphs+1]=glyph;by_index[i]=glyph
            end
        end
        if shaped then
            for _,g in ipairs(line.xglyphs or {}) do
                if not g.no_drawing or g.is_tab then add(g.text_index,g.x0,g.x1) end
            end
        else
            local pos=0
            for i=line.offset or 1,line.end_offset or 0 do
                local c=w.charlist and w.charlist[i]
                if c then
                    local width=(w.char_width and w.char_width[c] or 0)+(w.idx_pad and w.idx_pad[i] or 0)
                    add(i,pos,pos+width);pos=pos+width
                end
            end
        end
        map={glyphs=glyphs,cells=cells_for(glyphs,scale)}
        entry[line]=map
    end
    return map
end
local function hit_glyph(w,x,y,shaped)
    local map=plain_map(w,line_at(w,y),shaped)
    if not map then return end
    local i=cell_hit(map.cells,x)
    if i then return map.glyphs[i].index end
    if shaped and w.getCharPosAtXY and w._xtext and #w._xtext>0 then
        local j=w:getCharPosAtXY(x,y)
        if j then return math.max(1,math.min(j,#w._xtext)) end
    end
end
local function attach_text(Text)
    if rawget(Text, "_fs_char_selection") then return end
    for _,name in ipairs({"getXtextHighlightIndices","getNonXtextHighlightIndices"}) do
        local original=Text[name]
        if type(original)=="function" then
            local shaped=name=="getXtextHighlightIndices"
            Text[name]=function(self,x0,y0,x1,y1,...)
                if self._fs_dict_key_selection or not in_dictionary(self,"text") then return original(self,x0,y0,x1,y1,...) end
                local ok,a,b=pcall(function()
                    -- Native updateHighlight sorts its endpoints before calling us.
                    -- Read the original hold position to keep the anchor fixed when dragging backwards.
                    local start=self.hold_start_pos or {x=x0,y=y0}
                    local finish=self.hold_end_pos or {x=x1,y=y1}
                    local i=hit_glyph(self,start.x,start.y,shaped)
                    local j=hit_glyph(self,finish.x,finish.y,shaped)
                    if not i or not j then return nil,nil end
                    local line=line_at(self,start.y)
                    local function char_at(n)
                        if self.charlist and self.charlist[n] then return self.charlist[n] end
                        if shaped and self._xtext then return self._xtext:getText(n,n) end
                    end
                    local first=line and line.offset or i
                    local last=line and line.end_offset or i
                    -- Shaped layouts may not expose end_offset; use visible glyph indices.
                    if shaped and line then
                        for _,g in ipairs(line.xglyphs or {}) do
                            if type(g.text_index)=="number" then
                                first=math.min(first,g.text_index)
                                last=math.max(last,g.text_index)
                            end
                        end
                    end
                    local lo,hi=anchor_bounds(i,first,last,char_at,function() return false end)
                    return math.min(lo,j),math.max(hi,j)
                end)
                if not ok then
                    warn_once("text-geometry", "Plain text glyph selection failed: "..tostring(a))
                    return original(self,x0,y0,x1,y1,...)
                end
                if not a or not b then return original(self,x0,y0,x1,y1,...) end
                return math.min(a,b),math.max(a,b)
            end
        end
    end
    Text._fs_char_selection=true
end

local ok_ffi, ffi = pcall(require,"ffi")
local W
local function resolve_native(page)
    if W then return W end
    -- Reuse the native handle from the actual KOReader page method where possible.
    -- This avoids assuming that a second ffi.loadlib call works on all devices.
    local candidates={}
    if debug and debug.getupvalue and type(page.getPageText)=="function" then
        for i=1,64 do
            local name,value=debug.getupvalue(page.getPageText,i)
            if not name then break end
            if name=="W" or name=="M" then candidates[#candidates+1]=value end
        end
    end
    local function check(lib)
        assert(lib.mupdf_new_stext_page_from_page)
        assert(lib.mupdf_fz_rect_from_quad)
        assert(lib.fz_drop_stext_page)
        assert(lib.fz_runetochar)
        return lib
    end
    for _,lib in ipairs(candidates) do
        local ok,res=pcall(check,lib)
        if ok then W=res; return W end
    end
    local ok,res=pcall(function()
        require("ffi/mupdf_h")
        return check(ffi.loadlib("wrap-mupdf"))
    end)
    if ok then W=res; return W end
    error("MuPDF character API unavailable: "..tostring(res))
end
local cache = setmetatable({}, { __mode = "k" })
local MAX_CHARS = 50000
local function space(c)
    return c == 9 or c == 10 or c == 13 or c == 32 or c == 0x85
        or c == 0xA0 or c == 0x1680 or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028 or c == 0x2029 or c == 0x202F
        or c == 0x205F or c == 0x3000
end
local function combining(c)
    return (c >= 0x300 and c <= 0x36F) or (c >= 0x1AB0 and c <= 0x1AFF)
        or (c >= 0x1DC0 and c <= 0x1DFF) or (c >= 0x20D0 and c <= 0x20FF)
        or (c >= 0xFE00 and c <= 0xFE0F) or (c >= 0xFE20 and c <= 0xFE2F)
end
local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < 10000000
end
local function extract(page)
    local W = resolve_native(page)
    local tp = W.mupdf_new_stext_page_from_page(page.ctx, page.page, nil)
    if tp == nil then error("cannot extract dictionary text") end
    local success, result = pcall(function()
        local lines, count = {}, 0
        local buf = ffi.new("char[8]")
        local rect = ffi.new("fz_rect")
        local block = tp.first_block
        while block ~= nil do
            if tonumber(block.type) == 0 then -- FZ_STEXT_BLOCK_TEXT, as declared by KOReader
                local src = block.u.t.first_line
                while src ~= nil do
                    local line = {}
                    local pending_space = false
                    local ch = src.first_char
                    while ch ~= nil do
                        count = count + 1
                        if count > MAX_CHARS then error("dictionary page too large") end
                        local c = tonumber(ch.c)
                        if space(c) then
                            pending_space = true
                        elseif c > 0 and c <= 0x10FFFF and not (c >= 0xD800 and c <= 0xDFFF)
                            and c ~= 0x200B and c ~= 0xFEFF then
                            local n = W.fz_runetochar(buf, c)
                            if n > 0 and n <= 4 then
                                local str = ffi.string(buf, n)
                                W.mupdf_fz_rect_from_quad(rect, ch.quad)
                                local x0, y0, x1, y1 = tonumber(rect.x0), tonumber(rect.y0), tonumber(rect.x1), tonumber(rect.y1)
                                local prev = line[#line]
                                if prev and not pending_space and combining(c) then
                                    prev.text = prev.text .. str
                                elseif finite(x0) and finite(y0) and finite(x1) and finite(y1)
                                    and x1 > x0 and y1 > y0 then
                                    line[#line+1] = {text=str, space=pending_space,
                                        x0=x0, y0=y0, x1=x1, y1=y1}
                                    pending_space = false
                                elseif prev and not pending_space then
                                    -- Zero-width glyphs can be part of the previous character.
                                    prev.text = prev.text .. str
                                end
                            end
                        end
                        ch = ch.next
                    end
                    if #line > 0 then
                        line.y0, line.y1 = line[1].y0, line[1].y1
                        for _, g in ipairs(line) do
                            line.y0 = math.min(line.y0, g.y0)
                            line.y1 = math.max(line.y1, g.y1)
                        end
                        -- HTML spans can be emitted as separate lines on one baseline.
                        local prev = lines[#lines]
                        local prev_last = prev and prev[#prev]
                        local tolerance = math.min(2, (line.y1-line.y0)*0.15)
                        if prev and math.abs(prev.y0-line.y0) <= tolerance
                            and math.abs(prev.y1-line.y1) <= tolerance
                            and line[1].x0 >= prev_last.x1 - 0.5 then
                            local gap = line[1].x0 - prev_last.x1
                            line[1].space = line[1].space or gap > (line.y1-line.y0)*0.18
                            for _, g in ipairs(line) do prev[#prev+1] = g end
                            prev.y0 = math.min(prev.y0, line.y0)
                            prev.y1 = math.max(prev.y1, line.y1)
                        else
                            lines[#lines+1] = line
                        end
                    end
                    src = src.next
                end
            end
            block = block.next
        end
        for _,line in ipairs(lines) do
            local expanded={}
            for _,g in ipairs(line) do
                local prev=expanded[#expanded]
                if g.space and prev then
                    local rtl=prev.x0>g.x0
                    local x0,x1=rtl and g.x1 or prev.x1,rtl and prev.x0 or g.x0
                    if x1<=x0 then
                        local mid=(x0+x1)/2
                        x0,x1=mid-0.25,mid+0.25
                    end
                    expanded[#expanded+1]={text=" ",x0=x0,x1=x1,y0=line.y0,y1=line.y1}
                end
                g.space=nil
                expanded[#expanded+1]=g
            end
            for i,g in ipairs(expanded) do line[i]=g end
            line.cells=cells_for(line,scale)
        end
        return lines
    end)
    -- Release native memory even if extraction failed.
    W.fz_drop_stext_page(page.ctx, tp)
    if not success then error(result) end
    return result
end

local function retained(widget)
    if not widget or not widget.dimen then return end
    local v=widget._fs_retained_view
    if v and v.doc==widget.document and v.page==widget.page_number
        and v.w==widget.dimen.w and v.h==widget.dimen.h then return v end
end
local function drop_retained(widget)
    local v=widget._fs_retained_view
    widget._fs_retained_view=nil
    if v and v.bb then pcall(v.bb.free,v.bb);v.bb=nil end
end
local function get_lines(widget)
    local v=retained(widget)
    if v then return v.rows end
    local entry = cache[widget]
    if entry and entry.doc == widget.document and entry.page == widget.page_number then
        if entry.lines or not (ok_device and type(Device.isKindle)=='function' and Device:isKindle()) or entry.retried then
            return entry.lines
        end
        -- A transient extraction failure must not permanently leave this
        -- dictionary page on native word selection for the entire session.
        entry.retried=true
    else
        entry = {doc=widget.document, page=widget.page_number}
    end
    cache[widget] = entry
    local opened, page = pcall(widget.document.openPage, widget.document, widget.page_number)
    if not opened or not page then return nil end
    local success, lines = pcall(extract, page)
    local closed = pcall(page.close, page)
    if success and closed and #lines > 0 then
        entry.lines = lines
    else
        warn_once("html-extract", "Character extraction unavailable: "..tostring(success and "no glyphs or page close failed" or lines))
    end
    return entry.lines
end

-- Nearest actual line, then nearest glyph. A finger over a punctuation glyph
-- selects that glyph, not the entire surrounding word.
local function hit(lines, pos)
    local li, best_y
    for i, line in ipairs(lines) do
        local center = (line.y0 + line.y1)/2
        local outside = math.max(line.y0-pos.y, pos.y-line.y1, 0)
        local dist = outside*1000 + math.abs(pos.y-center)
        if not best_y or dist < best_y then li, best_y = i, dist end
    end
    if not li then return end
    return li,cell_hit(lines[li].cells,pos.x)
end

-- Hysteresis around adjacent visual rows, not around glyph boundaries.
-- Long movements can still jump directly across several rows.
local function sticky_row(y, old, new, pitch)
    if not old or not new or not pitch or pitch<=0 then return false end
    local margin=math.min(pitch*0.18,scale(4))
    if new>old then return y<(old+new)/2+margin end
    if new<old then return y>(old+new)/2-margin end
    return false
end

local function selection_range(lines,l0,g0,l1,g1)
    local chunks, rects = {}, {}
    for li=l0,l1 do
        local line = lines[li]
        local first = li == l0 and g0 or 1
        local last = li == l1 and g1 or #line
        local x0,x1
        local previous
        local function flush()
            if x0 then
                rects[#rects+1] = Geom:new{x=x0,y=line.y0,w=x1-x0,h=line.y1-line.y0}
                x0,x1=nil,nil
            end
        end
        for i=first,last do
            local g=line[i]
            if #chunks>0 and i==first then
                chunks[#chunks+1]=" "
            end
            chunks[#chunks+1]=g.text
            -- Join adjacent glyphs, but avoid covering unselected text in
            -- discontiguous bidirectional runs.
            if x0 and previous and (g.x0 > x1 + (line.y1-line.y0)*1.5
                or g.x1 < x0 - (line.y1-line.y0)*1.5) then flush() end
            x0=x0 and math.min(x0,g.x0) or g.x0
            x1=x1 and math.max(x1,g.x1) or g.x1
            previous=g
        end
        flush()
    end
    return table.concat(chunks),rects,{l0,g0,l1,g1}
end

local function selection(lines, a, b)
    local l0, g0 = hit(lines, a)
    local l1, g1 = hit(lines, b)
    if not l0 or not g0 or not l1 or not g1 then return end
    local anchor=lines[l0]
    local lo,hi=anchor_bounds(g0,1,#anchor,
        function(i) return anchor[i].text end,
        function(i) return anchor[i].space end)
    if l0 > l1 or (l0 == l1 and g0 > g1) then
        l0,l1,g0,g1 = l1,l0,g1,hi
        if l0 == l1 then g0=math.min(g0,lo) end
    else
        g0=lo
        if l0 == l1 then g1=math.max(g1,hi) end
    end
    return selection_range(lines,l0,g0,l1,g1)
end

local function equal(a,b)
    if not a or not b then return a==b end
    if #a~=#b then return false end
    for i,r in ipairs(a) do
        local s=b[i]
        if r.x~=s.x or r.y~=s.y or r.w~=s.w or r.h~=s.h then return false end
    end
    return true
end

local function attach_html(Html)
    if rawget(Html, "_fs_char_selection") then return end
    if not ok_ffi or type(Html.updateHighlight) ~= "function" then
        warn_once("html-api", "HTML character API unavailable; native selection remains active")
        return
    end
    local native_update = Html.updateHighlight
    -- Kindle only: keep an unhighlighted bitmap for the current HTML page.
    -- Native redrawHighlight frees the displayed buffer at every character
    -- change; rebuilding MuPDF HTML on each drag is unnecessary and costly.
    -- Always start from the clean bitmap, never darken a previous selection.
    local kindle=ok_device and type(Device.isKindle)=='function' and Device:isKindle()
    local clean
    local function drop_clean()
        if clean and clean.bb then pcall(clean.bb.free,clean.bb) end
        clean=nil
    end
    if kindle and type(Html._render)=='function' then
        local native_render=Html._render
        function Html:_render(...)
            if self.bb then return end
            local d=self.dimen
            if not in_dictionary(self,'html') or not self.highlight_text_selection or self.search_term
                    or not self.document or not d or not self.highlight_rects then
                return native_render(self,...)
            end
            local color=Device.screen:isColorEnabled()
            if clean and (clean.owner~=self or clean.doc~=self.document or clean.page~=self.page_number
                or clean.w~=d.w or clean.h~=d.h or clean.color~=color) then drop_clean() end
            local rects=self.highlight_rects
            local ok,err=pcall(function()
                if not clean then
                    self.highlight_rects=nil
                    native_render(self)
                    self.highlight_rects=rects
                    local bb=self.bb
                    if not bb then error('empty HTML bitmap') end
                    local copy=bb:copy()
                    clean={bb=copy,owner=self,doc=self.document,page=self.page_number,w=d.w,h=d.h,color=color}
                else
                    self.bb=clean.bb:copy()
                end
                for _,r in ipairs(rects) do
                    local x,y=math.max(0,math.floor(r.x)),math.max(0,math.floor(r.y))
                    local right,bottom=math.min(d.w,math.ceil(r.x+r.w)),math.min(d.h,math.ceil(r.y+r.h))
                    if right>x and bottom>y then
                        self.bb:darkenRect(x,y,right-x,bottom-y,self.highlight_lighten_factor)
                    end
                end
            end)
            self.highlight_rects=rects
            if not ok then
                drop_clean()
                if self.bb and self.freeBb then self:freeBb() end
                warn_once('kindle-bitmap','Clean HTML bitmap fallback: '..tostring(err))
                return native_render(self,...)
            end
        end
    end
    -- Retained viewport is the actual content, not a screenshot overlay.
    -- Native highlight clears/freeBb must not discard its position.
    local base_paint=Html.paintTo
    if kindle and type(base_paint)=='function' then
        function Html:paintTo(bb,x,y,...)
            local v=self._fs_active_view
            if v and v.doc==self.document and v.w==self.dimen.w and v.h==self.dimen.h then
                self.dimen.x,self.dimen.y=x,y
                bb:blitFrom(v.bb,x,y,0,0,v.w,v.h)
                return
            end
            return base_paint(self,bb,x,y,...)
        end
        Html._fs_active_paint=true
    end
    local base_render=Html._render
    if type(base_render)=='function' then
        function Html:_render(...)
            local v=retained(self)
            if not v then return base_render(self,...) end
            if self.bb then return end
            local bb=v.bb:copy()
            for _,r in ipairs(self.highlight_rects or {}) do
                local x,y=math.max(0,math.floor(r.x)),math.max(0,math.floor(r.y))
                local ex,ey=math.min(v.w,math.ceil(r.x+r.w)),math.min(v.h,math.ceil(r.y+r.h))
                if ex>x and ey>y then bb:darkenRect(x,y,ex-x,ey-y,self.highlight_lighten_factor) end
            end
            self.bb=bb
        end
    end
    local base_search=Html._highlightSearchOnCurrentPage
    if type(base_search)=='function' then
        function Html:_highlightSearchOnCurrentPage(...)
            if self._fs_retained_view then drop_retained(self);self:freeBb() end
            return base_search(self,...)
        end
    end
    local base_page=Html.setPageNumber
    if type(base_page)=='function' then
        function Html:setPageNumber(...)
            if self._fs_retained_view then drop_retained(self);self:freeBb() end
            return base_page(self,...)
        end
    end
    local base_link=Html.getLinkByPosition
    if type(base_link)=='function' then
        function Html:getLinkByPosition(pos)
            local v=retained(self)
            if not v then return base_link(self,pos) end
            local y=pos.y+v.offset
            local p=math.floor(y/v.h)+1
            local native=self.document:openPage(p)
            if not native then return end
            local ok,links=pcall(native.getPageLinks,native)
            pcall(native.close,native)
            if not ok then return end
            y=y-(p-1)*v.h
            for _,link in ipairs(links or {}) do
                if pos.x>=link.x0 and pos.x<link.x1 and y>=link.y0 and y<link.y1 then return link end
            end
        end
    end
    function Html:updateHighlight()
    local d = self.dialog
    -- Only the HTML definition belonging to the real dictionary popup.
    -- Excludes Wikipedia, other HTML widgets, books and plain-text editors.
    if (self._fs_dict_key_selection and not retained(self)) or not in_dictionary(self,"html")
        or not self.document or not self.hold_start_pos or not self.hold_end_pos then
        self._fs_handle_indices=nil
        return native_update(self)
    end
    local success, text, rects, indices = pcall(function()
        local lines = get_lines(self)
        if not lines then return end
        return selection(lines,self.hold_start_pos,self.hold_end_pos)
    end)
    if not success or not text or text=="" then
        self._fs_handle_indices=nil
        if retained(self) then
            -- Native word boxes describe a different (page-aligned) viewport.
            -- Do not silently highlight or save unrelated text on extraction failure.
            warn_once("retained-select", "Selection unavailable in retained viewport: "..tostring(text))
            local changed=self.highlight_text~=nil or self.highlight_rects~=nil
            self.highlight_text=nil;self.highlight_rects=nil
            return changed
        end
        warn_once("html-select", "HTML character selection unavailable; using native selection. "..tostring(success and "" or text))
        return native_update(self)
    end
    self._fs_handle_indices=indices
    local changed = self.highlight_text ~= text or not equal(self.highlight_rects,rects)
    if changed then
        self.highlight_text=text
        self.highlight_rects=rects
    end
    return changed
end

-- Invalidate cached coordinates when the widget's content is replaced or freed.
for _, name in ipairs({"setContent","setRawContent","free"}) do
    local original=Html[name]
    if type(original)=="function" then
        Html[name]=function(self,...)
            cache[self]=nil
            drop_retained(self)
            self._fs_active_view=nil
            drop_clean()
            return original(self,...)
        end
    end
end
    Html._fs_char_selection=true
end

-- Share the actual glyph line geometry with the offset module; never overwrite native page_boxes.
function M.rows(widget)
    local v=retained(widget)
    if v then return v.rows end
    local entry=cache[widget]
    if entry and entry.doc==widget.document and entry.page==widget.page_number then
        return entry.lines
    end
end

function M.attach(widget,kind)
    if not in_dictionary(widget,kind) then return end
    if kind=="html" then
        attach_html(widget)
        local d=widget.dialog
        local scroll=d.text_widget or d.shw_widget
        if scroll and scroll.htmlbox_widget==widget and not scroll._fs_retained_scroll then
            scroll._fs_retained_scroll=true
            local base_ratio=scroll.getCurrentRatio
            if type(base_ratio)=='function' then
                function scroll:getCurrentRatio(...)
                    local v=retained(self.htmlbox_widget)
                    if v then return v.offset/(v.h*self.htmlbox_widget.page_count) end
                    return base_ratio(self,...)
                end
            end
            local base_bar=scroll._updateScrollBar
            if type(base_bar)=='function' then
                function scroll:_updateScrollBar(draw,...)
                    local w=self.htmlbox_widget
                    local v=retained(w)
                    if not v then return base_bar(self,draw,...) end
                    local total=w.page_count*v.h
                    local lo,hi=v.offset/total,math.min(1,(v.offset+v.h)/total)
                    if self.v_scroll_bar then self.v_scroll_bar:set(lo,hi) end
                    if self.scroll_callback then self.scroll_callback(lo,hi) end
                    if draw then require('ui/uimanager'):setDirty(self.dialog or self,'ui',self.dimen) end
                end
            end
            -- Deliberate ordinary navigation returns to native pages. Up from
            -- a fractional page reveals its top instead of skipping a page.
            local base_scroll=scroll.scrollText
            local function goto_page(self,p)
                local w=self.htmlbox_widget
                w:setPageNumber(p);w:freeBb();self:_updateScrollBar()
                require('ui/uimanager'):setDirty(self.dialog or self,'ui',self.dimen)
            end
            if type(base_scroll)=='function' then
                function scroll:scrollText(dir,...)
                    local w=self.htmlbox_widget
                    local v=retained(w)
                    if v and dir~=0 then
                        local p=dir<0 and math.max(1,w.page_number-(v.offset%v.h==0 and 1 or 0))
                            or math.min(w.page_count,w.page_number+1)
                        if dir>0 and p==w.page_number then return end
                        return goto_page(self,p)
                    end
                    return base_scroll(self,dir,...)
                end
            end
            local base_up=scroll.onScrollUp
            if type(base_up)=='function' then
                function scroll:onScrollUp(...)
                    local v=retained(self.htmlbox_widget)
                    if v and v.offset>0 then self:scrollText(-1);return true end
                    return base_up(self,...)
                end
            end
            local base_to=scroll.scrollToRatio
            if type(base_to)=='function' then
                function scroll:scrollToRatio(ratio,...)
                    local w=self.htmlbox_widget
                    local v=retained(w)
                    if v then
                        if math.abs(ratio-v.offset/(v.h*w.page_count))<1e-7 then return end
                        return goto_page(self,math.min(w.page_count,1+math.floor(w.page_count*math.max(0,math.min(1,ratio)))))
                    end
                    return base_to(self,ratio,...)
                end
            end
        end
    else attach_text(widget) end
end

-- After native release, the two endpoints may be adjusted independently.
-- HTML uses exactly the same extraction map. Text uses actual shaped glyphs.
function M.handle_spec(widget,kind,callback,original)
    if not in_dictionary(widget,kind) or not widget.dimen then return end
    local dialog=widget.dialog
    local doc,page=widget.document,widget.page_number
    local expected_page=page
    local initial_w,initial_h=widget.dimen.w,widget.dimen.h
    local lines=widget.vertical_string_list
    local content=widget.text
    local current=original
    local member=kind=='html' and 'htmlbox_widget' or 'text_widget'
    local scroll=dialog.text_widget
    if not scroll or scroll[member]~=widget then scroll=kind=='html' and dialog.shw_widget or dialog.stw_widget end
    local function valid()
        return in_dictionary(widget,kind) and widget.dialog==dialog
            and not dialog._dict_position_lock_v4_closed
            and widget.document==doc and widget.vertical_string_list==lines and widget.text==content
            and widget.dimen and widget.dimen.w==initial_w and widget.dimen.h==initial_h
            and (kind~='html' or widget.page_number==expected_page)
    end
    local kindle=ok_device and type(Device.isKindle)=='function' and Device:isKindle()
    local visible_start,visible_finish=true,true
    local function boxes()
        if not valid() then return end
        local rects=widget.highlight_rects
        if not rects or #rects==0 then return end
        local function absolute(r)
            if kind~='html' then return {x=r.x+widget.dimen.x,y=r.y+widget.dimen.y,w=r.w,h=r.h} end
            local top,bot=math.max(0,r.y),math.min(widget.dimen.h,r.y+r.h)
            if bot<=top then return end
            return {x=r.x+widget.dimen.x,y=top+widget.dimen.y,w=r.w,h=bot-top}
        end
        return visible_start and absolute(rects[1]) or nil,visible_finish and absolute(rects[#rects]) or nil
    end
    local spec={valid=valid,boxes=boxes, dictionary_parent=dialog,
        cancel=function()
            dialog._flipside_selected_meaning=nil
            dialog._flipside_selected_dict=nil
            if widget:clearHighlight() then
                if kindle and kind=='html' and widget.freeBb then widget:freeBb()
                elseif kindle and kind=='text' and widget._updateLayout then widget:_updateLayout(false)
                elseif widget.redrawHighlight then widget:redrawHighlight() end
            end
        end,
        confirm=function() callback(current.text,current.duration,current.lo,current.hi,current.source) end}
    local function inside(p,d)
        return p and d and d.x and d.y and d.w and d.h
            and p.x>=d.x and p.x<d.x+d.w and p.y>=d.y and p.y<d.y+d.h
    end
    spec.canBrowseAt=function(pos) return inside(pos,widget.dimen) end
    local function find_action_button(id)
        local buttons=dialog.button_table
        return buttons and ((buttons.getButtonById and buttons:getButtonById(id))
            or (buttons.button_by_id and buttons.button_by_id[id]))
    end
    spec.actionAt=function(pos)
        local button=find_action_button('flipside_save_selected_meaning')
        if button and button.enabled~=false and inside(pos,button.dimen) then return 'save' end
        button=find_action_button('flipside')
        if button and button.enabled~=false and type(button.callback)=='function'
                and inside(pos,button.dimen) then return 'flipside' end
    end
    spec.flipside=function()
        -- The overlay has closed. Dispatch just this explicitly tapped
        -- button, never replay a general gesture to the underlying book.
        local UI=require('ui/uimanager')
        if dialog._dict_position_lock_v4_closed
                or (UI.isWidgetShown and not UI:isWidgetShown(dialog)) then return end
        local button=find_action_button('flipside')
        if button and button.enabled~=false and type(button.callback)=='function' then
            return button.callback()
        end
    end
    spec.save=function() return require('flipside_saved_meanings').saveSelectionFromHandles(dialog,current.text) end
    spec.lookupAt=function(pos)
        -- Preserve explicit nested lookup in OFF mode without adding a button.
        if not dialog._flipside_native_lookup or dialog.lookupDictionaryOrWikipedia~=dialog._flipside_native_lookup then return false end
        for _,r in ipairs(widget.highlight_rects or {}) do
            if inside(pos,{x=r.x+widget.dimen.x,y=r.y+widget.dimen.y,w=r.w,h=r.h}) then return true end
        end
        return false
    end
    spec.error=function(err) warn_once('handle-scroll',tostring(err)) end
    -- Local screen rectangle for Kindle e-ink refresh. Include scrollbar,
    -- both handles and their old/new positions, without refreshing the book.
    spec.refreshRegion=function()
        local d=(scroll and scroll.dimen) or widget.dimen
        -- Scroll viewport contains the text and its scrollbar; handles are
        -- covered independently by their old and new bounds.
        local pad=2
        if not d or not d.x or not d.y or not d.w or not d.h then return end
        local x,y=math.max(0,d.x-pad),math.max(0,d.y-pad)
        local right=math.min(Device.screen:getWidth(),d.x+d.w+pad)
        local bottom=math.min(Device.screen:getHeight(),d.y+d.h+pad)
        return Geom:new{x=x,y=y,w=right-x,h=bottom-y}
    end
    local viewport_generation=0
    spec.refreshOwner=function(region)
        local d=dialog.dict_frame and dialog.dict_frame.dimen
        if region and d and region.x>=d.x and region.y>=d.y
                and region.x+region.w<=d.x+d.w and region.y+region.h<=d.y+d.h then
            local UI=require('ui/uimanager')
            if UI.isWidgetShown and UI:isWidgetShown(dialog) then return dialog end
        end
        return 'all'
    end
    spec.refreshSnapshot=function()
        local d=widget.dimen
        local rects={}
        if d then
            for _,r in ipairs(widget.highlight_rects or {}) do
                local x,y=math.max(0,math.floor(r.x)),math.max(0,math.floor(r.y))
                local right,bottom=math.min(d.w,math.ceil(r.x+r.w)),math.min(d.h,math.ceil(r.y+r.h))
                if right>x and bottom>y then
                    local pad=2
                    local sx,sy=math.max(0,d.x+x-pad),math.max(0,d.y+y-pad)
                    local ex=math.min(Device.screen:getWidth(),d.x+right+pad)
                    local ey=math.min(Device.screen:getHeight(),d.y+bottom+pad)
                    if ex>sx and ey>sy then rects[#rects+1]=Geom:new{x=sx,y=sy,w=ex-sx,h=ey-sy} end
                end
            end
        end
        return viewport_generation,rects
    end
    spec.onOpen=function()
        if widget.unscheduleClearHighlightAndRedraw then widget:unscheduleClearHighlightAndRedraw() end
    end
    -- Detect the actual first/last visible text row AND the real finger.
    -- The handle is below its text row, so the corrected y alone misses the edge.
    local function edge(pos,raw,top,bottom,top_h,bottom_h)
        if not raw then raw=pos end
        local d=widget.dimen
        local y,ry=pos.y-d.y,raw.y-d.y
        -- Use the whole outer half-row as an edge band. A finger/handle
        -- may be above or below the text cursor because of touch offset.
        -- The text endpoint must also be close to the relevant edge.
        if ry<=top+top_h*0.65 and y<=top+top_h*0.75 then return -1 end
        if ry>=bottom-bottom_h*0.55 and y>=bottom-bottom_h*0.95 then return 1 end
        return 0
    end
    if kind=='html' then
        local rows=get_lines(widget)
        local idx=widget._fs_handle_indices
        if not rows or not idx then return end
        local old_view=retained(widget)
        local maps={[page]=rows}
        if old_view then
            maps={}
            for p,r in pairs(old_view.maps) do maps[p]=r end
        end
        local function endpoint(li,gi)
            local row=rows[li]
            return {p=row._fs_page or page,l=row._fs_line or li,g=gi}
        end
        local a=endpoint(idx[1],idx[2])
        local b=endpoint(idx[3],idx[4])
        local function before(x,y)
            return x.p<y.p or (x.p==y.p and (x.l<y.l or (x.l==y.l and x.g<y.g)))
        end
        local function same(x,y) return x.p==y.p and x.l==y.l and x.g==y.g end
        local function rows_at(p)
            if maps[p] then return maps[p] end
            if p==widget.page_number and not old_view then maps[p]=get_lines(widget);return maps[p] end
            local ok,native=pcall(doc.openPage,doc,p)
            if not ok or not native then return end
            local success,result=pcall(extract,native)
            local closed=pcall(native.close,native)
            if success and closed then maps[p]=result;return result end
        end
        local height=math.floor(widget.dimen.h)
        local initial_offset=old_view and old_view.offset or (page-1)*height
        local offset=initial_offset
        local custom=old_view~=nil
        local bitmaps={}
        local composed,prepare_view
        local base_view,base_offset
        local session_painted=false
        local function drop_composed()
            if widget._fs_active_view and widget._fs_active_view.bb==composed then widget._fs_active_view=nil end
            if composed then pcall(composed.free,composed);composed=nil end
        end
        local function drop_base()
            if base_view then pcall(base_view.free,base_view);base_view=nil;base_offset=nil end
        end
        local function free_bitmaps(keep)
            if not keep then drop_base() end
            for p,bb in pairs(bitmaps) do
                if not keep or not keep[p] then pcall(bb.free,bb);bitmaps[p]=nil end
            end
        end
        -- MuPDF font metrics may extend above/below the physical page (IPA,
        -- fallback fonts, accents). Such rows are visible and selectable.
        -- Clip to the native page first, then to the temporary viewport.
        local function row_bounds(p,r,off)
            local base=(p-1)*height-off
            return base+math.max(0,r.y0),base+math.min(height,r.y1)
        end
        local function bounds_at(off,whole_rows)
            local visible={}
            local first=math.max(1,math.floor(off/height)+1)
            local last=math.min(widget.page_count,math.floor((off+height-1)/height)+1)
            for p=first,last do
                for i,r in ipairs(rows_at(p) or {}) do
                    local y0,y1=row_bounds(p,r,off)
                    local top,bot=math.max(0,y0),math.min(height,y1)
                    if bot>top and (not whole_rows or (y0>=-0.5 and y1<=height+0.5)) then
                        visible[#visible+1]={p=p,l=i,row=r,y0=top,y1=bot}
                    end
                end
            end
            return visible
        end
        local full_pages={}
        local function page_selection(p)
            if p<a.p or p>b.p then return '',{} end
            local r=rows_at(p)
            if not r or #r==0 then return '',{} end
            if p>a.p and p<b.p then
                local c=full_pages[p]
                if not c then
                    local t,rects=selection_range(r,1,1,#r,#r[#r])
                    c={t,rects};full_pages[p]=c
                end
                return c[1],c[2]
            end
            return selection_range(r,p==a.p and a.l or 1,p==a.p and a.g or 1,
                p==b.p and b.l or #r,p==b.p and b.g or #r[#r])
        end
        local function render()
            local chunks={}
            for n=a.p,b.p do
                if not rows_at(n) then return false end
                local text=page_selection(n)
                if text~='' then chunks[#chunks+1]=text end
            end
            local new_text=table.concat(chunks,' ')
            if new_text=='' then return false end
            local rects={}
            local view_offset=custom and offset or (widget.page_number-1)*height
            local first=math.floor(view_offset/height)+1
            local last=math.min(widget.page_count,math.floor((view_offset+height-1)/height)+1)
            for p=first,last do
                local _,r=page_selection(p)
                for _,box in ipairs(r) do
                    local origin=(p-1)*height-view_offset
                    local top=math.max(0,origin+math.max(0,box.y))
                    local bot=math.min(height,origin+math.min(height,box.y+box.h))
                    if bot>top then rects[#rects+1]=Geom:new{x=box.x,y=top,w=box.w,h=bot-top} end
                end
            end
            local function visible(e)
                local r=rows_at(e.p)[e.l]
                local y0,y1=row_bounds(e.p,r,view_offset)
                return math.min(height,y1)>math.max(0,y0)
            end
            if custom then
                local ok,newbb=pcall(prepare_view,view_offset,rects)
                if not ok or not newbb then
                    warn_once('viewport-compose',tostring(newbb));return false
                end
                drop_composed();composed=newbb;session_painted=true
                if widget._fs_active_paint then widget._fs_active_view={doc=doc,w=widget.dimen.w,h=height,bb=composed} end
            end
            current.text=new_text
            visible_start=visible(a);visible_finish=visible(b)
            widget.highlight_text=current.text;widget.highlight_rects=rects
            widget._fs_handle_indices=nil
            if not custom then
                if kindle and widget.freeBb then widget:freeBb() else widget:redrawHighlight() end
            end
            return true
        end
        local function endpoint_at(pos,old,force)
            local visible=bounds_at(offset)
            if #visible==0 then return end
            local y=pos.y-widget.dimen.y
            local best,dist
            for _,v in ipairs(visible) do
                local d=math.max(v.y0-y,y-v.y1,0)*1000+math.abs(y-(v.y0+v.y1)/2)
                if not dist or d<dist then best,dist=v,d end
            end
            if kindle and old and not force and (best.p~=old.p or best.l~=old.l) then
                local oy=(best.y0+best.y1)/2
                for _,v in ipairs(visible) do
                    if v.p==old.p and v.l==old.l then
                        local cy=(v.y0+v.y1)/2
                        if sticky_row(y,cy,oy,math.abs(oy-cy)) then best=v end
                        break
                    end
                end
            end
            local g=cell_hit(best.row.cells,pos.x-widget.dimen.x)
            if g then return {p=best.p,l=best.l,g=g} end
        end
        spec.dragPoint=function(side)
            local e=side=='start' and a or b
            local row=rows_at(e.p)[e.l]
            local glyph=row and row[e.g]
            if not glyph then return end
            local y0,y1=row_bounds(e.p,row,offset)
            local top,bot=math.max(0,y0),math.min(height,y1)
            if bot<=top then return end
            return {x=widget.dimen.x+(glyph.x0+glyph.x1)/2,
                y=widget.dimen.y+(top+bot)/2}
        end
        spec.adjust=function(side,pos,force)
            local e=endpoint_at(pos,side=='start' and a or b,force)
            if not e then return false end
            local olda,oldb=a,b
            if side=='start' then a=before(b,e) and b or e
            else b=before(e,a) and a or e end
            if not force and same(a,olda) and same(b,oldb) then return false end
            if render() then return true end
            a,b=olda,oldb;return false
        end
        spec.edge=function(pos,raw)
            local v=bounds_at(offset)
            if #v==0 then return 0 end
            return edge(pos,raw,v[1].y0,v[#v].y1,v[1].y1-v[1].y0,v[#v].y1-v[#v].y0)
        end
        local function next_offset(dir)
            local v=bounds_at(offset)
            if #v==0 then return end
            local first=v[1]
            local p,l=first.p,first.l
            if dir>0 then
                -- Move the viewport by one visual line, not a whole MuPDF page.
                l=l+1
                while p<=widget.page_count do
                    local r=rows_at(p)
                    if r and r[l] then break end
                    p=p+1;l=1
                end
            else
                -- A partially clipped preceding line should be revealed first.
                local top=row_bounds(p,first.row,offset)
                if top>=-0.5 then l=l-1 end
                while p>=1 do
                    local r=rows_at(p)
                    if r and r[l] then break end
                    p=p-1
                    if p>=1 then l=#(rows_at(p) or {}) end
                end
            end
            if p<1 then
                if dir<0 and offset>0 then return 0 end
                return
            end
            if p>widget.page_count then return end
            local maxoff=(widget.page_count-1)*height
            local candidate
            while p>=1 and p<=widget.page_count do
                local r=rows_at(p) or {}
                local row=r[l]
                if row then
                    local n=math.max(0,math.min(maxoff,math.floor((p-1)*height+math.max(0,row.y0))))
                    if (dir>0 and n>offset) or (dir<0 and n<offset) then candidate=n;break end
                    l=l+dir
                elseif dir>0 then p=p+1;l=1
                else p=p-1;l=#(p>=1 and rows_at(p) or {}) end
            end
            if not candidate then
                if dir<0 and offset>0 then return 0 end
                return
            end
            -- Stop once the last real line is visible, leaving no blank-only scroll.
            if dir>0 then
                local tail=v[#v];local tailrows=rows_at(tail.p)
                if tail.p==widget.page_count and tail.l==#tailrows then
                    local _,bottom=row_bounds(tail.p,tail.row,offset)
                    if bottom<=height+0.5 then return end
                end
            end
            if (dir>0 and candidate<=offset) or (dir<0 and candidate>=offset) then return end
            return candidate
        end
        spec.canScroll=function(side,dir)
            local off=next_offset(dir)
            if not off then return false end
            local v=bounds_at(off)
            if #v==0 then return false end
            -- Only stop if the entire new viewport would pass the fixed end.
            -- A contraction may legitimately land on the anchor row itself.
            local first,last=v[1],v[#v]
            local left={p=first.p,l=first.l,g=1}
            local right={p=last.p,l=last.l,g=#last.row}
            return not ((side=='start' and dir>0 and before(b,left))
                or (side=='finish' and dir<0 and before(right,a)))
        end
        local function update_bar()
            local bar=scroll and scroll.v_scroll_bar
            if bar and bar.set then
                local total=widget.page_count*height
                bar:set(offset/total,math.min(1,(offset+height)/total))
            end
        end
        local function raw_page(p)
            if bitmaps[p] then return bitmaps[p] end
            local native=doc:openPage(p)
            if not native then error('cannot open dictionary page') end
            local ok,bb=pcall(function()
                local dc=require('ffi/drawcontext').new()
                if doc.setColorRendering then doc:setColorRendering(Device.screen:isColorEnabled()) end
                return native:draw_new(dc,widget.dimen.w,height,0,0)
            end)
            pcall(native.close,native)
            if not ok or not bb then error('dictionary page rendering failed: '..tostring(bb)) end
            bitmaps[p]=bb;return bb
        end
        prepare_view=function(off,rects)
            if not base_view or base_offset~=off then
                local first=math.floor(off/height)+1
                local last=math.min(widget.page_count,math.floor((off+height-1)/height)+1)
                local clean=raw_page(first):copy()
                local ok,err=pcall(function()
                    for p=first,last do
                        local raw=raw_page(p)
                        local top=math.max(0,off-(p-1)*height)
                        local y=math.max(0,(p-1)*height-off)
                        local len=math.min(height-y,height-top)
                        if len>0 then clean:blitFrom(raw,0,y,0,top,widget.dimen.w,len) end
                    end
                end)
                if not ok then pcall(clean.free,clean);error(err) end
                drop_base();base_view,base_offset=clean,off
            end
            local out=base_view:copy()
            local ok,err=pcall(function()
                for _,r in ipairs(rects) do
                    local x,y=math.max(0,math.floor(r.x)),math.max(0,math.floor(r.y))
                    local w,h=math.min(widget.dimen.w,math.ceil(r.x+r.w))-x,math.min(height,math.ceil(r.y+r.h))-y
                    if w>0 and h>0 then out:darkenRect(x,y,w,h,widget.highlight_lighten_factor) end
                end
            end)
            if not ok then pcall(out.free,out);error(err) end
            return out
        end
        spec.paint=function(bb)
            if not custom or not valid() or not session_painted or widget._fs_active_paint then return end
            local d=widget.dimen
            if composed then bb:blitFrom(composed,d.x,d.y,0,0,d.w,height) end
        end
        spec.scroll=function(side,dir,pos)
            if not spec.canScroll(side,dir) then return false end
            local off=next_offset(dir)
            local v=bounds_at(off,true)
            if #v==0 then v=bounds_at(off) end
            local target=dir>0 and v[#v] or v[1]
            local keep={}
            local first=math.floor(off/height)+1
            local last=math.min(widget.page_count,math.floor((off+height-1)/height)+1)
            for p=first,last do raw_page(p);keep[p]=true end
            local oldoff,oldcustom=offset,custom
            offset=off;custom=true
            local ok=spec.adjust(side,{x=pos.x,y=widget.dimen.y+(target.y0+target.y1)/2},true)
            if not ok then
                offset=oldoff;custom=oldcustom
                local previous={}
                for p=math.floor(oldoff/height)+1,math.min(widget.page_count,math.floor((oldoff+height-1)/height)+1) do previous[p]=true end
                free_bitmaps(previous)
                return false
            end
            free_bitmaps(keep);update_bar()
            viewport_generation=viewport_generation+1
            return true
        end
        if kindle then
            spec.browse=function(dir)
                if not valid() then return false end
                local oldoff,oldcustom=offset,custom
                for _=1,3 do
                    local off=next_offset(dir)
                    if not off then break end
                    offset=off
                end
                if offset==oldoff then return false end
                custom=true
                local ok,changed=pcall(render)
                if not ok or not changed then
                    offset=oldoff;custom=oldcustom
                    if not ok then spec.error(changed) end
                    return false
                end
                local keep={}
                for p=math.floor(offset/height)+1,math.min(widget.page_count,math.floor((offset+height-1)/height)+1) do keep[p]=true end
                free_bitmaps(keep);update_bar()
                viewport_generation=viewport_generation+1
                return true
            end
        end
        spec.release=function(keep)
            if not custom or not valid() then drop_composed();free_bitmaps();return end
            local p=math.min(widget.page_count,math.floor(offset/height)+1)
            local projected={}
            for _,v in ipairs(bounds_at(offset)) do
                local r={}
                for k,g in pairs(v.row) do r[k]=g end
                r.y0,r.y1=v.y0,v.y1
                r._fs_page,r._fs_line=v.p,v.l
                projected[#projected+1]=r
            end
            local clean_view
            if base_view and base_offset==offset then
                clean_view=base_view;base_view=nil;base_offset=nil
            elseif old_view and old_view.offset==offset then
                -- Nothing moved since opening: reuse its existing clean bitmap.
                clean_view=old_view.bb;old_view.bb=nil
            else
                local ok,result=pcall(prepare_view,offset,{})
                if ok then clean_view=result end
                if not clean_view then
                    drop_composed();free_bitmaps()
                    warn_once('retain-viewport',tostring(result))
                    return
                end
            end
            -- Keep only visible page maps; other pages can be loaded on demand.
            local view_maps={}
            for _,r in ipairs(projected) do view_maps[r._fs_page]=maps[r._fs_page] end
            drop_retained(widget)
            expected_page=p
            if widget.setPageNumber then widget:setPageNumber(p) else widget.page_number=p end
            widget._fs_retained_view={doc=doc,page=p,w=widget.dimen.w,h=height,
                offset=offset,rows=projected,maps=view_maps,bb=clean_view}
            widget.hold_start_pos=nil;widget.hold_end_pos=nil
            widget.highlight_text=nil;widget.highlight_rects=nil;widget._fs_handle_indices=nil
            if widget.freeBb then widget:freeBb() end
            if scroll and scroll.v_scroll_bar then update_bar() end
            custom=false
            drop_composed();free_bitmaps()
        end
    else
        local lo,hi=original.lo or widget.highlight_start_idx,original.hi or widget.highlight_end_idx
        local shaped=widget.use_xtext and widget._xtext
        if type(lo)~='number' or type(hi)~='number' or not lines then return end
        local function visible_lines()
            local first=widget.virtual_line_num or 1
            return first,math.min(#lines,first+(widget.lines_per_page or #lines)-1)
        end
        local function render()
            local first,last=visible_lines()
            local text=shaped and widget._xtext:getText(lo,hi) or table.concat(widget.charlist,'',lo,hi)
            if not text or text=='' then return false end
            local rects=shaped and widget:getXtextHighlightRects(lo,hi,first,last)
                or widget:getNonXtextHighlightRects(lo,hi,first,last)
            if not rects then return false end
            local firstidx=lines[first].offset or 1
            local lastidx=(lines[last+1] and lines[last+1].offset and lines[last+1].offset-1)
                or lines[last].end_offset or (shaped and #widget._xtext or #widget.charlist)
            visible_start=lo>=firstidx and lo<=lastidx
            visible_finish=hi>=firstidx and hi<=lastidx
            current.text=text;current.lo=lo;current.hi=hi
            widget.highlight_start_idx=lo;widget.highlight_end_idx=hi;widget.highlight_rects=rects
            widget.highlight_start_line=first;widget.highlight_end_line=last
            if kindle and widget._updateLayout then widget:_updateLayout(false) else widget:redrawHighlight() end
            return true
        end
        spec.dragPoint=function(side)
            local index=side=='start' and lo or hi
            local first,last=visible_lines()
            for n=first,last do
                local map=plain_map(widget,lines[n],shaped)
                for _,g in ipairs(map and map.glyphs or {}) do
                    if g.index==index then return {x=widget.dimen.x+(g.x0+g.x1)/2,
                        y=widget.dimen.y+(n-first+0.5)*widget.line_height_px} end
                end
            end
        end
        spec.adjust=function(side,pos,force)
            local first,last=visible_lines()
            local y=math.max(0,math.min(pos.y-widget.dimen.y,(last-first+1)*widget.line_height_px-1))
            if kindle and not force then
                local old=side=='start' and lo or hi
                local h=widget.line_height_px
                for n=first,last do
                    local nextline=lines[n+1]
                    local endidx=nextline and nextline.offset and nextline.offset-1 or lines[n].end_offset or math.huge
                    if old>=(lines[n].offset or 1) and old<=endidx then
                        local cy=(n-first+0.5)*h
                        local ny=(math.floor(y/h)+0.5)*h
                        if sticky_row(y,cy,ny,math.abs(ny-cy)) then y=cy end
                        break
                    end
                end
            end
            local j=hit_glyph(widget,pos.x-widget.dimen.x,y,shaped)
            if not j then return false end
            local a,b=lo,hi
            if side=='start' then a=math.min(j,b) else b=math.max(j,a) end
            if not force and a==lo and b==hi then return false end
            local oldlo,oldhi=lo,hi;lo,hi=a,b
            if render() then return true end
            lo,hi=oldlo,oldhi;return false
        end
        spec.edge=function(pos,raw)
            local first,last=visible_lines()
            local h=widget.line_height_px
            if not h or h<=0 then return 0 end
            return edge(pos,raw,0,(last-first+1)*h,h,h)
        end
        spec.canScroll=function(side,dir)
            local first,last=visible_lines()
            if not scroll or not scroll.updateScrollBar or not widget.scrollLines then return false end
            if (dir<0 and first<=1) or (dir>0 and last>=#lines) then return false end
            if dir>0 and side=='start' and lines[first+1] and (lines[first+1].offset or 0)>hi then return false end
            if dir<0 and side=='finish' then
                local newlast=math.min(#lines,first-1+(widget.lines_per_page or #lines)-1)
                local nextline=lines[newlast+1]
                if nextline and (nextline.offset or math.huge)<=lo then return false end
            end
            return true
        end
        if kindle then
            spec.browse=function(dir)
                if not valid() or not widget.scrollLines then return false end
                local first,last=visible_lines()
                if (dir<0 and first<=1) or (dir>0 and last>=#lines) then return false end
                local target=math.max(1,math.min(math.max(1,#lines-(widget.lines_per_page or #lines)+1),first+dir*3))
                if target==first then return false end
                widget:scrollLines(target-first)
                if widget.virtual_line_num==first then return false end
                if not render() then return false end
                viewport_generation=viewport_generation+1
                if scroll and widget.getVisibleHeightRatios and scroll.v_scroll_bar and scroll.v_scroll_bar.set then
                    local low,high=widget:getVisibleHeightRatios()
                    scroll.prev_low,scroll.prev_high=low,high
                    scroll.v_scroll_bar:set(low,high)
                    if scroll.scroll_callback then scroll.scroll_callback(low,high) end
                end
                return true
            end
        end
        spec.scroll=function(side,dir,pos)
            local first,last=visible_lines()
            if not scroll or not scroll.updateScrollBar or not widget.scrollLines then return false end
            if (dir<0 and first<=1) or (dir>0 and last>=#lines) then return false end
            -- Do not scroll past the fixed endpoint when contracting a range.
            if dir>0 and side=='start' and lines[first+1] and (lines[first+1].offset or 0)>hi then return false end
            if dir<0 and side=='finish' then
                local newlast=math.min(#lines,first-1+(widget.lines_per_page or #lines)-1)
                local nextline=lines[newlast+1]
                if nextline and (nextline.offset or math.huge)<=lo then return false end
            end
            -- scrollLines() renders the next single line, unlike scrollDown().
            widget:scrollLines(dir)
            if widget.virtual_line_num==first then return false end
            viewport_generation=viewport_generation+1
            if kindle and widget.getVisibleHeightRatios and scroll.v_scroll_bar and scroll.v_scroll_bar.set then
                local low,high=widget:getVisibleHeightRatios()
                if low~=scroll.prev_low or high~=scroll.prev_high then
                    scroll.prev_low,scroll.prev_high=low,high
                    scroll.v_scroll_bar:set(low,high)
                    if scroll.scroll_callback then scroll.scroll_callback(low,high) end
                end
            else scroll:updateScrollBar(not kindle) end
            local nf,nl=visible_lines()
            local y=dir>0 and (nl-nf+0.5)*widget.line_height_px or widget.line_height_px/2
            if not spec.adjust(side,{x=pos.x,y=widget.dimen.y+y},true) then render() end
            return true
        end
    end
    return spec
end

-- Transfer the original long-press drag to the same selection session that
-- normally opens after release. Preserve the already selected text and anchor.
function M.initial_handle_spec(widget,kind,callback)
    if not widget.hold_start_pos or not widget.hold_end_pos then return end
    local original={duration=0}
    local side='finish'
    if kind=='html' then
        local a,b=widget.hold_start_pos,widget.hold_end_pos
        local rows=get_lines(widget)
        if not rows then return end
        local l0,g0=hit(rows,a);local l1,g1=hit(rows,b)
        if not l0 or not l1 or not g0 or not g1 then return end
        if l1<l0 or (l1==l0 and g1<g0) then side='start' end
        original.text=widget.highlight_text
    else
        local a,b=widget.hold_start_pos,widget.hold_end_pos
        local shaped=widget.use_xtext and widget._xtext
        local i=hit_glyph(widget,a.x,a.y,shaped)
        local j=hit_glyph(widget,b.x,b.y,shaped)
        if not i or not j then return end
        if j<i then side='start' end
        original.lo,original.hi=widget.highlight_start_idx,widget.highlight_end_idx
        if not original.lo or not original.hi then return end
        original.text=shaped and widget._xtext:getText(original.lo,original.hi)
            or table.concat(widget.charlist,'',original.lo,original.hi)
    end
    if type(original.text)~='string' or original.text=='' then return end
    return M.handle_spec(widget,kind,callback,original),side
end

return M
