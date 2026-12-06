-- Host framebuffer and native geometry doubles; no device driver involved.
local function color(v) return {a=v,getColor8=function(self)return self end} end
local BB={Color8=color,COLOR_WHITE=color(255),COLOR_BLACK=color(0),isColor8=function(c)return type(c)=='table' and c.getColor8~=nil end}
local Geom={new=function(_,t)return t end}
local Frame={}
local calls=0
function Frame:paintTo(bb,x,y) calls=calls+1; self.dimen={x=x,y=y,w=self.w,h=self.h};self[1]:paintTo(bb,x,y) end
function Frame:getSize() return {w=self.w,h=self.h} end
local native=Frame.paintTo
local function frame(w,h,r,b,bg,child,extra)
    local f={w=w,h=h,radius=r,bordersize=b,background=bg,color=BB.COLOR_BLACK,padding=3,margin=0,[1]=child}
    for k,v in pairs(extra or {}) do f[k]=v end
    return setmetatable(f,{__index=Frame})
end
local function buffer(w,h,value)
    local t={w=w,h=h,data={},writes=0}
    for i=1,w*h do t.data[i]=value end
    function t:getWidth() return w end; function t:getHeight() return h end
    function t:get(x,y) assert(x>=0 and x<w and y>=0 and y<h); return self.data[y*w+x+1] end
    function t:setPixel(x,y,c) assert(x>=0 and x<w and y>=0 and y<h);self.data[y*w+x+1]=c.a;self.writes=self.writes+1 end
    function t:setPixelAdd(x,y,c,a) self:setPixel(x,y,color(math.floor((self:get(x,y)*(255-a)+c.a*a)/255+.5))) end
    function t:paintRect(x,y,ww,hh,c) for yy=y,y+hh-1 do for xx=x,x+ww-1 do self:setPixel(xx,yy,c) end end end
    return t
end
local loaded={['ui/widget/container/framecontainer']=Frame}
local env=setmetatable({require=function(k) return assert(({['ffi/blitbuffer']=BB,['ui/geometry']=Geom})[k],k) end,package={loaded=loaded}}, {__index=_G})
local M=assert(loadfile('ai/definitions/flipside_ai_smooth_frame.lua','t',env))()
local function leaf() return {paintTo=function(self,bb,x,y) self.x,self.y=x,y;bb:setPixel(x,y,color(37)) end} end
local function check(r,b,bg)
    local l=leaf();local f=frame(64,48,r,b,bg,l)
    local root={movable={f}};assert(M.attachPopupTree(root)==root)
    local p=f.paintTo;M.attachPopupTree(root);assert(f.paintTo==p and Frame.paintTo==native)
    local bb=buffer(90,70,183);f:paintTo(bb,10,10)
    assert(l.x==13+b and l.y==13+b and bb:get(l.x,l.y)==37)
    assert(f.dimen.w==64 and f.dimen.h==48 and f.dimen.x==10)
    assert(bb:get(9,10)==183 and bb:get(10,10)==183 and bb:get(73,57)==183)
    local expected=b>0 and 0 or bg.a
    assert(bb:get(42,10)==expected and bb:get(42,57)==expected)
    assert(bb:get(42,34)==(bg and bg.a or 183))
    local intermediate=false
    for y=10,10+r-1 do for x=10,10+r-1 do
        local c=bb:get(x,y)
        if c~=0 and c~=183 and (not bg or c~=bg.a) and c~=37 then intermediate=true end
    end end
    assert(intermediate,'missing antialias coverage')
end
for _,r in ipairs{5,9,16,22} do
    check(r,2,BB.COLOR_WHITE);check(r,0,color(204));check(r,1,nil)
end
print('PASS 12 pixel cases: opaque borders, gray borderless pills, transparent borders; native geometry and exterior preserved')
-- Nested frame with independent feedback repaint: known parent backdrop.
local child=frame(40,24,8,0,color(204),leaf())
local group={child,paintTo=function(self,bb,x,y)self[1]:paintTo(bb,x+15,y+15)end}
local outer=frame(90,70,8,2,BB.COLOR_WHITE,group)
M.attachPopupTree{movable={outer}}
local bb=buffer(120,100,165);outer:paintTo(bb,5,5)
local before=table.concat(bb.data,',');child:paintTo(bb,25,25);assert(table.concat(bb.data,',')==before)
child.background=color(100);child:paintTo(bb,25,25);child.background=color(204);child:paintTo(bb,25,25)
assert(table.concat(bb.data,',')==before,'highlight accumulated edge pixels')
print('PASS nested independent repaint and gray highlight reversal')
local untouched=frame(30,30,6,2,BB.COLOR_WHITE,leaf())
local custom=frame(30,30,6,2,BB.COLOR_WHITE,leaf());local custompaint=function()end;custom.paintTo=custompaint
M.attachPopupTree{movable={custom}};assert(custom.paintTo==custompaint and untouched.paintTo==native)
for _,opts in ipairs{{margin=2},{width=30},{height=30},{invert=true},{dim=true},{stripe_width=2},{inner_bordersize=1},{background={rgb=true}},{radius=0}} do
    local f=frame(30,30,6,2,BB.COLOR_WHITE,leaf(),opts);M.attachPopupTree{movable={f}}
    local n=calls;f:paintTo(bb,0,0);assert(calls==n+1)
end
local clipped=frame(30,30,6,2,BB.COLOR_WHITE,leaf());M.attachPopupTree{movable={clipped}}
local n=calls;clipped:paintTo(bb,100,80);assert(calls==n+1)
print('PASS native fallback for 10 complex/clipped cases; unrelated and existing custom frames untouched')
-- The production typography adapter only routes owned constructors of the three native dialog types.
local source=assert(io.open('ai/batch/flipside_ai_batch_typography.lua','rb')):read('*a')
local a=assert(source:find('local function popup(class,w)',1,true));local z=assert(source:find('function M.native',a,true))
local popup_env=setmetatable({package={loaded=loaded},require=function(k)
    if k=='flipside_ai_smooth_frame' then return M end
    if k=='flipside_popup_dismiss' then return {native=function(w)return w end} end
    if k=='ui/uimanager' then return {} end
    if k=='flipside_dialog_design' then return {withoutQuestion=function(w)w.question_removed=true;return w end} end
    error(k)
end},{__index=_G})
local popup=assert(load(source:sub(a,z-1)..'\nreturn popup','popup','t',popup_env))()
for _,kind in ipairs{'infomessage','buttondialog','confirmbox'} do
    local cls={};loaded['ui/widget/'..kind]=cls
    local f=frame(30,30,6,2,BB.COLOR_WHITE,leaf());local w={movable={f},icon='notice-question'}
    assert(popup(cls,w)==w and f.paintTo~=native)
    if kind=='confirmbox' then assert(w.question_removed) end
end
local f=frame(30,30,6,2,BB.COLOR_WHITE,leaf());popup({}, {movable={f}});assert(f.paintTo==native)
print('PASS scoped constructor integration for InfoMessage, ButtonDialog, ConfirmBox')
