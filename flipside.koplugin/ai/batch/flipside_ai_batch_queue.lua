-- Batch AI Define stage 2. Local persistent queue; no worker, UI or meaning writes.
-- Single owner on the KOReader UI process. Workers must NEVER open this file.
local M={}
local X=require('flipside_ai_context')
local Meta=require('flipside_ai_generation_metadata')
local Prefs=require('flipside_ai_preferences')
local Recovery=require('flipside_ai_batch_recovery')
local HISTORY_LIMIT=20
local CAP=128*1024*1024
local MAX_TASKS=100000
local MAX_LINE=256*1024
local owners={}
local function validJob(v) return type(v)=='string' and #v<=96 and v:match('^[%w_%-]+$')~=nil end
local function newJob()
    -- Android may have no writable /tmp. LuaJIT os.tmpname can raise,
    -- not merely return nil. A job identity needs entropy, not a file.
    local ok,raw=pcall(function()
        local f=io.open('/dev/urandom','rb');if not f then return nil end
        local data=f:read(16);f:close();return data
    end)
    if not ok or type(raw)~='string' or #raw~=16 then return nil end
    local id=tostring(os.time())..'-'..(raw:gsub('.',function(c) return string.format('%02x',c:byte()) end))
    return validJob(id) and id or nil
end
local Q={};Q.__index=Q
local function integer(v,min,max) return type(v)=='number' and v>=min and v<=max and v%1==0 end
local function copy(t) local r={};for k,v in pairs(t) do r[k]=type(v)=='table' and copy(v) or v end;return r end
local function path(sequence)
    local dir=require('datastorage'):getSettingsDir()
    if sequence==nil then return dir..'/flipside_ai_batch_queue.jsonl' end
    assert(integer(sequence,1,9007199254740991),'invalid auto sequence')
    return dir..'/flipside_ai_auto_job_'..string.format('%.0f',sequence)..'.jsonl'
end
function M.manualExists()
    local f,_,errno=io.open(path(),'rb')
    if f then f:close();return true end
    return errno~=2 -- fail closed on an inaccessible manual queue
end
local function reason(v)
    local allowed={network_error=true,request_deadline=true,invalid_response=true,empty_response=true,invalid_definition=true,
        duplicate_meaning=true,storage_error=true,card_deleted=true,context_changed=true,existing_meaning=true,deleted_today=true,
        rate_limit=true,quota=true,authentication=true,cancelled=true,interrupted=true,unknown=true,worker_error=true}
    return allowed[v] and v or 'unknown'
end
local function settings(cfg)
    if type(cfg)~='table' or not X.validLanguage(cfg.definition_language) then return nil end
    local v=Meta.capture(cfg,cfg,'generate');if not v then return nil end
    if v.source=='api' and not v.provider then return nil end
    -- Freeze only safe settings, not the API key, session or whole provider profile.
    -- Actual model choice/credentials are resolved by the later worker.
    for _,field in ipairs(Recovery.preferenceFields) do
        if cfg[field]~=nil then
            if not Recovery.validPreference(field,cfg[field]) then return nil end
            v[field]=cfg[field]
        end
    end
    return v
end
local function validateSettings(v)
    local out=Meta.clean(v)
    if not out or out.action~='generate' or not out.source or (out.source=='api' and not out.provider)
        or type(out.faster_models)~='boolean' then return nil end
    for _,field in ipairs(Recovery.preferenceFields) do
        if v[field]~=nil then
            if not Recovery.validPreference(field,v[field]) then return nil end
            out[field]=v[field]
        end
    end
    out.model=nil;out.generated_at=nil;out.edited=nil
    return out
end
-- Manual retry may change generation preferences, never credentials, provider,
-- source, quantity, context or job identity. Persist the selection atomically
-- with the retry event so replay and crash reconciliation use the same language.
local function retrySettings(q,preferences)
    if preferences==nil then return q.header.settings end
    if type(preferences)~='table' or q.mode~='completed' or q.pending~=0 then return nil end
    local out=copy(q.header.settings)
    for field,value in pairs(preferences) do
        if field=='definition_language' then
            if not X.validLanguage(value) then return nil end
        elseif Recovery.validPreference(field,value) then
            -- Whitelisted recovery preference.
        elseif not Prefs.valid(field,value) then return nil end
        out[field]=value
    end
    if Prefs.isMixed(out.definition_type)~=Prefs.isMixed(q.header.settings.definition_type) then return nil end
    return validateSettings(out)
end
local function scope(v)
    if type(v)~='table' or type(v.filter)~='table' then return nil end
    local k=v.filter.kind
    if v.scope=='all' and k~='all' or v.scope=='book' and k~='book' then return nil end
    if v.scope~='all' and v.scope~='book' and v.scope~='collection' then return nil end
    if not ({all=true,book=true,today=true,yesterday=true,never_reviewed=true})[k] then return nil end
    local f={kind=k};if k=='book' then if type(v.filter.book)~='string' or v.filter.book=='' then return nil end;f.book=v.filter.book end
    return {scope=v.scope,filter=f}
end
local function task(t,quantity,mode)
    if type(t)~='table' or type(t.context)~='table' or type(t.word)~='string' or #t.word>512 then return nil end
    local c=t.context
    local clean=X.capture({word=t.word,highlight=c.target,book=c.book},c.front,c.hidden)
    if not clean or c.word~=clean.word or c.target~=clean.target or c.front~=clean.front or c.hidden~=clean.hidden or c.book~=clean.book then return nil end
    if #c.book>12000 or t.context_key~=X.key(c,'') then return nil end
    local generates=mode=='add' and 0 or 1
    if t.meanings_per_card~=quantity or t.generate_count~=generates or t.add_count~=quantity-generates then return nil end
    local baseline
    if mode=='add' then baseline=require('flipside_ai_batch_baseline').clean(t.baseline);if not baseline then return nil end
    elseif t.baseline~=nil then return nil end
    if t.created~=nil and not integer(t.created,0,1e12) then return nil end
    return {word=t.word,context=clean,context_key=t.context_key,created=t.created,baseline=baseline,completed=0,state='pending'}
end
local function new(p,h)
    return setmetatable({path=p,header=h,tasks={},mode='ready',seq=0,cursor=1,pending=0,bytes=0},Q)
end
local function encode(v)
    local ok,s=pcall(require('json').encode,v)
    if not ok or type(s)~='string' then return nil end
    -- JSON encoders may pretty-print; literal CR/LF inside JSON strings are escaped.
    s=s:gsub('[\r\n]','')
    if #s>MAX_LINE then return nil end
    return s..'\n'
end
local function decode(s)
    local ok,v=pcall(require('json').decode,s);if ok and type(v)=='table' then return v end
end
-- A final sweep is selected atomically with the last first-pass finish.
-- The explicit journal flag preserves old replay semantics and prevents a
-- crash between completion and the selection of failed cards.
local function contentEligible(completed,diagnostic,smart)
    return (completed==0 and Recovery.isFirstBlock(diagnostic))
        or (smart and Recovery.isLinguisticBlock(diagnostic))
end
local function eligible(t,smart)
    local last=t.history and t.history[#t.history]
    return last and ((t.state=='failed' and Recovery.canDefer(last.diagnostic))
        or (t.state=='skipped' and contentEligible(t.completed,last.diagnostic,smart)))
end
local function canSweep(q,e,t,a,diagnostic,smart)
    if not Recovery.finalEnabled(q.header.settings) or q.deferred_used or q.pending~=1 or (q.mode~='running' and q.mode~='paused') then return false end
    if e.outcome~='failed' and e.outcome~='skipped' and not (e.outcome=='saved' and a.slot==q.header.quantity) then return false end
    -- If the last request hit a global hard error, retain the manual controls.
    if diagnostic and Recovery.shouldPause(diagnostic) and diagnostic.category~='network' then return false end
    if e.outcome=='failed' and Recovery.canDefer(diagnostic) then return true end
    if e.outcome=='skipped' and contentEligible(t.completed,diagnostic,smart) then return true end
    for _,v in ipairs(q.tasks) do if eligible(v,smart) then return true end end
    return false
end
local function reopenFailed(q,id,t)
    t.state='pending';t.reason=nil;t.auto_retries=nil;t.retry_diagnostic=nil
    q.pending=q.pending+1;q.cursor=math.min(q.cursor,id)
end
-- Validate transitions on replay and before writing; apply only after durable close.
local function transition(q,e,apply)
    if type(e)~='table' or e.seq~=q.seq+1 then return false end
    local op=e.op;local t=q.tasks[e.id];local a=q.active
    if op=='start' then
        if a or (q.mode~='ready' and q.mode~='paused' and q.mode~='stopped') or q.pending==0 then return false end
        if apply then q.mode='running' end
    elseif op=='pause' then
        if q.mode~='running' then return false end
        if apply then q.mode='paused' end
    elseif op=='stop' then
        if q.mode=='stopped' then return false end
        if apply then q.mode='stopped' end
    elseif op=='claim' then
        if q.mode~='running' or a or not t or t.state~='pending' or e.slot~=t.completed+1 then return false end
        if e.at~=nil and not integer(e.at,0,1e12) then return false end
        if apply then
            t.state='generating';q.active={id=e.id,slot=e.slot,token=e.seq,at=e.at}
            t.attempt_counts=t.attempt_counts or {};t.attempt_counts[e.slot]=(t.attempt_counts[e.slot] or 0)+1
        end
    elseif op=='finish' then
        if not a or a.id~=e.id or a.token~=e.token or not t or t.state~='generating' then return false end
        if not ({saved=true,failed=true,skipped=true,requeue=true,retry_auto=true})[e.outcome] then return false end
        if e.outcome=='requeue' and q.mode=='running' then return false end
        if (e.outcome=='failed' or e.outcome=='skipped') and reason(e.reason)~=e.reason then return false end
        if e.at~=nil and not integer(e.at,0,1e12) then return false end
        local diagnostic=e.diagnostic and Recovery.clean(e.diagnostic)
        if e.diagnostic~=nil then
            if not diagnostic or diagnostic.reason~=e.reason then return false end
            for k,v in pairs(e.diagnostic) do if diagnostic[k]~=v then return false end end
        end
        if e.outcome=='retry_auto' then
            if (q.mode~='running' and q.mode~='paused') or not diagnostic
                or not Recovery.canRetry(diagnostic,t.auto_retries or 0,q.header.settings,q.header.mode~='add' and a.slot==1 and "generate" or "add")
                or (diagnostic.next_fallback and q.header.settings.batch_model_fallback~=true) then return false end
        end
        -- New journal flag opts into the wider selection. Old deferred=true
        -- records replay with their original eligibility, never reopening new cards.
        if e.smart_deferred~=nil and (e.smart_deferred~=true or e.deferred~=true) then return false end
        if e.deferred~=nil and (e.deferred~=true or not canSweep(q,e,t,a,diagnostic,e.smart_deferred)) then return false end
        if apply then
            t.history=t.history or {}
            t.history[#t.history+1]={slot=a.slot,token=a.token,started_at=a.at,finished_at=e.at,outcome=e.outcome,
                reason=e.reason,diagnostic=diagnostic}
            if #t.history>HISTORY_LIMIT then table.remove(t.history,1) end
            q.active=nil;q.recovery_required=nil;t.reason=nil
            if e.outcome=='saved' then
                t.completed=t.completed+1;t.state=t.completed==q.header.quantity and 'saved' or 'pending';t.auto_retries=nil;t.retry_diagnostic=nil
            elseif e.outcome=='retry_auto' then
                t.state='pending';t.auto_retries=(t.auto_retries or 0)+1;t.retry_diagnostic=diagnostic
            elseif e.outcome=='requeue' then t.state='pending'
            else t.state=e.outcome;t.reason=e.reason end
            if t.state~='pending' then q.pending=q.pending-1;q.cursor=math.max(q.cursor,e.id+1)
            else q.cursor=math.min(q.cursor,e.id) end
            if e.deferred then
                q.deferred_used=true;q.deferred_active=true
                for id,v in ipairs(q.tasks) do
                    if eligible(v,e.smart_deferred) then
                        local last=v.history[#v.history]
                        local content=e.smart_deferred and v.state=='skipped'
                        reopenFailed(q,id,v)
                        -- Keep the linguistic reason for a targeted prompt in the
                        -- new round, but never inherit a model/constraint fallback.
                        if content then
                            v.retry_diagnostic=copy(last.diagnostic)
                            v.retry_diagnostic.next_fallback=nil
                            v.retry_diagnostic.fallback_required=nil
                            v.retry_diagnostic.next_adaptive=nil
                        end
                    end
                end
            end
            if q.pending==0 and q.mode~='stopped' then q.mode='completed';q.deferred_active=nil end
        end
    elseif op=='retry' then
        local prefs=retrySettings(q,e.preferences);if not prefs then return false end
        if a or q.mode=='running' or q.mode=='stopped' or not t or t.state~='failed' then return false end
        if apply then q.header.settings=prefs;reopenFailed(q,e.id,t);q.deferred_used=true;q.deferred_active=nil;q.mode='paused' end
    elseif op=='retry_all' then
        -- One journal event: replay either selects every failed task or none.
        if a or q.mode~='completed' or q.pending~=0 then return false end
        local prefs=retrySettings(q,e.preferences);if not prefs then return false end
        local count=0
        for id,task in ipairs(q.tasks) do
            if task.state=='failed' then
                count=count+1
                if apply then
                    task.state='pending';task.reason=nil;task.auto_retries=nil;task.retry_diagnostic=nil
                    q.pending=q.pending+1;q.cursor=math.min(q.cursor,id)
                end
            end
        end
        if count==0 then return false end
        if apply then q.header.settings=prefs;q.deferred_used=true;q.deferred_active=nil;q.mode='paused' end
    else return false end
    if apply then q.seq=e.seq end
    return true
end
local function usable(q) return owners[q.path]==q and not q.poisoned end
local function record(q,e)
    if not usable(q) then return nil,'queue_unavailable' end
    e.seq=q.seq+1
    if not transition(q,e,false) then return nil,'invalid_transition' end
    local raw=encode(e);if not raw or q.bytes+#raw>CAP then return nil,'queue_limit' end
    local f=io.open(q.path,'ab');if not f then q.poisoned=true;return nil,'queue_write_failed' end
    local w=f:write(raw);local c=f:close()
    if not w or not c then q.poisoned=true;return nil,'queue_write_failed' end
    q.bytes=q.bytes+#raw;transition(q,e,true);return true
end
local function view(q,id,slot,token)
    local t=q.tasks[id];return {id=id,word=t.word,context=copy(t.context),context_key=t.context_key,created=t.created,
        slot=slot,token=token,auto_retries=t.auto_retries or 0,retry_diagnostic=t.retry_diagnostic and copy(t.retry_diagnostic),job_id=q.header.job_id,action=q.header.mode~='add' and slot==1 and 'generate' or 'add',baseline=t.baseline and copy(t.baseline),settings=copy(q.header.settings),meanings_per_card=q.header.quantity}
end
function Q:start() return record(self,{op='start'}) end
function Q:pause() return record(self,{op='pause'}) end
function Q:stop() return record(self,{op='stop'}) end
function Q:claim()
    if not usable(self) or self.mode~='running' or self.active then return nil,'queue_not_ready' end
    if self.pending==0 then return nil,'queue_complete' end
    local id=self.cursor;while id<=#self.tasks and self.tasks[id].state~='pending' do id=id+1 end
    if id>#self.tasks then return nil,'queue_inconsistent' end
    local slot=self.tasks[id].completed+1
    local ok,e=record(self,{op='claim',id=id,slot=slot,at=os.time()});if not ok then return nil,e end
    self.cursor=id;return view(self,id,slot,self.active.token)
end
-- `saved` means the storage layer confirmed one NEW meaning, not merely HTTP success.
-- A linguistic block can be retried or skipped without losing earlier saves.
function Q:finish(token,outcome,why,diagnostic,allowDeferred)
    if not self.active then return nil,'no_active_task' end
    local a=self.active
    local e={op='finish',id=a.id,token=token,outcome=outcome,reason=reason(why),at=os.time(),diagnostic=diagnostic}
    if allowDeferred and canSweep(self,e,self.tasks[a.id],a,diagnostic,true) then e.deferred=true;e.smart_deferred=true end
    return record(self,e)
end
function Q:retry(id,preferences) return record(self,{op='retry',id=id,preferences=preferences}) end
function Q:retryAll(preferences) return record(self,{op='retry_all',preferences=preferences}) end
function Q:recovery()
    if not usable(self) or not self.recovery_required or not self.active then return nil end
    local a=self.active;return view(self,a.id,a.slot,a.token)
end
function Q:summary()
    if not usable(self) then return nil,'queue_unavailable' end
    local r={total=#self.tasks,quantity=self.header.quantity,saved=0,failed=0,skipped=0,pending=0,generating=0,cancelled=0,
        meanings_saved=0,remaining_requests=0,recovery_required=self.recovery_required==true,mode=self.mode,deferred_active=self.deferred_active==true}
    for _,t in ipairs(self.tasks) do
        local state=t.state
        if self.mode=='stopped' and state=='pending' then state='cancelled' end
        if self.recovery_required and state=='generating' then state='pending' end
        r[state]=r[state]+1;r.meanings_saved=r.meanings_saved+t.completed
        if state=='pending' or state=='generating' then r.remaining_requests=r.remaining_requests+self.header.quantity-t.completed end
    end
    if self.pending==0 and self.mode~='stopped' then r.mode='completed' end
    return r
end
function Q:failed()
    if not usable(self) then return nil,'queue_unavailable' end
    local rows={};for id,t in ipairs(self.tasks) do if t.state=='failed' then rows[#rows+1]={id=id,word=t.word,reason=t.reason,completed=t.completed,missing=self.header.quantity-t.completed} end end
    return rows
end
-- Read-only copies; full journal stays on disk, bounded recent history in memory.
function Q:attemptHistory(id)
    if not usable(self) or not self.tasks[id] then return nil,'invalid_task' end
    local t=self.tasks[id];local active=self.active and self.active.id==id and copy(self.active) or nil
    return {counts=copy(t.attempt_counts or {}),recent=copy(t.history or {}),active=active}
end
function Q:close() if owners[self.path]==self then owners[self.path]=nil end end
-- Explicit discard only for terminal jobs, never a pending/interrupted queue.
function Q:discard()
    if not usable(self) or self.active or (self.mode~='stopped' and self.pending~=0) then return nil,'queue_not_terminal' end
    if not os.remove(self.path) then return nil,'queue_write_failed' end
    self:close();return true
end
local function header(plan,cfg)
    if type(plan)~='table' or type(plan.tasks)~='table' or not integer(plan.meanings_per_card,1,5) or #plan.tasks>MAX_TASKS then return nil end
    if plan.mode~=nil and plan.mode~='generate' and plan.mode~='add' then return nil end
    local s=scope(plan);local prefs=settings(cfg)
    if not s or not prefs or plan.estimated_requests~=#plan.tasks*plan.meanings_per_card then return nil end
    if Prefs.isMixed(prefs.definition_type) and plan.meanings_per_card~=3 then return nil end
    local job=newJob();if not job then return nil end
    return {kind='header',version=1,job_id=job,quantity=plan.meanings_per_card,mode=plan.mode=='add' and 'add' or nil,total=#plan.tasks,scope=s.scope,filter=s.filter,settings=prefs}
end
local function create(plan,cfg,sequence)
    local p=path(sequence);if owners[p] then return nil,'queue_busy' end
    local old,_,errno=io.open(p,'rb');if old then old:close();return nil,'queue_exists' elseif errno~=2 then return nil,'queue_unavailable' end
    local h=header(plan,cfg);if not h or (sequence and h.mode=='add' and h.total~=1) then return nil,'invalid_plan' end
    local q=new(p,h);local seen={}
    local tmp=p..'.tmp';local f=io.open(tmp,'wb');if not f then return nil,'queue_write_failed' end
    local function put(v) local raw=encode(v);if not raw or q.bytes+#raw>CAP then return false end;if not f:write(raw) then return false end;q.bytes=q.bytes+#raw;return true end
    local ok=put(h);local err='queue_write_failed'
    if ok then for id,t in ipairs(plan.tasks) do
        local v=task(t,h.quantity,h.mode)
        if not v or seen[v.context_key] then ok=false;err='invalid_plan';break end
        seen[v.context_key]=true;q.tasks[id]=v
        if not put({kind='task',id=id,word=v.word,context=v.context,context_key=v.context_key,created=v.created,
            baseline=v.baseline and require('flipside_ai_batch_baseline').encode(v.baseline),meanings_per_card=h.quantity,generate_count=h.mode=='add' and 0 or 1,add_count=h.quantity-(h.mode=='add' and 0 or 1)}) then ok=false;break end
    end end
    if ok and #q.tasks~=h.total then ok=false;err='invalid_plan' end
    if ok then ok=put({kind='commit',total=h.total}) end
    local closed=f:close()
    if not ok or not closed or not os.rename(tmp,p) then os.remove(tmp);return nil,err end
    q.pending=#q.tasks;owners[p]=q;return q
end
-- An interrupted append may leave an unterminated last line. Only this tail
-- can be removed; malformed complete records/invalid transitions fail closed.
local function repair(p,bytes)
    local f=io.open(p,'rb');local tmp=p..'.repair';local out=io.open(tmp,'wb')
    if not f or not out then if f then f:close() end;if out then out:close() end;os.remove(tmp);return false end
    local left=bytes;local ok=true
    while left>0 do local s=f:read(math.min(65536,left));if not s or #s==0 or not out:write(s) then ok=false;break end;left=left-#s end
    f:close();local c=out:close();if ok and c and os.rename(tmp,p) then return true end;os.remove(tmp);return false
end
local function open(sequence)
    local p=path(sequence);if owners[p] then return nil,'queue_busy' end
    local f,_,errno=io.open(p,'rb');if not f then return nil,errno==2 and 'no_queue' or 'queue_unavailable' end
    local size=f:seek('end');f:seek('set',0)
    if not size or size>CAP then f:close();return nil,'queue_limit' end
    local q,committed,tail;local seen={};local invalid=false
    while true do
        local before=f:seek();local s=f:read('*l');if not s then break end
        local after=f:seek()
        if after-before==#s then tail=before;break end
        if #s>MAX_LINE then invalid=true;break end
        local v=decode(s);if not v then invalid=true;break end
        if not q then
            local sc=scope(v);local prefs=validateSettings(v.settings)
            if v.kind~='header' or v.version~=1 or (v.job_id~=nil and not validJob(v.job_id)) or not sc or not prefs or not integer(v.quantity,1,5) or not integer(v.total,0,MAX_TASKS) then invalid=true;break end
            if Prefs.isMixed(prefs.definition_type) and v.quantity~=3 then invalid=true;break end
            if v.mode~=nil and (v.mode~='add' or (sequence and v.total~=1)) then invalid=true;break end
            q=new(p,{kind='header',version=1,job_id=v.job_id,quantity=v.quantity,mode=v.mode,total=v.total,scope=sc.scope,filter=sc.filter,settings=prefs})
        elseif not committed then
            if v.kind=='task' and v.id==#q.tasks+1 and v.id<=q.header.total then
                local t=task(v,q.header.quantity,q.header.mode);if not t or seen[t.context_key] then invalid=true;break end
                seen[t.context_key]=true;q.tasks[v.id]=t
            elseif v.kind=='commit' and v.total==q.header.total and #q.tasks==v.total then committed=true;q.pending=#q.tasks
            else invalid=true;break end
        elseif not transition(q,v,true) then invalid=true;break end
    end
    f:close();if invalid or not committed then return nil,'queue_corrupt' end
    if tail and not repair(p,tail) then return nil,'queue_write_failed' end
    q.bytes=tail or size;owners[p]=q
    if q.mode=='running' then local ok,e=q:pause();if not ok then q:close();return nil,e end end
    -- Never guess whether a meaning was already written before interruption.
    -- Later storage reconciliation must explicitly finish/requeue this token.
    if q.active then q.recovery_required=true end
    return q
end
-- Preserve legacy calling semantics: callers may pass all results of Config.batch.
function M.create(plan,cfg) return create(plan,cfg) end
function M.open() return open() end
function M.createAuto(plan,cfg,sequence) return create(plan,cfg,sequence) end
function M.openAuto(sequence) return open(sequence) end
return M
