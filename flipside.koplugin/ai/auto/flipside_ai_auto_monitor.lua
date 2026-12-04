-- 7.19: small local result ledger and read-only queue presentation.
-- Never stores words, context, provider responses, or credentials in the ledger.
local M={}
local Inbox=require('flipside_ai_auto_queue')
local function path(base) return require('datastorage'):getSettingsDir()..'/flipside_ai_auto_results'..(base==0 and '' or '_'..string.format('%.0f',base)) end
local function read(base)
    local f,_,errno=io.open(path(base),'rb')
    if not f then if errno==2 then return '' end;return nil,'results_unavailable' end
    local s=f:read(Inbox.max_events*3+1) or '';f:close()
    if #s>Inbox.max_events*3 or #s%3~=0 then return nil,'results_corrupt' end
    for i=1,#s,3 do
        local v=s:sub(i,i+2);local a,b=v:match('^[SFK](%d)(%d)$')
        if v~='U00' and (not a or tonumber(a)>tonumber(b) or tonumber(b)>5 or (v:sub(1,1)=='S' and (a~=b or b=='0'))) then return nil,'results_corrupt' end
    end
    return s
end
local reasons={'card_deleted','context_changed','invalid_context','existing_meaning','deleted_today','target_met','authentication','rate_limit','quota','network_error','request_deadline','invalid_response','empty_response','invalid_definition','duplicate_meaning','storage_error','cancelled','interrupted','unknown','worker_error','model_unavailable'}
local reasonCodes={};for i,v in ipairs(reasons) do reasonCodes[v]=string.char(64+i) end
local function readReasons(base)
    local f,_,errno=io.open(path(base)..'.reasons','rb')
    if not f then if errno==2 then return '' end;return nil,'reasons_unavailable' end
    local s=f:read(Inbox.max_events+1) or '';f:close()
    if #s>Inbox.max_events or s:find('[^%-A-'..string.char(64+#reasons)..']') then return nil,'reasons_corrupt' end
    return s
end
local function recordReason(base,i,reason)
    local s,e=readReasons(base);if not s then return nil,e end
    if #s<i then s=s..string.rep('-',i-#s) end
    local v=reason and (reasonCodes[reason] or reasonCodes.unknown) or '-'
    if s:sub(i,i)==v then return true end
    s=s:sub(1,i-1)..v..s:sub(i+1)
    local p=path(base)..'.reasons';local f=io.open(p..'.tmp','wb');if not f then return nil,'reasons_write_failed' end
    local w=f:write(s);local c=f:close()
    if not w or not c or not os.rename(p..'.tmp',p) then os.remove(p..'.tmp');return nil,'reasons_write_failed' end
    return true
end
function M.record(sequence,state,completed,quantity,reason)
    if type(sequence)~='number' or sequence%1~=0 or sequence<1 or sequence>Inbox.max_sequence then return nil,'invalid_sequence' end
    local code=({saved='S',failed='F',skipped='K'})[state]
    if not code or type(completed)~='number' or type(quantity)~='number' or completed%1~=0 or quantity%1~=0 or completed<0 or completed>quantity or quantity>5 or (code=='S' and (completed~=quantity or quantity==0)) then return nil,'invalid_result' end
    local q,e=Inbox.summary();if not q then return nil,e end
    if sequence<=q.base or sequence>q.pending then return nil,'invalid_sequence' end
    local s,e=read(q.base);if not s then return nil,e end
    local at=(sequence-q.base-1)*3
    if #s<at then s=s..string.rep('U00',(at-#s)/3) end
    local v=code..completed..quantity
    local reasonWarning
    if reason or s:sub(at+1,at+3):match('^[FK]') then
        local ok,why=recordReason(q.base,sequence-q.base,reason);if not ok then reasonWarning=why end
    end
    if s:sub(at+1,at+3)==v then return not reasonWarning,reasonWarning end
    s=s:sub(1,at)..v..s:sub(at+4)
    local p=path(q.base);local f=io.open(p..'.tmp','wb');if not f then return nil,'results_write_failed' end
    local w=f:write(s);local c=f:close()
    if not w or not c or not os.rename(p..'.tmp',p) then os.remove(p..'.tmp');return nil,'results_write_failed' end
    return not reasonWarning,reasonWarning
end
-- Only validated successful results are eligible for context compaction.
function M.savedThrough(cursor)
    local q,e=Inbox.summary();if not q then return nil,e end
    local s,e=read(q.base);if not s then return nil,e end
    local out={}
    for i=1,math.min(cursor-q.base,#s/3) do if s:sub(i*3-2,i*3-2)=='S' then out[q.base+i]=true end end
    return out
end
function M.snapshot(cursor,active,status,warning,base)
    local q,e=Inbox.summary();if not q then return nil,e end
    if type(cursor)~='number' or cursor<q.base or cursor%1~=0 or cursor>q.pending then return nil,'cursor_invalid' end
    local events,e,b=Inbox.monitorEntries(base);if not events then return nil,e end
    local ledger,err=read(b);ledger=ledger or ''
    local reasonLog,reasonErr=readReasons(b);reasonLog=reasonLog or ''
    local bases,archiveErr=Inbox.segments()
    local out={total=#events,processed=math.min(#events,cursor-b),base=b,activeBase=q.base,segments=bases,status=status,warning=warning or err or reasonErr or archiveErr or ((q.count>=Inbox.max_events or q.capacityRejected) and cursor<q.pending and 'queue_capacity' or nil),rows={},saved=0,failed=0,skipped=0,pending=0,generating=0,unknown=0}
    for _,event in ipairs(events) do
        local n=event.sequence;local row={sequence=n,word=event.word,book=event.book_title,state='pending',retry_of=event.retry_of}
        if n<=cursor then
            local i=n-b;local v=ledger:sub(i*3-2,i*3);row.state=({S='saved',F='failed',K='skipped'})[v:sub(1,1)] or 'unknown'
            if row.state=='skipped' or row.state=='failed' then local code=reasonLog:byte(i);row.reason=code and reasons[code-64] end
            if row.state~='unknown' then row.completed=tonumber(v:sub(2,2));row.quantity=tonumber(v:sub(3,3));if row.quantity==0 then row.quantity=nil;row.completed=nil end end
        elseif active and n==active.sequence then
            row.state=active.state;row.completed=active.completed;row.quantity=active.quantity;row.reason=active.reason
        end
        out.rows[#out.rows+1]=row;out[row.state]=out[row.state]+1
    end
    return out
end
return M
