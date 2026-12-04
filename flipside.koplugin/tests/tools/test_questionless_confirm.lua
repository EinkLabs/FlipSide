-- Host-only geometry/lifecycle double; models the native ConfirmBox layout.
package.path='./?.lua;'..package.path
require('lib.core.flipside_loader').install()
local D=require('flipside_dialog_design')
local T=require('flipside_ai_batch_typography')
local function leaf(w,h,extra)
    local x=extra or {};x.getSize=function(self)return {w=w,h=h}end;x.free=function(self)assert(not self.freed);self.freed=true end;return x
end
local function group(children,horizontal)
    children.resetLayout=function(self)self.cached=nil end
    children.getSize=function(self)
        if not self.cached then
            local w,h=0,0
            for _,x in ipairs(self)do local z=x:getSize();if horizontal then w=w+z.w;h=math.max(h,z.h)else w=math.max(w,z.w);h=h+z.h end end
            self.cached={w=w,h=h}
        end
        return self.cached
    end
    return children
end
local face={size=17}
package.loaded['ui/font']={getFace=function()return face end}
package.loaded['ui/widget/textboxwidget']={new=function(_,o)return leaf(o.width,math.ceil(#o.text*9/o.width)*20,o)end}
local Native={icon='notice-question'}
function Native:new(o)
    local w=setmetatable(o,{__index=self})
    local icon=leaf(36,36,{icon=w.icon});local span=leaf(12,0)
    local text=package.loaded['ui/widget/textboxwidget']:new{text=w.text,face=face,width=w.width or 200}
    local g=group({text},false);local row=group({icon,span,g},true)
    local buttons=leaf(row:getSize().w,40,{cancel=w.cancel_callback,ok=w.ok_callback})
    local v=group({row,leaf(0,8),buttons},false);v:getSize();w.movable={{v}};w.text_group=g;w.text_widget_width=text.width;w.original={icon,span,text,buttons};return w
end
package.loaded['ui/widget/confirmbox']=Native
for _,width in ipairs{160,200,320,640}do
 local c,o=0,0
 local opts={width=width,text='Permanently delete ALL saved meanings for somehow?',cancel_callback=function()c=c+1 end,ok_callback=function()o=o+1 end,flush_events_on_show=true,dismissable=false}
 local w=T.class(Native):new(opts);local v=w.movable[1][1];local row=v[1]
 assert(#row==1 and row[1]==w.text_group and w.text_widget_width==width+48)
 assert(w.text_group[1].text==opts.text and w.text_group[1].face==face)
 assert(w.original[1].freed and w.original[2].freed and w.original[3].freed and not w.original[4].freed)
 assert(v[3]==w.original[4] and v:getSize().w==width+48)
 assert(w.flush_events_on_show and w.dismissable==false and c==0 and o==0)
 v[3].cancel();v[3].ok();assert(c==1 and o==1)
 assert(D.withoutQuestion(w)==w and #row==1)
 local external=Native:new(opts);assert(#external.movable[1][1][1]==3 and not external.original[1].freed)
 local warning=T.native(Native,{width=width,text='Warning',icon='notice-warning'});assert(#warning.movable[1][1][1]==3)
end
local unknown={icon='notice-question'};assert(D.withoutQuestion(unknown)==unknown)
assert(require('lib.ui.flipside_dialog_design')==D and require('lib/ui/flipside_dialog_design')==D)
print('PASS scoped confirmation layout, 4 widths, callbacks, original text, other icons, native isolation and fallback')
