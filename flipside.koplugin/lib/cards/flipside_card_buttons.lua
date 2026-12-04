-- FlipSide: button shapes shared by Angular / compact.
-- Does not alter any word, sentence, bracket or review callback.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local M = {}
local function scale(n) return math.max(1, Screen:scaleBySize(n)) end
local function rect(bb,x,y,w,h,color)
    if w>0 and h>0 then
        bb:paintRect(math.floor(x), math.floor(y), math.floor(w), math.floor(h), color)
    end
end
function M.decorateButton(button,inverted)
    local frame=button and button.frame
    if not frame then return button end
    if inverted then
        button.background=BLACK
        frame.background=BLACK
        frame.color=BLACK
        if button.label_widget then button.label_widget.fgcolor=WHITE end
    else
        frame.background=WHITE
        frame.color=BLACK
    end
    frame.radius=0
    local original=frame.paintTo
    frame.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        local dim=self:getSize()
        local w,h=dim.w,dim.h
        local bevel=math.max(scale(5),math.min(scale(9),math.floor(h*.13)))
        -- Clear square corners and trace 45 degree diagonal seams.
        for k=0,bevel-1 do
            local n=bevel-k
            rect(bb,x,y+k,n,1,WHITE)
            rect(bb,x+w-n,y+k,n,1,WHITE)
            rect(bb,x,y+h-k-1,n,1,WHITE)
            rect(bb,x+w-n,y+h-k-1,n,1,WHITE)
        end
        for k=0,bevel-1 do
            local xx=k
            local yy=bevel-1-k
            rect(bb,x+xx,y+yy,scale(1),scale(1),BLACK)
            rect(bb,x+w-xx-scale(1),y+yy,scale(1),scale(1),BLACK)
            rect(bb,x+xx,y+h-yy-scale(1),scale(1),scale(1),BLACK)
            rect(bb,x+w-xx-scale(1),y+h-yy-scale(1),scale(1),scale(1),BLACK)
        end
    end
    return button
end

-- The Delete card action is intentionally still a real KOReader Button.
-- Draw only the thin under-rule and rising diagonal from the reference.
-- This does not change the button's text, callback, position or hit rectangle.
function M.decorateDelete(button)
    if not button or type(button.paintTo)~="function" then return button end
    local original=button.paintTo
    button.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        local size=self:getSize()
        local w,h=size.w,size.h
        if w<scale(80) or h<scale(12) then return end
        local pen=math.max(1,scale(1))
        local baseline=y+h-pen
        local left=x+scale(3)
        -- The diagonal must not rise into large ascenders/descenders from
        -- fonts with unusual line metrics. Keep it in a bottom-right notch,
        -- away from KOReader's native label and within the button hitbox.
        local rise=math.max(2,math.min(scale(6),math.floor(h*0.12)))
        local slash_x=x+w-scale(9)
        local flat=math.max(0,slash_x-left)
        rect(bb,left,baseline,flat,pen,BLACK)
        for i=0,rise-1 do
            rect(bb,slash_x+math.floor(i*0.5),baseline-i,pen,pen,BLACK)
        end
    end
    return button
end
-- Local antialiasing for Default/Circuit answer buttons only. Preserve the
-- native frame's layout, events, text, border width and radius. Native fill
-- extends to radius+bordersize; repair the whole corner footprint with a
-- single concentric silhouette, never comparing native FFI color objects.
local shades={[0]=WHITE,[15]=BLACK}
for i=1,14 do
    local ok,c=pcall(function() return Blitbuffer.Color8(255-i*17) end)
    shades[i]=ok and c or (i>=8 and BLACK or WHITE)
end
local samples=8
local function level(v) return math.max(0,math.min(15,math.floor(v*15+0.5))) end
local function roundRuns(r,b,extent,solid)
    local runs={}
    for y=0,extent-1 do
        local last,start=nil,0
        for x=0,extent do
            local n
            if x<extent then
                local ink=0
                if x>=r or y>=r then
                    ink=(solid or x<b or y<b) and samples*samples or 0
                else
                    for sy=0,samples-1 do for sx=0,samples-1 do
                        local xx=x+(sx+0.5)/samples
                        local yy=y+(sy+0.5)/samples
                        local d=(r-xx)^2+(r-yy)^2
                        if d<=r*r and (solid or xx<b or yy<b or d>(r-b)^2) then ink=ink+1 end
                    end end
                end
                n=level(ink/(samples*samples))
            end
            if n~=last then
                if last~=nil then runs[#runs+1]={start,y,x-start,last} end
                last,start=n,x
            end
        end
    end
    return runs
end
-- Geometry-only masks are immutable and identical across newly built cards.
local round_cache,round_keys={},{}
local function cachedRound(k,r,b,extent,solid)
    local runs=round_cache[k]
    if not runs then
        runs=roundRuns(r,b,extent,solid)
        if #round_keys>=24 then round_cache[table.remove(round_keys,1)]=nil end
        round_keys[#round_keys+1]=k;round_cache[k]=runs
    end
    return runs
end
function M.smoothRoundedButton(button,solid)
    local frame=button and button.frame
    if not frame or type(frame.paintTo)~="function" then return button end
    local original=frame.paintTo
    local key,runs
    frame.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        -- Leave native highlight, focus and disabled state unchanged.
        if self.invert or self.dim or self._focused or button.enabled==false
            or (self.margin or 0)~=0 or self.stripe_width then return end
        local z=self:getSize()
        local w,h=math.ceil(self.width or z.w),math.ceil(self.height or z.h)
        local b=math.floor(self.bordersize or 0)
        local r=math.min(math.floor(self.radius or 0),math.floor(w/2),math.floor(h/2))
        if b<1 or r<=b then return end
        local extent=math.min(r+b,math.floor(w/2),math.floor(h/2))
        -- Never paint over native label pixels on exceptionally small buttons.
        if extent*2>=w or extent*2>=h then return end
        local label=button.label_widget
        if label and label.getSize then
            local l=label:getSize()
            if l and (w-l.w)/2<extent and (h-l.h)/2<extent then return end
        end
        local k=table.concat({r,b,extent,solid and 1 or 0},':')
        if key~=k then runs=cachedRound(k,r,b,extent,solid);key=k end
        x,y=math.ceil(x),math.ceil(y)
        for _,op in ipairs(runs) do
            local a,c,n,v=op[1],op[2],op[3],shades[op[4]]
            rect(bb,x+a,y+c,n,1,v)
            rect(bb,x+w-a-n,y+c,n,1,v)
            rect(bb,x+a,y+h-c-1,n,1,v)
            rect(bb,x+w-a-n,y+h-c-1,n,1,v)
        end
    end
    return button
end

-- Draw a connected thin underline with a sampled slanted endpoint. Only
-- used by Circuit; Default's Delete remains the original native text button.
function M.smoothCircuitDelete(button)
    if not button or type(button.paintTo)~="function" then return button end
    local original=button.paintTo
    local key,ops
    button.paintTo=function(self,bb,x,y)
        original(self,bb,x,y)
        local z=self:getSize()
        local w,h=z.w,z.h
        if w<scale(80) or h<scale(12) then return end
        local b=scale(1)
        local base=h-b
        local left=scale(3)
        local rise=math.max(2,math.min(scale(6),math.floor(h*0.12)))
        local slash=w-scale(9)
        local k=table.concat({w,h,b,rise,slash},':')
        if k~=key then
            ops={};key=k
            local x0,y0=slash+b/2,base+b/2
            local x1,y1=x0+math.floor((rise-1)*0.5),y0-rise+1
            local dx,dy=x1-x0,y1-y0
            local len=dx*dx+dy*dy
            for py=math.max(0,base-rise-b),h-1 do
                for px=math.max(left,slash-b),math.min(w-1,math.ceil(x1+b)) do
                    local ink=0
                    for sy=0,samples-1 do for sx=0,samples-1 do
                        local xx,yy=px+(sx+0.5)/samples,py+(sy+0.5)/samples
                        local t=math.max(0,math.min(1,((xx-x0)*dx+(yy-y0)*dy)/len))
                        local a,c=xx-x0-t*dx,yy-y0-t*dy
                        if (xx<=x0 and yy>=base) or a*a+c*c<=(b/2)^2 then ink=ink+1 end
                    end end
                    local n=level(ink/(samples*samples))
                    if n>0 then ops[#ops+1]={px,py,n} end
                end
            end
        end
        rect(bb,x+left,y+base,math.max(0,slash-b-left),b,BLACK)
        for _,op in ipairs(ops) do rect(bb,x+op[1],y+op[2],1,1,shades[op[3]]) end
    end
    return button
end
return M
