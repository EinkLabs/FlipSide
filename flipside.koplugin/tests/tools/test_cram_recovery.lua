-- Host tests: actual pure-Lua merge and restore, production widget methods
-- with KOReader I/O/UI doubles. Optional fixture from read-only real data.
package.path='./?.lua;'..package.path
local M=require('lib.sync.flipside_cram_merge')
local I=require('lib.review.flipside_intensive')
local C=require('lib.sync.flipside_sync_utils')
local function copy(x) if type(x)~='table' then return x end local y={} for k,v in pairs(x) do y[k]=copy(v) end return y end
local slot='intensive\tall\t'
local function item(w,c) return {word=w,created=c} end
local function checkpoint(completed,queue) return {snapshots={[slot]={version=1,completed=completed,queue=queue or {},attempts=10,correct=8,missed=2}},stats={},evidence={}} end
local base=checkpoint({item('a',10),item('b',11)})
local loc=checkpoint({item('a',10)})
local remote=copy(base)
local function present() return 'present' end
local function recover(l,r,b,g) return M.recoverMissingCompleted(l,r,b,g or present,C.sameData) end
local function guard(l,b) return M.checkRestoration(l.snapshots,l.stats,b.snapshots,b.stats,nil,l.evidence,b.evidence) end
assert(not guard(loc,base))
local repaired,n=recover(loc,remote,base); assert(n==1 and guard(repaired,base)); assert(C.sameData(repaired.snapshots,base.snapshots)); assert(#loc.snapshots[slot].completed==1)
local again,n2=recover(repaired,remote,base); assert(n2==0 and C.sameData(again,repaired))
for i=1,5 do local merged,conflicts=M.merge(repaired.snapshots,remote.snapshots,base.snapshots); assert(conflicts==0 and C.sameData(merged,base.snapshots)); repaired.snapshots=merged end
for _,status in ipairs({'deleted','unknown',false}) do local _,n3=recover(loc,remote,base,function() return status end); assert(n3==0) end
local _,n3=recover(loc,remote,base,function() return nil end); assert(n3==0)
local changed=copy(remote); changed.snapshots[slot].correct=9; assert(select(2,recover(loc,changed,base))==0)
changed=copy(loc); changed.snapshots[slot].attempts=11; assert(select(2,recover(changed,remote,base))==0)
changed=copy(loc); changed.snapshots[slot].completed[1].created=99; assert(select(2,recover(changed,remote,base))==0)
changed=copy(loc); changed.snapshots[slot].queue={item('b',11)}; changed.snapshots[slot].queue[1].streak=0; assert(select(2,recover(changed,remote,base))==0)
changed=copy(loc); changed.evidence=M.recordUndo({},base.snapshots,loc.snapshots,{[slot]=true},'b'); assert(guard(changed,base)); assert(select(2,recover(changed,remote,base))==0)
changed=copy(loc); changed.evidence=M.newReset({},base.snapshots,base.stats); assert(select(2,recover(changed,remote,base))==0)
assert(select(2,recover(loc,nil,base))==0)
local saved=base.snapshots[slot]; local cards={a=item('a',10),b=item('b',11)}
assert(I.canRestore(saved,cards)); assert(#I.restore('intensive',saved,cards):snapshot().completed==2)
assert(not I.canRestore(saved,{a=cards.a})); assert(not I.canRestore(saved,{a=cards.a,b=item('b',12)})); assert(not I.canRestore(saved,{a=cards.a,b={word='b'}}))
assert(I.canRestore(saved,{a=cards.a},function(w,c) return w=='b' and c==11 end))
assert(#I.restore('intensive',saved,{a=cards.a}):snapshot().completed==1)
-- Exercise the actual restore + post-sync refresh methods.
local f=assert(io.open('lib/cards/flipside_flashcards.lua')); local source=f:read('*a'); f:close()
local function extract(a,b) local i=assert(source:find(a,1,true)); local j=assert(source:find(b,i+1,true)); return source:sub(i,j-1) end
local F={}; local status='unknown'
local env=setmetatable({Flashcards=F,Intensive=I,CramStore={key=function() return slot end,cardGenerationStatus=function() return status end},logger={warn=function() end},Diag={report=function() end}},{__index=_G})
assert(load(extract('function Flashcards:_initializeIntensive()', '-- Queue missed words in BOTH modes')..extract('function Flashcards:_sameLiveCatalog(', 'function Flashcards:requestSyncRefresh()'), 'widget','t',env))()
local old={cards.a,full_catalog=true}; local fresh={cards.a,cards.b,full_catalog=true}
local function widget(catalog,authoritative)
 local w=setmetatable({intensive_mode='intensive',all_cards=catalog,cards=catalog,_cram_store={get=function() return saved end},state='done',writes=0},{__index=F})
 function w:_persistIntensiveProgress() if self.training then self.writes=self.writes+1; self.last=self.training:snapshot() end end
 function w:_readFreshCatalog() return authoritative end
 function w:requestSyncRefresh() self._sync_refresh_pending=true end
 function w:reloadDeck(deck) self.all_cards=deck;self.cards=deck;self:_initializeIntensive();return true end
 function w:_render() end; function w:_refresh() end
 return w
end
local w=widget(old,fresh); w:_initializeIntensive(); assert(not w.training and w.writes==0 and w._sync_refresh_pending); assert(w:_applySyncRefresh()); assert(w.writes==1 and #w.last.completed==2)
w=widget(old,nil); w:_initializeIntensive(); assert(not w.training and w.writes==0 and w._cram_unavailable)
w=widget(old,old); w:_initializeIntensive(); assert(not w.training and w.writes==0)
status='deleted'; w=widget(old,old); w:_initializeIntensive(); assert(w.writes==1 and #w.last.completed==1)
status='unknown'; w=widget(fresh,fresh); w._cram_import_pending=true; assert(w:_applySyncRefresh() and w.writes==1 and #w.last.completed==2)
-- Ensure the cloud path defers the rebuild rather than persisting via stale UI.
local cf=assert(io.open('lib/sync/flipside_cram_cloud.lua')); local cloud=cf:read('*a'); cf:close()
assert(cloud:find('widget._cram_import_pending=true',1,true) and not cloud:find('widget:_initializeIntensive()',1,true))
assert(cloud:find('Merge.recoverMissingCompleted',1,true)<cloud:find('guardRestoration(effective_local,base,deleted)',1,true))
print('PASS synthetic CRAM recovery, five repeated merges, deletion/Undo/reset, catalog reload and failure guards')
if arg[1] then
 local fixture=assert(loadfile(arg[1]))(); local localState=fixture.localState; local base=fixture.base
 assert(not guard(localState,base))
 local result,count=recover(localState,copy(base),base,function(word,created) return fixture.generations[word..'\0'..tostring(created)] end)
 assert(count==5 and guard(result,base)); assert(#result.snapshots[slot].completed==14)
 assert(#localState.snapshots[slot].completed==9)
 assert(result.snapshots[slot].attempts==52 and result.snapshots[slot].correct==46 and result.snapshots[slot].missed==6)
 local merged,conflicts=M.merge(result.snapshots,base.snapshots,base.snapshots); assert(conflicts==0)
 assert(C.sameData(merged[slot],base.snapshots[slot])); assert(select(2,recover(result,base,base))==0)
 print('PASS real Android checkpoint: 5 restored, 9 -> 14; counters 52/46/6 unchanged; remote simulated from last verified base')
end
