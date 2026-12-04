-- One cancellable worker for the entire device-code poll/exchange. Adapted
-- from the KOAssistant 0.25.0 OAuth subprocess pattern (GPL-3.0).
-- No socket listener, no Android helper, no UI repaint for each poll.
local M={}
local CAP=128*1024
function M.start(device,on_done,still_visible)
    local UI=require('ui/uimanager'); local F=require('ffi/util'); local ffi=require('ffi'); local json=require('json')
    if type(F.runInSubProcess)~='function' or type(F.isSubProcessDone)~='function'
        or type(F.getNonBlockingReadSize)~='function' or type(F.terminateSubProcess)~='function' then return nil,'subprocess_unavailable' end
    local function child(_,fd)
        local ok,r=pcall(function() return require('flipside_ai_device_auth').wait(device,require('flipside_ai_transport')) end)
        if not ok or type(r)~='table' then r={ok=false,error='subprocess_error'} end
        local encoded,raw=pcall(json.encode,r)
        if not encoded or type(raw)~='string' or #raw>CAP then raw='{"ok":false,"error":"invalid_subprocess_result"}' end
        if fd then
            local ptr=ffi.cast('const char *',raw); local offset=0
            while offset<#raw do
                local n=tonumber(ffi.C.write(fd,ptr+offset,#raw-offset))
                if n and n>0 then offset=offset+n elseif not (n==-1 and ffi.errno()==4) then break end
            end
            ffi.C.close(fd)
        end
        -- Explicit child exit: never continue the KOReader UI in a forked child.
        ffi.C._exit(0)
    end
    -- Allocate before spawning: allocation failure must not orphan a child.
    local allocated,buf=pcall(ffi.new,'char[?]',8192)
    if not allocated then return nil,'subprocess_unavailable' end
    local ok,pid,fd=pcall(F.runInSubProcess,child,true)
    if not ok or type(pid)~='number' or pid<=0 or type(fd)~='number' or fd<0 then
        if ok and type(pid)=='number' and pid>0 then pcall(F.terminateSubProcess,pid); pcall(F.isSubProcessDone,pid,true) end
        return nil,'subprocess_unavailable'
    end
    local stopped,parts,size=false,{},0; local poll
    local function stop(kill)
        if stopped then return false end; stopped=true
        if poll then pcall(UI.unschedule,UI,poll) end
        if kill then pcall(F.terminateSubProcess,pid); pcall(F.isSubProcessDone,pid,true) end
        if fd then pcall(function() ffi.C.close(fd) end); fd=nil end
        return true
    end
    local function finish(result,kill)
        if stop(kill) then on_done(result) end
    end
    local function drain()
        -- Drain before checking child completion, otherwise a full pipe can
        -- prevent the child from ever finishing its write.
        for _=1,32 do
            local available=tonumber(F.getNonBlockingReadSize(fd)) or 0
            if available<=0 then return true end
            local n=tonumber(ffi.C.read(fd,buf,math.min(available,8192)))
            if not n or n<=0 then return true end
            size=size+n; if size>CAP then return false end
            parts[#parts+1]=ffi.string(buf,n)
        end
        return true
    end
    poll=function()
        if stopped then return end
        local worked,reason=pcall(function()
            if still_visible and not still_visible() then finish({ok=false,error='cancelled'},true); return end
            if os.time()>=device.expires_at+35 then finish({ok=false,error='device_expired'},true); return end
            if not drain() then finish({ok=false,error='invalid_subprocess_result'},true); return end
            if F.isSubProcessDone(pid) then
                if not drain() then finish({ok=false,error='invalid_subprocess_result'},false); return end
                local d=json.decode; local parsed,r=pcall(d,table.concat(parts),type(d)=='table' and d.simple or nil)
                finish(parsed and type(r)=='table' and r or {ok=false,error='invalid_subprocess_result'},false)
                return
            end
            UI:scheduleIn(0.5,poll)
        end)
        if not worked and not stopped then finish({ok=false,error='subprocess_error'},true) end
    end
    local scheduled=pcall(UI.scheduleIn,UI,0.5,poll)
    if not scheduled then stop(true); return nil,'subprocess_unavailable' end
    return function() stop(true) end
end
return M
