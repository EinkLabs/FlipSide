-- Sign in with ChatGPT preview. Only an explicit user action opens a browser.
-- Private local session storage when supported. Official same-device browser only.
local M={}
local account,models,selected,busy,login,registration=nil,{},nil,false,nil,nil
local loaded,saved=false,false
local loadReason
-- Same-account cache only; reset on reconnect/disconnect. No session secrets on disk.
local catalogueAt,catalogueSubject,catalogueClient
local catalogueAttempt,catalogueAttemptAccount
local function cacheModels(S,data,original)
    if account~=original then return nil end
    local available=S.listModels(data)
    if #available==0 then return nil end
    models=available;catalogueAt=os.time();catalogueSubject=account.subject;catalogueClient=account.client_id
    return available
end
local function cachedModels(freshOnly,days)
    if not account or account.subject~=catalogueSubject or account.client_id~=catalogueClient or #models==0 or not catalogueAt then return nil end
    local age=os.time()-catalogueAt
    if freshOnly and (age<0 or age>=(days or 7)*86400) then return nil end
    return models
end
local function valid() return account and account.expires_at>os.time()+15 end
local function closeSocket(s) if s then pcall(s.close,s) end end
local function response(c,ok)
    local body=ok and 'Authorization received. Return to KOReader to finish connecting.' or 'Authorization not accepted. Return to KOReader.'
    pcall(function() c:settimeout(0.1); c:send('HTTP/1.1 '..(ok and '200 OK' or '400 Bad Request')..'\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Length: '..#body..'\r\nConnection: close\r\n\r\n'..body) end)
end
local errors={refresh_expired='ChatGPT session renewal has expired. Sign in again.',refresh_failed='OpenAI rejected or could not complete session renewal.',crypto_unavailable='Secure cryptography is unavailable on this device.',bad_callback='Authorization callback was invalid.',state_mismatch='Authorization state did not match.',consent_denied='Authorization was declined.',token_exchange_failed='OpenAI authorization exchange failed.',invalid_token_response='OpenAI returned incomplete credentials.',jwks_unavailable='Could not fetch OpenAI signing keys.',identity_validation_failed='Could not validate the OpenAI identity securely.',plan_permission_missing='ChatGPT plan usage permission was not granted.',request_deadline='The request exceeded the 75-second limit.',cancelled='Request cancelled.',provider_stopped='OpenAI did not complete the generation (possibly a usage limit).',incomplete_stream='OpenAI response was incomplete.'}
local function err(r)
    local text=(errors[r.error] or require('flipside_ai_define').message(r.error,r.status))..(r.status and r.error~='http_error' and (' (HTTP '..r.status..')') or '')
    local causes={ca_bundle_unavailable='No trusted CA certificate bundle.',tls_verification_failed='TLS certificate verification failed.',network_error='Network connection failed before an HTTP response.',transport_unavailable='The local HTTPS transport failed.',invalid_http_status='Invalid HTTP status.',invalid_json='Invalid JSON response.',invalid_request='Local request validation failed.',invalid_request_body='Local request body validation failed.',response_too_large='Response exceeded the local size limit.',http_error='OpenAI rejected the HTTP request.',unknown='Unknown transport failure.'}
    if causes[r.cause] then text=text..'\n'..causes[r.cause] end
    local stage,kind,family=require('flipside_ai_siwc').networkDetails(r)
    local labels={connect='TCP connection / DNS',tls='TLS handshake / certificate',send='Sending request',receive='Reading response',timeout='Timeout',dns='DNS resolution failed',refused='Connection refused',unreachable='Network unreachable',closed='Connection closed or reset',family='Address family unsupported',unknown='Unknown socket error'}
    if stage then text=text..'\nStage: '..labels[stage] end
    if family then text=text..' ('..family..')' end
    if kind then text=text..'\nDetail: '..labels[kind] end
    for _,a in ipairs(require('flipside_ai_siwc').networkAttempts(r)) do
        text=text..'\n'..a.family..' ('..a.route..'): '..labels[a.kind]
    end
    if r.error=='token_exchange_failed' and not r.status then text=text..'\nStart a fresh sign-in after checking the network. Do not reuse the return link.' end
    if r.oauth_error then text=text..'\nOAuth: '..r.oauth_error end
    if r.oauth_error=='invalid_grant' then text=text..'\nStart a new sign-in; do not reuse the old credential.' end
    return text
end
-- Same local state as manual generation, including unsaved live sessions.
local function loadSession(S,Store)
    if not loaded and not account then
        local a,m=Store.load()
        loadReason=not a and m or nil
        if S.validStored(a) and a.refresh_expires_at>os.time() then account,selected,saved,loaded=a,m,true,true
        elseif m~='private_storage_unavailable' then loaded=true end
    end
end
function M.localReadiness()
    local S=require('flipside_ai_siwc')
    loadSession(S,require('flipside_ai_siwc_store'))
    if login or busy then return false,'waiting_ai' end
    if not S.validStored(account) or (not valid() and account.refresh_expires_at<=os.time()) then return false,'waiting_authentication' end
    if not selected then return false,'waiting_model' end
    return true
end
-- Passive catalogue refresh only for an already valid session; never logs in or
-- renews credentials in the background. The scheduler owns suspension.
function M.refreshCatalogue(days,callback,control,alive,manual)
    local S=require('flipside_ai_siwc')
    loadSession(S,require('flipside_ai_siwc_store'))
    if busy or login or not valid() or not S.validStored(account) then return false,'deferred' end
    if not manual and cachedModels(true,days) then return false,'fresh' end
    local now=os.time();local original=account
    if not manual and catalogueAttemptAccount==original and catalogueAttempt and now>=catalogueAttempt and now-catalogueAttempt<3600 then return false,'backoff' end
    catalogueAttempt=now;catalogueAttemptAccount=original
    control=control or {};control.background=true;control.catalogue=true
    return require('flipside_ai_transport').start(S.modelSpec(original),function(r)
        if account~=original or not alive() then callback({ok=false,error='cancelled'});return end
        local available=r.ok and cacheModels(S,r.data,original)
        callback(available and {ok=true,models=available,fetched_at=catalogueAt} or (r.ok and {ok=false,error='invalid_catalogue'} or r))
    end,control)
end
-- Reuse the live or saved official session; retain the existing browser login unchanged.
function M.generate(prompt,fast,callback,alive,inline)
    local S=require('flipside_ai_siwc'); local T=require('flipside_ai_transport'); local Store=require('flipside_ai_siwc_store')
    loadSession(S,Store)
    if busy or login then return false,'Another ChatGPT request is running.' end
    if not S.validStored(account) or not selected then
        if inline and inline.background then return false,not S.validStored(account) and 'subscription_not_connected' or 'subscription_model_missing' end
        return false,'Connect to ChatGPT and choose a model in AI Define settings.'
    end
    local model=selected
    local function run(spec,done)
        busy=true
        local ok,e=T.start(spec,function(r) busy=false; done(r) end,inline)
        if not ok then busy=false; callback({ok=false,error=e}) end
    end
    local function generate(effective)
        if not alive() then return end
        local spec=S.testSpec(account,effective); spec.body.input[1].content=prompt
        local used=account
        run(spec,function(r)
            r.model=effective
            if inline and inline.batch_model_fallback then r.batch_faster_models=effective~=model end
            if inline and inline.manual_access_proof and not inline.background and r.ok then
                callback(r,function() return account==used and selected==model end)
            else callback(r) end
        end)
    end
    local function choose()
        if not alive() then return end
        local fallback=inline and inline.batch_model_fallback
        if not fast and not fallback then generate(model); return end
        local function use(available)
            local primary=require('flipside_ai_fast').subscriptionModel(model,fast,available)
            if fallback then
                local other=require('flipside_ai_batch_recovery').subscriptionAlternative(model,fast,available)
                if other then generate(other);return end
                if inline.batch_fallback_required then callback({ok=false,error='invalid_model'});return end
            end
            generate(primary)
        end
        local ok,cfg=pcall(function() return require('flipside_ai_config').load() end)
        local existing=cachedModels(true,ok and cfg and cfg.model_update_days or 7)
        if existing and not fallback then use(existing);return end
        local original=account
        run(S.modelSpec(original),function(r)
            if account~=original then callback({ok=false,error='cancelled'});return end
            local available=r.ok and cacheModels(S,r.data,original)
            if available then use(available);return end
            -- A stale listing is not used to authorize a different model.
            if not fallback and (r.error=='network_error' or r.error=='request_deadline' or r.error=='invalid_json' or r.status==429 or (type(r.status)=='number' and r.status>=500)) then generate(model);return end
            callback(r.ok and {ok=false,error='invalid_model'} or r)
        end)
    end
    if valid() then choose()
    elseif account.refresh_expires_at<=os.time() then return false,'Session renewal expired. Connect to ChatGPT again.'
    else
        local old=account
        run(S.refreshSpec(old),function(r)
            if account~=old then callback({ok=false,error='cancelled'}); return end
            if not r.ok then
                if S.renewalRejected(r) then
                    Store.clear(); account=nil; selected=nil; saved=false; loaded=true; models={}; registration=nil
                end
                callback(r); return
            end
            if not S.validRenewal(r.account,old) then callback({ok=false,error='invalid_token_response'}); return end
            account=r.account; saved=Store.save(account,selected)==true
            choose()
        end)
    end
    return true
end
function M.open(owner,newMenu,newInfo,onConfigChange)
    local UI=require('ui/uimanager'); local S=require('flipside_ai_siwc'); local T=require('flipside_ai_transport')
    local ButtonDialog=require('flipside_ai_batch_typography').class(require('ui/widget/buttondialog')); local Confirm=require('flipside_ai_batch_typography').class(require('ui/widget/confirmbox'))
    local Store=require('flipside_ai_siwc_store')
    local F=require('flipside_ai_fast')
    local C=require('flipside_ai_config')
    local function fastEnabled() local ok,c=pcall(C.load); return ok and c and c.faster_models==true or false end
    loadSession(S,Store)
    local root
    local refreshing=false
    local function accessChanged()
        local ok,C=pcall(require,'flipside_ai_config')
        if ok and C.notifyAutoAccessChanged then pcall(C.notifyAutoAccessChanged,'siwc') end
    end
    local function persist()
        saved=S.validStored(account) and Store.save(account,selected)==true or false
        return saved
    end
    local function visible() return UI:isWidgetShown(owner) and root and UI:isWidgetShown(root) end
    -- One native notice/confirmation per subscription menu. Close only our
    -- own previous notice, never a foreign popup or the retained parent.
    local notice
    local function clearNotice()
        local old=notice;notice=nil
        if old and UI:isWidgetShown(old) then UI:close(old) end
    end
    local function showNotice(w)
        clearNotice()
        if not visible() then return end
        notice=w;w._fs_explicit_owner=root;UI:show(w)
    end
    local function info(text) if visible() then showNotice(newInfo({text=text})) end end
    local function menu(title,items,fn)
        local w
        w=newMenu({title=title,item_table=items,covers_fullscreen=true,is_borderless=true,is_popout=false,circular_swipe_pager=true,onMenuSelect=function(_,item) if item then fn(w,item) end; return true end})
        UI:show(w); return w
    end
    local function rows()
        return {{text='Account',mandatory=valid() and (saved and 'Connected (saved)' or 'Connected (session)') or (S.validStored(account) and account.refresh_expires_at>os.time() and 'Renewal needed' or 'Not connected'),action='status'},
            {text='Continue with ChatGPT',action='connect'},
            {text='Kindle QR sign-in (Codex method)',action='kindle_device'},
            {text='Check login network',action='probe'},
            {text='Model',mandatory=selected or 'Not set',action='model'},
            {text='Refresh models',mandatory=refreshing and 'Refreshing' or (cachedModels(false) and 'Cached' or nil),action='refresh_models'},
            {text='Faster Models for Quick Actions',mandatory=fastEnabled() and 'On' or 'Off',action='fast'},
            {text='Test connection',action='test'},
            {text='Disconnect',action='disconnect'},
            {text='Back',action='back'}}
    end
    local function refresh() if visible() then root.item_table=rows(); root:updateItems(root.page) end end
    local function request(spec,callback,always)
        if busy then info('Another ChatGPT request is running.'); return end
        busy=true
        local accepted,e=T.start(spec,function(r) busy=false; if always or visible() then callback(r) end end)
        if not accepted then busy=false; info(err({error=e})) end
    end
    local function ensureAccount(callback)
        if busy or login then info('An authorization or request is already running.'); return end
        if valid() then callback(account); return end
        if not S.validStored(account) or account.refresh_expires_at<=os.time() then info('Connect your ChatGPT account first.'); return end
        local original=account
        request(S.refreshSpec(original),function(r)
            if account~=original then return end
            if not r.ok then
                if S.renewalRejected(r) then
                    local cleared=Store.clear(); account=nil; saved=false; selected=nil; loaded=true; models={}; registration=nil; refresh()
                    if not cleared then info('Session rejected and local storage could not be cleared. Revoke app access in ChatGPT settings.'); return end
                end
                info('ChatGPT session renewal failed.\n'..err(r)); return
            end
            if not S.validRenewal(r.account,original) then info(err({error='invalid_token_response'})); return end
            account=r.account; persist(); refresh()
            if not saved then
                info('Session renewed in memory, but private storage is unavailable. Check Account before restarting.')
            end
            if visible() then callback(account) end
        end,true)
    end
    local function list(force)
        local function showList(available)
            local listrows={};local found=false
            for _,m in ipairs(available) do listrows[#listrows+1]={text=m.text,id=m.id,mandatory=m.id==selected and 'Selected' or nil};if m.id==selected then found=true end end
            if selected and not found then table.insert(listrows,1,{text=selected,id=selected,mandatory='Selected / not listed'}) end
            listrows[#listrows+1]={text='Back'}
            menu('ChatGPT model',listrows,function(w,item) if item.id then local changed=selected~=item.id; selected=item.id; persist(); refresh(); if changed then accessChanged() end end; UI:close(w) end)
        end
        if not force then
            local previous=cachedModels(false)
            if previous then showList(previous);return end
        end
        if refreshing then info('Model refresh already running.');return end
        ensureAccount(function(original)
            refreshing=true;refresh()
            local accepted,e=require('flipside_ai_model_discovery').refresh(true,function(r)
                refreshing=false;refresh()
                if account~=original or not visible() then return end
                if r.ok then
                    local available=cachedModels(false)
                    if available then
                        if force then info('Models updated successfully. '..#available..' models listed.\nOpen Model to view the catalogue.')
                        else showList(available) end
                        return
                    end
                end
                local previous=cachedModels(false)
                info('Model refresh failed. '..(previous and 'Last valid catalogue retained.\n' or '')..err(r.ok and {error='invalid_catalogue'} or r))
            end,'siwc')
            if not accepted then refreshing=false;refresh();info('Model refresh unavailable. ('..tostring(e)..'). Check connection and try again.') end
        end)
    end
    local function beginConnect(peer)
        if login or busy then info('An authorization or request is already running.'); return end
        local D=require('device')
        if (type(D.canOpenLink)~='function' or not D:canOpenLink() or type(D.openLink)~='function') then info('This device has no browser. Official Kindle QR sign-in is pending provider support.'); return end
        local crypto=require('flipside_ai_siwc_crypto')
        local ready,host=pcall(function() assert(#crypto.sha256('FlipSide')==32); return S.hostID(crypto) end)
        if not ready then info('Secure cryptography or local host ID storage is unavailable. No credentials were requested.'); return end
        local socket=require('socket')
        local server=socket.bind('127.0.0.1',0)
        if not server then info('Could not start the local authorization listener.'); return end
        server:settimeout(0)
        local _,port=server:getsockname(); port=tonumber(port)
        local prepared,p,url=pcall(S.prepare,crypto,host,port,account or registration)
        if not prepared then closeSocket(server); info('Could not prepare secure authorization.'); return end
        local attempt={server=server,deadline=os.time()+180,partial=''}; login=attempt
        local dialog,poll
        local function stop()
            if login~=attempt then return end
            login=nil; if poll then UI:unschedule(poll) end
            closeSocket(attempt.conn); closeSocket(server)
            if dialog and UI:isWidgetShown(dialog) then UI:close(dialog) end
        end
        local function finish(spec)
            stop()
            if not visible() then return end
            -- Preserve the issued client ID for a fresh grant retry in this session.
            -- It is not proof of identity or a usable token.
            registration={client_id=spec.client_id,subject=spec.subject}
            spec.auth_peer=peer
            request(spec,function(r)
                if not r.ok then info(err(r)); return end
                account=r.account; loadReason=nil; registration={client_id=account.client_id,subject=account.subject}; selected=nil; models={}
                persist(); refresh(); accessChanged()
                if saved then info('ChatGPT connected. Session saved locally on this device. Choose a model, then Test connection.')
                else info('ChatGPT connected for this session. Choose a model, then Test connection. Local storage or renewal permission is unavailable; check Account before restarting.') end
            end,true)
        end
        poll=function()
            if login~=attempt then return end
            if not visible() or not UI:isWidgetShown(dialog) then stop(); return end
            if os.time()>=attempt.deadline then stop(); info('Sign-in expired. Start again.'); return end
            if not attempt.conn then
                attempt.conn=server:accept()
                if attempt.conn then attempt.conn:settimeout(0); attempt.partial=''; attempt.conn_deadline=os.time()+5 end
            end
            local c=attempt.conn
            if c then
                -- Read bounded chunks rather than receive('*l') (unbounded line).
                local data,e,partial=c:receive(512)
                attempt.partial=attempt.partial..(data or partial or '')
                local line=attempt.partial:match('^(.-)\r?\n')
                if #attempt.partial>16384 or os.time()>=attempt.conn_deadline or (e and e~='timeout' and not line) then closeSocket(c); attempt.conn=nil
                elseif line then
                    local target=line:match('^GET ([^ ]+) HTTP/1%.[01]$')
                    local spec,reason=S.callback(p,target)
                    response(c,spec~=nil); closeSocket(c); attempt.conn=nil
                    if spec then finish(spec); return end
                    if reason=='consent_denied' then stop(); info('Authorization declined.'); return end
                    -- Ignore unexpected local requests; only the matching state can finish.
                end
            end
            UI:scheduleIn(0.2,poll)
        end
            dialog=ButtonDialog:new{title='Authorize in the browser, then return to KOReader.\nThe login is valid for 3 minutes. No API key is needed.',buttons={{{text='Cancel',callback=stop}}}}
            clearNotice(); dialog._fs_explicit_owner=root; UI:show(dialog); UI:scheduleIn(0.1,poll)
            local opened,result=pcall(D.openLink,D,url)
            if not opened or result==false then stop(); info('Could not open the browser.'); end
    end
    local function probe(callback)
        if login or busy then info('An authorization or request is already running.'); return end
        request(S.probeSpec(),function(r)
            if not r.ok then info('OpenAI login network check failed.\n'..err(r)); return end
            if type(r.data)~='table' or type(r.data.keys)~='table' or #r.data.keys==0 then info('OpenAI signing keys were not returned. Login was not started.'); return end
            if callback then callback(r.auth_peer) else info('OpenAI login network check successful. HTTPS and signing keys are reachable. This does not yet authorize your account.') end
        end)
    end
    local function connect()
        if login or busy then info('An authorization or request is already running.'); return end
        local D=require('device')
        if (type(D.canOpenLink)~='function' or not D:canOpenLink() or type(D.openLink)~='function') then info('This device has no browser. Official Kindle QR sign-in is pending provider support.'); return end
        -- Probe before creating an OAuth attempt. No code/token or key is sent.
        probe(function(peer) if visible() then beginConnect(peer) end end)
    end
    root=menu('ChatGPT Subscription',rows(),function(w,item)
        if item.action=='connect' then
            showNotice(Confirm:new{text='Open OpenAI sign-in in this device’s browser? Eligible plan usage requires your consent and uses your plan allowance. Credentials are saved privately when available. If private storage is unavailable, Continue also permits saving the session in KOReader local settings (accessible through USB/file access). They are never synced by FlipSide.',ok_text='Continue',ok_callback=function() if visible() then if Store.allowSettingsFallback then Store.allowSettingsFallback() end; connect() end end})
        elseif item.action=='kindle_device' then
            if login or busy then info('Wait for or cancel the active request.'); return end
            require('flipside_ai_device_menu').open(w,newMenu,newInfo)
        elseif item.action=='fast' then
            local cfg=C.load(); if not cfg then info('Could not load AI settings.'); return end
            C.update(cfg,'faster_models',not cfg.faster_models)
            if not C.save(cfg) then info('Could not save AI settings.'); return end
            if onConfigChange then onConfigChange() end
            refresh()
        elseif item.action=='probe' then probe()
        elseif item.action=='status' then
            if S.validStored(account) and not saved and account.refresh_expires_at>os.time() then
                if persist() then refresh() end
            end
            info(valid() and (saved and ((Store.storageLocation and Store.storageLocation()=='settings') and 'Connected. Credentials saved in KOReader local settings (accessible through USB/file access), never synced by FlipSide.' or 'Connected. Credentials are saved in private local storage and never synced.') or 'Connected for this session only. Private storage unavailable. No credentials are synced.') or (S.validStored(account) and 'Session needs renewal. Select Model or Test connection.' or (loadReason=='private_storage_unavailable' and 'Not connected. Local storage could not be read. Reconnect to save a new session.' or loadReason=='invalid_saved_session' and 'Not connected. Saved session is invalid. Reconnect to replace it.' or 'Not connected. Sign in to continue.')))
        elseif item.action=='model' then list()
        elseif item.action=='refresh_models' then list(true)
        elseif item.action=='test' then
            if not account then info('Connect your ChatGPT account first.'); return end
            if not selected then info('Choose an available model first.'); return end
            local original,model=account,selected
            local fast=fastEnabled()
            showNotice(Confirm:new{text='Send a synthetic definition request using your ChatGPT plan? No flashcard or book content is sent.'..(fast and '\nFast mode: a listed Luna model may be used instead of the selected model.' or ''),ok_text='Test',ok_callback=function()
                if not visible() or account~=original or selected~=model then return end
                ensureAccount(function(current)
                    if selected~=model then return end
                    local function generate(effective)
                        if account~=current or selected~=model or not visible() then return end
                        request(S.testSpec(current,effective),function(r) if account~=current then return end; if r.ok then info('AI Define — Connection successful\nModel: '..effective..'\n\n'..r.text) else info('Model: '..effective..'\n'..err(r)) end end)
                    end
                    if fast then
                        request(S.modelSpec(current),function(r)
                            if not r.ok then info('Could not verify fast model availability.\n'..err(r)); return end
                            local available=cacheModels(S,r.data,current)
                            if not available then info('No eligible models returned.');return end
                            generate(F.subscriptionModel(model,true,available))
                        end)
                    else generate(model) end
                end)
            end})
        elseif item.action=='disconnect' then
            if busy or login then info('Cancel the active request first.'); return end
            -- Clear local credentials and model. Remote revocation remains manual.
            local cleared=Store.clear()
            loadReason=nil; account=nil; registration=nil; saved=false; loaded=true; models={}; selected=nil; refresh()
            info(cleared and 'Local session disconnected. You can revoke app access in ChatGPT settings.' or 'Disconnected in memory. Private storage could not be checked or cleared. Revoke app access in ChatGPT settings.')
        elseif item.action=='back' then if not busy and not login then UI:close(w) end end
    end)
end
return M
