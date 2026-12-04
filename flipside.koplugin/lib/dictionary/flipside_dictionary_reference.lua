-- Read-only lexical evidence from native dictionary results. No UI, disk,
-- subprocess, network, saved meanings, or context/sense decisions here.
local M={}
local MAX_RESULTS, MAX_SCAN, MAX_TEXT, MAX_SNAPSHOTS=3,12,2048,8
-- Bound retained text (not total Lua heap overhead), and retain only raw
-- lexical evidence. Context rankings are always recomputed by the caller.
local MAX_BYTES, MAX_AGE = 32*1024, 30*60
local snapshots,order={},{}
local retained_bytes=0
local function remove(word)
    local entry=snapshots[word]
    if entry then retained_bytes=retained_bytes-entry.bytes; snapshots[word]=nil end
    for i=#order,1,-1 do if order[i]==word then table.remove(order,i) end end
end
local function touch(word)
    for i=#order,1,-1 do if order[i]==word then table.remove(order,i) end end
    order[#order+1]=word
end
local function prune(now)
    for i=#order,1,-1 do
        local word=order[i]; local entry=snapshots[word]
        if not entry or now<entry.captured or now-entry.captured>=MAX_AGE then remove(word) end
    end
end
local function bytesOf(word,refs)
    local bytes=#word
    for _,r in ipairs(refs) do
        for _,v in pairs(r) do if type(v)=='string' then bytes=bytes+#v end end
    end
    return bytes
end
-- For future dictionary configuration/lifecycle hooks. No persistent state.
function M.clear()
    snapshots,order={},{}; retained_bytes=0
end
local function clean(s,max)
    if type(s)~='string' or #s>max then return nil end
    s=s:gsub('%z',''):gsub('%s+',' '):match('^%s*(.-)%s*$')
    return s~='' and s or nil
end
local function textOf(r)
    local s=r.definition
    -- Skip unusually large entries rather than processing or truncating an
    -- arbitrary fragment of a sense or splitting a UTF-8 character.
    if type(s)~='string' or #s>8192 then return nil end
    if r.is_html or s:find('<[%a/]') then
        s=s:gsub('<!%-%-.-%-%->',' '):gsub('<[^>]*>',' ')
        s=s:gsub('&nbsp;',' '):gsub('&lt;','<'):gsub('&gt;','>')
            :gsub('&quot;','"'):gsub('&#39;',"'"):gsub('&amp;','&')
    end
    return clean(s,MAX_TEXT)
end
local function collect(results)
    local out,seen={},{}
    if type(results)~='table' then return out end
    for i=1,math.min(#results,MAX_SCAN) do
        local r=results[i]
        if type(r)=='table' and not r.no_result and not r.is_wiki then
            local word,dict,definition=clean(r.word,512),clean(r.dict,256),textOf(r)
            if word and dict and definition then
                local key=word..'\0'..definition
                if not seen[key] then
                    seen[key]=true
                    local lang=type(r.ifo_lang)=='table' and r.ifo_lang or {}
                    out[#out+1]={word=word,dictionary=dict,text=definition,
                        lang_in=clean(lang.lang_in,32),lang_out=clean(lang.lang_out,32)}
                    if #out==MAX_RESULTS then break end
                end
            end
        end
    end
    return out
end
function M.fromPopup(p,word)
    word=clean(word,512)
    -- Never attach a different lookup's results to the requested word. A
    -- result headword can differ (inflection/fuzzy match); retain it verbatim
    -- as evidence, NOT as a validated sense. Exclude Wikipedia/error popups.
    if not word or type(p)~='table' or p.is_wiki or p.no_result
        or clean(p.word,512)~=word then return {} end
    return collect(p.results)
end
function M.rememberPopup(p,word)
    local refs=M.fromPopup(p,word)
    if #refs==0 then return false end
    word=clean(word,512)
    local now=os.time()
    prune(now)
    local bytes=bytesOf(word,refs)
    remove(word)
    if bytes>MAX_BYTES then return false end
    while #order>=MAX_SNAPSHOTS or retained_bytes+bytes>MAX_BYTES do
        remove(order[1])
    end
    snapshots[word]={refs=refs,bytes=bytes,captured=now}
    retained_bytes=retained_bytes+bytes
    touch(word)
    return true
end
function M.get(word)
    local out={}
    word=clean(word,512)
    prune(os.time())
    local entry=word and snapshots[word]
    if not entry then return out end
    touch(word) -- LRU access; does not extend the capture's freshness.
    for i,r in ipairs(entry.refs) do
        local copy={}; for k,v in pairs(r) do copy[k]=v end
        out[i]=copy
    end
    return out
end
-- Candidate list only. A later non-blocking worker may use this to request
-- one enabled dictionary at a time. Never call rawSdcv on the UI thread.
function M.priorityNames(dictionary)
    local out,seen={},{}
    local names=type(dictionary)=='table' and dictionary.enabled_dict_names
    if type(names)~='table' then return out end
    for i=1,math.min(#names,64) do
        local n=clean(names[i],256)
        if n and not seen[n] then
            seen[n]=true;out[#out+1]=n
            if #out==2 then break end
        end
    end
    return out
end
-- Stage 06: conservative English evidence ranking, not a sense classifier.
-- Do not split dictionary entries on punctuation: abbreviation, examples,
-- nested numbering and stripped HTML make such splits unsafe. Preserve full
-- source entries and mark all candidates as unverified. Other languages retain
-- source order. No IO, new searches, prompt changes or persistent state.
local STOP={}
for w in ('a an the and or but of to in on at for by with from as is are was were be been being it its he she they them their his her we our you your i me my this that these those can could may might must will would shall should do does did have has had not no very more most some any all one two than then there here when where which who what how so if out up down'):gmatch('%S+') do STOP[w]=true end
local function words(s,limit)
    local set={}; local n=0
    for w in s:lower():gmatch('[a-z]+') do
        n=n+1; if n>limit then break end
        set[w]=true
    end
    return set
end
local function english(lang)
    if type(lang)~='string' then return false end
    lang=lang:lower():gsub('_','-')
    return lang=='en' or lang=='eng' or lang:match('^en%-[a-z]+$')~=nil
end
local function formScore(query,head)
    if query==head then return 2 end
    -- Conservative regular English inflections only; never infer a match
    -- between arbitrary fuzzy headwords or strip particles from phrases.
    if not head:match('^[a-z]+$') or #head<3 then return 0 end
    if query==head..'s' or query==head..'es' or query==head..'ed' or query==head..'ing' then return 1 end
    if head:sub(-1)=='e' and (query==head..'d' or query==head:sub(1,-2)..'ing') then return 1 end
    if head:match('[^aeiou]y$') and (query==head:sub(1,-2)..'ies' or query==head:sub(1,-2)..'ied') then return 1 end
    if head:match('[aeiou][b-df-hj-np-tv-z]$') and (query==head..head:sub(-1)..'ing' or query==head..head:sub(-1)..'ed') then return 1 end
    return 0
end
local POS={noun=true,verb=true,adjective=true,adverb=true,pronoun=true,preposition=true,conjunction=true,interjection=true}
local function leadingPOS(s)
    -- Explicit leading labels only, never infer from prose or ambiguous tags.
    local token=s:lower():match('^%s*[%(%[]?([a-z]+)[%s%.:%)%-]')
    if POS[token] then return token end
end
function M.rank(word,context,opts)
    local refs=M.get(word)
    opts=type(opts)=='table' and opts or {}
    context=type(context)=='table' and context or {}
    local mode=opts.mode
    local pos=POS[opts.pos] and opts.pos or nil
    -- Context can only rank evidence for the same query. A highlight may be
    -- a phrase distinct from the saved headword; do not reuse mismatched data.
    local query=(clean(word,512) or ''):lower()
    local target=(clean(context.target,512) or clean(context.word,512) or ''):lower()
    local usable=query~='' and (target==query or ((clean(context.word,512) or ''):lower()==query and target==''))
    local front=usable and clean(context.front,12000) or nil
    local hidden=usable and clean(context.hidden,12000) or nil
    -- English context ranking only with an explicit supported mode and
    -- known English dictionary languages. No guessing from unknown metadata.
    local use_context=mode=='Quick' or mode=='General' or mode=='Contextual'
    local primary=words(use_context and front or '',256)
    local secondary=words(use_context and hidden or '',256)
    local excluded=words(query,64)
    local scored={}
    for i,r in ipairs(refs) do
        local item={reference=r,index=i,verified=false,context_matches=0,hidden_matches=0,form_match=0,pos_match=0}
        if english(r.lang_in) and english(r.lang_out) and use_context and usable then
            local head=r.word:lower(); item.form_match=formScore(query,head)
            local headwords=words(head,64)
            local declared=leadingPOS(r.text)
            if pos and declared then item.pos_match=pos==declared and 1 or -1 end
            for token in pairs(words(r.text,256)) do
                if #token>=3 and not STOP[token] and not excluded[token] and not headwords[token] and not POS[token] then
                    if primary[token] then item.context_matches=item.context_matches+1
                    elseif secondary[token] then item.hidden_matches=item.hidden_matches+1 end
                end
            end
        end
        -- A candidate with an unknown/fuzzy headword cannot outrank an exact
        -- or regular inflected headword merely by sharing context words.
        item.score=item.form_match*100 + item.pos_match*20 + math.min(item.context_matches,8)*2 + math.min(item.hidden_matches,3)
        scored[#scored+1]=item
    end
    table.sort(scored,function(a,b) if a.score==b.score then return a.index<b.index end return a.score>b.score end)
    return scored
end
return M
