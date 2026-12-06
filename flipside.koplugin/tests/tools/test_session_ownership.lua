-- Host-only test of production lifecycle fragments, not a native device test.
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
    env.UIManager={isWidgetShown=function(_,w)
        for _,v in ipairs(s.stack) do if v==w then return true end end;return false
    end,getTopmostVisibleWidget=function() return s.stack[#s.stack] end,
    close=function(_,w) for i,v in ipairs(s.stack) do if v==w then table.remove(s.stack,i);s.closed=s.closed+1;break end end end,
    nextTick=function(_,cb) s.queue[#s.queue+1]=cb end,forceRePaint=function() end,setDirty=function() end}
    env.orig_show=function(_,w) s.stack[#s.stack+1]=w end
    env.VocabularyBuilderWidget={new=function(self,w)
        s.created=s.created+1;w.item_table={};w.reloadItems=function() end
        return setmetatable(w,{__index=self})
    end}
    env.replayPendingUndoStatistics=function() end
    env.newFlashInfo=function() return {} end
    env.acquireDeck=function(ctx) if s.acquire then s.acquire(ctx) end;return {} end
    env.Flashcards={new=function(_,w)
        s.builds=s.builds+1;w._offerCramResetForEmptyDeck=function() end;w._armReviewClock=function() end
        -- Graphics are exercised independently by test_first_paint_guard.lua.
        w._completeOpeningRefresh=function(self) self._first_paint_pending=false;return true end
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
    s.api=assert(load(src,'session','t',env))()
    s.env=env;s.F=F;s.owner=plugin
    function s.open() return plugin:onShowFlipSide() end
    function s.tick() local q=s.queue;s.queue={};for _,cb in ipairs(q) do cb() end end
    function s.newList() return env.VocabularyBuilderWidget:new{vocabbuilder=plugin} end
    function s.close() local f=F.current;env.UIManager:close(f);f.on_close(false) end
    return s
end
local s=fixture();assert(s.open());s.tick();local first=s.F.current;local list=s.owner.widget
assert(first and first.menu_list==list and #s.stack==2)
assert(s.open());assert(s.owner.widget==list and s.created==1 and #s.stack==2 and #s.queue==0,'duplicate active session replaced owner')
print('PASS duplicate public opening while active')
local other=s.newList();s.owner.widget=other;s.env.UIManager:show(other)
assert(s.owner.widget==list and #s.stack==2,'duplicate native list replaced owner')
s.env.UIManager:show(list);assert(#s.stack==2)
assert(s.F.start(list,true,true));assert(not s.F.start(other,true,true));assert(s.builds==1)
print('PASS duplicate native registration and mismatched start')
s.api.watch(other);other:reloadItems();assert(s.changes==0);list:reloadItems();assert(s.changes==1)
print('PASS stale list reload is isolated')
s.close();assert(s.owner.widget==nil and s.F.current==nil and #s.stack==0)
assert(s.open());s.tick();local second=s.F.current;local secondList=s.owner.widget
s.F.menu_for=second;local saves=s.saves;first.on_close(false);list:onClose();assert(s.saves==saves)
assert(s.F.current==second and s.F.menu_for==second and s.owner.widget==secondList and #s.stack==2,'late close lost new session')
print('PASS late card and list close cannot clear replacement')
s.close();assert(s.open());local pending=s.owner.widget;local rogue=s.newList();s.owner.widget=rogue;s.env.UIManager:show(rogue)
assert(s.owner.widget==pending and #s.queue==1 and #s.stack==1);s.tick();assert(s.F.current.menu_list==pending)
print('PASS duplicate native request while pending')
s=fixture();assert(s.open());s.owner.widget=s.newList();s.tick();assert(s.builds==0 and s.F.auto_pending==nil)
print('PASS deferred start rejects replaced owner')
s=fixture();assert(s.open());s.acquire=function() s.owner.widget=s.newList() end;s.tick();assert(s.builds==0 and s.F.current==nil and s.F.auto_pending==nil)
print('PASS ownership rechecked after deck acquisition')
s=fixture();assert(s.open());s.tick();local owned=s.owner.widget;local foreign={widget={}};s.plugin=foreign
assert(s.api.live(owned)==owned);s.plugin=nil
local hidden=s.newList();s.owner.widget=hidden;assert(s.api.live(owned)==owned)
print('PASS backing lookup cannot adopt foreign or hidden lists')

s=fixture();assert(s.open());s.construct=function() s.owner.widget=s.newList() end;s.tick()
assert(s.builds==1 and s.stopped==1 and s.F.current==nil and s.F.auto_pending==nil)
print('PASS ownership rechecked after construction and abandoned watcher stopped')
