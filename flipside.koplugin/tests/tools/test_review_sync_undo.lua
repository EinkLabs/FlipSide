-- Stage 4.4: run real exchange, exact Audit Undo, and recovery queue code.
local path='lib/statistics/flipside_learning_audit.lua'
local f=assert(io.open(path)); local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local modes=extract('local function normalizeReviewMode','local SYNC_LIMIT')
local codec=extract('local function syncEncode','local function syncEventRows')
local merge=extract('local function syncSameIdentity','local function syncCollect')
local serial=extract('local function syncSerialize','local function syncReadFile')
local api=assert(load([[local SYNC_LIMIT=16*1024*1024; local SYNC_EVENT_LIMIT=90000
local SYNC_MAGIC_V1='LEARNING_AUDIT_MANUAL_EXCHANGE_V1'
local SYNC_MAGIC='LEARNING_AUDIT_MANUAL_EXCHANGE_V2'
]]..modes..codec..merge..serial..'\nreturn {merge=syncMergeLists,serialize=syncSerialize,parse=syncParse,checksum=syncAdler32}'))()
local t=1796420000
local function ev(id,undo,word,hidden)
    return {event_key=id,word=word or 'word',review_time=t,got=1,undone=undo or 0,archived=0,hidden=hidden or 0,review_mode='meaning'}
end
local a,b='review-v1:a:1','review-v1:a:2'
local merged=assert(api.merge({ev(a),ev(b)},{ev(a,1),ev('review-v1:b:1')}))
assert(#merged==3 and merged[1].event_key==a and merged[1].undone==1 and merged[2].undone==0)
for i=1,5 do merged=assert(api.merge(merged,{ev(a),ev(b)})); assert(#merged==3 and merged[1].undone==1) end
assert(not api.merge({ev(a)},{ev(a,0,'other')}))
local data=assert(api.serialize(merged)); local parsed=assert(api.parse(data)); assert(#parsed==3 and parsed[1].undone==1)
assert(not api.parse(data:sub(1,-3)))
local old='LEARNING_AUDIT_MANUAL_EXCHANGE_V1\nE\tlearning-v2%3Aold%3A1\tword\t'..t..'\t1\t0\t0\t0\n'
assert(api.parse(old..'END\t1\t'..api.checksum(old)..'\n')[1].review_mode=='unknown')
print('PASS cloud exchange: two-device union, five repeated merges, stale copy cannot resurrect Undo, collisions, v1/v2 compatibility, damaged payload')
-- Exact audit target: execute production transaction logic against DB API double.
local rows={[a]={1,'word',t},[b]={2,'word',t}}; local ops,undone={},{}
local env=setmetatable({},{__index=_G})
env.withDB=function(fn) local ok,result=pcall(fn,{exec=function() end}); if ok then return result end; return nil,result end
env.sqlQuote=function(x)return "'"..x.."'"end
env.sqlRows=function(_,q)
    local k=q:match("op_key='([^']+)'")
    if k then return {event_seq={ops[k]}} end
    k=q:match("event_key='([^']+)'")
    local r=rows[k]; return r and {seq={r[1]},word={r[2]},review_time={r[3]}} or {}
end
env.execute=function(_,q,...)
    local x,y=...; if q:find('UPDATE audit_events',1,true) then undone[x]=true else ops[x]=y end
end
local undo=assert(load(extract('local function persistUndo(', 'local function writeJournal(')..'\nreturn persistUndo','undo','t',env))()
assert(undo('learning-undo-v4:'..a,'word',t)); assert(undone[1] and not undone[2]); assert(undo('learning-undo-v4:'..a,'word',t)); assert(not undone[2]); assert(undo('learning-undo-v4:'..b,'word',t)); assert(undone[2]); assert(undo('learning-undo-v4:review-v1:missing:1','word',t)==false)
print('PASS exact Audit Undo: distinct same-second targets, replay idempotence, missing target never guesses')
-- Existing LuaSettings format accepts old entries, while two new IDs in the
-- same second survive a simulated restart and are completed independently.
local store={pending={{word='legacy',timestamp=t}},sequence=1}
local settings={readSetting=function(_,k)return store[k] end,saveSetting=function(_,k,v)store[k]=v end,flush=function()end}
local libs={luasettings={open=function()return settings end},datastorage={getSettingsDir=function()return '/fake' end},util={makePath=function()end},['libs/libkoreader-lfs']={attributes=function()return 'file'end},flipside_diagnostics={report=function()end}}
local re=assert(loadfile('lib/database/flipside_undo_recovery.lua','t',setmetatable({require=function(k)return assert(libs[k])end},{__index=_G})))()
local journal=re.open(); assert(journal:add('word',t,a)); assert(journal:add('word',t,b)); assert(journal:add('word',t,b)); assert(#journal.pending==3)
journal=re.open(); local n,failed=journal:replay(function(word,ts,id) assert(ts==t); return id==a end); assert(n==1 and failed==2 and #journal.pending==2)
assert(journal:complete('word',t,b)); assert(#journal.pending==1 and journal.pending[1].word=='legacy')
assert(journal:complete('legacy',t)); assert(#journal.pending==0)
print('PASS Undo journal: legacy record, same-second IDs, restart, partial replay, exact completion')

-- Stage 4.5.21: production wire codec and union feeding production date aggregation.
local today=os.time{year=2026,month=12,day=5,hour=12}
local dateenv=setmetatable({os={time=os.time,date=function(fmt,stamp)return os.date(fmt,stamp or today)end},legacy={},legacy_disabled=false,archived={},legacy_hidden={}}, {__index=_G})
local statsSource=extract('local function normalizeReviewMode(', 'local function encodeReviewMode(')
    ..extract('local function syncIsVisible(', '-- Local resets/word deletion')
    ..extract('local function startDay(', 'local function parseCalendarDate(')
    ..extract('local function blankAccuracy()', '-- A small versioned snapshot')
local stats=assert(load(statsSource..'\nreturn {calc=calculateAllAccuracy,day=startDay}', 'merged stats','t',dateenv))()
local function event(key,age,mode,got)
    return {event_key='review-v1:'..key,word=key,review_time=stats.day(age)+120,got=got,undone=0,archived=0,hidden=0,review_mode=mode}
end
local function roundtrip(events) return assert(api.parse(assert(api.serialize(events)))) end
local function join(a,b) return assert(api.merge(roundtrip(a),roundtrip(b))) end
local A={event('a:1',0,'meaning',1),event('a:2',60,'meaning',0),event('a:3',365,'contextual',1)}
local B={event('b:1',10,'contextual',1),event('b:2',200,'sentence',0),event('b:3',89,'meaning',1),event('b:4',364,'sentence',1)}
local cloud=join(A,B); local left,right=join(A,cloud),join(B,cloud)
local function check(events,undo)
    local r=stats.calc(events).all
    assert(r.today.total==1 and r.week.total==1 and r.month.total==2)
    assert(r.quarter.total==4-undo and r.quarter.correct==3 and r.quarter.wrong==1-undo)
    assert(r.year.total==6-undo and r.year.correct==4 and r.year.wrong==2-undo)
    assert(r.overall.total==7-undo)
    local m=stats.calc(events)
    assert(m.sentence.year.total==2 and m.sentence.quarter.total==0)
    assert(m.meaning.quarter.total==3-undo and m.contextual.year.total==1)
end
check(left,0);check(right,0)
A[2].undone=1; cloud=join(A,cloud);left=join(left,cloud);right=join(right,cloud)
for _=1,3 do cloud=join(left,right);left=join(left,cloud);right=join(right,cloud);check(left,1);check(right,1) end
print('PASS extended review exchange: 7/30/90/365-day totals converge, model filters and remote Undo survive repeated wire roundtrips')
-- Adaptive uses separate wire tags for the presentation, never duplicate IDs.
local adaptive={event('adaptive:1',0,'adaptive_meaning',1),event('adaptive:2',0,'adaptive_contextual',0),event('adaptive:3',0,'adaptive_sentence',1)}
local received=roundtrip(adaptive)
for i,e in ipairs(received) do assert(e.review_mode==adaptive[i].review_mode) end
local union=join(A,adaptive);union=join(union,adaptive);assert(#union==#A+3)
adaptive[2].undone=1;union=join(union,adaptive);assert(#union==#A+3)
local counts=stats.calc(received)
assert(counts.all.overall.total==3 and counts.meaning.overall.total==1 and counts.contextual.overall.total==1 and counts.sentence.overall.total==1)
assert(stats.calc(join(received,adaptive)).all.overall.total==2)
print('PASS Adaptive exchange: three distinct presentation tags, deduplication, Undo, existing global exercise statistics')
