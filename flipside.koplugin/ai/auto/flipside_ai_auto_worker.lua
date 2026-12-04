-- 7.20.1: experimental, UI-process coordinator for one persistent automatic job.
-- Network work runs in the existing cancellable Batch subprocess. No dialogs,
-- full catalog scans, redraws, credential copies or review DB writes here.
local M={}
local Inbox=require('flipside_ai_auto_queue')
local Queue=require('flipside_ai_batch_queue')
local Storage=require('flipside_ai_batch_storage')
local X=require('flipside_ai_context')
local Recovery=require('flipside_ai_batch_recovery')
local Prefs=require('flipside_ai_preferences')
local Monitor=require('flipside_ai_auto_monitor')
local instance
local function stability(event, fields)
    local d=package.loaded.flipside_diagnostics
    if type(d)=='table' and d.trace then pcall(d.trace,event,fields) end
end
local function cursorPath() return require('datastorage'):getSettingsDir()..'/flipside_ai_auto_cursor' end
local function readCursor()
    local f,_,errno=io.open(cursorPath(),'rb')
    if not f then if errno==2 then return 0 end;return nil,'cursor_unavailable' end
    local raw=f:read(32);f:close()
    local n=raw and tonumber(raw:match('^(%d+)\n$'))
    if not n or n>Inbox.max_sequence then return nil,'cursor_corrupt' end
    return n
end
local function advance(n)
    local p=cursorPath();local f=io.open(p..'.tmp','wb');if not f then return nil end
    local w=f:write(string.format('%.0f\n',n));local c=f:close()
    if not w or not c or not os.rename(p..'.tmp',p) then os.remove(p..'.tmp');return nil end
    return true
end
function M.new(deps)
    deps=deps or {}
    local UI=deps.ui or require('ui/uimanager')
    local Config=deps.config or require('flipside_ai_config')
    local enabled=deps.enabled or function() return G_reader_settings:readSetting('flipside_auto_ai_enabled')==true end
    local api=deps.api or package.loaded.flipside_flashcards_menu_api
    local native=deps.native or require('flipside_saved_meanings')
    local store=deps.store or require('flipside_ai_context_store')
    local W={};local q,r,cursor,scheduled,sleeping,started=nil,nil,nil,false,false,false
    local tick,stopCompaction
    local lastCompactCursor,compacting
    local jobEvent
    local authRetryOnOpen=false
    local parked,parkResume=false,false
    -- Persisted requeue history bounds network retries across restarts. A
    -- reconnect or actual wake may open a new bounded retry window.
    local networkArmed,networkReset,networkSignal,networkWaiting=nil,nil,nil,false
    local providerWaiting,setupWaiting,accessWaiting
    local accessEventToken -- process-local, tied to the in-flight claim only
    -- A durable failed slot can await an authorized access retry without a
    -- fatal worker error or a polling timer. Its diagnostic remains in the journal.
    local accessStatus={configuration="Waiting for setup",authentication="Waiting for authentication",
        permission="Waiting for permission",subscription_not_connected="Waiting for authentication",
        session_expired="Waiting for authentication",subscription_model_missing="Waiting for model",
        model_unavailable="Waiting for model"}
    local function observe(phase,code,gate,sequence)
        stability(gate and 'auto_gate' or 'auto_phase',{phase=phase,code=code,sequence=sequence or (jobEvent and jobEvent.sequence),cursor=cursor})
    end
    local function providerPause(v)
        local category=v and v.diagnostic and v.diagnostic.category
        return (v and (v.outcome=='requeue' or v.outcome=='failed')) and (category=='rate_limit' or category=='provider_overload' or Recovery.isBusyFailure(v.diagnostic))
    end
    local delays={5,15,30,60,120}
    local function recoverablePause(v)
        local category=v and v.outcome=='requeue' and v.diagnostic and v.diagnostic.category
        return category=='network' or category=='interrupted' or category=='timeout' or providerPause(v)
    end
    local function networkTail(ignoreReset)
        local t=q and q.tasks[1];local h=t and t.history
        local last=h and h[#h]
        if not recoverablePause(last) then return nil,0 end
        local count=0
        for i=#h,1,-1 do
            local v=h[i]
            if (not ignoreReset and v.token==(networkReset or -1)) or v.slot~=last.slot or not recoverablePause(v) then break end
            count=count+1
        end
        return last,count
    end
    local function providerLimit()
        local p=q.header.settings
        return Recovery.automaticEnabled(p) and math.min(3,Recovery.attemptLimit(p)-1) or 0
    end
    local function providerDelay(last,count)
        local wait=math.max(({30,60,120})[math.min(3,math.max(1,count))],last.diagnostic.retry_after or 0)
        -- Journal timestamps survive restart. Never shorten a provider cooldown
        -- on a reconnect, wake, or explicit toggle. Legacy missing timestamps
        -- get a full conservative delay on first observation.
        local at=last.finished_at
        if type(at)=='number' then return math.max(0,math.min(wait+1,at+wait+1-os.time())) end
        return networkArmed==last.token and 0 or wait
    end
    local function coverVisible()
        local ok,d=pcall(require,'device')
        return ok and d.screen_saver_mode and true or false
    end
    local function manualBlocks()
        local service=package.loaded.flipside_ai_batch_service
        if not service and Queue.manualExists() then
            local ok,v=pcall(require,'flipside_ai_batch_service');if ok then service=v end
        end
        if service and service.blocksAuto then return service.blocksAuto() end
        return Queue.manualExists()
    end
    local function fail(e) W.error=e;stability("auto_block",{code=e}) end
    local function clearScheduled()
        local pending=scheduled;scheduled=nil
        if pending then pcall(UI.unschedule,UI,pending) end
    end
    local function later(delay)
        if scheduled or sleeping or W.error or accessWaiting or not enabled() then return end
        local pending
        pending=function()
            if scheduled~=pending then return end
            scheduled=nil;tick()
        end
        scheduled=pending
        local called,result=pcall(UI.scheduleIn,UI,delay or .5,pending)
        if not called or result==false then
            clearScheduled();fail('scheduler_error')
            if stopCompaction then pcall(stopCompaction) end
            if r then pcall(r.suspend,r) end
            return
        end
        stability("auto_schedule",{delay=delay or .5})
    end
    local function saveCursor(n)
        if not advance(n) then fail('cursor_write_failed');return false end
        cursor=n;observe('cursor_ack',nil,false,n);return true
    end
    local function recordResult(n,state,completed,quantity,reason)
        -- Monitoring is best effort, not an additional failure gate for generation.
        stability("auto_result",{mode=state,completed=completed,quantity=quantity,code=reason})
        local called,ok,e=pcall(Monitor.record,n,state,completed,quantity,reason)
        if not called or not ok then W.monitorWarning=called and e or 'results_write_failed' end
    end
    -- Compare the raw persisted reading event, not only the normalized prompt.
    -- A same-second update or whitespace-only change can keep the same key.
    local function matches(card,e)
        return card and e and card.word==e.word and card.created==e.created
            and card.book==e.book_title and card.prev==e.prev_context
            and card.next==e.next_context and card.highlight==e.highlight
    end
    -- Only a terminal access failure can be retired here. Never skip a live
    -- claim, unreadable database, hard global error or an unchanged card.
    -- The exact-key API returns nil for a missing row and raises on read errors.
    local function obsoleteHead()
        if not jobEvent or not q or q.active or q.pending~=0 or q.mode~='completed' then return nil end
        local t=q.tasks[1];local last=t and t.history and t.history[#t.history]
        if not t or t.state~='failed' or not last or last.outcome~='failed' or not last.diagnostic
            or not Recovery.shouldPause(last.diagnostic) or not accessStatus[Recovery.accessWarning(last.diagnostic)] then return nil end
        local ok,card=pcall(api.readBatchCard,jobEvent.word)
        if not ok or (card~=nil and type(card)~='table') then return nil,'storage_error' end
        if not card then return 'card_deleted' end
        if not matches(card,jobEvent) then return 'context_changed' end
    end
    local function finishJob()
        local summary=q:summary();if not summary then fail('queue_unavailable');return end
        if r then local ok,e=r:close();if not ok then fail(e);return end;r=nil end
        local t=q.tasks[1];local last=t.history and t.history[#t.history]
        local obsolete,err=obsoleteHead()
        if err then fail(err);return end
        if not obsolete and summary.failed>0 and last and last.diagnostic and Recovery.shouldPause(last.diagnostic) then
            -- Do not spend requests on every queued card after a global failure.
            local warning=Recovery.accessWarning(last.diagnostic)
            if warning and accessStatus[warning] then
                accessWaiting=warning
                setupWaiting=nil
                stability('auto_wait_access',{code=warning,mode=last.diagnostic.error,status=last.diagnostic.status})
                local authorized=accessEventToken==last.token
                accessEventToken=nil
                if authorized then W:accessChanged() end
                return -- no provider request, timer, cursor advance or journal mutation
            end
            stability('auto_block_detail',{code=last.diagnostic.category,mode=last.diagnostic.error,status=last.diagnostic.status})
            fail(last.diagnostic.reason);return
        end
        accessEventToken=nil
        -- Durable acknowledgement BEFORE unlink; a crash can leave an inert
        -- old job but can never regenerate an acknowledged card.
        recordResult(cursor+1,obsolete and 'skipped' or summary.failed>0 and 'failed' or summary.saved>0 and 'saved' or 'skipped',t.completed,summary.quantity,obsolete or t.reason)
        if not saveCursor(cursor+1) then return end
        if summary.failed>0 then q:close() -- retain failed journal for later recovery UI
        else local ok,e=q:discard();if not ok then q:close();W.cleanup_warning=e end end
        q=nil;jobEvent=nil;started=false;setupWaiting=nil;accessWaiting=nil;networkArmed=nil;networkReset=nil;networkSignal=nil;networkWaiting=false;providerWaiting=nil;later()
    end
    -- Explicit reactivation or a committed access change may reopen a failed slot. The
    -- persisted diagnostic, not its shared reason string, distinguishes auth
    -- from model availability and other hard failures. Never clear unrelated
    -- storage/runner errors. The retry event preserves completed slots.
    local function retryBlocked(accessEvent)
        if not q or q.active or q.pending~=0 or q.mode~='completed' then return false end
        if W.error and W.error~='authentication' and W.error~='rate_limit' and W.error~='worker_error' then return false end
        local t=q.tasks[1];local last=t and t.history and t.history[#t.history]
        if not t or t.state~='failed' or not last or last.outcome~='failed'
            or not last.diagnostic then return false end
        -- Old journals with the explicit safe busy code can be reopened on
        -- OFF/ON. Ambiguous legacy worker_error must remain blocked.
        local legacyBusy=Recovery.isBusyFailure(last.diagnostic)
        if W.error=='worker_error' and not legacyBusy then return false end
        if accessEvent then
            if W.error or not accessStatus[Recovery.accessWarning(last.diagnostic)] then return false end
        elseif not Recovery.explicitAccessRetry(last.diagnostic) and not legacyBusy then return false end
        if r then
            if r.error then fail(r.error);return false end
            local ok,e=r:close();if not ok then fail(e);return false end;r=nil
        end
        local ok,e=q:retry(1);if not ok then fail(e);return false end
        W.error=nil;setupWaiting=nil;accessWaiting=nil;accessEventToken=nil;started=false;networkArmed=nil;networkReset=providerPause(last) and last.token or nil;networkSignal=nil;networkWaiting=false;providerWaiting=nil
        return true
    end
    local function inspect(e)
        local card=api.readBatchCard(e.word)
        if not card then return false,'card_deleted' end
        if not matches(card,e) then return false,'context_changed' end
        local c=X.capture(card,api.buildSentence(card),api.buildSurrounding(card));if not c then return false,'invalid_context' end
        local has,why=store.meaningPresenceSnapshot(e,true);if not has then return nil,why end
        local present,ai,reason=has(c)
        if reason=='deleted_today' or (present and not ai) then return false,reason or 'existing_meaning' end
        local nrows={}
        if native.hasMeaningForCard(card.word,card.highlight) then
            if not native.meaningPresenceSnapshot then return false,'existing_meaning' end
            local yes,rows=native.meaningPresenceSnapshot(card.word,card.highlight,true)(card.word,card.highlight)
            if not yes or type(rows)~='table' then return false,'existing_meaning' end
            nrows=rows
        end
        local cfg,err=Config.load();if not cfg then return nil,err end
        local p,_,quantity=(Config.auto or Config.batch)(cfg)
        local count=#(ai or {})+#nrows
        -- Do not guess which Mixed slots pre-existing legacy meanings represent.
        if Prefs.isMixed(p.definition_type) and count>0 then return false,'existing_meaning' end
        if count>=quantity then return false,'target_met' end
        local baseline
        if count>0 then
            baseline=require('flipside_ai_batch_baseline').clean{ai=ai or {},native=nrows}
            if not baseline then return false,'existing_meaning' end
        end
        return {card=card,context=c,prefs=p,missing=quantity-count,baseline=baseline}
    end
    local function prepare(e)
        local info,why=inspect(e);if not info then return info,why end
        local card,c,p,quantity=info.card,info.context,info.prefs,info.missing
        -- Snapshot the existing Batch recovery policy for this automatic job.
        -- Keep authorization opt-in and preserve old jobs' frozen policies.
        local prefs={};for k,v in pairs(p) do prefs[k]=v end;p=prefs
        p.batch_auto_recovery=Recovery.automaticEnabled(p)
        p.batch_final_retry=Recovery.finalEnabled(p)
        p.batch_model_fallback=p.batch_model_fallback==true
        p.batch_adaptive_recovery=p.batch_adaptive_recovery==true
        p.batch_max_attempts=Recovery.attemptLimit(p)
        local generates=info.baseline and 0 or 1
        local plan={scope='all',filter={kind='all'},mode=info.baseline and 'add' or nil,meanings_per_card=quantity,estimated_requests=quantity,
            tasks={{word=card.word,created=card.created,context=c,context_key=X.key(c,''),baseline=info.baseline,meanings_per_card=quantity,generate_count=generates,add_count=quantity-generates}}}
        return Queue.createAuto(plan,p,e.sequence)
    end
    -- Yield at a meaning boundary, not by killing an in-flight request. The
    -- journal remains owned by this coordinator; only the shared runner is released.
    function W:yieldManual()
        if not r then return true end
        if not parked then
            parked=true;parkResume=q.mode=='running' or r.sleepPending==true
        end
        local ok,e=r:pause();if not ok then return nil,e end
        if q.active then return nil,'runner_busy' end
        local runnerError=r.error
        local closed,why=r:close();if not closed then return nil,why end
        r=nil
        if runnerError then fail(runnerError) end
        -- A real network interruption or global failure must not be hidden by handoff.
        local t=q.tasks[1];local last=t.history and t.history[#t.history]
        local networkPause=recoverablePause(last)
        if networkPause then parkResume=false end
        if started and not parkResume and not networkPause and q.pending>0 then W.handoffPaused=true end
        started=false;parked=false;parkResume=false
        return true
    end
    stopCompaction=function()
        if compacting then Inbox.abortCompact();compacting=false end
    end
    local function ensureCursor()
        if cursor~=nil then return true end
        local n,e=readCursor();if n==nil then fail(e);return false end
        local summary,err=Inbox.summary();if not summary then fail(err);return false end
        if n>summary.pending then fail('cursor_ahead_of_inbox');return false end
        if n<(summary.compacted_through or 0) then fail('cursor_behind_compacted_inbox');return false end
        cursor=n;return true
    end
    -- Open only the unacknowledged FIFO head. Recovery signals must never
    -- scan or reopen historical jobs, nor grant permission to a future claim.
    local function openPersistedHead(event)
        local existing,e=Queue.openAuto(event.sequence)
        if not existing then return nil,e end
        local t=existing.tasks[1]
        if #existing.tasks~=1 or not t or t.word~=event.word or t.created~=event.created then
            existing:close();return nil,'job_identity_changed'
        end
        return existing
    end
    local function waitingHead()
        if not q or q.active or q.pending~=0 or q.mode~='completed' then return nil end
        local t=q.tasks[1];local last=t and t.history and t.history[#t.history]
        if not t or t.state~='failed' or not last or last.outcome~='failed' or not last.diagnostic
            or not Recovery.shouldPause(last.diagnostic) then return nil end
        local warning=Recovery.accessWarning(last.diagnostic)
        return warning and accessStatus[warning] and warning or nil
    end
    -- A verified signal can arrive before the scheduled startup tick. Load
    -- the existing head synchronously (local disk only) so the authorization
    -- applies to that exact failed slot. Do not create new jobs here.
    local function loadRecoveryHead()
        if q then return false end
        if not ensureCursor() then return false end
        local event,why=Inbox.peek(cursor+1)
        if not event then if why~='empty' then fail(why) end;return false end
        if event.version~=1 then fail('cursor_behind_compacted_inbox');return false end
        if not api or type(api.readBatchCard)~='function' then fail('storage_unavailable');return false end
        stopCompaction()
        local existing,e=openPersistedHead(event)
        if not existing then if e~='no_queue' then fail(e) end;return false end
        q=existing;jobEvent=event
        accessWaiting=waitingHead()
        -- If an explicit OFF/ON was already authorized before this signal,
        -- retain its existing provider retry semantics for a non-access head.
        if authRetryOnOpen and not accessWaiting then
            retryBlocked()
            local last=networkTail()
            if providerPause(last) and q.mode=='paused' and not q.active then networkReset=last.token end
        end
        authRetryOnOpen=false
        -- A non-access head still needs the ordinary reconciliation path.
        if not accessWaiting then later(.5) end
        return true
    end
    local function compactIdle()
        if lastCompactCursor==cursor and not compacting then return end
        local saved
        if not compacting then
            local summary=Inbox.summary()
            if not summary or summary.bytes<128*1024 then lastCompactCursor=cursor;return end
            local why;saved,why=Monitor.savedThrough(cursor)
            if not saved then W.monitorWarning=why;lastCompactCursor=cursor;return end
        end
        local more,why=Inbox.compactStep(cursor,saved)
        compacting=more==true
        if compacting then later(.25) else lastCompactCursor=cursor;if why then W.monitorWarning=why end end
    end
    local function step()
        if not enabled() then observe('off',nil,true);stopCompaction();if r then r:suspend() end;return end
        if sleeping then observe('sleeping',nil,true);return end
        -- Resume can be delivered before the Kindle leaves its screensaver.
        -- Never attach/start a job in that interval; retry only the local check.
        if coverVisible() then observe('cover',nil,true);stopCompaction();if r then r:suspend() end;later(1.5);return end
        W.waitingManual=manualBlocks()
        if W.waitingManual then
            stability("auto_tick",{code="waiting_manual"})
            stopCompaction()
            -- With no automatic work there is nothing to poll. New events
            -- and normal lifecycle/manual notifications will kick the worker.
            if not q then
                if not ensureCursor() then return end
                local event,why=Inbox.peek(cursor+1)
                if not event then authRetryOnOpen=false;if why~='empty' then fail(why) end;return end
            end
            local ok,e=W:yieldManual();if not ok and e~='runner_busy' then fail(e);return end
            later(ok and 5 or .5);return
        end
        -- The user may cancel the manual start while an automatic slot is
        -- still finishing. Complete the handoff locally and resume safely.
        if parked then
            local ok,e=W:yieldManual()
            if not ok then if e=='runner_busy' then later(.5) else fail(e) end;return end
        end
        if W.error or accessWaiting or W.handoffPaused then observe(W.error and 'blocked' or accessWaiting and 'access_wait' or 'handoff',W.error or accessWaiting,true);return end
        if q then
            if r and r.error then fail(r.error);return end
            if not q.active and q.pending==0 then finishJob();return end
            if not r then
                -- Do not claim an attempt when the active provider is not configured.
                -- An interrupted claim must still be reconciled by Storage.attach.
                if not q.active and Config.autoReadiness then
                    local cfg,err=Config.load();if not cfg then fail(err or 'settings_unavailable');return end
                    local ready,why=Config.autoReadiness(cfg)
                    if not ready then
                        setupWaiting=why or 'waiting_setup'
                        stability("auto_tick",{code=setupWaiting})
                        later(30);return -- local-only check; no network or retry budget consumed
                    end
                end
                setupWaiting=nil
                local hooks={api=api,native=native,store=store,ui=UI,transport=deps.transport,config=Config,generate=deps.generate,autoNetworkRecovery=true,autoCurrentProvider=true,autoEvent=jobEvent,
                    identity=function(card,t)
                        return matches(card,jobEvent) and t.word==jobEvent.word and t.created==jobEvent.created
                    end}
                observe('attach_begin');local v,e=Storage.attach(q,hooks);observe(v and 'attach_ok' or 'attach_failed',e);if not v then fail(e);return end;r=v
            end
            if q.mode=='paused' and not q.active then
                local last,count=networkTail()
                if last and not r.sleepPending then
                    if providerPause(last) then
                        networkWaiting=false;providerWaiting=Recovery.isBusyFailure(last.diagnostic) and 'busy_retry' or last.diagnostic.category
                        stability("auto_tick",{code=providerWaiting})
                        if count>providerLimit() then return end -- explicit OFF/ON only
                        local _,rawCount=networkTail(true)
                        local wait=providerDelay(last,rawCount)
                        if wait>0 then networkArmed=last.token;later(wait);return end
                    else
                        providerWaiting=nil;networkWaiting=true
                        stability("auto_tick",{code="waiting_network"})
                        if count>#delays then return end -- wait for a reconnect/wake, not a hot loop
                        if networkArmed~=last.token then
                            networkArmed=last.token;later(delays[math.max(1,count)]);return
                        end
                    end
                    -- Only retry the pending slot; do not touch the frozen recovery policy.
                    networkWaiting=false;providerWaiting=nil;networkArmed=nil
                    local ok,e=r:start();observe('start_runner',e);if not ok then fail(e);return end;started=true
                end
            end
            if r.sleepPending then
                r:resume() -- also handles a wake delivered before the cover disappeared
                later(1.5);return
            end
            if not started then
                if q.pending==0 and not q.active then finishJob();return end
                local ok,e=r:start();observe('start_runner',e);if not ok then fail(e);return end;started=true
            end
            -- Non-network pauses remain explicit; network pauses are handled above.
            if q.mode=='paused' and not q.active and not r.sleepPending then return end
            later(.5);return
        end
        if not ensureCursor() then return end
        local event,why=Inbox.peek(cursor+1)
        if not event then
            authRetryOnOpen=false
            if why~='empty' then fail(why) else observe('empty_inbox',nil,true);compactIdle() end
            return
        end
        observe('head_found',nil,false,event.sequence)
        stopCompaction()
        if event.version==2 then fail('cursor_behind_compacted_inbox');return end
        if not api or type(api.readBatchCard)~='function' then fail('storage_unavailable');return end
        local existing,e=openPersistedHead(event)
        if existing then
            observe('head_existing',nil,false,event.sequence)
            q=existing
            if authRetryOnOpen then
                retryBlocked()
                local last=networkTail()
                if providerPause(last) and q.mode=='paused' and not q.active then networkReset=last.token end
            end
        elseif e~='no_queue' then fail(e);return
        else
            authRetryOnOpen=false -- never authorize future failures of a new job
            local created,err=prepare(event)
            observe(created and 'head_created' or created==false and 'head_skipped' or 'prepare_failed',err,false,event.sequence)
            if created==false then recordResult(cursor+1,'skipped',0,0,err);if saveCursor(cursor+1) then later() end;return end
            if not created and err=='waiting_mixed_integration' then
                setupWaiting=err;later(30);return -- retain event and cursor, no request or attempt
            end
            if not created then fail(err or 'prepare_failed');return end
            setupWaiting=nil
            q=created
        end
        authRetryOnOpen=false
        jobEvent=event
        later()
    end
    local function runTick()
        stability("auto_tick",{sleeping=sleeping,blocked=W.error~=nil,parked=parked,active=q and q.active~=nil or false,pending=q and q.pending,cursor=cursor,mode=q and q.mode})
        local ok=pcall(step);if not ok then if r then pcall(r.suspend,r) end;fail('worker_exception') end
    end
    tick=function()
        return runTick()
    end
    function W:kick()
        -- New reading events may reveal that a previously blocked card was
        -- deleted/replaced. Check locally once, without authorizing a retry.
        -- Revalidate again in finishJob before acknowledging the event.
        if accessWaiting and not W.error and enabled() and not sleeping then
            local obsolete,err=obsoleteHead()
            if err then fail(err);return end
            if obsolete then accessWaiting=nil end
        end
        if setupWaiting then clearScheduled() end
        stability("auto_kick",{scheduled=not not scheduled,sleeping=sleeping,blocked=W.error~=nil,code=W.error});later(.5) end
    -- Explicit OFF is separate from the device's physical sleep state.
    function W:settingChanged(on)
        stability("auto_toggle",{enabled=on==true})
        if not on then
            authRetryOnOpen=false
            setupWaiting=nil;accessEventToken=nil
            stopCompaction()
            networkArmed=nil;networkSignal=nil
            clearScheduled()
            if r then r:suspend() end
            return
        end
        -- Explicit ON can recover a permitted failed job in memory, or the
        -- already-persisted head job after a restart. Never grant a recurring retry.
        if q then
            retryBlocked()
            local last=networkTail()
            if providerPause(last) and q.mode=='paused' and not q.active then networkReset=last.token end
        elseif not W.error then authRetryOnOpen=true end
        if sleeping then return end
        self:networkConnected()
        if r and not manualBlocks() and not parked then r:resume() end
        later(.5)
    end
    -- A committed access change grants one retry to the current failed head
    -- only. Never grant permission to a later failure, hard block or another
    -- card. The normal runner preflight and manual/sleep gates still apply.
    function W:accessChanged()
        observe('access_signal')
        if not enabled() or W.error or W.handoffPaused then observe('signal_refused',W.error or (W.handoffPaused and 'handoff' or 'off'));return false end
        if Config.autoReadiness then
            local cfg=Config.load();if not cfg then return false end
            local ready,why=Config.autoReadiness(cfg)
            if not ready and why~='waiting_ai' then accessEventToken=nil;return false end
        end
        local opened=loadRecoveryHead()
        if W.error then return false end
        if not q then self:kick();return false end
        accessWaiting=accessWaiting or waitingHead()
        if not accessWaiting then
            -- A persisted active claim must reconcile normally, without a
            -- recovery grant intended for an already failed slot.
            if opened then return false end
            -- A response for the previous configuration may still arrive.
            -- Authorize only its exact claim, never a subsequent slot/job.
            if q.active then accessEventToken=q.active.token
            elseif q.pending==0 then
                local t=q.tasks[1];local last=t and t.history and t.history[#t.history]
                if last and last.outcome=='failed' and accessStatus[Recovery.accessWarning(last.diagnostic)] then accessEventToken=last.token end
            end
            if setupWaiting then self:kick() end
            return false
        end
        if not retryBlocked(true) then return false end
        stability('auto_access_changed')
        later(.5)
        return true
    end
    -- Manual success is proof for the current failed head only, including
    -- a persisted head not yet loaded at startup. A verified success can also
    -- race the failure callback of the current live claim. Bind that grant to
    -- its exact token via accessChanged, never to a future claim or a cold
    -- interrupted claim. retryBlocked preserves completed slots.
    function W:manualSucceeded()
        observe('manual_signal')
        if not enabled() or W.error or W.handoffPaused then observe('signal_refused',W.error or (W.handoffPaused and 'handoff' or 'off'));return false end
        local opened=loadRecoveryHead()
        if W.error or not q then return false end
        accessWaiting=accessWaiting or waitingHead()
        if opened and not accessWaiting then return false end
        local resumed=self:accessChanged()
        if resumed then stability('auto_manual_success')
        elseif accessEventToken then stability('auto_manual_success_deferred') end
        return resumed
    end
    function W:retryProcessed(sequence)
        if not enabled() then return nil,'automatic_generation_off' end
        if not api or type(api.readBatchCard)~='function' then return nil,'storage_unavailable' end
        local n,e=readCursor();if n==nil then return nil,e end
        local s,why=Monitor.snapshot(n,nil,'Idle');if not s then return nil,why end
        if s.warning then return nil,s.warning end
        if type(sequence)~='number' or sequence%1~=0 or sequence<=s.base or sequence>n then return nil,'not_recoverable' end
        local row=s.rows[sequence-s.base]
        if not row or (row.state~='failed' and row.state~='skipped') then return nil,'not_recoverable' end
        if row.state=='skipped' and row.reason and row.reason~='existing_meaning' and row.reason~='duplicate_meaning' and row.reason~='invalid_definition' then return nil,row.reason end
        local event,err=Inbox.peek(sequence);if not event or event.version~=1 then return nil,err or 'not_recoverable' end
        local info,reason=inspect(event);if not info then return nil,reason end
        event.retry_root=event.retry_root or sequence;event.retry_of=sequence
        local ok,id=Inbox.enqueue(event);if not ok then return nil,id end
        self:kick();return true,id
    end
    function W:busy() return q~=nil end
    function W:snapshot(base)
        local n,e=readCursor();if n==nil then return nil,e end
        local active
        if q and jobEvent and jobEvent.sequence>n then
            local summary,why=q:summary();if not summary then return nil,why end
            local t=q.tasks[1]
            -- Terminal but not acknowledged yet remains visible as its real state.
            local state=summary.failed>0 and 'failed' or summary.saved>0 and 'saved' or summary.skipped>0 and 'skipped'
                or summary.generating>0 and 'generating' or 'pending'
            local last=t.history and t.history[#t.history]
            local reason=state=='failed' and last and Recovery.accessWarning(last.diagnostic) or t.reason
            active={sequence=jobEvent.sequence,state=state,completed=t.completed,quantity=summary.quantity,reason=reason}
        end
        local status=not enabled() and 'Off' or sleeping and 'Suspended' or W.error and 'Blocked' or accessWaiting and accessStatus[accessWaiting] or W.handoffPaused and 'Paused'
            or (parked or W.waitingManual) and 'Waiting for Batch' or setupWaiting and (({waiting_setup='Waiting for setup',waiting_authentication='Waiting for authentication',waiting_model='Waiting for model',waiting_ai='Waiting for AI',waiting_mixed_integration='Mixed: waiting for integration'})[setupWaiting] or 'Waiting for setup') or providerWaiting and (providerWaiting=='busy_retry' and 'Waiting for AI' or 'Waiting for provider') or networkWaiting and 'Waiting for connection' or q and q.mode=='paused' and 'Paused' or scheduled and 'Scheduled' or 'Idle'
        if enabled() and not sleeping and not W.error and not W.handoffPaused and not parked and not W.waitingManual and active and active.state=='generating' then status='Generating' end
        local warning=W.error or accessWaiting or setupWaiting or providerWaiting or W.monitorWarning
        if W.error=='authentication' and q then
            local t=q.tasks[1];local last=t and t.history and t.history[#t.history]
            if last and last.diagnostic then warning=Recovery.accessWarning(last.diagnostic) or warning end
        end
        return Monitor.snapshot(n,active,status,warning,base)
    end
    function W:suspend()
        stability("auto_suspend")
        stopCompaction()
        sleeping=true;networkArmed=nil;networkSignal=nil;clearScheduled()
        if r then r:suspend() end
    end
    function W:networkConnected()
        stability("auto_network",{sleeping=sleeping,blocked=W.error~=nil})
        if sleeping or not enabled() or W.error or accessWaiting or W.handoffPaused then return end
        local last,count=networkTail()
        if not last or q.active or q.mode~='paused' then
            later(1.5);return
        end
        -- Network events are not permission to bypass provider rate limits.
        if providerPause(last) then later(1.5);return end
        if networkSignal==last.token then return end
        networkSignal=last.token
        if count>#delays then networkReset=last.token end
        -- A reconnect event can advance an existing backoff, but repeated
        -- events for the same failure cannot create simultaneous requests.
        networkArmed=last.token
        clearScheduled()
        later(1.5)
    end
    function W:resume()
        stability("auto_resume")
        local wasSleeping=sleeping;sleeping=false
        if not enabled() then return end
        if wasSleeping then self:networkConnected() end
        if r and not manualBlocks() and not parked then r:resume() end
        if accessWaiting then self:kick() else later(1.5) end
    end
    return W
end
function M.kick()
    if not instance then instance=M.new() end
    instance:kick()
end
function M.settingChanged(on)
    if on and not instance then instance=M.new() end
    if instance then instance:settingChanged(on) end
end
local function recoveryInstance()
    -- File-manager settings may be used before a reader starts the worker.
    -- Only instantiate when the normal card bridge and enabled setting exist.
    if not instance and G_reader_settings and G_reader_settings:readSetting('flipside_auto_ai_enabled')==true
        and package.loaded.flipside_flashcards_menu_api then instance=M.new() end
    return instance
end
function M.accessChanged() local w=recoveryInstance();if w then return w:accessChanged() end;return false end
function M.manualSucceeded() local w=recoveryInstance();if w then return w:manualSucceeded() end;return false end
function M.yieldManual() if not instance then return true end;return instance:yieldManual() end
function M.retryProcessed(sequence)
    if not instance then instance=M.new() end
    return instance:retryProcessed(sequence)
end
function M.busy() return instance and instance:busy() or false end
function M.snapshot(base)
    if instance then return instance:snapshot(base) end
    local n,e=readCursor();if n==nil then return nil,e end
    local on=G_reader_settings and G_reader_settings:readSetting('flipside_auto_ai_enabled')==true
    return Monitor.snapshot(n,nil,on and 'Idle' or 'Off',nil,base)
end
function M.suspend() if instance then instance:suspend() end end
function M.resume() if instance then instance:resume() end end
function M.networkConnected() if instance then instance:networkConnected() end end
return M
