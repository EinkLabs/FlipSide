-- Bounded subprocess transport. Normal polling never waits for a child.
local M={}
local trace=require("flipside_ai_batch_diagnostics").trace
local CAP=2*1024*1024
local CHUNK=8192
local POLL=0.25
function M.start(task,done,opts)
    opts=opts or {}
    -- Parent only; child executes the original task and never writes traces.
    local function observe(phase,fields)
        if type(opts.observer)=='function' then pcall(opts.observer,phase,fields) end
    end
    local UI=opts.ui or require('ui/uimanager')
    local F=opts.ffiutil or require('ffi/util')
    local ffi=opts.ffi or require('ffi')
    local json=opts.json or require('json')
    local clock=opts.clock or os.time
    for _,k in ipairs({'runInSubProcess','isSubProcessDone','getNonBlockingReadSize','terminateSubProcess'}) do
        if type(F[k])~='function' then return nil,'subprocess_unavailable' end
    end
    if type(UI.scheduleIn)~='function' or type(UI.unschedule)~='function' then return nil,'subprocess_unavailable' end
    local allocated,buf=pcall(ffi.new,'char[?]',CHUNK)
    if not allocated or not buf then return nil,'subprocess_unavailable' end
    local function child(_,fd)
        local ok,r=pcall(task)
        if not ok or type(r)~='table' then r={ok=false,error='subprocess_error'} end
        local encoded,raw=pcall(json.encode,r)
        if not encoded or type(raw)~='string' or #raw>CAP then raw='{"ok":false,"error":"invalid_subprocess_result"}' end
        if fd then
            local ptr=ffi.cast('const char *',raw);local offset=0
            while offset<#raw do
                local n=tonumber(ffi.C.write(fd,ptr+offset,#raw-offset))
                if n and n>0 then offset=offset+n elseif not (n==-1 and ffi.errno()==4) then break end
            end
            ffi.C.close(fd)
        end
        -- KOReader runInSubProcess owns child termination (native _exit).
    end
    local initialClock=clock()
    trace("fork_begin");observe("fork_begin")
    local ok,pid,fd=pcall(F.runInSubProcess,child,true)
    if not ok or type(pid)~='number' or pid<=0 then trace('fork_failed');observe('fork_failed');return nil,'subprocess_unavailable' end
    trace('fork_ok');observe('fork_ok')
    local deadline=initialClock+(opts.timeout or 75)
    local parts,size={},0
    local settled,ending,reaped=false,nil,false
    local poll
    local terminationRequested=false
    local function closePipe()
        if type(fd)=='number' and fd>=0 then pcall(function() ffi.C.close(fd) end) end;fd=nil
    end
    local function abort(reason)
        if settled or ending then return end
        observe('abort',{code=reason})
        ending={ok=false,error=reason};closePipe();parts={}
        -- A reaped PID may already belong to another process.
        if not reaped then terminationRequested=pcall(F.terminateSubProcess,pid) end
    end
    local function finish(r)
        if settled then return end
        settled=true;closePipe();parts={};pcall(UI.unschedule,UI,poll);trace("worker_finished");observe("worker_finished",{ok=r.ok==true,code=r.error,status=r.status});done(r)
    end
    -- No reliable timer remains on this exceptional path. Kill the owned
    -- process before collecting it; never signal an already collected PID.
    -- Unlike regular polling this may briefly wait, just as device auth does.
    local function emergencyCleanup(reason)
        if settled then return end
        if not ending then abort(reason) end
        if not reaped then
            local killed=terminationRequested or pcall(F.terminateSubProcess,pid)
            if killed then
                local checked,exited=pcall(F.isSubProcessDone,pid,true)
                reaped=checked and exited==true
            end
        end
        closePipe();parts={}
    end
    local function schedulePoll()
        local called,result=pcall(UI.scheduleIn,UI,POLL,poll)
        return called and result~=false
    end
    local function drain()
        -- Bound UI work per tick; never read when the byte count is unknown.
        for _=1,8 do
            local n=tonumber(F.getNonBlockingReadSize(fd))
            if not n or n<0 then return false end
            if n==0 then return true end
            local got=tonumber(ffi.C.read(fd,buf,math.min(n,CHUNK)))
            if not got or got<=0 then return false end
            size=size+got;if size>CAP then return false end
            parts[#parts+1]=ffi.string(buf,got)
        end
        return true
    end
    local firstPoll=true
    local checkErrors=0
    local lastPoll=initialClock
    poll=function()
        if settled then return end
        if firstPoll then firstPoll=false;trace("poll_begin");observe("poll_begin") end
        local now=clock();local gap=now-lastPoll;lastPoll=now
        if not ending and not reaped and now>=deadline then
            abort(gap>=15 and 'interrupted' or 'request_deadline')
        end
        if not ending then
            local worked,valid=pcall(drain)
            if not worked or not valid then abort('invalid_subprocess_result') end
        end
        if not reaped then
            local checked,exited=pcall(F.isSubProcessDone,pid,false)
            if not checked then
                abort('subprocess_error');checkErrors=checkErrors+1
                if checkErrors>=3 then emergencyCleanup('subprocess_error');finish(ending);return end
            else
                checkErrors=0;if exited then reaped=true end
            end
        end
        if reaped then
            if ending then finish(ending);return end
            -- A reaped writer may still have bytes in the pipe. Drain in bounded ticks.
            local readok,available=pcall(F.getNonBlockingReadSize,fd)
            if not readok or type(available)~='number' or available<0 then finish({ok=false,error='invalid_subprocess_result'});return end
            if available==0 then
                local d=json.decode;local parsed,r=pcall(d,table.concat(parts),type(d)=='table' and d.simple or nil)
                finish(parsed and type(r)=='table' and type(r.ok)=='boolean' and r or {ok=false,error='invalid_subprocess_result'});return
            end
        end
        if not schedulePoll() then emergencyCleanup('subprocess_error');finish(ending);return end
    end
    if type(fd)~='number' or fd<0 then abort('subprocess_unavailable') end
    if not schedulePoll() then
        emergencyCleanup('subprocess_unavailable')
        settled=true;pcall(UI.unschedule,UI,poll)
        return nil,'subprocess_unavailable'
    end
    return function() abort('cancelled') end
end
return M
