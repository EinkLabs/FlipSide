-- Stage 7.7: failure classification, safe journal metadata and bounded response recovery.
-- No direct requests, settings changes, or writes outside the queue.
local M={}
local function set(s) local t={};for v in s:gmatch('%S+') do t[v]=true end;return t end
local categories=set('authentication configuration permission quota rate_limit network tls timeout empty_response malformed_response truncated_response duplicate_meaning cefr constraint model_unavailable provider_overload provider_error invalid_prompt worker_error storage_error cancelled interrupted unknown')
local policies=set('pause retry_response retry_prompt retry_model retry_later manual none')
local stages=set('configuration prepare prompt start request response storage runner recovery')
local reasons=set('authentication quota rate_limit network_error request_deadline empty_response invalid_response invalid_definition duplicate_meaning storage_error worker_error cancelled interrupted unknown')
local details={
 ['Could not read the structured AI definition. Try Regenerate.']='structured_response',
 ['Could not read the new definition. Try Regenerate.']='structured_response',
 ['Missing general definition. Try Regenerate.']='missing_definition',
 ['Missing or invalid part of speech. Try Regenerate.']='invalid_part_of_speech',
 ['The response is too long. Try Regenerate.']='definition_too_long',
 ['The response contained extra fields. Try Regenerate.']='unexpected_fields',
 ['No new dictionary glosses. Try Regenerate.']='duplicate_definition',
 ['This definition is already saved. Try Regenerate.']='duplicate_definition',
 ['Quick vocabulary exceeds selected CEFR level. Try Regenerate.']='cefr_vocabulary',
 ['Definition vocabulary exceeds selected CEFR level. Try Regenerate.']='cefr_vocabulary',
 ['Quick vocabulary is not in the CEFR profile. Try Regenerate.']='cefr_unknown_vocabulary',
 ['Quick CEFR profile unavailable. Try Regenerate.']='cefr_profile_unavailable',
 ['Quick grammar exceeds selected CEFR level. Try Regenerate.']='cefr_grammar',
 ['Quick gloss repeats the target. Try Regenerate.']='target_repeated',
 ['Quick contextual part of speech mismatch. Try Regenerate.']='context_pos_mismatch',
 ['Contextual part of speech mismatch. Try Regenerate.']='context_pos_mismatch',
 ['Dictionary sense conflicts with context. Try Regenerate.']='dictionary_sense_mismatch',
 ['Definition repeats the target. Try Regenerate.']='target_repeated',
 ['No usable definition supplied. Try Regenerate.']='no_usable_definition',
 ['Conflicting lexical fields. Try Regenerate.']='conflicting_lexical_fields',
 ['Unusable linguistic field. Try Regenerate.']='unusable_linguistic_field',
 ['Saved context is too long.']='context_too_long',
 ['Invalid definition language.']='invalid_language',
}
for _,field in ipairs({'dictionary','part_of_speech','examples','synonyms','translation','pronunciation','usage_notes','collocations','antonyms','word_forms'}) do
 for label,code in pairs({['Unexpected field']='unexpected',['Missing field']='missing',['Invalid field']='invalid',['Incorrect count']='count'}) do
  details[label..' '..field..'. Try Regenerate.']=code..'_'..field
 end
end
local safeDetails={};for _,v in pairs(details) do safeDetails[v]=true end
local errors=set('subscription_not_configured subscription_not_connected subscription_model_missing session_expired refresh_expired oauth_invalid_grant invalid_key missing_api_key invalid_token_response invalid_provider invalid_model plan_permission_missing settings_invalid settings_unavailable settings_write_failed network_error tls_verification_failed ca_bundle_unavailable transport_unavailable request_deadline empty_response cancelled busy subprocess_unavailable subprocess_error invalid_subprocess_result start_exception invalid_prompt prompt_exception invalid_definition response_exception invalid_json incomplete_stream invalid_stream output_truncated provider_stopped response_too_large invalid_response http_error provider_error invalid_http_status invalid_request invalid_https_url invalid_request_body storage_error duplicate_meaning')
local function bounded(v,a,b) return type(v)=='number' and v==v and v>=a and v<=b and v%1==0 end
function M.clean(v)
 if type(v)~='table' or not categories[v.category] or not policies[v.policy] or not stages[v.stage] or not reasons[v.reason] then return nil end
 local out={category=v.category,policy=v.policy,stage=v.stage,reason=v.reason}
 if errors[v.error] then out.error=v.error end
 if safeDetails[v.detail] then out.detail=v.detail end
 if bounded(v.status,100,599) then out.status=v.status end
 if bounded(v.retry_after,0,604800) then out.retry_after=v.retry_after end
 if bounded(v.provider_attempts,1,100) then out.provider_attempts=v.provider_attempts end
 if v.first_meaning==true and v.reason=='invalid_definition' and v.stage=='response' and (v.category=='constraint' or v.category=='cefr' or v.category=='malformed_response' or v.category=='duplicate_meaning') then out.first_meaning=true end
 if v.next_fallback==true then out.next_fallback=true end
 if v.next_adaptive==true then out.next_adaptive=true end
 if v.fallback_required==true and out.next_fallback then out.fallback_required=true end
 return out
end
function M.classify(r,stage,detail)
 r=type(r)=='table' and r or {};local e,s=r.error,r.status
 -- Normalize only known internal strings; never store raw provider messages.
 if e=='Session renewal expired. Connect to ChatGPT again.' then e='session_expired'
 elseif e=='Connect to ChatGPT and choose a model in AI Define settings.' then e='subscription_not_configured'
 elseif e=='Another ChatGPT request is running.' then e='busy' end
 if r.oauth_error=='invalid_grant' then e='oauth_invalid_grant' end
 local d=details[detail];local c,p,w='unknown','manual','invalid_response'
 if stage=='storage' or stage=='prepare' then
  if e=='duplicate_meaning' then c,p,w='duplicate_meaning','retry_prompt','duplicate_meaning' else c,p,w='storage_error','pause','storage_error' end
 elseif e=='interrupted' then c,p,w='interrupted','none','interrupted'
 elseif e=='cancelled' then c,p,w='cancelled','pause','cancelled'
 elseif s==402 or r.quota=='zero' or r.quota=='daily' or r.quota=='spending' then c,p,w='quota','pause','quota'
 -- Keep legacy journal reason for replay and existing explicit retry policy;
 -- category and allowlisted error carry the precise diagnostic instead.
 elseif e=='missing_api_key' or e=='invalid_provider' or e=='subscription_not_configured' then c,p,w='configuration','pause','authentication'
 elseif e=='plan_permission_missing' or (s==403 and e~='oauth_invalid_grant') then c,p,w='permission','pause','authentication'
 elseif s==401 or e=='invalid_key' or e=='invalid_token_response' or e=='refresh_expired' or e=='session_expired' or e=='oauth_invalid_grant' or e=='subscription_not_connected' then c,p,w='authentication','pause','authentication'
 elseif e=='subscription_model_missing' then c,p,w='configuration','pause','authentication'
 elseif s==429 then c,p,w='rate_limit','retry_later','rate_limit'
 elseif e=='tls_verification_failed' or e=='ca_bundle_unavailable' then c,p,w='tls','pause','network_error'
 elseif e=='network_error' or e=='transport_unavailable' then c,p,w='network','pause','network_error'
 elseif e=='settings_invalid' or e=='settings_unavailable' or e=='settings_write_failed' then c,p,w='storage_error','pause','storage_error'
 elseif e=='invalid_model' or s==404 or (type(r.diagnostic)=='table' and r.diagnostic.model_access=='unsupported') then c,p,w='model_unavailable','retry_model','authentication'
 elseif e=='busy' or e=='subprocess_unavailable' or e=='subprocess_error' or e=='invalid_subprocess_result' or e=='start_exception' or stage=='runner' then c,p,w='worker_error','pause','worker_error'
 elseif e=='request_deadline' then c,p,w='timeout','retry_later','request_deadline'
 elseif s==503 or s==502 or s==504 or s==529 or r.provider_reason=='high_demand' then c,p,w='provider_overload','retry_later','invalid_response'
 elseif e=='empty_response' then c,p,w='empty_response','retry_response','empty_response'
 elseif e=='output_truncated' or e=='incomplete_stream' or e=='response_too_large' then c,p,w='truncated_response','retry_prompt','invalid_response'
 elseif stage=='prompt' then c,p,w='invalid_prompt','manual','invalid_response'
 elseif d=='duplicate_definition' or e=='duplicate_meaning' then c,p,w='duplicate_meaning','retry_prompt','duplicate_meaning'
 elseif d and d:match('^cefr_') then c,p,w='cefr','retry_prompt','invalid_definition'
 elseif stage=='response' then
  if d and d~='structured_response' then c,p,w='constraint','retry_prompt','invalid_definition' else c,p,w='malformed_response','retry_response','invalid_definition' end
 elseif e=='invalid_json' or e=='invalid_stream' or e=='invalid_response' then c,p,w='malformed_response','retry_response','invalid_response'
 elseif type(s)=='number' and s>=400 or e=='provider_error' or e=='provider_stopped' then c,p,w='provider_error','manual','invalid_response' end
 return M.clean({category=c,policy=p,stage=stages[stage] and stage or 'request',reason=w,error=e,detail=d,status=s,retry_after=type(r.retry_after)=='number' and math.ceil(r.retry_after) or nil,provider_attempts=r.attempts})
end
-- Global failures pause unless a specifically authorized model retry is planned.
-- Only recoverable failures get one final sweep. Never repeat hard account,
-- TLS, storage, configuration or rate-limit errors automatically.
local deferredCategories=set('empty_response malformed_response truncated_response duplicate_meaning cefr constraint network timeout provider_overload')
function M.canDefer(d)
 if type(d)~='table' then return false end
 if deferredCategories[d.category] then return true end
 return d.category=='provider_error' and (not d.status or d.status>=500)
end
function M.explicitAccessRetry(v)
 return type(v)=='table' and (v.category=='authentication' or v.category=='configuration' or v.category=='permission' or v.category=='rate_limit')
end
function M.accessWarning(v)
 if type(v)~='table' then return nil end
 if v.category=='configuration' or v.category=='permission' or v.category=='authentication' or v.category=='model_unavailable' then
  if v.error=='subscription_model_missing' then return 'subscription_model_missing' end
  if v.error=='session_expired' or v.error=='refresh_expired' or v.error=='oauth_invalid_grant' then return 'session_expired' end
  if v.error=='subscription_not_connected' then return 'subscription_not_connected' end
  return v.category
 end
end
-- Exact, allowlisted contention only; never infer busy from a generic worker error.
function M.isBusyFailure(v)
 return type(v)=='table' and v.category=='worker_error' and v.error=='busy'
    and (v.stage=='start' or v.stage=='request')
end
function M.shouldPause(v) return v.policy=='pause' or v.category=='rate_limit' or v.category=='model_unavailable' end
-- Two extra logical requests per slot. An authorized model fallback shares
-- this budget; authentication, transport, quota and storage never switch.
M.MAX_AUTO_RETRIES=2
-- Missing policy fields retain the behavior of legacy queues. The cap is per
-- slot, per round, and includes the initial request (not provider retries).
M.preferenceFields={'batch_auto_recovery','batch_final_retry','batch_max_attempts','batch_model_fallback','batch_adaptive_recovery'}
function M.validPreference(field,value)
 if field=='batch_max_attempts' then return bounded(value,1,4) end
 for _,name in ipairs(M.preferenceFields) do
  if field==name then return type(value)=='boolean' end
 end
 return false
end
function M.attemptLimit(p)
 return p and M.validPreference('batch_max_attempts',p.batch_max_attempts) and p.batch_max_attempts or 4
end
function M.automaticEnabled(p) return not p or p.batch_auto_recovery~=false end
function M.finalEnabled(p) return M.automaticEnabled(p) and (not p or p.batch_final_retry~=false) end
local responseRetry=set('empty_response malformed_response truncated_response duplicate_meaning constraint cefr')
-- Configuration Lock: adaptive recovery changes the prompt, never the schema.
-- Keep the journal flag for old queues and the explicitly authorized fourth try.
local adaptiveCategories=set('cefr constraint empty_response malformed_response truncated_response')
function M.effectiveSettings(p,d,action)
 local out={};for k,v in pairs(p) do out[k]=v end
 return out,false
end
function M.canRetry(d,used,p,action)
 if type(d)~='table' or not M.automaticEnabled(p) or not bounded(used,0,M.attemptLimit(p)-2) then return false end
 if d.next_adaptive then
  if used~=M.MAX_AUTO_RETRIES or not p or p.batch_adaptive_recovery~=true or not adaptiveCategories[d.category] or not responseRetry[d.category] or (d.policy~='retry_prompt' and d.policy~='retry_response') then return false end
  return true
 end
 return bounded(used,0,M.MAX_AUTO_RETRIES-1) and
    ((responseRetry[d.category]==true and (d.policy=='retry_prompt' or d.policy=='retry_response'))
    or (d.category=='model_unavailable' and d.policy=='retry_model' and d.next_fallback==true and d.fallback_required==true))
end
-- Only the configured model and the existing fast model are eligible. No
-- guessing from the static catalogue, no cross-provider key use or cost claims.
function M.apiAlternative(profile)
 if type(profile)~='table' or type(profile.model)~='string' or profile.model=='' then return nil end
 local F=require('flipside_ai_fast')
 local fast=F.apiModel(profile.provider,profile.model,true,profile.key)
 if fast==profile.model then return nil end
 local primary=F.apiModel(profile.provider,profile.model,profile.faster_models,profile.key)
 return primary==fast and profile.model or fast
end
function M.canSwitch(cfg,p)
 if not M.automaticEnabled(p) or p.batch_model_fallback~=true then return false end
 if cfg.definition_source=='subscription' then
  local ok,D=pcall(require,'device');return ok and not (D.isKindle and D:isKindle())
 end
 local C=require('flipside_ai_config')
 return type(cfg.profiles)=='table' and M.apiAlternative(C.profile(cfg))~=nil
end
-- Persist the next route, not secrets, raw model errors or provider response.
-- After switching, stay on the alternative for that slot. No ping-pong.
function M.planRetry(d,used,previous,canSwitch,p,action)
 if not M.automaticEnabled(p) or not bounded(used,0,M.attemptLimit(p)-2) then return false end
 local switched=previous and previous.next_fallback==true and previous.fallback_required==true
 if used==M.MAX_AUTO_RETRIES and p and p.batch_adaptive_recovery==true and adaptiveCategories[d.category] then
  d.next_adaptive=true
  if not M.canRetry(d,used,p,action) then d.next_adaptive=nil;return false end
  if switched then d.next_fallback=true;d.fallback_required=previous.fallback_required==true or nil end
  return true
 end
 if not bounded(used,0,M.MAX_AUTO_RETRIES-1) then return false end
 if d.category=='model_unavailable' then
  if not canSwitch or switched then return false end
  d.next_fallback=true;d.fallback_required=true
 elseif M.canRetry(d,used,p,action) then
  if switched then
   d.next_fallback=true;d.fallback_required=previous and previous.fallback_required==true or nil
  end
 else return false end
 return M.canRetry(d,used,p,action)
end
-- Linguistic rejection is not a transport/storage failure. Only explicit,
-- known content checks qualify; malformed responses and real errors remain
-- on the existing technical recovery route.
function M.isLinguisticBlock(d)
 return type(d)=='table' and (d.category=='duplicate_meaning' or d.category=='cefr'
    or (d.category=='constraint' and (d.detail=='context_pos_mismatch' or d.detail=='target_repeated' or d.detail=='invalid_part_of_speech' or d.detail=='dictionary_sense_mismatch' or d.detail=='no_usable_definition' or d.detail=='conflicting_lexical_fields' or d.detail=='unusable_linguistic_field')))
end
-- Only successfully received but rejected first definitions qualify. Transport
-- errors, parser exceptions and already-populated/add-only jobs stay separate.
function M.protectFirst(d,task,parsed,raw)
 if not parsed or type(task)~='table' or task.slot~=1 or task.action~='generate' or type(d)~='table' or d.stage~='response' then return false end
 if not (d.category=='constraint' or d.category=='cefr' or d.category=='malformed_response' or d.category=='duplicate_meaning') then return false end
 if d.category=='malformed_response' and not require('flipside_ai_response').missingFirst(raw,task.context.target) then return false end
 d.reason='invalid_definition';d.first_meaning=true
 return true
end
function M.isFirstBlock(d)
 return type(d)=='table' and d.first_meaning==true and M.clean(d) and M.clean(d).first_meaning==true
end
function M.planBlockRetry(d,used,p,action)
 if not M.isLinguisticBlock(d) and not M.isFirstBlock(d) then return false end
 -- Do not inherit a previous model switch or loosen any constraints.
 d.next_fallback=nil;d.fallback_required=nil;d.next_adaptive=nil
 return M.canRetry(d,used,p,action)
end
-- Account-listed candidates only. If no distinct alternative exists, keep the
-- original model for response retries, but never repeat an unavailable model.
function M.subscriptionAlternative(selected,fast,available)
 local F=require('flipside_ai_fast')
 local quick=F.subscriptionModel(selected,true,available)
 if quick==selected then return nil end
 if not fast then return quick end
 for _,m in ipairs(available or {}) do if m.id==selected then return selected end end
end
function M.retryPrompt(prompt,d,context,prefs,prior,attempt,cefrWords)
 if type(prompt)~='string' or type(d)~='table' or not responseRetry[d.category] then return prompt end
 local common='\nRETRY: Return exactly one complete JSON object matching the schema in this request and exact target. No markdown or commentary. Preserve the requested language, level, contextual sense and fields.'
 local guidance={duplicate_meaning=' Identify which information the saved definitions already explain. Choose one missing useful aspect of the same sense to give a genuinely different explanation (function, distinguishing feature, typical use or a genuinely new equivalent for Quick). Do not merely replace synonyms, reorder words or invent a sense.',truncated_response=' Keep values concise within the requested constraints and close the JSON object.',constraint=' Check required fields, field types and requested counts carefully.',cefr=' Check the requested vocabulary and grammar level without changing the sense.'}
 local extra=common..(guidance[d.category] or '')
 if d.detail=='context_pos_mismatch' or d.detail=='dictionary_sense_mismatch' then extra=extra..' Recheck the grammatical function in the original sentence and the contextual sense; do not substitute a different part of speech or a dictionary sense that does not fit.' end
 if d.detail=='dictionary_sense_mismatch' then extra=extra..' Match the target and sentence against the relevant reference sense, not the first dictionary entry.' end
 if d.detail=='no_usable_definition' or d.detail=='target_repeated' then extra=extra..' Provide an actual plain-language definition, not a status message or the target itself.' end
 if d.detail=='conflicting_lexical_fields' then extra=extra..' Recheck synonyms and antonyms for the selected sense: never repeat the target, mix synonyms with opposites, or include associated terms as substitutes. Use ["none"] alone if no valid lexical items exist. Preserve all requested fields.' end
 if d.detail=='unusable_linguistic_field' then extra=extra..' Supply the requested actual translation or IPA of the target as appropriate, not a status message. Preserve all requested fields.' end
 if M.isFirstBlock(d) then extra=extra..' The card has no saved definition. Provide a usable first definition of the exact target in the requested mode; do not return an empty definition, refusal, status message or unrelated sense. Prefer a simple accurate explanation if uncertain; never invent facts or change the requested fields.' end
 if d.next_adaptive then extra=extra..' Reconsider the exact sense and check each required field before answering. Keep the original schema, CEFR, examples and language unchanged. Never invent a sense or omit required fields.' end
 if #prompt+#extra<=32768 then
  local result=prompt..extra
  if d.category=='cefr' then
   local level=type(prefs)=='table' and prefs.definition_cefr
   local valid={A1=true,A2=true,B1=true,B2=true,C1=true,C2=true}
   local addition='\nCEFR RECOVERY: Rewrite the definition, examples, usage notes, synonyms, antonyms and collocations with common simpler words, preserving the exact sense and requested fields. Keep the studied word in examples. For lexical lists without a genuine suitable entry, use ["none"] alone as the schema marker; do not replace it with prose or invent an entry. Explain grammar in everyday words instead of technical terms where possible. Do not change the requested level.'
   if valid[level] then addition=addition..' Maximum learner vocabulary level: '..level..'.' end
   if level=='A1' then addition=addition..' Use short basic phrases and simple active clauses. Prefer a familiar noun plus an everyday description instead of a difficult synonym or passive wording. Keep each Quick equivalent short.' end
   if type(prefs)=='table' and prefs.manual_single_quick then
    addition=addition..' Keep every requested example, but use short everyday sentences with common verbs and no unnecessary names, specialist terms or literary descriptions. Use the original target in examples; do not simplify it. Do not repeat rejected words elsewhere in the response. Keep the definition accurate and complete.'
   end
   local words,seen={},{}
   if type(cefrWords)=='table' then
    for _,w in ipairs(cefrWords) do
     if #words>=12 then break end
     if type(w)=='string' and #w<=64 and w:match('^[a-z]+$') and not seen[w] then words[#words+1]=w;seen[w]=true end
    end
   end
   if #words>0 then
    local label=prefs.manual_single_quick and d.detail=='cefr_unknown_vocabulary' and ' Replace these unclassified words with accurate common wording: ' or ' Replace these above-level words with accurate simpler wording: '
    addition=addition..label..table.concat(words,', ')..'.'
   end
   if #result+#addition<=32768 then result=result..addition end
  end
  if d.category=='duplicate_meaning' and type(context)=='table' and type(prefs)=='table' then
   local focus=require('flipside_ai_definition_only').recoveryFocus(context.target,prior,prefs.definition_language,prefs.manual_single_quick and 'General' or prefs.definition_type,attempt)
   if focus then
    local addition='\nTARGETED DIVERSITY RECOVERY: '..focus
    if #result+#addition<=32768 then result=result..addition end
   end
  end
  if type(prefs)=='table' then
   local contract=require('flipside_ai_response').modeContract(prefs.definition_type,prefs.definition_language,prefs.manual_single_quick)
   if #result+#contract<=32768 then result=result..'\n'..contract end
  end
  return result
 end
 -- Never truncate the original source/schema to add retry instructions.
 return prompt
end
-- Stage 08: evidence is advisory, never a certified sense or a direct save.
-- Reuse only cached results for the exact target; no native lookup or extra
-- network request. A missing/expired cache must not disrupt ordinary recovery.
function M.dictionaryPrompt(prompt,d,context,prefs)
 if type(prompt)~='string' or type(context)~='table' or type(context.target)~='string'
     or context.target=='' or not (M.isLinguisticBlock(d) or M.isFirstBlock(d)) then return prompt end
 return require('flipside_ai_context').dictionaryEvidence(prompt,context,prefs)
end
return M
