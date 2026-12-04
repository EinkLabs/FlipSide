-- Fast, bounded-memory sync comparisons. Read-only; no filesystem mutation.
-- They intentionally never trust mtimes alone (Kindle and Android clocks differ).
local M = {}
-- Never treat a read error as EOF, or a failed close as a verified copy.
local function checkedClose(f)
    local ok, result, err = pcall(f.close, f)
    if not ok then return false, result end
    if not result then return false, err or 'File close failed' end
    return true
end
function M.sameFile(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    local fa = io.open(a, "rb")
    if not fa then return false end
    local fb = io.open(b, "rb")
    if not fb then checkedClose(fa); return false end
    local ok, same = pcall(function()
        local na, nb = fa:seek("end"), fb:seek("end")
        if not na or na ~= nb then return false end
        if not fa:seek("set", 0) or not fb:seek("set", 0) then return false end
        local read = 0
        while true do
            local x, xe = fa:read(64 * 1024)
            local y, ye = fb:read(64 * 1024)
            if xe or ye or x ~= y then return false end
            if not x then return read == na end
            if #x == 0 then return false end
            read = read + #x
        end
    end)
    local ca = checkedClose(fa)
    local cb = checkedClose(fb)
    return ok and same and ca and cb or false
end
-- Copy into an adjacent temporary file. Until verification and rename succeed,
-- an existing destination is untouched. Serialized sync owns the temp path.
-- Return the source-open errno separately for genuinely absent CRAM stores.
function M.copyFile(src, dst, suffix)
    local input, err, code = io.open(src, 'rb')
    if not input then return false, err, code end
    local tmp = dst .. (suffix or '.copying')
    local output, reason = io.open(tmp, 'wb')
    if not output then checkedClose(input); return false, reason end
    local copied, why = pcall(function()
        local expected, e = input:seek('end')
        if not expected then error(e or 'Cannot measure source', 0) end
        local start, se = input:seek('set', 0)
        if not start then error(se or 'Cannot rewind source', 0) end
        local total = 0
        while true do
            local buf, re = input:read(128 * 1024)
            if re then error(re, 0) end
            if not buf then break end
            if #buf == 0 then error('Unexpected empty read', 0) end
            local wrote, we = output:write(buf)
            if not wrote then error(we or 'File write failed', 0) end
            total = total + #buf
        end
        if total ~= expected then error('Source size changed or copy incomplete', 0) end
        local flushed, fe = output:flush()
        if not flushed then error(fe or 'File flush failed', 0) end
    end)
    local ic, ie = checkedClose(input)
    local oc, oe = checkedClose(output)
    if not copied or not ic or not oc then
        os.remove(tmp); return false, (not copied and why) or ie or oe
    end
    if not M.sameFile(src, tmp) then
        os.remove(tmp); return false, 'Copy verification failed'
    end
    local ok, e = os.rename(tmp, dst)
    if not ok then os.remove(tmp); return false, e end
    return true
end
-- For small CRAM snapshots, compare the actual values rather than the
-- encoded JSON ordering. Bound recursion to reject cycles/malformed objects.
local function deepEqual(a, b, depth, seen)
    if a == b then return true end
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return false end
    if depth >= 20 or seen[a] then return false end
    seen[a] = true
    for k, v in pairs(a) do
        if not deepEqual(v, b[k], depth + 1, seen) then
            seen[a] = nil
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            seen[a] = nil
            return false
        end
    end
    seen[a] = nil
    return true
end
function M.sameData(a, b)
    return deepEqual(a, b, 0, {})
end
-- Keep the native provider's run()/authentication on the parent. Only the
-- blocking file transport runs in a child; SQLite, stores and UI stay here.
-- Standalone native settings actions retain their existing execution policy.
function M.runTransfer(provider, task, failed)
    local UI = require('ui/uimanager')
    local sync = package.loaded.flipside_sync
    if sync and sync.blocked then failed('Previous sync timed out; restart KOReader'); return end
    if not sync or not sync.running then
        return UI:nextTick(function() task(provider) end)
    end
    local co
    local function resume(ok, a, b)
        local good, request = coroutine.resume(co, ok, a, b)
        if not good then failed('Cloud transfer callback failed: '..tostring(request)); return end
        if coroutine.status(co)=='dead' then return end
        if type(request)~='function' then failed('Invalid cloud transfer request'); return end
        local settled=false
        local function complete(result)
            if settled then return end
            settled=true
            UI:nextTick(function()
                if result and result.ok and not sync.blocked then
                    resume(true,result.status,result.etag)
                else
                    resume(false,result and result.error or 'cloud_worker_failed')
                end
            end)
        end
        local started, cancel, err=pcall(function()
            return require('flipside_ai_batch_worker').start(request,complete,{timeout=65})
        end)
        if not started or type(cancel)~='function' then
            complete({ok=false,error=started and err or 'subprocess_unavailable'})
        end
    end
    local function call(method,...)
        if sync.blocked or require('device').screen_saver_mode then
            error('Cloud transfer interrupted before '..method)
        end
        local args={n=select('#',...),...}
        local ok,a,b=coroutine.yield(function()
            local unpack_args=table.unpack or unpack
            local status,etag=provider[method](unpack_args(args,1,args.n))
            return {ok=true,status=status,etag=etag}
        end)
        if not ok then error('Cloud '..method..' failed: '..tostring(a)) end
        return a,b
    end
    local proxy=setmetatable({downloadFile=function(...) return call('downloadFile',...) end,
        uploadFile=function(...) return call('uploadFile',...) end},
        {__index=provider,__newindex=provider})
    co=coroutine.create(function() task(proxy) end)
    UI:nextTick(function() resume() end)
end
return M
