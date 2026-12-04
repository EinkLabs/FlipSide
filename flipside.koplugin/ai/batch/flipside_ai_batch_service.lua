-- Stage 6: one UI-process owner independent of any flashcard dialog.
local M={}
local Queue=require('flipside_ai_batch_queue')
local Storage=require('flipside_ai_batch_storage')
local q,r,cached
local waiting,sleeping,handoffError=false,false,nil
local retryStart,pendingRetry
local function autoWorker() return package.loaded.flipside_ai_auto_worker end
local function notifyAuto()
    local a=autoWorker();if a then pcall(a.kick) end
end
local function clearRetry()
    local pending=pendingRetry;pendingRetry=nil
    if pending then local UI=require('ui/uimanager');pcall(UI.unschedule,UI,pending) end
end
local function cancelWait()
    waiting=false;clearRetry()
end
local function snapshot()
    if not q then return nil,'no_queue' end
    local err=r and r.error or nil
    local sleepPending=r and r.sleepPending==true or false
    if cached and not q.poisoned and cached.revision==q.seq and cached.error==err and cached.sleepPending==sleepPending and cached.waitingAuto==waiting and cached.handoffError==handoffError then return cached end
    local s,e=q:summary();if not s then return nil,e end
    s.header=q.header;s.revision=q.seq;s.active=q.active~=nil
    if q.active then local t=q.tasks[q.active.id];s.word=t.word;s.slot=q.active.slot
    elseif s.mode=='running' or s.mode=='paused' then
        -- Presentation only: resolve the next queue position just as claim()
        -- does, without claiming a task or changing any persisted state.
        local id=q.cursor
        while id<=#q.tasks and q.tasks[id].state~='pending' do id=id+1 end
        local t=q.tasks[id]
        if t then s.next_word=t.word;s.next_slot=t.completed+1 end
    end
    s.error=err;s.sleepPending=sleepPending;s.waitingAuto=waiting;s.handoffError=handoffError;cached=s
    return s
end
function M.snapshot() return snapshot() end
function M.load()
    if q then return snapshot() end
    local v,e=Queue.open();if not v then return nil,e end
    q=v;cached=nil;return snapshot()
end
function M.create(plan,cfg)
    if q then return nil,'queue_exists' end
    local v,e=Queue.create(plan,cfg);if not v then return nil,e end
    q=v;cached=nil;return snapshot()
end
-- A persisted manual queue reserves the executor until it becomes terminal.
-- Completed/stopped queues may stay visible without blocking automatic work.
function M.blocksAuto()
    if not q then
        if not Queue.manualExists() then return false end
        -- Inspect persisted state once instead of treating file existence as
        -- an active manual batch. Keep ownership with this service.
        if not M.load() then return true end
    end
    if q.poisoned or q.active or waiting or (q.pending>0 and q.mode~='stopped') then return true end
    if r then local ok=r:close();if not ok then return true end;r=nil end
    return false
end
local function startNow()
    if not q or sleeping then return nil,'runner_unavailable' end
    local auto=autoWorker()
    if auto and auto.yieldManual then
        local ok,e=auto.yieldManual();if not ok then return nil,e end
    end
    if not r then local v,e=Storage.attach(q);if not v then return nil,e end;r=v end
    return r:start()
end
local function waitAgain()
    if pendingRetry then return true end
    local UI=require('ui/uimanager')
    local pending
    pending=function()
        if pendingRetry~=pending then return end
        pendingRetry=nil;retryStart()
    end
    pendingRetry=pending
    local called,result=pcall(UI.scheduleIn,UI,.5,pending)
    if not called or result==false then
        cancelWait();handoffError='scheduler_error';cached=nil
        return nil,handoffError
    end
    return true
end
retryStart=function()
    if not waiting or sleeping then return end
    local deviceOK,device=pcall(require,'device')
    if deviceOK and device.screen_saver_mode then waitAgain();return end
    local called,ok,e=pcall(startNow)
    if not called then ok,e=nil,'internal_error' end
    if not ok and e=='runner_busy' then waitAgain();return end
    waiting=false;handoffError=not ok and (e or 'runner_unavailable') or nil;cached=nil
end
function M.start()
    if not q then return nil,'no_queue' end
    if waiting then return true end
    handoffError=nil
    local ok,e=startNow()
    if not ok and e=='runner_busy' then waiting=true;return waitAgain() end
    return ok,e
end
function M.failed() if not q then return nil,'no_queue' end;return q:failed() end
-- Manual retries operate only on a finished, idle batch. An individual
-- retry must never start unrelated pending/cancelled cards.
function M.retry(id,revision,preferences)
    if not q then return nil,'no_queue' end
    if q.seq~=revision or q.active or q.mode~='completed' or q.pending~=0 then return nil,'queue_changed' end
    if r and r.error then return nil,'runner_unavailable' end
    if id==nil then return q:retryAll(preferences) end
    if type(id)~='number' or id%1~=0 or id<1 then return nil,'invalid_task' end
    return q:retry(id,preferences)
end
function M.attemptHistory(id) if not q then return nil,'no_queue' end;return q:attemptHistory(id) end
function M.pause() if waiting then cancelWait();return true end;if not r then return nil,'runner_unavailable' end;return r:pause() end
function M.stop()
    cancelWait();handoffError=nil
    if not q then return nil,'no_queue' end
    if r then return r:stop() end
    -- Reconcile an interrupted save before cancelling an old queue.
    if q:recovery() then local v,e=Storage.attach(q);if not v then return nil,e end;r=v;return r:stop() end
    return q:stop()
end
function M.discard()
    if not q then return nil,'no_queue' end
    if q.active or (q.mode~='stopped' and q.mode~='completed' and q.pending~=0) then return nil,'queue_not_terminal' end
    if r then local ok,e=r:close();if not ok then return nil,e end;r=nil end
    local ok,e=q:discard();if ok then cancelWait();q=nil;cached=nil;handoffError=nil;notifyAuto() end;return ok,e
end
function M.suspend()
    if sleeping then return end;sleeping=true
    clearRetry()
    if r then r:suspend() end
end
function M.resume()
    local wasSleeping=sleeping;sleeping=false
    if r then r:resume() end
    if waiting and wasSleeping then waitAgain() end
end
return M
