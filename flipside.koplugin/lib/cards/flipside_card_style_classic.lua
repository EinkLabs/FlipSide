-- FlipSide: Classic / black header.
-- Independent card frame inspired by the supplied reference image.
-- Shares EXACTLY the Technical / circuit outer frame geometry, without
-- changing that renderer, review actions, input gestures or other templates.
-- No native drawing/font shaping is performed on a touch callback.
local BB = require("ffi/blitbuffer")
local Device = require("device")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local Screen = Device.screen
local M = {}
local BLACK, WHITE = BB.COLOR_BLACK, BB.COLOR_WHITE

local function scale(n)
    return math.max(1, Screen:scaleBySize(n))
end
local function iround(n)
    return math.floor(n + 0.5)
end
local function rect(bb, x, y, w, h, color)
    w, h = math.floor(w + 0.5), math.floor(h + 0.5)
    if w > 0 and h > 0 then
        bb:paintRect(iround(x), iround(y), w, h, color or BLACK)
    end
end

-- Byte-for-byte equivalent bounds formula to Circuit.makeScene().
-- Consequently this card is precisely as wide/high as Technical / circuit
-- for any given screen size, content height and KOReader scale.
local function frameGeometry(width, height, margin, content_height)
    local side = math.max(scale(15), iround(margin * 0.76))
    local fw = width - 2 * side
    local frame_gap = math.min(scale(24), math.max(scale(15), iround(height * 0.04)))
    local avail_h = height - 2 * frame_gap
    if fw < scale(200) or avail_h < scale(260) then return nil end
    local natural_h = iround(fw * 0.93)
    local minimum_h = math.max(natural_h, content_height + scale(116))
    local fh = math.min(avail_h, minimum_h)
    if fh < scale(240) then return nil end
    return {
        x = iround((width - fw) / 2),
        y = iround((height - fh) / 2),
        w = fw,
        h = fh,
    }
end

-- Coverage-based corners. Only the small curved quadrants are sampled;
-- straight rails remain crisp integer rectangles. No temporary buffers or
-- comparisons of native FFI color objects. Cached for the life of the module.
local shades = {[0]=WHITE, [15]=BLACK}
for i=1,14 do
    local ok,c=pcall(function() return BB.Color8(255-i*17) end)
    shades[i]=ok and c or (i>=8 and BLACK or WHITE)
end
local SAMPLES=8
local function shade(coverage)
    return math.max(0,math.min(15,iround(coverage*15)))
end
local function cornerCoverage(px,py,r,pen,filled)
    local outer,inner=0,0
    local rr,ri=r*r,math.max(0,r-pen)^2
    for sy=0,SAMPLES-1 do
        local yy=py+(sy+0.5)/SAMPLES
        local dy=r-yy
        for sx=0,SAMPLES-1 do
            local xx=px+(sx+0.5)/SAMPLES
            local dx=r-xx
            local d=dx*dx+dy*dy
            if d<=rr then outer=outer+1 end
            if not filled and xx>=pen and yy>=pen and d<=ri then inner=inner+1 end
        end
    end
    return shade((outer-inner)/(SAMPLES*SAMPLES))
end
local corner_cache={}
local corner_cache_size=0
local function cornerRuns(r,pen,filled,extent,clear)
    local key=table.concat({r,pen,filled and 1 or 0,extent,clear and 1 or 0},':')
    if corner_cache[key] then return corner_cache[key] end
    local runs={}
    for y=0,extent-1 do
        local last,start=nil,0
        for x=0,extent do
            local n
            if x<extent then
                if x<r and y<r then n=cornerCoverage(x,y,r,pen,filled)
                elseif filled or x<pen or y<pen then n=15 else n=0 end
            end
            if n~=last then
                if last~=nil and (clear or last>0) then
                    runs[#runs+1]={start,y,x-start,last}
                end
                last,start=n,x
            end
        end
    end
    -- Avoid accumulating arbitrary geometries when switching DPI/orientation.
    if corner_cache_size>=32 then corner_cache={}; corner_cache_size=0 end
    corner_cache[key]=runs
    corner_cache_size=corner_cache_size+1
    return runs
end
local function paintCorner(bb,x,y,w,h,runs,right,bottom)
    for _,run in ipairs(runs) do
        local px,py,len,n=run[1],run[2],run[3],run[4]
        rect(bb,x+(right and w-px-len or px),y+(bottom and h-py-1 or py),len,1,shades[n])
    end
end
local function paintClassicFrame(bb,x,y,w,h,radius,pen,header_h,top,bottom)
    local r=radius
    -- One silhouette for the header and top outline eliminates overlapping
    -- staircases. The lower corners use a concentric inner/outer radius.
    rect(bb,x+r,y,w-2*r,r,BLACK)
    rect(bb,x,y+r,w,header_h-r,BLACK)
    rect(bb,x,y+header_h,pen,h-header_h-r,BLACK)
    rect(bb,x+w-pen,y+header_h,pen,h-header_h-r,BLACK)
    rect(bb,x+r,y+h-pen,w-2*r,pen,BLACK)
    paintCorner(bb,x,y,w,h,top,false,false)
    paintCorner(bb,x,y,w,h,top,true,false)
    paintCorner(bb,x,y,w,h,bottom,false,true)
    paintCorner(bb,x,y,w,h,bottom,true,true)
end

-- Original content is never repositioned or restyled by this frame.
function M.decorateCenter(center,width,height,margin,content_height,progress,
        word_widget,sentence_widget,visible_content,content)
    if not center or type(center.paintTo)~="function" then return center end
    local f=frameGeometry(width,height,margin,content_height)
    if not f then return center end
    local pen=math.max(1,scale(2))
    local radius=math.max(scale(11),math.min(scale(22),math.floor(f.w*.023)))
    -- Keep the black title band at its familiar natural height when the
    -- frame grows for a font-40 paragraph. Otherwise the header itself grows
    -- with the text and steals space from that paragraph.
    local header_h=math.max(scale(30),math.floor(f.w*.106))
    header_h=math.min(header_h,math.floor(f.h*.19))
    local top_corners=cornerRuns(radius,pen,true,radius,false)
    local bottom_corners=cornerRuns(radius,pen,false,radius,false)
    local counter
    if progress and type(progress.text)=="string" and progress.face then
        -- The ordinary progress label can be a full sentence during review
        -- inspection. Try its existing face first, then smaller built-in
        -- sizes, so it never spills over the black header's rounded corners.
        for attempt=1,5 do
            local face=progress.face
            if attempt>1 then
                local ok,f=pcall(Font.getFace,Font,"cfont",math.max(9,17-2*attempt))
                face=ok and f or nil
            end
            if face then
                local ok,item=pcall(TextWidget.new,TextWidget,{
                    text=progress.text,face=face,fgcolor=WHITE,padding=0,
                })
                if ok and item then
                    local good,sz=pcall(item.getSize,item)
                    if good and sz and sz.w<=f.w-2*radius and sz.h<header_h-2*pen then
                        counter=item
                        break
                    end
                    if type(item.free)=="function" then pcall(item.free,item) end
                end
            end
        end
    end
    if counter then
        -- The original gray counter still reserves its identical natural
        -- height, but is painted only once at the top of the black header.
        progress.paintTo=function() end
        local old_free=center.free
        if type(old_free)=="function" then
            center.free=function(self,...)
                if counter then
                    if type(counter.free)=="function" then pcall(counter.free,counter) end
                    counter=nil
                end
                return old_free(self,...)
            end
        end
    end

    -- The top band and rounded bottom corners are excluded vertically;
    -- the straight side rails need only their own clearance.
    local side=pen+scale(6)
    local top=header_h+scale(5)
    local bottom=radius+pen+scale(5)
    center._flipside_meaning_safe={x=f.x+side,y=f.y+top,
        w=f.w-2*side,h=f.h-top-bottom}
    center._flipside_frame_bounds=f
    center._flipside_static_key=table.concat({"classic",f.x,f.y,f.w,f.h,
        header_h,content_height},":")
    if counter then
        center._flipside_counter={
            y=f.y+math.floor((header_h-counter:getSize().h)/2),
            h=counter:getSize().h,w=counter:getSize().w,
        }
    end
    local original=center.paintTo
    center.paintTo=function(widget,bb,x,y)
        -- Paint content first and the immutable outline above it. This
        -- keeps long words from making the rounded border look broken.
        original(widget,bb,x,y)
        paintClassicFrame(bb,x+f.x,y+f.y,f.w,f.h,radius,pen,header_h,top_corners,bottom_corners)
        if counter and not widget._fs_review_hide_counter then
            local cs=counter:getSize()
            counter:paintTo(bb,x+f.x+math.floor((f.w-cs.w)/2),
                y+f.y+math.floor((header_h-cs.h)/2))
        end
    end
    return center
end

-- Classic button styling: solid black negative, outlined white positive.
function M.decorateButton(button, negative)
    local frame = button and button.frame
    if not frame then return button end
    frame.background = negative and BLACK or WHITE
    frame.color = BLACK
    button.background = frame.background
    frame.radius = scale(7)
    if button.label_widget then
        button.label_widget.fgcolor = negative and WHITE or BLACK
    end
    -- The native frame still paints its content and focus/disabled states.
    -- Correct only its corner squares, with the same radius/border and no
    -- changes to padding, child layout, callback or hitbox.
    local original=frame.paintTo
    if type(original)=="function" then
        frame.paintTo=function(widget,bb,x,y)
            original(widget,bb,x,y)
            if widget.dim or widget.invert or widget._focused or button.enabled==false
                or (widget.margin or 0)~=0 or widget.stripe_width then return end
            local sz=widget:getSize()
            local w,h=widget.width or sz.w,widget.height or sz.h
            local pen=widget.bordersize or 0
            local r=math.min(widget.radius or 0,math.floor(w/2),math.floor(h/2))
            if r<=pen or pen<1 then return end
            -- Native background radius can be radius+bordersize. Cover both
            -- footprints so there is no residual second outline.
            local extent=math.min(r+pen,math.floor(w/2),math.floor(h/2))
            local runs=cornerRuns(r,pen,negative,extent,true)
            for _,right in ipairs({false,true}) do
                for _,bottom in ipairs({false,true}) do
                    paintCorner(bb,math.ceil(x),math.ceil(y),math.ceil(w),math.ceil(h),runs,right,bottom)
                end
            end
        end
    end
    return button
end
-- Classic-only version of the shared Delete underline. Its size and
-- position match the original; coverage replaces the stair-step diagonal.
function M.decorateDelete(button)
    if not button or type(button.paintTo)~="function" then return button end
    local original=button.paintTo
    local cached_key,cached_runs
    button.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        local sz=self:getSize()
        local w,h=sz.w,sz.h
        if w<scale(80) or h<scale(12) then return end
        local pen=scale(1)
        local baseline=h-pen
        local left=scale(3)
        local rise=math.max(2,math.min(scale(6),math.floor(h*0.12)))
        local slash=w-scale(9)
        local key=table.concat({w,h,pen,left,rise,slash},':')
        if cached_key~=key then
            local runs={}
            local x0,y0=slash+pen/2,baseline+pen/2
            local x1,y1=x0+math.floor((rise-1)*0.5),y0-rise+1
            local dx,dy=x1-x0,y1-y0
            local length=dx*dx+dy*dy
            local first=math.max(left,slash-pen)
            for py=math.max(0,baseline-rise-pen),h-1 do
                for px=first,math.min(w-1,math.ceil(x1+pen)) do
                    local ink=0
                    for sy=0,SAMPLES-1 do
                        for sx=0,SAMPLES-1 do
                            local xx,yy=px+(sx+0.5)/SAMPLES,py+(sy+0.5)/SAMPLES
                            local t=math.max(0,math.min(1,((xx-x0)*dx+(yy-y0)*dy)/length))
                            local ax,ay=xx-x0-t*dx,yy-y0-t*dy
                            if (xx<slash and yy>=baseline) or ax*ax+ay*ay<=(pen/2)^2 then ink=ink+1 end
                        end
                    end
                    local n=shade(ink/(SAMPLES*SAMPLES))
                    if n>0 then runs[#runs+1]={px,py,n} end
                end
            end
            cached_key,cached_runs=key,runs
        end
        rect(bb,x+left,y+baseline,math.max(0,slash-left-pen),pen,BLACK)
        for _,run in ipairs(cached_runs) do rect(bb,x+run[1],y+run[2],1,1,shades[run[3]]) end
    end
    return button
end
return M
