-- Production clock snapshot, merge and transfer code on isolated directories.
-- LuaSettings, rapidjson and provider transport are host doubles; no network.
local fs=require('lfs')
local sha=require('sha2')
local compare=assert(loadfile('lib/sync/flipside_sync_utils.lua'))()
local tmp=os.tmpname(); os.remove(tmp); assert(fs.mkdir(tmp))
local a,b=tmp..'/kindle',tmp..'/android'
for _,d in ipairs({a,b}) do assert(fs.mkdir(d)); assert(fs.mkdir(d..'/flipside')) end
local current=a
local settings={}
local function copy(v)
    if type(v)~='table' then return v end
    local t={}; for k,w in pairs(v) do t[k]=copy(w) end; return t
end
-- Deterministic host wire double. Decoder accepts only payloads produced by
-- this test encoder, never executes downloaded bytes as Lua code.
local registry={}
local function serialize(v)
    if type(v)=='table' then
        local keys={}; for k in pairs(v) do keys[#keys+1]=k end; table.sort(keys)
        local out={}; for _,k in ipairs(keys) do out[#out+1]=serialize(k)..':'..serialize(v[k]) end
        return '{'..table.concat(out,',')..'}'
    end
    return type(v)=='string' and string.format('%q',v) or tostring(v)
end
local codec={encode=function(v) local s=serialize(v); registry[s]=copy(v); return s end,
    decode=function(s) if registry[s] then return copy(registry[s]) end; return nil,'invalid fixture wire' end}
local modules={datastorage={getSettingsDir=function()return current end},
    luasettings={open=function(_,p) return {readSetting=function(_,k) return copy((settings[p] or {})[k]) end} end},
    ['libs/libkoreader-lfs']=fs, rapidjson=codec,
    flipside_ai_siwc_crypto={sha256=sha.digest256}, ['lib.sync.flipside_sync_utils']=compare}
local loaded={}
local env=setmetatable({require=function(k) return assert(modules[k],k) end, package={loaded=loaded}},{__index=_G})
local M=assert(loadfile('lib/sync/flipside_study_clock_sync.lua','t',env))()
local server={type='webdav',address='https://example.invalid',username='test',url='/statistics'}
local function selectFolder(d,s) settings[d..'/flipside/learning_audit_cloud_sync.lua']={selected_folder=copy(s)} end
local date=os.date('%Y-%m-%d')
local now=os.date('*t'); local old=os.date('%Y-%m-%d',os.time{year=now.year,month=now.month,day=now.day-8,hour=12})
local function clock(today,total)
    return {schema=1,totals={all=total,meaning=total},days={[date]={all=today,meaning=today},[old]={all=total-today,meaning=total-today}}}
end
local function setClock(d,c) settings[d..'/flipside/flipside_review_time.lua']={clock_v1=copy(c)} end
local function getClock(d) return copy(settings[d..'/flipside/flipside_review_time.lua'].clock_v1) end
for _,d in ipairs({a,b}) do selectFolder(d,server) end
local clockA,clockB=clock(2186,3832),clock(237,904)
setClock(a,clockA); setClock(b,clockB)
local function summary(d,mode) current=d; return M.readSummary(mode or 'all') end
assert(summary(a).today==2186 and summary(b).today==237)
assert(summary(a).overall==3832 and summary(b).overall==904)
local clouds,etags={},{}; local uploads=0; local uploadFailure=false; local downloadFailure=nil; local race=nil
local function write(path,bytes) local f=assert(io.open(path,'wb')); assert(f:write(bytes)); assert(f:close()) end
local function read(path) local f=assert(io.open(path,'rb')); local v=f:read('*a'); f:close(); return v end
local function url(s) return s:gsub('/+$','') end
local provider={downloadFile=function(endpoint,path)
    local folder=endpoint:match('^(.-)/flipside_study_clock_v1.json$'); assert(folder)
    if downloadFailure then write(path,'error'); return downloadFailure end
    if not clouds[folder] then write(path,'not found'); return 404 end
    write(path,clouds[folder]); return 200,etags[folder]
end, uploadFile=function(folder,path,etag)
    folder=url(folder)
    assert(path:match('/flipside_study_clock_v1.json$'))
    if uploadFailure then return 503 end
    if race then
        local update=race; race=nil; clouds[folder]=codec.encode(M.merge(assert(codec.decode(clouds[folder])),update)); etags[folder]=(etags[folder] or 0)+1
        return 412
    end
    assert(etag==etags[folder]); uploads=uploads+1
    clouds[folder]=read(path); etags[folder]=(etags[folder] or 0)+1; return 201
end}
local function sync(d,s) current=d; return M.sync(provider,s or server) end
assert(sync(a) and sync(b) and sync(a))
for _,d in ipairs({a,b}) do
    local trace=read(d..'/flipside/flipside_study_clock_trace_v1.log')
    for _,phase in ipairs({'clock_sync_begin','identity_ready','download_status','cache_ready','clock_sync_complete'}) do
        assert(trace:find(phase,1,true),phase)
    end
    assert(not trace:find(server.username,1,true) and not trace:find(server.address,1,true))
end
assert(read(a..'/flipside/flipside_study_clock_trace_v1.log'):find('statistics_read',1,true))
print('PASS persistent diagnostic records sync entry, transport and cache completion without account details')
for _,d in ipairs({a,b}) do local r=summary(d); assert(r.today==2423 and r.week==2423 and r.month==4736 and r.quarter==4736 and r.year==4736 and r.overall==4736); assert(summary(d,'meaning').overall==4736 and summary(d,'sentence').overall==0) end
assert(compare.sameData(getClock(a),clockA) and compare.sameData(getClock(b),clockB))
print('PASS image-value fixture: 36m26s + 3m57s = 40m23s; 1h03m52s + 15m04s = 1h18m56s, both devices; local clocks unchanged')
local initialUploads=uploads
for _=1,5 do assert(sync(a) and sync(b)); assert(summary(a).overall==4736 and summary(b).overall==4736) end
assert(uploads==initialUploads)
print('PASS five two-device sync cycles: equal totals and no redundant upload')
-- Flush hook must run before export and the new local time must propagate once.
local flushCount=0
loaded.flipside_flashcards_menu_api={flushStudyClock=function() flushCount=flushCount+1; if current==a then setClock(a,clock(2246,3892)) end; return true end}
assert(sync(a) and sync(b)); assert(flushCount==2 and summary(a).today==2483 and summary(b).overall==4796)
loaded.flipside_flashcards_menu_api=nil
print('PASS fresh local clock after transfer yields and one-minute increment')
-- Another device uploads concurrently. Retry from fresh remote state.
local extra='fs-'..string.rep('f',32)
race={version=1,nodes={[extra]=clock(10,10)}}
setClock(a,clock(2256,3902)); assert(sync(a) and sync(b)); assert(summary(a).overall==4816 and summary(b).overall==4816)
print('PASS ETag 412 retry preserves a concurrent third source')
local good=clouds['/statistics']; local tag=etags['/statistics']
-- Local rollback must never overwrite or duplicate the acknowledged source.
setClock(a,clockA); local ok,err=pcall(sync,a); assert(not ok and tostring(err):find('older than synchronized',1,true)); assert(clouds['/statistics']==good and summary(a).overall==4816)
setClock(a,clock(2256,3902))
-- Failure to persist local seconds stops export.
loaded.flipside_flashcards_menu_api={flushStudyClock=function()return false end}
assert(not pcall(sync,a)); loaded.flipside_flashcards_menu_api=nil; assert(clouds['/statistics']==good)
-- Missing or malformed remote after acknowledged sync is not empty history.
clouds['/statistics']=nil; assert(not pcall(sync,a)); clouds['/statistics']='corrupt'; assert(not pcall(sync,a)); clouds['/statistics']=good; etags['/statistics']=tag
-- Failed upload is never acknowledged; local clocks and remote remain intact.
setClock(a,clock(2266,3912)); uploadFailure=true; assert(not pcall(sync,a)); assert(clouds['/statistics']==good and summary(b).overall==4816); uploadFailure=false
assert(sync(a) and sync(b)); assert(summary(b).overall==4826)
print('PASS rollback, unsaved clock, missing/corrupt remote and failed upload preserve acknowledged data')
local other=copy(server); other.url='/other'
selectFolder(b,other); assert(summary(b).overall==904); assert(sync(b,other)); assert(summary(b).overall==904)
selectFolder(b,server); assert(summary(b).overall==4826)
print('PASS destination-scoped cache: no unrelated remote time imported into another folder')
-- Stage 4.5.21: actual snapshot transfer with dates beyond the old 30-day window.
local before=summary(a)
local function addHistorical(d,ago,seconds,mode)
    local c=getClock(d)
    local dt=os.date('*t')
    local key=os.date('%Y-%m-%d',os.time{year=dt.year,month=dt.month,day=dt.day-ago,hour=12})
    assert(not c.days[key])
    c.days[key]={all=seconds,[mode]=seconds}
    c.totals.all=c.totals.all+seconds
    c.totals[mode]=(c.totals[mode] or 0)+seconds
    setClock(d,c)
end
addHistorical(a,60,120,'meaning'); addHistorical(b,200,180,'sentence'); addHistorical(a,365,240,'contextual')
assert(sync(a) and sync(b) and sync(a))
local function checkExtended(d)
    local r=summary(d)
    assert(r.today==before.today and r.week==before.week and r.month==before.month)
    assert(r.quarter==before.quarter+120 and r.year==before.year+300 and r.overall==before.overall+540)
    assert(summary(d,'sentence').quarter==0 and summary(d,'sentence').year==180)
    assert(summary(d,'contextual').year==0 and summary(d,'contextual').overall==240)
end
for _,d in ipairs({a,b}) do checkExtended(d) end
local previousUploads=uploads
for _=1,3 do assert(sync(a) and sync(b)); checkExtended(a); checkExtended(b) end
assert(uploads==previousUploads)
print('PASS extended cloud transfer: 60/200/365-day records, model totals, convergence and repeat sync without duplicates')
-- Validation and idempotent merges use actual production functions.
local invalid={version=1,nodes={[extra]=clock(-1,5)}}
assert(not pcall(M.merge,{version=1,nodes={}},invalid)); assert(not pcall(M.merge,{version=2,nodes={}},{version=1,nodes={}}))
local x={version=1,nodes={[extra]=clock(10,10)}}
assert(compare.sameData(M.merge(x,x),M.merge({version=1,nodes={}},x)))
-- Removing the device identity while a prior cache survives must fail closed.
current=a; os.remove(a..'/flipside/flipside_study_clock_identity_v1'); assert(not pcall(M.sync,provider,server)); assert(not pcall(M.readSummary,'all'))
print('PASS invalid data rejected and lost identity cannot create a duplicate source')
for _,d in ipairs({a,b}) do for n in fs.dir(d..'/flipside') do if n~='.' and n~='..' then assert(os.remove(d..'/flipside/'..n)) end end; assert(fs.rmdir(d..'/flipside')); assert(fs.rmdir(d)) end
assert(fs.rmdir(tmp))
