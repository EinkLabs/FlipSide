-- Opened explicitly from the Flashcards appearance menu. No startup hooks.
local S={}
function S.open(owner,newMenu,newInfo,managedReturn)
    local UI=require('ui/uimanager')
    local Input=require('flipside_ai_batch_typography').class(require('ui/widget/inputdialog'))
    local Confirm=require('flipside_ai_batch_typography').class(require('ui/widget/confirmbox'))
    local P=require('flipside_ai_providers')
    local C=require('flipside_ai_config')
    local A=require('flipside_ai_define')
    local F=require('flipside_ai_fast')
    local Discovery=require('flipside_ai_model_discovery')
    local cfg,err=C.load()
    local function info(text) if UI:isWidgetShown(owner) then UI:show(newInfo({text=text})) end end
    if not cfg then info(A.message(err)); return end
    local root, active, pending, generation=nil,nil,false,0
    local function menu(title,items,onSelect,gesturePager)
        local w
        w=newMenu({title=title,item_table=items,covers_fullscreen=true,is_borderless=true,is_popout=false,
            circular_swipe_pager=gesturePager==true or title=='Model management',
            onMenuSelect=function(_,item) if item then onSelect(w,item) end; return true end})
        UI:show(w); return w
    end
    local function profile() return C.profile(cfg) end
    local function items()
        local p=profile()
        local subscription=cfg.definition_source=='subscription'
        local rows={{text='Provider',mandatory=subscription and 'ChatGPT Subscription' or P.get(p.provider).name,action='provider'}}
        if not subscription then
            rows[#rows+1]={text='Model',mandatory=p.model or 'Not set',action='model'}
            rows[#rows+1]={text='API key',mandatory=p.key~='' and 'Configured' or 'Not set',action='key'}
            rows[#rows+1]={text='Faster Models for Quick Actions',mandatory=cfg.faster_models and 'On' or 'Off',action='fast'}
            rows[#rows+1]={text='Model management',action='catalogue'}
            rows[#rows+1]={text='Effective model',mandatory=F.apiModel(p.provider,p.model,cfg.faster_models,p.key) or 'Not set',action='effective'}
        end
        if not subscription then rows[#rows+1]={text='Test connection',action='test'} end
        rows[#rows+1]={text='Back',action='back'}
        return rows
    end
    local function refresh() if root and UI:isWidgetShown(root) then root.item_table=items(); root:updateItems(root.page) end end
    local function update(field,value)
        local fresh,e=C.load(); if not fresh then info(A.message(e)); return false end
        -- Bind edits to the provider active when this menu was opened.
        if field~='provider' and field~='faster_models' and field~='definition_language' and field~='definition_source' and fresh.provider~=cfg.provider then info('Provider changed. Reopen AI Define settings.'); return false end
        local ok,reason=C.update(fresh,field,value)
        if ok then ok,reason=C.save(fresh) end
        if not ok then info(A.message(reason)); return false end
        cfg=fresh; refresh(); Discovery.kick(); return true
    end
    local function editor(field)
        local iskey=field=='key'
        local p=profile()
        local dialog
        local buttons={{text='Cancel',id='close',callback=function() UI:close(dialog) end},
            {text='Save',callback=function()
                local value=dialog:getInputText() or ''
                if iskey and value:match('^%s*$') then info('Enter a key, or use Remove to delete the saved key.'); return end
                if update(field,value) then UI:close(dialog) end
            end}}
        if iskey and p.key~='' then table.insert(buttons,2,{text='Remove',callback=function()
            if update('key','') then UI:close(dialog) end
        end}) end
        dialog=Input:new{title=iskey and 'API key' or 'Model ID',
            description=iskey and 'Stored locally, not encrypted or synced. Enter a new key to replace the existing one.' or 'Enter the exact model ID from your provider.',
            input=iskey and '' or (p.model or ''),text_type=iskey and 'password' or 'text',
            input_type='text',allow_newline=false,buttons={buttons}}
        UI:show(dialog); dialog:onShowKeyboard()
    end
    -- Reuse the existing source flag rather than making subscription a fake API
    -- provider. API keys and both subscription session stores remain untouched.
    local function openSubscription()
        local D=require('device')
        if D.isKindle and D:isKindle() then
            require('flipside_ai_device_menu').open(root,newMenu,newInfo)
        else
            require('flipside_ai_siwc_menu').open(root,newMenu,newInfo,function()
                local fresh=C.load(); if fresh then cfg=fresh; refresh() end
            end)
        end
    end
    local function chooseProvider()
        local rows={{text='ChatGPT Subscription',subscription=true,mandatory=cfg.definition_source=='subscription' and 'Selected' or nil}}
        for _,p in ipairs(P.list()) do
            rows[#rows+1]={text=p.name,mandatory=cfg.definition_source~='subscription' and cfg.provider==p.id and 'Selected' or nil,id=p.id}
        end
        rows[#rows+1]={text='Back'}
        menu('AI provider',rows,function(w,item)
            if not item.subscription and not item.id then UI:close(w); return end
            local fresh,e=C.load(); if not fresh then info(A.message(e)); return end
            local ok,reason=C.update(fresh,'definition_source',item.subscription and 'subscription' or 'api')
            if ok and not item.subscription then ok,reason=C.update(fresh,'provider',item.id) end
            if ok then ok,reason=C.save(fresh) end
            if not ok then info(A.message(reason)); return end
            cfg=fresh; UI:close(w); refresh(); Discovery.kick()
            if item.subscription then openSubscription() end
        end,true)
    end
    local function chooseModel()
        local rows={{text='Enter model ID manually',manual=true}}
        local p=profile()
        local entries,source=Discovery.profileCatalogue(p.provider,p.key)
        local seen={}
        for _,entry in ipairs(entries) do
            local id=entry.id;seen[id]=true
            rows[#rows+1]={text=id,mandatory=p.model==id and 'Selected' or (entry.capability=='text_candidate' and 'Verify' or nil),id=id}
        end
        -- Preserve a manually entered or absent selected ID; never replace it.
        if p.model and not seen[p.model] then table.insert(rows,2,{text=p.model,mandatory=source=='cache' and 'Selected / not listed' or 'Selected',id=p.model}) end
        rows[#rows+1]={text='Back'}
        menu('AI model',rows,function(w,item)
            if item.manual then UI:close(w); editor('model')
            elseif not item.id or update('model',item.id) then UI:close(w) end
        end,true)
    end
    local function management()
        local function managementRows()
            local current=profile();local _,source,when=Discovery.profileCatalogue(current.provider,current.key)
            return {{text='Automatic model updates',mandatory=cfg.model_auto_update~=false and 'On' or 'Off',action='auto'},
                {text='Update interval',mandatory=tostring(cfg.model_update_days or 7)..' days',action='interval'},
                {text='Refresh models',mandatory=pending and 'Refreshing' or ((current.key=='' or not C.validKey(current.key)) and 'API key required' or nil),action='refresh'},
                {text='Last update',mandatory=when and os.date('%Y-%m-%d',when) or 'Never',action='status'},
                {text='Catalogue status',mandatory=source=='cache' and 'Cached' or 'Built-in',action='status'},
                {text='Selected model',mandatory=Discovery.modelStatus(current.provider,current.key,current.model),action='status'},
                {text='Back',action='back'}}
        end
        local function updateMenu(w) if UI:isWidgetShown(w) then w.item_table=managementRows();w:updateItems(w.page) end end
        menu('Model management',managementRows(),function(w,item)
            if item.action=='back' then UI:close(w)
            elseif item.action=='auto' then if update('model_auto_update',cfg.model_auto_update==false) then updateMenu(w) end
            elseif item.action=='interval' then
                local choices={};for _,days in ipairs({1,7,30}) do choices[#choices+1]={text=tostring(days)..' days',id=days,mandatory=cfg.model_update_days==days and 'Selected' or nil} end
                choices[#choices+1]={text='Back'}
                menu('Update interval',choices,function(child,choice) if choice.id then update('model_update_days',choice.id);updateMenu(w) end;UI:close(child) end)
            elseif item.action=='refresh' then
                if pending then info('Another AI request is running.');return end
                local current=profile()
                if current.key=='' or not C.validKey(current.key) then
                    info('Add an API key for '..P.get(current.provider).name..' to refresh models. The built-in catalogue is still available.')
                    return
                end
                pending=true;updateMenu(w)
                local accepted,e=Discovery.refresh(true,function(result)
                    pending=false;refresh();updateMenu(w)
                    if UI:isWidgetShown(w) then
                        if result.ok then info(tostring(#result.models)..' models listed. '..(result.persisted and 'Catalogue saved.' or 'Catalogue available for this session only.'))
                        else info('Model refresh failed. Last valid catalogue retained. ('..tostring(result.error or 'unknown')..')') end
                    end
                end)
                if not accepted then
                    pending=false;updateMenu(w)
                    if e=='missing_api_key' then info('Add an API key for this provider to refresh models. The built-in catalogue is still available.')
                    else info('Model refresh unavailable. ('..tostring(e)..')') end
                end
            elseif item.action=='status' then
                info('Catalogue entries do not guarantee access or pricing. Models not listed may still work. Unverified candidates are marked Verify. The selected model is never changed automatically.')
            end
        end)
    end
    local function test()
        if pending then info('Another AI request is running.'); return end
        local p=profile()
        local spec,reason=A.build(F.profile(p),'test')
        if not spec then info(A.message(reason)); return end
        UI:show(Confirm:new{text='Send a test definition request to '..P.get(p.provider).name..'?\nModel: '..tostring(F.profile(p).model)..'\n\nOnly the word dusty is used, not your cards. API usage may be billed.'..(p.provider=='gemini' and '\nTemporary errors may trigger up to 3 generation attempts with the same model, within a 75-second total limit.' or ''),ok_text='Test',cancel_text='Cancel',ok_callback=function()
            if pending or not UI:isWidgetShown(root) or not UI:isWidgetShown(owner) then return end
            pending=true; generation=generation+1; local ticket=generation
            local function done(r)
                if ticket~=generation then return end
                pending=false
                if not UI:isWidgetShown(root) or not UI:isWidgetShown(owner) then return end
                if r.ok then info('AI Define — Connection successful\nModel: '..tostring(F.profile(p).model)..'\n\n'..r.text)
                else info(A.message(r.error,r.status,r.provider_status,r.attempts,r.diagnostic,r.quota,r.retry_after)) end
            end
            local accepted,e=A.test(p,done)
            if not accepted then pending=false; info(A.message(e)) end
        end})
    end
    root=menu('AI Define settings',items(),function(w,item)
        if item.action=='provider' then chooseProvider()
        elseif item.action=='model' then chooseModel()
        elseif item.action=='key' then editor('key')
        elseif item.action=='fast' then update('faster_models',not cfg.faster_models)
        elseif item.action=='effective' then info('Selected: '..tostring(profile().model)..'\nEffective: '..tostring(F.profile(profile()).model)..'\nFast mode never changes your saved model or provider. If no fast model is mapped, the selected model is used.')
        elseif item.action=='catalogue' then management()
        elseif item.action=='test' then test()
        elseif item.action=='back' then
            generation=generation+1; UI:close(w)
            if not managedReturn then UI:nextTick(function() if UI:isWidgetShown(owner) then owner:showSentenceAppearance() end end) end
        end
    end)
end
return S
