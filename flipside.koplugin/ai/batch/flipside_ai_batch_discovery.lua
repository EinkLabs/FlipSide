-- Batch AI Define stage 1. Read-only discovery; no UI, network, timers or writes.
-- Call begin once, then step in bounded slices on later UI ticks. A partial
-- scan must never be treated as a complete queue. Revalidate before any save.
local M={}
local Context=require('flipside_ai_context')
local valid_filters={all=true,book=true,today=true,yesterday=true,never_reviewed=true}
local function dayStart(now,offset)
    local t=os.date('*t',now)
    return os.time{year=t.year,month=t.month,day=t.day-offset,hour=0,min=0,sec=0}
end
local function config(opts)
    opts=opts or {}
    if type(opts)~='table' then return nil,'Invalid batch options.' end
    local scope=opts.scope or 'all'
    if scope~='all' and scope~='book' and scope~='collection' then return nil,'Invalid batch scope.' end
    local quantity=opts.meanings_per_card or 1
    if type(quantity)~='number' or quantity<1 or quantity>5 or quantity%1~=0 then return nil,'Invalid meanings per card.' end
    local filter
    if scope=='book' then filter={kind='book',book=opts.book}
    elseif scope=='collection' then
        if type(opts.filter)~='table' then return nil,'Select a collection first.' end
        filter={kind=opts.filter.kind,book=opts.filter.book}
    else filter={kind='all'} end
    if not valid_filters[filter.kind] then return nil,'Invalid batch collection.' end
    if filter.kind=='book' and (type(filter.book)~='string' or filter.book=='') then return nil,'Select a book first.' end
    local mode=opts.mode or 'generate'
    if mode~='generate' and mode~='add' then return nil,'Invalid batch mode.' end
    return {scope=scope,filter=filter,quantity=quantity,mode=mode}
end
-- Explicit dependencies keep this module testable without loading KOReader UI.
-- Production uses the exact context builders and complete SQLite reader from
-- the existing flashcards bridge; no partial catalog fallback is permitted.
function M.begin(opts,deps)
    local cfg,err=config(opts); if not cfg then return nil,err end
    deps=deps or {}
    local api=deps.api or package.loaded.flipside_flashcards_menu_api
    if type(api)~='table' then return nil,'Flashcard catalog unavailable.' end
    local ok,scan,why=pcall(function()
        local cards=api.readBatchCatalog()
        if type(cards)~='table' or cards.full_catalog~=true then return nil,'Complete card catalog unavailable.' end
        local native,e=(deps.native or require('flipside_saved_meanings')).meaningPresenceSnapshot(nil,nil,cfg.mode=='add')
        if type(native)~='function' then return nil,e or 'Saved dictionary meanings unavailable.' end
        local ai,a=(deps.ai or require('flipside_ai_context_store')).meaningPresenceSnapshot(nil,cfg.mode=='add')
        if type(ai)~='function' then return nil,a or 'Saved AI meanings unavailable.' end
        local now=deps.now or os.time()
        return {cards=cards,api=api,native=native,ai=ai,cfg=cfg,today=dayStart(now,0),yesterday=dayStart(now,1),
            cursor=1,seen={},tasks={},stats={catalog=#cards,scanned=0,in_scope=0,existing=0,invalid=0,duplicates=0,eligible=0},done=false}
    end)
    if not ok then return nil,'Could not read batch discovery data.' end
    return scan,why
end
local function visit(s,card)
    if type(card)~='table' then s.stats.invalid=s.stats.invalid+1;return end
    if not s.api.batchCollectionMatches(card,s.cfg.filter,s.today,s.yesterday) then return end
    s.stats.in_scope=s.stats.in_scope+1
    local c=Context.capture(card,s.api.buildSentence(card),s.api.buildSurrounding(card))
    if not c then s.stats.invalid=s.stats.invalid+1;return end
    local key=Context.key(c,'')
    if s.seen[key] then s.stats.duplicates=s.stats.duplicates+1;return end
    s.seen[key]=true
    local baseline
    if s.cfg.mode=='add' then
        local n,nrows=s.native(card.word,card.highlight);local a,arows=s.ai(c)
        if not n and not a then return end
        baseline=require('flipside_ai_batch_baseline').clean{native=nrows or {},ai=arows or {}}
        if not baseline or (n and not nrows) or (a and not arows) then s.stats.invalid=s.stats.invalid+1;return end
    elseif s.native(card.word,card.highlight) or s.ai(c) then s.stats.existing=s.stats.existing+1;return end
    local generates=s.cfg.mode=='add' and 0 or 1
    s.tasks[#s.tasks+1]={word=card.word,context_key=key,context=c,created=card.created,baseline=baseline,
        meanings_per_card=s.cfg.quantity,generate_count=generates,add_count=s.cfg.quantity-generates}
    s.stats.eligible=s.stats.eligible+1
end
function M.step(s,budget)
    if type(s)~='table' then return nil,'Invalid scan.' end
    if s.error then return nil,s.error end
    if s.done then return true end
    budget=math.max(1,math.min(64,math.floor(tonumber(budget) or 16)))
    local ok=pcall(function()
        for _=1,budget do
            if s.cursor>#s.cards then break end
            visit(s,s.cards[s.cursor]);s.cursor=s.cursor+1;s.stats.scanned=s.stats.scanned+1
        end
    end)
    if not ok then s.error='Could not inspect saved card meanings.';s.tasks={};return nil,s.error end
    if s.cursor>#s.cards then s.done=true;s.cards=nil;s.seen=nil;s.native=nil;s.ai=nil;s.api=nil end
    return s.done
end
function M.result(s)
    if type(s)~='table' then return nil,'Invalid scan.' end
    if not s.done or s.error then return nil,s.error or 'Discovery is incomplete.' end
    return {tasks=s.tasks,stats=s.stats,scope=s.cfg.scope,filter=s.cfg.filter,
        mode=s.cfg.mode,meanings_per_card=s.cfg.quantity,estimated_requests=#s.tasks*s.cfg.quantity}
end
return M
