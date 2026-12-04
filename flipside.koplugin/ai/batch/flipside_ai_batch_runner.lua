-- Stage 3 orchestration. No production activation until storage/lifecycle/UI stages.
-- The parent owns queue and storage. Only an explicit confirmed save advances a slot.
local M={}
local trace=require("flipside_ai_batch_diagnostics").trace
local X=require('flipside_ai_context')
local Only=require('flipside_ai_definition_only')
local Meta=require('flipside_ai_generation_metadata')
local Prefs=require('flipside_ai_preferences')
local owner
local Recovery=require('flipside_ai_batch_recovery')
function M.attach(q,hooks)
    if owner then return nil,'runner_busy' end
    -- The real read/revalidate and commit hooks are stage 4. No fake saves.
    if type(hooks)~='table' or type(hooks.prepare)~='function' or type(hooks.commit)~='function' then return nil,'storage_unavailable' end
    local function observe(phase,t,fields,transport)
        if not hooks.autoNetworkRecovery then return end
        local d=package.loaded.flipside_diagnostics
        if type(d)~='table' or not d.trace then return end
        -- Do not retain task objects, raw responses, model names or settings.
        pcall(function()
            fields=fields or {};fields.phase=phase
            fields.slot=t and t.slot;fields.claim=t and t.token
            fields.sequence=hooks.autoTraceSequence
            d.trace(transport and 'auto_transport' or 'auto_runner',fields)
        end)
    end
    local interrupted=q:recovery()
    if interrupted then
        if type(hooks.reconcile)~='function' then return nil,'recovery_required' end
        observe('reconcile_begin',interrupted)
        local ok,outcome,why=pcall(hooks.reconcile,interrupted)
        observe('reconcile_result',interrupted,{ok=ok,mode=outcome,code=why})
        if not ok or not ({saved=true,skipped=true,requeue=true})[outcome] then return nil,'storage_error' end
        local recorded,e=q:finish(interrupted.token,outcome,outcome=='requeue' and 'interrupted' or why,outcome=='requeue' and Recovery.classify({error='interrupted'},'recovery') or nil,true);if not recorded then return nil,e end
    end
    local UI=hooks.ui or require('ui/uimanager')
    local T=hooks.transport or require('flipside_ai_transport')
    local C=hooks.config or require('flipside_ai_config')
    local generate=hooks.generate or require('flipside_ai_context_popup').generate
    local R={queue=q};owner=R
    local scheduled,active,closed=nil,nil,false
    local tick, resumeIfReady
    local busyDelay=0.25
    local function clearScheduled()
        local pending=scheduled;scheduled=nil
        if pending then pcall(UI.unschedule,UI,pending) end
        busyDelay=0.25
    end
    -- Bounded FIFO of unprocessed candidates for the current card only.
    -- Never persist raw output or replay it on resume/restart.
    local grouped
    -- Transient CEFR hints only; never written into the journal or diagnostics.
    local cefrHint
    -- One transient, otherwise acceptable candidate for the current slot.
    local cefrBest
    local sleeping, resumeWanted=false,false
    local function report(e) R.error=e;observe('runner_error',active and active.task,{code=e}) end
    local function schedule(delay)
        if closed or sleeping or scheduled or R.error then return not R.error,R.error end
        local pending
        pending=function()
            if scheduled~=pending then return end
            scheduled=nil;tick()
        end
        scheduled=pending
        local called,result=pcall(UI.scheduleIn,UI,delay or 0.25,pending)
        if not called or result==false then
            clearScheduled()
            report('scheduler_error')
            resumeWanted=false;R.sleepPending=false
            if q.mode=='running' then
                local ok,saved,e=pcall(q.pause,q)
                if ok and not saved then report(e or 'storage_error') end
                if not ok then report('storage_error') end
            end
            return nil,R.error
        end
        return true
    end
    local function settle(a,outcome,why,diagnostic)
        if active~=a then return end
        if outcome~='retry_auto' then cefrHint=nil;cefrBest=nil end
        observe('journal_begin',a.task,{mode=outcome,code=why})
        local ok,e=q:finish(a.task.token,outcome,why,diagnostic,true);active=nil
        observe('journal_result',a.task,{ok=not not ok,mode=outcome,code=e})
        if not ok then grouped=nil;report(e);return end
        if (outcome~='saved' and not (outcome=='retry_auto' and grouped and grouped.waitFirst))
            or q.mode~='running' or sleeping or resumeWanted then grouped=nil end
        if grouped then
            local task=q.tasks and q.tasks[a.task.id]
            if task and q.cursor==a.task.id and task.state=='pending'
                and grouped.id==a.task.id and #grouped.items>0 then
                if grouped.waitFirst and outcome=='retry_auto' then schedule();return end
                grouped.waitFirst=nil
                -- At most four local follow-up slots, no network or UI event
                -- between them; each still gets a fresh prepare and receipt.
                tick(true);return
            end
            grouped=nil
        end
        if resumeWanted and not sleeping then resumeIfReady()
        elseif q.mode=='running' then schedule() end
    end
    local function pauseQueue()
        if q.mode=='running' then local ok,e=q:pause();if not ok then report(e);return false end end
        if hooks.autoNetworkRecovery then clearScheduled() end
        return true
    end
    -- A callback may have committed a receipt before throwing. Never call it
    -- twice or blindly requeue an uncertain write. Keep the durable claim
    -- intact so the existing startup reconciliation can inspect its receipt.
    local function callbackException(a,insideCompletion)
        if closed or (active~=a and not (insideCompletion and active==nil)) then return end
        trace('callback_exception');observe('callback_exception',a.task)
        report('callback_exception')
        a.finished=true
        grouped=nil;cefrBest=nil
        active=nil
        pcall(pauseQueue)
        -- pauseQueue may surface a stricter storage error; retain that error.
    end
    local function coverVisible()
        local ok,d=pcall(require,'device')
        return ok and d.screen_saver_mode and true or false
    end
    resumeIfReady=function()
        if not resumeWanted or sleeping or active or closed or R.error or coverVisible() then return end
        resumeWanted=false;R.sleepPending=false
        if q.mode=='paused' and q.pending>0 then
            local ok,e=q:start();if not ok then report(e);return end
            schedule(1.5)
        end
    end
    local function requeueInterrupted(a,diagnostic)
        if not pauseQueue() then return end
        settle(a,'requeue',diagnostic.reason,diagnostic)
    end
    local function fail(a,r,stage,detail,parsed,raw,cefrWords)
        local diagnostic=Recovery.classify(r,stage,detail)
        cefrHint=nil
        if diagnostic.category=='cefr' and type(cefrWords)=='table' then
            cefrHint={id=a.task.id,slot=a.task.slot,words=cefrWords}
        end
        if hooks.autoNetworkRecovery and stage=='request' and type(r)=='table' then
            -- Subscription renewal can wrap a connection failure. Never turn
            -- rejected credentials or TLS failures into automatic retries.
            if (r.error=='refresh_failed' or r.error=='jwks_unavailable' or r.error=='token_exchange_failed')
                and not r.status and not r.oauth_error
                and (r.cause=='network_error' or r.cause=='transport_unavailable'
                    or r.cause=='tls_verification_failed' or r.cause=='ca_bundle_unavailable') then
                diagnostic=Recovery.classify({error=r.cause},stage)
            end
        end
        if hooks.autoNetworkRecovery and diagnostic.category=='provider_error' and diagnostic.status==500 then
            diagnostic.category='provider_overload';diagnostic.policy='retry_later'
        end
        -- Only Auto AI treats a rejected busy start or callback as contention.
        -- Keep the existing journal category/reason; never retry generic runner faults.
        local autoBusy=hooks.autoNetworkRecovery and Recovery.isBusyFailure(diagnostic)
        if autoBusy then diagnostic.policy='retry_later' end
        local why,global=diagnostic.reason,Recovery.shouldPause(diagnostic)
        observe(stage,a.task,{category=diagnostic.category,code=diagnostic.error,policy=diagnostic.policy,status=diagnostic.status,retry_after=diagnostic.retry_after})
        -- Content rejection is normal control flow. Keep the exact slot and
        -- original settings during bounded retries; never log a crash/failure.
        if Recovery.protectFirst(diagnostic,a.task,parsed,raw) or Recovery.isLinguisticBlock(diagnostic) then
            if not a.cancelled and (q.mode=='running' or q.mode=='paused')
                and Recovery.planBlockRetry(diagnostic,a.task.auto_retries or 0,a.task.settings,a.task.action) then
                if grouped and a.task.action=='generate' and a.task.slot==1 and #grouped.items>0 then
                    grouped.waitFirst=true
                end
                settle(a,'retry_auto',why,diagnostic)
            else
                -- Exhausted linguistic retries: a CEFR-only rejection is not
                -- grounds to discard an otherwise usable meaning. Revalidate
                -- identity and duplicates through the ordinary commit hook.
                local best=cefrBest
                if best and best.id==a.task.id and best.slot==a.task.slot and not a.cancelled and not a.interrupted
                    and q.mode=='running' then
                    cefrBest=nil
                    observe('cefr_advisory_commit',a.task,{category='cefr'})
                    local worked,outcome,reason=pcall(hooks.commit,a.task,best.text,best.meta)
                    if not worked or not ({saved=true,failed=true,skipped=true,blocked=true})[outcome] then
                        callbackException(a,false);return
                    end
                    if outcome=='saved' or outcome=='skipped' then settle(a,outcome,reason);return end
                    if not (outcome=='blocked' and reason=='duplicate_meaning') then
                        fail(a,{error='storage_error'},'storage');return
                    end
                end
                -- No usable candidate. Never fabricate a meaning or receipt.
                settle(a,'skipped',why,diagnostic)
            end
            return
        end
        grouped=nil;cefrBest=nil
        pcall(function() require('flipside_ai_generation_log').record(stage,r,detail,a.cfg,a.task.action=='add',a.started) end)
        -- Connectivity failures leave the same slot pending, not failed.
        -- A missed lifecycle event is conservatively paused for manual resume.
        if diagnostic.category=='network' or diagnostic.category=='interrupted'
            or autoBusy or (hooks.autoNetworkRecovery and (diagnostic.category=='timeout' or diagnostic.category=='rate_limit' or diagnostic.category=='provider_overload')) then
            requeueInterrupted(a,diagnostic);return
        end
        if not a.cancelled and (q.mode=='running' or q.mode=='paused') and Recovery.planRetry(diagnostic,a.task.auto_retries or 0,a.task.retry_diagnostic,a.canSwitch,a.task.settings,a.task.action) then
            -- Persist the failed attempt before scheduling another claim of the same slot.
            settle(a,'retry_auto',why,diagnostic);return
        end
        if global then pauseQueue() end
        settle(a,'failed',why,diagnostic)
    end
    local function begin(a)
        local t=a.task;local p=Recovery.effectiveSettings(t.settings,t.retry_diagnostic,t.action)
        local mixed=Prefs.isMixed(p.definition_type)
        if mixed then p=Prefs.slotPreferences(p,t.slot) end
        trace("prepare_begin");observe('prepare_begin',t)
        local ok,prior,skip=pcall(hooks.prepare,t)
        if not ok or type(prior)~='table' then
            if ok and ({existing_meaning=true,card_deleted=true,context_changed=true,deleted_today=true})[skip] then settle(a,'skipped',skip)
            else fail(a,{error='storage_error'},'prepare') end
            return
        end
        trace("prepare_ok");observe('prepare_ok',t)
        local cfg,e=C.load();if not cfg then fail(a,{error=e or 'missing_api_key'},'configuration');return end
        -- Keep the loaded configuration untouched. Automatic jobs follow the
        -- current generation route on each slot; only their prompt and recovery
        -- preferences are frozen. Manual Batch retains its original route.
        local localCfg={};for k,v in pairs(cfg) do localCfg[k]=v end
        cfg=Prefs.normalize(localCfg,p);cfg.definition_language=p.definition_language
        if not hooks.autoCurrentProvider then
            cfg.definition_source=p.source;cfg.faster_models=p.faster_models
            if p.provider then cfg.provider=p.provider end
        end
        a.cfg=cfg
        observe('config_ready',t,{route=cfg.definition_source,mode=cfg.definition_source=='api' and cfg.provider or nil})
        a.canSwitch=Recovery.canSwitch(cfg,p)
        -- Ignore old optional model-switch flags on replay; only explicit model unavailability may switch.
        local fallback=t.retry_diagnostic and t.retry_diagnostic.next_fallback==true and t.retry_diagnostic.fallback_required==true
        local required=fallback and t.retry_diagnostic.fallback_required==true
        if fallback and required and not a.canSwitch then fail(a,{error='invalid_model'},'configuration');return end
        -- For API generation the existing fast selector is sufficient. Change
        -- only this local copy; never call Config.save or alter a profile.
        if fallback and a.canSwitch and cfg.definition_source~='subscription' then cfg.faster_models=not cfg.faster_models end
        local only=t.action=='add' and not mixed
        local promptOK,prompt,detail=pcall(function()
            if only then return Only.prompt(t.context,p.definition_language,p,prior) end
            local base,msg=X.prompt(t.context,p.definition_language,nil,p)
            if base and mixed then base=require('flipside_ai_response').mixedHistory(base,t.context.target,prior)..X.manualLengthInstruction(p)..'\nMIXED: Return one definition for this mode only. Different modes may explain the same contextual sense, but use their own degree of detail and wording.' end
            return base,msg
        end)
        if not promptOK or not prompt then fail(a,{error='invalid_prompt'},'prompt',detail);return end
        local hint=cefrHint;cefrHint=nil
        if t.retry_diagnostic then
            local words=hint and hint.id==t.id and hint.slot==t.slot and hint.words or nil
            prompt=Recovery.retryPrompt(prompt,t.retry_diagnostic,t.context,p,prior,t.auto_retries,words)
            prompt=Recovery.dictionaryPrompt(prompt,t.retry_diagnostic,t.context,p)
        end
        observe('prompt_ready',t,{mode=t.action})
        local meta=Meta.capture(p,cfg,mixed and 'generate' or t.action)
        if mixed and meta then meta.action=t.action end
        if cefrBest and (cefrBest.id~=t.id or cefrBest.slot~=t.slot or not Meta.same(cefrBest.request,meta)) then cefrBest=nil end
        if not meta then fail(a,{error='subprocess_error'},'runner');return end
        local groupCount
        local addMeta=Meta.capture(p,cfg,'add')
        if grouped and (grouped.id~=t.id or (not only and not Meta.same(grouped.meta,addMeta))) then grouped=nil end
        local cached=only and grouped and grouped.items[1]
        if cached then meta=Meta.clean(grouped.meta) end
        if not mixed and not cached and hooks.groupedGeneration and t.slot==1 and (t.auto_retries or 0)==0
            and not t.retry_diagnostic and type(t.meanings_per_card)=='number' and t.meanings_per_card>1 and t.meanings_per_card<=5 then
            local extra='\nMULTIPLE MEANINGS OUTPUT OVERRIDE: Return a single JSON array of up to '..t.meanings_per_card..' distinct meaning objects for this one target. This overrides ONLY the single-object output instruction. '
                ..(only and 'Every object must use the definition-only fields requested above. ' or 'The first object must use all the requested fields above; each subsequent object must contain ONLY headword, '..(p.definition_part_of_speech and 'part_of_speech and definition' or 'definition')..'. No examples or other optional fields in subsequent objects. ')
                ..'Keep all objects in the requested language, level and mode. Each later definition must add a genuinely useful aspect, not merely reword an earlier one. Omit redundant or uncertain alternatives rather than inventing them. Do not change the target, sense or grammatical function. Use compact JSON, no markdown, each object below 4000 UTF-8 bytes and the entire array below 16000 bytes.'
            extra=extra..X.diversityPlan(p.definition_type,t.meanings_per_card,only)
            if #prompt+#extra<=32768 then prompt=prompt..extra;groupCount=t.meanings_per_card end
        end
        local function complete(r)
            a.finished=true
            if a.cancelled then settle(a,'requeue','cancelled',Recovery.classify({error='cancelled'},'request'));return end
            if a.interrupted then requeueInterrupted(a,Recovery.classify({error='interrupted'},'request'));return end
            if type(r)~='table' or not r.ok then fail(a,r,'request');return end
            if groupCount then
                local items=require('flipside_ai_response').groupedAnswers(r.text,groupCount)
                if items then
                    -- Copy only the non-secret result fields required by each
                    -- existing commit. A normal object remains a valid fallback.
                    local first=table.remove(items,1)
                    grouped={id=t.id,items=items,model=r.model,batch_faster_models=r.batch_faster_models,meta=addMeta}
                    r={ok=true,text=first,model=r.model,batch_faster_models=r.batch_faster_models}
                end
            end
            -- On an add slot, reject individual candidates without consuming a
            -- network retry or advancing the durable receipt. Each candidate
            -- uses the same freshly prepared prior list and original metadata.
            -- The full first definition must still satisfy its full schema.
            local function nextCandidate()
                if not only or not grouped or grouped.id~=t.id or #grouped.items==0
                    or q.mode~='running' or sleeping or a.cancelled or a.interrupted then return false end
                r={ok=true,text=table.remove(grouped.items,1),model=grouped.model,batch_faster_models=grouped.batch_faster_models}
                return true
            end
            while true do
                local parsed,answers,e=pcall(function()
                    if only then local v,msg=Only.generated(r.text,t.context.target,prior,p.definition_part_of_speech,p);return v and {v} or nil,msg end
                    if mixed then return require('flipside_ai_response').mixedAnswers(r.text,t.context.target,p) end
                    return X.answers(r.text,t.context.target,p.definition_type,p.definition_part_of_speech,p)
                end)
                local rejected,stage,detail,cefrWords
                if not parsed or type(answers)~='table' or #answers~=1 then
                    if not parsed then fail(a,{error='invalid_definition'},'response',e,parsed,r.text);return end
                    rejected,stage,detail='invalid_definition','response',e
                else
                    local guard,words=require('flipside_ai_response').contextGuard(answers[1],t.context,p)
                    if mixed and p.manual_single_quick and (X.manualLengthDistance(answers[1],t.context.target,p)>0 or Only.incompleteQuick(answers[1],t.context.target,p.definition_language) or Only.individualQuickGeneric(answers[1],t.context.target,p.definition_language)) then
                        guard='No usable definition supplied. Try Regenerate.';words=nil
                    end
                    cefrWords=words
                    if guard then
                        rejected,stage,detail='invalid_definition','response',guard
                        local d=Recovery.classify({error=rejected},stage,detail)
                        if d.category=='cefr' and type(words)=='table' and #words>0
                            and not Only.savedEquivalent(answers[1],t.context.target,prior)
                            and (mixed or not Only.redundantMeaning(answers[1],t.context.target,prior,p.definition_language,p.definition_type))
                            and (not cefrBest or #words<cefrBest.score) then
                            local provenance=Meta.complete(meta,r)
                            if provenance then
                                if type(r.batch_faster_models)=='boolean' then provenance.faster_models=r.batch_faster_models end
                                provenance.cefr_advisory=true
                                cefrBest={id=t.id,slot=t.slot,text=answers[1],meta=provenance,request=Meta.clean(meta),score=#words}
                            end
                        end
                    else
                        if type(r.batch_faster_models)=='boolean' then meta.faster_models=r.batch_faster_models end
                        observe('commit_begin',t)
                        local worked,outcome,why=pcall(hooks.commit,t,answers[1],Meta.complete(meta,r))
                        observe('commit_result',t,{ok=worked,mode=outcome,code=why})
                        -- A commit hook can throw after the atomic rename succeeded.
                        -- Keep the claim for receipt reconciliation instead of
                        -- acknowledging a failure whose write outcome is unknown.
                        if not worked or not ({saved=true,failed=true,skipped=true,blocked=true})[outcome] then
                            callbackException(a,false);return
                        end
                        if outcome=='blocked' and why=='duplicate_meaning' then
                            rejected,stage='duplicate_meaning','storage'
                        elseif outcome=='blocked' or outcome=='failed' then
                            fail(a,{error=outcome=='blocked' and 'storage_error' or why},'storage');return
                        else settle(a,outcome,why);return end
                    end
                end
                -- A known candidate rejection can be replaced by an unused
                -- object from this same response. No receipt exists yet.
                if not nextCandidate() then fail(a,{error=rejected},stage,detail,true,r.text,cefrWords);return end
                observe('group_candidate_rejected',t,{code=rejected})
            end
        end
        local function done(r)
            if active~=a or a.finished then observe('callback_ignored',t);return end
            observe('callback_received',t,{ok=type(r)=='table' and r.ok==true,status=type(r)=='table' and r.status or nil,elapsed=os.time()-a.started})
            local worked=pcall(complete,r)
            if not worked then callbackException(a,true) end
        end
        if cached then
            local result={ok=true,text=cached,model=grouped.model,batch_faster_models=grouped.batch_faster_models}
            table.remove(grouped.items,1)
            done(result);return
        end
        a.inline={background=true,grouped_meanings=groupCount,auto_provider_recovery=hooks.autoNetworkRecovery==true,
            on_callback_error=function() callbackException(a,false) end}
        if hooks.autoNetworkRecovery then
            a.inline.auto_trace=function(phase,fields) observe(phase,t,fields,true) end
        end
        if fallback and a.canSwitch and cfg.definition_source=='subscription' then
            a.inline.batch_model_fallback=true;a.inline.batch_fallback_required=required==true
        end
        trace("generate_begin");observe('generate_begin',t)
        local called,accepted,e=pcall(generate,cfg,prompt,done,function() return active==a and not a.cancelled end,a.inline)
        trace(called and accepted and "generate_returned" or "generate_failed")
        observe(called and accepted and 'generate_returned' or 'generate_failed',t,{accepted=not not (called and accepted),code=not called and 'start_exception' or (not accepted and e or nil)})
        if active==a and (not called or not accepted) then fail(a,{error=called and e or 'start_exception'},'start') end
    end
    local function runTick(localOnly)
        if closed or sleeping or active or R.error or q.mode~='running' then return end
        if localOnly~=true and not (grouped and grouped.waitFirst) then grouped=nil end
        local busyOK,busy=true,false
        if localOnly~=true then busyOK,busy=pcall(T.isBusy) end
        if not busyOK then trace("runner_exception");pauseQueue();report("worker_error");return end
        if busy then
            -- Auto jobs yield while foreground AI owns the transport. Back off
            -- local checks only; never claim a slot or spend a retry here.
            -- Manual Batch retains its original responsiveness.
            local d=package.loaded.flipside_diagnostics
            if hooks.autoNetworkRecovery and type(d)=='table' and d.trace then pcall(d.trace,'auto_gate',{phase='busy',sequence=hooks.autoTraceSequence}) end
            if hooks.autoNetworkRecovery then
                busyDelay=math.min(1,busyDelay*2);schedule(busyDelay)
            else schedule() end
            return
        end
        busyDelay=0.25
        trace("claim_begin");observe('claim_begin')
        local claimed,t,e=pcall(q.claim,q)
        if not claimed then trace("claim_failed");pauseQueue();report("worker_error");return end
        if not t then if e~='queue_complete' then report(e) end;return end
        trace("claim_ok");observe('claim_ok',t)
        local a={task=t,started=os.time()};active=a
        if localOnly==true and (not grouped or grouped.id~=t.id or not grouped.items[1]) then
            grouped=nil
            requeueInterrupted(a,Recovery.classify({error='interrupted'},'request'));return
        end
        local ok=pcall(begin,a)
        if not ok and active==a then trace('runner_exception');fail(a,{error='subprocess_error'},'runner') end
    end
    tick=function(localOnly)
        return runTick(localOnly)
    end
    function R:start()
        if closed or sleeping or coverVisible() or self.error then return nil,'runner_unavailable' end
        local ok,e=q:start();if ok then resumeWanted=false;self.sleepPending=false;return schedule() end;return ok,e
    end
    function R:pause()
        grouped=nil;cefrBest=nil
        resumeWanted=false;self.sleepPending=false
        return pauseQueue()
    end
    function R:suspend()
        grouped=nil;cefrBest=nil
        if closed or sleeping then return end
        sleeping=true
        resumeWanted=resumeWanted or q.mode=='running'
        self.sleepPending=resumeWanted
        clearScheduled()
        if not pauseQueue() then return end
        if active then
            active.interrupted=true
            if active.inline then
                active.inline.batch_interrupted=true
                -- A rotating credential refresh must be allowed to settle.
                if active.inline.cancel and active.inline.cancel_on_suspend~=false then pcall(active.inline.cancel) end
            end
        end
    end
    function R:resume()
        if closed then return end
        sleeping=false
        resumeIfReady()
    end
    function R:stop()
        grouped=nil;cefrHint=nil;cefrBest=nil
        resumeWanted=false;self.sleepPending=false
        local ok,e=q:stop();if not ok then return nil,e end
        if hooks.autoNetworkRecovery then clearScheduled() end
        if active then
            active.cancelled=true
            if active.inline and active.inline.cancel then pcall(active.inline.cancel) end
        end
        return true
    end
    function R:close()
        grouped=nil;cefrHint=nil;cefrBest=nil
        if active then return nil,'runner_busy' end
        if not pauseQueue() then return nil,self.error end
        closed=true;resumeWanted=false;self.sleepPending=false;clearScheduled();if owner==self then owner=nil end;return true
    end
    return R
end
return M
