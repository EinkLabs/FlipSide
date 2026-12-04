-- Stage 6: the popup observes the independent batch service.
local M={}
local Typography=require('flipside_ai_batch_typography')
local trace=require("flipside_ai_batch_diagnostics").trace
local Discovery=require('flipside_ai_batch_discovery')
local Cache=require('flipside_ai_batch_cache')
local Service=require('flipside_ai_batch_service')
local C=require('flipside_ai_config')
local Prefs=require('flipside_ai_preferences')
local Languages=require('flipside_ai_languages')
local View=require('flipside_ai_define_view')
local Recovery=require('flipside_ai_batch_recovery')
local labels={all='All books',book='Current book',collection='Current collection'}
-- Scheduler callbacks retain only a detachable ticket, not the popup session.
local function dispatch(task)
    return function()
        local run=task.run;task.run=nil
        if run then run() end
    end
end
local function shortLanguage(id)
    local map={English='EN',French='FR',German='DE',Spanish='ES',Italian='IT',Portuguese='PT',['Portuguese (Brazilian)']='PT-BR',['Chinese (Simplified)']='ZH-S',['Chinese (Traditional)']='ZH-T',Japanese='JA',Korean='KO',Arabic='AR',Russian='RU',Hindi='HI'}
    return map[id] or id:sub(1,3):upper()
end
function M.open(owner,deps)
    deps=deps or {}
    -- A cold discovery has no visible dialog yet. Coalesce repeated star taps.
    if owner._batch_ai_opening then return true end
    local UI=deps.ui or require('ui/uimanager');local V=deps.view or View
    local D=deps.discovery or Discovery;local S=deps.service or Service;local Config=deps.config or C
    local cfg,err=Config.load()
    local function info(msg)
        local floating=package.loaded.flipside_floating_review_menu
        if floating and floating.beforeChild then floating.beforeChild(owner) end
        UI:show(Typography.native(require('ui/widget/infomessage'),{text=msg}))
    end
    if not cfg then info('AI settings unavailable: '..tostring(err));return end
    local filter=owner.filter or {kind='all'}
    filter={kind=filter.kind,book=filter.book}
    local card=owner.cards and owner.cards[owner.idx]
    local book=filter.kind=='book' and filter.book or card and card.book
    local scope,quantity;cfg,scope,quantity=Config.batch(cfg)
    -- New batches always target empty cards. Retained append queues still
    -- use their immutable header, even if the old mode preference is 'add'.
    local mode='generate'
    if scope=='book' and (type(book)~='string' or book=='') then scope='all' end
    local dialog,closed,serial,plan,scan,errorMsg,existing=nil,false,0,nil,nil,nil,nil
    local planToken
    local function options() return {scope=scope,book=book,filter=filter,meanings_per_card=quantity,mode=mode} end
    local function revision()
        -- An injected discovery must explicitly opt into matching revision checks.
        local f=D==Discovery and Cache.revision or D.revision
        if f then local ok,v=pcall(f,options());if ok then return v end end
    end
    local blocked=false
    local inChild=false
    local render,refresh,choose,tools,scopeMenu,poll,failedMenu,recoveryMenu,definitionMenu,generationMenu
    local pollTask,scanTask
    local timers={}
    local function cancel(task)
        if not task then return end
        timers[task]=nil;task.run=nil
        if UI.unschedule then pcall(UI.unschedule,UI,task.callback) end
    end
    local function schedule(delay,fn)
        if closed then return nil end
        local task={}
        task.run=function() timers[task]=nil;fn() end
        task.callback=dispatch(task);timers[task]=true
        local ok,result=pcall(UI.scheduleIn,UI,delay,task.callback)
        if not ok or result==false then cancel(task);return nil end
        return task
    end
    local busyDialog
    local function clearBusy()
        local old=busyDialog;busyDialog=nil
        if old and UI:isWidgetShown(old) then UI:close(old) end
    end
    local confirmation=false
    local deleting=false
    local finishing=false
    local generation=0
    -- Quantity is a draft until an explicit lifecycle boundary. No disk I/O
    -- or deferred timers on the repeated tap path.
    local pendingQuantity
    local function flushQuantity(silent)
        if pendingQuantity==nil then return true end
        local called,ok,why=pcall(function()
            local fresh,e=Config.load();if not fresh then return false,e end
            local before=fresh.batch and fresh.batch.quantity
            local valid,reason=Config.updateBatch(fresh,'quantity',pendingQuantity)
            if not valid then return false,reason end
            if before~=pendingQuantity then
                return Config.save(fresh)
            end
            -- Default or locked effective quantity needs no redundant save.
            return true
        end)
        if called and ok then pendingQuantity=nil;return true end
        local reason=called and why or 'internal_error'
        if not silent then info('Could not save setting: '..tostring(reason)) end
        return false,reason
    end
    local function alive() return not closed and not owner._closing and UI:isWidgetShown(owner) end
    local function hide() local old=dialog;dialog=nil;if old and UI:isWidgetShown(old) then UI:close(old) end end
    local function close()
        if closed then return end
        closed=true;owner._batch_ai_opening=nil;serial=serial+1;scan=nil;plan=nil;planToken=nil
        for task in pairs(timers) do cancel(task) end
        pollTask=nil;scanTask=nil
        local ok,why=flushQuantity(true)
        clearBusy();hide()
        if not ok and not owner._closing then info('Could not save setting: '..tostring(why)) end
    end
    local function show(w,child)
        if not alive() then close();return end
        if child and not flushQuantity() then return end
        -- On a cold scan there was no window to close/repaint underneath.
        local floating=package.loaded.flipside_floating_review_menu
        if floating and floating.beforeChild then floating.beforeChild(owner) end
        hide();dialog=w;inChild=child==true;require("flipside_popup_dismiss").mark(w,close)
        local nativeClose=w.onCloseWidget
        w.onCloseWidget=function(self,...)
            -- Replacement sets dialog=nil before closing the old widget.
            -- External/native closure, in contrast, terminates this session.
            if dialog==self and not closed then dialog=nil;close() end
            if nativeClose then return nativeClose(self,...) end
        end
        if not child and not existing then
            local nativeSuspend,nativeResume,nativeFlush=w.onSuspend,w.onResume,w.onFlushSettings
            w.onSuspend=function(self,...)
                if dialog==self then local ok,why=flushQuantity(true);if not ok then self._fs_batch_save_error=why or 'unknown' end end
                if nativeSuspend then return nativeSuspend(self,...) end
            end
            w.onResume=function(self,...)
                if nativeResume then nativeResume(self,...) end
                if self._fs_batch_save_error and dialog==self and alive() then
                    local why=self._fs_batch_save_error;self._fs_batch_save_error=nil;info('Could not save setting: '..tostring(why))
                end
            end
            w.onFlushSettings=function(self,...)
                if dialog==self then flushQuantity(true) end
                if nativeFlush then return nativeFlush(self,...) end
            end
        end
        UI:show(w)
    end
    local function loadQueue()
        local v,e=S.load()
        if v then
            existing=v
            -- Migrate the old queue's selections only if no explicit batch override exists.
            local fresh=Config.load()
            if fresh then
                local changed=false
                local function seed(field,value)
                    if (not fresh.batch or fresh.batch[field]==nil) and Config.updateBatch(fresh,field,value) then changed=true end
                end
                seed('scope',v.header.scope);seed('quantity',v.header.quantity)
                for field,value in pairs(v.header.settings) do seed(field,value) end
                if changed then
                    local ok=Config.save(fresh)
                    if ok then cfg,scope,quantity=Config.batch(fresh)
                        if scope=='book' and (type(book)~='string' or book=='') then scope='all' end
                    else errorMsg='Could not save previous batch settings.' end
                end
            end
            return
        end
        if e~='no_queue' then errorMsg='Queue unavailable: '..tostring(e);blocked=true end
    end
    local function sync()
        local v,e=S.snapshot()
        if v then existing=v;return true end
        errorMsg='Queue unavailable: '..tostring(e);blocked=true;return false
    end
    local function control(action)
        if action=='start' then trace('runner_start_begin') end
        local called,ok,e=pcall(S[action]);if not called then ok,e=nil,"internal_error" end
        if action=='start' then trace(not called and 'runner_start_exception' or ok and 'runner_start_ok' or 'runner_start_failed') end
        if not ok then errorMsg='Could not '..action..': '..tostring(e) else errorMsg=nil end
        sync();render()
    end
    local function editable()
        if not alive() or blocked or deleting or finishing then return false end
        if not existing then return true end
        local v=S.snapshot()
        return v and v.revision==existing.revision and v.mode=='completed' and not v.active and not v.error
    end
    local function update(field,value)
        if not editable() or not flushQuantity() then return false end
        local fresh,e=Config.load();if not fresh then info(tostring(e));return false end
        local ok,why=Config.updateBatch(fresh,field,value);if ok then ok,why=Config.save(fresh) end
        if not ok then info('Could not save setting: '..tostring(why));return false end
        local newScope;cfg,newScope,quantity=Config.batch(fresh);if field=='scope' then scope=newScope end;return true
    end
    local function menu(title,rows,back,page,cefr,go)
        if not alive() then return end
        show(V.tools{batchStyle=true,title=title,titleIcon='book',cefrStyle=cefr,options=rows,page=page,close=back,dismiss=close,
            go=go or function(n) if title=='Advanced options (Tools)' then tools(n) elseif title=='Batch scope' then scopeMenu(n) else return end end},true)
    end
    choose=function(field,back,page)
        if not editable() then return end
        local spec=Prefs.get(field)
        if field=='definition_language' then spec={label='Definition language',options={}};for _,id in ipairs(Languages.getAllIds()) do spec.options[#spec.options+1]={value=id,label=Languages.getDisplay(id)} end end
        if not spec then return end
        local cefr=field=='definition_cefr'
        local icons=cefr and {Auto='level-auto',A1='level-1',A2='level-2',B1='level-3',B2='level-4',C1='level-5',C2='level-6'} or {Dictionary='quick',General='batch-tag',Contextual='example',Mixed='synonyms'}
        local rows={};for _,o in ipairs(spec.options) do local value=o.value;rows[#rows+1]={label=o.label,icon=icons[value] or 'book',choice=true,checked=cfg[field]==value,labelCallback=function() if update(field,value) then back() end end} end
        show(V.tools{batchStyle=true,title=spec.label,titleIcon='book',cefrStyle=cefr,languageStyle=field=='definition_language' or field=='definition_translation_language',options=rows,page=page,close=back,dismiss=close,go=function(n) choose(field,back,n) end},true)
    end
    local function deleteToday(page)
        if not editable() or confirmation then return end
        -- Do not leave stale slot receipts in a retained queue, even a completed one.
        local function safe()
            -- Auto jobs are protected atomically by the meaning store, even
            -- when queued or paused. Never delete during a live API request.
            local q,e=S.load()
            if q then return false,'Finish or discard the current batch first. Saved meanings will be kept until you confirm deletion.' end
            if e~='no_queue' then return false,'Queue unavailable. Deletion blocked.' end
            local T=require('flipside_ai_transport')
            if T.isBusy() then return false,'Wait until the current AI request finishes.' end
            return true
        end
        local ok,why=safe();if not ok then info(why);return end
        local Store=require('flipside_ai_context_store')
        local preview,e=Store.previewDeleteToday();if not preview then info(e);return end
        if preview.count==0 then info('No eligible AI meanings generated today.');return end
        confirmation=true;local answered=false
        local function finish(accepted)
            if answered then return end;answered=true;confirmation=false
            if not accepted or not alive() then return end
            deleting=true
            -- Invalidate a discovery scan that might hold a pre-delete snapshot.
            serial=serial+1;cancel(scanTask);scanTask=nil;scan=nil;plan=nil;planToken=nil;Cache.invalidate()
            local busy=Typography.native(require('ui/widget/infomessage'),{text='Deleting AI meanings…'})
            busyDialog=busy;UI:show(busy)
            local function finishBusy() deleting=false;clearBusy() end
            -- Let the confirm dialog close and paint before the atomic disk operation.
            local task=schedule(.1,function()
                if not alive() then preview=nil;finishBusy();return end
                local valid,reason=safe()
                if not valid then preview=nil;finishBusy();refresh();info(reason);return end
                local called,result,err=pcall(Store.deleteToday,preview)
                preview=nil
                if not called or not result then finishBusy();refresh();info(called and err or 'Could not delete AI meanings.');return end
                -- Separate the committed disk write from expensive widget rebuilds.
                local repaint=schedule(.05,function()
                    finishBusy()
                    if not alive() then return end
                    if type(owner._render)=='function' then pcall(owner._render,owner) end
                    if type(owner._refresh)=='function' then pcall(owner._refresh,owner) end
                    refresh(.35)
                    info('Deleted '..result.count..' AI meanings across '..result.cards..' cards. Backup saved:\n'..result.backup)
                end)
                if not repaint then
                    finishBusy();close();info('Meanings deleted. Reopen Batch AI Define to refresh the panel. Backup saved:\n'..result.backup)
                end
            end)
            if not task then preview=nil;finishBusy();close();info('Could not schedule deletion. No meanings were deleted.') end
        end
        UI:show(Typography.native(require('ui/widget/confirmbox'),{text='Delete '..preview.count..' AI meanings generated on '..preview.day..' across '..preview.cards..' cards?\n\nOlder, manually edited, dictionary and unverified meanings will be kept. Automatic jobs for affected cards will not regenerate deleted meanings. A backup will be created first.',ok_text='Delete',flush_events_on_show=true,ok_callback=function() finish(true) end,cancel_callback=function() finish(false) end}))
    end
    tools=function(page)
        if not editable() then return end
        local icons={'part','synonyms','translation','ipa','info','link','antonyms','forms'};local rows={}
        for i,s in ipairs(Prefs.advanced) do local field=s.field;rows[#rows+1]={label=s.label,icon=icons[i],on=cfg[field],toggle=function() if update(field,not cfg[field]) then tools(page) end end} end
        rows[#rows+1]={label='Definition settings',icon='sliders',labelCallback=function() definitionMenu(1,page) end}
        rows[#rows+1]={label='Generation management',icon='batch-gear',labelCallback=function() generationMenu(1,page) end}
        menu('Advanced options (Tools)',rows,render,page)
    end
    definitionMenu=function(page,toolsPage)
        if not editable() then return end
        local redraw=function() definitionMenu(page,toolsPage) end
        local rows={
            {label='Translation language',icon='translation',labelCallback=function() choose('definition_translation_language',redraw) end},
            {label='Definition length',icon='align-left',labelCallback=function() choose('definition_length',redraw) end},
        }
        menu('Definition settings',rows,function() tools(toolsPage) end,page,nil,function(n) definitionMenu(n,toolsPage) end)
    end
    generationMenu=function(page,toolsPage)
        if not editable() then return end
        local redraw=function() generationMenu(page,toolsPage) end
        local rows={
            {label='Auto AI Define',icon='level-auto',labelCallback=function()
                if not editable() then return end
                require('flipside_ai_auto_ui').open{config=Config,ui=UI,view=V,alive=alive,show=show,info=info,dismiss=close,back=redraw}
            end},
            {label='Failure recovery',icon='shield-check',labelCallback=function() recoveryMenu(1,redraw) end},
            {label="Delete today's AI meanings",icon='trash',labelCallback=function() deleteToday(page) end},
        }
        menu('Generation management',rows,function() tools(toolsPage) end,page,nil,function(n) generationMenu(n,toolsPage) end)
    end
    recoveryMenu=function(page,back)
        if not editable() then return end
        local redraw=function() recoveryMenu(page,back) end
        local rows={}
        rows[#rows+1]={label='Automatic recovery',icon='book',on=Recovery.automaticEnabled(cfg),toggle=function()
            if update('batch_auto_recovery',not Recovery.automaticEnabled(cfg)) then redraw() end
        end}
        rows[#rows+1]={label='Final automatic retry',icon='book',on=cfg.batch_final_retry~=false,toggle=function()
            if update('batch_final_retry',cfg.batch_final_retry==false) then redraw() end
        end}
        rows[#rows+1]={label='Maximum attempts: '..Recovery.attemptLimit(cfg),icon='book',labelCallback=function()
            local function selectPage(n)
                if not editable() then return end
                local choices={}
                for i=1,4 do local value=i;choices[#choices+1]={label=tostring(value),icon='book',choice=true,checked=Recovery.attemptLimit(cfg)==value,labelCallback=function() if update('batch_max_attempts',value) then redraw() end end} end
                show(V.tools{batchStyle=true,title='Attempts per meaning / round',titleIcon='book',options=choices,page=n,close=redraw,dismiss=close,go=selectPage},true)
            end
            selectPage(1)
        end}
        rows[#rows+1]={label='Model fallback',icon='book',on=cfg.batch_model_fallback==true,toggle=function()
            if not editable() or confirmation then return end
            if cfg.batch_model_fallback==true then if update('batch_model_fallback',false) then redraw() end;return end
            confirmation=true
            local answered=false
            local function finish(yes)
                if answered then return end;answered=true;confirmation=false
                if not editable() then return end
                if yes then update('batch_model_fallback',true) end
                redraw()
            end
            UI:show(Typography.native(require('ui/widget/confirmbox'),{text='Allow Batch AI Define to switch to its existing model alternative only if the selected model is unavailable? The alternative may cost more or use a different plan limit. No other provider will be used. Applies to new batches and manual retries.',ok_text='Allow',flush_events_on_show=true,ok_callback=function() finish(true) end,cancel_callback=function() finish(false) end}))
        end}
        rows[#rows+1]={label='Adaptive recovery',icon='book',on=cfg.batch_adaptive_recovery==true,toggle=function()
            if not editable() or confirmation then return end
            if cfg.batch_adaptive_recovery==true then if update('batch_adaptive_recovery',false) then redraw() end;return end
            confirmation=true
            local answered=false
            local function finish(yes)
                if answered then return end;answered=true;confirmation=false
                if not editable() then return end
                if yes then update('batch_adaptive_recovery',true) end
                redraw()
            end
            UI:show(Typography.native(require('ui/widget/confirmbox'),{text='Allow one extra recovery request per failed meaning? The prompt will be adjusted, but the CEFR, definition length, examples, fields, language and definition type stay unchanged. Extra API usage may apply. Applies to new batches and manual retries.',ok_text='Allow',flush_events_on_show=true,ok_callback=function() finish(true) end,cancel_callback=function() finish(false) end}))
        end}
        rows[#rows+1]={label='Fallback models',icon='book',labelCallback=function()
            local fresh=Config.load();if not fresh then info('AI settings unavailable');return end
            local selected=Config.batch(fresh)
            if selected.definition_source=='subscription' then
                info('Uses the configured model and an eligible account-listed alternative. Kindle keeps the validated subscription model. No automatic provider change.')
            else
                local profile=Config.profile and Config.profile(selected) or C.profile(selected)
                local primary=require('flipside_ai_fast').apiModel(profile.provider,profile.model,profile.faster_models,profile.key)
                local alternative=Recovery.apiAlternative(profile)
                info('Primary: '..tostring(primary or 'Unavailable')..'\nAlternative: '..tostring(alternative or 'None')..'\nOnly the existing same-provider pair is eligible. Model fallback requires authorization.')
            end
        end}
        rows[#rows+1]={label='Recovery limits',icon='info',labelCallback=function()
            info('Maximum attempts includes the first request in each round. Up to 3 normal requests, plus a fourth adaptive request if authorized and applicable, subject to the selected cap. Final automatic retry adds at most one round. Provider retries are separate. Turning automatic recovery off disables both automatic rounds; manual retry remains available.')
        end}
        show(V.tools{batchStyle=true,title='Failure recovery',titleIcon='book',options=rows,page=page,close=back,dismiss=close,go=function(n) recoveryMenu(n,back) end},true)
    end
    scopeMenu=function(page)
        if not alive() or existing or blocked or finishing then return end
        local rows={};for _,id in ipairs({'all','book','collection'}) do local value=id
            if id~='book' or (type(book)=='string' and book~='') then rows[#rows+1]={label=labels[id],icon='book',choice=true,checked=scope==id,labelCallback=function() if update('scope',value) then scope=value;refresh(nil,false,false,true) end end} end
        end
        menu('Batch scope',rows,render,page)
    end
    local function prepare()
        if not alive() or deleting or finishing or confirmation or not plan or existing or blocked or #plan.tasks==0 then return end
        if not flushQuantity() then return end
        if planToken and revision()~=planToken then
            refresh();return
        end
        -- Use one current settings snapshot for the UI, plan and durable header.
        -- A change in mode/quantity outside this popup needs a new confirmation.
        local loaded,fresh,e=pcall(Config.load);if not loaded or not fresh then trace('queue_create_failed');info('AI settings unavailable');return end
        local batchCfg,_,effective=Config.batch(fresh)
        effective=Prefs.quantity(batchCfg.definition_type,effective)
        if effective~=quantity or batchCfg.definition_type~=cfg.definition_type then
            cfg,quantity=batchCfg,effective;render();return
        end
        cfg,quantity=batchCfg,effective
        -- Never mutate a plan still held by the shared cache.
        Cache.drop()
        -- Quantity does not affect discovery eligibility. Bind the latest
        -- selection to the completed plan only once, before queue creation.
        -- The runner still revalidates each card and its saved meanings.
        plan.meanings_per_card=quantity
        plan.estimated_requests=#plan.tasks*quantity
        for _,task in ipairs(plan.tasks) do
            task.meanings_per_card=quantity
            task.generate_count=mode=='add' and 0 or 1
            task.add_count=quantity-task.generate_count
        end
        trace('start_pressed')
        trace('queue_create_begin')
        local called,v,why=pcall(S.create,plan,batchCfg)
        if not called then trace('queue_create_exception');v,why=nil,'internal_error' end
        if not v then trace('queue_create_failed');errorMsg='Could not prepare queue: '..tostring(why);render();return end
        trace('queue_create_ok')
        existing=v;plan=nil;scan=nil;control('start')
    end
    -- Native ConfirmBox invokes its callback BEFORE closing itself. Also,
    -- a direct Done tap is still inside the old Button's event handler.
    -- Never discard a queue or replace its parent in either callback stack.
    local function afterFinishEvent(fn,modal)
        confirmation=true;finishing=true
        local task=schedule(.1,function()
            if not alive() then confirmation=false;finishing=false;return end
            local ok=pcall(function()
                -- Native ConfirmBox normally closes after its callback. If it
                -- remains visible, explicitly remove it on a separate UI tick.
                if modal and UI:isWidgetShown(modal) then UI:close(modal) end
                if modal and UI:isWidgetShown(modal) then error('confirmation still shown') end
                trace('finish_confirm_closed')
                confirmation=false
                fn()
            end)
            if not ok then
                confirmation=false;finishing=false
                trace('finish_exception')
                info('Could not finish batch. Reopen Batch AI Define to check the queue. Saved meanings are kept.')
            end
        end)
        if not task then
            confirmation=false;finishing=false
            info('Could not schedule batch completion. Queue and saved meanings are kept.')
        end
    end
    local function confirm(text,caption,fn,deferFinish)
        if confirmation or finishing or not alive() or not existing then return end
        local header=existing.header
        confirmation=true
        local Confirm=require('ui/widget/confirmbox')
        local answered,modal=false,nil
        local function finish(accepted)
            if answered then return end;answered=true
            if deferFinish then trace(accepted and 'finish_confirm_accept' or 'finish_confirm_cancel') end
            local function apply()
                if not alive() then finishing=false;return end
                local v=S.snapshot()
                if not v or v.header~=header then finishing=false;return end
                existing=v
                if accepted then fn() else finishing=false;render() end
            end
            if deferFinish then afterFinishEvent(apply,modal)
            else confirmation=false;apply() end
        end
        modal=Typography.native(Confirm,{text=text,ok_text=caption,flush_events_on_show=not deferFinish,ok_callback=function() finish(true) end,
            cancel_callback=function() finish(false) end})
        if deferFinish then trace('finish_confirm_show') end
        UI:show(modal)
    end
    local function retryReady(v)
        return v and v.mode=='completed' and not v.active and not v.error and v.failed>0
    end
    local function retry(id,revision)
        if not retryReady(existing) or existing.revision~=revision then render();return end
        -- Read the saved batch selections again; never pass a whole profile or
        -- change settings for an already active request.
        local fresh,why=Config.load();if not fresh then info(tostring(why));return end
        local selected=Config.batch(fresh)
        local preferences={definition_language=selected.definition_language,
            batch_model_fallback=selected.batch_model_fallback==true,
            batch_adaptive_recovery=selected.batch_adaptive_recovery==true,
            batch_auto_recovery=Recovery.automaticEnabled(selected),
            batch_final_retry=selected.batch_final_retry~=false,
            batch_max_attempts=Recovery.attemptLimit(selected)}
        for _,specs in ipairs({Prefs.fields,Prefs.advanced,{Prefs.get('definition_translation_language')}}) do
            for _,spec in ipairs(specs) do preferences[spec.field]=selected[spec.field] end
        end
        -- A Mixed queue retains its original slot plan on manual retry.
        if Prefs.isMixed(existing.header.settings.definition_type) or Prefs.isMixed(selected.definition_type) then
            preferences.definition_type=existing.header.settings.definition_type
        end
        local called,ok,e=pcall(S.retry,id,revision,preferences)
        if not called then ok,e=nil,'internal_error' end
        if not ok then errorMsg='Could not retry: '..tostring(e);sync();render();return end
        -- Queue is durable before start. If attaching the runner fails, Resume
        -- is available and the retry selection remains intact.
        control('start')
    end
    local function retryAll()
        if not retryReady(existing) then return end
        local revision=existing.revision
        local rows,e=S.failed();if not rows then info(tostring(e));return end
        local missing=0;for _,row in ipairs(rows) do missing=missing+row.missing end
        if #rows==0 then render();return end
        confirm('Retry '..#rows..' failed cards ('..missing..' missing meanings)? Saved meanings will be kept. Additional AI requests may apply.','Retry',function() retry(nil,revision) end)
    end
    failedMenu=function(page)
        if not alive() or confirmation then return end
        local v=S.snapshot();if not retryReady(v) then sync();render();return end
        existing=v;local revision=v.revision
        local failed,e=S.failed();if not failed or #failed==0 then info(tostring(e or 'No failed cards'));render();return end
        local rows={}
        local function back() sync();render() end
        -- Every label is only a display hint. Actions use the persistent ID,
        -- not the word, which may be ambiguous or truncated by the widget.
        for _,f in ipairs(failed) do
            local row=f
            rows[#rows+1]={label=row.word..' ('..row.completed..'/'..v.quantity..')',icon='book',labelCallback=function()
                if not inChild or not alive() or confirmation or existing.revision~=revision then return end
                local history=S.attemptHistory(row.id)
                local last=history and history.recent[#history.recent]
                local cause=last and last.diagnostic and last.diagnostic.category or row.reason or 'unknown'
                cause=cause:gsub('_',' ')
                local attempts=history and history.counts[row.completed+1] or 0
                confirm(row.word..'\nSaved: '..row.completed..'/'..v.quantity..'\nMissing: '..row.missing..'\nLast failure: '..cause..'\nAttempts for next meaning: '..attempts..'\n\nRetry only this card? Saved meanings will be kept.','Retry',function() retry(row.id,revision) end)
            end}
        end
        generation=generation+1;local ticket=generation
        for _,row in ipairs(rows) do local cb=row.labelCallback;row.labelCallback=function()
            if generation~=ticket or not dialog or not UI:isWidgetShown(dialog) then return end;cb()
        end end
        show(V.tools{batchStyle=true,title='Failed cards ('..#failed..')',titleIcon='book',options=rows,page=page,close=back,dismiss=close,
            go=function(n) if generation==ticket then failedMenu(n) end end},true)
    end
    local function stop()
        if not existing or (existing.mode~='running' and existing.mode~='paused' and existing.mode~='ready') then return end
        confirm('Stop generation? Remaining cards will be cancelled. Saved meanings will be kept. You can resume remaining cards later.','Stop',function()
            if existing.mode=='running' or existing.mode=='paused' or existing.mode=='ready' then control('stop') else render() end
        end)
    end
    local function clearQueue()
        if not existing then finishing=false;return end
        -- A deferred action must never discard a different or newly active job.
        local v=S.snapshot()
        if not v or v.header~=existing.header or v.active then finishing=false;return end
        existing=v
        if v.mode~='ready' and v.mode~='stopped' and v.mode~='completed' then finishing=false;return end
        trace('finish_discard_begin')
        if v.mode=='ready' then local ok,e=S.stop();if not ok then finishing=false;trace('finish_discard_failed');info(tostring(e));return end end
        local ok,why=S.discard()
        if not ok then finishing=false;trace('finish_discard_failed');info(tostring(why));return end
        trace('finish_discard_ok')
        existing=nil
        local fresh=Config.load()
        if fresh then
            cfg,scope,quantity=Config.batch(fresh)
            if scope=='book' and (type(book)~='string' or book=='') then scope='all' end
        end
        Cache.invalidate();refresh(.2,true)
    end
    local function discard()
        confirm('Discard this queue and its progress? No saved meanings will be deleted.','Discard',clearQueue,true)
    end
    local function done()
        local v=S.snapshot()
        if not v or v.active or (v.mode~='completed' and v.mode~='stopped') then return end
        existing=v
        if v.failed>0 or v.cancelled>0 then
            confirm('Finish this batch and return to setup? Unfinished queue entries will be discarded. Saved meanings will be kept.','Done',clearQueue,true)
        else afterFinishEvent(clearQueue) end
    end
    local function armPoll()
        if pollTask then return end
        pollTask=schedule(1,function() pollTask=nil;poll() end)
        if not pollTask then
            close();info('Could not schedule batch progress updates. Reopen Batch AI Define. Queue preserved.')
        end
    end
    local function watch()
        if closed or not existing or not ((existing.mode=='running' and not existing.error) or existing.active or existing.sleepPending or existing.waitingAuto) then
            cancel(pollTask);pollTask=nil;return
        end
        armPoll()
    end
    poll=function()
        if not alive() or not dialog or not UI:isWidgetShown(dialog) then close();return end
        if not existing then return end
        local deviceOK,device=pcall(require,'device')
        if deviceOK and device.screen_saver_mode then armPoll();return end
        local old=existing;local v,e=S.snapshot()
        if not v then errorMsg=tostring(e);blocked=true;render();return end
        existing=v
        if not confirmation and not finishing and (old.revision~=v.revision or old.error~=v.error or old.sleepPending~=v.sleepPending or old.waitingAuto~=v.waitingAuto or old.handoffError~=v.handoffError) then render() end
        watch()
    end
    local function chooseQuantity(v)
        if existing or blocked or Prefs.isMixed(cfg.definition_type) or type(v)~='number' or v%1~=0 or v<1 or v>5 or v==quantity then return end
        quantity=v;pendingQuantity=v
        local patch=dialog and dialog._fs_batch_update_quantity
        if patch then local ok,done=pcall(patch,v);if ok and done then return end end
        -- Exceptional geometry or legacy adapters: redraw in memory only.
        -- Discovery remains valid and the draft still has no I/O.
        render()
    end
    render=function()
        if not alive() then close();return end
        generation=generation+1;local ticket=generation
        local function live(fn) return function(...)
            if ticket~=generation or confirmation or deleting or finishing or not alive() or inChild or not dialog or not UI:isWidgetShown(dialog) then return end
            return fn(...)
        end end
        local canEdit=editable()
        local p=existing and not canEdit and existing.header.settings or cfg
        -- Completed queues allow editing preferences for a later batch, but
        -- cannot change their original slot plan. Never label an ordinary
        -- 1–5 slot receipt as Mixed (or hide Mixed on a three-slot receipt).
        local nextModeNote
        if existing and Prefs.isMixed(cfg.definition_type)~=Prefs.isMixed(existing.header.settings.definition_type) then
            local actual=existing.header.settings.definition_type
            local displayed={};for k,v in pairs(p) do displayed[k]=v end
            displayed.definition_type=actual;p=displayed
            if canEdit then nextModeNote=Prefs.display('definition_type',cfg.definition_type)..' applies to the next batch. Tap Done to return to setup.' end
        end
        local n=existing and existing.total or plan and #plan.tasks
        local qty=existing and existing.quantity or quantity
        local add=existing~=nil and existing.header.mode=='add'
        local selected=existing and existing.header.scope or scope
        local quick={}
        for _,x in ipairs({{'definition_language',shortLanguage(p.definition_language)},{'definition_cefr',p.definition_cefr},{'definition_type',Prefs.mode(p.definition_type).short},{'definition_examples',p.definition_examples==0 and 'No Ex.' or tostring(p.definition_examples)..' Ex.'}}) do local f=x[1];quick[#quick+1]={text=x[2],callback=live(function() choose(f,render) end)} end
        if existing then trace("progress_view_begin") end
        local built,w=pcall(V.batch,{scope=labels[selected],quantity=qty,quantityLocked=Prefs.isMixed(p.definition_type),count=n and ((existing and 'Cards in queue: ' or (add and 'Cards with meanings: ' or 'Cards without meanings: '))..n) or (errorMsg and 'Discovery unavailable' or 'Scanning cards…'),
            estimate=n and ('Estimated requests: '..n*qty) or (errorMsg and 'Estimated requests: unavailable' or 'Calculating requests…'),quick=quick,locked=existing~=nil or blocked,settingsLocked=not canEdit,
            appendMode=add,liveQuantity=not existing and not blocked,cardCount=n,
            chooseScope=live(scopeMenu),chooseQuantity=live(chooseQuantity),tools=live(tools),close=close,
            action=add and '+ Add meanings' or 'Start generation',canPrepare=not existing and not blocked and plan~=nil and #plan.tasks>0,prepare=prepare,
            progress=existing, start=live(function() control('start') end),pause=live(function() control('pause') end),stop=live(stop),done=live(done),
            retryAll=retryReady(existing) and live(retryAll) or nil,viewFailed=retryReady(existing) and live(function() failedMenu(1) end) or nil,
            discard=existing and not existing.active and (existing.mode=='ready' or existing.mode=='completed' or existing.mode=='stopped') and live(discard) or nil,
            note=errorMsg or nextModeNote or (existing and existing.handoffError and ('Could not start: '..existing.handoffError)) or (existing and existing.error and ('Queue error: '..existing.error)) or (not existing and (add and 'Adds new definitions only. Existing meanings are kept.' or 'Only cards without saved meanings. Context is sent to the selected AI service.') or nil)})
        if not built then
            trace('progress_view_failed');if existing and existing.mode=='running' then pcall(S.pause) end
            close();info('Batch AI Define: could not open progress panel. Queue preserved.');return
        end
        local shown=pcall(show,w)
        if not shown then trace('progress_view_failed');if existing and existing.mode=='running' then pcall(S.pause) end;close();info('Batch AI Define: could not open progress panel. Queue preserved.');return end
        if existing then trace('progress_view_ok') end
        watch()
    end
    refresh=function(delay,keepPanel,initial,scopeTransition)
        if not alive() then close();return end
        serial=serial+1;cancel(scanTask);scanTask=nil
        local ticket=serial;plan=nil;planToken=nil;scan=nil;errorMsg=nil
        local startedRevision
        -- Scope selection: leave the existing scope picker visible until the
        -- fresh count is ready; avoid a provisional Batch panel and repaint.
        local transitionDialog=scopeTransition and dialog or nil
        if not keepPanel and not initial and not transitionDialog then render() end
        -- Keep the terminal panel until discovery is complete. Its callbacks
        -- are guarded by finishing, so no stale count can start a new batch.
        local function current() if not alive() then close();return false end;return ticket==serial end
        local function complete(e)
            if not current() then return end
            scan=nil;errorMsg=e;finishing=false;owner._batch_ai_opening=nil
            if not inChild or (transitionDialog and dialog==transitionDialog) then render() end
            if keepPanel then trace(e and 'finish_scan_failed' or 'finish_render_ok') end
        end
        local function step()
            if not current() then return end
            local called,done,e=pcall(D.step,scan,32)
            if not called then complete('Could not read batch discovery data.');return end
            if done==nil then complete(e or 'Discovery unavailable');return end
            if done then
                local ok,result,why=pcall(D.result,scan)
                if ok and result then
                    local finishedRevision=revision()
                    if startedRevision and finishedRevision~=startedRevision then
                        -- Do not cache or present a mixed snapshot as a valid count.
                        complete('Cards changed during discovery. Reopen Batch AI Define.');return
                    end
                    plan=result;planToken=startedRevision
                    Cache.put(planToken,D,plan)
                end
                complete((not ok or not result) and (why or 'Discovery unavailable') or nil)
            else
                scanTask=schedule(.02,function() scanTask=nil;step() end)
                if not scanTask then complete('Could not schedule card discovery.') end
            end
        end
        scanTask=schedule(delay or .05,function()
            scanTask=nil
            if not current() then return end
            if keepPanel then trace('finish_scan_begin') end
            startedRevision=revision()
            local ok,result,e=pcall(D.begin,options())
            if not ok or not result then complete(ok and (e or 'Discovery unavailable') or 'Could not read batch discovery data.');return end
            scan=result;step()
        end)
        if not scanTask then complete('Could not schedule card discovery.') end
    end
    loadQueue()
    if existing or blocked then Cache.invalidate();render()
    else
        local token=revision()
        plan=Cache.get(token,D)
        if plan then planToken=token;render() else
            -- Do not paint an empty count and immediately replace it on a
            -- cache miss. Keep the owner visible until discovery finishes.
            owner._batch_ai_opening=true
            refresh(nil,false,true)
        end
    end
    return true
end
return M
