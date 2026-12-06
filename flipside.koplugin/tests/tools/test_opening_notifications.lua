-- Host-only test: exact production lifecycle code with native-shaped stack ordering.
local function read(path)
    local f=assert(io.open(path,'rb'));local s=f:read('*a');f:close();return s
end
local function extract(s,a,b)
    local i=assert(s:find(a,1,true));return s:sub(i,assert(s:find(b,i+1,true))-1)
end
local e=read('lib/core/flipside_engine.lua')
local c=read('lib/cards/flipside_flashcards.lua')
local function fixture()
    local s={stack={},queue={},created=0,builds=0,changes=0,closed=0}
    local env=setmetatable({}, {__index=_G})
    local plugin={ui={}}
    local F={depth=0}; env.Flash=F
    env.VocabBuilder=plugin
    env.getPlugin=function() return s.plugin or plugin end
    env.isListWidget=function(w) return type(w)=='table' and w.vocabbuilder==env.getPlugin() and type(w.reloadItems)=='function' end
    env.flashMode=function() return true end
    env.logger={warn=function() end}
    env._=function(t) return t end
    env.DB={batchUpdateItems=function() s.saves=(s.saves or 0)+1 end}
    env.UIManager={_window_stack=s.stack,isWidgetShown=function(_,w)
        for _,v in ipairs(s.stack) do if v.widget==w then return true end end;return false
    end,getTopmostVisibleWidget=function()
        for i=#s.stack,1,-1 do if not s.stack[i].widget.invisible then return s.stack[i].widget end end
    end,
    close=function(_,w)
        if s.failClose and s.failClose(w) then error('native close failure') end
        for i,v in ipairs(s.stack) do if v.widget==w then table.remove(s.stack,i);s.closed=s.closed+1;break end end
    end,
    nextTick=function(_,cb) if s.schedule_error then error('schedule failure') end;s.queue[#s.queue+1]=cb end,
    forceRePaint=function() if s.paint_error then error('preparing paint failure') end end,setDirty=function() end}
    -- Same ordering as native UIManager: toast > modal > ordinary windows.
    env.orig_show=function(_,w)
        for i=#s.stack,0,-1 do
            local top=s.stack[i] and s.stack[i].widget
            if top and top.toast then
                if w.toast then table.insert(s.stack,i+1,{widget=w});break end
            elseif w.modal or not top or not top.modal then
                table.insert(s.stack,i+1,{widget=w});break
            end
        end
        if env.isListWidget(w) and s.onListShow then s.onListShow() end
        if s.afterShow then s.afterShow(w) end
    end
    env.VocabularyBuilderWidget={new=function(self,w)
        s.created=s.created+1;w.item_table={};w.reloadItems=function() end
        return setmetatable(w,{__index=self})
    end}
    env.replayPendingUndoStatistics=function() end
    env.newFlashInfo=function() return {modal=true,loading=true} end
    env.acquireDeck=function(ctx) if s.acquire then s.acquire(ctx) end;return {} end
    env.Flashcards={new=function(_,w)
        s.builds=s.builds+1;w._offerCramResetForEmptyDeck=function() end;w._armReviewClock=function() end
        -- Graphics are exercised independently by test_first_paint_guard.lua.
        w._completeOpeningRefresh=function(self)
            if s.refresh_fails then return false end
            self._first_paint_pending=false;return true
        end
        w.onClose=function(self)
            if s.flash_close_error then error('flash close hook failed') end
            self._closing=true;env.UIManager:close(self);self.on_close(false)
        end
        w._cancelWakeTasks=function() s.wake_stopped=true end
        w._stopReviewClock=function() s.clock_stopped=true end
        w.onListChanged=function() s.changes=s.changes+1 end
        w._stopDueWatch=function() s.stopped=(s.stopped or 0)+1 end
        if s.construct then s.construct() end
        return w
    end}
    env.package={loaded={}}
    local bridge=assert(c:match('    isOpening = function%(%) return Flash%.auto_pending ~= nil end,'))
    local active=c:match('    hasActiveSession = flashShown,') or ''
    local src=extract(c,'local function flashShown()','\n---------------------------------------------------------------- dictionary popup')
      ..extract(c,'local function liveList(current)','\n-- Builds the deck')
      ..extract(c,'function Flash.start(w, list_is_shown, auto_opened','\n---------------------------------------------------------------- menu compatibility')
      ..extract(e,'function VocabularyBuilderWidget:onClose()','\nfunction VocabularyBuilderWidget:onCancel()')
      ..extract(e,'local openingFlipSide = false','\n-- The footer uses')
      ..'\npackage.loaded.flipside_flashcards_menu_api={'..bridge..active..'}\n'
      ..'function UIManager:show(widget,...)\n'..extract(c,'    if isListWidget(widget) then\n        -- Register the native list','\n    -- No "List view"')..'\nreturn orig_show(self,widget,...) end\n'
      ..'return {watch=watchList,live=liveList}'
    s.api=assert(load(src,'notifications','t',env))()
    s.env=env;s.F=F;s.owner=plugin
    function s.open() return plugin:onShowFlipSide() end
    function s.tick() local q=s.queue;s.queue={};for _,cb in ipairs(q) do cb() end end
    function s.newList() return env.VocabularyBuilderWidget:new{vocabbuilder=plugin} end
    function s.close() local f=F.current;env.UIManager:close(f);f.on_close(false) end
    function s.show(w) env.UIManager:show(w) end
    function s.shown(w) return env.UIManager:isWidgetShown(w) end
    function s.remove(w) env.UIManager:close(w) end
    return s
end
-- Notifications must stay visible and never get closed by the opening code.
local function scenario(kind, when)
    local s=fixture()
    local external={name='Bookshelf'};external[kind]=true
    local books={name='Bookshelf library'};s.show(books)
    local function insert() s.show(external) end
    if when=='before' then insert()
    elseif when=='list_show' then s.onListShow=insert
    elseif when=='acquire' then s.acquire=insert
    elseif when=='construct' then s.construct=insert end
    assert(s.open());local owner=s.owner.widget
    if when=='deferred' then insert() end
    assert(s.open() and s.owner.widget==owner and s.created==1)
    s.tick()
    assert(s.F.auto_pending==nil,'opening guard leaked')
    assert(s.shown(books) and s.shown(external),'external widget unexpectedly removed')
    if kind=='toast' then
        assert(s.F.current and s.shown(s.F.current),'toast blocked opening: '..when)
        assert(s.F.current.menu_list==owner and s.shown(owner))
        assert(s.stack[#s.stack].widget==external,'toast order changed')
        s.remove(external);assert(s.env.UIManager:getTopmostVisibleWidget()==s.F.current)
        s.close();assert(s.owner.widget==nil and #s.stack==1)
    else
        assert(s.F.current==nil and s.owner.widget==nil and not s.shown(owner),'blocked opening left an invisible session: '..when)
        if when=='construct' then assert(s.stopped==1,'discarded due watcher remains armed') end
        s.remove(external);s.onListShow=nil;s.acquire=nil;s.construct=nil
        assert(s.open());s.tick();assert(s.F.current and s.shown(s.F.current),'retry failed')
        s.close();assert(#s.stack==1)
    end
    print('PASS '..kind..' '..when)
end
for _,when in ipairs({'before','list_show','deferred','acquire','construct'}) do
    scenario('toast',when);scenario('modal',when)
end
local s=fixture();local dialog={modal=true};local toast1={toast=true};local toast2={toast=true}
s.show(dialog);s.show(toast1);s.show(toast2);assert(s.open());local owner=s.owner.widget;s.tick()
assert(s.F.current==nil and s.owner.widget==nil and not s.shown(owner))
assert(s.shown(dialog) and s.shown(toast1) and s.shown(toast2))
print('PASS stacked toasts do not conceal a blocking modal')
s=fixture();assert(s.open());s.show({toast=true});s.show({toast=true});s.tick()
assert(s.F.current and s.shown(s.F.current));assert(#s.stack==4)
print('PASS multiple simultaneous toasts')
s=fixture();assert(s.open());local trap={invisible=true,modal=true};s.show(trap);s.tick()
assert(s.F.current==nil and s.owner.widget==nil and s.shown(trap))
print('PASS invisible non-toast input trap is not bypassed')
s=fixture();assert(s.open());local transient={modal=true};s.show(transient);s.remove(transient);s.tick()
assert(s.F.current and s.shown(s.F.current))
print('PASS notification gone before deferred start')

-- Model the standard close lifecycle after the graphics subsystem rejects
-- the opening. External notifications and the library must survive.
s=fixture();local books={name='Bookshelf'};local toast={toast=true}
s.show(books);s.show(toast);s.refresh_fails=true;assert(s.open());local owner=s.owner.widget;s.tick()
assert(not s.F.current and not s.owner.widget and not s.shown(owner) and not s.F.auto_pending)
assert(s.shown(books) and s.shown(toast) and #s.stack==2)
s.refresh_fails=false;assert(s.open());s.tick();assert(s.F.current and s.shown(s.F.current))
s.close();assert(#s.stack==2)
print('PASS failed initial refresh closes own session; toast survives and retry works')

-- Step 6: failure injection in actual extracted registration and deferred code.
for _,case in ipairs({'list_show_error','schedule_error','owner_replaced','backing_removed',
        'preparing_show_error','preparing_paint_error','acquire_error','card_show_error','close_hook_error','list_save_error','native_close_retry'}) do
    s=fixture();local library={name='Bookshelf'};local notice={toast=true}
    s.show(library);s.show(notice)
    local abandoned, replacement
    if case=='list_show_error' then s.onListShow=function() abandoned=s.owner.widget;error('after register') end
    elseif case=='schedule_error' then s.schedule_error=true
    elseif case=='preparing_show_error' then s.afterShow=function(w) if w.loading then error('loading registered') end end
    elseif case=='preparing_paint_error' then s.paint_error=true
    elseif case=='acquire_error' then s.acquire=function() error('deck failed') end
    elseif case=='card_show_error' then s.afterShow=function(w) if w.menu_list then error('card registered') end end
    elseif case=='close_hook_error' then s.refresh_fails=true;s.flash_close_error=true
    elseif case=='list_save_error' then s.refresh_fails=true;s.env.DB.batchUpdateItems=function() error('save hook failed') end
    elseif case=='native_close_retry' then
        s.refresh_fails=true;local failed=false
        s.failClose=function(w) if w.menu_list and not failed then failed=true;return true end end
    end
    local opened=pcall(s.open);abandoned=abandoned or s.owner.widget
    if case=='owner_replaced' then replacement=s.newList();s.owner.widget=replacement end
    if case=='backing_removed' then s.remove(abandoned) end
    assert(opened == (case~='list_show_error' and case~='schedule_error'))
    s.tick()
    assert(s.F.auto_pending==nil and s.F.current==nil,'failed session remained: '..case)
    assert(s.owner.widget==replacement,'incorrect owner cleared/retained: '..case)
    assert(not abandoned or not s.shown(abandoned),'orphan backing: '..case)
    assert(#s.stack==2 and s.shown(library) and s.shown(notice),'orphan or external loss: '..case)
    if case=='close_hook_error' then assert(s.wake_stopped and s.clock_stopped and s.stopped==1) end
    -- A load-error notice is legitimate and intentionally queued; not an orphan.
    s.queue={}
    s.onListShow=nil;s.schedule_error=nil;s.afterShow=nil;s.paint_error=nil;s.acquire=nil
    s.refresh_fails=nil;s.flash_close_error=nil;s.failClose=nil
    s.env.DB.batchUpdateItems=function() end
    assert(s.open());s.tick();assert(s.F.current and s.shown(s.F.current),'retry failed: '..case)
    s.close();assert(#s.stack==2)
    print('PASS orphan rollback '..case)
end
-- A driver/lifecycle that refuses both native close attempts cannot be
-- repaired by editing the native stack. Quarantine and retry on next open.
s=fixture();local library={name='Bookshelf'};local notice={toast=true}
s.show(library);s.show(notice);s.schedule_error=true
s.failClose=function(w) return w.vocabbuilder==s.owner end
local orphan;s.onListShow=function() orphan=s.owner.widget end
assert(not pcall(s.open));assert(s.shown(orphan) and s.F.retired_opening_widgets[orphan])
assert(orphan:handleEvent({handler='onGesture'})==true and orphan.skip_paint)
assert(s.owner.widget==nil and s.F.auto_pending==nil)
s.schedule_error=nil;s.onListShow=nil;assert(s.open());assert(not s.F.auto_pending and not s.owner.widget)
s.failClose=nil;assert(s.open());s.tick()
assert(not s.shown(orphan) and not next(s.F.retired_opening_widgets))
assert(s.F.current and s.shown(library) and s.shown(notice))
s.close();assert(#s.stack==2)
print('PASS persistent close error quarantines old input and retries on next open')
