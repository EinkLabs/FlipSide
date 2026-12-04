-- Endpoint data adapted from KOAssistant 0.25.0, koassistant/api/defaults.lua (GPL-3.0).
-- See docs/licenses/koassistant/NOTICE.txt. Model and provider settings are implemented in flipside_ai_config.lua.
local P = {}
local registry = {
    { id = "openai", name = "OpenAI", endpoint = "https://api.openai.com/v1/chat/completions", protocol = "chat_completions" },
    { id = "anthropic", name = "Anthropic (Claude)", endpoint = "https://api.anthropic.com/v1/messages", protocol = "anthropic" },
    { id = "gemini", name = "Google Gemini", endpoint = "https://generativelanguage.googleapis.com/v1beta/models", protocol = "gemini" },
    { id = "openrouter", name = "OpenRouter", endpoint = "https://openrouter.ai/api/v1/chat/completions", protocol = "chat_completions" },
    { id = "deepseek", name = "DeepSeek", endpoint = "https://api.deepseek.com/v1/chat/completions", protocol = "chat_completions" },
    { id = "groq", name = "Groq", endpoint = "https://api.groq.com/openai/v1/chat/completions", protocol = "chat_completions" },
    { id = "mistral", name = "Mistral", endpoint = "https://api.mistral.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "xai", name = "xAI (Grok)", endpoint = "https://api.x.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "requesty", name = "Requesty", endpoint = "https://router.requesty.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "qwen", name = "Qwen", endpoint = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions", protocol = "chat_completions" },
    { id = "kimi", name = "Kimi", endpoint = "https://api.moonshot.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "together", name = "Together AI", endpoint = "https://api.together.xyz/v1/chat/completions", protocol = "chat_completions" },
    { id = "fireworks", name = "Fireworks AI", endpoint = "https://api.fireworks.ai/inference/v1/chat/completions", protocol = "chat_completions" },
    { id = "sambanova", name = "SambaNova", endpoint = "https://api.sambanova.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "cerebras", name = "Cerebras", endpoint = "https://api.cerebras.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "minimax", name = "Minimax", endpoint = "https://api.minimax.io/v1/chat/completions", protocol = "chat_completions" },
    { id = "deepinfra", name = "DeepInfra", endpoint = "https://api.deepinfra.com/v1/openai/chat/completions", protocol = "chat_completions" },
    { id = "novita", name = "Novita", endpoint = "https://api.novita.ai/openai/chat/completions", protocol = "chat_completions" },
    { id = "hyperbolic", name = "Hyperbolic", endpoint = "https://api.hyperbolic.xyz/v1/chat/completions", protocol = "chat_completions" },
    { id = "nvidia", name = "NVIDIA", endpoint = "https://integrate.api.nvidia.com/v1/chat/completions", protocol = "chat_completions" },
    { id = "nebius", name = "Nebius", endpoint = "https://api.studio.nebius.com/v1/chat/completions", protocol = "chat_completions" },
    { id = "chutes", name = "Chutes", endpoint = "https://llm.chutes.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "featherless", name = "Featherless", endpoint = "https://api.featherless.ai/v1/chat/completions", protocol = "chat_completions" },
    { id = "vercel", name = "Vercel", endpoint = "https://ai-gateway.vercel.sh/v1/chat/completions", protocol = "chat_completions" },
    { id = "zai", name = "Z.ai", endpoint = "https://api.z.ai/api/paas/v4/chat/completions", protocol = "chat_completions" },
}
function P.list()
    local copy = {}
    for i, p in ipairs(registry) do
        local item = {}
        for k, v in pairs(p) do item[k] = v end
        copy[i] = item
    end
    return copy
end
function P.get(id)
    for _, p in ipairs(P.list()) do if p.id == id then return p end end
end
-- Subscription login is intentionally not enabled; no unofficial backend or token imported.
return P
