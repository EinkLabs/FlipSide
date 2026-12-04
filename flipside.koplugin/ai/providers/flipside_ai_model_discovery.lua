-- Read-only model catalogue discovery with profile-bound cache and deferred refresh.
-- Model lists are evidence of catalogue presence, not entitlement, price or protocol compatibility.
local D={}
local P=require('flipside_ai_providers')
local static=require('flipside_ai_models')
local MAX_MODELS,MAX_PAGES=4000,12
-- Only documented routes on the existing provider's own origin. No redirect or URL supplied by server.
local routes={
    openai={'https://api.openai.com/v1/models','bearer','data'},
    anthropic={'https://api.anthropic.com/v1/models','anthropic','data','after_id'},
    gemini={'https://generativelanguage.googleapis.com/v1beta/models','gemini','models','pageToken'},
    openrouter={'https://openrouter.ai/api/v1/models','bearer','data'},
    deepseek={'https://api.deepseek.com/models','bearer','data'},
    groq={'https://api.groq.com/openai/v1/models','bearer','data'},
    mistral={'https://api.mistral.ai/v1/models','bearer','data'},
    xai={'https://api.x.ai/v1/language-models','bearer','models'},
    requesty={'https://router.requesty.ai/v1/models','bearer','data'},
    together={'https://api.together.xyz/v1/models','bearer','array'},
    sambanova={'https://api.sambanova.ai/v1/models','bearer','data'},
    deepinfra={'https://api.deepinfra.com/v1/openai/models','bearer','data'},
    novita={'https://api.novita.ai/openai/v1/models','bearer','data'},
    chutes={'https://llm.chutes.ai/v1/models','bearer','data'},
    featherless={'https://api.featherless.ai/v1/models','bearer','data'},
    vercel={'https://ai-gateway.vercel.sh/v1/models','bearer','data'},
}
local pending={qwen='regional catalogue not confirmed',kimi='catalogue route not confirmed',fireworks='account-specific route and deployment filtering required',cerebras='public versus account-specific catalogue requires confirmation',minimax='catalogue route not confirmed',hyperbolic='host migration requires separate verification',nvidia='hosted catalogue versus NIM and inference entitlement require verification',nebius='host migration requires separate verification',zai='catalogue route not confirmed'}
local function validId(s) return type(s)=='string' and #s>0 and #s<=256 and s:match('^[%w][%w%._:/%-]*$')~=nil end
local function validKey(s) return type(s)=='string' and #s>0 and #s<=8192 and not s:find('[%c%s]') end
local function validCursor(s) return type(s)=='string' and #s>0 and #s<=768 and not s:find('[%c%s]') end
local function encode(s) return (s:gsub('[^%w%-%._~]',function(c) return string.format('%%%02X',c:byte()) end)) end
local function fail(e,status) return {ok=false,error=e,status=status} end
function D.support()
    local out={}
    for _,p in ipairs(P.list()) do out[#out+1]={id=p.id,supported=routes[p.id]~=nil,reason=pending[p.id]} end
    return out
end
function D.request(id,key,cursor)
    local r=routes[id];if not r then return nil,'catalogue_unsupported' end
    if not validKey(key) then return nil,'missing_api_key' end
    if cursor~=nil and (not r[4] or not validCursor(cursor)) then return nil,'invalid_catalogue_cursor' end
    local h={};if r[2]=='anthropic' then h['x-api-key']=key;h['anthropic-version']='2023-06-01'
    elseif r[2]=='gemini' then h['x-goog-api-key']=key else h.authorization='Bearer '..key end
    local url=r[1];if cursor then url=url..'?'..r[4]..'='..encode(cursor) end
    return {url=url,method='GET',headers=h,format='model_catalogue_page',catalogue_provider=id,catalogue_cursor=cursor}
end
-- Transport gate reconstructs the exact request from the approved provider and cursor.
function D.allowed(spec,headers)
    if type(spec)~='table' or type(headers)~='table' or spec.method~='GET' or spec.body~=nil or spec.form~=nil then return false end
    local r=routes[spec.catalogue_provider];if not r then return false end
    local key=r[2]=='anthropic' and headers['x-api-key'] or r[2]=='gemini' and headers['x-goog-api-key'] or type(headers.authorization)=='string' and headers.authorization:match('^Bearer (.+)$')
    local expected=D.request(spec.catalogue_provider,key,spec.catalogue_cursor)
    if not expected or expected.url~=spec.url then return false end
    for _,k in ipairs({'authorization','x-api-key','x-goog-api-key','anthropic-version'}) do if headers[k]~=expected.headers[k] then return false end end
    return true
end
local function has(list,value) if type(list)=='table' then for _,v in ipairs(list) do if v==value then return true end end end;return false end
local function blockedName(id)
    -- Exclude obvious non-chat families; names alone never prove support.
    local name=id:lower()
    for _,v in ipairs({'embedding','embed-','rerank','moderation','whisper','transcri','text-to-speech','speech-to-text','realtime','gpt-image','dall-e','imagen','veo-','tts-','-tts','-audio','-image','diffusion'}) do if name:find(v,1,true) then return true end end
    return false
end
local function classify(provider,m,id)
    if m.active==false or m.available_on_current_plan==false or m.status=='not_deployed' or m.status=='pending_deploy' or m.lifecycle=='retired' or m.lifecycle_stage=='retired' or m.status=='retired' or m.deprecated==true then return end
    local arch=type(m.architecture)=='table' and m.architecture or {}
    local input=arch.input_modalities or m.input_modalities
    local output=arch.output_modalities or m.output_modalities
    if type(input)=='table' and not has(input,'text') then return end
    if type(output)=='table' and not has(output,'text') then return end
    local kind=type(m.type)=='string' and m.type:lower() or ''
    if kind~='' and kind~='model' and kind~='chat' and kind~='language' and kind~='llm' and kind~='text' and kind~='vision' and kind~='completion' then return end
    if blockedName(id) then return end
    if provider=='gemini' then
        if not has(m.supportedGenerationMethods,'generateContent') or not id:match('^[%w][%w%._%-]*$') then return end
        return 'text_candidate' -- generateContent alone does not establish text-only output or streaming support.
    end
    if provider=='anthropic' or provider=='xai' or kind=='chat' or (has(input,'text') and has(output,'text')) then return 'text_listed' end
    return 'text_candidate'
end
-- Return only sanitized IDs and fixed capability enums. Reject malformed or partial catalogues.
function D.parse(id,data)
    local r=routes[id];if not r or type(data)~='table' or data.error then return nil,'invalid_catalogue' end
    local rows=r[3]=='array' and (data.data or data) or data[r[3]]
    if type(rows)~='table' or #rows==0 or #rows>MAX_MODELS then return nil,'invalid_catalogue' end
    local out={};local seen={}
    for _,m in ipairs(rows) do
        if type(m)~='table' then return nil,'invalid_catalogue' end
        local mid=id=='gemini' and type(m.name)=='string' and m.name:match('^models/(.+)$') or m.id
        if validId(mid) then
            local status=classify(id,m,mid)
            if status and not seen[mid] then out[#out+1]={id=mid,capability=status};seen[mid]=true end
        end
    end
    local cursor
    if id=='gemini' then cursor=data.nextPageToken;if cursor=='' then cursor=nil end
    elseif id=='anthropic' and data.has_more==true then cursor=data.last_id or false
    elseif data.has_more==true or type(data.nextPageToken)=='string' and data.nextPageToken~='' or type(data.next_page_token)=='string' and data.next_page_token~='' or (type(data.links)=='table' and type(data.links.next)=='string' and data.links.next~='') then return nil,'unsupported_catalogue_pagination' end
    if cursor~=nil and not validCursor(cursor) then return nil,'invalid_catalogue_cursor' end
    return out,cursor
end
-- Worker-only entry point; transport is injected for offline tests. No writes from child.
function D.fetch(id,key,transport)
    local spec,err=D.request(id,key);if not spec then return fail(err) end
    transport=transport or require('flipside_ai_transport')
    local out,seen,cursors={},{},{}
    for _=1,MAX_PAGES do
        local r=transport.requestJSON(spec)
        if type(r)~='table' or not r.ok then return fail(type(r)=='table' and r.error or 'catalogue_network_error',type(r)=='table' and r.status or nil) end
        local rows,cursor=D.parse(id,r.data);if not rows then return fail(cursor) end
        for _,m in ipairs(rows) do
            if not m.id:find(key,1,true) and not seen[m.id] then out[#out+1]=m;seen[m.id]=true end
            if #out>MAX_MODELS then return fail('catalogue_too_large') end
        end
        if not cursor then
            if #out==0 then return fail('no_text_models') end
            table.sort(out,function(a,b) return a.id<b.id end)
            return {ok=true,provider=id,models=out,fetched_at=os.time(),coverage=id=='featherless' and 'subset' or 'reported'}
        end
        if cursors[cursor] then return fail('catalogue_cursor_loop') end;cursors[cursor]=true
        spec,err=D.request(id,key,cursor);if not spec then return fail(err) end
    end
    return fail('catalogue_page_limit')
end
-- Cache data is informational; absence can suppress the existing automatic fast-tier override.
-- Separate file per provider, local-only. Atomic replacement of a successful full snapshot.
local LIMIT=2*1024*1024
local function clean(id,snapshot)
    if not routes[id] or type(snapshot)~='table' or snapshot.provider~=id or snapshot.ok~=true or type(snapshot.models)~='table' or #snapshot.models==0 or #snapshot.models>MAX_MODELS or type(snapshot.fetched_at)~='number' or snapshot.fetched_at~=snapshot.fetched_at or snapshot.fetched_at<0 or snapshot.fetched_at>os.time()+300 then return end
    local out={ok=true,provider=id,fetched_at=snapshot.fetched_at,coverage=id=='featherless' and 'subset' or 'reported',models={}};local seen={}
    for _,m in ipairs(snapshot.models) do
        if type(m)~='table' or not validId(m.id) or blockedName(m.id) or seen[m.id] or (m.capability~='text_listed' and m.capability~='text_candidate') then return end
        seen[m.id]=true;out.models[#out.models+1]={id=m.id,capability=m.capability}
    end
    return out
end
local function scope(id,key)
    if not validKey(key) then return end
    local ok,hash=pcall(function() return require('flipside_ai_siwc_crypto').sha256('FlipSide catalogue v2\0'..id..'\0'..key) end)
    if ok and type(hash)=='string' and #hash==32 then return (hash:gsub('.',function(c)return string.format('%02x',c:byte())end)) end
end
local function path(id) return require('flipside_ai_local_settings').path('flipside_model_catalogue_'..id..'.json') end
function D.store(id,snapshot,key)
    local data=clean(id,snapshot);if not data then return false,'invalid_catalogue' end
    if key~=nil then
        for _,m in ipairs(data.models) do if m.id:find(key,1,true) then return false,'invalid_catalogue' end end
        data.scope=scope(id,key);if not data.scope then return false,'catalogue_scope_unavailable' end
    end
    local ok,success=pcall(function()
        local raw=require('json').encode(data);if type(raw)~='string' or #raw>LIMIT then return false end
        local dest=path(id);local tmp=dest..'.tmp'
        local f=io.open(tmp,'wb');if not f then return false end
        local wrote=f:write(raw);local closed=f:close()
        if not wrote or not closed or not os.rename(tmp,dest) then os.remove(tmp);return false end
        return true
    end)
    if not ok or not success then return false,'catalogue_write_failed' end
    return true
end
function D.cached(id,key)
    if not routes[id] then return nil,'catalogue_unsupported' end
    local ok,data=pcall(function()
        local f=io.open(path(id),'rb');if not f then return end
        local raw=f:read(LIMIT+1);f:close();if not raw or #raw>LIMIT then return end
        local decode=require('json').decode
        local decoded=decode(raw,type(decode)=='table' and decode.simple or nil)
        if type(decoded)~='table' then return end
        if key~=nil then local expected=scope(id,key);if not expected or decoded.scope~=expected then return end end
        return clean(id,decoded)
    end)
    if not ok or not data then return nil,'catalogue_unavailable' end;return data
end
-- Stage 2 scheduler owns timing, profile identity and cache commits.
function D.start(id,key,callback,control)
    local spec,err=D.request(id,key);if not spec then return false,err end
    control=control or {};control.background=true;control.catalogue=true
    return require('flipside_ai_transport').start({operation='model_catalogue',provider=id,key=key},callback,control)
end
function D.catalogue(id)
    local c=D.cached(id);if c then return c.models,'cache',c.fetched_at end
    local out={};for _,v in ipairs(static[id] or {}) do out[#out+1]={id=v,capability='static'} end
    return out,'static'
end
-- One current profile per provider; never use another account's catalogue.
-- Retain only sanitized model metadata; credential identity is process-local.
local memo={}
function D.profileSnapshot(id,key)
    if not routes[id] then return end
    if not validKey(key) then memo[id]=nil;return end
    local entry=memo[id]
    if entry and entry.key==key then return entry.snapshot end
    local snapshot=D.cached(id,key)
    memo[id]={key=key,snapshot=snapshot}
    return snapshot
end
function D.profileCatalogue(id,key)
    local c=D.profileSnapshot(id,key)
    if c then return c.models,'cache',c.fetched_at,c.coverage end
    local out={};for _,v in ipairs(static[id] or {}) do out[#out+1]={id=v,capability='static'} end
    return out,'static'
end
function D.modelStatus(id,key,model)
    local c=D.profileSnapshot(id,key);if not c then return 'Not checked' end
    for _,m in ipairs(c.models) do if m.id==model then return 'Listed' end end
    return 'Not listed' -- listing absence is not proof of retirement
end
function D.fastModel(id,key,preferred,selected)
    local c=D.profileSnapshot(id,key)
    if not c then return preferred or selected end -- legacy behavior before first refresh
    if preferred then for _,m in ipairs(c.models) do if m.id==preferred then return preferred end end end
    return selected -- no unverified price/tier guess
end
local active,sleeping,scheduled=nil,false,false
local attempts={}
local function connected()
    local ok,value=pcall(function() local n=require('ui/network/manager');return n:isConnected() end)
    return ok and value==true
end
local function blocked()
    local t=require('flipside_ai_transport');if t.isBusy() then return true end
    local batch=package.loaded.flipside_ai_batch_service
    if batch and batch.blocksAuto and batch.blocksAuto() then return true end
    local auto=package.loaded.flipside_ai_auto_worker
    if auto and auto.busy and auto.busy() then return true end
    local ok,device=pcall(require,'device')
    return sleeping or (ok and device.screen_saver_mode==true)
end
function D.refresh(manual,callback,route)
    local C=require('flipside_ai_config');local cfg=C.load()
    if not cfg then return false,'catalogue_unsupported' end
    if cfg.definition_source=='subscription' or (manual and route=='siwc') then
        if active or blocked() then return false,'busy' end
        local ok,device=pcall(require,'device')
        if not ok or type(device.isKindle)~='function' then return false,'catalogue_unsupported' end
        local kindle=device:isKindle()
        if (not manual and cfg.model_auto_update==false) or not connected() then return false,'deferred' end
        local M=kindle and route~='siwc' and require('flipside_ai_device_menu') or require('flipside_ai_siwc_menu')
        local job={control={}};active=job
        local called,accepted,e=pcall(M.refreshCatalogue,cfg.model_update_days or 7,function(r)
            if active==job then active=nil end
            if callback then callback(r) end
        end,job.control,function()
            local current=C.load();return active==job and not job.cancelled and not sleeping and current and (manual or (current.definition_source=='subscription' and current.model_auto_update~=false))
        end,manual)
        if (not called or not accepted) and active==job then active=nil end
        return called and accepted or false,called and e or 'subprocess_unavailable'
    end
    local p=C.profile(cfg);if not routes[p.provider] then return false,'catalogue_unsupported' end
    if not validKey(p.key) then return false,'missing_api_key' end
    if active or blocked() then return false,'busy' end
    if not manual then
        if cfg.model_auto_update==false or not connected() then return false,'deferred' end
        local snap=D.profileSnapshot(p.provider,p.key);local interval=(cfg.model_update_days or 7)*86400
        if snap and os.time()-snap.fetched_at<interval then return false,'fresh' end
        local prior=attempts[p.provider];if prior and prior.key==p.key and os.time()-prior.time<3600 then return false,'backoff' end
    end
    local job={provider=p.provider,key=p.key,control={},manual=manual};active=job
    attempts[p.provider]={key=p.key,time=os.time()}
    local function done(r)
        if active~=job then return end;active=nil
        local fresh=C.load();local profile=fresh and C.profile(fresh)
        if job.cancelled or sleeping or not fresh or (not job.manual and fresh.model_auto_update==false) or fresh.definition_source=='subscription' or profile.provider~=job.provider or profile.key~=job.key then
            if callback then callback({ok=false,error='cancelled'}) end;return
        end
        if type(r)=='table' and r.ok then
            local snapshot=clean(job.provider,r)
            if snapshot then
                local persisted=D.store(job.provider,snapshot,job.key)
                memo[job.provider]={key=job.key,snapshot=snapshot}
                r={ok=true,models=snapshot.models,fetched_at=snapshot.fetched_at,persisted=persisted==true}
            else r=fail('invalid_catalogue') end
        end
        if callback then callback(type(r)=='table' and r or fail('catalogue_network_error')) end
    end
    local ok,accepted,e=pcall(D.start,job.provider,job.key,done,job.control)
    if not ok or not accepted then if active==job then active=nil end;return false,ok and e or 'subprocess_unavailable' end
    return true
end
-- UI-process scheduling, low frequency; no Wi-Fi activation or repaint.
local tick
local function arm(delay)
    if sleeping or scheduled then return end
    local ok,UI=pcall(require,'ui/uimanager');if not ok or type(UI.scheduleIn)~='function' then return end
    scheduled=true;UI:scheduleIn(delay,tick)
end
tick=function()
    scheduled=false;if sleeping then return end
    pcall(D.refresh,false)
    arm(900)
end
function D.kick() arm(15) end
function D.suspend()
    sleeping=true
    if scheduled then local ok,UI=pcall(require,'ui/uimanager');if ok and UI.unschedule then UI:unschedule(tick) end;scheduled=false end
    if active then active.cancelled=true;if active.control.cancel then pcall(active.control.cancel) end end
end
function D.resume() sleeping=false;D.kick() end
function D.networkConnected() D.kick() end
return D
