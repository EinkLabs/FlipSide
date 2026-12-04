-- Fast-tier identifiers extracted from KOAssistant 0.25.0 model_lists.lua (GPL-3.0).
-- Only IDs present in the FlipSide provider catalogue are used. No network fallback.
local F={}
local picks={
    anthropic="claude-haiku-5-5",
    openai="gpt-6-luna",
    deepseek="deepseek-flash",
    gemini="gemini-3.5-flash-lite",
    groq="openai/gpt-oss-20b",
    mistral="ministral-14b-latest",
    xai="grok-4.20-0309-non-reasoning",
    together="meta-llama/Llama-3.3-70B-Instruct-Turbo",
    fireworks="accounts/fireworks/models/deepseek-v4p1-flash",
    sambanova="gpt-oss-120b",
    qwen="qwen3.5-flash",
    kimi="kimi-k3",
    zai="glm-5-turbo",
    nvidia="nvidia/nemotron-3.5-bolt-e4b",
 }
function F.apiModel(provider,selected,enabled,key)
    if enabled~=true or type(selected)~='string' or selected=='' then return selected end
    if type(key)=='string' and key~='' then return require('flipside_ai_model_discovery').fastModel(provider,key,picks[provider],selected) end
    return picks[provider] or selected
end
function F.profile(p)
    if type(p)~='table' then return p end
    local out={}; for k,v in pairs(p) do out[k]=v end
    out.model=F.apiModel(p.provider,p.model,p.faster_models,p.key)
    return out
end
-- Subscription models are account-specific. Never select a slug not returned by
-- the official model-list endpoint, or reuse Codex authentication.
function F.subscriptionModel(selected,enabled,available)
    if enabled~=true or type(selected)~='string' or selected=='' then return selected end
    for _,candidate in ipairs({'gpt-6-luna','gpt-5.6-luna'}) do
        for _,m in ipairs(available or {}) do
            if m.id==candidate then return candidate end
        end
    end
    return selected
end
return F
