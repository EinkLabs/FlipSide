-- Stage 4.5: execute actual production merger, wire codec and calendar projection.
-- Input is a generated synthetic fixture; no native device or network access.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua')); local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local env=setmetatable({table=setmetatable({sort=function(rows,less)
    -- Verify the comparison contract using every triple in the small fixture.
    if #rows<=5 then
        for _,a in ipairs(rows) do for _,b in ipairs(rows) do for _,c in ipairs(rows) do
            assert(not (less(a,b) and less(b,c) and not less(a,c)), 'nontransitive mixed-event comparison')
        end end end
    end
    table.sort(rows,less)
end},{__index=table})},{__index=_G})
local api=assert(load([[local SYNC_LIMIT=16*1024*1024; local SYNC_EVENT_LIMIT=90000
local SYNC_MAGIC_V1='LEARNING_AUDIT_MANUAL_EXCHANGE_V1'
local SYNC_MAGIC='LEARNING_AUDIT_MANUAL_EXCHANGE_V2'
]]..extract('local function normalizeReviewMode','local SYNC_LIMIT')
..extract('local function syncEncode','local function syncEventRows')
..extract('local function syncSameIdentity','local function syncCollect')
..extract('local function syncSerialize','local function syncReadFile')
..extract('local function projectCalendarReviewCounts(', 'local function readCalendarReviewCounts(')
..'\nreturn {merge=syncMergeLists,serialize=syncSerialize,parse=syncParse,project=projectCalendarReviewCounts}', 'integration','t',env))()
local input=assert(loadfile(assert(arg[1])))()
if input.action=='merge' then
    local events=assert(api.merge(input.local_events,input.remote_events))
    table.sort(events,function(a,b) return a.event_key<b.event_key end)
    local data=assert(api.serialize(events)); assert(#assert(api.parse(data))==#events)
    io.write(data)
elseif input.action=='project' then
    local result=api.project{rows=input.rows}
    assert(not result.incomplete)
    local day=result.days[input.day] or {confirmed=0,estimated=0,unresolved=0}
    print(day.confirmed,day.estimated,day.unresolved)
elseif input.action=='sort' then
    local function e(k,seq) return {event_key=k,seq=seq,word='w',review_time=100,got=1,undone=0,archived=0,hidden=0,review_mode='meaning'} end
    local sorted=assert(api.merge({e('z',1),e('a',2)},{e('m')}))
    assert(sorted[1].event_key=='z' and sorted[2].event_key=='a' and sorted[3].event_key=='m')
    print('PASS mixed local/remote ordering contract')
else error('unknown fixture') end
