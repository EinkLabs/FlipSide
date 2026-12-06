-- Execute the exact Stage 4.3 production projection and calendar integration.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua')); local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local project=assert(load(extract('local function projectCalendarReviewCounts(', 'local function readCalendarReviewCounts(')..'\nreturn projectCalendarReviewCounts'))()
local day='2026-12-04'; local rows={}
local function add(origin,key,disposition,word,stamp,when,outcome)
    rows[#rows+1]={origin=origin,key=key,disposition=disposition,word=word or 'word',time=stamp or 1796420000,day=when or day,outcome=outcome or 'got'}
end
local function count(n,estimated,unresolved,incomplete)
    local p=project{rows=rows}; local d=p.days[day]
    assert(d.confirmed==n and d.estimated==estimated and d.unresolved==unresolved and p.incomplete==incomplete,
        string.format('expected %d/%d/%d/%s; got %d/%d/%d/%s',n,estimated,unresolved,tostring(incomplete),d.confirmed,d.estimated,d.unresolved,tostring(p.incomplete)))
end
add('audit','review-v1:a:1','confirmed'); add('activity','review-v1:a:1','alias'); add('remote','review-v1:a:1','confirmed'); count(1,0,0,false)
add('remote','review-v1:b:1','confirmed'); add('audit','review-v1:a:2','confirmed'); count(3,0,0,false)
add('activity','review-v1:a:3','confirmed'); add('remote','review-v1:a:3','confirmed'); count(4,0,0,false)
add('activity','snapshot:1','estimated','historical'); add('activity','snapshot:2','snapshot_overlap'); add('activity','live:1','legacy'); add('activity','live:2','ambiguous'); add('activity','audit-recovered:7','alias'); count(4,1,2,false)
add('remote','review-v1:a:1','excluded'); count(3,1,2,false)
add('remote','review-v1:b:1','confirmed','conflicting-word'); count(2,1,3,true)
add('activity','review-v1:a:3','conflict','other'); count(1,1,4,true)
add('activity','review-v1:c:1','ambiguous_undo'); count(1,1,5,true)
-- Order and repetition do not change the aggregate (conflicts on same day).
local reversed={} for i=#rows,1,-1 do reversed[#reversed+1]=rows[i] end
rows=reversed; count(1,1,5,true); count(1,1,5,true)
rows={}; add('remote','learning-v2:foreign:1','confirmed'); count(1,0,0,false)
rows={}; add('remote','review-v1:x:1','confirmed'); add('audit','review-v1:x:1','confirmed','word',1796333600,'2026-12-03'); count(0,0,1,true)
assert(project{rows=rows}.days['2026-12-03'].unresolved==1)
rows={rows[2],rows[1]}; count(0,0,1,true); assert(project{rows=rows}.days['2026-12-03'].unresolved==1)
print('PASS projection: shared IDs, disjoint/same-second answers, remote-only, estimates, aliases, undo, conflicts, order and repeat')
-- The actual calendar reader must not use raw local event counts or lose day markers.
local fake={}
local now=1796420000
local projection={days={[day]={confirmed=3,estimated=2,unresolved=1},['2026-12-03']={confirmed=1,estimated=0,unresolved=0}},incomplete=false}
local recorder={recoverCalendar=function() return true end,readCalendarReviewCounts=function(first,last) assert(first==0 and last==now); return projection end}
local env=setmetatable({package={loaded={flipside_activity_stats_v7=recorder,flipside_stats_bridge={getBestStreak=function() return 23 end}}},
    os={time=function() return now end}, dateKey=function() return day end,validKey=function(k) return type(k)=='string' end,
    activity_file='activity',native_file='native',checkpoints={readSetting=function(_,_,default) return default end},
    prepareForecasts=function() end,warn=function() end,require=function() return {syncedDays=function() return {['2026-12-02']='recorded'} end} end,
    sqlRead=function(_,q)
        if q:find('FROM activity_days',1,true) then return {day_key={day,'2026-12-01'},source={'estimated_legacy','estimated_legacy'}} end
        if q:find('FROM activity_events',1,true) then return {day_key={day,day},event_type={'review','add'},n={70,1}} end
        return {day_key={}}
    end}, {__index=_G})
local read=assert(load(extract('    local function readHistory()', '    local function dayState(')..'\nreturn readHistory','history','t',env))()
local h=read(); assert(h.count[day]==3 and h.count['2026-12-03']==1 and h.estimated[day]==2 and h.unresolved[day]==1)
assert(h.days[day] and h.days['2026-12-01'] and h.days['2026-12-02'] and h.days['2026-12-03'] and h.evidence[day]=='recorded' and h.additions[day] and h.best==23 and not h.incomplete)
projection=nil; h=read(); assert(h.incomplete and h.count[day]==nil and h.days[day])
print('PASS calendar reader: merged counts, remote-only days, legacy markers, additions, best streak, read failure without false exact count')

-- Stage 4.5.2: native snapshots on the receiving device must not grow
-- the displayed estimate when exact imported evidence already covers them.
rows={}; add('activity','snapshot:review:word:1796420000','estimated','word',1796420000,day,'synced'); count(0,1,0,false)
add('remote','review-v1:kindle:1','confirmed'); count(1,0,0,false)
add('remote','review-v1:kindle:2','confirmed'); count(2,0,0,false) -- same second, distinct answers
add('activity','snapshot:review:word:1796420001','estimated','word',1796420001,day,'synced'); count(2,1,0,false)
add('activity','snapshot:review:other:1796420000','estimated','other',1796420000,day,'synced'); count(2,2,0,false)
add('remote','review-v1:kindle:1','excluded'); count(1,2,0,false)
add('remote','review-v1:kindle:2','excluded'); count(0,3,0,false) -- no valid covering ID
rows={}; add('activity','snapshot:review:word:1796420000','estimated','word',1796420000,day,'synced');
add('remote','review-v1:kindle:1','confirmed'); add('audit','review-v1:kindle:1','confirmed','conflict'); count(0,1,1,true)
rows={}; add('activity','snapshot:review:word:1796420000','estimated','word',1796420000,day,'synced');
add('remote','review-v1:kindle:1','confirmed'); add('remote','review-v1:kindle:1','confirmed'); count(1,0,0,false)
rows={rows[3],rows[2],rows[1]}; count(1,0,0,false); count(1,0,0,false)
print('PASS snapshot overlap: remote coverage, same-second distinct IDs, unmatched estimates, Undo, conflicts and repeated imports')

-- Stage 4.5.3: a unique local pair from the old dual writers is redundant
-- evidence only. Never merge confirmed IDs or guess across devices/time.
local live='live:review:word:1796420000:1'
local old='learning-v2:1796410000-0xabcd:1'
local function pair()
    rows={}; add('activity',live,'ambiguous'); add('audit',old,'confirmed')
end
pair(); count(1,0,0,false)
add('remote',old,'confirmed'); count(1,0,0,false)
add('activity','snapshot:review:word:1796420000','snapshot_overlap','word',1796420000,day,'synced'); count(1,0,0,false)
local rev={} for i=#rows,1,-1 do rev[#rev+1]=rows[i] end; rows=rev; count(1,0,0,false)
pair(); add('remote','review-v1:b:2','confirmed'); count(2,0,1,false)
pair(); add('audit','learning-v2:1796410000-0xabcd:2','confirmed'); count(2,0,1,false)
pair(); add('activity','live:review:word:1796420000:2','ambiguous'); count(1,0,2,false)
pair(); rows[2].outcome='forgot'; count(1,0,1,false)
pair(); rows[2].time=1796420001; count(1,0,1,false)
pair(); rows[2].origin='remote'; count(1,0,1,false)
pair(); rows[2].key='review-v1:x:1'; count(1,0,1,false)
pair(); rows[2].disposition='excluded'; count(0,0,1,false)
pair(); rows[1].disposition='ambiguous_undo'; count(1,0,1,false)
pair(); add('remote',old,'excluded'); count(0,0,1,false)
pair(); add('remote',old,'confirmed','other'); count(0,0,2,true)
pair(); rows[1].key='live:review:word:1796420000:01'; count(1,0,1,false)
pair(); add('activity','audit-recovered:10','alias'); count(1,0,1,false)
print('PASS legacy local correspondence: exact formats, same-second competitors, remote duplicates/conflicts, outcomes, Undo, ordering and ambiguous aliases')
