-- Stage 7.18. Uses the existing monochrome Tools view; no new rendering hooks.
local M={}
local Typography=require('flipside_ai_batch_typography')
local Prefs=require('flipside_ai_preferences')
local Languages=require('flipside_ai_languages')
local Recovery=require('flipside_ai_batch_recovery')
local key='flipside_auto_ai_enabled'
function M.open(o)
    local C=o.config or require('flipside_ai_config')
    local settings=o.settings or G_reader_settings
    local worker=o.worker or require('flipside_ai_auto_worker')
    local UI=o.ui
    local revision=0
    local root,choose,advanced,recovery,monitor,monitorList,archiveList
    local function enabled() return settings:readSetting(key)==true end
    local function load()
        local c,e=C.load();if not c then o.info('Auto AI settings unavailable: '..tostring(e));return end
        C.initAuto(c);return c
    end
    local function update(field,v)
        local c=load();if not c then return false end
        local ok,e=C.updateAuto(c,field,v);if ok then ok,e=C.save(c) end
        if not ok then o.info('Could not save Auto AI setting: '..tostring(e));return false end
        if field=='definition_type' and worker.kick then pcall(worker.kick,worker) end
        return true
    end
    local function setEnabled(on)
        if on then local c=load();if not c then return false end;local ok,e=C.save(c);if not ok then o.info('Could not save Auto AI settings: '..tostring(e));return false end end
        local old=enabled()
        local ok,result=pcall(function() settings:saveSetting(key,on);return settings:flush() end)
        if not ok or result==false then pcall(settings.saveSetting,settings,key,old);o.info('Could not save Auto AI toggle.');return false end
        local called=pcall(worker.settingChanged,on)
        if not called then o.info('Auto AI worker unavailable. Reopen KOReader.');end
        return true
    end
    local function display(title,rows,back,page,go,cefr,language)
        if not o.alive() then return end
        revision=revision+1;local ticket=revision
        local function guard(f) return function(...) if revision==ticket and o.alive() then return f(...) end end end
        for _,r in ipairs(rows) do if r.toggle then r.toggle=guard(r.toggle) end;if r.labelCallback then r.labelCallback=guard(r.labelCallback) end end
        local returnParent=guard(function() revision=revision+1;back() end)
        o.show(o.view.tools{batchStyle=true,languageStyle=language,title=title,titleIcon='book',options=rows,page=page,cefrStyle=cefr,close=returnParent,dismiss=guard(function() revision=revision+1;o.dismiss() end),go=guard(go)},true)
    end
    local function confirm(text,fn,redraw,design)
        revision=revision+1;local ticket=revision
        local function finish(yes)
            if ticket~=revision or not o.alive() then return end
            revision=revision+1;if yes then fn() end;redraw()
        end
        local options={text=text,ok_text='Allow',flush_events_on_show=true,ok_callback=function() finish(true) end,cancel_callback=function() finish(false) end}
        if design then
            options.design_title=design.title
            options.design_question=design.question
            options.design_details=design.details
            UI:show(require('flipside_dialog_design').autoConfirm(options))
        else
            UI:show(Typography.native(require('ui/widget/confirmbox'),options))
        end
    end
    choose=function(field,back,page)
        local c=load();if not c then return end;local p,_,n=C.auto(c)
        local spec=Prefs.get(field)
        if field=='quantity' then spec={label='Meanings per card',options={}};for i=1,5 do if not Prefs.isMixed(p.definition_type) or i==3 then spec.options[#spec.options+1]={value=i,label=tostring(i)} end end
        elseif field=='definition_language' then spec={label='Definition language',options={}};for _,id in ipairs(Languages.getAllIds()) do spec.options[#spec.options+1]={value=id,label=Languages.getDisplay(id)} end
        elseif field=='batch_max_attempts' then spec={label='Attempts per meaning / round',options={}};for i=1,4 do spec.options[i]={value=i,label=tostring(i)} end end
        if not spec then return end
        local current=field=='quantity' and n or field=='batch_max_attempts' and Recovery.attemptLimit(p) or p[field]
        local rows={};local cefr=field=='definition_cefr';local icons={Auto='level-auto',A1='level-1',A2='level-2',B1='level-3',B2='level-4',C1='level-5',C2='level-6'}
        local definitionIcons={Dictionary='quick',General='batch-tag',Contextual='example',Mixed='synonyms'}
        for _,v in ipairs(spec.options) do local value=v.value;rows[#rows+1]={label=v.label,icon=cefr and icons[value] or (field=='definition_type' and definitionIcons[value]) or 'book',choice=true,checked=value==current,labelCallback=function() if update(field,value) then back() end end} end
        display(spec.label,rows,back,page,function(i)choose(field,back,i)end,cefr,field=='definition_language' or field=='definition_translation_language')
    end
    advanced=function(page,parentPage)
        local c=load();if not c then return end;local p=C.auto(c);local rows={};local icons={'part','synonyms','translation','ipa','info','link','antonyms','forms'}
        local redraw=function()advanced(page,parentPage)end
        for i,s in ipairs(Prefs.advanced) do local field=s.field;rows[#rows+1]={label=s.label,icon=icons[i],on=p[field],toggle=function()if update(field,not p[field])then redraw()end end}
            if field=='definition_translation' then rows[#rows+1]={label='Translation language',icon='translation',labelCallback=function()choose('definition_translation_language',redraw)end}end
        end
        rows[#rows+1]={label='Definition length',icon='book',labelCallback=function()choose('definition_length',redraw)end}
        display('Auto AI — Advanced options',rows,function()root(parentPage)end,page,function(i)advanced(i,parentPage)end)
    end
    recovery=function(page,parentPage)
        local c=load();if not c then return end;local p=C.auto(c);local rows={};local redraw=function()recovery(page,parentPage)end
        local function toggle(label,field,on,warning)
            rows[#rows+1]={label=label,icon='book',on=on,toggle=function()
                if not on and warning then confirm(warning,function()update(field,true)end,redraw)
                elseif update(field,not on) then redraw() end
            end}
        end
        toggle('Automatic recovery','batch_auto_recovery',Recovery.automaticEnabled(p))
        toggle('Final automatic retry','batch_final_retry',p.batch_final_retry~=false)
        toggle('Model fallback','batch_model_fallback',p.batch_model_fallback==true,'Allow automatic generation to switch to an eligible alternative only if the selected model is unavailable? This may cost more or use different plan limits.')
        toggle('Adaptive recovery','batch_adaptive_recovery',p.batch_adaptive_recovery==true,'Allow an extra recovery request with the original CEFR, definition length, examples and fields unchanged? Extra API usage may apply.')
        rows[#rows+1]={label='Maximum attempts: '..Recovery.attemptLimit(p),icon='book',labelCallback=function()choose('batch_max_attempts',redraw)end}
        display('Auto AI — Failure recovery',rows,function()root(parentPage)end,page,function(i)recovery(i,parentPage)end)
    end
    local states={{'pending','Pending'},{'generating','Generating'},{'saved','Completed'},{'failed','Failed'},{'skipped','Skipped'},{'unknown','Processed (legacy)'}}
    local labels={};for _,v in ipairs(states) do labels[v[1]]=v[2] end
    local function snapshot(base)
        local ok,s=pcall(worker.snapshot,base)
        if not ok or not s then o.info('Auto AI queue status unavailable. Your queue has not been cleared.');return end
        return s
    end
    local function detail(row)
        local text=row.word..'\n'..labels[row.state]
        if row.quantity then text=text..'\nMeanings saved at generation: '..row.completed..' / '..row.quantity end
        if row.reason then text=text..'\nReason: '..row.reason elseif row.state=='skipped' then text=text..'\nReason: not recorded (legacy result)' end
        if row.retry_of then text=text..'\nRetry of job: '..string.format('%.0f',row.retry_of) end
        if row.book then text=text..'\nBook: '..row.book end
        o.info(text)
    end
    monitorList=function(state,page,parentPage,monitorPage,base)
        local s=snapshot(base);if not s then return end
        local rows={{label='Refresh',icon='book',labelCallback=function()monitorList(state,page,parentPage,monitorPage,base)end}}
        for _,item in ipairs(s.rows) do
            if state=='all' or item.state==state then
                local row=item
                local prefix=state=='all' and labels[row.state]..': ' or ''
                rows[#rows+1]={label=prefix..row.word,icon='book',labelCallback=function()detail(row)end}
                if worker.retryProcessed and s.base==s.activeBase and (row.state=='failed' or (row.state=='skipped' and (not row.reason or row.reason=='existing_meaning' or row.reason=='duplicate_meaning' or row.reason=='invalid_definition'))) and row.sequence<=s.base+s.processed then
                    rows[#rows+1]={label='Retry missing: '..row.word,icon='book',labelCallback=function()
                        confirm('Generate only missing meanings for '..row.word..'? Existing meanings will be kept. Additional API usage may apply.',function()
                            local called,ok,why=pcall(worker.retryProcessed,row.sequence)
                            if not called or not ok then o.info('Retry not queued: '..tostring(called and why or 'worker_error')) end
                        end,function()monitorList(state,page,parentPage,monitorPage,base)end)
                    end}
                end
            end
        end
        if #rows==1 then rows[#rows+1]={label='No cards',icon='book',labelCallback=function()o.info('No cards in this category.')end} end
        display(state=='all' and 'All queued cards' or labels[state],rows,function()monitor(monitorPage,parentPage,base)end,page,function(i)monitorList(state,i,parentPage,monitorPage,base)end)
    end
    monitor=function(page,parentPage,base)
        local s=snapshot(base);if not s then return end
        local redraw=function()monitor(page,parentPage,base)end
        local hasRetries=false;for _,row in ipairs(s.rows) do if row.retry_of then hasRetries=true;break end end
        local rows={{label='Status: '..s.status,icon='book',labelCallback=function()o.info('Queue status at last refresh: '..s.status..'. Counts describe generation jobs in the displayed segment, not current card contents. Earlier segments are available in Archived history.')end},
            {label='Refresh',icon='book',labelCallback=redraw},
            {label=(hasRetries and 'Generation jobs: ' or s.segments and #s.segments>1 and 'Cards in segment: ' or 'All cards: ')..s.total,icon='book',labelCallback=function()monitorList('all',1,parentPage,page,base)end}}
        for _,v in ipairs(states) do
            local state=v[1];rows[#rows+1]={label=v[2]..': '..s[state],icon='book',labelCallback=function()monitorList(state,1,parentPage,page,base)end}
        end
        if s.warning then rows[#rows+1]={label='Queue warning',icon='info',labelCallback=function()o.info(s.warning=='waiting_setup' and 'Configure the active AI provider and API key. Pending cards are preserved; generation will check the local configuration again automatically.' or s.warning=='waiting_authentication' and 'Connect your ChatGPT account in AI Define settings. Pending cards are preserved.' or s.warning=='waiting_model' and 'Select a valid model in AI Define settings. Pending cards are preserved.' or s.warning=='waiting_ai' and 'Waiting for the current AI operation or sign-in to finish. Pending cards are preserved.' or s.warning=='configuration' and 'AI configuration is missing or invalid. Check the selected provider and API key. A changed active configuration can resume the queue. Pending cards are preserved.' or s.warning=='permission' and 'The provider refused access (permission or policy). Check account permissions and model access. A changed active configuration can resume the queue.' or s.warning=='subscription_model_missing' and 'Select a valid ChatGPT model in AI Define settings to resume.' or s.warning=='subscription_not_connected' and 'Connect your ChatGPT account and select a model to resume.' or s.warning=='session_expired' and 'Your ChatGPT session needs renewal. Reconnect your account to resume.' or s.warning=='model_unavailable' and 'The model or provider endpoint is unavailable. Check model access and selection. The queue is waiting for valid model access. Changing the active model or provider can resume the queue.' or s.warning=='authentication' and 'The queue is waiting for valid AI access. Check the configured API key or reconnect the ChatGPT account, and verify model access. A changed active configuration can resume the queue. Explicit OFF/ON remains available for authentication failures. Other safety blocks are not reset.' or s.warning=='rate_limit' and 'The AI provider limited requests. Automatic generation waits before retrying, within its configured retry budget. If the wait persists, turn Automatic generation OFF and ON once after the limit clears. Pending cards are preserved.' or s.warning=='busy_retry' and 'Another AI operation is running. Automatic generation waits and retries within its configured recovery budget. If the wait persists after the other operation finishes, turn Automatic generation OFF and ON once. Pending cards are preserved.' or s.warning=='provider_overload' and 'The AI provider is temporarily overloaded. Automatic generation retries with a bounded delay. If the wait persists, turn Automatic generation OFF and ON once after service recovers.' or s.warning=='queue_capacity' and 'The current segment is full. Let pending cards finish before adding more for automatic generation. Cards already added without a job can be processed using Batch AI Define.' or 'The worker or result history reported a problem. Pending cards are preserved. Historical results may be unavailable.')end} end
        if s.segments and #s.segments>1 then
            rows[#rows+1]={label='Archived history',icon='book',labelCallback=function()archiveList(1,parentPage,page)end}
        end
        local archived=base~=nil and base~=s.activeBase
        display(archived and 'Archived generation queue' or 'Generation queue',rows,function()if archived then archiveList(1,parentPage,1) else root(parentPage) end end,page,function(i)monitor(i,parentPage,base)end)
    end
    archiveList=function(page,parentPage,monitorPage)
        local s=snapshot();if not s then return end
        local rows={}
        for i=#(s.segments or {}),1,-1 do
            local b=s.segments[i]
            if b~=s.activeBase then
                local last=s.segments[i+1]
                rows[#rows+1]={label=string.format('Cards %.0f - %.0f',b+1,last),icon='book',labelCallback=function()monitor(1,parentPage,b)end}
            end
        end
        display('Archived history',rows,function()monitor(monitorPage,parentPage)end,page,function(i)archiveList(i,parentPage,monitorPage)end)
    end
    root=function(page)
        local c=load();if not c then return end;local p,_,n=C.auto(c);local on=enabled();local redraw=function()root(page)end
        local rows={{label='Automatic generation',icon='book',on=on,toggle=function()
            if on then setEnabled(false);redraw() else confirm('Automatically generate meanings for new cards added during reading? Their word and context are sent to the configured AI service. Additional API usage may apply. Pending jobs will resume.',function()setEnabled(true)end,redraw,{title='Automatically generate',question='Automatically generate meanings for new cards added during reading?',details='Their word and context are sent to the configured AI service. Additional API usage may apply. Pending jobs will resume.'}) end
        end}}
        for _,v in ipairs({{'quantity','Meanings per card: '..n},{'definition_language','Language: '..Languages.getDisplay(p.definition_language)},{'definition_cefr','CEFR: '..p.definition_cefr},{'definition_type','Definition: '..Prefs.mode(p.definition_type).short},{'definition_examples','Examples: '..tostring(p.definition_examples)}})do local field=v[1];rows[#rows+1]={label=v[2],icon='book',labelCallback=function()choose(field,redraw)end}end
        rows[#rows+1]={label='Advanced options',icon='book',labelCallback=function()advanced(1,page)end}
        rows[#rows+1]={label='Failure recovery',icon='book',labelCallback=function()recovery(1,page)end}
        rows[#rows+1]={label='Generation queue',icon='book',labelCallback=function()monitor(1,page)end}
        display('Auto AI Define',rows,o.back,page,root)
    end
    root(1)
end
return M
