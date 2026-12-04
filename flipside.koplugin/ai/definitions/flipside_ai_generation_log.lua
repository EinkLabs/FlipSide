-- AI Define diagnostic only: never serialize prompts, responses, keys or raw exceptions.
local M={}
local function set(s) local t={}; for k in s:gmatch('%S+') do t[k]=true end; return t end
local codes=set[[subscription_not_connected subscription_model_missing invalid_callback device_expired invalid_device_response bad_callback identity_validation_failed refresh_expired jwks_unavailable busy subprocess_unavailable subprocess_error invalid_subprocess_result request_deadline invalid_request invalid_https_url invalid_request_body invalid_provider invalid_model missing_api_key invalid_key ca_bundle_unavailable tls_verification_failed network_error transport_unavailable invalid_http_status http_error invalid_json incomplete_stream invalid_stream output_truncated provider_stopped empty_response settings_invalid settings_unavailable settings_write_failed response_too_large invalid_response provider_error invalid_token_response token_exchange_failed plan_permission_missing invalid_definition response_exception invalid_prompt prompt_exception saved_definitions_unavailable layout_failed start_exception storage_error duplicate_meaning]]
local reasons={['No new dictionary glosses. Try Regenerate.']='duplicate_dictionary_glosses',['Could not read the structured AI definition. Try Regenerate.']='invalid_structured_response', ['Missing general definition. Try Regenerate.']='missing_general_definition', ['Missing or invalid part of speech. Try Regenerate.']='invalid_part_of_speech', ['The response is too long. Try Regenerate.']='definition_too_long', ['Could not read the new definition. Try Regenerate.']='invalid_additional_definition', ['The response contained extra fields. Try Regenerate.']='unexpected_fields', ['This definition is already saved. Try Regenerate.']='duplicate_definition', ['Saved context is too long.']='context_too_long', ['Invalid definition language.']='invalid_language', ['Another ChatGPT request is running.']='busy', ['Connect to ChatGPT and choose a model in AI Define settings.']='subscription_not_configured', ['Session renewal expired. Connect to ChatGPT again.']='session_expired'}
reasons['Quick vocabulary exceeds selected CEFR level. Try Regenerate.']='quick_cefr_vocabulary_above_level'
reasons['Quick vocabulary is not in the CEFR profile. Try Regenerate.']='quick_cefr_unknown_vocabulary'
reasons['Quick grammar exceeds selected CEFR level. Try Regenerate.']='quick_cefr_grammar_above_level'
reasons['Quick gloss repeats the target. Try Regenerate.']='quick_cefr_target_repeated'
reasons['Quick contextual part of speech mismatch. Try Regenerate.']='quick_context_pos_mismatch'
-- Only these predeclared diagnostic strings are accepted; never log model text.
for _,key in ipairs({'dictionary','part_of_speech','examples','synonyms','translation','pronunciation','usage_notes','collocations','antonyms','word_forms'}) do
    for label,code in pairs({['Unexpected field']='unexpected_field',['Missing field']='missing_field',['Invalid field']='invalid_field',['Incorrect count']='incorrect_count'}) do
        reasons[label..' '..key..'. Try Regenerate.']=code..'_'..key
    end
end
local enums={quota=set('zero daily minute spending unknown'),provider_status=set('UNAVAILABLE'),provider_reason=set('high_demand'),oauth_error=set('invalid_grant invalid_client invalid_request unauthorized_client unsupported_grant_type invalid_scope access_denied'),network_stage=set('connect tls send receive'),network_kind=set('timeout dns refused unreachable closed family unknown'),network_family=set('ipv4 ipv6 IPv4 IPv6'),cause=codes,reason=set('high_demand'),model_access=set('confirmed unsupported unverified')}
local function code(s) return type(s)=='string' and (codes[s] and s or reasons[s]) or nil end
local function add(parts,k,v)
    if type(v)=='number' and v==v and v>=0 and v<100000000 then parts[#parts+1]=k..'='..tostring(v)
    elseif type(v)=='string' and enums[k] and enums[k][v] then parts[#parts+1]=k..'='..v end
end
function M.record(stage,r,reason,cfg,only,started)
    local ok,result=pcall(function()
        r=type(r)=='table' and r or {}; cfg=type(cfg)=='table' and cfg or {}
        local stages=set('configuration storage prompt layout request response start')
        local fields={'FlipSide AI Define FAILED','stage='..(stages[stage] and stage or 'unknown'),'error='..(code(r.error) or 'unclassified_error')}
        if reasons[reason] then fields[#fields+1]='detail='..reasons[reason] end
        fields[#fields+1]='source='..(cfg.definition_source=='subscription' and 'subscription' or 'api')
        fields[#fields+1]='mode='..(only and 'definition_only' or 'full')
        if type(started)=='number' then add(fields,'elapsed_seconds',math.max(0,os.time()-started)) end
        for _,k in ipairs({'status','attempts','retry_after','quota','provider_status','provider_reason','oauth_error','network_stage','network_kind','network_family','cause'}) do add(fields,k,r[k]) end
        if type(r.diagnostic)=='table' then for _,k in ipairs({'native_status','compat_status','json_status','model_status','attempts','reason','model_access'}) do add(fields,k,r.diagnostic[k]) end end
        local line=table.concat(fields,' | ')
        local have,logger=pcall(require,'logger'); if have and logger and logger.err then pcall(logger.err,line) end
        local path=require('datastorage'):getSettingsDir()..'/flipside_ai_crash.log'
        local old=io.open(path,'rb'); if old then local size=old:seek('end'); old:close(); if size and size>=131072 then os.rename(path,path..'.1') end end
        local f=assert(io.open(path,'ab')); local written=f:write(os.date('%Y-%m-%d %H:%M:%S')..' '..line..'\n'); local closed=f:close(); return written~=nil and closed~=nil
    end)
    if not ok or not result then
        local have,logger=pcall(require,'logger'); if have and logger and logger.err then pcall(logger.err,'FlipSide AI Define: diagnostic file write failed') end
    end
    return ok and result==true
end
return M
