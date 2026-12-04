-- Local provenance, not a credential/profile snapshot. Never store prompts,
-- context, API keys, or raw responses here. Values are whitelisted scalars.
local M={}
local P=require('flipside_ai_preferences')
local X=require('flipside_ai_context')
local actions={generate=true,regenerate=true,add=true}
function M.clean(v)
    if type(v)~='table' or v.version~=1 or not actions[v.action]
        or not X.validLanguage(v.definition_language) then return nil end
    local out={version=1,action=v.action,definition_language=v.definition_language}
    for _,specs in ipairs({P.fields,P.advanced,{P.get('definition_translation_language')}}) do
        for _,spec in ipairs(specs) do
            if not P.valid(spec.field,v[spec.field]) then return nil end
            out[spec.field]=v[spec.field]
        end
    end
    if v.source=='api' or v.source=='subscription' then out.source=v.source end
    if out.source=='api' and type(v.provider)=='string' and require('flipside_ai_providers').get(v.provider) then out.provider=v.provider end
    if type(v.faster_models)=='boolean' then out.faster_models=v.faster_models end
    if type(v.model)=='string' and #v.model<=256 and v.model:match('^[%w][%w%._:/%-]*$') and not v.model:match('^sk[-_]') then out.model=v.model end
    if type(v.generated_at)=='number' and v.generated_at>=0 and v.generated_at<1e12 then out.generated_at=math.floor(v.generated_at) end
    if v.edited==true then out.edited=true end
    -- Requested CEFR is not an achieved level when bounded recovery falls back.
    if v.cefr_advisory==true then out.cefr_advisory=true end
    -- Batch receipts share the atomic meaning write; no credential or response data.
    if type(v.batch_job)=='string' and #v.batch_job<=96 and v.batch_job:match('^[%w_%-]+$')
        and type(v.batch_slot)=='number' and v.batch_slot%1==0 and v.batch_slot>=1 and v.batch_slot<=5 then
        out.batch_job=v.batch_job;out.batch_slot=v.batch_slot
    end
    return out
end
function M.capture(p,cfg,action)
    local v=P.normalize({},p)
    v.version=1; v.action=action; v.definition_language=p.definition_language
    if action=='add' then
        for _,spec in ipairs(P.advanced) do v[spec.field]=false end
        v.definition_part_of_speech=p.definition_part_of_speech~=false
        v.definition_examples=0
    end
    v.source=cfg.definition_source=='subscription' and 'subscription' or 'api'
    v.provider=cfg.provider; v.faster_models=cfg.faster_models==true
    return M.clean(v)
end
function M.complete(v,r,now)
    local out=M.clean(v); if not out then return nil end
    out.model=type(r)=='table' and r.model or nil
    out.generated_at=now or os.time()
    return M.clean(out)
end
function M.same(a,b)
    if not a or not b then return a==b end
    for k,v in pairs(a) do if k~='generated_at' and k~='action' and b[k]~=v then return false end end
    for k,v in pairs(b) do if k~='generated_at' and k~='action' and a[k]~=v then return false end end
    return true
end
return M
