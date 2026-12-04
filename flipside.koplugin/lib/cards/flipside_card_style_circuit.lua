-- FlipSide: Technical / circuit (independent visual skin).
-- KOReader retains all card content, hit areas, gestures, and review logic.
-- No other card style or engine module is modified by this implementation.
local BB = require("ffi/blitbuffer")
local Device = require("device")
local TextWidget = require("ui/widget/textwidget")
local Buttons = require("lib.cards.flipside_card_buttons")

local Screen = Device.screen
local M = {}
local BLACK, WHITE = BB.COLOR_BLACK, BB.COLOR_WHITE
-- Native 16-level grayscale. Color8 also supports KOReader builds which do
-- not export every intermediate named gray constant.
local GREYS = {}
local named = {BLACK, BB.COLOR_GRAY_1, BB.COLOR_GRAY_2, BB.COLOR_GRAY_3,
    BB.COLOR_GRAY_4, BB.COLOR_GRAY_5, BB.COLOR_GRAY_6, BB.COLOR_GRAY_7,
    BB.COLOR_DARK_GRAY, BB.COLOR_GRAY_9, BB.COLOR_GRAY, BB.COLOR_GRAY_B,
    BB.COLOR_LIGHT_GRAY, BB.COLOR_GRAY_D, BB.COLOR_GRAY_E, WHITE}
for i=0,15 do
    if i==0 or i==15 then
        GREYS[i+1] = named[i+1]
    else
        local ok, color = pcall(function() return BB.Color8(i*17) end)
        GREYS[i+1] = ok and color or named[i+1] or (i<8 and BLACK or WHITE)
    end
end
local SAMPLES = 8

local function scale(n)
    return math.max(1, Screen:scaleBySize(n))
end
local function iround(n)
    return math.floor(n + 0.5)
end
local function rect(bb, x, y, w, h, color)
    local wi, hi = iround(w), iround(h)
    if wi > 0 and hi > 0 then
        bb:paintRect(iround(x), iround(y), wi, hi, color or BLACK)
    end
end

-- Rasterize the UNION of strokes, joins, nodes and tabs before quantizing.
-- Each subscanline stores sparse intervals; no full-size supersample bitmap.
-- Exact horizontal coverage + eight vertical samples, cached once per scene.
-- White slots are subtracted from the combined silhouette, not painted over
-- independently antialiased edges. Thus joins cannot erase existing ink.
local function sceneBuilder()
    local rows = {}
    local function span(k, l, r, cut)
        if r <= l then return end
        local row=rows[k]
        if not row then row={ink={},cut={}}; rows[k]=row end
        local list=cut and row.cut or row.ink
        list[#list+1]={l,r}
    end
    local function scanRange(lo,hi)
        return math.ceil(lo*SAMPLES-0.5),math.ceil(hi*SAMPLES-0.5)-1
    end
    local function poly(points,cut)
        local lo,hi=points[1][2],points[1][2]
        for i=2,#points do
            lo=math.min(lo,points[i][2]); hi=math.max(hi,points[i][2])
        end
        local first,last=scanRange(lo,hi)
        for k=first,last do
            local y=(k+0.5)/SAMPLES
            local hits={}
            for i=1,#points do
                local a,b=points[i],points[i%#points+1]
                if (a[2]<=y and b[2]>y) or (b[2]<=y and a[2]>y) then
                    hits[#hits+1]=a[1]+(y-a[2])*(b[1]-a[1])/(b[2]-a[2])
                end
            end
            table.sort(hits)
            for i=1,#hits-1,2 do span(k,hits[i],hits[i+1],cut == true) end
        end
    end
    local function r(x,y,w,h,cut)
        if w>0 and h>0 then poly({{x,y},{x+w,y},{x+w,y+h},{x,y+h}},cut) end
    end
    local function disk(cx,cy,radius,cut)
        local first,last=scanRange(cy-radius,cy+radius)
        for k=first,last do
            local dy=(k+0.5)/SAMPLES-cy
            local dx=math.sqrt(math.max(0,radius*radius-dy*dy))
            span(k,cx-dx,cx+dx,cut == true)
        end
    end
    local function line(x0,y0,x1,y1,pen,cut)
        pen=math.max(1,iround(pen or 1))
        -- A common pixel-center convention for EVERY segment of the path.
        local shift=(pen%2)*0.5
        x0,y0,x1,y1=x0+shift,y0+shift,x1+shift,y1+shift
        local dx,dy=x1-x0,y1-y0
        local len=math.sqrt(dx*dx+dy*dy)
        local radius=pen/2
        if len>0 then
            local nx,ny=-dy*radius/len,dx*radius/len
            poly({{x0+nx,y0+ny},{x1+nx,y1+ny},
                {x1-nx,y1-ny},{x0-nx,y0-ny}},cut)
        end
        disk(x0,y0,radius,cut); disk(x1,y1,radius,cut)
    end
    local function path(p,pen,cut)
        for i=1,#p-1 do line(p[i][1],p[i][2],p[i+1][1],p[i+1][2],pen,cut) end
    end
    local function union(list)
        table.sort(list,function(a,b) return a[1]<b[1] end)
        local out={}
        for _,v in ipairs(list) do
            local last=out[#out]
            if last and v[1]<=last[2] then last[2]=math.max(last[2],v[2])
            else out[#out+1]={v[1],v[2]} end
        end
        return out
    end
    local function addCoverage(dest,l,r)
        for x=math.floor(l),math.ceil(r)-1 do
            local v=math.min(x+1,r)-math.max(x,l)
            if v>0 then dest[x]=(dest[x] or 0)+v/SAMPLES end
        end
    end
    local function finish()
        local pixels={}
        for k,row in pairs(rows) do
            local y=math.floor(k/SAMPLES)
            local dst=pixels[y]
            if not dst then dst={ink={},base={}}; pixels[y]=dst end
            local ink,cut=union(row.ink),union(row.cut)
            for _,v in ipairs(ink) do
                addCoverage(dst.base,v[1],v[2])
                local start=v[1]
                for _,hole in ipairs(cut) do
                    if hole[1]>=v[2] then break end
                    if hole[2]>start then
                        if hole[1]>start then addCoverage(dst.ink,start,math.min(hole[1],v[2])) end
                        start=math.max(start,hole[2])
                        if start>=v[2] then break end
                    end
                end
                if start<v[2] then addCoverage(dst.ink,start,v[2]) end
            end
        end
        local ops={}
        local ys={}; for y in pairs(pixels) do ys[#ys+1]=y end; table.sort(ys)
        local previous={}
        local previous_y
        for _,y in ipairs(ys) do
            if previous_y~=y-1 then previous={} end
            local current={}
            local dst=pixels[y]
            local xs={}; for x in pairs(dst.base) do xs[#xs+1]=x end; table.sort(xs)
            local left,last,shade
            local function flush()
                if left then
                    local width=last-left+1
                    local prior=previous[left]
                    local op
                    if prior and prior[3]==width and prior[6]==shade then
                        prior[4]=prior[4]+1; op=prior
                    else
                        op={left,y,width,1,GREYS[16-shade],shade}; ops[#ops+1]=op
                    end
                    current[left]=op
                end
                left,last,shade=nil,nil,nil
            end
            for _,x in ipairs(xs) do
                local level=math.min(15,math.max(0,math.floor((dst.ink[x] or 0)*15+0.5)))
                -- Do not paint tiny zero-coverage fringes outside the art.
                -- Fully white cutouts within the silhouette remain explicit.
                if level>0 or dst.base[x]>=0.5 then
                    if left and x==last+1 and shade==level then last=x
                    else flush(); left,last,shade=x,x,level end
                else flush() end
            end
            flush()
            previous,previous_y=current,y
        end
        return ops
    end
    return finish,r,line,path,disk,poly
end

local function getProgressTextWidth(progress)
    if not progress or not progress.text or not progress.face then return scale(52) end
    -- TextWidget is created & freed on card construction, NEVER in paintTo.
    local ok, widget = pcall(TextWidget.new, TextWidget, {
        text=tostring(progress.text), face=progress.face, padding=0,
    })
    if not ok or not widget then return scale(52) end
    local measured, size = pcall(widget.getSize,widget)
    if type(widget.free)=="function" then pcall(widget.free,widget) end
    if not measured or not size or not size.w then return scale(52) end
    -- Never cap the measured width: longer states such as "Missed cards ·
    -- reinforcement 1/48" otherwise get crossed out by the decorative rails.
    -- When the text is too long, makeScene naturally omits the rails.
    return math.max(scale(26),size.w)
end

local function makeScene(width,height,margin,content_height,count_text_width,count_height,show_count)
    local finish,r,line,path,disk,poly=sceneBuilder()
    local side = math.max(scale(15),iround(margin*0.76))
    local fw = width-2*side
    local frame_gap=math.min(scale(24),math.max(scale(15),iround(height*0.04)))
    local avail_h=height-2*frame_gap
    if fw<scale(200) or avail_h<scale(260) then return nil end
    -- Reference border is nearly square, NOT full-height. Expand only when
    -- long content would otherwise protrude beyond the frame.
    local natural_h=iround(fw*0.93)
    local minimum_h=math.max(natural_h,content_height+scale(116))
    local fh=math.min(avail_h,minimum_h)
    if fh<scale(240) then return nil end
    local fx=iround((width-fw)/2)
    local fy=iround((height-fh)/2)

    local function X(u) return iround(fx+u*fw) end
    local function Y(v) return iround(fy+v*fh) end
    local thin=math.max(1,scale(1))
    local heavy=math.max(2,scale(2))
    local os, ins=(heavy%2)*0.5,(thin%2)*0.5
    -- Work in actual pixel-center coordinates, not independently scaled
    -- horizontal/vertical percentages. Preserve the original outer bounds.
    local l,t=X(.013)+os,Y(.014)+os
    local rr,bb=X(.987)+os,Y(.975)+os
    local sx,sy=l+rr,t+bb
    local unit=math.min(rr-l,bb-t)
    local radius=scale(3)
    local gap=math.max(scale(9),iround(unit*.022),2*radius+heavy+scale(3))+ins-os
    local bevel=math.max(gap*1.5,iround(unit*.065))
    local depth=math.max(gap*1.65,iround(unit*.049))
    local tab_end=math.max(bevel+depth*2.15,iround((rr-l)*.24))
    local function mirror(p) return {sx-p[1],sy-p[2]} end
    local function opposite(half)
        local out={}
        for _,p in ipairs(half) do out[#out+1]=p end
        for _,p in ipairs(half) do out[#out+1]=mirror(p) end
        return out
    end
    local function stroke(points,pen,closed)
        local shift=(pen%2)*0.5
        local out={}
        for i,p in ipairs(points) do out[i]={p[1]-shift,p[2]-shift} end
        if closed then out[#out+1]=out[1] end
        path(out,pen)
    end
    -- Equal 45 degree corner cuts; both notches share identical geometry.
    -- The inner rail is deliberately straight under the notch, with a
    -- measured clear gap even at the terminal disk.
    local notch_x=rr-(rr-l)*.18
    local notch_d=math.max(0,math.min(gap*.42,gap-radius-thin/2-scale(2)))
    local notch_w=math.max(scale(6),notch_d*1.6)
    local outer=opposite({{l,t+bevel},{l+bevel,t},
        {notch_x-notch_w,t},{notch_x,t+notch_d},{notch_x+notch_w,t},
        {rr-bevel,t},{rr,t+bevel}})
    stroke(outer,heavy,true)
    -- One tab and its exact 180 degree counterpart. The inner rail is
    -- offset from the tab's interior edges rather than intersecting them.
    local tab={{l,t+bevel},{l+bevel,t},{l+tab_end,t},
        {l+tab_end-depth,t+depth},{l+bevel+depth*.4,t+depth},
        {l,t+bevel+depth*1.4}}
    local function paired_poly(p,cut)
        poly(p,cut)
        local q={}; for i,v in ipairs(p) do q[i]=mirror(v) end
        poly(q,cut)
    end
    paired_poly(tab,false)
    -- Three identical diagonal slots, entirely inside the black tabs.
    local slot_h=depth*.54
    local slot_w=depth*.38
    local pitch=depth*.56
    local slot_x=l+bevel+depth*.50
    local slot_y=t+depth*.23
    for i=0,2 do
        local x=slot_x+i*pitch
        paired_poly({{x+slot_h,slot_y},{x+slot_h+slot_w,slot_y},
            {x+slot_w,slot_y+slot_h},{x,slot_y+slot_h}},true)
    end
    local boundary=opposite({tab[6],tab[5],tab[4],tab[3],
        {rr-bevel,t},{rr,t+bevel}})
    -- Intersect inward-offset edge lines. This yields constant perpendicular
    -- separation along straight, beveled and stepped segments alike.
    local function inset_polygon(p,d)
        local edges={}
        for i,a in ipairs(p) do
            local b=p[i%#p+1]
            local dx,dy=b[1]-a[1],b[2]-a[2]
            local len=math.sqrt(dx*dx+dy*dy)
            edges[i]={a[1]-dy*d/len,a[2]+dx*d/len,dx/len,dy/len}
        end
        local out={}
        for i,e in ipairs(edges) do
            local prev=edges[(i-2)%#edges+1]
            local cross=prev[3]*e[4]-prev[4]*e[3]
            if math.abs(cross)<1e-9 then out[i]={e[1],e[2]}
            else
                local u=((e[1]-prev[1])*e[4]-(e[2]-prev[2])*e[3])/cross
                out[i]={prev[1]+u*prev[3],prev[2]+u*prev[4]}
            end
        end
        return out
    end
    local inner=inset_polygon(boundary,gap)
    stroke(inner,thin,true)
    local node={notch_x,t+notch_d}
    local node2=mirror(node)
    disk(node[1],node[2],radius,false)
    disk(node2[1],node2[2],radius,false)
    -- Preserve the circuit's distinct circles and squares, but center both
    -- sets on matched rail positions and use equal pitch and clearance.
    local pitch_side=scale(15)
    local first_y=t+math.max((bb-t)*.205,bevel+gap+radius+scale(2))
    local max_y=(t+bb)/2-pitch_side*2-radius-scale(2)
    first_y=math.min(first_y,max_y)
    for i=0,2 do
        local cy=first_y+i*pitch_side
        local px=rr-gap
        disk(px,cy,radius,false)
        local q=mirror({px,cy})
        local size=scale(5)
        r(q[1]-size/2,q[2]-size/2,size,size,false)
    end
    -- A quiet header: no decorative rails. Keep the counter inside the
    -- inner top edge even on small frames or with a multiline label.
    local count_y=math.max(Y(.09),math.ceil(t+gap+thin/2+scale(5)+count_height/2))

    -- Keep the side nodes and the actual inset polygon outside the popup.
    -- Only the portions of the top rail over the popup's horizontal span
    -- constrain its height; the extreme corner vertices do not.
    local function safeInterior(extra)
        local side_clearance=radius+thin+scale(extra)
        local vertical_clearance=thin+scale(5)
        local left=math.ceil(l+gap+side_clearance)
        local right=math.floor(rr-gap-side_clearance)
        local upper=t
        for i=1,#inner/2-1 do
            local a,b=inner[i],inner[i+1]
            local lo=math.max(left,math.min(a[1],b[1]))
            local hi=math.min(right,math.max(a[1],b[1]))
            if lo<=hi then
                local dx=b[1]-a[1]
                if math.abs(dx)<1e-9 then upper=math.max(upper,a[2],b[2])
                else
                    upper=math.max(upper,a[2]+(b[2]-a[2])*(lo-a[1])/dx,
                        a[2]+(b[2]-a[2])*(hi-a[1])/dx)
                end
            end
        end
        local lower=math.floor(sy-upper-vertical_clearance)
        upper=math.ceil(upper+vertical_clearance)
        if show_count then upper=math.max(upper,math.ceil(count_y+count_height/2+scale(5))) end
        return {x=left,y=upper,w=right-left,h=lower-upper}
    end
    local safe=safeInterior(4)
    -- The stepped corners permit a taller rectangle when inset slightly.
    -- Keep the broadest choice by default and expose measured alternatives
    -- for expanded content that would otherwise need another page.
    safe.alternatives={}
    for _,extra in ipairs({8,12,16,20,24}) do
        local candidate=safeInterior(extra)
        if candidate.w>0 and candidate.h>safe.h then
            safe.alternatives[#safe.alternatives+1]=candidate
        end
    end
    return {ops=finish(), counter_y=count_y, frame={x=fx,y=fy,w=fw,h=fh},
        meaning_safe=safe}
end

-- Geometry and native paint commands are cached; no alpha buffer or color
-- comparisons are needed in the draw path. Works with RGB and grayscale BBs.
-- Keep a small, strong FIFO cache across card reconstruction/GC. The
-- frame depends on effective height, not the unbounded content height.
local scene_cache,scene_keys={},{}
local SCENE_LIMIT=8
local function sceneGeometry(width,height,margin,content_height)
    local side=math.max(scale(15),iround(margin*0.76))
    local fw=width-2*side
    local gap=math.min(scale(24),math.max(scale(15),iround(height*0.04)))
    return math.min(height-2*gap,math.max(iround(fw*0.93),content_height+scale(116)))
end
function M.decorateCenter(center,width,height,margin,content_height,progress,has_word_and_context)
    if not center or type(center.paintTo)~="function" then return center end
    local count_h=progress and progress:getSize().h or 0
    local count_w=getProgressTextWidth(progress)
    local show_count=progress~=nil
        and height>scale(300)
        and content_height+count_h+scale(110)<height
    local key=table.concat({width,height,margin,content_height,count_w,count_h,show_count and 1 or 0},":")
    -- Keep the original static repaint key. Share only immutable paint data;
    -- count width never affects makeScene's geometry. Include scale inputs.
    local geometry_key=table.concat({width,height,margin,sceneGeometry(width,height,margin,content_height),count_h,show_count and 1 or 0,
        scale(1),scale(2),scale(3),scale(4),scale(5),scale(6),scale(8),scale(9),scale(12),scale(15),scale(16),scale(20),scale(24),scale(116),scale(200),scale(240),scale(260)},':')
    local scene=scene_cache[geometry_key]
    if not scene then
        scene=makeScene(width,height,margin,content_height,count_w,count_h,show_count)
        if not scene then return center end
        if #scene_keys>=SCENE_LIMIT then scene_cache[table.remove(scene_keys,1)]=nil end
        scene_keys[#scene_keys+1]=geometry_key
        scene_cache[geometry_key]=scene
    end
    -- Reuse the original native content layout, but move the word and
    -- its context together, without changing font sizes or frame bounds.
    -- A word-only card remains centered. Long cards keep their safe spacing.
    local content=center[1]
    local content_top=math.floor((height-content_height)/2)
    local first_visible=content_top+count_h
    if content and content[1]==progress and content[2] and content[2].getSize then
        first_visible=first_visible+content[2]:getSize().h
    end
    local counter_bottom=scene.counter_y-iround(count_h/2)+count_h
    local headroom=first_visible-counter_bottom-scale(5)
    if show_count and headroom<0 then show_count=false end
    local rise=0
    if show_count and has_word_and_context and content and type(content.paintTo)=="function" then
        rise=math.max(0,math.min(scale(16),math.floor(headroom)))
        if rise>0 then
            local paint_content=content.paintTo
            content.paintTo=function(widget,bb,x,y)
                return paint_content(widget,bb,x,y-rise)
            end
        end
    end
    center._flipside_content_offset_y=-rise
    -- The frame scene stays immutable; include the actual layout in the key.
    center._flipside_static_key=key..":"..rise..":"..(show_count and 1 or 0)
    center._flipside_meaning_safe=scene.meaning_safe
    center._flipside_frame_bounds=scene.frame
    if show_count then
        center._flipside_counter={
            y=scene.counter_y-iround(count_h/2),
            h=count_h, w=count_w,
        }
    end
    local original=center.paintTo
    local count_paint
    local count_box_w=0
    if show_count then
        count_paint=progress.paintTo
        local size=progress:getSize()
        count_box_w=size.w
        progress.paintTo=function() end
    end
    center.paintTo=function(widget,bb,x,y)
        original(widget,bb,x,y)
        if show_count and not widget._fs_review_hide_counter then
            count_paint(progress,bb,
                x+iround((width-count_box_w)/2),
                y+scene.counter_y-iround(count_h/2))
        end
        for i=1,#scene.ops do
            local op=scene.ops[i]
            bb:paintRect(x+op[1],y+op[2],op[3],op[4],op[5])
        end
    end
    return center
end

-- KOReader Button widgets and callback/hitbox remain untouched. Both sides
-- use the same two bent inlays, with inverse ink on the negative button.
local inlay_cache,inlay_keys={},{}
function M.decorateButton(button,negative)
    local frame=button and button.frame
    if not frame then return button end
    frame.background=negative and BLACK or WHITE
    frame.color=BLACK
    button.background=frame.background
    frame.radius=math.max(scale(11),frame.radius or scale(11))
    if button.label_widget then
        button.label_widget.fgcolor=negative and WHITE or BLACK
    end
    Buttons.smoothRoundedButton(button,negative)
    local original=frame.paintTo
    local cached_key,ops
    frame.paintTo=function(widget,bb,x,y)
        original(widget,bb,x,y)
        local sz=widget:getSize()
        local w,h=math.ceil(widget.width or sz.w),math.ceil(widget.height or sz.h)
        local inset=math.max(scale(7),math.floor(h*.18))
        local arm=math.max(scale(18),math.min(scale(26),math.floor(w*.13)))
        local pen=math.max(1,scale(1))
        local bend=scale(5)
        if arm<=bend or w<2*(inset+arm+pen) or h<2*(inset+bend+pen) then return end
        local key=table.concat({inset,arm,pen,bend,scale(11)},':')
        if cached_key~=key then
            ops=inlay_cache[key]
            if not ops then
                local finish,_,_,path=sceneBuilder()
                path({{inset,inset+bend+scale(11)-1},{inset,inset+bend},
                    {inset+bend,inset},{inset+arm-1,inset}},pen,false)
                ops=finish()
                if #inlay_keys>=16 then inlay_cache[table.remove(inlay_keys,1)]=nil end
                inlay_keys[#inlay_keys+1]=key;inlay_cache[key]=ops
            end
            cached_key=key
        end
        -- One coverage mask, mirrored by exactly 180 degrees. Grayscale
        -- is inverted numerically for the white ornament on Forgot.
        local inverse=negative
        if widget.invert then inverse=not inverse end
        x,y=math.ceil(x),math.ceil(y)
        for _,op in ipairs(ops) do
            local col=inverse and GREYS[op[6]+1] or op[5]
            bb:paintRect(x+op[1],y+op[2],op[3],op[4],col)
            bb:paintRect(x+w-op[1]-op[3],y+h-op[2]-op[4],op[3],op[4],col)
        end
    end
    return button
end

function M.decorateDelete(button)
    local frame = button and button.frame
    if frame then
        frame.background = WHITE
        frame.color = BLACK
        frame.radius = math.max(scale(10), frame.radius or scale(10))
        frame.bordersize = math.max(1, scale(1))
    end
    return button
end
return M
