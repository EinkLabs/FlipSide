-- Host integration of the seven opening protections. Reuse the existing
-- lifecycle fixture, but replace its graphics stub with production wrappers.
-- Does not claim actual KOReader/Bookshelf hardware execution.
local function read(path)
    local f=assert(io.open(path,'rb'));local s=f:read('*a');f:close();return s
end
local source=read('tests/tools/test_opening_notifications.lua')
local cut=assert(source:find('-- Notifications must stay visible',1,true))
local fixture=assert(load(source:sub(1,cut-1)..'\nreturn fixture','lifecycle fixture','t',_G))()
local cards=read('lib/cards/flipside_flashcards.lua')
local a=assert(cards:find('function Flashcards:handleEvent(event)',1,true))
local b=assert(cards:find('-- Old standalone Vocabulary Builder',a,true))
local graphics=cards:sub(a,b-1)
local policy=dofile('lib/ui/flipside_popup_dismiss.lua')
local function setup()
    local s=fixture();local env=s.env;local ui=env.UIManager
    env.Screen={bb={}};env.Device={};env.SleepTrace={blocked=function() end}
    s.inputs=0;s.paints=0;s.submissions=0;s.waits=0;s.refreshes={};s.pending={}
    env.InputContainer={handleEvent=function(_,event)
        if event.handler=='onGesture' or event.handler=='onKeyPress' then s.inputs=s.inputs+1 end
        return 'native'
    end}
    function env.Flashcards:paintTo(bb)
        assert(bb==env.Screen.bb);s.paints=s.paints+1
        if s.onPaint then s.onPaint(self) end
    end
    assert(load(graphics,'production graphics','t',env))()
    local new=env.Flashcards.new
    function env.Flashcards:new(w)
        local widget=new(self,w);widget._completeOpeningRefresh=nil
        widget[1]={};widget.dimen={x=0,y=0,w=710,h=1024}
        return setmetatable(widget,{__index=self})
    end
    function ui:_refresh(mode,region,dither)
        s.pending[#s.pending+1]={mode,region,dither}
    end
    local native=ui._refresh
    policy.installReviewRefreshPolicy(ui,env.Device,function() return s.F.current end)
    assert(ui._refresh==native,'global refresh queue intercepted')
    function ui:setDirty(widget,mode,region,dither)
        if type(mode)=='function' then s.pending[#s.pending+1]=mode
        else self:_refresh(mode,region,dither) end
        if widget==s.F.current and widget then assert(mode=='ui' and region==widget.dimen) end
    end
    function s.blocked()
        local f=assert(s.F.current)
        assert(f:handleEvent({handler='onGesture'})==true)
        assert(f:handleEvent({handler='onKeyPress'})==true)
        assert(s.inputs==0,'input reached invisible card')
    end
    function ui:forceRePaint()
        local f=s.F.current
        if f then
            s.blocked()
            if s.onBeforePaint then s.onBeforePaint(f) end
            if not s.skipPaint then f:paintTo(env.Screen.bb,0,0) end
            s.blocked()
            if s.onSubmit then s.onSubmit(f) end
        end
        for _,r in ipairs(s.pending) do
            if type(r)=='function' then r={r()} end
            s.refreshes[#s.refreshes+1]=r
        end
        s.pending={}
        if f then s.submissions=s.submissions+1;s.blocked() end
    end
    function ui:waitForVSync()
        s.blocked();s.waits=s.waits+1
        if s.onWait then s.onWait(s.F.current) end
    end
    s.library={name='Bookshelf library'};s.notice={toast=true,name='Bookshelf notice'}
    s.show(s.library)
    function s.notify()
        s.show(s.notice)
        ui:setDirty(s.notice,'full','external',true)
        ui:setDirty(s.notice,function() return 'flashpartial','deferred',false end)
    end
    function s.externalIntact()
        assert(s.shown(s.library) and s.shown(s.notice))
        local full,partial=false,false
        for _,r in ipairs(s.refreshes) do
            if r[2]=='external' then assert(r[1]=='full' and r[3]==true);full=true end
            if r[2]=='deferred' then assert(r[1]=='flashpartial' and r[3]==false);partial=true end
        end
        assert(full and partial,'external refresh lost')
    end
    function s.success()
        local f=assert(s.F.current);assert(s.shown(f) and not f._first_paint_pending)
        assert(s.owner.widget==f.menu_list and s.shown(f.menu_list) and not s.F.auto_pending)
        assert(s.inputs==0 and s.paints==1 and s.submissions==1)
        assert(f:handleEvent({handler='onGesture'})=='native' and s.inputs==1)
        assert(s.open() and s.F.current==f and s.created==1)
        s.externalIntact();s.close();assert(#s.stack==2 and not s.owner.widget)
    end
    return s
end
for _,when in ipairs({'before','deferred','acquire','construct','before_paint','paint','submit','wait'}) do
    local s=setup()
    local function trigger() s.notify();assert(s.open()) end
    if when=='before' then s.notify()
    elseif when=='acquire' then s.acquire=trigger
    elseif when=='construct' then s.construct=trigger
    elseif when=='before_paint' then s.onBeforePaint=trigger
    elseif when=='paint' then s.onPaint=trigger
    elseif when=='submit' then s.onSubmit=trigger
    elseif when=='wait' then s.onWait=trigger end
    -- Wait-stage refresh requests can arrive after the first submission; let
    -- the next native repaint process them rather than reenter the barrier.
    assert(s.open());if when=='deferred' then trigger() end
    assert(s.open());s.tick()
    if when=='wait' then
        -- Native queue remains intact and is processed on the next cycle.
        for _,r in ipairs(s.pending) do if type(r)=='function' then r={r()} end;s.refreshes[#s.refreshes+1]=r end
        s.pending={}
    end
    s.success();print('PASS simultaneous toast and duplicate open: '..when)
end
for _,case in ipairs({'paint_error','submit_error','wait_error','buffer_change','no_paint','modal_submit','modal_wait','close_error','no_wait_api'}) do
    local s=setup();s.notify();local modal={modal=true,name='External dialog'};local failed
    if case=='paint_error' then s.onPaint=function() error('paint failed') end
    elseif case=='submit_error' then s.onSubmit=function() error('submit failed') end
    elseif case=='wait_error' then s.onWait=function() error('wait failed') end
    elseif case=='buffer_change' then s.onWait=function() s.env.Screen.bb={} end
    elseif case=='no_paint' then s.skipPaint=true
    elseif case=='modal_submit' then s.onSubmit=function() s.show(modal) end
    elseif case=='modal_wait' then s.onWait=function() s.show(modal) end
    elseif case=='close_error' then
        s.onSubmit=function() error('submit failed') end
        s.failClose=function(w) return w.menu_list~=nil end
        s.afterShow=function(w) if w.menu_list then failed=w end end
    elseif case=='no_wait_api' then s.env.UIManager.waitForVSync=nil end
    assert(s.open());s.tick();s.externalIntact()
    if case=='no_wait_api' then s.success()
    else
        assert(not s.F.current and not s.F.auto_pending and not s.owner.widget and s.inputs==0)
        if case=='close_error' then
            assert(s.shown(failed) and s.F.retired_opening_widgets[failed])
            assert(failed:handleEvent({handler='onGesture'})==true and s.inputs==0)
        else assert(#s.stack==(s.shown(modal) and 3 or 2)) end
        if case:find('modal',1,true) then assert(s.shown(modal));s.remove(modal) end
        s.onPaint=nil;s.onSubmit=nil;s.onWait=nil;s.skipPaint=nil;s.failClose=nil;s.afterShow=nil
        s.paints=0;s.submissions=0;s.waits=0;s.created=0
        assert(s.open());s.tick();s.success()
        if failed then assert(not s.shown(failed) and not next(s.F.retired_opening_widgets)) end
    end
    print('PASS combined failure/retry: '..case)
end
print('PASS integrated opening: 17 scenarios (host simulation)')
