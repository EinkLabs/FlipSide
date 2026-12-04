-- Contextual definitions; exact-context cloud revisions, no credentials or SRS data.
local M={}
local Meta=require('flipside_ai_generation_metadata')
local CAP=16*1024*1024
local function path() return require('datastorage'):getSettingsDir()..'/flipside_ai_context_meanings.json' end
local read_cache
local function load(expected,readonly)
    local f,_,errno=io.open(path(),'rb')
    if not f then if errno==2 then return {},nil,{},{},nil,{} end; return nil,'Could not read saved AI definitions.' end
    local raw=f:read(CAP+1); f:close()
    if not raw or #raw>CAP then return nil,'Saved AI definitions are too large.' end
    if expected~=nil and raw~=expected then return nil,'Saved meanings changed. Reopen the deletion confirmation.' end
    local j=require('json'); local ok,d
    if readonly and read_cache and read_cache.raw==raw then ok,d=true,read_cache.data
    else ok,d=pcall(j.decode,raw) end
    if not ok or type(d)~='table' or d.version~=1 or type(d.entries)~='table' then return nil,'Saved AI definitions are invalid.' end
    if d.auto_deleted~=nil and type(d.auto_deleted)~='table' then return nil,'Saved AI deletion protection is invalid.' end
    if readonly then read_cache={raw=raw,data=d} end
    return d.entries,nil,type(d.orders)=='table' and d.orders or {},type(d.generation)=='table' and d.generation or {},raw,d.auto_deleted or {}
end
-- Accept legacy single strings and the new ordered arrays in the same file.
local function values(value)
    if type(value)=='string' then value={value} end
    local list,seen={},{}
    if type(value)=='table' then
        for _,v in ipairs(value) do
            if type(v)=='string' and #v<=1800 and v~='' and not seen[v] then
                list[#list+1]=v; seen[v]=true
            end
        end
    end
    return list
end
function M.list(key)
    local d,e=load(nil,true); if not d then return nil,e end
    return values(d[key])
end
function M.get(key)
    local list,e=M.list(key); if not list then return nil,e end
    return list[#list]
end
-- Sync revisions live beside the original V1 payload, in the same atomic
-- replacement. A tombstone is per exact context/language/definition. The
-- auto queue's local sequence suppression is deliberately never uploaded.
local function same(a,b)
    return require('lib.sync.flipside_sync_utils').sameData(a,b)
end
local function stampOK(t)
    return type(t)=='number' and t>=0 and t<9e15 and t%1==0
end
local function validString(s,cap) return type(s)=='string' and #s>0 and #s<=cap end
local function idsOK(a,cap)
    if type(a)~='table' or #a>200000 then return false end
    for k,v in pairs(a) do
        if type(k)~='number' or k%1~=0 or k<1 or k>#a or not validString(v,cap) then return false end
    end
    return true
end
local function cleanState(s)
    if type(s)~='table' or s.version~=1 or not stampOK(s.clock)
        or type(s.records)~='table' or type(s.lists)~='table' or type(s.orders)~='table' then
        error('Invalid AI meanings sync snapshot')
    end
    local out={version=1,clock=s.clock,records={},lists={},orders={}}
    local n=0
    for key,b in pairs(s.records) do
        if not validString(key,30000) or type(b)~='table' then error('Invalid AI meaning key') end
        local dest={};out.records[key]=dest
        for text,r in pairs(b) do
            n=n+1
            if n>200000 or not validString(text,1800) or type(r)~='table' or not stampOK(r.t)
                or r.t>s.clock or type(r.dead)~='boolean' then error('Invalid AI meaning revision') end
            local meta=r.meta and Meta.clean(r.meta)
            if r.meta~=nil and not meta then error('Invalid AI meaning metadata') end
            dest[text]={t=r.t,dead=r.dead,meta=not r.dead and meta or nil}
        end
    end
    for _,field in ipairs({'lists','orders'}) do
        for key,r in pairs(s[field]) do
            n=n+1
            if n>200000 or not validString(key,30000) or type(r)~='table' or not stampOK(r.t)
                or r.t>s.clock then error('Invalid AI meaning order') end
            local ids=r.ids or (r.empty==true and {})
            if not idsOK(ids,field=='lists' and 1800 or 4096) then error('Invalid AI meaning order') end
            out[field][key]={t=r.t,ids=ids}
        end
    end
    return out
end
local function legacyState(d,orders,g)
    local s={version=1,clock=0,records={},lists={},orders={}}
    for key,v in pairs(d) do
        local list=values(v);local b={}
        for _,text in ipairs(list) do
            b[text]={t=0,dead=false,meta=type(g[key])=='table' and Meta.clean(g[key][text]) or nil}
        end
        if #list>0 then s.records[key]=b;s.lists[key]={t=0,ids=list} end
    end
    for key,ids in pairs(orders) do
        if idsOK(ids,4096) then s.orders[key]={t=0,ids=ids} end
    end
    return s
end
local function stateFromRaw(raw)
    if not raw then return legacyState({},{},{}) end
    local d=require('json').decode(raw)
    if d.sync~=nil then return cleanState(d.sync) end
    return legacyState(d.entries,d.orders or {},d.generation or {})
end
-- Capture additions, edits and deletions from every existing write path.
-- A logical clock advances past the last observed remote revision, even if
-- the device wall clock moves backwards. Legacy records start at zero.
local function reconcile(s,d,orders,g)
    local t=math.max(os.time(),s.clock+1)
    local changed=false
    for key,b in pairs(s.records) do
        local active={};for _,text in ipairs(values(d[key])) do active[text]=true end
        for text,r in pairs(b) do
            if not r.dead and not active[text] then b[text]={t=t,dead=true};changed=true end
        end
    end
    for key,v in pairs(d) do
        local b=s.records[key] or {};s.records[key]=b
        for _,text in ipairs(values(v)) do
            local meta=type(g[key])=='table' and Meta.clean(g[key][text]) or nil
            local r=b[text]
            if not r or r.dead or not same(r.meta,meta) then
                b[text]={t=t,dead=false,meta=meta};changed=true
            end
        end
    end
    local function orderChanges(map,current,isList)
        for key,r in pairs(map) do
            if current[key]==nil and #r.ids>0 then map[key]={t=t,ids={}};changed=true end
        end
        for key,v in pairs(current) do
            local ids=isList and values(v) or v
            if not idsOK(ids,isList and 1800 or 4096) then error('Invalid AI meaning order') end
            if not map[key] or not same(map[key].ids,ids) then map[key]={t=t,ids=ids};changed=true end
        end
    end
    orderChanges(s.lists,d,true);orderChanges(s.orders,orders,false)
    if changed then s.clock=t end
    return s
end
-- Deterministic tie break for simultaneous operations. Tombstones win an
-- equal revision. Ordered length framing avoids ambiguous concatenation.
local function signature(v)
    if type(v)~='table' then local x=type(v)..':'..tostring(v);return #x..':'..x end
    local keys={};for k in pairs(v) do keys[#keys+1]=k end
    table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
    local out={};for _,k in ipairs(keys) do out[#out+1]=signature(k)..signature(v[k]) end
    return table.concat(out)
end
local function winner(a,b)
    if not a then return b end
    if a.t~=b.t then return a.t>b.t and a or b end
    if a.dead~=b.dead then return a.dead and a or b end
    return signature(a)>=signature(b) and a or b
end
local function mergeState(a,b)
    a.clock=math.max(a.clock,b.clock)
    for key,bucket in pairs(b.records) do
        local dst=a.records[key] or {};a.records[key]=dst
        for text,r in pairs(bucket) do dst[text]=winner(dst[text],r) end
    end
    for _,field in ipairs({'lists','orders'}) do
        for key,r in pairs(b[field]) do a[field][key]=winner(a[field][key],r) end
    end
    return a
end
local function project(s)
    local d,orders,g={},{},{}
    for key,b in pairs(s.records) do
        local list,seen,extra={}, {},{}
        local function add(text)
            if not seen[text] and b[text] and not b[text].dead then
                seen[text]=true;list[#list+1]=text
                if b[text].meta then g[key]=g[key] or {};g[key][text]=b[text].meta end
            end
        end
        for _,text in ipairs(s.lists[key] and s.lists[key].ids or {}) do add(text) end
        for text,r in pairs(b) do if not seen[text] and not r.dead then extra[#extra+1]=text end end
        table.sort(extra,function(a,btext) if b[a].t~=b[btext].t then return b[a].t<b[btext].t end;return a<btext end)
        for _,text in ipairs(extra) do add(text) end
        if #list>0 then d[key]=list end
    end
    for key,r in pairs(s.orders) do if #r.ids>0 then orders[key]=r.ids end end
    return d,orders,g
end
-- Some supported JSON codecs omit empty table fields. Encode the top maps
-- explicitly, and use an unambiguous tombstone for an empty order.
local function object(t)
    return next(t) and require('json').encode(t) or '{}'
end
local function encodeState(state)
    local function orders(map)
        local result={}
        for key,r in pairs(map) do result[key]=#r.ids>0 and r or {t=r.t,empty=true} end
        return object(result)
    end
    return '{"version":1,"clock":'..string.format('%.0f',state.clock)..',"records":'..object(state.records)..
        ',"lists":'..orders(state.lists)..',"orders":'..orders(state.orders)..'}'
end
local function encodeStore(d,orders,generation,deleted,state)
    return '{"version":1,"entries":'..object(d)..',"orders":'..object(orders)..',"generation":'..object(generation)..
        ',"auto_deleted":'..object(deleted)..',"sync":'..encodeState(state)..'}'
end
local function write(d,orders,generation,deleted,previous_raw,merged_state)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local ok,raw=pcall(function()
        local state=merged_state or reconcile(stateFromRaw(previous_raw),d,orders,generation)
        return encodeStore(d,orders,generation,deleted,state)
    end)
    if not ok or type(raw)~='string' or #raw>CAP then return false,'Local AI definitions storage limit reached.' end
    local dest=path(); local tmp=dest..'.tmp'; local f=io.open(tmp,'wb')
    if not f then return false,'Could not save AI definition.' end
    local w=f:write(raw); local c=f:close()
    if not w or not c or not os.rename(tmp,dest) then os.remove(tmp); return false,'Could not save AI definition.' end
    read_cache=nil
    return true
end
-- Read all languages for the exact card context in one disk read.
local function provenance(g,key,text)
    local bucket=g[key]
    return type(bucket)=='table' and Meta.clean(bucket[text]) or nil
end
function M.metadata(key,text)
    local d,e,_,g=load(); if not d then return nil,e end
    for _,v in ipairs(values(d[key])) do if v==text then return provenance(g,key,text) end end
end
local function put(g,key,text,meta)
    meta=Meta.clean(meta); if not meta then return end
    if type(g[key])~='table' then g[key]={} end
    g[key][text]=meta
end
local function remove(g,key,text)
    local b=g[key]; if type(b)~='table' then return end
    b[text]=nil; if next(b)==nil then g[key]=nil end
end
function M.forContext(c)
    local d,e,orders,generation=load(nil,true); if not d then return nil,e end
    local X=require('flipside_ai_context')
    local rows={}
    for _,lang in ipairs(require('flipside_ai_languages').getAllIds()) do
        local key=X.key(c,lang)
        for _,text in ipairs(values(d[key])) do
            rows[#rows+1]={key=key,language=lang,text=text,generation=provenance(generation,key,text)}
        end
    end
    local order={};for i,id in ipairs(orders[X.key(c,'')] or {}) do order[i]=id end
    return rows,nil,order
end
-- Stage 7.22: deletion and suppression are one atomic store replacement.
-- Sequence plus original word/creation identity prevents an old mark from
-- suppressing a genuinely new card after an inbox reset.
local function eventIdentity(event)
    if type(event)~='table' or type(event.sequence)~='number' or event.sequence%1~=0
        or event.sequence<1 or event.sequence>9007199254740991 or type(event.word)~='string'
        or type(event.created)~='number' then return nil end
    return string.format('%.0f',event.sequence),#event.word..':'..event.word..':'..string.format('%.0f',event.created)
end
local function autoDeleted(deleted,event)
    local seq,id=eventIdentity(event)
    return seq~=nil and (deleted[seq]==id or (event.retry_root and deleted[string.format('%.0f',event.retry_root)]==id))
end
-- Batch discovery: one read for the entire scan, exact contextual keys in
-- every supported language. No metadata, order or storage mutation.
function M.meaningPresenceSnapshot(event,details)
    local d,e,_,_,_,deleted=load(); if not d then return nil,e end
    local X=require('flipside_ai_context')
    local langs=require('flipside_ai_languages').getAllIds()
    local blocked=autoDeleted(deleted,event)
    return function(c)
        if blocked then return true,nil,'deleted_today' end
        local rows={}
        for _,lang in ipairs(langs) do
            for _,text in ipairs(values(d[X.key(c,lang)])) do
                if not details then return true end
                rows[#rows+1]={language=lang,text=text}
            end
        end
        return #rows>0,rows
    end
end
function M.setOrder(c,ids)
    local d,e,orders,generation,raw,deleted=load(); if not d then return false,e end
    orders[require('flipside_ai_context').key(c,'')]=ids
    return write(d,orders,generation,deleted,raw)
end
function M.change(key,old,new,context,lang)
    local d,e,orders,generation,raw,deleted=load(); if not d then return false,e end
    local list=values(d[key]); local pos
    for i,v in ipairs(list) do if v==old then pos=i;break end end
    if not pos then return false,'Meaning was not found.' end
    if new~=nil then
        new=require('flipside_ai_context').cleanAnswer(new)
        if not new then return false,'Invalid definition.' end
        for i,v in ipairs(list) do if i~=pos and v==new then return false,'Meaning already saved.' end end
        list[pos]=new
    else table.remove(list,pos) end
    if old~=new then
        local meta=provenance(generation,key,old)
        remove(generation,key,old)
        if new and meta then meta.edited=true; put(generation,key,new,meta) end
    end
    d[key]=#list>0 and list or nil
    if context and lang then
        local orderKey=require('flipside_ai_context').key(context,'')
        local order=orders[orderKey]
        if type(order)=='table' then
            local prefix='a:'..#lang..':'..lang
            for i=#order,1,-1 do
                if order[i]==prefix..old then
                    if new then order[i]=prefix..new else table.remove(order,i) end
                end
            end
        end
    end
    return write(d,orders,generation,deleted,raw)
end
function M.clearContext(c)
    local d,e,orders,generation,raw,deleted=load(); if not d then return false,e end
    local X=require('flipside_ai_context')
    for _,lang in ipairs(require('flipside_ai_languages').getAllIds()) do local key=X.key(c,lang); d[key]=nil; generation[key]=nil end
    orders[X.key(c,'')]=nil
    return write(d,orders,generation,deleted,raw)
end
-- A card is identified by its stored headword in the vocabulary DB. Purge
-- every historical context/language and display order for that exact word,
-- including definitions saved before the context extractor was updated.
function M.clearWord(word)
    local X=require('flipside_ai_context')
    local c,e=X.capture({word=word},'','')
    if not c then return false,e end
    local prefix=tostring(#c.word)..':'..c.word
    local d,err,orders,generation,raw,deleted=load(); if not d then return false,err end
    local changed=false
    for _,map in ipairs({d,orders,generation}) do
        for k in pairs(map) do
            if type(k)=='string' and k:sub(1,#prefix)==prefix then
                map[k]=nil; changed=true
            end
        end
    end
    if not changed then return true end
    return write(d,orders,generation,deleted,raw)
end
-- Atomic append for a single generation containing up to three independent meanings.
-- Same version-1 file format, same order and exact-string duplicate handling.
function M.saveMany(key,entries,language,meta,metas)
    if type(key)~='string' or #key>30000 or type(entries)~='table' or #entries<1 or #entries>(type(metas)=='table' and 5 or 3) then return false,'Invalid definition.' end
    if metas~=nil and (type(metas)~='table' or #metas~=#entries) then return false,'Invalid definition.' end
    local clean={}
    for _,value in ipairs(entries) do
        value=require('flipside_ai_context').cleanAnswer(value)
        if not value then return false,'Invalid definition.' end
        clean[#clean+1]=value
    end
    local d,e,orders,generation,raw,deleted=load(); if not d then return false,e end
    local list=values(d[key]); local seen={}; local changed=false
    for i,v in ipairs(list) do seen[v]=i end
    local index
    for i,v in ipairs(clean) do
        if not seen[v] then list[#list+1]=v; seen[v]=#list; changed=true; put(generation,key,v,metas and metas[i] or meta) end
        index=seen[v]
    end
    if changed then
        d[key]=list
        local ok,err=write(d,orders,generation,deleted,raw); if not ok then return false,err end
    end
    return true,index,list
end
function M.save(key,value,language,meta)
    if type(key)~='string' or #key>30000 then return false,'Invalid definition.' end
    value=require('flipside_ai_context').cleanAnswer(value)
    if not value then return false,'Invalid definition.' end
    local d,e,orders,generation,raw,deleted=load(); if not d then return false,e end
    local list=values(d[key])
    for i,v in ipairs(list) do if v==value then return true,i,list end end
    list[#list+1]=value
    put(generation,key,value,meta)
    d[key]=list
    local ok,err=write(d,orders,generation,deleted,raw)
    if not ok then return false,err end
    return true,#list,list
end
-- Stage 4: inspect only the exact contextual card. Every prior slot must
-- belong to this job; manual or other-job definitions are never overwritten.
-- Earlier slots may use another language after an explicit manual retry.
local function batchState(t,d,g)
    local X=require('flipside_ai_context')
    if type(t)~='table' or type(t.context)~='table' or type(t.settings)~='table'
        or type(t.job_id)~='string' or not t.job_id:match('^[%w_%-]+$') or #t.job_id>96
        or type(t.slot)~='number' or t.slot%1~=0 or t.slot<1 or t.slot>5
        or not X.validLanguage(t.settings.definition_language) or X.key(t.context,'')~=t.context_key then
        return nil,'storage_error'
    end
    local lang=t.settings.definition_language;local key=X.key(t.context,lang)
    local prior,slots={},{};local conflict=false
    local Prefs=require('flipside_ai_preferences')
    local mixedPlan=Prefs.isMixed(t.settings.definition_type) and Prefs.generationPlan('Mixed') or nil
    local baseline=t.baseline and require('flipside_ai_batch_baseline').clean(t.baseline)
    if t.baseline and (not baseline or t.action~='add') then return nil,'storage_error' end
    local expected={}
    if baseline then
        for _,r in ipairs(baseline.ai) do
            local k=X.key(t.context,r.language);expected[k]=expected[k] or {};expected[k][r.text]=true
            prior[#prior+1]=r.text
        end
        for _,v in ipairs(baseline.native) do prior[#prior+1]=t.context.target..' — '..v end
    end
    local currentReceipts=0;local invalidReceipt=false
    for _,l in ipairs(require('flipside_ai_languages').getAllIds()) do
        local k=X.key(t.context,l)
        for _,text in ipairs(values(d[k])) do
            local m=provenance(g,k,text)
            -- A receipt is evidence of exactly one atomic write, not merely
            -- any record claiming this job/slot. Ambiguous ownership must halt.
            if m and m.batch_job==t.job_id and m.batch_slot==t.slot then
                currentReceipts=currentReceipts+1
                if m.definition_language~=l or l~=lang or m.action~=t.action or (mixedPlan and m.definition_type~=mixedPlan[m.batch_slot]) then invalidReceipt=true end
            end
            if baseline and expected[k] and expected[k][text] then
                expected[k][text]=nil
                if m and m.batch_job==t.job_id then conflict=true end
            elseif not m or m.definition_language~=l or m.batch_job~=t.job_id or not m.batch_slot or m.batch_slot>t.slot or slots[m.batch_slot] or (m.batch_slot==t.slot and l~=lang) then
                conflict=true
            else slots[m.batch_slot]=text;if m.edited or (mixedPlan and m.definition_type~=mixedPlan[m.batch_slot]) then conflict=true end end
        end
    end
    -- Check current receipt first: a crash after commit must not repeat it,
    -- even if a manual meaning was subsequently added.
    if currentReceipts>1 or invalidReceipt then return nil,'storage_error' end
    if slots[t.slot] then return {receipt=true,conflict=conflict,key=key} end
    for _,remaining in pairs(expected) do if next(remaining) then conflict=true end end
    if conflict then return nil,'existing_meaning' end
    for i=1,t.slot-1 do
        if not slots[i] then return nil,'existing_meaning' end -- deletion or changed ownership
        prior[#prior+1]=slots[i]
    end
    return {prior=prior,key=key,language=lang}
end
function M.batchInspect(t,event)
    local d,e,_,g,_,deleted=load();if not d then return nil,'storage_error' end
    if autoDeleted(deleted,event) then return nil,'deleted_today' end
    return batchState(t,d,g)
end
function M.batchCommit(t,text,meta,event)
    local X=require('flipside_ai_context')
    text=X.cleanAnswer(text);meta=Meta.clean(meta)
    if not text or not meta or type(t)~='table' or type(t.settings)~='table'
        or meta.action~=t.action or meta.definition_language~=t.settings.definition_language then return 'failed','storage_error' end
    local d,e,orders,g,raw,deleted=load();if not d then return 'failed','storage_error' end
    if autoDeleted(deleted,event) then return 'skipped','deleted_today' end
    local state,why=batchState(t,d,g)
    if not state then return why=='existing_meaning' and 'skipped' or 'failed',why end
    if state.receipt then return 'saved' end
    local Only=require('flipside_ai_definition_only')
    if Only.savedEquivalent(text,t.context.target,state.prior) then return 'blocked','duplicate_meaning' end
    local list=values(d[state.key]);for _,v in ipairs(list) do if v==text then return 'blocked','duplicate_meaning' end end
    -- Same-language candidates only; manual/native entries are never mutated.
    local Prefs=require('flipside_ai_preferences')
    local mixed=Prefs.isMixed(t.settings.definition_type)
    if mixed and meta.definition_type~=Prefs.generationPlan('Mixed')[t.slot] then return 'failed','storage_error' end
    -- Cross-mode explanations may share a sense. Exact duplicates are still blocked above.
    if not mixed and Only.redundantMeaning(text,t.context.target,list,state.language,t.settings.definition_type) then
        return 'blocked','duplicate_meaning'
    end
    meta.batch_job=t.job_id;meta.batch_slot=t.slot
    list[#list+1]=text;d[state.key]=list;put(g,state.key,text,meta)
    local ok=write(d,orders,g,deleted,raw);if not ok then return 'failed','storage_error' end
    return 'saved'
end
-- Stage 7.9: only records with validated AI provenance and a local generation date.
-- Parse the six length-framed components rather than guessing from the text.
local function deletionKey(key)
    if type(key)~='string' then return end
    local pos,parts,last=1,{}
    for i=1,6 do
        local a,b,n=key:find('(%d+):',pos)
        n=tonumber(n)
        if a~=pos or not n or n>#key-b then return end
        parts[i]=key:sub(b+1,b+n);pos=b+n+1
        if i==5 then last=pos-1 end
    end
    if pos~=#key+1 or parts[1]=='' or not require('flipside_ai_context').validLanguage(parts[6]) then return end
    return parts[1],key:sub(1,last)..'0:',parts[6]
end
local function dayOf(stamp)
    if type(stamp)~='number' or stamp<=0 then return end
    local ok,day=pcall(os.date,'%Y-%m-%d',stamp)
    if ok and type(day)=='string' then return day end
end
local function selectToday(d,g,day)
    local targets,words,count={}, {},0
    -- Only entries with provenance can qualify; avoid parsing legacy keys.
    for key,bucket in pairs(g) do
        local value=d[key]
        local word,orderKey,lang
        if value~=nil and type(bucket)=='table' then word,orderKey,lang=deletionKey(key) end
        if word then
            for _,text in ipairs(values(value)) do
                local m=provenance(g,key,text)
                -- Manually edited AI records are deliberately protected.
                if m and not m.edited and m.definition_language==lang
                    and (m.source=='api' or m.source=='subscription') and dayOf(m.generated_at)==day then
                    targets[#targets+1]={key=key,text=text,orderKey=orderKey,lang=lang}
                    words[word]=true
                end
            end
        end
    end
    for _ in pairs(words) do count=count+1 end
    return targets,count,words
end
-- Keep the immutable selection private. Weak keys release abandoned confirmations.
local deletePlans=setmetatable({},{__mode='k'})
function M.previewDeleteToday()
    local d,e,_,g,raw=load();if not d then return nil,e end
    local day=dayOf(os.time());if not day then return nil,'Local date unavailable.' end
    local targets,cards,words=selectToday(d,g,day)
    local preview={day=day,count=#targets,cards=cards}
    deletePlans[preview]={day=day,targets=targets,cards=cards,raw=raw,words=words}
    return preview
end
local function backup(raw)
    if type(raw)~='string' then return nil,'No original data to back up.' end
    local base=path()..'.before-delete-'..tostring(os.time())
    for i=1,1000 do
        local name=base..'-'..i..'.bak'
        local old,_,errno=io.open(name,'rb')
        if old then old:close()
        elseif errno==2 then
            local f=io.open(name,'wb');if not f then return nil,'Could not create backup.' end
            local w=f:write(raw);local c=f:close()
            -- Verify exact bytes with bounded temporary allocations (64 KiB).
            local verified=w and c
            if verified then
                local check=io.open(name,'rb');verified=check~=nil
                if check then
                    for pos=1,#raw,65536 do
                        local n=math.min(65536,#raw-pos+1)
                        if check:read(n)~=raw:sub(pos,pos+n-1) then verified=false;break end
                    end
                    if verified and check:read(1)~=nil then verified=false end
                    if not check:close() then verified=false end
                end
            end
            if not verified then os.remove(name);return nil,'Backup verification failed.' end
            return name
        else return nil,'Could not check backup destination.' end
    end
    return nil,'Backup filename limit reached.'
end
function M.deleteToday(preview)
    if type(preview)~='table' or preview.day~=dayOf(os.time()) then return nil,'Date changed. Reopen the deletion confirmation.' end
    local plan=deletePlans[preview]
    if not plan or plan.day~=preview.day or #plan.targets~=preview.count or plan.cards~=preview.cards then return nil,'Deletion selection changed.' end
    -- Exact snapshot match before decoding; the confirmed targets remain valid.
    local d,e,orders,g,raw,deleted=load(plan.raw);if not d then return nil,e end
    if raw~=plan.raw then return nil,'Saved meanings changed. Reopen the deletion confirmation.' end
    local targets,cards=plan.targets,plan.cards
    if #targets==0 then return {count=0,cards=0} end
    -- Use a lightweight projection, never copy the pending reading contexts.
    -- The local vocabulary DB identifies a card by its word. Match the same
    -- normalization used in contextual meaning keys. Do not suppress other words.
    local Inbox=require('flipside_ai_auto_queue')
    local events,err=Inbox.monitorEntries();if not events then return nil,'Automatic queue unavailable: '..tostring(err) end
    local X=require('flipside_ai_context')
    for _,event in ipairs(events) do
        local c=X.capture({word=event.word},'','')
        if c and plan.words[c.word] then
            local seq,id=eventIdentity(event)
            if not seq then return nil,'Automatic queue identity invalid.' end
            deleted[seq]=id
        end
    end
    local name,why=backup(raw);if not name then return nil,why end
    -- Filter only selected text, retain other records and their metadata verbatim.
    local byKey,byOrder={},{}
    for _,t in ipairs(targets) do
        byKey[t.key]=byKey[t.key] or {};byKey[t.key][t.text]=true
        byOrder[t.orderKey]=byOrder[t.orderKey] or {};byOrder[t.orderKey]['a:'..#t.lang..':'..t.lang..t.text]=true
        remove(g,t.key,t.text)
    end
    for key,selected in pairs(byKey) do
        local old=d[key]
        if type(old)=='string' then d[key]=nil
        else
            local list={}
            for _,text in ipairs(old) do if not selected[text] then list[#list+1]=text end end
            d[key]=#list>0 and list or nil
        end
    end
    for key,selected in pairs(byOrder) do
        if type(orders[key])=='table' then
            local list={}
            for _,id in ipairs(orders[key]) do if not selected[id] then list[#list+1]=id end end
            orders[key]=#list>0 and list or nil
        end
    end
    local ok,err=write(d,orders,g,deleted,raw);if not ok then return nil,err..' Backup preserved: '..name end
    deletePlans[preview]=nil
    return {count=#targets,cards=cards,backup=name}
end
-- Invoked from the existing Saved meanings cloud stage, using the same
-- authenticated provider and destination. No new menu or account settings.
-- Only exact contextual meanings, priorities and provenance are transferred.
function M.syncTransfer(provider,folder,checkpoint)
    local name='flipside_ai_context_meanings_v1.json'
    local outgoing=require('datastorage'):getSettingsDir()..'/flipside/'..name
    local incoming=outgoing..'.incoming'
    local remote=folder.url:gsub('/+$','')..'/'..name
    local function readRemote()
        local f=assert(io.open(incoming,'rb'));local raw=f:read(CAP+1);f:close()
        if not raw or #raw>CAP then error('AI meanings snapshot too large') end
        return cleanState(require('json').decode(raw))
    end
    local function current()
        local d,e,orders,g,raw,deleted=load();if not d then error(e) end
        return reconcile(stateFromRaw(raw),d,orders,g),raw,deleted
    end
    local function commit(merged)
        -- A background generation may save while a transfer is outstanding.
        local latest,previous,localDeleted=current()
        merged=mergeState(latest,merged)
        local entries,priorities,metadata=project(merged)
        local old=previous and require('json').decode(previous)
        if not old or not same(stateFromRaw(previous),merged) or not same(old.entries,entries)
                or not same(old.orders or {},priorities) or not same(old.generation or {},metadata) then
            local saved,e=write(entries,priorities,metadata,localDeleted,previous,merged)
            if not saved then error(e) end
        end
        local count=0;for _,list in pairs(entries) do count=count+#list end
        return count
    end
    local ok,result=pcall(function()
        for attempt=1,4 do
            if checkpoint then checkpoint() end
            os.remove(incoming)
            local status,etag=provider.downloadFile(remote,incoming)
            local remoteState
            if status==200 then remoteState=readRemote()
            elseif status==404 or (folder.type=='ftp' and status==550) then
                remoteState=legacyState({},{},{})
            elseif status==409 and folder.type=='dropbox' then
                local f=io.open(incoming,'rb');local body=f and f:read(8192) or '';if f then f:close() end
                if not body:match('"error_summary"%s*:%s*"path/not_found') then error('AI meanings Dropbox download failed') end
                remoteState=legacyState({},{},{})
            else error('AI meanings download HTTP '..tostring(status)) end
            os.remove(incoming)
            local localState,_,deleted=current()
            local merged=mergeState(localState,remoteState)
            if status==200 and same(merged,remoteState) then return commit(merged) end
            local raw=encodeState(merged)
            if type(raw)~='string' or #raw>CAP then error('AI meanings cloud storage limit reached') end
            -- Validate and ensure the final local projection fits before upload.
            merged=cleanState(merged)
            local d,orders,g=project(merged)
            local estimate=encodeStore(d,orders,g,deleted,merged)
            if type(estimate)~='string' or #estimate>CAP then error('AI meanings local storage limit reached') end
            local f=assert(io.open(outgoing,'wb'));local w=f:write(raw);local c=f:close()
            if not w or not c then error('Could not prepare AI meanings snapshot') end
            local uploaded=provider.uploadFile(folder.url,outgoing,etag,true)
            if type(uploaded)=='number' and uploaded>=200 and uploaded<300 then
                return commit(merged)
            end
            if uploaded~=412 then error('AI meanings upload HTTP '..tostring(uploaded)) end
        end
        error('AI meanings changed during sync; try again')
    end)
    os.remove(outgoing);os.remove(incoming)
    if not ok then return false,tostring(result) end
    return true,result
end
return M
