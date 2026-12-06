-- Execute the production aggregation against independent date/model fixtures.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb'))
local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local fixed=os.time{year=2026,month=12,day=5,hour=12}
local env=setmetatable({os={time=os.time,date=function(fmt,t)return os.date(fmt,t or fixed) end},
    legacy={legacy={total=3,correct=2},hiddenlegacy={total=5,correct=5}},
    legacy_disabled=false,archived={},legacy_hidden={hiddenlegacy=true}}, {__index=_G})
local src=extract('local function normalizeReviewMode(', 'local function encodeReviewMode(')
    ..extract('local function syncIsVisible(', '-- Local resets/word deletion')
    ..extract('local function startDay(', 'local function parseCalendarDate(')
    ..extract('local function blankAccuracy()', '-- A small versioned snapshot')
    ..extract('local function validAccuracySnapshot(', 'local function memorizeAccuracy(')
local api=assert(load(src..'\nreturn {calc=calculateAllAccuracy,valid=validAccuracySnapshot,day=startDay,flags=ACCURACY_FLAGS}', 'extended accuracy','t',env))()
local events, expected={},{}
local periods={today=0,week=6,month=29,quarter=89,year=364,overall=math.huge}
local modes={'all','meaning','contextual','sentence','unknown'}
local function add(age,mode,word,got,offset,excluded)
    events[#events+1]={word=word,review_mode=mode,review_time=age==nil and 0 or api.day(age)+(offset or 0),got=got,undone=excluded=='undone' and 1 or 0,archived=excluded=='archived' and 1 or 0,hidden=excluded=='hidden' and 1 or 0}
    expected[#expected+1]={age=age,mode=mode,word=word,got=got,excluded=excluded}
end
for _,mode in ipairs({'meaning','contextual','sentence','unknown'}) do
    for i,age in ipairs({365,364,90,89,30,29,7,6,1,0,-1}) do
        add(age,mode,'shared',i%2,0)
        add(age,mode,mode..age,1,1)
    end
    add(0,mode,'shared',1,120)
    add(nil,mode,'undated',0)
    for _,e in ipairs({'undone','archived','hidden'}) do add(0,mode,e,1,0,e) end
end
-- One second before the 90/365-day boundary must remain outside the window.
add(90,'meaning','before90',1,api.day(89)-api.day(90)-1)
add(365,'meaning','before365',1,api.day(364)-api.day(365)-1)
table.sort(events,function(a,b)return a.review_time<b.review_time end)
local function verify(filter)
    local stats=api.calc(events,filter); assert(api.valid(stats))
    for _,mode in ipairs(modes) do
        for period,max_age in pairs(periods) do
            local total,correct,unique,seen=0,0,0,{}
            for _,e in ipairs(expected) do
                if not e.excluded and (not filter or e.word==filter) and (mode=='all' or mode==e.mode)
                    and (period=='overall' or (e.age~=nil and e.age>=0 and e.age<=max_age)) then
                    total=total+1; correct=correct+e.got; seen[e.word]=true
                end
            end
            if period=='overall' and (mode=='all' or mode=='unknown') and (not filter or filter=='legacy') and not env.legacy_disabled then
                total=total+3;correct=correct+2;seen.legacy=true
            end
            for _ in pairs(seen) do unique=unique+1 end
            local b=stats[mode][period]
            assert(b.total==total and b.correct==correct and b.wrong==total-correct and b.unique==unique,mode..'/'..period..'/'..tostring(filter))
        end
    end
    return stats
end
local stats=verify(); verify('shared');verify('legacy');verify('missing');env.legacy_disabled=true;verify()
assert(stats.all.undated_legacy==3 and stats.unknown.undated_legacy==3)
local flags={}; for _,mode in pairs(api.flags) do for _,flag in pairs(mode) do assert(not flags[flag]);flags[flag]=true end end
local n=0;for _ in pairs(flags) do n=n+1 end;assert(n==30)
assert(stats.all.today.first_total==stats.all.today.unique)
local old=stats.all.quarter;stats.all.quarter=nil;assert(not api.valid(stats));stats.all.quarter=old
stats.sentence.year.correct=stats.sentence.year.correct+1;assert(not api.valid(stats))
assert(s:find('accuracy-v2.14.0-sentence-v3-validated-periods',1,true))
assert(s:find('tostring(startDay(89)), tostring(startDay(364))',1,true))
print('PASS extended accuracy: 6 periods x 5 modes, exact boundaries, unknown/legacy, excluded events, unique words, word filter, invalid cache rejection')
