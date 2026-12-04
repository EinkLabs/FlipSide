-- Independent adapters for the three API formats used by the provider catalogue.
-- Wire formats informed by KOAssistant 0.25.0, api/{openai,openai_compatible,anthropic,gemini}.lua.
local P=require('flipside_ai_providers')
local C=require('flipside_ai_config')
local A={}
local F=require('flipside_ai_fast')
local function fail(kind,status) return {ok=false,error=kind,status=status} end
local function text(s) if type(s)=='string' then local t=s:match('^%s*(.-)%s*$'); if t~='' then return t end end end
local function modelPath(model) return (model:gsub('^models/',''):gsub('[^%w%._%-]',function(c) return string.format('%%%02X',c:byte()) end)) end
function A.build(profile,prompt,groupedMeanings)
    if type(profile)~='table' or type(prompt)~='string' or #prompt==0 or #prompt>32768 then return nil,'invalid_request' end
    local p=P.get(profile.provider); if not p then return nil,'invalid_provider' end
    if not C.validModel(profile.model) then return nil,'invalid_model' end
    if not C.validKey(profile.key) or profile.key=='' then return nil,'missing_api_key' end
    local spec={url=p.endpoint,headers={},body={}}
    local b,h=spec.body,spec.headers
    -- No temperature, tool calls, history, or automatic retry. Reasoning models may need a larger output budget.
    local max=2048
    if type(groupedMeanings)=='number' and groupedMeanings>=2 and groupedMeanings<=5 and (p.id=='openai' or p.protocol=='anthropic') then max=4096 end
    if p.protocol=='anthropic' then
        h['x-api-key']=profile.key; h['anthropic-version']='2023-06-01'
        b.model=profile.model; b.max_tokens=max; b.messages={{role='user',content=prompt}}; b.stream=false
    elseif p.protocol=='gemini' then
        if not profile.model:gsub('^models/',''):match('^[%w][%w%._%-]*$') then return nil,'invalid_model' end
        spec.url=p.endpoint..'/'..modelPath(profile.model)..':streamGenerateContent?alt=sse'
        spec.format='gemini_sse'
        spec.timeout=120
        h['x-goog-api-key']=profile.key
        b.contents={{role='user',parts={{text=prompt}}}}
        -- KOAssistant model_constraints.lua: these four IDs accept LOW, not MINIMAL.
        -- Keep successful models and unknown/custom IDs on their existing defaults.
        local model=profile.model:gsub('^models/','')
        if model=='gemini-3.8-flash' then
            -- Match the upstream Quick Define request's reasoning fields and default
            -- output ceiling (KOAssistant 0.25.0 gemini.lua + model_constraints.lua).
            -- Thought summaries are buffered and discarded, never displayed.
            b.generationConfig={thinkingConfig={thinkingLevel='LOW',includeThoughts=true},maxOutputTokens=32768}
            b.system_instruction={parts={{text='Provide concise dictionary definitions in the requested language. Keep the headword in its original language. Follow the requested format without additional commentary.'}}}
        elseif model=='gemini-4-carbon' or model=='gemini-4-hydrogen' or model=='gemini-4-argon' then
            b.generationConfig={thinkingConfig={thinkingLevel='LOW'},maxOutputTokens=16384}
        end
    else
        h.authorization='Bearer '..profile.key
        b.model=profile.model; b.messages={{role='user',content=prompt}}; b.stream=false
        -- Same model-family distinction as KOAssistant's model_constraints.lua.
        local m=profile.model
        if p.id=='openai' and (m:match('^gpt%-[5-9]') or m:match('^o%d') or m:match('^gpt%-4%.1')) then
            b.max_completion_tokens=max
        else b.max_tokens=max end
    end
    return spec,p.protocol
end
local function add(parts,s) if text(s) then parts[#parts+1]=s end end
function A.parse(protocol,data)
    if type(data)~='table' then return fail('invalid_response') end
    if data.error then return fail('provider_error') end
    local parts={}
    if protocol=='anthropic' then
        if data.stop_reason=='max_tokens' then return fail('output_truncated') end
        if data.stop_reason~='end_turn' and data.stop_reason~='stop_sequence' then return fail('provider_stopped') end
        for _,block in ipairs(type(data.content)=='table' and data.content or {}) do
            if type(block)=='table' and block.type=='text' then add(parts,block.text) end
        end
    elseif protocol=='gemini' then
        local candidate=type(data.candidates)=='table' and data.candidates[1]
        if type(candidate)~='table' then return fail(data.promptFeedback and 'provider_stopped' or 'empty_response') end
        if candidate.finishReason=='MAX_TOKENS' then return fail('output_truncated') end
        if candidate.finishReason~='STOP' then return fail('provider_stopped') end
        local content=candidate.content
        for _,part in ipairs(type(content)=='table' and type(content.parts)=='table' and content.parts or {}) do
            if type(part)=='table' and part.thought~=true then add(parts,part.text) end
        end
    else
        local choice=type(data.choices)=='table' and data.choices[1]
        if type(choice)~='table' then return fail('empty_response') end
        if choice.finish_reason=='length' or choice.finish_reason=='model_length' then return fail('output_truncated') end
        local reason=choice.finish_reason
        if reason and reason~='stop' and reason~='eos' and reason~='eos_token' then return fail('provider_stopped') end
        local message=choice.message
        if type(message)~='table' then return fail('invalid_response') end
        if text(message.refusal) then return fail('provider_stopped') end
        if type(message.content)=='string' then add(parts,message.content)
        elseif type(message.content)=='table' then
            for _,block in ipairs(message.content) do if type(block)=='table' and (block.type=='text' or block.type=='output_text') then add(parts,block.text) end end
        end
    end
    local answer=text(table.concat(parts,'\n'))
    if not answer then return fail('empty_response') end
    if #answer>16384 then return fail('response_too_large') end
    return {ok=true,text=answer}
end
local function dispatch(spec,protocol,callback,inline)
    return require('flipside_ai_transport').start(spec,function(r)
        if not r.ok then callback({ok=false,error=r.error,status=r.status,provider_status=r.provider_status,attempts=r.attempts,diagnostic=r.diagnostic,quota=r.quota,retry_after=r.retry_after,audit=r.audit,cause=r.cause,network_stage=r.network_stage,network_kind=r.network_kind,network_family=r.network_family,oauth_error=r.oauth_error,provider_reason=r.provider_reason}); return end
        local ok,result=pcall(A.parse,r.response_protocol or protocol,r.data)
        result=ok and result or fail('invalid_response')
        result.audit=r.audit
        if spec.audit and result.ok then
            local key=spec.headers['x-goog-api-key']
            if key and key~='' and result.text:find(key,1,true) then result.text='[Response withheld: credential echoed by provider]' end
        end
        callback(result)
    end,inline)
end
function A.generate(profile,prompt,callback,inline)
    if type(callback)~='function' then return false,'invalid_callback' end
    local spec,protocol=A.build(F.profile(profile),prompt,inline and inline.grouped_meanings)
    if not spec then return false,protocol end
    return dispatch(spec,protocol,callback,inline)
end
local diagnostic_prompt='Define "dusty"\n\nWrite entirely in English. Only the headword stays in original language.\n\nDusty, part of speech — definition\n\nContext: The old shelf was dusty.\n\nOne line only. No etymology, no synonyms. No headers.'
function A.isDiagnosticModel(profile)
    return type(profile)=='table' and profile.provider=='gemini' and type(profile.model)=='string' and profile.model:gsub('^models/','')=='gemini-3.8-flash'
end
function A.test(profile,callback)
    profile=F.profile(profile)
    if A.isDiagnosticModel(profile) then
        return A.generate(profile,diagnostic_prompt,callback)
    end
    return A.generate(profile,'Define the English adjective "dusty" in simple English. Return only one brief dictionary definition, no markdown.',callback)
end
-- A/B diagnostic: one request per manual confirmation, no retries or lookup.
-- Same synthetic prompt, system instruction, model and key in all four cells.
-- Change only generationConfig presence and/or the native streaming endpoint.
local variants={
    A={label='A: Quick Define parameters / SSE'},
    B={label='B: Server defaults / SSE',defaults=true},
    C={label='C: Quick Define parameters / JSON',json=true},
    D={label='D: Server defaults / JSON',defaults=true,json=true},
}
function A.diagnosticVariants()
    local rows={}
    for _,id in ipairs({'A','B','C','D'}) do rows[#rows+1]={id=id,text=variants[id].label} end
    return rows
end
function A.buildDiagnostic(profile,mode)
    local variant=variants[mode]
    if not variant or not A.isDiagnosticModel(profile) then return nil,'invalid_request' end
    local spec,protocol=A.build(profile,diagnostic_prompt)
    if not spec then return nil,protocol end
    if variant.defaults then spec.body.generationConfig=nil end
    if variant.json then
        spec.url=spec.url:gsub(':streamGenerateContent%?alt=sse$',':generateContent')
        spec.format=nil
    end
    spec.audit=true
    return spec,protocol
end
function A.diagnose(profile,mode,callback)
    if type(callback)~='function' then return false,'invalid_callback' end
    local spec,protocol=A.buildDiagnostic(profile,mode)
    if not spec then return false,protocol end
    return dispatch(spec,protocol,callback)
end
function A.auditMessage(mode,r)
    local variant=variants[mode]
    if not variant then return 'Invalid diagnostic mode.' end
    local a=type(r.audit)=='table' and r.audit or {}
    local lines={variant.label,'Requested: gemini-3.8-flash',
        'Native v1beta; x-goog-api-key; TLS required',
        variant.defaults and 'Generation parameters: omitted' or 'LOW; thoughts on; max 32768',
        'HTTP: '..tostring(a.status or r.status or 'no response')}
    if type(a.elapsed)=='number' then lines[#lines+1]='Network time: '..a.elapsed..' s' end
    if a.model_conflict then lines[#lines+1]='Reported model: inconsistent in stream'
    else lines[#lines+1]='Reported model: '..(a.model_version or 'not returned') end
    if a.service_tier then lines[#lines+1]='Service tier: '..a.service_tier end
    if a.request_id then lines[#lines+1]=(a.request_id_header or 'Request ID')..': '..a.request_id end
    if a.response_id then lines[#lines+1]='Response ID: '..a.response_id end
    if r.ok then lines[#lines+1]='Definition: '..r.text
    else lines[#lines+1]=A.message(r.error,r.status,r.provider_status,r.attempts,r.diagnostic,r.quota,r.retry_after) end
    return table.concat(lines,'\n')
end
local messages={request_deadline='Gemini did not finish within the 75-second total limit. The request was stopped. No model or key was changed. Try again or choose another model.',incomplete_stream='Gemini returned an incomplete stream. No definition was saved.', invalid_stream='Gemini returned an invalid response stream.', invalid_provider='Choose a provider.', invalid_model='Enter a valid model ID.', missing_api_key='Enter the API key for this provider.', invalid_key='Invalid API key.', busy='Another AI request is running.', cancelled='Request cancelled.', ca_bundle_unavailable='No trusted certificate bundle found on this device.', tls_verification_failed='Secure connection could not be verified.', network_error='Could not reach the provider. Check your connection.', transport_unavailable='Secure network transport unavailable.', subprocess_unavailable='Cancellable subprocess unavailable.', output_truncated='The model reached its output limit. Choose a faster or non-reasoning model.', provider_stopped='The provider stopped the answer.', empty_response='The provider returned no definition.', settings_invalid='Local AI settings could not be read.', settings_unavailable='Local AI settings unavailable.', settings_write_failed='Could not save local AI settings.', response_too_large='Provider response is too large.'}
local function quotaMessage(q,delay)
    local labels={zero='Google reports a quota of zero for this model/project.', daily='Daily quota reached.', minute='Per-minute quota reached.', spending='Google reports a spending limit.', unknown='Google returned a rate or quota limit; exact limit not identified.'}
    local msg=labels[q] or labels.unknown
    if type(delay)=='number' then msg=msg..'\nProvider retry hint: '..math.ceil(delay)..' s.' end
    return msg
end
function A.message(kind,status,provider_status,attempts,diagnostic,quota,retry_after)
    if type(diagnostic)=='table' then
        local function httpCode(n) return type(n)=='number' and tostring(n) or 'no HTTP response' end
        local summary='Gemini generation failed.\nNative streaming: '..httpCode(diagnostic.native_status)
        if diagnostic.compat_status then summary=summary..'\nCompatibility API: '..httpCode(diagnostic.compat_status) end
        if diagnostic.json_status then summary=summary..'\nNative JSON'..(diagnostic.json_defaults and ' (server defaults)' or '')..': '..httpCode(diagnostic.json_status) end
        if diagnostic.attempts then summary=summary..'\nGeneration attempts: '..diagnostic.attempts end
        if diagnostic.model_status then summary=summary..'\nModel lookup: HTTP '..httpCode(diagnostic.model_status) end
        if diagnostic.model_access=='confirmed' then summary=summary..' (model found; generateContent listed).'
        elseif diagnostic.model_access=='unsupported' then summary=summary..' (generation not listed).'
        elseif diagnostic.model_access=='unverified' then summary=summary..' (not verified).' end
        if status==429 then summary=summary..'\n'..quotaMessage(quota,retry_after)
        elseif type(retry_after)=='number' then summary=summary..'\nProvider retry hint: '..math.ceil(retry_after)..' s.' end
        if status==503 and diagnostic.reason=='high_demand' then summary=summary..'\nGoogle reports high demand or overload.' end
        return summary..'\nModel and API key unchanged.'
    end
    if kind=='http_error' then
        local s=tonumber(status)
        if s==401 or s==403 then return 'Authentication or model access refused (HTTP '..s..').' end
        if s==503 then
            local detail=provider_status=='UNAVAILABLE' and 'Google returned UNAVAILABLE.' or 'The service returned HTTP 503.'
            if attempts==2 then detail=detail..' Both Gemini request modes were tried.' end
            if type(retry_after)=='number' then detail=detail..' Retry hint: '..math.ceil(retry_after)..' s.' end
            return detail..' Try again later; your model and API key have not been changed.'
        end
        if s==429 then return 'Rate limit or quota exceeded (HTTP 429).'..(quota and ('\n'..quotaMessage(quota,retry_after)) or '') end
        if s==400 or s==404 then return 'Request or model not accepted (HTTP '..s..'). Check the model ID and provider.' end
        return 'Provider request failed (HTTP '..tostring(s or '?')..').'
    end
    return messages[kind] or 'AI request failed. Check the configuration and try again.'
end
return A
