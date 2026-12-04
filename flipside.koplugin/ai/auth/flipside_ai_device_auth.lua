-- Experimental, independent Codex device-code adapter for local personal use.
-- Protocol reference: KOAssistant 0.25.0 (GPL-3.0),
-- koassistant/api/openai_codex_oauth.lua and openai_codex.lua.
-- This is NOT Sign in with ChatGPT (SIWC) and is not an officially supported
-- standalone OAuth integration. Never share credentials with the SIWC store.
local M={}
local S=require('flipside_ai_siwc')
M.VERIFICATION_URL='https://auth.openai.com/codex/device'
local AUTH='https://auth.openai.com'
-- Public OAuth client identifier used by Codex, not a secret or user credential.
local CLIENT='app_EMoamEEZ73f0CkXaXp7hrann'
local TOKEN=AUTH..'/oauth/token'
local RESPONSES='https://chatgpt.com/backend-api/codex/responses'
local REDIRECT=AUTH..'/deviceauth/callback'
local CLAIM='https://api.openai.com/auth'
local function fail(e,status) return {ok=false,error=e,status=status} end
local function token(v,max) return type(v)=='string' and #v>0 and #v<=(max or 32768) and not v:find('[%c%s]') end
local function id(v,max) return token(v,max) and v:match('^[%w_%-%.]+$')~=nil end
local function number(v) return type(v)=='number' and v==v and v>-math.huge and v<math.huge end
local function jsondecode(json,v)
    local d=json.decode; local ok,r=pcall(d,v,type(d)=='table' and d.simple or nil)
    return ok and type(r)=='table' and r or nil
end
function M.startSpec() return {url=AUTH..'/api/accounts/deviceauth/usercode',format='codex_device_json',body={client_id=CLIENT},siwc=true} end
function M.parseDevice(data,now)
    if type(data)~='table' then return nil end
    local code=data.user_code or data.usercode
    if not token(data.device_auth_id,2048) or type(code)~='string' or #code<4 or #code>32 or not code:match('^[A-Za-z0-9%-]+$') then return nil end
    local interval=tonumber(data.interval) or 5
    if not number(interval) or interval<0 or interval>900 then return nil end
    local expires=tonumber(data.expires_in) or 900
    if not number(expires) or expires<=0 then return nil end
    return {device_auth_id=data.device_auth_id,user_code=code,interval=math.max(5,math.ceil(interval)),expires_at=(now or os.time())+math.min(900,math.floor(expires))}
end
function M.pollSpec(d)
    return {url=AUTH..'/api/accounts/deviceauth/token',format='codex_device_json',body={device_auth_id=d.device_auth_id,user_code=d.user_code},siwc=true}
end
function M.classify(r)
    if type(r)~='table' then return fail('invalid_device_response') end
    if not r.ok then
        if r.status==403 or r.status==404 then return {ok=false,pending=true} end
        if r.status==429 then return {ok=false,pending=true,slow_down=true} end
        return fail(r.error or 'device_poll_failed',r.status)
    end
    local d=r.data
    if type(d)~='table' or not token(d.authorization_code,8192) or not token(d.code_verifier,256) then return fail('invalid_device_response') end
    return {ok=true,authorization_code=d.authorization_code,code_verifier=d.code_verifier}
end
function M.exchangeSpec(r)
    return {url=TOKEN,format='codex_device_form',form=S.form{grant_type='authorization_code',client_id=CLIENT,code=r.authorization_code,redirect_uri=REDIRECT,code_verifier=r.code_verifier},siwc=true}
end
function M.renewalRejected(r)
    return type(r)=='table' and r.ok==false and r.oauth_error=='invalid_grant' and (r.status==400 or r.status==401)
end
function M.refreshSpec(a)
    return {url=TOKEN,format='codex_device_form',form=S.form{grant_type='refresh_token',client_id=CLIENT,refresh_token=a.refresh_token},siwc=true}
end
-- The access token comes from the fixed HTTPS token endpoint. The decoded
-- claim is used only as the required routing identifier, NOT as verified OIDC
-- identity or proof of authorization. The backend must validate the token.
function M.normalize(d,prior,json,now)
    now=now or os.time(); json=json or require('json')
    if type(d)~='table' or not token(d.access_token,16384) or (d.token_type~=nil and (type(d.token_type)~='string' or d.token_type:lower()~='bearer')) then return nil end
    local segment=d.access_token:match('^[^.]+%.([%w_%-]+)%.[^.]+$')
    local raw=segment and S.unb64(segment); local claims=raw and jsondecode(json,raw)
    local auth=claims and claims[CLAIM]; local account=type(auth)=='table' and auth.chatgpt_account_id
    if not id(account,256) or (prior and account~=prior.account_id) then return nil end
    local exp=claims.exp
    if not number(exp) then local ttl=tonumber(d.expires_in); if not number(ttl) then return nil end; exp=now+ttl end
    if exp<=now or exp>now+90*86400 then return nil end
    local refresh=d.refresh_token or (prior and prior.refresh_token)
    if not token(refresh,32768) then return nil end
    return {kind='codex_device',account_id=account,access_token=d.access_token,refresh_token=refresh,expires_at=exp}
end
function M.validStored(a)
    return type(a)=='table' and a.kind=='codex_device' and id(a.account_id,256) and token(a.access_token,16384) and token(a.refresh_token,32768) and number(a.expires_at) and a.expires_at>0
end
function M.testSpec(a,model)
    if not M.validStored(a) or not id(model,128) then return nil end
    return {url=RESPONSES,format='codex_device_sse',siwc=true,
        headers={authorization='Bearer '..a.access_token,['chatgpt-account-id']=a.account_id,originator='flipside'},
        body={model=model,instructions='Give one short English dictionary definition. Return only the definition.',input={{role='user',content={{type='input_text',text='Define the English adjective dusty in one short sentence.'}}}},store=false,stream=true}}
end
function M.models()
    -- Curated candidates from KOAssistant; not proof of entitlement.
    return {'gpt-5.6-terra','gpt-6-luna','gpt-5.6-luna','gpt-6.1-sol','gpt-6-astra','gpt-6-sol'}
end
-- Read-only catalogue, schema reference Codex rust-v0.162.1.
M.CATALOGUE_URL='https://chatgpt.com/backend-api/codex/models?client_version=0.162.1'
function M.catalogueSpec(a)
    if not M.validStored(a) or a.expires_at<=os.time()+60 then return nil end
    return {url=M.CATALOGUE_URL,method='GET',format='codex_device_catalogue',siwc=true,
        headers={authorization='Bearer '..a.access_token,['chatgpt-account-id']=a.account_id,originator='flipside'}}
end
local function validModel(v)
    return type(v)=='string' and #v<=128 and v:match('^[%w][%w%._%-]*$') and not v:lower():match('^sk%-') and not v:lower():match('^eyj')
end
function M.parseCatalogue(data)
    if type(data)~='table' or data.error or data.has_more==true or data.next_page_token or type(data.models)~='table' or #data.models==0 or #data.models>512 then return nil end
    local out,seen={},{}
    for _,m in ipairs(data.models) do
        if type(m)~='table' or not validModel(m.slug) or not ({list=true,hide=true,none=true})[m.visibility] or seen[m.slug] then return nil end
        seen[m.slug]=true
        local text=m.input_modalities==nil
        if type(m.input_modalities)=='table' then for _,v in ipairs(m.input_modalities) do if v=='text' then text=true end end end
        if m.visibility=='list' and text then out[#out+1]={id=m.slug} end
    end
    return #out>0 and out or nil
end
local CACHE='flipside_device_model_catalogue.lua'
local memo,identity
local function scope(a)
    if not M.validStored(a) then return nil end
    local ok,h=pcall(function() return require('flipside_ai_siwc_crypto').sha256('FlipSide device catalogue v1\0'..a.account_id..'\0'..a.refresh_token) end)
    if ok and type(h)=='string' and #h==32 then return (h:gsub('.',function(c)return string.format('%02x',c:byte())end)) end
end
local function clean(v,a)
    if type(v)~='table' or v.version~=1 or type(v.models)~='table' or #v.models==0 or #v.models>512 or not number(v.fetched_at) or v.fetched_at<0 or v.fetched_at>os.time()+300 then return nil end
    local out={version=1,scope=v.scope,fetched_at=v.fetched_at,models={}};local seen={}
    for _,m in ipairs(v.models) do
        if type(m)~='table' or not validModel(m.id) or seen[m.id] then return nil end
        for _,secret in ipairs({a.access_token,a.refresh_token,a.account_id}) do if m.id:find(secret,1,true) then return nil end end
        seen[m.id]=true;out.models[#out.models+1]={id=m.id}
    end
    return out
end
function M.cachedCatalogue(a)
    if not M.validStored(a) then return nil end
    if identity==a then return memo end
    identity=a;memo=nil
    local key=scope(a);if not key then return nil end
    local ok,v=pcall(function() return require('flipside_ai_local_settings').read(CACHE,'catalogue') end)
    if ok and type(v)=='table' and v.scope==key then memo=clean(v,a) end
    return memo
end
function M.saveCatalogue(a,models)
    if not M.validStored(a) then return nil end
    local key=scope(a)
    local v=clean({version=1,scope=key,fetched_at=os.time(),models=models},a)
    if not v then return nil end
    memo=v;identity=a
    local ok,saved=false,false
    if key then ok,saved=pcall(function() return require('flipside_ai_local_settings').write(CACHE,'catalogue',v) end) end
    return v,ok and saved==true
end
function M.clearCatalogue()
    memo=nil;identity=nil
    pcall(function() require('flipside_ai_local_settings').write(CACHE,'catalogue',{version=1,cleared=true}) end)
end
function M.fastModel(a,selected,enabled,days)
    if not enabled then return selected end
    local c=M.cachedCatalogue(a)
    local age=c and os.time()-c.fetched_at
    if not age or age<0 or age>=(days or 7)*86400 then return selected end
    local listed=false;for _,m in ipairs(c.models) do if m.id==selected then listed=true end end
    if not listed then return selected end
    return require('flipside_ai_fast').subscriptionModel(selected,true,c.models)
end
-- Runs only in a cancellable child, not in the UI loop. Server interval is
-- respected; no auto retry of ambiguous exchange/network errors.
function M.wait(d,T,clock,sleep,json)
    clock=clock or os.time; sleep=sleep or require('socket').sleep
    if type(d)~='table' or not number(d.interval) or d.interval<5 or not number(d.expires_at) then return fail('invalid_device_response') end
    local interval=d.interval
    while clock()<d.expires_at do
        local p=M.classify(T.requestJSON(M.pollSpec(d)))
        if clock()>=d.expires_at then return fail('device_expired') end
        if p.ok then
            local r=T.requestJSON(M.exchangeSpec(p))
            if not r.ok then return fail(r.error or 'device_exchange_failed',r.status) end
            local a=M.normalize(r.data,nil,json,clock())
            if not a then return fail('invalid_token_response') end
            return {ok=true,account=a}
        end
        if not p.pending then return p end
        if p.slow_down then interval=math.min(900,interval+5) end
        local remaining=d.expires_at-clock(); if remaining<=0 then break end
        sleep(math.min(interval,remaining))
    end
    return fail('device_expired')
end
return M
