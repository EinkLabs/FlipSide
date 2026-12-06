-- Study clock exchange is separate from review events and the local recorder.
-- Each installation owns cumulative seconds; replicas merge by maximum per
-- source/counter, never by summing replicated totals. Display sums sources.
-- Old clients never read or overwrite this separate file.
local M = {}
local KEYS = {"all", "meaning", "contextual", "sentence", "other"}
local REMOTE = "flipside_study_clock_v1.json"
local MAX_BYTES = 4 * 1024 * 1024
local function dir() return require("datastorage"):getSettingsDir() .. "/flipside/" end
-- Temporary, bounded diagnostic trace: no account, URL, ID or card content.
-- Written only at synchronization boundaries and when display source changes.
local displayState, displayStarted
function M.note(phase, count)
    local ok = pcall(function()
        assert(type(phase)=="string" and phase:match("^[a-z_]+$"))
        local path=dir().."flipside_study_clock_trace_v1.log"
        local prior=io.open(path,"rb")
        local size=0
        if prior then size=prior:seek("end") or 0; prior:close() end
        local f=assert(io.open(path,size>=16384 and "wb" or "ab"))
        f:write(os.date("%Y-%m-%d %H:%M:%S")," stage_4_5_5 ",phase,
            type(count)=="number" and (" "..tostring(count)) or "","\n")
        f:close()
    end)
    return ok
end
local function noteDisplay(phase)
    if displayState~=phase then displayState=phase; M.note(phase) end
end
local function hex(bytes) return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
local function validID(id) return type(id)=="string" and #id==35 and id:match("^fs%-%x+$")~=nil end
local function read(path, limit)
    local f, err, code = io.open(path,"rb")
    if not f then if code==2 then return nil end; error("Study clock read failed: "..tostring(err)) end
    local data, issue = f:read((limit or MAX_BYTES)+1)
    local closed = f:close()
    assert(not issue and closed and data and #data>0 and #data<=(limit or MAX_BYTES), "Invalid study clock file")
    return data
end
local function atomic(path, data)
    local tmp=path..".writing"
    local f=assert(io.open(tmp,"wb"))
    local wrote=f:write(data); local flushed=f:flush(); local closed=f:close()
    if not wrote or not flushed or not closed then os.remove(tmp); error("Study clock write failed") end
    if read(tmp)~=data then os.remove(tmp); error("Study clock write verification failed") end
    local ok,err=os.rename(tmp,path)
    if not ok then os.remove(tmp); error("Study clock rename failed: "..tostring(err)) end
end
local function identity(create)
    local path=dir().."flipside_study_clock_identity_v1"
    local id=read(path,100)
    if id then assert(validID(id),"Invalid study clock source identity"); return id end
    if not create then return nil end
    local f=assert(io.open("/dev/urandom","rb")); local bytes=f:read(16); f:close()
    assert(bytes and #bytes==16,"Study clock source identity unavailable")
    id="fs-"..hex(bytes); atomic(path,id); return id
end
local function counter(value)
    if value==nil then return 0 end
    assert(type(value)=="number" and value>=0 and value<=100000000000 and value==math.floor(value),"Invalid study clock seconds")
    return value
end
local function bucket(raw)
    assert(type(raw)=="table","Invalid study clock bucket")
    local out={}
    for _,k in ipairs(KEYS) do out[k]=counter(raw[k]) end
    return out
end
local function normalizeClock(raw)
    assert(type(raw)=="table" and type(raw.days)=="table" and type(raw.totals)=="table","Invalid study clock snapshot")
    local out={totals=bucket(raw.totals),days={}}
    local n=0
    for day,b in pairs(raw.days) do
        assert(type(day)=="string" and day:match("^%d%d%d%d%-%d%d%-%d%d$"),"Invalid study clock day")
        n=n+1; assert(n<=40000,"Study clock day limit exceeded")
        out.days[day]=bucket(b)
    end
    return out
end
local function normalize(raw)
    assert(type(raw)=="table" and raw.version==1 and type(raw.nodes)=="table","Unsupported study clock exchange")
    local out={version=1,nodes={}}
    local n=0
    for id,clock in pairs(raw.nodes) do
        n=n+1; assert(n<=128 and validID(id),"Invalid study clock source")
        out.nodes[id]=normalizeClock(clock)
    end
    return out
end
local function empty() return {version=1,nodes={}} end
local function emptyClock() return {totals={},days={}} end
local function joinBucket(a,b)
    local out={}
    for _,k in ipairs(KEYS) do out[k]=math.max(a[k] or 0,b[k] or 0) end
    return out
end
local function joinClock(a,b)
    local out={totals=joinBucket(a.totals,b.totals),days={}}
    for day,v in pairs(a.days) do out.days[day]=joinBucket(v,b.days[day] or {}) end
    for day,v in pairs(b.days) do if not out.days[day] then out.days[day]=joinBucket({},v) end end
    return out
end
function M.merge(a,b)
    local out=normalize(a); b=normalize(b)
    for id,clock in pairs(b.nodes) do
        out.nodes[id]=out.nodes[id] and joinClock(out.nodes[id],clock) or clock
    end
    return normalize(out)
end
local function contains(clock,prior)
    for _,k in ipairs(KEYS) do if (clock.totals[k] or 0)<prior.totals[k] then return false end end
    for day,b in pairs(prior.days) do
        for _,k in ipairs(KEYS) do if ((clock.days[day] or {})[k] or 0)<b[k] then return false end end
    end
    return true
end
local function localClock()
    local path=dir().."flipside_review_time.lua"
    local settings=require("luasettings"):open(path)
    local clock=settings:readSetting("clock_v1")
    if clock==nil then
        -- Do not turn a corrupt/missing-value existing file into a zero snapshot.
        local fs=require("libs/libkoreader-lfs")
        assert(not fs.attributes(path,"mode") and not fs.attributes(path..".old","mode"),"Study clock settings unreadable")
        return normalizeClock(emptyClock())
    end
    return normalizeClock(clock)
end
local function cachePath(server)
    if not server then return nil end
    local parts={"FlipSide study clock v1"}
    for _,key in ipairs({"type","address","username","url"}) do
        local v=tostring(server[key] or "")
        if key=="url" then v=v:gsub("/+$", "") end
        parts[#parts+1]=#v..":"..v
    end
    local digest=require("flipside_ai_siwc_crypto").sha256(table.concat(parts,"|"))
    assert(type(digest)=="string" and #digest==32,"Study clock destination identity unavailable")
    return dir().."flipside_study_clock_cache_v1-"..hex(digest)..".json"
end
local function decode(path)
    local data=read(path)
    if not data then return nil end
    local raw,err=require("rapidjson").decode(data)
    assert(raw,"Invalid study clock JSON: "..tostring(err))
    return normalize(raw)
end
local function encode(data)
    local raw,err=require("rapidjson").encode(normalize(data))
    assert(type(raw)=="string" and #raw>0 and #raw<=MAX_BYTES,"Study clock exchange too large: "..tostring(err))
    return raw
end
local function selectedFolder()
    return require("luasettings"):open(dir().."learning_audit_cloud_sync.lua"):readSetting("selected_folder")
end
-- Calculate by local calendar dates (rather than elapsed 24h; DST safe).
function M.summarize(data, mode, now)
    data=normalize(data); now=now or os.time()
    local key=(mode=="meaning" or mode=="contextual" or mode=="sentence") and mode or "all"
    local result={today=0,week=0,month=0,quarter=0,year=0,overall=0}
    local date=os.date("*t",now)
    local dates={}
    for ago=0,364 do
        dates[ago]=os.date("%Y-%m-%d",os.time{year=date.year,month=date.month,day=date.day-ago,hour=12,min=0,sec=0})
    end
    for _,clock in pairs(data.nodes) do
        result.overall=result.overall+clock.totals[key]
        for ago=0,364 do
            local day=clock.days[dates[ago]]
            if day then
                local seconds=day[key]
                if ago==0 then result.today=result.today+seconds end
                if ago<7 then result.week=result.week+seconds end
                if ago<30 then result.month=result.month+seconds end
                if ago<90 then result.quarter=result.quarter+seconds end
                result.year=result.year+seconds
            end
        end
    end
    return result
end
function M.readSummary(mode)
    if not displayStarted then displayStarted=true; M.note("statistics_read") end
    local folder=selectedFolder()
    local path=cachePath(folder)
    local cached=path and decode(path)
    local data=cached or empty()
    local id=identity(false)
    -- Before first sync the only source is this installation. Never create an
    -- identity merely by opening the statistics popup.
    if not id then
        assert(not next(data.nodes),"Study clock identity missing; restore its backup")
        id="fs-"..string.rep("0",32)
    end
    local result=M.summarize(M.merge(data,{version=1,nodes={[id]=localClock()}}),mode)
    noteDisplay(cached and "display_cache" or (folder and "display_local_no_cache" or "display_no_folder"))
    return result
end
local function missing(code,server,path)
    if code==404 or (server.type=="ftp" and code==550) then return true end
    if server.type=="dropbox" and code==409 then
        local f=io.open(path,"rb"); local body=f and f:read(8192) or ""; if f then f:close() end
        return body:match('"error_summary"%s*:%s*"path/not_found')~=nil
    end
    return false
end
-- Called inside the existing Statistics transport coroutine. A failure is
-- reported as a failed Statistics stage; review events already saved remain safe.
local function syncClock(provider,server)
    M.note("cache_lookup")
    local path=assert(cachePath(server)); local cache=decode(path) or empty()
    M.note("identity_lookup")
    local id=identity(false)
    assert(id or not next(cache.nodes),"Study clock identity missing; restore its backup")
    id=id or identity(true)
    M.note("identity_ready")
    local staged=dir()..REMOTE; local incoming=staged..".incoming"
    local function perform()
        for _=1,4 do
            os.remove(incoming)
            M.note("download_begin")
            local code,etag=provider.downloadFile(server.url:gsub("/+$","").."/"..REMOTE,incoming)
            M.note("download_status",code)
            local remote
            if code==200 then remote=assert(decode(incoming),"Study clock download missing")
            elseif missing(code,server,incoming) then
                assert(not next(cache.nodes),"Previously synchronized study clock missing from cloud; verify folder")
                remote=empty()
            else error("Study clock download failed (HTTP "..tostring(code)..")") end
            local merged=M.merge(cache,remote)
            -- Fresh local snapshot after the network yields. Never replace the
            -- original per-device clock with the combined total.
            local bridge=package.loaded.flipside_flashcards_menu_api
            if bridge and bridge.flushStudyClock then assert(bridge.flushStudyClock(),"Local study clock not saved") end
            M.note("local_clock_read")
            local own=localClock()
            assert(not merged.nodes[id] or contains(own,merged.nodes[id]),"Local study clock older than synchronized copy; restore the local clock backup")
            merged=M.merge(merged,{version=1,nodes={[id]=own}})
            if require("lib.sync.flipside_sync_utils").sameData(merged,remote) then
                M.note("cache_write")
                atomic(path,encode(merged)); M.note("cache_ready"); return true
            end
            atomic(staged,encode(merged))
            M.note("upload_begin")
            local uploaded=provider.uploadFile(server.url,staged,etag,true)
            M.note("upload_status",uploaded)
            if type(uploaded)=="number" and uploaded>=200 and uploaded<300 then
                M.note("cache_write")
                atomic(path,encode(merged)); M.note("cache_ready"); return true
            end
            assert(uploaded==412,"Study clock upload failed (HTTP "..tostring(uploaded)..")")
            -- ETag conflict: re-download and union with prior verified cache.
            -- Do not publish/cache unacknowledged data.
        end
        error("Study clock cloud file changed repeatedly; retry sync")
    end
    local ok,result=pcall(perform)
    os.remove(incoming); os.remove(staged)
    if not ok then error(result,0) end
    return result
end
function M.sync(provider,server)
    M.note("clock_sync_begin")
    local ok,result=pcall(syncClock,provider,server)
    if not ok or result~=true then
        M.note("clock_sync_failed")
        if not ok then error(result,0) end
        error("Study clock sync did not confirm completion",0)
    end
    M.note("clock_sync_complete")
    return true
end
return M
