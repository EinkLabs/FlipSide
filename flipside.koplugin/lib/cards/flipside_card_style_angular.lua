-- FlipSide: Angular / compact. Independent new card style.
-- Frame dimensions are derived from Technical / circuit, but the card is
-- shorter (height ~85% of width) to match the supplied compact reference.
-- No changes to the original Technical / circuit or Geometric / bold modules.
-- All temporary text shaping happens while the card is assembled.
local BB = require("ffi/blitbuffer")
local Device = require("device")
local TextWidget = require("ui/widget/textwidget")
local Buttons = require("lib.cards.flipside_card_buttons")
local Screen = Device.screen
local M = {}
local BLACK, WHITE = BB.COLOR_BLACK, BB.COLOR_WHITE

local function scale(v)
    return math.max(1, Screen:scaleBySize(v))
end
local function iround(v)
    return math.floor(v + 0.5)
end
local function paint(bb,x,y,w,h,color)
    if w > 0 and h > 0 then
        bb:paintRect(iround(x),iround(y),iround(w),iround(h),color or BLACK)
    end
end

-- A single clipped outline. Sample only the four small corner regions;
-- straight edges stay integer-aligned and crisp. The inner diagonal is
-- offset by pen*sqrt(2) for the same perpendicular stroke width as the rails.
-- Use native grayscale paintRect, never compare FFI colors or allocate an
-- alpha buffer. Mirror the same runs into all corners for exact symmetry.
local shades={[0]=WHITE,[15]=BLACK}
for i=1,14 do
    local ok,c=pcall(function() return BB.Color8(255-i*17) end)
    shades[i]=ok and c or (i>=8 and BLACK or WHITE)
end
local SAMPLES=8
local cache,cache_count={},0
local function cornerRuns(cut,pen,solid,extent,clear)
    local key=table.concat({cut,pen,solid and 1 or 0,extent,clear and 1 or 0},':')
    if cache[key] then return cache[key] end
    local runs={}
    local inner_cut=cut+pen*math.sqrt(2)
    for py=0,extent-1 do
        local last,start=nil,0
        for px=0,extent do
            local n
            if px<extent then
                local ink=0
                for sy=0,SAMPLES-1 do for sx=0,SAMPLES-1 do
                    local xx=px+(sx+0.5)/SAMPLES
                    local yy=py+(sy+0.5)/SAMPLES
                    if xx+yy>=cut and (solid or xx<pen or yy<pen or xx+yy<inner_cut) then
                        ink=ink+1
                    end
                end end
                n=iround(15*ink/(SAMPLES*SAMPLES))
            end
            if n~=last then
                if last~=nil and (clear or last>0) then runs[#runs+1]={start,py,px-start,last} end
                last,start=n,px
            end
        end
    end
    if cache_count>=32 then cache,cache_count={},0 end
    cache[key]=runs;cache_count=cache_count+1
    return runs
end
local function corners(bb,x,y,w,h,runs)
    for _,op in ipairs(runs) do
        local a,b,n,c=op[1],op[2],op[3],shades[op[4]]
        paint(bb,x+a,y+b,n,1,c)
        paint(bb,x+w-a-n,y+b,n,1,c)
        paint(bb,x+a,y+h-b-1,n,1,c)
        paint(bb,x+w-a-n,y+h-b-1,n,1,c)
    end
end
local function beveledBorder(bb,x,y,w,h,cut,pen)
    local extent=cut+pen+1
    if extent*2>=math.min(w,h) then return end
    paint(bb,x+extent,y,w-2*extent,pen)
    paint(bb,x+extent,y+h-pen,w-2*extent,pen)
    paint(bb,x,y+extent,pen,h-2*extent)
    paint(bb,x+w-pen,y+extent,pen,h-2*extent)
    corners(bb,x,y,w,h,cornerRuns(cut,pen,false,extent,false))
end

-- The Technical / circuit side and available-height calculations are kept;
-- only the natural aspect ratio changes to match the user's reference image
-- (roughly 0.85 height / width). If content grows, the frame can grow as well.
local function frameGeometry(w,h,margin,content_h)
    local side=math.max(scale(15),iround(margin*0.76))
    local fw=w-2*side
    local frame_gap=math.min(scale(24),math.max(scale(15),iround(h*0.04)))
    local available=h-2*frame_gap
    if fw<scale(200) or available<scale(230) then return nil end
    local natural_h=iround(fw*0.85)
    local min_content_h=content_h+scale(105)
    local fh=math.min(available,math.max(natural_h,min_content_h))
    if fh<scale(210) then return nil end
    return {x=iround((w-fw)/2),y=iround((h-fh)/2),w=fw,h=fh}
end

-- Only buttons and the outer frame are styled. Text remains native.
function M.decorateButton(button, is_negative)
    local frame=button and button.frame
    if not frame then return button end
    -- Both Angular answer buttons use the same white, outlined style.
    -- Keep native label colors, callbacks and dimensions.
    button.background=WHITE
    frame.background=WHITE
    frame.color=BLACK
    frame.radius=0
    local original=frame.paintTo
    frame.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        local dim=self:getSize()
        local w,h=iround(dim.w),iround(dim.h)
        local pen=math.max(1,iround(self.bordersize or scale(1)))
        local cut=math.max(scale(5),math.min(scale(9),math.floor(h*.13)))
        local extent=cut+pen+1
        if extent*2>=math.min(w,h) then return end
        -- Replace only the corner footprints of the native rectangular
        -- button, preserving the original rails and native label pixels.
        local label=button.label_widget
        if label and label.getSize then
            local l=label:getSize()
            if l and (w-l.w)/2<extent and (h-l.h)/2<extent then return end
        end
        corners(bb,iround(x),iround(y),w,h,cornerRuns(cut,pen,false,extent,true))
    end
    return button
end
function M.decorateDelete(button)
    -- Same existing thin underline and rising endpoint, now antialiased.
    return Buttons.smoothCircuitDelete(button)
end

function M.decorateCenter(center,w,h,margin,content_h,progress)
    if not center or type(center.paintTo)~="function" then return center end
    local frame=frameGeometry(w,h,margin,content_h)
    if not frame then return center end
    local pen=math.max(1,scale(1))
    local corner=math.max(scale(9),math.min(scale(15),iround(frame.w*0.025)))
    local progress_h=progress and progress:getSize().h or 0
    local count_y=frame.y+math.max(iround(frame.h*0.075),scale(8)+iround(progress_h/2))
    -- Check actual prompt clearance, including wrapped counters. The old
    -- decorative rails no longer need a text-width exclusion zone.
    local first_visible=math.floor((h-content_h)/2)+progress_h
    local content=center[1]
    if content and content[1]==progress and content[2] then
        first_visible=first_visible+content[2]:getSize().h
    end
    local on_top=progress and frame.h>scale(260)
        and count_y-iround(progress_h/2)+progress_h+scale(5)<=first_visible
    local native_paint
    local counter_width
    if on_top then
        local ok,label=pcall(TextWidget.new,TextWidget,{
            text=progress.text,face=progress.face,padding=0,
        })
        if ok and label then
            local measured,dim=pcall(label.getSize,label)
            if measured and dim and dim.w>0 and dim.w<frame.w-2*scale(15) then
                counter_width=dim.w
            end
            if type(label.free)=="function" then pcall(label.free,label) end
        end
        if not counter_width then on_top=false end
    end
    if on_top then
        native_paint=progress.paintTo
        progress.paintTo=function() end
        center._flipside_counter={
            y=count_y-iround(progress_h/2),h=progress_h,w=counter_width,
        }
    end
    -- Exclude the diagonal corners vertically, leaving the straight side
    -- rails available across the full useful width.
    local side=pen+scale(6)
    local vertical=corner+pen+scale(5)
    local upper=frame.y+vertical
    if on_top then upper=math.max(upper,count_y+math.ceil(progress_h/2)+scale(5)) end
    center._flipside_meaning_safe={x=frame.x+side,y=upper,
        w=frame.w-2*side,h=frame.y+frame.h-vertical-upper}
    center._flipside_frame_bounds=frame
    center._flipside_static_key=table.concat({
        "angular",w,h,margin,frame.x,frame.y,frame.w,frame.h,
        content_h,on_top and 1 or 0,count_y,progress_h,
    },":")
    local original=center.paintTo
    center.paintTo=function(widget,bb,x,y)
        original(widget,bb,x,y)
        -- Only the outer silhouette changes: no inner border or triangles.
        beveledBorder(bb,x+frame.x,y+frame.y,frame.w,frame.h,corner,pen)
        if on_top and not widget._fs_review_hide_counter then
            local counter_size=progress:getSize()
            native_paint(progress,bb,x+iround((w-counter_size.w)/2),
                y+count_y-iround(progress_h/2))

        end
    end
    return center
end
return M
