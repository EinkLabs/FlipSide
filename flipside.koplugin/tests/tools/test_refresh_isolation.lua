-- Host regression: shared queue has no request owner, including deferred
-- callbacks and native recursive merges. Exercise the actual compatibility
-- function and manual gesture helper, with a native-shaped queue double.
local M=dofile('lib/ui/flipside_popup_dismiss.lua')
local function fixture(eink)
    local calls={}
    local ui={}
    local owner={state='card'}
    local device={hasEinkScreen=function() return eink end}
    function ui:isWidgetShown(w) return w==owner end
    function ui:_refresh(mode,region,dither)
        calls[#calls+1]={mode,region,dither}
        if mode=='full' and region=='merge' then self:_refresh('flashui','child',false) end
        return 'native-result',nil,42
    end
    function ui:setDirty(widget,mode,region,dither)
        if type(mode)=='function' then self.deferred=mode; return end
        return self:_refresh(mode,region,dither)
    end
    local native=ui._refresh
    M.installReviewRefreshPolicy(ui,device,function() return owner end)
    return ui,owner,device,calls,native
end
local ui,owner,device,calls,native=fixture(true)
local modes={'full','flashui','flashpartial','partial','[partial]','ui','fast'}
for _,mode in ipairs(modes) do
    local region={x=10,y=20,w=100,h=90}
    local a,b,c=ui:setDirty({name='Bookshelf'},mode,region,true)
    local r=calls[#calls]
    assert(r[1]==mode,'external mode changed: '..mode)
    assert(r[2]==region and r[3]==true and a=='native-result' and b==nil and c==42)
end
assert(ui._refresh==native,'native queue replaced')
print('PASS seven external refresh modes, exact region/dither and return values')
ui:setDirty({name='Bookshelf'},function() return 'flashpartial','toast-area',false end)
ui:_refresh(ui.deferred())
assert(calls[#calls][1]=='flashpartial' and calls[#calls][2]=='toast-area')
ui:_refresh('full','merge',true)
assert(calls[#calls-1][1]=='full' and calls[#calls][1]=='flashui')
print('PASS deferred notification and native recursive merge')
for _,state in ipairs({'opening','sleeping','closing','active'}) do
    owner._first_paint_pending=state=='opening';owner._sleep_paused=state=='sleeping';owner._closing=state=='closing'
    device.screen_saver_mode=state=='sleeping'
    ui:_refresh('full','external')
    assert(calls[#calls][1]=='full')
end
print('PASS external refresh unchanged during all four lifecycle states')
local a,b,c=M.manualReviewRefresh(ui)
assert(calls[#calls][1]=='full' and a=='native-result' and b==nil and c==42)
ui:setDirty(owner,'ui','card-region',false)
assert(calls[#calls][1]=='ui' and calls[#calls][2]=='card-region')
ui._refresh=function() error('driver error') end
assert(not pcall(M.manualReviewRefresh,ui),'native errors must propagate')
print('PASS manual full refresh, local ui refresh and error propagation')
local android,_,_,androidcalls,androidnative=fixture(false)
android:_refresh('partial','external')
assert(android._refresh==androidnative and androidcalls[1][1]=='partial')
local cards=assert(io.open('lib/cards/flipside_flashcards.lua','rb')):read('*a')
assert(not cards:find('%.installReviewRefreshPolicy%('),'startup still installs global policy')
assert(cards:find('return "ui", self.dimen',1,true))
assert(cards:find('manualReviewRefresh(UIManager)',1,true))
assert(cards:find('UIManager:setDirty(self, "ui", self.dimen)',1,true))
print('PASS LCD path and production startup/local/manual/initial-refresh wiring')
