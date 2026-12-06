-- Run from plugin root with texlua. Extract exact production functions;
-- stub KOReader and DB I/O, not the scheduling or confirmation logic.
local function source(path, start_marker, end_marker)
    local f=assert(io.open(path)); local s=f:read('*a'); f:close()
    local a=assert(s:find(start_marker,1,true)); local b=assert(s:find(end_marker,a+1,true))
    return s:sub(a,b-1)
end
local db={}
local now=1796420000
local fakeos={time=function() return now end}
local env=setmetatable({VocabularyBuilder=db,os=fakeos},{__index=_G})
assert(load(source('lib/database/flipside_db.lua','function VocabularyBuilder:gotOrForgot','function VocabularyBuilder:batchUpdateItems'),'scheduler','t',env))()
local saved, behavior, reads, writes, ratings
local function clone(t) local n={} for k,v in pairs(t) do n[k]=v end return n end
function db:hasWord()
    reads=reads+1
    if behavior=='readfail' and reads==2 then error('read unavailable') end
    return clone(saved)
end
local scheduler=db.gotOrForgot
function db:gotOrForgot(item,got) ratings=ratings+1; scheduler(self,item,got) end
function db:batchUpdateItems(items)
    writes=writes+1; assert(#items==1); local item=items[1]
    if behavior=='noop' then return end
    if behavior=='throw' then error('write failed') end
    saved=clone(item)
    if behavior=='hookfail' then error('post commit hook failed') end
    item.review_time=nil
end
env.vocabDB=function() return db end
env.isNeverReviewed=function(count,streak,review,created) return count==0 and review==created end
env.guarded=function(fn,...) return fn(...) end
env.Diag={report=function() end,event=function() end}
local answer=assert(load(source('lib/cards/flipside_flashcards.lua','local function answerCard(', '-- Remove one word through')..'\nreturn answerCard','answer','t',env))()
local function setup(mode)
    behavior=mode; reads=0; writes=0; ratings=0
    saved={word='test',review_count=2,streak_count=2,review_time=now-86400,due_time=now-100,create_time=now-100000}
    local card={word='test',created=saved.create_time,never_reviewed=false}
    local w={item_table={{word='test',review_count=99,streak_count=99,review_time=now-1,due_time=0},{word='other',review_time=nil}}}
    return w,card
end
local w,c=setup('normal'); assert(answer(w,c,true)); assert(saved.review_count==3 and saved.streak_count==3 and saved.due_time==now+86400); assert(c._answered_at==now and c._before.review_count==2 and w.item_table[1].review_time==nil); assert(writes==1)
w,c=setup('normal'); assert(answer(w,c,false)); assert(saved.review_count==1 and saved.streak_count==0 and saved.due_time==now+300)
w,c=setup('noop'); assert(not answer(w,c,true)); assert(c._answered_at==nil and saved.review_count==2); behavior='normal'; assert(answer(w,c,true)); assert(saved.review_count==3)
w,c=setup('throw'); assert(not answer(w,c,true)); assert(c._answered_at==nil and saved.review_count==2)
w,c=setup('readfail'); assert(not answer(w,c,true)); assert(c._pending_review_commit and saved.review_count==3); behavior='normal'; assert(not answer(w,c,false)); assert(answer(w,c,true)); assert(writes==1 and ratings==1 and saved.review_count==3)
w,c=setup('hookfail'); assert(answer(w,c,true)); assert(writes==1 and c._answered_at==now)
w,c=setup('normal'); w.item_table={}; assert(answer(w,c,true)); assert(saved.review_count==3)
print('PASS 7 review commit scenarios (production scheduler and confirmation; simulated DB)')
-- Exercise the real batch function against a transactional test double.
local disk, tx, mode, rolled, commits
local function stmt(kind)
    local a={}; function a:bind(...) self.args={...} end
    function a:step()
        if kind=='update' then
            if mode~='noop' then tx[self.args[5]]={self.args[1],self.args[2],self.args[3],self.args[4]} end
        else return tx[self.args[1]] end
    end
    function a:clearbind() self.args=nil; return self end
    function a:reset() return self end
    function a:close() end
    return a
end
local conn={}
function conn:prepare(sql) return stmt(sql:find('UPDATE vocabulary',1,true) and 'update' or 'select') end
function conn:exec(sql)
    if sql=='BEGIN IMMEDIATE;' then tx=clone(disk)
    elseif sql=='COMMIT;' then if mode=='commitfail' then error('commit failed') end; disk=tx; tx=nil; commits=commits+1
    elseif sql=='ROLLBACK;' then tx=nil; rolled=rolled+1 end
end
function conn:close() end
env.SQ3={open=function() return conn end}; env.logger={warn=function() end}
assert(load(source('lib/database/flipside_db.lua','function VocabularyBuilder:batchUpdateItems','function VocabularyBuilder:insertOrUpdate'),'batch','t',env))()
for _,m in ipairs({'normal','noop','commitfail'}) do
    disk={test={2,2,now-100,now-1}}; mode=m; rolled=0; commits=0
    local item={word='test',review_count=3,streak_count=3,review_time=now,due_time=now+86400}
    local ok=pcall(db.batchUpdateItems,db,{item})
    if m=='normal' then assert(ok and commits==1 and disk.test[1]==3 and item.review_time==nil)
    else assert(not ok and rolled==1 and commits==0 and disk.test[1]==2 and item.review_time==now) end
end
print('PASS 3 batch transaction scenarios (simulated SQLite API)')
