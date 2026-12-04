-- Exact snapshot of prior meanings for explicit manual append jobs only.
local M={}
local X=require('flipside_ai_context')
function M.clean(b)
    if type(b)~='table' then return nil end
    local ai=b.ai=='empty' and {} or b.ai;local native=b.native=='empty' and {} or b.native
    if type(ai)~='table' or type(native)~='table' then return nil end
    local out={ai={},native={}};local bytes=0
    if #ai+#native<1 or #ai+#native>128 then return nil end
    for i,r in ipairs(ai) do
        if type(r)~='table' or not X.validLanguage(r.language) or type(r.text)~='string' or #r.text>1800 or r.text=='' then return nil end
        bytes=bytes+#r.text;out.ai[i]={language=r.language,text=r.text}
    end
    for i,v in ipairs(native) do
        if type(v)~='string' or v=='' then return nil end
        bytes=bytes+#v;out.native[i]=v
    end
    if bytes>24000 then return nil end
    table.sort(out.ai,function(a,b) if a.language==b.language then return a.text<b.text end;return a.language<b.language end)
    table.sort(out.native)
    for i=2,#out.ai do local a,b=out.ai[i-1],out.ai[i];if a.language==b.language and a.text==b.text then return nil end end
    return out
end
function M.encode(b)
    return {ai=#b.ai>0 and b.ai or 'empty',native=#b.native>0 and b.native or 'empty'}
end
function M.sameNative(a,b)
    if type(a)~='table' or type(b)~='table' or #a~=#b then return false end
    for i,v in ipairs(a) do if v~=b[i] then return false end end
    return true
end
return M
