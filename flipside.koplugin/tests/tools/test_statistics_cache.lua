-- Production cache lifecycle with isolated revision, filesystem and clock doubles.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb'))
local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local now=os.time{year=2026,month=12,day=5,hour=12}
local local_rev,remote_rev,scans,writes=0,0,0,0
local saved,events,records=nil,{},{}
local metadata_ok,write_ok=true,true
local bump_during_scan=false
local settings={readSetting=function(_,key,default) if key=='records' then return records end;return saved or default end,
    saveSetting=function(_,key,v) assert(key=='global_snapshot');saved=v end,
    flush=function() writes=writes+1;if not write_ok then error('write failed') end end}
local env=setmetatable({DIR='/nonexistent-flipside-test',DB_PATH='local',SYNC_DB_PATH='remote',
    schema_ready=true,sync_schema_ready=true,legacy={},legacy_disabled=false,archived={},legacy_hidden={},
    LuaSettings={open=function()return settings end}, lfs={attributes=function()return nil end},
    os={time=os.time,date=function(fmt,t)return os.date(fmt,t or now) end},
    withDB=function(fn)return fn('local') end,withSyncDB=function(fn)return fn('remote') end,
    sqlRows=function(db)return {revision={db=='local' and local_rev or remote_rev}} end,
    warn=function()end,loadMetadata=function()return metadata_ok,'metadata failed' end,
    syncCollect=function(word,strict)
        assert(strict);scans=scans+1
        if bump_during_scan then local_rev=local_rev+1;bump_during_scan=false end
        return events
    end}, {__index=_G})
local src=extract('local function normalizeReviewMode(', 'local function encodeReviewMode(')
    ..extract('local function syncIsVisible(', '-- Local resets/word deletion')
    ..extract('local function startDay(', 'local function parseCalendarDate(')
    ..extract('local function blankAccuracy()', '-- Read local foreground seconds')
local function api() return assert(load(src..'\nreturn {get=getAccuracySummary,valid=validAccuracySnapshot,token=currentAccuracyToken,day=startDay}', 'cache','t',env))() end
local a=api()
local function add(age,mode,word,got)
    events[#events+1]={word=word,review_mode=mode,review_time=a.day(age)+60,event_key=tostring(#events+1),got=got,undone=0,archived=0,hidden=0}
end
add(0,'meaning','a',1);add(89,'contextual','b',0);add(364,'sentence','c',1)
local result=assert(a.get());assert(result.all.quarter.total==2 and result.all.year.total==3 and scans==1 and writes==1)
assert(a.get()==result and scans==1);a=api();assert(a.get()==result and scans==1) -- persistent cache after restart
local_rev=local_rev+1;add(0,'meaning','d',1);assert(a.get().all.today.total==2 and scans==2)
local_rev=local_rev+1;for _,e in ipairs(events) do if e.event_key=='1' then e.undone=1 end end;assert(a.get().all.today.total==1 and scans==3)
remote_rev=remote_rev+1;add(0,'contextual','e',0);assert(a.get().all.today.total==2 and scans==4)
remote_rev=remote_rev+1;events[#events].hidden=1;assert(a.get().all.today.total==1 and scans==5)
now=now+86400;result=assert(a.get());assert(result.all.today.total==0 and result.all.quarter.total==1 and result.all.year.total==2 and scans==6)
-- Corrupt a persistent snapshot even with the current token.
result.all.year.correct=-1;assert(not a.valid(result));a=api();assert(a.get().all.year.correct==1 and scans==7)
result=a.get();result.all.quarter.unique=math.huge;assert(not a.valid(result));assert(a.get().all.quarter.unique==1 and scans==8)
result=a.get();result.meaning.year.correct=0;result.meaning.year.wrong=1;assert(not a.valid(result));assert(a.get().meaning.year.correct==1 and scans==9)
local_rev=local_rev+1;bump_during_scan=true;assert(a.get().all.year.total==2 and scans==11)
-- Failed trigger setup must bypass even an apparently intact cache token.
env.schema_ready='uncached';assert(a.token()==nil);local before=scans;assert(a.get() and a.get() and scans==before+2)
env.schema_ready=true;env.sync_schema_ready='uncached';assert(a.token()==nil);assert(a.get())
env.sync_schema_ready=true;local_rev=local_rev+1;metadata_ok=false;local bad,err=a.get();assert(not bad and err=='metadata failed');metadata_ok=true
records={older={total=3,correct=2}};local_rev=local_rev+1;write_ok=false;result=assert(a.get());assert(result.all.undated_legacy==3 and result.all.overall.total==6 and result.all.year.total==2)
assert(a.get()==result) -- failed disk write cannot discard source-derived result
assert(s:find('local fresh, fresh_err = getAccuracySummary(word_filter)',1,true))
assert(s:find('time_snapshots[display_mode] = readStudyTime(display_mode)',1,true))
print('PASS cache: memory/disk hits, review/Undo/remote invalidation, midnight, corrupt values, race retry, trigger failure, metadata failure, legacy reload and disk failure')
