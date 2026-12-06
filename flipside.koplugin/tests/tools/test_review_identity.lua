-- Stage 4.1: execute production key, audit confirmation, journal and queue code
-- with a deterministic database API double; no user data is touched.
local function source(path, a, b)
    local f=assert(io.open(path)); local s=f:read('*a'); f:close()
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true))
    return s:sub(i,j-1)
end
local path='lib/statistics/flipside_learning_audit.lua'
local rows, changes, count, journal = {},0,0,os.tmpname()
local env=setmetatable({},{__index=_G})
env.trimWord=function(w) return type(w)=='string' and w~='' end
env.warn=function() end
env.reportSaveFailure=function(e) error(e) end
env.JOURNAL_PATH=journal
env.state={}; env.startRecord=function() return {total=0} end
env.updateRecord=function(r) r.total=r.total+1 end
env.withDB=function(fn) local ok,result=pcall(fn,{}); if ok then return result end; return nil,result end
env.sqlQuote=function(s) return "'"..s:gsub("'","''").."'" end
env.execute=function(_,sql,...)
    local a={...}
    if sql:find('INSERT OR IGNORE',1,true) then
        if rows[a[1]] then changes=0 else
            count=count+1; changes=1
            rows[a[1]]={key=a[1],word=a[2],time=a[3],got=a[4],mode=a[5],seq=count}
        end
    else error('unexpected SQL: '..sql) end
end
env.sqlRows=function(_,sql)
    if sql:find('SELECT changes()',1,true) then return {n={changes}} end
    local key=sql:match("event_key='([^']+)'")
    local row=rows[key]
    if not row then return {} end
    if sql:find('SELECT word, review_time',1,true) then
        return {word={row.word},review_time={row.time},got={row.got}}
    end
    local word=sql:match("e.word='([^']+)'")
    local at=tonumber(sql:match('e.review_time=(%d+)'))
    local got=tonumber(sql:match('e.got=(%d+)'))
    if row.word~=word or row.time~=at or row.got~=got then return {} end
    return {seq={row.seq},review_mode={row.mode},event_key={row.key}}
end
env.rebuildAll=function() end
local modes=source(path,'local function normalizeReviewMode','local SYNC_LIMIT')
local keys=source(path,'local seq = {value=0}','local function persistUndo')
local codecs=source(path,'local function encode(s)','local seq = {value=0}')
local j=source(path,'local function writeJournal','local function reportSaveFailure')
local audit=source(path,'local function storeAttempt','local function undoAttempt')
local context=source(path,'local activeAnswerModes = {}','-- A single Undo')
local a=assert(load(modes..codecs..keys..j..audit..context..[[
return {new=nextKey, begin=markAnswerMode, finish=clearAnswerMode,
  insert=insertEvent, confirm=confirmCommittedReview, store=storeAttempt,
  write=writeJournal, read=readJournal, replay=replayJournal}
]],'identity','t',env))()
local k1=a.begin('word','meaning'); assert(k1:match('^review%-v1:[0-9a-f]+:%d+$'))
assert(a.begin('word','meaning',k1)==k1); a.finish('word')
local k2=a.begin('word','meaning'); assert(k2~=k1)
local k3=a.begin('word','sentence'); assert(k3~=k2)
local now=1796420000
-- Same word, time, answer and SRS count are deliberately indistinguishable
-- except for their identity. Hook and fallback must not double count.
a.store('word',false,now,'meaning',k1)
local ok,_,id=a.confirm('word',false,now,'meaning',k1); assert(ok and id==k1)
assert(a.confirm('word',false,now,'meaning',k1)); assert(count==1 and env.state.word.total==1)
assert(a.confirm('word',false,now,'meaning',k2)); assert(count==2 and env.state.word.total==2)
assert(a.insert({key=k2,word='different',got=false,time=now,review_mode='meaning'})==nil)
assert(a.write({key=k3,word='word',time=now,got=true,review_mode='sentence'}))
local saved=a.read(); assert(#saved==1 and saved[1].key==k3 and saved[1].review_mode=='sentence')
assert(a.replay() and rows[k3].mode=='sentence' and count==3)
assert(a.replay() and count==3)
-- Separate initialization models a separate device/session; check actual entropy.
local fresh=assert(load(keys..'\nreturn nextKey','new-session','t',env))()
assert(fresh(true)~=k1)
-- Existing queue function consumes the same key from native hook and explicit confirmation.
local queue=assert(load([[local queue={}; local FLUSH_NOW_ROWS=400
local function flush() end; local function scheduleFlush() end
]]..source(path,'local function liveEventKey','-- Current-day snapshot recovery')..[[
return {enqueue=enqueue, rows=queue}
]],'queue','t',env))()
for _,key in ipairs({k1,k1,k2,k2,k3}) do
    queue.enqueue({type='review',word='word',time=now,count=0,key=key})
end
assert(#queue.rows==3)
for _,mode in ipairs{'adaptive_meaning','adaptive_contextual','adaptive_sentence'} do
    local key=a.begin('word',mode)
    assert(a.write({key=key,word='word',time=now,got=true,review_mode=mode}))
    assert(a.read()[1].review_mode==mode)
    assert(a.replay() and rows[key].mode==mode)
    assert(a.confirm('word',true,now,mode,key))
    a.finish('word')
end
assert(count==6)
os.remove(journal)
print('PASS Adaptive journal recovery and exact committed identity')
print('PASS identity reuse, distinct same-second responses, exact audit verification, conflict rejection, Sentence journal replay, session namespace, shared queue')
