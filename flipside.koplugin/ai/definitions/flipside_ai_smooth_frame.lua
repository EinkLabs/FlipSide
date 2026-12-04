-- Local grayscale rounded-frame painter for saved AI meanings only.
-- Coverage of the outer and inner arcs is computed together, avoiding the
-- mismatched fill/border radii of two independent native drawing calls.
local BB=require('ffi/blitbuffer')
local Geom=require('ui/geometry')
local M={}
local masks={}
local corner_masks={}
local function mask(r,b)
    local key=r..':'..b
    if masks[key] then return masks[key] end
    local a={}; local samples=8; local inner=math.max(0,r-b)
    for y=0,r-1 do for x=0,r-1 do
        local outer,fill=0,0
        for j=0,samples-1 do for i=0,samples-1 do
            local xx=x+(i+.5)/samples; local yy=y+(j+.5)/samples
            local dd=(r-xx)^2+(r-yy)^2
            if dd<=r*r then
                outer=outer+1
                if xx>=b and yy>=b and dd<=inner*inner then fill=fill+1 end
            end
        end end
        if outer>0 then a[#a+1]={x=x,y=y,alpha=math.floor(255*outer/(samples*samples)+.5),fill=fill/outer} end
    end end
    masks[key]=a
    return a
end
-- Paint an opaque interior, retaining the parent outside the rounded corners.
-- split is relative to the frame, not to the framebuffer. Only corner pixels
-- need alpha blending; long edges are exact integer rectangles.
function M.paint(bb,x,y,w,h,b,r,bg,fg,split,lower,split_end)
    x,y=math.floor(x),math.floor(y); w,h=math.floor(w),math.floor(h)
    if w<=0 or h<=0 then return end
    b=math.max(0,math.min(math.floor(b),math.floor(math.min(w,h)/2)))
    r=math.max(b,math.min(math.floor(r or 0),math.floor(math.min(w,h)/2)))
    split=math.max(0,math.min(h,math.floor(split or h)))
    lower=lower or bg
    split_end=math.max(split,math.min(h,math.floor(split_end or h)))
    local function rect(xx,yy,ww,hh,c)
        if ww>0 and hh>0 then bb:paintRect(x+xx,y+yy,ww,hh,c) end
    end
    local function fill(xx,yy,ww,hh)
        local top=math.max(0,math.min(hh,split-yy))
        local middle=math.max(0,math.min(hh-top,split_end-yy-top))
        rect(xx,yy,ww,top,bg);rect(xx,yy+top,ww,middle,lower)
        rect(xx,yy+top+middle,ww,hh-top-middle,bg)
    end
    if r==0 then fill(0,0,w,h);return end
    -- Disjoint straight rectangles and corner tiles; no seams or overlap.
    fill(r,0,w-2*r,h)
    fill(0,r,r,h-2*r);fill(w-r,r,r,h-2*r)
    rect(r,0,w-2*r,b,fg);rect(r,h-b,w-2*r,b,fg)
    rect(0,r,b,h-2*r,fg);rect(w-b,r,b,h-2*r,fg)
    local function gray(c) return tonumber(c:getColor8().a) end
    if lower~=bg and split>=r and split+b<=h-r then
        rect(b,split,w-2*b,b,fg)
    end
    local borderGray=gray(fg);local topGray=gray(bg);local bottomGray=gray(lower)
    local bw,bh=bb:getWidth(),bb:getHeight()
    for _,p in ipairs(mask(r,b)) do
        for _,xx in ipairs({p.x,w-1-p.x}) do
            for _,yy in ipairs({p.y,h-1-p.y}) do
                local dx,dy=x+xx,y+yy
                if dx>=0 and dx<bw and dy>=0 and dy<bh then
                    local v=(yy>=split and yy<split_end) and bottomGray or topGray
                    local c=BB.Color8(math.floor(borderGray+(v-borderGray)*p.fill+.5))
                    if p.alpha==255 then bb:setPixel(dx,dy,c) else bb:setPixelAdd(dx,dy,c,p.alpha) end
                end
            end
        end
    end
end
-- Framed review panels may contain opaque native button rows that paint
-- over the inner corner. Capture the original parent pixels, then restore
-- only the outline coverage after the child has painted. Fully interior
-- pixels are never touched; no rectangular mask or framebuffer refresh.
local function cornerMask(r,b)
    local key=r..':'..b
    if corner_masks[key] then return corner_masks[key] end
    local out={}; local samples=16; local total=samples*samples
    local inner=r-b
    for y=0,r-1 do for x=0,r-1 do
        local outer,inside=0,0
        for j=0,samples-1 do for i=0,samples-1 do
            local xx=x+(i+.5)/samples; local yy=y+(j+.5)/samples
            local dd=(r-xx)^2+(r-yy)^2
            if dd<=r*r then
                outer=outer+1
                if xx>=b and yy>=b and dd<=inner*inner then inside=inside+1 end
            end
        end end
        if inside<total then
            out[#out+1]={x=x,y=y,outer=outer/total,inside=inside/total}
        end
    end end
    corner_masks[key]=out
    return out
end
local function protectOutline(bb,x,y,w,h,b,r,bg,fg,split,lower,split_end,parent_at)
    x,y=math.floor(x),math.floor(y); w,h=math.floor(w),math.floor(h)
    if w<=0 or h<=0 then return end
    b=math.max(0,math.min(math.floor(b),math.floor(math.min(w,h)/2)))
    r=math.max(b,math.min(math.floor(r or 0),math.floor(math.min(w,h)/2)))
    if r==0 then return end
    local function gray(c) return tonumber(c:getColor8().a) end
    local fggray,bggray,lowgray=gray(fg),gray(bg),gray(lower or bg)
    local first=math.max(0,math.min(h,math.floor(split or h)))
    local last=math.max(first,math.min(h,math.floor(split_end or h)))
    local bw,bh=bb:getWidth(),bb:getHeight()
    local pixels={}
    for _,p in ipairs(cornerMask(r,b)) do
        for _,xx in ipairs({p.x,w-1-p.x}) do
            for _,yy in ipairs({p.y,h-1-p.y}) do
                local dx,dy=x+xx,y+yy
                if dx>=0 and dx<bw and dy>=0 and dy<bh then
                    local parent=0
                    if p.outer<1 then
                        parent=parent_at and parent_at(dx,dy)
                        if parent==nil then parent=gray(bb:getPixel(dx,dy)) end
                    end
                    local fill=yy>=first and yy<last and lowgray or bggray
                    local value=math.floor(parent*(1-p.outer)+fggray*(p.outer-p.inside)+fill*p.inside+.5)
                    pixels[#pixels+1]={x=dx,y=dy,c=BB.Color8(value)}
                end
            end
        end
    end
    return function()
        if b>0 then
            if w>2*r then
                bb:paintRect(x+r,y,w-2*r,b,fg)
                bb:paintRect(x+r,y+h-b,w-2*r,b,fg)
            end
            if h>2*r then
                bb:paintRect(x,y+r,b,h-2*r,fg)
                bb:paintRect(x+w-b,y+r,b,h-2*r,fg)
            end
        end
        for _,p in ipairs(pixels) do bb:setPixel(p.x,p.y,p.c) end
    end
end
-- Native dictionary frames have their own painting and layout semantics.
-- Preserve the original painter, including all child geometry and events;
-- repair only the outline after it completes. This is instance-local and
-- idempotent, including repeated dictionary initialization and page changes.
function M.protectNativeOutline(f,parent_at,dictionary_radius,on_paint)
    if not f or f._fs_native_outline_painter or type(f.paintTo)~='function' then return f end
    local native=f.paintTo
    f._fs_native_outline_painter=true
    f.paintTo=function(self,bb,x,y,...)
        local z=self:getSize()
        local b=self.bordersize or 0
        local m=self.margin or 0
        local r=self.radius or 0
        if dictionary_radius then r=math.max(r+b,dictionary_radius) end
        local bg,fg=self.background or BB.COLOR_WHITE,self.color or BB.COLOR_BLACK
        local restore
        if b>0 and r>0 then
            restore=protectOutline(bb,x+m,y+m,z.w-2*m,z.h-2*m,b,r,
                bg,fg,nil,nil,nil,parent_at)
        end
        -- The dictionary's native outer FrameContainer has no padding, margin,
        -- explicit size, inversion, stripes or focus border. Replace only its
        -- drawing primitives, not its native layout or its child widget tree.
        -- Unlike the old repair, this never draws two incompatible rounded
        -- contours. The radius here is the OUTER radius, not the native one.
        local direct=dictionary_radius and restore and self[1] and m==0
            and (self.padding or 0)==0 and (self._padding_left or 0)==0
            and (self._padding_right or 0)==0 and (self._padding_top or 0)==0
            and (self._padding_bottom or 0)==0 and not self.width and not self.height
            and not self.invert and not self.dim and not self.stripe_width
            and not self.focusable and (self.inner_bordersize or 0)==0
        if direct then
            if not self.dimen then self.dimen=Geom:new{x=x,y=y,w=z.w,h=z.h}
            else self.dimen.x,self.dimen.y,self.dimen.w,self.dimen.h=x,y,z.w,z.h end
            M.paint(bb,x,y,z.w,z.h,b,r,bg,fg)
            self[1]:paintTo(bb,x+b,y+b)
        else
            native(self,bb,x,y,...)
        end
        if restore then restore() end
        if on_paint then on_paint(direct and 'direct' or 'native',r,b,z) end
    end
    return f
end

-- Keep native frame geometry and child event routing. Override only this
-- instance's painter, never FrameContainer's class or reader preferences.
function M.attach(f,split,lower,split_end,protect_corners)
    if not f then return f end
    f.paintTo=function(self,bb,x,y)
        local z=self:getSize()
        self.dimen=Geom:new{x=x,y=y,w=z.w,h=z.h}
        local b=self.bordersize or 0;local m=self.margin or 0
        local left=self._padding_left or self.padding_left or self.padding or 0
        local top=self._padding_top or self.padding_top or self.padding or 0
        local bg,fg=self.background or BB.COLOR_WHITE,self.color or BB.COLOR_BLACK
        local restore
        if protect_corners then
            restore=protectOutline(bb,x+m,y+m,z.w-2*m,z.h-2*m,b,self.radius,bg,fg,split,lower,split_end)
        end
        M.paint(bb,x+m,y+m,z.w-2*m,z.h-2*m,b,self.radius,bg,fg,split,lower,split_end)
        self[1]:paintTo(bb,x+m+b+left,y+m+b+top)
        if restore then restore() end
    end
    return f
end
return M
