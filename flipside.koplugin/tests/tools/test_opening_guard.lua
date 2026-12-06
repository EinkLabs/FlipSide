-- Host-only: execute the exact production entry and private list show branch.
-- No device, user settings, database or network is involved.
local function read(path)
    local f=assert(io.open(path,'rb')); local s=f:read('*a'); f:close(); return s
end
local engine=read('lib/core/flipside_engine.lua')
local cards=read('lib/cards/flipside_flashcards.lua')
local a=engine:find('local openingFlipSide = false',1,true) or assert(engine:find('function VocabBuilder:onShowFlipSide()',1,true))
local b=assert(engine:find('\n-- The footer uses',a,true))
local c=assert(cards:find('    if isListWidget(widget) then\n        -- Register the native list',1,true))
local d=assert(cards:find('\n    -- No "List view"',c,true))
local bridge=cards:match('    isOpening = function%(%) return Flash%.auto_pending ~= nil end,') or ''
local function fixture()
    local state={created=0,starts=0,closed=0,stack={},queue={},warns=0}
    local env=setmetatable({}, {__index=_G})
    local plugin={ui={}}
    local function remove(w)
        for i,v in ipairs(state.stack) do if v==w then table.remove(state.stack,i); return end end
    end
    env.VocabBuilder=plugin
    env.Flash={}
    env.flashMode=function() return true end
    env.flashShown=function() return state.active==true end
    env.isListWidget=function(w) return w.vocabbuilder==plugin end
    env.logger={warn=function() state.warns=state.warns+1 end}
    env.VocabularyBuilderWidget={new=function(_,w)
        state.created=state.created+1
        if state.construct then state.construct() end
        w.onClose=function(self)
            state.closed=state.closed+1; remove(self)
            if plugin.widget==self then plugin.widget=nil end
            if state.cleanup then state.cleanup() end
        end
        return w
    end}
    env.orig_show=function(_,w)
        if state.show then state.show() end
        state.stack[#state.stack+1]=w
    end
    env.UIManager={isWidgetShown=function(_,w)
            for _,v in ipairs(state.stack) do if v==w then return true end end
            return false
        end,
        close=function(_,w) remove(w) end,
        getTopmostVisibleWidget=function()
            if state.top_error then error('top failure') end
            return state.stack[#state.stack]
        end,
        nextTick=function(_,cb)
            if state.schedule_error then error('schedule failure') end
            state.queue[#state.queue+1]=cb
        end}
    env.Flash.start=function(w)
        state.starts=state.starts+1
        assert(w==plugin.widget,'backing widget replaced during opening')
        if state.start then return state.start() end
        return true
    end
    env.package={loaded={}}
    local cleanup_start=assert(cards:find('function Flash.closeOpeningWidget(widget)',1,true))
    local cleanup_end=assert(cards:find('\n---------------------------------------------------------------- dictionary popup',cleanup_start,true))
    assert(load(cards:sub(cleanup_start,cleanup_end-1)..'\npackage.loaded.flipside_flashcards_menu_api = {'..bridge..'}\n'..engine:sub(a,b-1)
        ..'\nfunction UIManager:show(widget,...)\n'..cards:sub(c,d-1)..'\nend','opening','t',env))()
    function state.open() return plugin:onShowFlipSide() end
    function state.busy() local api=env.package.loaded.flipside_flashcards_menu_api; return api.isOpening and api.isOpening() or false end
    function state.tick() local q=state.queue; state.queue={}; for _,cb in ipairs(q) do cb() end end
    function state.owner() return plugin.widget end
    return state
end
local s=fixture()
s.construct=function() if s.created==1 then assert(s.open()) end end
s.show=function() if s.created==1 then assert(s.open()) end end
assert(s.open()); local owner=s.owner(); assert(s.created==1 and #s.queue==1 and s.busy())
assert(s.open() and s.owner()==owner and s.created==1 and #s.queue==1)
s.start=function() assert(s.busy()); assert(s.open()); assert(s.owner()==owner and s.created==1); return true end
s.tick(); assert(s.starts==1 and not s.busy() and #s.queue==0)
print('PASS constructor, native show, pending tick and actual start reentry')
for _,kind in ipairs({'covered','closed','returned_false','start_error','top_error','schedule_error','constructor_error','show_error'}) do
    s=fixture()
    if kind=='constructor_error' then s.construct=function() error('constructor failure') end
    elseif kind=='show_error' then s.show=function() error('show failure') end
    elseif kind=='schedule_error' then s.schedule_error=true
    elseif kind=='start_error' or kind=='returned_false' then
        s.start=function() if kind=='start_error' then error('start failure') end return false end
        s.cleanup=function() assert(s.busy()); assert(s.open()); assert(s.created==1) end
    end
    local ok=pcall(s.open)
    if kind=='schedule_error' or kind=='constructor_error' or kind=='show_error' then assert(not ok)
    else
        assert(ok and s.busy())
        if kind=='covered' then s.stack[#s.stack+1]={external=true}
        elseif kind=='closed' then s.owner():onClose()
        elseif kind=='top_error' then s.top_error=true end
        local tick_ok=pcall(s.tick)
        assert(tick_ok==(kind~='top_error'))
    end
    assert(not s.busy(),kind..': lock leaked')
    if kind=='covered' or kind=='closed' then assert(s.starts==0) end
    if kind=='start_error' or kind=='returned_false' then assert(s.closed==1 and s.starts==1 and s.warns==1) end
    s.construct=nil; s.show=nil; s.schedule_error=nil; s.top_error=nil; s.cleanup=nil; s.start=nil
    local before=s.created; assert(s.open()); assert(s.created==before+1 and s.busy()); s.tick(); assert(not s.busy())
    print('PASS release and retry after '..kind)
end
