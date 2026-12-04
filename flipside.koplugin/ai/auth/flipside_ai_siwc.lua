-- Official dynamic registration for open-source clients; independent of KOAssistant.
-- Single local account; refresh uses the official OAuth grant.
local M={}
local RESOURCE='https://api.openai.com/v1'
local AUTH='https://auth.openai.com/api/accounts/authorize'
local TOKEN='https://auth.openai.com/api/accounts/oauth/token'
local JWKS='https://auth.openai.com/.well-known/jwks.json'
local SCOPES='openid profile email offline_access resource.invoke chatgpt.tokens.use.direct'
local alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
local function failure(e,status) return {ok=false,error=e,status=status} end
local function finite(n) return type(n)=='number' and n==n and n>-math.huge and n<math.huge end
function M.b64(s)
    local out,acc,bits={},0,0
    for i=1,#s do
        acc=acc*256+s:byte(i); bits=bits+8
        while bits>=6 do bits=bits-6; local d=math.floor(acc/2^bits); out[#out+1]=alphabet:sub(d+1,d+1); acc=acc%2^bits end
    end
    if bits>0 then local d=acc*2^(6-bits); out[#out+1]=alphabet:sub(d+1,d+1) end
    return table.concat(out)
end
function M.unb64(s)
    if type(s)~='string' or #s%4==1 or s:find('[^%w_%-]') then return nil end
    local out,acc,bits={},0,0
    for i=1,#s do
        local d=alphabet:find(s:sub(i,i),1,true); if not d then return nil end
        acc=acc*64+d-1; bits=bits+6
        if bits>=8 then bits=bits-8; out[#out+1]=string.char(math.floor(acc/2^bits)); acc=acc%2^bits end
    end
    if acc~=0 then return nil end
    return table.concat(out)
end
local function enc(s) return (s:gsub('([^%w%._~%-])',function(c) return ('%%%02X'):format(c:byte()) end)) end
function M.form(t)
    local keys,out={},{}; for k in pairs(t) do keys[#keys+1]=k end; table.sort(keys)
    for _,k in ipairs(keys) do out[#out+1]=enc(k)..'='..enc(t[k]) end
    return table.concat(out,'&')
end
local function decode(s)
    s=s:gsub('+',' ')
    if s:gsub('%%[%da-fA-F][%da-fA-F]',''):find('%%') then return nil end
    s=s:gsub('%%(%x%x)',function(v) return string.char(tonumber(v,16)) end)
    if s:find('[%c]') then return nil end; return s
end
local function token(s,limit) return type(s)=='string' and #s>0 and #s<=(limit or 16384) and not s:find('[%c%s]') end
local function client(s) return type(s)=='string' and #s<=256 and s:match('^oaiapp_[%w_%-]+$') end
local function uuid(s) return type(s)=='string' and s:match('^urn:uuid:%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89ab]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') end
function M.hostID(crypto)
    local path=require('datastorage'):getSettingsDir()..'/flipside_siwc_host.txt'
    local f=io.open(path,'rb')
    if f then local v=f:read(100); f:close(); assert(uuid(v),'host_id_invalid'); return v end
    local s=crypto.random(16); local b={s:byte(1,16)}; b[7]=64+b[7]%16; b[9]=128+b[9]%64
    local h={}; for i,v in ipairs(b) do h[i]=('%02x'):format(v) end
    local v='urn:uuid:'..table.concat(h,'',1,4)..'-'..table.concat(h,'',5,6)..'-'..table.concat(h,'',7,8)..'-'..table.concat(h,'',9,10)..'-'..table.concat(h,'',11,16)
    f=assert(io.open(path..'.tmp','wb')); local w=f:write(v); local c=f:close(); assert(w and c and os.rename(path..'.tmp',path)); return v
end
function M.prepare(crypto,host,port,prior)
    assert(uuid(host) and type(port)=='number' and port>=1 and port<=65535 and port%1==0)
    local p={state=M.b64(crypto.random(32)),nonce=M.b64(crypto.random(32)),verifier=M.b64(crypto.random(48)),redirect='http://127.0.0.1:'..port..'/auth/callback'}
    local args={client_id='dynamic_agent_client',agent_name_hint='FlipSide',ext_agent_host_id=host,response_type='code',redirect_uri=p.redirect,scope=SCOPES,resource=RESOURCE,state=p.state,nonce=p.nonce,code_challenge_method='S256',code_challenge=M.b64(crypto.sha256(p.verifier))}
    if prior and client(prior.client_id) then args.client_id=prior.client_id; args.agent_name_hint=nil; p.client_id=prior.client_id; p.subject=prior.subject end
    return p,AUTH..'?'..M.form(args)
end
function M.callback(p,target)
    if type(target)~='string' or #target>16384 then return nil,'bad_callback' end
    local query=target:match('^/auth/callback%?(.+)$'); if not query then return nil,'bad_callback' end
    local vals={}
    for part in query:gmatch('[^&]+') do
        local k,v=part:match('^([^=]+)=(.*)$'); if not k then return nil,'bad_callback' end
        k,v=decode(k),decode(v); if not k or not v or vals[k]~=nil then return nil,'bad_callback' end; vals[k]=v
    end
    if vals.state~=p.state then return nil,'state_mismatch' end
    if vals.error then return nil,'consent_denied' end
    local id=vals.client_id or p.client_id
    if not client(id) or (p.client_id and id~=p.client_id) or not token(vals.code,8192) then return nil,'bad_callback' end
    return {operation='siwc_exchange',code=vals.code,client_id=id,verifier=p.verifier,redirect=p.redirect,nonce=p.nonce,subject=p.subject}
end
-- The remote-browser handoff accepts only the exact loopback URI from this
-- authorization attempt. Never accept tokens, arbitrary URLs or foreign ports.
function M.remoteCallback(p, value)
    if type(value)~='string' or #value>16384 or type(p)~='table' or type(p.redirect)~='string' then return nil,'bad_callback' end
    value=value:match('^%s*(.-)%s*$')
    if value:sub(1,#p.redirect+1)~=p.redirect..'?' or value:find('[%c#]') then return nil,'bad_callback' end
    return M.callback(p,value:sub(#p.redirect-#'/auth/callback'+1))
end
local transportErrors={ca_bundle_unavailable=true,tls_verification_failed=true,network_error=true,invalid_http_status=true,invalid_json=true,transport_unavailable=true,invalid_request=true,invalid_request_body=true,response_too_large=true,http_error=true}
local oauthErrors={invalid_grant=true,invalid_client=true,invalid_request=true,unauthorized_client=true,unsupported_grant_type=true,invalid_scope=true,invalid_target=true,access_denied=true,temporarily_unavailable=true,server_error=true}
local networkStages={connect=true,tls=true,send=true,receive=true}
local networkKinds={timeout=true,dns=true,refused=true,unreachable=true,closed=true,family=true,unknown=true}
local networkFamilies={ipv4=true,ipv6=true}
function M.networkDetails(r)
    return networkStages[r.network_stage] and r.network_stage or nil,
        networkKinds[r.network_kind] and r.network_kind or nil,
        networkFamilies[r.network_family] and r.network_family or nil
end
function M.networkAttempts(r)
    local out={}
    for _,a in ipairs(type(r.network_attempts)=='table' and r.network_attempts or {}) do
        if #out>=3 then break end
        if type(a)=='table' and networkFamilies[a.family] and networkKinds[a.kind] and (a.route=='dns' or a.route=='preflight') then
            out[#out+1]={family=a.family,kind=a.kind,route=a.route}
        end
    end
    return out
end
function M.probeSpec() return {url=JWKS,method='GET',siwc=true,siwc_probe=true} end
function M.exchangeFailure(r,stage)
    -- Preserve only fixed error enums and HTTP status. Never propagate remote
    -- error text, URL, form fields, response body or OAuth credentials.
    local ns,nk,nf=M.networkDetails(r)
    return {ok=false,network_stage=ns,network_kind=nk,network_family=nf,network_attempts=M.networkAttempts(r),error=stage=='jwks' and 'jwks_unavailable' or 'token_exchange_failed',
        status=type(r.status)=='number' and r.status>=100 and r.status<=599 and r.status or nil,
        cause=transportErrors[r.error] and r.error or 'unknown',
        oauth_error=oauthErrors[r.oauth_error] and r.oauth_error or nil}
end
local function jsonDecode(json,s) local d=json.decode; local ok,v=pcall(d,s,type(d)=='table' and d.simple or nil); if ok and type(v)=='table' then return v end end
function M.identity(json,crypto,jwt,jwks,spec,now)
    if not token(jwt,32768) or type(jwks)~='table' or type(jwks.keys)~='table' then return nil end
    local a,b,c=jwt:match('^([%w_%-]+)%.([%w_%-]+)%.([%w_%-]+)$'); if not a then return nil end
    local ah,bh,sig=M.unb64(a),M.unb64(b),M.unb64(c); if not ah or not bh or not sig then return nil end
    local header,claims=jsonDecode(json,ah),jsonDecode(json,bh)
    if not header or header.alg~='RS256' or not token(header.kid,256) or not claims then return nil end
    local key
    for _,k in ipairs(jwks.keys) do
        if type(k)=='table' and k.kid==header.kid and k.kty=='RSA' and (k.alg==nil or k.alg=='RS256') and (k.use==nil or k.use=='sig') then if key then return nil end; key=k end
    end
    if not key then return nil end
    local n,e=M.unb64(key.n),M.unb64(key.e); if not n or not e or not crypto.verifyRS256(n,e,a..'.'..b,sig) then return nil end
    local aud=claims.aud
    if type(aud)=='table' then
        local found=false; for _,v in ipairs(aud) do if v==spec.client_id then found=true end end
        if not found or (#aud>1 and claims.azp~=spec.client_id) then return nil end
    elseif aud~=spec.client_id then return nil end
    if claims.azp and claims.azp~=spec.client_id then return nil end
    if claims.iss~='https://auth.openai.com' or claims.nonce~=spec.nonce or type(claims.exp)~='number' or claims.exp<=now or not token(claims.sub,512) or (claims.nbf and (type(claims.nbf)~='number' or claims.nbf>now)) or (spec.subject and spec.subject~=claims.sub) then return nil end
    return {subject=claims.sub}
end
local function hasScope(scope,name)
    if type(scope)~='string' then return false end
    for v in scope:gmatch('%S+') do if v==name then return true end end; return false
end
function M.exchange(spec,T,crypto,json,now)
    crypto=crypto or require('flipside_ai_siwc_crypto'); json=json or require('json')
    local received_at=now or os.time()
    if not client(spec.client_id) or not token(spec.code,8192) or not token(spec.verifier,128) or not token(spec.nonce,128) or type(spec.redirect)~='string' or not spec.redirect:match('^http://127%.0%.0%.1:%d+/auth/callback$') then return failure('bad_callback') end
    local r=T.requestJSON{url=TOKEN,format='siwc_form',auth_peer=spec.auth_peer,form=M.form{grant_type='authorization_code',client_id=spec.client_id,code=spec.code,code_verifier=spec.verifier,redirect_uri=spec.redirect,resource=RESOURCE}}
    if not r.ok then return M.exchangeFailure(r,'exchange') end
    local d=r.data
    if type(d)~='table' or not token(d.id_token,32768) or not token(d.access_token) or type(d.token_type)~='string' or d.token_type:lower()~='bearer' or not finite(d.expires_in) or d.expires_in<=0 or d.expires_in>86400*30 then return failure('invalid_token_response') end
    local keys=T.requestJSON{url=JWKS,method='GET',auth_peer=r.auth_peer or spec.auth_peer}; if not keys.ok then return M.exchangeFailure(keys,'jwks') end
    local ok,identity=pcall(M.identity,json,crypto,d.id_token,keys.data,spec,now or os.time())
    if not ok or not identity then return failure('identity_validation_failed') end
    if not hasScope(d.scope,'chatgpt.tokens.use.direct') or not hasScope(d.scope,'resource.invoke') then return failure('plan_permission_missing') end
    local account={client_id=spec.client_id,subject=identity.subject,access_token=d.access_token,expires_at=received_at+d.expires_in}
    if hasScope(d.scope,'offline_access') and token(d.refresh_token,32768) then
        account.refresh_token=d.refresh_token; account.scope=d.scope; account.refresh_expires_at=received_at+30*86400
    end
    return {ok=true,account=account}
end
function M.validStored(a)
    return type(a)=='table' and client(a.client_id) and token(a.subject,512) and token(a.access_token) and token(a.refresh_token,32768)
        and finite(a.expires_at) and a.expires_at>0 and finite(a.refresh_expires_at) and a.refresh_expires_at>0
        and hasScope(a.scope,'offline_access') and hasScope(a.scope,'resource.invoke') and hasScope(a.scope,'chatgpt.tokens.use.direct')
end
-- Only a definitive rejection revokes local access. A malformed success or
-- temporary transport failure does not prove that the saved session is invalid.
function M.renewalRejected(r)
    return type(r)=='table' and r.ok==false and ((r.oauth_error=='invalid_grant' and (r.status==400 or r.status==401))
        or r.error=='plan_permission_missing')
end
function M.validRenewal(a,prior)
    return M.validStored(a) and M.validStored(prior) and a.client_id==prior.client_id and a.subject==prior.subject
end
function M.refreshSpec(a)
    return {operation='siwc_refresh',account=a,siwc=true}
end
function M.refresh(spec,T,now)
    local a=spec.account; now=now or os.time()
    if not M.validStored(a) or a.refresh_expires_at<=now then return failure('refresh_expired') end
    local r=T.requestJSON{url=TOKEN,format='siwc_form',form=M.form{grant_type='refresh_token',client_id=a.client_id,refresh_token=a.refresh_token,resource=RESOURCE}}
    if not r.ok then local e=M.exchangeFailure(r,'exchange'); e.error='refresh_failed'; return e end
    local d=r.data
    if type(d)~='table' or not token(d.access_token) or not token(d.refresh_token,32768) or not finite(d.expires_in) or d.expires_in<=0 or d.expires_in>86400*30 or type(d.token_type)~='string' or d.token_type:lower()~='bearer' then return failure('invalid_token_response') end
    if d.scope~=nil and type(d.scope)~='string' then return failure('invalid_token_response') end
    local scope=d.scope or a.scope
    if not hasScope(scope,'offline_access') or not hasScope(scope,'resource.invoke') or not hasScope(scope,'chatgpt.tokens.use.direct') then return failure('plan_permission_missing') end
    return {ok=true,account={client_id=a.client_id,subject=a.subject,access_token=d.access_token,refresh_token=d.refresh_token,scope=scope,expires_at=now+d.expires_in,refresh_expires_at=now+30*86400}}
end
function M.listModels(data)
    local out,seen={},{}
    for _,m in ipairs(type(data)=='table' and type(data.models)=='table' and data.models or {}) do
        if type(m)=='table' and m.visibility=='list' and type(m.slug)=='string' and #m.slug<=128 and m.slug:match('^[%w][%w%._%-]*$') and not seen[m.slug] then
            local title=type(m.display_name)=='string' and #m.display_name<=128 and not m.display_name:find('[%c]') and m.display_name or m.slug
            out[#out+1]={id=m.slug,text=title}; seen[m.slug]=true
        end
    end
    return out
end
function M.modelSpec(account) return {url=RESOURCE..'/models',method='GET',headers={authorization='Bearer '..account.access_token},siwc=true} end
function M.testSpec(account,model)
    return {url=RESOURCE..'/responses',headers={authorization='Bearer '..account.access_token},format='siwc_sse',body={model=model,input={{role='user',content='Define the English adjective dusty in one short sentence.'}},store=false,stream=true}}
end
function M.decodeSSE(json,body)
    local parts,event,completed={}, {}, false
    local function dispatch()
        if #event==0 then return true end
        local raw=table.concat(event,'\n'); event={}; if raw=='[DONE]' then return true end
        local v=jsonDecode(json,raw); if not v then return false,'invalid_stream' end
        if v.type=='response.failed' or v.type=='response.incomplete' or v.type=='error' then return false,'provider_stopped' end
        if v.type=='response.output_text.delta' then if completed or type(v.delta)~='string' then return false,'invalid_stream' end; parts[#parts+1]=v.delta end
        if v.type=='response.completed' then
            if completed or (type(v.response)=='table' and v.response.status and v.response.status~='completed') then return false,'invalid_stream' end
            completed=true
        end
        return true
    end
    body=body:gsub('\r\n','\n'):gsub('\r','\n')
    for line in (body..'\n'):gmatch('(.-)\n') do
        if line=='' then local ok,e=dispatch(); if not ok then return failure(e,200) end
        elseif line:sub(1,5)=='data:' then event[#event+1]=line:sub(6):gsub('^ ','') end
    end
    local ok,e=dispatch(); if not ok then return failure(e,200) end
    local text=table.concat(parts):match('^%s*(.-)%s*$')
    if not completed or text=='' or #text>8192 then return failure('incomplete_stream',200) end
    return {ok=true,status=200,text=text}
end
return M
