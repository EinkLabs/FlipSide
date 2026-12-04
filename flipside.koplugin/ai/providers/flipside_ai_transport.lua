-- FlipSide AI Define phase 1: isolated, non-streaming JSON transport.
-- Inspired by KOAssistant 0.25.0 api/base.lua; no KOAssistant runtime dependency.
-- Network code is invoked only by explicit calls. Never require from startup.
local T = {}
local MAX_BODY, MAX_RESPONSE, TIMEOUT = 128 * 1024, 1024 * 1024, 30
local busy = false
local catalogue_job -- separate low-priority worker, never releases generation lock
local function failure(kind, status)
    return { ok = false, error = kind, status = status }
end
local function validHost(host)
    if type(host) ~= "string" or #host > 253 or not host:find("%.")
        or host:match("^[%d.]+$") or host:find("[^%w%.%-]") or host:find("%.%.") then return false end
    for label in host:gmatch("[^.]+") do
        if #label > 63 or not label:match("^[a-zA-Z0-9]") or not label:match("[a-zA-Z0-9]$") then return false end
    end
    return host:sub(1,1) ~= "." and host:sub(-1) ~= "."
end
local function parseURL(url)
    if type(url) ~= "string" or #url > 2048 or url:find("[%c%s#\\]") then return nil end
    -- Only DNS names over HTTPS port 443. No URL credentials or alternate ports.
    local host, path = url:match("^https://([%w%.%-]+)(/.*)$")
    if not validHost(host) or not path then return nil end
    return host:lower(), path
end
-- Require a DNS SAN; no fallback to CN and no partial/multi-label wildcards.
function T.matchDNS(host, name)
    if not validHost(host) or type(name) ~= "string" then return false end
    host, name = host:lower(), name:lower()
    if validHost(name) then return host == name end
    local suffix = name:match("^%*%.(.+)$")
    if not validHost(suffix) then return false end
    return host:match("^[^.]+%.(.+)$") == suffix
end
local function certMatches(cert, host)
    if not cert then return false end
    local ok, ext = pcall(function() return cert:extensions() end)
    if not ok or type(ext) ~= "table" then return false end
    local san = ext["2.5.29.17"]
    if type(san) ~= "table" or type(san.dNSName) ~= "table" then return false end
    for _, name in ipairs(san.dNSName) do if T.matchDNS(host, name) then return true end end
    return false
end
-- KOReader installs its public CA bundle as data/ca-bundle.crt, not data/ssl/*.
-- Resolve from the current working directory (including Android's extracted
-- application assets), or from the plugin's installation directory on e-readers.
local Loader = require("lib.core.flipside_loader")
local function caFile()
    local candidates = { os.getenv("SSL_CERT_FILE") or "", "data/ca-bundle.crt" }
    candidates[#candidates+1] = Loader.root() .. "../../data/ca-bundle.crt"
    for _, path in ipairs({
        "data/ssl/certs.pem", "data/ssl/cacert.pem", "data/ssl/ca-certificates.crt",
        "common/ssl/certs.pem", "common/ssl/cacert.pem",
        "/mnt/us/koreader/data/ca-bundle.crt", "/etc/ssl/certs/ca-certificates.crt",
        "/etc/ssl/cert.pem", "/etc/pki/tls/certs/ca-bundle.crt",
    }) do candidates[#candidates+1] = path end
    for _, path in ipairs(candidates) do
        if path ~= "" then
            local f = io.open(path, "rb")
            if f then
                local sample = f:read(8192) or ""; f:close()
                if sample:find("-----BEGIN CERTIFICATE-----", 1, true) then return path end
            end
        end
    end
end
-- Decode only the documented SSE data fields. Accumulate answer fragments with
-- their original whitespace; never show thought summaries or partial output.
local function decodeJSON(json, body)
    local decode=json.decode
    return pcall(decode, body, type(decode)=='table' and decode.simple or nil)
end
function T.decodeGeminiSSE(json, body)
    local answer, event, final = {}, {}, nil
    local modelVersion, responseId, modelConflict
    local seen = false
    local function dispatch()
        if #event==0 then return true end
        local payload=table.concat(event, '\n'); event={}
        if payload=='[DONE]' then return true end
        local ok,data=decodeJSON(json,payload)
        if not ok or type(data)~='table' then return false,'invalid_stream' end
        if data.error then return false,'provider_error' end
        if type(data.modelVersion)=='string' then
            if modelVersion and modelVersion~=data.modelVersion then modelConflict=true end
            modelVersion=data.modelVersion
        end
        if type(data.responseId)=='string' then responseId=data.responseId end
        if data.promptFeedback and data.promptFeedback.blockReason then return false,'provider_stopped' end
        for _,c in ipairs(type(data.candidates)=='table' and data.candidates or {}) do
            if type(c)=='table' and (c.index==nil or c.index==0) then
                seen=true
                if c.finishReason and c.finishReason~='FINISH_REASON_UNSPECIFIED' then final=c.finishReason end
                local parts=type(c.content)=='table' and c.content.parts
                for _,part in ipairs(type(parts)=='table' and parts or {}) do
                    if type(part)=='table' and part.thought~=true and type(part.text)=='string' then
                        answer[#answer+1]=part.text
                    end
                end
            end
        end
        return true
    end
    -- The last event may arrive without a trailing blank line.
    body=body:gsub('\r\n','\n'):gsub('\r','\n')
    for line in (body..'\n'):gmatch('(.-)\n') do
        if line=='' then
            local ok,e=dispatch(); if not ok then return failure(e) end
        elseif line:sub(1,5)=='data:' then
            local value=line:sub(6); if value:sub(1,1)==' ' then value=value:sub(2) end
            event[#event+1]=value
        end
    end
    local ok,e=dispatch(); if not ok then return failure(e) end
    if not seen or not final then return failure('incomplete_stream') end
    return {ok=true,status=200,data={modelVersion=modelVersion,responseId=responseId,modelConflict=modelConflict,candidates={{finishReason=final,content={parts={{text=table.concat(answer)}}}}}}}
end
-- Fixed, non-secret categories only; raw socket errors may contain URLs or credentials.
function T.networkKind(err)
    if type(err)~='string' then return 'unknown' end
    local e=err:lower()
    if e:find('timeout',1,true) or e:find('timed out',1,true) then return 'timeout' end
    if e:find('getaddrinfo',1,true) or e:find('name or service',1,true) or e:find('host not found',1,true) or e:find('temporary failure in name resolution',1,true) or e:find('no address associated',1,true) or e:find('nodename nor servname',1,true) then return 'dns' end
    if e:find('refused',1,true) then return 'refused' end
    if e:find('unreachable',1,true) or e:find('no route',1,true) then return 'unreachable' end
    if e:find('closed',1,true) or e:find('reset',1,true) or e:find('broken pipe',1,true) then return 'closed' end
    if e:find('address family',1,true) or e:find('not supported',1,true) then return 'family' end
    return 'unknown'
end
-- Short-lived, in-memory routing hint from the verified OAuth preflight.
-- It changes only the TCP destination; URL, Host, SNI and certificate SAN
-- verification always use auth.openai.com. Never use a fixed external IP.
function T.authPeer(hint, now)
    if type(hint)~='table' or type(hint.ip)~='string' or #hint.ip>45
        or type(hint.at)~='number' or hint.at~=hint.at then return nil end
    now=now or os.time()
    if hint.at>now or now-hint.at>360 then return nil end
    local ip=hint.ip
    if hint.family=='ipv4' then
        if not ip:match('^%d+%.%d+%.%d+%.%d+$') then return nil end
        for n in ip:gmatch('%d+') do if #n>3 or tonumber(n)>255 then return nil end end
    elseif hint.family=='ipv6' then
        if not ip:find(':',1,true) or ip:find('[^%x:]') then return nil end
    else return nil end
    return {ip=ip,family=hint.family,at=hint.at}
end
local function safeHeaders(headers, codex)
    -- Keep request headers explicit. No proxy, cookie, arbitrary Host, or redirects.
    local out = { ["user-agent"] = "FlipSide/1.0.1", ["accept"] = "application/json", ["connection"] = "close" }
    local allowed = { authorization=true, ["x-api-key"]=true, ["x-goog-api-key"]=true, ["anthropic-version"]=true }
    if codex then allowed["chatgpt-account-id"]=true; allowed.originator=true end
    if headers ~= nil and type(headers) ~= "table" then return nil end
    for k,v in pairs(headers or {}) do
        if type(k) ~= "string" or type(v) ~= "string" or v:find("[%c]") or #v > 16384 then return nil end
        k = k:lower()
        if not allowed[k] or out[k] ~= nil then return nil end
        out[k] = v
    end
    return out
end
-- Only allowlisted numeric retry hints and quota categories leave the worker.
-- Never show provider free-form messages or quota identifiers (may contain project IDs).
local function retrySeconds(value)
    local n
    if type(value)=='string' and #value<=32 then
        n=tonumber(value:match('^(%d+%.?%d*)s$') or value:match('^(%d+)$'))
    end
    if n and n>=0 and n<=604800 then return math.ceil(n) end
end
-- Automatic generation needs numeric backoff hints from every provider.
-- Only known billing codes are exported; never retain provider error text.
function T.autoProviderError(data,headers,status)
    local delay
    for k,v in pairs(type(headers)=='table' and headers or {}) do
        if type(k)=='string' and k:lower()=='retry-after' then
            local n=retrySeconds(v);if n then delay=math.max(delay or 0,n) end
        end
    end
    local e=type(data)=='table' and type(data.error)=='table' and data.error or {}
    local billing={insufficient_quota=true,billing_hard_limit_reached=true,billing_not_active=true,credit_balance_too_low=true}
    local quota=status==429 and (billing[e.code] or billing[e.type]) and 'spending' or nil
    return quota,delay
end
function T.googleError(data,headers,status)
    local e=type(data)=='table' and type(data.error)=='table' and data.error or {}
    local delay
    for k,v in pairs(type(headers)=='table' and headers or {}) do
        if type(k)=='string' and k:lower()=='retry-after' then delay=retrySeconds(v) end
    end
    local quota,priority='unknown',0
    local function set(q,p) if p>priority then quota,priority=q,p end end
    local function classify(s)
        if type(s)~='string' then return end
        s=s:lower()
        if s:find('spend cap',1,true) or s:find('spending limit',1,true) or s:find('spend limit',1,true) then set('spending',3) end
        if s:find('perday',1,true) or s:find('per_day',1,true) or s:find('per day',1,true) then set('daily',2) end
        if s:find('perminute',1,true) or s:find('per_minute',1,true) or s:find('per minute',1,true) then set('minute',1) end
        if s:match('limit%s*:%s*0[%s,%.;]') or s:match('limit%s*:%s*0$') then set('zero',4) end
    end
    if status==429 then classify(e.message) end
    for _,d in ipairs(type(e.details)=='table' and e.details or {}) do
        if type(d)=='table' then
            if d['@type']=='type.googleapis.com/google.rpc.RetryInfo' then
                local hint=retrySeconds(d.retryDelay); if hint then delay=math.max(delay or 0,hint) end
            elseif status==429 and d['@type']=='type.googleapis.com/google.rpc.QuotaFailure' then
                for _,v in ipairs(type(d.violations)=='table' and d.violations or {}) do
                    if type(v)=='table' then
                        classify(v.quotaId); classify(v.quotaMetric); classify(v.description)
                        if v.quotaValue==0 or v.quotaValue=='0' then set('zero',4) end
                    end
                end
            end
        end
    end
    return status==429 and quota or nil,delay
end
-- Opt-in diagnostic for synthetic requests only. Do not retain raw prompts,
-- HTTP bodies, header values other than the explicitly selected IDs/tier, keys,
-- error messages, thought summaries or personal card data.
local function auditToken(value,key,maxlen)
    if type(value)~='string' or #value==0 or #value>maxlen or not value:match('^[%w%._:/%+%-=]+$') then return nil end
    if type(key)=='string' and key~='' and value:find(key,1,true) then return nil end
    return value
end
function T.captureAudit(spec,result,response_headers,elapsed)
    if not spec.audit then return result end
    local key=spec.headers and spec.headers['x-goog-api-key']
    local data=type(result.data)=='table' and result.data or {}
    local audit={status=result.status,elapsed=elapsed,model_conflict=data.modelConflict==true}
    audit.model_version=auditToken(data.modelVersion,key,96)
    audit.response_id=auditToken(data.responseId,key,128)
    local allowed_ids={['x-request-id']=true,['x-goog-request-id']=true,['x-guploader-uploadid']=true}
    for k,v in pairs(type(response_headers)=='table' and response_headers or {}) do
        if type(k)=='string' then
            local name=k:lower()
            if allowed_ids[name] and not audit.request_id then
                local id=auditToken(v,key,128)
                if id then audit.request_id=id; audit.request_id_header=name end
            elseif name=='x-gemini-service-tier' or name=='x-google-gemini-service-tier' then
                if v=='standard' or v=='priority' or v=='flex' or v=='default' or v=='premium' or v=='ultra' then audit.service_tier=v end
            end
        end
    end
    result.audit=audit
    return result
end
-- Called only in a child process by start(). Exposed for standalone tests.
function T.requestJSON(spec)
    if type(spec) ~= "table" then return failure("invalid_request") end
    local host, path = parseURL(spec.url)
    if not host then return failure("invalid_https_url") end
    local codex_sse = spec.format=='codex_device_sse' and host=='chatgpt.com' and path=='/backend-api/codex/responses'
    local codex_form = spec.format=='codex_device_form' and host=='auth.openai.com' and path=='/oauth/token'
    local codex_json = spec.format=='codex_device_json' and host=='auth.openai.com' and (path=='/api/accounts/deviceauth/usercode' or path=='/api/accounts/deviceauth/token')
    if (spec.format=='codex_device_sse' and not codex_sse) or (spec.format=='codex_device_form' and not codex_form) or (spec.format=='codex_device_json' and not codex_json) then return failure('invalid_request') end
    local device_catalogue=spec.format=='codex_device_catalogue' and spec.url==require('flipside_ai_device_auth').CATALOGUE_URL
    if spec.format=='codex_device_catalogue' and not device_catalogue then return failure('invalid_request') end
    local headers = safeHeaders(spec.headers,codex_sse or device_catalogue)
    local gemini_sse = spec.format=='gemini_sse'
    local timeout = spec.timeout==120 and host=='generativelanguage.googleapis.com' and 120 or TIMEOUT
    local method = spec.method or 'POST'
    local responses_sse = spec.format=='siwc_sse' and host=='api.openai.com' and path=='/v1/responses'
    local oauth_form = (codex_form or (spec.format=='siwc_form' and host=='auth.openai.com' and path=='/api/accounts/oauth/token')) and method=='POST' and type(spec.form)=='string' and headers and not headers.authorization and not headers['x-api-key'] and not headers['x-goog-api-key']
    local oauth_get = spec.format~='model_catalogue_page' and method=='GET' and spec.body==nil and headers and ((host=='auth.openai.com' and path=='/.well-known/jwks.json' and not headers.authorization and not headers['x-api-key'] and not headers['x-goog-api-key']) or (host=='api.openai.com' and path=='/v1/models' and headers.authorization and not headers['x-api-key'] and not headers['x-goog-api-key']))
    if device_catalogue and (method~='GET' or spec.body~=nil or spec.form~=nil or not headers or not headers.authorization or not headers.authorization:match('^Bearer %S+$') or not headers['chatgpt-account-id'] or not headers['chatgpt-account-id']:match('^[%w_%.%-]+$') or headers.originator~='flipside' or headers['x-api-key'] or headers['x-goog-api-key'] or headers['anthropic-version']) then return failure('invalid_request') end
    local auth_network = oauth_form or oauth_get or responses_sse or codex_json or codex_sse or device_catalogue
    if codex_form and not oauth_form then return failure('invalid_request') end
    if codex_json and (method~='POST' or not headers or headers.authorization or headers['x-api-key'] or headers['x-goog-api-key']) then return failure('invalid_request') end
    if codex_sse and (method~='POST' or not headers or not headers.authorization or not headers['chatgpt-account-id'] or headers.originator~='flipside' or headers['x-api-key'] or headers['x-goog-api-key']) then return failure('invalid_request') end
    local catalogue_get = spec.format=='model_catalogue_page' and require('flipside_ai_model_discovery').allowed(spec,headers)
    if spec.format=='model_catalogue_page' and not catalogue_get then return failure('invalid_request') end
    local metadata = device_catalogue or catalogue_get or oauth_get or (method=='GET' and host=='generativelanguage.googleapis.com'
        and path:match('^/v1beta/models/[%w%.%-_]+$') and spec.body==nil
        and headers and headers['x-goog-api-key'] and not headers.authorization)
    if not headers or (method~='POST' and not metadata) or (not metadata and not oauth_form and type(spec.body)~='table') or (spec.format=='siwc_form' and not oauth_form) or (spec.format=='siwc_sse' and not responses_sse) then
        return failure('invalid_request')
    end
    local ok, result = pcall(function()
        local json = require("json")
        local http = require("socket.http")
        local socket = require("socket")
        local ssl = require("ssl")
        local ltn12 = require("ltn12")
        -- KOReader's socketutil may replace socket.tcp and its timeout defaults.
        -- Match the native network clients, but only in the ChatGPT child job.
        if auth_network then
            local su_ok,su=pcall(require,'socketutil')
            if su_ok and type(su.set_timeout)=='function' then pcall(su.set_timeout,su,timeout,-1) end
        end
        local cafile = caFile()
        if not cafile then return failure("ca_bundle_unavailable") end
        local encoded = metadata and "" or (oauth_form and spec.form or json.encode(spec.body))
        if type(encoded) ~= "string" or #encoded > MAX_BODY then return failure("invalid_request_body") end
        if catalogue_get and spec.catalogue_provider=='novita' then headers["content-type"]="application/json" end
        if not metadata then
            headers["content-type"] = oauth_form and "application/x-www-form-urlencoded" or "application/json"
            headers["content-length"] = tostring(#encoded)
        end
        if gemini_sse or responses_sse or codex_sse then headers.accept='text/event-stream' end
        -- Match standard HTTPS Host/SNI routing even though old LuaSocket needs
        -- the explicit port in the request URL.
        headers.host=host
        local chunks, size, oversized = {}, 0, false
        local active, tls_error
        local net_stage, net_kind, net_family = 'connect', 'unknown', nil
        local net_attempts, verified_peer = {}, nil
        local hint=host=='auth.openai.com' and auth_network and T.authPeer(spec.auth_peer) or nil
        local function netFailure(kind)
            local r=failure(kind)
            if auth_network then r.network_stage=net_stage; r.network_kind=net_kind; r.network_family=net_family; r.network_attempts=net_attempts end
            return r
        end
        local function create()
            local raw, secure
            local wrapper = {}
            active = wrapper
            function wrapper:close()
                if secure then pcall(secure.close, secure); secure = nil end
                if raw then pcall(raw.close, raw); raw = nil end
                return 1
            end
            function wrapper:settimeout() return 1 end -- timeout controlled below
            function wrapper:connect(target, port)
                if target:lower() ~= host or tonumber(port) ~= 443 then return nil, "unexpected destination" end
                if auth_network then
                    -- An IPv4-only socket can fail on IPv6-only mobile networks.
                    -- Try both families before any TLS/HTTP credentials are sent.
                    local families={}
                    -- Reuse the peer of the successful preflight before doing a
                    -- new DNS lookup after a browser/app switch. If TCP fails,
                    -- fall back to the normal resolver, never replay HTTP.
                    if hint then
                        local factory
                        if hint.family=='ipv4' then factory=socket.tcp else factory=socket.tcp6 end
                        families[#families+1]={hint.family,factory,hint.ip,'preflight'}
                    end
                    families[#families+1]={'ipv4',socket.tcp,host,'dns'}
                    families[#families+1]={'ipv6',socket.tcp6,host,'dns'}
                    for _,f in ipairs(families) do
                        if type(f[2])=='function' then
                            net_family=f[1]; net_stage='connect'
                            local opened,r=pcall(f[2]); if opened then raw=r end
                            if raw then
                                local connected,yes,why=pcall(function()
                                    raw:settimeout(8)
                                    return raw:connect(f[3],443)
                                end)
                                if connected and yes then break end
                                net_kind=T.networkKind(connected and why or yes)
                                pcall(raw.close,raw); raw=nil
                            else net_kind=T.networkKind(r) end
                            net_attempts[#net_attempts+1]={family=f[1],kind=net_kind,route=f[4]}
                        end
                    end
                    if not raw then return nil,'connection failed' end
                else
                    raw = assert(socket.tcp())
                    raw:settimeout(timeout)
                    local connected = raw:connect(host, 443)
                    if not connected then self:close(); return nil, "connection failed" end
                end
                local peer
                if auth_network and host=='auth.openai.com' and type(raw.getpeername)=='function' then
                    local good,ip=pcall(raw.getpeername,raw)
                    if good then peer=T.authPeer({ip=ip,family=net_family,at=os.time()}) end
                end
                net_stage='tls'
                secure = ssl.wrap(raw, { mode="client", protocol="any", verify="peer", cafile=cafile,
                    options={"all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1"} })
                if not secure then tls_error=true; self:close(); return nil, "TLS setup failed" end
                secure:sni(host)
                secure:settimeout(timeout)
                local handshaken,why=secure:dohandshake()
                if not handshaken or not certMatches(secure:getpeercertificate(), host) then
                    net_kind=T.networkKind(why)
                    tls_error=true; self:close(); return nil, "TLS verification failed"
                end
                verified_peer=peer
                net_stage='send'; net_kind='unknown'
                return 1
            end
            for _, method in ipairs({"send", "receive", "getfd", "dirty"}) do
                wrapper[method] = function(_, ...)
                    if not auth_network or (method~='send' and method~='receive') then return secure[method](secure, ...) end
                    net_stage=method=='send' and 'send' or 'receive'
                    local a,b,c=secure[method](secure,...)
                    if not a then net_kind=T.networkKind(b) end
                    return a,b,c
                end
            end
            return wrapper
        end
        -- LuaSocket's global proxy is not used for this request. This is the child process;
        -- restore it anyway so a standalone test cannot change other network clients.
        local clock=type(socket.gettime)=="function" and socket.gettime or os.time
        local started_at=spec.audit and clock()
        local function audited(r,h)
            if spec.audit then return T.captureAudit(spec,r,h,math.max(0,math.floor((clock()-started_at)*10+0.5)/10)) end
            return r
        end
        local proxy = http.PROXY
        http.PROXY = nil
        local called, response, code, response_headers = pcall(http.request, {
            url="https://" .. host .. ":443" .. path, method=method, redirect=false, create=create, headers=headers,
            source=not metadata and ltn12.source.string(encoded) or nil,
            sink=function(chunk)
                if chunk then
                    size = size + #chunk
                    if size > MAX_RESPONSE then oversized=true; return nil, "response too large" end
                    chunks[#chunks+1] = chunk
                end
                return 1
            end,
        })
        http.PROXY = proxy
        if active then active:close() end
        if oversized then return audited(failure("response_too_large")) end
        if tls_error then return audited(netFailure("tls_verification_failed")) end
        if not called or not response then
            if net_kind=='unknown' then net_kind=T.networkKind(called and code or response) end
            return audited(netFailure("network_error"))
        end
        code = tonumber(code)
        if not code then return audited(failure("invalid_http_status")) end
        -- Do not expose remote error messages: providers may echo secrets or input text.
        local body=table.concat(chunks)
        if code ~= 200 then
            local result=failure('http_error',code)
            -- Only a fixed status enum, never the provider's free-form message.
            if oauth_form then
                local decoded,data=decodeJSON(json,body)
                local e=decoded and type(data)=='table' and data.error
                local allowed={invalid_grant=true,invalid_client=true,invalid_request=true,unauthorized_client=true,unsupported_grant_type=true,invalid_scope=true,invalid_target=true,access_denied=true,temporarily_unavailable=true,server_error=true}
                if type(e)=='table' then e=e.code end
                if type(e)=='string' and allowed[e] then result.oauth_error=e end
            end
            if host=='generativelanguage.googleapis.com' then
                local ok,data=decodeJSON(json,body)
                result.quota,result.retry_after=T.googleError(ok and data or nil,response_headers,code)
                local status=ok and type(data)=='table' and type(data.error)=='table' and data.error.status
                if status=='UNAVAILABLE' then result.provider_status='UNAVAILABLE' end
                local msg=ok and type(data)=='table' and type(data.error)=='table' and data.error.message
                if type(msg)=='string' then
                    msg=msg:lower()
                    if msg:find('high demand',1,true) or msg:find('overload',1,true) then result.provider_reason='high_demand' end
                end
            end
            if spec.auto_provider_recovery then
                local decoded,data=decodeJSON(json,body)
                local quota,delay=T.autoProviderError(decoded and data or nil,response_headers,code)
                result.quota=quota or result.quota
                if delay then result.retry_after=math.max(delay,result.retry_after or 0) end
            end
            return audited(result,response_headers)
        end
        if gemini_sse then
            local r=T.decodeGeminiSSE(json,body); r.status=code
            return audited(r,response_headers)
        end
        if responses_sse or codex_sse then return require('flipside_ai_siwc').decodeSSE(json,body) end
        local decoded_ok, data = decodeJSON(json,body)
        if not decoded_ok or type(data) ~= "table" then return audited(failure("invalid_json",code),response_headers) end
        return audited({ ok=true, status=code, data=data, auth_peer=(auth_network and host=='auth.openai.com') and verified_peer or nil },response_headers)
    end)
    if not ok then return failure("transport_unavailable") end
    return result
end
-- Bounded recovery, in the existing cancellable child process. Only explicit
-- server errors are eligible: never retry ambiguous timeouts, blocked output,
-- authentication errors, or exhausted/unknown quota. Keep the exact same model,
-- key, and prompt. At most 3 generations and 45 seconds of scheduled backoff.
function T.execute(spec)
    if type(spec)=='table' and spec.operation=='model_catalogue' then return require('flipside_ai_model_discovery').fetch(spec.provider,spec.key,T) end
    if type(spec)=='table' and spec.operation=='siwc_exchange' then return require('flipside_ai_siwc').exchange(spec,T) end
    if type(spec)=='table' and spec.operation=='siwc_refresh' then return require('flipside_ai_siwc').refresh(spec,T) end
    local result=T.requestJSON(spec)
    if spec.format=='codex_device_catalogue' then
        if not result.ok then return failure(result.error,result.status) end
        local models=require('flipside_ai_device_auth').parseCatalogue(result.data)
        return models and {ok=true,models=models} or failure('invalid_catalogue')
    end
    if spec.batch_no_retry or spec.audit or spec.format~='gemini_sse' or result.ok then return result end
    local url,model=spec.url:match('^(https://generativelanguage%.googleapis%.com/v1beta/models/([%w%.%-_]+)):streamGenerateContent%?alt=sse$')
    if not url then return result end
    local key=spec.headers and spec.headers['x-goog-api-key']
    local contents=spec.body and spec.body.contents
    local prompt=type(contents)=='table' and contents[1] and contents[1].parts and contents[1].parts[1] and contents[1].parts[1].text
    if type(key)~='string' or type(prompt)~='string' then return result end
    local function transient(r)
        return not r.ok and (r.status==503 or (r.status==429 and r.quota=='minute' and type(r.retry_after)=='number'))
    end
    if not transient(result) then return result end
    local socket=require('socket')
    local waited,attempts=0,1
    local diag={native_status=result.status,reason=result.provider_reason}
    local function wait(r)
        local delay=math.max(attempts==1 and 4 or 8,r.retry_after or 0)
        if waited+delay>45 or type(socket.sleep)~='function' then return false end
        socket.sleep(delay); waited=waited+delay; return true
    end
    local alternate={url='https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        headers={authorization='Bearer '..key},body={model=model,messages={{role='user',content=prompt}},stream=false},timeout=spec.timeout}
    -- Keep system instructions when translating the native request to Google's
    -- compatibility endpoint. Never send the native thinking summary flag there.
    local instruction=spec.body.system_instruction
    if type(instruction)=='table' and type(instruction.parts)=='table' then
        local parts={}
        for _,part in ipairs(instruction.parts) do
            if type(part)=='table' and type(part.text)=='string' then parts[#parts+1]=part.text end
        end
        if #parts>0 then table.insert(alternate.body.messages,1,{role='system',content=table.concat(parts,'\n')}) end
    end
    local generation=spec.body.generationConfig
    if generation and generation.thinkingConfig and generation.thinkingConfig.thinkingLevel=='LOW' then
        alternate.body.reasoning_effort='low'
        alternate.body.max_tokens=generation.maxOutputTokens
    end
    -- Explicit minute limit: retry the same route after the provider's delay.
    -- Explicit overload: use the already supported compatibility route, then
    -- the official native non-streaming route if still unavailable.
    local current=spec
    local used_compat=false
    while attempts<3 and transient(result) and wait(result) do
        if result.status==503 then
            if not used_compat then current=alternate; used_compat=true
            else
                local body=spec.body
                if model=='gemini-3.8-flash' then
                    -- Change one other variable instead of replaying the same
                    -- generation settings a third time. Server defaults are
                    -- an official request shape; keep prompt/system/model/key.
                    body={}
                    for k,v in pairs(spec.body) do if k~='generationConfig' then body[k]=v end end
                    diag.json_defaults=true
                end
                current={url=url..':generateContent',headers=spec.headers,body=body,timeout=spec.timeout}
            end
        end
        result=T.requestJSON(current); attempts=attempts+1
        if current==alternate then diag.compat_status=result.status
        elseif current==spec then diag.native_status=result.status
        else diag.json_status=result.status end
        diag.reason=result.provider_reason or diag.reason
        if result.ok then
            result.attempts=attempts
            if current==alternate then result.response_protocol='chat_completions' end
            return result
        end
    end
    if attempts==1 then return result end
    result.attempts=attempts
    diag.attempts=attempts
    -- Read-only metadata only after exhausted overload / invalid-model response.
    -- Never after quota, auth, cancellation, or network errors.
    if result.status==503 or result.status==400 or result.status==404 then
        local meta=T.requestJSON({url=url,method='GET',headers={['x-goog-api-key']=key}})
        diag.model_status=meta.status
        diag.model_access='unverified'
        if meta.ok and type(meta.data)=='table' and meta.data.name=='models/'..model then
            local methods=meta.data.supportedGenerationMethods
            if type(methods)=='table' then
                diag.model_access='unsupported'
                for _,m in ipairs(methods) do if m=='generateContent' then diag.model_access='confirmed'; break end end
            end
        end
    end
    result.diagnostic=diag
    return result
end
-- Native KOReader cancellable subprocess; no fallback to blocking UI requests.
-- Callback receives exactly one terminal result for each accepted job.
function T.isBusy() return busy end
function T.start(spec, callback, inline)
    local observer=type(inline)=='table' and inline.auto_trace
    local function observe(phase,fields)
        if type(observer)=='function' then pcall(observer,phase,fields) end
    end
    if type(callback) ~= "function" then observe('transport_rejected',{code='invalid_callback'});return false, "invalid_callback" end
    if busy then observe('transport_rejected',{code='busy'});return false, "busy" end
    -- A read-only catalogue must never hold the generation lock. Cancellation
    -- is asynchronous: retain its own slot until the child is reaped.
    local catalogue = type(spec)=='table' and (spec.operation=='model_catalogue' or
        (spec.siwc==true and spec.method=='GET' and (spec.url=='https://api.openai.com/v1/models' or (spec.format=='codex_device_catalogue' and spec.url==require('flipside_ai_device_auth').CATALOGUE_URL))))
        and type(inline)=='table' and inline.catalogue==true and inline.background==true
    if catalogue then
        if catalogue_job then return false,'busy' end
        local job={};catalogue_job=job
        local function finish(r)
            if catalogue_job~=job then return end
            catalogue_job=nil;inline.cancel=nil
            if job.cancelled then r=failure('cancelled') end
            pcall(callback,r)
        end
        local ok,cancel,e=pcall(function()
            return require('flipside_ai_batch_worker').start(function() return T.execute(spec) end,finish)
        end)
        if not ok or type(cancel)~='function' then if catalogue_job==job then catalogue_job=nil end;return false,ok and e or 'subprocess_unavailable' end
        if catalogue_job==job then
            job.cancel=function() if not job.cancelled then job.cancelled=true;pcall(cancel) end end
            inline.cancel=job.cancel
        end
        return true
    end
    if catalogue_job and catalogue_job.cancel then catalogue_job.cancel() end
    -- Explicit opt-in; existing foreground calls retain the native modal path.
    if type(inline)=='table' and inline.background==true then
        if inline.batch_interrupted then observe('transport_rejected',{code='interrupted'});return false,'interrupted' end
        if type(spec)~="table" then observe('transport_rejected',{code='invalid_request'});return false,"invalid_request" end
        observe('transport_begin',{background=true})
        busy=true
        local request={}; for k,v in pairs(spec) do request[k]=v end
        request.batch_no_retry=true
        if inline.auto_provider_recovery==true then request.auto_provider_recovery=true end
        local settled=false
        inline.cancel_on_suspend=not (spec.operation=='siwc_refresh' or spec.format=='codex_device_form')
        local function finish(r)
            if settled then return end
            settled=true;busy=false;inline.cancel=nil;inline.cancel_on_suspend=nil
            observe('transport_result',{ok=type(r)=='table' and r.ok==true,status=type(r)=='table' and r.status or nil,code=type(r)=='table' and r.error or nil})
            local called=pcall(callback,r)
            if not called then
                observe('transport_callback_error')
                -- Do not replay a callback: it may already have committed data.
                pcall(function() require('flipside_ai_batch_diagnostics').trace('callback_exception') end)
                if type(inline.on_callback_error)=='function' then
                    local notified=pcall(inline.on_callback_error)
                    if not notified then pcall(function() require('flipside_ai_batch_diagnostics').trace('callback_notification_exception') end) end
                end
            end
        end
        local ok,cancel,err=pcall(function()
            return require('flipside_ai_batch_worker').start(function() return T.execute(request) end,finish,type(observer)=='function' and {observer=observer} or nil)
        end)
        if not ok or type(cancel)~='function' then
            -- Rejected starts own no active request. Ignore any late worker
            -- callback and clear the lifecycle flags before another start.
            if not settled then
                settled=true;busy=false;inline.cancel=nil;inline.cancel_on_suspend=nil
            end
            observe('transport_rejected',{code=ok and err or 'subprocess_unavailable'})
            return false,ok and err or 'subprocess_unavailable'
        end
        if not settled then inline.cancel=cancel end
        return true
    end
    local ok, Trapper = pcall(require, "ui/trapper")
    if not ok or type(Trapper.wrap) ~= "function" or type(Trapper.dismissableRunInSubprocess) ~= "function" then
        return false, "subprocess_unavailable"
    end
    -- A socket timeout is not an end-to-end deadline. Gemini can spend 120s
    -- on individual operations, stream keepalives, retry and query metadata.
    -- The parent UI timer stays independent of the network subprocess.
    local guarded = type(spec)=='table' and type(spec.url)=='string'
        and (parseURL(spec.url)=='generativelanguage.googleapis.com' or spec.operation=='siwc_exchange' or spec.format=='siwc_sse' or spec.siwc==true)
    if type(spec)=='table' and (spec.operation=='siwc_exchange' or spec.operation=='siwc_refresh') then guarded=true end
    local UI, Widget
    if guarded then
        local ui_ok, ui = pcall(require, 'ui/uimanager')
        local w_ok, w = pcall(require, 'ui/widget/trapwidget')
        if not ui_ok or not w_ok or type(ui.scheduleIn)~='function'
            or type(ui.unschedule)~='function' or type(ui.isWidgetShown)~='function'
            or type(ui.show)~='function' or type(ui.close)~='function'
            or type(w.new)~='function' then return false,'subprocess_unavailable' end
        UI, Widget=ui,w
    end
    busy = true
    local settled, expired = false, false
    local widget, watchdog
    local borrowed=type(inline)=='table' and inline.widget or nil
    local function finish(result)
        if settled then return end
        settled, busy = true, false
        if watchdog then pcall(UI.unschedule,UI,watchdog) end
        -- Cleanup must not prevent delivery of the terminal result: the
        -- caller owns its own busy flag and may have just renewed a token.
        if widget then
            pcall(function()
                if not borrowed and UI:isWidgetShown(widget) then UI:close(widget) end
            end)
            pcall(function() widget.dismiss_callback=function() end end)
        end
        local called=pcall(callback, result)
        if not called then pcall(function() require('flipside_ai_batch_diagnostics').trace('callback_exception') end) end
    end
    local trap = setmetatable({}, {__index=Trapper})
    local wrapped, started = pcall(trap.wrap, trap, function()
        local message = 'Generating definition…\nTap to cancel.'
        if spec.operation=='siwc_exchange' then message='Connecting ChatGPT…\nTap to cancel.'
        elseif spec.operation=='siwc_refresh' then message='Renewing ChatGPT session…\nTap to cancel.'
        elseif spec.siwc_probe then message='Checking OpenAI HTTPS connection…\nTap to cancel.'
        elseif spec.format=='codex_device_json' then message='Requesting device code…\nTap to cancel.'
        elseif spec.format=='codex_device_form' then message='Renewing device session…\nTap to cancel.'
        elseif spec.format=='codex_device_sse' then message='Generating definition…\nTap to cancel.'
        elseif spec.siwc then message='Loading ChatGPT models…\nTap to cancel.' end
        if borrowed then widget=borrowed end
        if guarded then
            local setup = pcall(function()
                if not borrowed then
                widget=Widget:new{text=message,resend_event=false}
                -- Native TrapWidget deliberately puts its frame in the bottom-left
                -- corner. Reparent only this instance, preserving native gestures,
                -- dismissal and dirty-region tracking. BottomContainer centers X.
                if widget.frame then
                    local screen=require('device').screen
                    local Bottom=require('ui/widget/container/bottomcontainer')
                    local Geom=require('ui/geometry')
                    widget[1]=Bottom:new{dimen=Geom:new{x=0,y=0,w=screen:getWidth(),h=screen:getHeight()},widget.frame}
                end
                -- Own the widget lifecycle. The native dismiss handler otherwise
                -- closes it after resuming the coroutine, duplicating cleanup.
                widget._dismissAndResend=function(self)
                    if not settled then self.dismiss_callback() end
                    return true
                end
                UI:show(widget)
                end
                watchdog=function()
                    if settled then return end
                    expired=true
                    -- Trapper installs this callback before yielding. It kills
                    -- the child and schedules collection, just like a user tap.
                    widget.dismiss_callback()
                end
                UI:scheduleIn(75,watchdog)
            end)
            if not setup then finish(failure('subprocess_unavailable')); return end
        end
        local ran, completed, result = pcall(trap.dismissableRunInSubprocess, trap,
            function() return T.execute(spec) end, widget or message)
        if expired then finish(failure('request_deadline'))
        elseif not ran then finish(failure('subprocess_error'))
        elseif not completed then finish(failure('cancelled'))
        elseif type(result) ~= 'table' then finish(failure('invalid_subprocess_result'))
        else finish(result) end
    end)
    if not wrapped or started == false then finish(failure('subprocess_error')) end
    return true
end
return T
