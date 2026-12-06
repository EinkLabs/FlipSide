-- Host regression of exact production input, paint and refresh wrappers.
-- Native-shaped simulation: paints happen before queued driver submission;
-- neither the drawing alone nor a failed submission may release input.
local f=assert(io.open('lib/cards/flipside_flashcards.lua','rb'))
local code=f:read('*a');f:close()
local start=assert(code:find('function Flashcards:handleEvent(event)',1,true),'first-paint event gate missing')
local stop=assert(code:find('-- Old standalone Vocabulary Builder',start,true))
assert(code:find('flash = Flashcards:new{\n        _first_paint_pending = true',1,true),'gate must be armed before constructor')
assert(code:find('and not self._first_paint_pending',1,true),'unpainted study time must not accrue')
assert(code:find('if not flash:_completeOpeningRefresh() then',1,true),'initial refresh must be confirmed before opening returns')
local function fixture()
    local s={draws=0,children=0,lifecycle=0,trace=0,shown=true,dirty=0,refreshes=0,waits=0}
    local env=setmetatable({}, {__index=_G})
    env.Device={};env.Screen={bb={}};env.Flash={};env.logger={warn=function() end}
    env.UIManager={isWidgetShown=function(_,w) return s.shown and w==s.widget end}
    env.SleepTrace={blocked=function() s.trace=s.trace+1 end}
    env.InputContainer={handleEvent=function(self,event)
        if event.handler=='onSuspend' or event.handler=='onCloseWidget' or event.handler=='onClose' then s.lifecycle=s.lifecycle+1 else s.children=s.children+1 end
        return 'native-dispatch'
    end}
    env.Flashcards={paintTo=function(self,bb)
        if not self[1] or self.skip_paint then return end
        if s.fail then error('native paint failed') end
        s.draws=s.draws+1
        if s.during then s.during() end
        return 'native-paint'
    end}
    assert(load(code:sub(start,stop-1),'first-paint','t',env))()
    s.widget=setmetatable({[1]={},_first_paint_pending=true,dimen={x=0,y=0,w=710,h=1024}},{__index=env.Flashcards})
    env.Flash.current=s.widget
    env.UIManager._window_stack={{widget={name='Bookshelf'}},{widget=s.widget}}
    s.env=env
    function s.input(handler) return s.widget:handleEvent({handler=handler or 'onGesture'}) end
    function s.paint(bb) return s.widget:paintTo(bb or env.Screen.bb,0,0) end
    function s.blocked() assert(s.input()==true and s.widget._first_paint_pending) end
    function s.complete() return s.widget:_completeOpeningRefresh() end
    function env.UIManager:setDirty(w,mode,region)
        assert(w==s.widget and mode=='ui' and region==s.widget.dimen and region.w==710 and region.h==1024)
        s.blocked();s.dirty=s.dirty+1
        if s.dirty_fail then error('dirty failed') end
    end
    function env.UIManager:forceRePaint()
        s.blocked()
        if not s.no_paint then s.paint(s.offscreen and {} or nil) end
        s.blocked() -- exact point that used to release input too early
        if s.refresh_fail then error('driver submission failed') end
        s.refreshes=s.refreshes+1
        if s.after_refresh then s.after_refresh() end
    end
    function env.UIManager:waitForVSync()
        s.blocked();assert(s.refreshes==1);s.waits=s.waits+1
        if s.wait_fail then error('native wait failed') end
        if s.after_wait then s.after_wait() end
    end
    return s
end
local s=fixture()
for _,handler in ipairs({'onGesture','onKeyPress','onKeyRepeat','onKeyRelease','onTapCard','onDoubleTapCard','onHoldCard','onSwipeCards','onMultiSwipe'}) do assert(s.input(handler)==true) end
assert(s.children==0,'invisible child buttons received input')
print('PASS all nine input event paths consumed before child dispatch')
for _,handler in ipairs({'onSuspend','onCloseWidget','onClose'}) do assert(s.input(handler)=='native-dispatch') end
assert(s.lifecycle==3)
print('PASS lifecycle events preserved')
s.during=function() s.blocked() end
assert(s.paint()=='native-paint');s.blocked()
assert(s.complete());assert(not s.widget._first_paint_pending and s.draws==2 and s.children==0)
assert(s.input()=='native-dispatch' and s.children==1)
assert(s.dirty==1 and s.refreshes==1 and s.waits==1)
assert(s.complete() and s.dirty==1,'repeat completion caused redundant refresh')
print('PASS standalone paint never unlocks; complete driver submission and native wait unlock once; no replay')
for _,case in ipairs({'offscreen','missing_child','skipped','unregistered','stale','closing','sleep','screensaver','paint_error','retired_during_paint','suspended_during_paint','no_paint','dirty_error','refresh_error','wait_error','buffer_changed','modal_before','modal_after_refresh','retired_after_wait','poweroff','reentrant'}) do
    s=fixture()
    if case=='offscreen' then s.offscreen=true
    elseif case=='missing_child' then s.widget[1]=nil
    elseif case=='skipped' then s.widget.skip_paint=true
    elseif case=='unregistered' then s.shown=false
    elseif case=='stale' then s.env.Flash.current={}
    elseif case=='closing' then s.widget._closing=true
    elseif case=='sleep' then s.widget._sleep_paused=true
    elseif case=='screensaver' then s.env.Device.screen_saver_mode=true
    elseif case=='paint_error' then s.fail=true
    elseif case=='retired_during_paint' then s.during=function() s.env.Flash.current={} end
    elseif case=='suspended_during_paint' then s.during=function() s.env.Device.screen_saver_mode=true end
    elseif case=='no_paint' then s.no_paint=true
    elseif case=='dirty_error' then s.dirty_fail=true
    elseif case=='refresh_error' then s.refresh_fail=true
    elseif case=='wait_error' then s.wait_fail=true
    elseif case=='buffer_changed' then s.after_refresh=function() s.env.Screen.bb={} end
    elseif case=='modal_before' then table.insert(s.env.UIManager._window_stack,{widget={modal=true}})
    elseif case=='modal_after_refresh' then s.after_refresh=function() table.insert(s.env.UIManager._window_stack,{widget={modal=true}}) end
    elseif case=='retired_after_wait' then s.after_wait=function() s.env.Flash.current={} end
    elseif case=='poweroff' then s.env.UIManager._entered_poweroff_stage=true
    elseif case=='reentrant' then s.widget._opening_refresh_active=true end
    assert(not s.complete(),'incorrect unlock: '..case)
    s.blocked();assert(s.children==0)
    if case~='reentrant' then assert(not s.widget._opening_refresh_active and not s.widget._opening_painted_buffer) end
    print('PASS no unlock: '..case)
end
s=fixture();table.insert(s.env.UIManager._window_stack,{widget={toast=true}});assert(s.complete());assert(s.input()=='native-dispatch');assert(#s.env.UIManager._window_stack==3)
print('PASS ordinary toast stays in stack; review refresh completes')
s=fixture();s.env.UIManager.waitForVSync=nil;assert(s.complete() and s.waits==0 and s.refreshes==1)
print('PASS compatibility with backend lacking wait API')
s=fixture();s.refresh_fail=true;assert(not s.complete());s.blocked();s.refresh_fail=false;assert(s.complete())
print('PASS failed refresh does not leak active flag; subsequent attempt requires fresh paint')
local t=fixture();t.blocked();assert(t.complete() and t.input()=='native-dispatch')
print('PASS independent new-session barrier')
