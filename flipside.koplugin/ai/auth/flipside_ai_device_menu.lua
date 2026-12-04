-- Kindle device-code login; separate from the official SIWC Android account.
local M={}
local account,selected,saved,loaded,busy,login=nil,nil,false,false,false,nil
local loadReason
-- Share the live session with manual generation; no network or UI work.
local function loadSession(A,Store)
    if not loaded and not account then
        local a,m=Store.load()
        loadReason=not a and m or nil
        if A.validStored(a) then account,selected,saved,loaded=a,m,true,true
        elseif m~='private_storage_unavailable' then loaded=true end
    end
end
function M.localReadiness()
    local A=require('flipside_ai_device_auth')
    loadSession(A,require('flipside_ai_device_store'))
    if login or busy then return false,'waiting_ai' end
    if not A.validStored(account) then return false,'waiting_authentication' end
    if not selected then return false,'waiting_model' end
    return true -- expired access tokens can be renewed by the existing generation flow
end
local lastAttempt,attemptAccount
function M.refreshCatalogue(days,callback,control,alive,manual)
    local A=require('flipside_ai_device_auth')
    loadSession(A,require('flipside_ai_device_store'))
    if busy or login then return false,'busy' end
    local spec=A.catalogueSpec(account);if not spec then return false,'session_not_ready' end
    local c=A.cachedCatalogue(account);local now=os.time()
    if not manual and c and now>=c.fetched_at and now-c.fetched_at<(days or 7)*86400 then return false,'fresh' end
    if not manual and attemptAccount==account and lastAttempt and now>=lastAttempt and now-lastAttempt<3600 then return false,'backoff' end
    local original=account;attemptAccount=original;lastAttempt=now
    control=control or {};control.background=true;control.catalogue=true
    return require('flipside_ai_transport').start(spec,function(r)
        if account~=original or login or not alive() then callback({ok=false,error='cancelled'});return end
        if not r.ok then callback({ok=false,error=r.error,status=r.status});return end
        local snapshot,persisted=A.saveCatalogue(original,r.models)
        callback(snapshot and {ok=true,models=snapshot.models,fetched_at=snapshot.fetched_at,persisted=persisted} or {ok=false,error='invalid_catalogue'})
    end,control)
end
-- Contextual generation uses the very same session and transport as Test connection.
-- No change to device login, polling, or credential storage format.
function M.generate(prompt,callback,alive,inline,fast,days)
    local A=require('flipside_ai_device_auth'); local Store=require('flipside_ai_device_store'); local T=require('flipside_ai_transport')
    loadSession(A,Store)
    if busy or login then return false,'Another ChatGPT request is running.' end
    if not A.validStored(account) or not selected then
        if inline and inline.background then return false,not A.validStored(account) and 'subscription_not_connected' or 'subscription_model_missing' end
        return false,'Connect to ChatGPT and choose a model in AI Define settings.'
    end
    local chosen=selected
    local model=A.fastModel(account,chosen,fast,days)
    local function fail(r) callback(r) end
    local function run(spec,done)
        busy=true
        local ok,e=T.start(spec,function(r) busy=false; done(r) end,inline)
        if not ok then busy=false; fail({ok=false,error=e}) end
    end
    local function generate()
        if not alive() then return end
        model=A.fastModel(account,chosen,fast,days)
        local spec=A.testSpec(account,model)
        if not spec then fail({ok=false,error='invalid_request'}); return end
        spec.body.instructions='Follow the dictionary task in the user message. Return only the requested definition.'
        spec.body.input[1].content[1].text=prompt
        local used=account
        run(spec,function(r)
            r.model=model
            if inline and inline.manual_access_proof and not inline.background and r.ok then
                callback(r,function() return account==used and selected==chosen end)
            else callback(r) end
        end)
    end
    if account.expires_at>os.time()+60 then generate()
    else
        local old=account
        run(A.refreshSpec(old),function(r)
            if account~=old then fail({ok=false,error='cancelled'}); return end
            local replacement=r.ok and A.normalize(r.data,old)
            if not replacement then
                if A.renewalRejected(r) then Store.clear(); account=nil; selected=nil; saved=false; loaded=true end
                fail(r.ok and {ok=false,error='invalid_token_response'} or r); return
            end
            account=replacement; saved=Store.save(account,selected)==true
            -- Keep the live session available for another verified local save;
            -- only a provider rejection or explicit disconnect clears disk state.
            generate()
        end)
    end
    return true
end
function M.open(owner,newMenu,newInfo)
    local UI=require('ui/uimanager'); local D=require('device'); local T=require('flipside_ai_transport')
    local A=require('flipside_ai_device_auth'); local Store=require('flipside_ai_device_store')
    local ButtonDialog=require('flipside_ai_batch_typography').class(require('ui/widget/buttondialog')); local Confirm=require('flipside_ai_batch_typography').class(require('ui/widget/confirmbox'))
    loadSession(A,Store)
    local root
    local function visible() return UI:isWidgetShown(owner) and root and UI:isWidgetShown(root) end
    -- Explicit ownership survives external UIManager.show wrappers. The shared
    -- popup bridge handles modal priority and native descendant cleanup.
    local function showOwned(w,parent)
        w._fs_explicit_owner=parent or root
        UI:show(w)
    end
    local notice
    local function clearNotice()
        local old=notice;notice=nil
        if old and UI:isWidgetShown(old) then UI:close(old) end
    end
    local function showNotice(w)
        clearNotice()
        if not visible() then return end
        notice=w;showOwned(w)
    end
    local function info(text) if visible() then showNotice(newInfo({text=text})) end end
    local function status()
        if not A.validStored(account) then return 'Not connected' end
        if account.expires_at<=os.time()+60 then return 'Renewal needed' end
        return saved and 'Connected (saved)' or 'Connected (session)'
    end
    local function config() local ok,c=pcall(function() return require('flipside_ai_config').load() end);return ok and c or {} end
    local function rows()
        local c=A.cachedCatalogue(account);local cfg=config()
        return {{text='Account',mandatory=status(),action='status'},
            {text='Connect using QR Code',action='connect'},
            {text='Model',mandatory=selected or 'Not set',action='model'},
            {text='Catalogue status',mandatory=c and 'Cached' or 'Built-in',action='catalogue_status'},
            {text='Refresh models',action='catalogue_refresh'},
            {text='Automatic model updates',mandatory=cfg.model_auto_update~=false and 'On' or 'Off',action='catalogue_auto'},
            {text='Update interval',mandatory=tostring(cfg.model_update_days or 7)..' days',action='catalogue_interval'},
            {text='Faster Models for Quick Actions',mandatory=cfg.faster_models==true and 'On' or 'Off',action='catalogue_fast'},
            {text='Test connection',action='test'},
            {text='Disconnect',action='disconnect'},
            {text='Back',action='back'}}
    end
    local function menu(title,items,callback)
        local w; w=newMenu({title=title,item_table=items,covers_fullscreen=true,is_borderless=true,is_popout=false,circular_swipe_pager=true,onMenuSelect=function(_,item) if item then callback(w,item) end; return true end}); UI:show(w); return w
    end
    local function refresh() if visible() then root.item_table=rows(); root:updateItems(root.page) end end
    local function accessChanged()
        local ok,C=pcall(require,'flipside_ai_config')
        if ok and C.notifyAutoAccessChanged then pcall(C.notifyAutoAccessChanged,'device') end
    end
    local function persist()
        saved=A.validStored(account) and Store.save(account,selected)==true or false
        return saved
    end
    local function err(r)
        local map={device_expired='Device code expired. Start a new sign-in.',invalid_device_response='OpenAI returned an invalid device-code response.',invalid_token_response='OpenAI returned incomplete or mismatched credentials.',subprocess_error='The authorization worker stopped unexpectedly.',subprocess_unavailable='This KOReader version lacks the required subprocess support.',cancelled='Request cancelled.',request_deadline='The request timed out.',invalid_subprocess_result='The authorization worker returned an incomplete result.'}
        return (map[r.error] or require('flipside_ai_define').message(r.error,r.status))..(r.status and (' (HTTP '..tostring(r.status)..')') or '')
    end
    local function request(spec,callback)
        if busy then info('Another request is running.'); return false end
        busy=true
        local ok,e=T.start(spec,function(r) busy=false; callback(r) end)
        if not ok then busy=false; info(err({error=e})); return false end
        return true
    end
    local function ensureAccount(callback)
        if busy or login then info('Wait for or cancel the active request.'); return end
        if not A.validStored(account) then info('Connect your account first.'); return end
        if account.expires_at>os.time()+60 then callback(account); return end
        local old=account
        request(A.refreshSpec(old),function(r)
            if account~=old then return end
            local nextAccount=r.ok and A.normalize(r.data,old)
            if not nextAccount then
                if A.renewalRejected(r) then Store.clear(); account=nil; selected=nil; saved=false; loaded=true; refresh() end
                info('Session renewal failed. Reconnect your account.\n'..err(r.ok and {error='invalid_token_response'} or r)); return
            end
            account=nextAccount
            if not persist() then
                info('Session renewed in memory, but private storage is unavailable. Check Account before restarting.')
            end
            refresh(); if visible() then callback(account) end
        end)
    end
    local function showQRLogin(device)
        if not visible() then return end
        local attempt={root=root}; login=attempt; local dialog,qr,stopWorker
        local function closeWidget(w) if w and UI:isWidgetShown(w) then UI:close(w) end end
        local function stop()
            if login~=attempt then return false end
            login=nil; if stopWorker then stopWorker(); stopWorker=nil end
            closeWidget(qr); closeWidget(dialog); return true
        end
        attempt.cancel=stop
        local function showQR()
            if login~=attempt or os.time()>=device.expires_at then return end
            closeWidget(qr)
            local ok,q=pcall(function() return require('ui/widget/qrmessage'):new{text=A.VERIFICATION_URL,width=D.screen:getWidth(),height=D.screen:getHeight()} end)
            if ok then qr=q; showOwned(qr,dialog) else info('QR display unavailable. Use the official address shown with your code.') end
        end
        local title='Connect to ChatGPT (Codex device login)\n\nScan the QR, sign in on your phone, then enter this one-time code:\n\n'..device.user_code..'\n\n'..A.VERIFICATION_URL..'\n\nWaiting for authorization automatically. No return link or phone helper. Code expires in up to 15 minutes.'
        dialog=ButtonDialog:new{title=title,dismissable=false,buttons={{{text='Show QR Code',callback=showQR}},{{text='Cancel',callback=stop}}}}
        clearNotice();showOwned(dialog)
        if not UI:isWidgetShown(dialog) then stop(); return end
        local ok,worker,e=pcall(function() return require('flipside_ai_device_worker').start(device,function(r)
            if login~=attempt then return end
            -- Worker has settled; closing the UI cannot cancel or resurrect it.
            stopWorker=nil; stop()
            if not visible() then return end
            if not r.ok or not A.validStored(r.account) then info('Device authorization failed.\n'..err(r.ok and {error='invalid_token_response'} or r)); return end
            A.clearCatalogue(); account=r.account; loadReason=nil; selected=selected or A.models()[1]; persist(); refresh(); accessChanged()
            info(saved and 'ChatGPT connected (saved). Test connection to confirm model access.' or 'ChatGPT connected for this session. Local storage unavailable; sign in again after restarting.')
        end,function() return login==attempt and visible() and UI:isWidgetShown(dialog) end) end)
        if not ok or not worker then stop(); info(err({error=ok and e or 'subprocess_unavailable'})); return end
        stopWorker=worker -- Keep the short code visible first; Show QR opens the verification site.
    end
    local function connect()
        if login or busy then info('Wait for or cancel the active request.'); return end
        request(A.startSpec(),function(r)
            if not visible() then return end
            if not r.ok then info('Could not obtain a device code.\n'..err(r)..'\nIf device login is disabled, check your ChatGPT account/workspace settings.'); return end
            local device=A.parseDevice(r.data)
            if not device then info(err({error='invalid_device_response'})); return end
            showQRLogin(device)
        end)
    end
    local function chooseModel()
        if not A.validStored(account) then info('Connect your account first.'); return end
        local items,seen={},{};local c=A.cachedCatalogue(account)
        local function add(id) seen[id]=true;items[#items+1]={text=id,id=id,mandatory=selected==id and 'Selected' or nil} end
        if c then for _,m in ipairs(c.models) do add(m.id) end else for _,id in ipairs(A.models()) do add(id) end end
        if selected and not seen[selected] then table.insert(items,1,{text=selected,id=selected,mandatory='Selected / not listed'}) end
        items[#items+1]={text='Back'}
        menu('ChatGPT model (availability depends on plan)',items,function(w,item) if item.id then local changed=selected~=item.id; selected=item.id; persist(); refresh(); if changed then accessChanged() end end; UI:close(w) end)
    end
    root=menu('ChatGPT Subscription (device login)',rows(),function(w,item)
        if item.action=='connect' then
            showNotice(Confirm:new{text='Experimental Codex device login, adapted from KOAssistant. This uses Codex’s public OAuth client, not the official FlipSide Sign in with ChatGPT integration. For your own local account only; availability and limits depend on OpenAI. The OpenAI page identifies Codex CLI. If it instructs you to continue only from the actual CLI, cancel authorization. Never share codes. If private storage is unavailable, Continue also permits saving this session in KOReader local settings, like KOAssistant (accessible through USB/file access). It is never synced by FlipSide. Continue to request a code?',ok_text='Continue',ok_callback=function() if visible() then if Store.allowSettingsFallback then Store.allowSettingsFallback() end; connect() end end})
        elseif item.action=='status' then
            local detail=status()
            if not account then
                if loadReason=='private_storage_unavailable' then detail=detail..'\nLocal storage could not be read. Reconnect to save a new session.'
                elseif loadReason=='invalid_saved_session' then detail=detail..'\nSaved session is invalid. Reconnect to replace it.' end
            end
            if A.validStored(account) and not saved then
                -- Explicit status inspection also retries local persistence.
                if persist() then refresh(); detail=status()
                else detail=detail..'\nLocal storage unavailable. This session may be lost after restart.' end
            end
            local location=Store.storageLocation and Store.storageLocation()
            info(detail..(location=='settings' and '\nSaved in KOReader local settings; accessible through USB/file access.' or '\nPrivate local storage when available.')..'\nCredentials are stored separately from the official Android login, never synced.')
        elseif item.action=='model' then chooseModel()
        elseif item.action=='catalogue_status' then
            local c=A.cachedCatalogue(account)
            info((c and ('Last update: '..os.date('%Y-%m-%d',c.fetched_at)..'\n'..#c.models..' models listed.') or 'Built-in catalogue. No successful refresh yet.')..'\nCatalogue listing does not guarantee access. Selected model is preserved.')
        elseif item.action=='catalogue_refresh' then
            local accepted,e=require('flipside_ai_model_discovery').refresh(true,function(r)
                refresh();if r.ok then info(tostring(#r.models)..' models listed. '..(r.persisted and 'Catalogue saved.' or 'Session cache only.'))
                else info('Model refresh failed. Last valid catalogue retained. ('..tostring(r.error)..(r.status and ' / HTTP '..r.status or '')..')') end
            end)
            if not accepted then info('Model refresh unavailable. ('..tostring(e)..'). Check connection and account session.') end
        elseif item.action=='catalogue_auto' or item.action=='catalogue_interval' or item.action=='catalogue_fast' then
            local C=require('flipside_ai_config');local cfg=C.load()
            local function update(field,value)
                local current=C.load();if not current or current.definition_source~='subscription' then return end
                local ok=C.update(current,field,value);if ok and C.save(current) then refresh();require('flipside_ai_model_discovery').kick() else info('Could not save setting.') end
            end
            if cfg then
                if item.action=='catalogue_auto' then update('model_auto_update',cfg.model_auto_update==false)
                elseif item.action=='catalogue_fast' then update('faster_models',cfg.faster_models~=true)
                else
                    local choices={};for _,days in ipairs({1,7,30}) do choices[#choices+1]={text=days..' days',days=days} end;choices[#choices+1]={text='Back'}
                    menu('Update interval',choices,function(child,choice) if choice.days then update('model_update_days',choice.days) end;UI:close(child) end)
                end
            end
        elseif item.action=='test' then
            if not selected then info('Choose a model first.'); return end
            local model=selected
            showNotice(Confirm:new{text='Send a test definition using your ChatGPT plan? Only the word dusty is sent. Model access depends on your account.',ok_text='Test',ok_callback=function()
                if not visible() or model~=selected then return end
                ensureAccount(function(current)
                    local spec=A.testSpec(current,model); if not spec then info('Invalid model or session.'); return end
                    request(spec,function(r) if account~=current or not visible() then return end; if r.ok then info('AI Define — Connection successful\n\n'..r.text) else info(err(r)) end end)
                end)
            end})
        elseif item.action=='disconnect' then
            if login or busy then info('Cancel the active request first.'); return end
            A.clearCatalogue(); local cleared=Store.clear(); loadReason=nil; account=nil; selected=nil; saved=false; loaded=true; refresh()
            info(cleared and 'Local device session disconnected.' or 'Disconnected in memory. Private storage could not be cleared. Revoke access in account settings if needed.')
        elseif item.action=='back' then
            -- If the root is unexpectedly exposed during its own login,
            -- allow Back to cancel that attempt rather than silently ignore it.
            if login and login.root==w and login.cancel then login.cancel() end
            if not login and not busy then UI:close(w) end
        end
    end)
end
return M
