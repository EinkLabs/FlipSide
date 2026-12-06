-- Exercise the production summary and merge, not an alternate implementation.
local M=assert(loadfile('lib/sync/flipside_study_clock_sync.lua'))()
local a,b='fs-'..string.rep('a',32),'fs-'..string.rep('b',32)
local modes={all=10,meaning=4,contextual=3,sentence=2,other=1}
local windows={today=0,week=6,month=29,quarter=89,year=364}
local function bucket(n)
    local out={}; for k,v in pairs(modes) do out[k]=v*n end; return out
end
local function verify(now,dates)
    local function clock(mult)
        local days, sum={},0
        for i,p in ipairs(dates) do days[p[2]]=bucket(i*mult); sum=sum+i*mult end
        return {days=days,totals=bucket(sum+100*mult)} -- undated time remains overall only
    end
    local left={version=1,nodes={[a]=clock(1)}}
    local right={version=1,nodes={[b]=clock(2)}}
    local merged=M.merge(left,right)
    merged=M.merge(merged,left) -- same source cannot be counted twice
    for _,mode in ipairs({'all','meaning','contextual','sentence','unknown'}) do
        local factor=modes[mode] or modes.all
        local result=M.summarize(merged,mode,now)
        for period,limit in pairs(windows) do
            local expected=0
            for i,p in ipairs(dates) do
                if p[1]>=0 and p[1]<=limit then expected=expected+i*3*factor end
            end
            assert(result[period]==expected,mode..' '..period..': '..result[period]..' != '..expected)
        end
        assert(result.overall==(66+100)*3*factor)
        assert(M.summarize(left,mode,now).year*3==result.year)
    end
    assert(left.nodes[b]==nil and left.nodes[a].days[dates[1][2]].all==10)
    -- Crossing midnight moves today's time into yesterday, not into the new day.
    local d=os.date('*t',now)
    local tomorrow=os.time{year=d.year,month=d.month,day=d.day+1,hour=0,min=0,sec=0}
    assert(M.summarize(merged,'all',tomorrow-1).today==30)
    assert(M.summarize(merged,'all',tomorrow).today==330)
end
verify(os.time{year=2024,month=3,day=10,hour=12}, {
    {0,'2024-03-10'},{1,'2024-03-09'},{6,'2024-03-04'},{7,'2024-03-03'},
    {29,'2024-02-10'},{30,'2024-02-09'},{89,'2023-12-12'},{90,'2023-12-11'},
    {364,'2023-03-12'},{365,'2023-03-11'},{-1,'2024-03-11'},
})
verify(os.time{year=2024,month=11,day=3,hour=12}, {
    {0,'2024-11-03'},{1,'2024-11-02'},{6,'2024-10-28'},{7,'2024-10-27'},
    {29,'2024-10-05'},{30,'2024-10-04'},{89,'2024-08-06'},{90,'2024-08-05'},
    {364,'2023-11-05'},{365,'2023-11-04'},{-1,'2024-11-04'},
})
local empty=M.summarize({version=1,nodes={}},'all')
for period in pairs(windows) do assert(empty[period]==0) end
assert(empty.overall==0)
print('PASS calendar boundaries, leap year, DST dates, midnight, all model filters, sparse/empty records, undated and future time, idempotent two-source merge')
-- Failed summary reads must not silently display a fabricated zero duration.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb')); local s=f:read('*a'); f:close()
local i=assert(s:find('local function readStudyTime(',1,true)); local j=assert(s:find('local function studyTimeLabel(',i,true))
local env=setmetatable({require=function()return {readSummary=function()error('fixture failure')end}end,warn=function()end},{__index=_G})
local read=assert(load(s:sub(i,j-1)..'\nreturn readStudyTime','read failure','t',env))()
local failed=read('all'); for period in pairs(windows) do assert(failed[period]=='unavailable') end
assert(failed.overall=='unavailable')
print('PASS failure fallback includes quarter/year and preserves unavailable status')
