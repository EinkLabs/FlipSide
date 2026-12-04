-- Auto AI Define 7.23.1: bounded active inbox with immutable historical segments.
-- Owned by the UI process; never renumber jobs or reuse acknowledged sequences.
local M={max_events=1024,max_bytes=8*1024*1024,max_line=128*1024}
M.max_sequence=9007199254740991
local cache,compact
local activeBase,archivedMax
local COMPACT_MIN=128*1024
local function abortCompact()
    if compact then os.remove(compact.tmp);compact=nil end
end
local function dir() return require('datastorage'):getSettingsDir() end
local function path(base) return dir()..'/flipside_ai_auto_queue'..(base==0 and '' or '_'..string.format('%.0f',base))..'.jsonl' end
local function pointer() return dir()..'/flipside_ai_auto_segment' end
local function readBase()
    local f,_,errno=io.open(pointer(),'rb')
    if not f then if errno==2 then return 0,-1 end;return nil,'segment_unavailable' end
    local raw=f:read(100);f:close()
    if not raw then return nil,'segment_corrupt' end
    local a,b=raw:match('^(%d+) (%d+)\n$');a,b=tonumber(a),tonumber(b)
    if not a or a<1 or a>=M.max_sequence or not b or b>1e12 then return nil,'segment_corrupt' end
    return a,b
end
local function ack()
    local f,_,errno=io.open(dir()..'/flipside_ai_auto_cursor','rb')
    if not f then if errno==2 then return 0 end;return nil end
    local raw=f:read(32);f:close();return tonumber(raw and raw:match('^(%d+)\n$'))
end
local function replace(p,raw)
    local f=io.open(p..'.tmp','wb');if not f then return false end
    local w=f:write(raw);local c=f:close()
    if w and c and os.rename(p..'.tmp',p) then return true end
    os.remove(p..'.tmp');return false
end
local function str(v,limit,optional)
    return (optional and v==nil) or (type(v)=='string' and #v<=limit and (optional or #v>0))
end
local function clean(e)
    if type(e)~='table' or not str(e.word,512) or not str(e.book_title,12000)
        or type(e.created)~='number' or e.created<0 or e.created>1e12 or e.created%1~=0
        or (e.origin~='manual_reading' and e.origin~='automatic_lookup')
        or not str(e.prev_context,8192,true) or not str(e.next_context,8192,true)
        or not str(e.highlight,8192,true) then return nil end
    local function seq(v) return type(v)=='number' and v>=1 and v<=M.max_sequence and v%1==0 end
    if e.retry_of~=nil or e.retry_root~=nil then
        if not seq(e.retry_of) or not seq(e.retry_root) or e.retry_root>e.retry_of then return nil end
    end
    return {word=e.word,book_title=e.book_title,created=e.created,origin=e.origin,
        prev_context=e.prev_context,next_context=e.next_context,highlight=e.highlight,retry_of=e.retry_of,retry_root=e.retry_root}
end
local function key(e)
    return #e.word..':'..e.word..#e.book_title..':'..e.book_title..':'..string.format('%.0f',e.created)..(e.retry_of and ':retry:'..string.format('%.0f',e.retry_of) or '')
end
local function copy(e) local r={};for k,v in pairs(e) do r[k]=v end;return r end
local function encode(e)
    local ok,s=pcall(require('json').encode,e)
    if not ok or type(s)~='string' then return nil end
    s=s:gsub('[\r\n]','')
    if #s>M.max_line then return nil end
    return s..'\n'
end
local function decode(s)
    local ok,v=pcall(require('json').decode,s)
    if ok and type(v)=='table' then return v end
end
-- Repair only an unterminated final record. Never overwrite complete corrupt records.
local function repair(p,bytes)
    local f=io.open(p,'rb');if not f then return false end
    local tmp=p..'.repair';local out=io.open(tmp,'wb')
    if not out then f:close();return false end
    local left,ok=bytes,true
    while left>0 do
        local s=f:read(math.min(65536,left))
        if not s or #s==0 or not out:write(s) then ok=false;break end
        left=left-#s
    end
    f:close();local closed=out:close()
    if ok and closed and os.rename(tmp,p) then return true end
    os.remove(tmp);return false
end
local function loadSegment(base,live)
    local p=path(base)
    if live and cache and cache.path==p then
        if cache.poisoned then return nil,'queue_write_failed' end
        return cache
    end
    local q={path=p,base=base,events={},seen={},bytes=0,compacted_through=base,max_created=0}
    local f,_,errno=io.open(p,'rb')
    if not f then
        if errno~=2 or base~=0 or not live then return nil,'queue_unavailable' end
    else
        local size=f:seek('end');f:seek('set',0)
        if not size or size>M.max_bytes then f:close();return nil,'queue_limit' end
        local tail,invalid
        while true do
            local before=f:seek();local s=f:read('*l');if not s then break end
            local after=f:seek()
            if after-before==#s then tail=before;break end
            if #s>M.max_line or #q.events>=M.max_events then invalid=true;break end
            local raw=decode(s);local e=clean(raw)
            if not e or (raw.version~=1 and raw.version~=2) or (raw.version==2 and (e.prev_context~=nil or e.next_context~=nil or e.highlight~=nil)) or raw.sequence~=base+#q.events+1 or (e.retry_of and e.retry_of>=raw.sequence) or q.seen[key(e)] then invalid=true;break end
            -- Reject unknown fields rather than silently replay altered records.
            e.version=raw.version;e.sequence=raw.sequence
            if e.version==2 then q.compacted_through=e.sequence end
            for k,v in pairs(raw) do if e[k]~=v then invalid=true;break end end
            if invalid then break end
            q.events[#q.events+1]=e;q.seen[key(e)]=e.sequence;q.max_created=math.max(q.max_created,e.created)
        end
        f:close()
        if invalid then return nil,'queue_corrupt' end
        if tail and (not live or not repair(p,tail)) then return nil,'queue_write_failed' end
        q.bytes=tail or size
        if base>0 and #q.events==0 then return nil,'queue_corrupt' end
    end
    if live then cache=q end;return q
end
local function open()
    if activeBase==nil then
        local a,b=readBase();if not a then return nil,b end
        activeBase,archivedMax=a,b
    end
    return loadSegment(activeBase,true)
end
function M.segments()
    local q,why=open();if not q then return nil,why end
    local bases={q.base}
    if q.base>0 then
        bases[#bases+1]=0
        local ok=pcall(function()
            for name in require('lfs').dir(dir()) do
                local n=tonumber(name:match('^flipside_ai_auto_queue_(%d+)%.jsonl$'))
                if n and n>0 and n<q.base then bases[#bases+1]=n end
            end
        end)
        if not ok then return nil,'archive_unavailable' end
    end
    table.sort(bases)
    return bases
end
-- Historical duplicate checks stream one line at a time. Ordinary new
-- timestamps never need to open the archive at all.
local function archivedIdentity(base,wanted)
    local f=io.open(path(base),'rb');if not f then return nil,'archive_unavailable' end
    local size=f:seek('end');f:seek('set',0)
    if not size or size>M.max_bytes then f:close();return nil,'archive_corrupt' end
    local n=0
    while true do
        local before=f:seek();local line=f:read('*l');if not line then break end
        n=n+1
        if #line>M.max_line or n>M.max_events or f:seek()-before==#line then f:close();return nil,'archive_corrupt' end
        local raw=decode(line);local event=clean(raw)
        if not event or (raw.version~=1 and raw.version~=2) or raw.sequence~=base+n or (event.retry_of and event.retry_of>=raw.sequence) then f:close();return nil,'archive_corrupt' end
        if key(event)==wanted then f:close();return raw.sequence end
    end
    f:close();return false
end
local function rotate(q,e)
    local last=q.base+#q.events
    if #q.events==0 or ack()~=last or last>=M.max_sequence then q.capacityRejected=true;return nil,'queue_limit' end
    e.version=1;e.sequence=last+1
    local raw=encode(e);if not raw or #raw>M.max_bytes then return nil,'queue_limit' end
    abortCompact()
    -- Commit new segment first, then switch pointer. Old segment and its ledger
    -- remain immutable. Before the pointer commit the new file is an orphan.
    local high=math.max(archivedMax,q.max_created)
    if not replace(path(last),raw) then return nil,'queue_write_failed' end
    if not replace(pointer(),string.format('%.0f %.0f\n',last,high)) then return nil,'queue_write_failed' end
    activeBase,archivedMax=last,high;cache=nil
    return true,e.sequence
end
function M.enqueue(event)
    local e=clean(event);if not e then return nil,'invalid_event' end
    local q,why=open();if not q then return nil,why end
    if e.retry_of and e.retry_of>q.base+#q.events then return nil,'invalid_event' end
    local existing=q.seen[key(e)]
    if existing then return true,existing end -- idempotent, retains original context
    -- Most new cards have a newer timestamp than all archived cards. For
    -- same-second or clock rollback events, check archived identities exactly.
    if q.base>0 and e.created<=archivedMax then
        local bases,err=M.segments();if not bases then return nil,err end
        for _,base in ipairs(bases) do if base~=q.base then
            local found,why=archivedIdentity(base,key(e));if found==nil then return nil,why end
            if found then return true,found end
        end end
    end
    if q.base+#q.events>=M.max_sequence then return nil,'queue_limit' end
    e.version=1;e.sequence=q.base+#q.events+1
    local raw=encode(e);if not raw then return nil,'queue_limit' end
    if #q.events>=M.max_events or q.bytes+#raw>M.max_bytes then return rotate(q,e) end
    abortCompact() -- a newly committed event invalidates the temporary snapshot
    local f=io.open(q.path,'ab');if not f then q.poisoned=true;return nil,'queue_write_failed' end
    local w=f:write(raw);local c=f:close()
    if not w or not c then q.poisoned=true;return nil,'queue_write_failed' end
    q.events[#q.events+1]=e;q.seen[key(e)]=e.sequence;q.bytes=q.bytes+#raw;q.max_created=math.max(q.max_created,e.created)
    return true,e.sequence
end
-- Read-only snapshots, never removes pending tasks. The next stage will
-- define a durable handoff/ack protocol before any task can leave this inbox.
function M.list()
    local q,why=open();if not q then return nil,why end
    local r={};for i,e in ipairs(q.events) do r[i]=copy(e) end;return r
end
-- Lightweight projection: do not duplicate book context for the monitor.
function M.monitorEntries(base)
    local q,why=open();if not q then return nil,why end
    if base~=nil and base~=q.base then
        if type(base)~='number' or base<0 or base>=q.base or base%1~=0 then return nil,'archive_invalid' end
        q,why=loadSegment(base,false);if not q then return nil,why end
    end
    local r={};for i,e in ipairs(q.events) do r[i]={sequence=e.sequence,word=e.word,book_title=e.book_title,created=e.created,retry_of=e.retry_of} end;return r,nil,q.base
end
function M.peek(sequence)
    local q,why=open();if not q then return nil,why end
    local e=q.events[sequence-q.base];if not e then return nil,'empty' end
    return copy(e)
end
function M.summary()
    local q,why=open();if not q then return nil,why end
    return {pending=q.base+#q.events,base=q.base,count=#q.events,bytes=q.bytes,limit=M.max_events,compacted_through=q.compacted_through,capacityRejected=q.capacityRejected}
end
-- Drop only the in-memory cache, not the journal. Also useful on lifecycle reload.
-- Only acknowledged successful records can lose their redundant reading context.
-- Keep stable sequence, identity, origin, and monitor history. Never renumber.
-- Build a replacement in small UI ticks; the original remains authoritative
-- until the final successful rename. No live job or pending event is compacted.
function M.compactStep(cursor,saved)
    local q,why=open();if not q then abortCompact();return nil,why end
    if cursor~=q.base+#q.events or cursor<q.compacted_through then abortCompact();return false end
    if not compact then
        if type(saved)~='table' or q.bytes<COMPACT_MIN then return false end
        local eligible,reclaim={},0
        for i,e in ipairs(q.events) do
            local n=#(e.prev_context or '')+#(e.next_context or '')+#(e.highlight or '')
            if saved[e.sequence]==true and e.version==1 and n>0 then eligible[i]=true;reclaim=reclaim+n end
        end
        if reclaim<COMPACT_MIN then return false end
        compact={q=q,count=cursor,eligible=eligible,next=1,bytes=0,replacements={},tmp=q.path..'.compact',through=q.compacted_through}
        local f=io.open(compact.tmp,'wb');if not f then abortCompact();return nil,'compaction_write_failed' end
        if not f:close() then abortCompact();return nil,'compaction_write_failed' end
    end
    local c=compact
    if c.q~=q or c.count~=cursor then abortCompact();return false end
    local f=io.open(c.tmp,'ab');if not f then abortCompact();return nil,'compaction_write_failed' end
    local bytes,n,ok=0,0,true
    while c.next<=#q.events and n<8 and bytes<65536 do
        local i=c.next;local e=q.events[i]
        if c.eligible[i] then
            e=copy(e);e.version=2;e.prev_context=nil;e.next_context=nil;e.highlight=nil
            c.replacements[i]=e;c.through=math.max(c.through,e.sequence)
        end
        local raw=encode(e)
        if not raw or not f:write(raw) then ok=false;break end
        bytes=bytes+#raw;c.bytes=c.bytes+#raw;c.next=i+1;n=n+1
    end
    local closed=f:close()
    if not ok or not closed or c.bytes>M.max_bytes then abortCompact();return nil,'compaction_write_failed' end
    if c.next<=#q.events then return true end -- more bounded work
    if c.bytes>=q.bytes then abortCompact();return false end
    if not os.rename(c.tmp,q.path) then abortCompact();return nil,'compaction_write_failed' end
    for i,e in pairs(c.replacements) do q.events[i]=e end
    q.bytes=c.bytes;q.compacted_through=c.through;compact=nil
    return false
end
function M.abortCompact() abortCompact() end
function M.close() abortCompact();cache=nil;activeBase=nil;archivedMax=nil end
return M
