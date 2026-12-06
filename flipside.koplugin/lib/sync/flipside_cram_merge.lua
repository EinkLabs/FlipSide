-- Conservative, pure-Lua, three-way merge of CRAM snapshots.
-- The original SRS and Learning Analysis databases are never modified here.
local M = {}
local MAX_SLOTS, MAX_ENTRIES = 500, 10000

local function integer(value)
    return type(value) == 'number' and value == value and value >= 0
        and value < 1000000000 and value % 1 == 0
end
local function timestamp(value)
    -- Dates in 2026 already exceed one billion seconds. Preserve original
    -- created timestamps, including large millisecond timestamps if present.
    return type(value)=='number' and value==value and value>=0
        and value<10000000000000 and value%1==0
end
local function validKey(key)
    return type(key) == 'string' and #key <= 1500
        and (key:match('^intensive\t') or key:match('^ultra\t'))
end
local function wordEntry(item, completed)
    if type(item) ~= 'table' or type(item.word) ~= 'string'
            or item.word == '' or #item.word > 1024 then error('Invalid CRAM word entry') end
    local created = item.created
    if created ~= nil and not timestamp(created) then error('Invalid CRAM word creation date') end
    if not completed and not integer(item.streak) then error('Invalid CRAM streak value') end
    return {word=item.word, created=created,
        kind=completed and 'completed' or 'queue',
        streak=completed and 0 or item.streak}
end
function M.normalizeSnapshots(snapshots)
    if type(snapshots) ~= 'table' then error('Invalid CRAM snapshot map') end
    local result, n = {}, 0
    for key, snap in pairs(snapshots) do
        n=n+1
        if n > MAX_SLOTS or not validKey(key) or type(snap) ~= 'table'
                or snap.version ~= 1 or type(snap.queue) ~= 'table'
                or type(snap.completed) ~= 'table' then
            error('Invalid or unsupported CRAM snapshot')
        end
        local copy={version=1,queue={},completed={}}
        for _,field in ipairs({'attempts','correct','missed'}) do
            local value = snap[field] or 0
            if not integer(value) then error('Invalid CRAM counter') end
            copy[field] = value
        end
        local seen, count = {}, 0
        for _,field in ipairs({'queue','completed'}) do
            local done = field == 'completed'
            for _,entry in ipairs(snap[field]) do
                count=count+1
                if count > MAX_ENTRIES then error('CRAM snapshot too large') end
                local item=wordEntry(entry,done)
                if seen[item.word] then error('Duplicate CRAM word in snapshot') end
                seen[item.word]=true
                copy[field][#copy[field]+1] = {word=item.word,created=item.created}
                if not done then copy[field][#copy[field]].streak=item.streak end
            end
        end
        result[key]=copy
    end
    return result
end
function M.normalizeStats(stats)
    if stats == nil then return {} end
    if type(stats) ~= 'table' then error('Invalid CRAM statistics') end
    local result={}
    for _,mode in ipairs({'intensive','ultra'}) do
        local src=stats[mode]
        if src ~= nil then
            if type(src) ~= 'table' then error('Invalid CRAM statistics bucket') end
            local bucket={}
            for _,field in ipairs({'correct','missed'}) do
                local v=src[field] or 0
                if not integer(v) then error('Invalid CRAM statistics count') end
                bucket[field]=v
            end
            result[mode]=bucket
        end
    end
    return result
end
local function states(snap)
    local t={}
    if snap then
        for i,item in ipairs(snap.queue) do
            t[item.word]={kind='queue',created=item.created,streak=item.streak,index=i}
        end
        for _,item in ipairs(snap.completed) do
            t[item.word]={kind='completed',created=item.created,streak=0}
        end
    end
    return t
end
local function equal(a,b)
    if not a or not b then return a==nil and b==nil end
    return a.kind==b.kind and a.created==b.created and a.streak==b.streak
end
-- Durable evidence for explicit Undo/reset only. A normal checkpoint never
-- manufactures permission to remove a word or reduce counters.
local function validId(id)
    return type(id)=='string' and #id==32 and id:match('^[0-9a-f]+$') ~= nil
end
function M.newOperationId()
    local f=assert(io.open('/dev/urandom','rb'))
    local bytes=f:read(16);f:close()
    assert(bytes and #bytes==16,'Cannot reserve CRAM operation ID')
    return (bytes:gsub('.',function(c)return string.format('%02x',c:byte()) end))
end
local function normalizedState(v)
    if type(v)~='table' or (v.kind~='queue' and v.kind~='completed') then
        error('Invalid CRAM Undo evidence state')
    end
    if v.created~=nil and not timestamp(v.created) then error('Invalid CRAM Undo creation') end
    if not integer(v.streak) then error('Invalid CRAM Undo streak') end
    return {kind=v.kind,created=v.created,streak=v.streak}
end
function M.normalizeEvidence(evidence)
    if evidence==nil then return {} end
    if type(evidence)~='table' then error('Invalid CRAM operation evidence') end
    local result={}
    if evidence.undos~=nil then
        if type(evidence.undos)~='table' then error('Invalid CRAM Undo evidence') end
        local n=0
        for slot,entries in pairs(evidence.undos) do
            if not validKey(slot) or type(entries)~='table' then error('Invalid CRAM Undo slot') end
            for word,v in pairs(entries) do
                n=n+1
                if n>MAX_ENTRIES or type(word)~='string' or #word==0 or #word>1024
                        or type(v)~='table' or not validId(v.id) or type(v.active)~='boolean' then
                    error('Invalid or excessive CRAM Undo evidence')
                end
                result.undos=result.undos or {};result.undos[slot]=result.undos[slot] or {}
                result.undos[slot][word]={id=v.id,active=v.active,before=normalizedState(v.before)}
            end
        end
    end
    if evidence.reset~=nil then
        local r=evidence.reset
        if type(r)~='table' or not validId(r.id) or (r.parent~=nil and not validId(r.parent))
                or type(r.before)~='table' or (r.stats_before~=nil and type(r.stats_before)~='table')
                or (r.stats_pending~=nil and type(r.stats_pending)~='table')
                or (r.stats_before~=nil and r.stats_pending~=nil) then
            error('Invalid CRAM reset evidence')
        end
        result.reset={id=r.id,parent=r.parent,before=M.normalizeSnapshots(r.before),
            stats_before=r.stats_before and M.normalizeStats(r.stats_before) or nil,
            stats_pending=r.stats_pending and M.normalizeStats(r.stats_pending) or nil}
    end
    return result
end
local function evidenceAt(e,slot,word)
    return e and e.undos and e.undos[slot] and e.undos[slot][word]
end
-- Invalidate the proof as soon as a word is queued again. Keep the operation
-- ID so a stale cloud checkpoint cannot replay that same removal.
function M.reconcileEvidence(evidence,snapshots)
    local out=M.normalizeEvidence(evidence)
    for slot,entries in pairs(out.undos or {}) do
        local present=states(snapshots[slot])
        for word,v in pairs(entries) do if present[word] then v.active=false end end
    end
    return out
end
function M.recordUndo(evidence,oldMap,newMap,slots,word)
    local out=M.reconcileEvidence(evidence,newMap)
    for slot in pairs(slots) do
        local before=states(oldMap[slot])[word]
        if before and not states(newMap[slot])[word] then
            out.undos=out.undos or {};out.undos[slot]=out.undos[slot] or {}
            out.undos[slot][word]={id=M.newOperationId(),active=true,before=normalizedState(before)}
        end
    end
    return M.normalizeEvidence(out)
end
function M.newReset(evidence,oldMap,oldStats)
    local out=M.normalizeEvidence(evidence)
    local parent=out.reset and out.reset.id
    out.reset={id=M.newOperationId(),parent=parent,before=M.normalizeSnapshots(oldMap),
        stats_pending=M.normalizeStats(oldStats)}
    -- Old Undo proofs are not refreshed by the reset.
    return out
end
function M.newResetSince(evidence,baseEvidence)
    local r=evidence and evidence.reset
    local b=baseEvidence and baseEvidence.reset
    if not r or (b and b.id==r.id) then return nil end
    if r.parent~=(b and b.id or nil) then
        error('CRAM reset lineage differs; keep both checkpoints and review backups')
    end
    return r
end
function M.combineEvidence(a,b,base,snapshots,reset)
    a,b,base=M.normalizeEvidence(a),M.normalizeEvidence(b),M.normalizeEvidence(base)
    local out={reset=reset or a.reset or b.reset or base.reset}
    local slots={}
    for _,e in ipairs({a,b,base}) do for slot in pairs(e.undos or {}) do slots[slot]=true end end
    for slot in pairs(slots) do
        local words={};local present=states(snapshots[slot])
        for _,e in ipairs({a,b,base}) do for word in pairs(e.undos and e.undos[slot] or {}) do words[word]=true end end
        for word in pairs(words) do
            local l,r,old=evidenceAt(a,slot,word),evidenceAt(b,slot,word),evidenceAt(base,slot,word)
            local selected
            if l and r and l.id==r.id then
                selected={id=l.id,before=l.before,active=l.active and r.active}
            elseif l and r then
                if old and l.id==old.id then selected=r
                elseif old and r.id==old.id then selected=l
                else error('Conflicting CRAM Undo evidence; no data replaced') end
            else selected=l or r or old end
            if selected then
                local active=selected.active and not present[word]
                if old and old.id==selected.id and not old.active then active=false end
                out.undos=out.undos or {};out.undos[slot]=out.undos[slot] or {}
                out.undos[slot][word]={id=selected.id,before=selected.before,active=active}
            end
        end
    end
    return M.normalizeEvidence(out)
end
local function choose(a,b,base)
    if equal(a,b) then return a, false end
    if equal(a,base) then return b, false end
    if equal(b,base) then return a, false end
    -- With no per-answer cross-device event order, concurrent changes to
    -- the same word cannot safely be resolved. Preserve both checkpoints
    -- instead of silently losing a recent Forgot or a mastered streak.
    if not a or not b then return a or b, true end
    return a, true
end
local function mergeCounter(localCount, remoteCount, baseCount)
    localCount, remoteCount = localCount or 0, remoteCount or 0
    if baseCount==nil then return math.max(localCount,remoteCount) end
    if localCount == baseCount then return remoteCount end
    if remoteCount == baseCount then return localCount end
    -- Counters are cumulative. Each side has incremented relative to the
    -- last jointly acknowledged value; add only the two increments.
    return math.min(999999999,math.max(baseCount,localCount)
        + math.max(0,remoteCount-baseCount))
end
local function mergeOne(localSnap,remoteSnap,baseSnap)
    local L,R,B=states(localSnap),states(remoteSnap),states(baseSnap)
    local merged={version=1,queue={},completed={}}
    for _,field in ipairs({'attempts','correct','missed'}) do
        merged[field]=mergeCounter(localSnap and localSnap[field],
            remoteSnap and remoteSnap[field],baseSnap and baseSnap[field])
    end
    local names, final, conflicts={}, {}, 0
    for name in pairs(L) do names[name]=true end
    for name in pairs(R) do names[name]=true end
    for name in pairs(B) do names[name]=true end
    for name in pairs(names) do
        local selected, conflict=choose(L[name],R[name],B[name])
        if selected then final[name]=selected end
        if conflict then conflicts=conflicts+1 end
    end
    -- Prefer the original local queue ordering. Remote-only words follow in
    -- their original relative order. Never create two copies of a word.
    local seen={}
    local function append(snap)
        if not snap then return end
        for _,item in ipairs(snap.queue) do
            if not seen[item.word] and final[item.word]
                    and final[item.word].kind=='queue' then
                seen[item.word]=true
                local chosen=final[item.word]
                merged.queue[#merged.queue+1]={word=item.word,
                    created=chosen.created,streak=chosen.streak}
            end
        end
    end
    append(localSnap);append(remoteSnap)
    local remaining={}
    for name,state in pairs(final) do
        if state.kind=='completed' then
            merged.completed[#merged.completed+1]={word=name,created=state.created}
        elseif not seen[name] then
            remaining[#remaining+1]=name
        end
    end
    table.sort(remaining)
    for _,name in ipairs(remaining) do
        local item=final[name]
        merged.queue[#merged.queue+1]={word=name,created=item.created,streak=item.streak}
    end
    table.sort(merged.completed,function(a,b) return a.word<b.word end)
    return merged,conflicts
end
-- A missing checkpoint is not evidence of a reset. Compare both sides to
-- the last acknowledged checkpoint before applying the ordinary three-way merge.
-- Only an independently verified card-generation deletion may authorize a missing
-- word. Counter decreases have no durable reset proof in the current wire format.
function M.checkRestoration(currentMap,currentStats,baseMap,baseStats,deleted,evidence,baseEvidence)
    local current=M.normalizeSnapshots(currentMap or {})
    local base=M.normalizeSnapshots(baseMap or {})
    evidence,baseEvidence=M.normalizeEvidence(evidence),M.normalizeEvidence(baseEvidence)
    local reset=M.newResetSince(evidence,baseEvidence)
    for slot,prior in pairs(base) do
        local snap=current[slot]
        local now=states(snap)
        for word,old in pairs(states(prior)) do
            local present=now[word]
            if not present or (old.created and present.created ~= old.created) then
                local proof=evidenceAt(evidence,slot,word)
                local priorProof=evidenceAt(baseEvidence,slot,word)
                local undo=not present and proof and proof.active and equal(old,proof.before)
                    and not (priorProof and priorProof.id==proof.id)
                local resetWord=reset and equal(old,states(reset.before[slot])[word])
                if not (undo or resetWord or (old.created and deleted and deleted(word,old.created))) then
                    return false,'unverified missing or replaced CRAM word'
                end
            end
        end
        for _,field in ipairs({'attempts','correct','missed'}) do
            if (snap and snap[field] or 0)<prior[field] and not (reset and reset.before[slot] and reset.before[slot][field]>=prior[field]) then
                return false,'unverified CRAM checkpoint counter decrease'
            end
        end
    end
    local before,after=M.normalizeStats(baseStats),M.normalizeStats(currentStats)
    for mode,prior in pairs(before) do
        for _,field in ipairs({'correct','missed'}) do
            if (after[mode] and after[mode][field] or 0)<prior[field] and not (reset and reset.stats_before and reset.stats_before[mode] and reset.stats_before[mode][field]>=prior[field]) then
                return false,'unverified CRAM training counter decrease'
            end
        end
    end
    return true
end
-- Conservative repair of the stale-catalog completion-loss signature.
-- Requires a verified common ancestor AND a fresh cloud checkpoint; no
-- local-only guess, counter reconstruction, or resurrection after Undo/reset.
function M.recoverMissingCompleted(localState, remote, base, generation, sameData)
    if not (localState and remote and base and generation and sameData) then
        return localState, 0
    end
    local le, re, be = M.normalizeEvidence(localState.evidence),
        M.normalizeEvidence(remote.evidence), M.normalizeEvidence(base.evidence)
    if not sameData(le, be) or not sameData(re, be) then return localState, 0 end
    -- Active old Undo proofs or a reset remain conservative even if all
    -- sides agree: never infer recovery across a potentially different epoch.
    if next(le) then return localState, 0 end
    local L,R,B=M.normalizeSnapshots(localState.snapshots),
        M.normalizeSnapshots(remote.snapshots), M.normalizeSnapshots(base.snapshots)
    local total=0
    for slot, prior in pairs(B) do
        local current, remoteSnap = L[slot], R[slot]
        if current and remoteSnap and sameData(remoteSnap, prior)
                and current.attempts==prior.attempts and current.correct==prior.correct
                and current.missed==prior.missed and sameData(current.queue,prior.queue) then
            local old, now=states(prior),states(current)
            local missing, valid={},true
            for word, state in pairs(now) do
                if not equal(state,old[word]) then valid=false;break end
            end
            if valid then
                for _, item in ipairs(prior.completed) do
                    if not now[item.word] then
                        if type(item.created)~='number' or generation(item.word,item.created)~='present' then
                            valid=false;break
                        end
                        missing[#missing+1]={word=item.word,created=item.created}
                    end
                end
            end
            if valid and #missing>0 then
                for _, item in ipairs(missing) do current.completed[#current.completed+1]=item end
                table.sort(current.completed,function(a,b) return a.word<b.word end)
                total=total+#missing
            end
        end
    end
    if total==0 then return localState,0 end
    local repaired={}
    for k,v in pairs(localState) do repaired[k]=v end
    repaired.snapshots=L
    return repaired,total
end

function M.merge(localMap,remoteMap,baseMap)
    local L=M.normalizeSnapshots(localMap or {})
    local R=M.normalizeSnapshots(remoteMap or {})
    local B=M.normalizeSnapshots(baseMap or {})
    local keys={}
    for k in pairs(L) do keys[k]=true end
    for k in pairs(R) do keys[k]=true end
    for k in pairs(B) do keys[k]=true end
    local result, conflicts={},0
    for key in pairs(keys) do
        local snapshot, n=mergeOne(L[key],R[key],B[key]);
        result[key]=snapshot;conflicts=conflicts+n
    end
    return result,conflicts
end
function M.mergeStats(localStats,remoteStats,baseStats)
    local L=M.normalizeStats(localStats)
    local R=M.normalizeStats(remoteStats)
    local B=M.normalizeStats(baseStats)
    local out={}
    for _,mode in ipairs({'intensive','ultra'}) do
        local record={}
        for _,field in ipairs({'correct','missed'}) do
            record[field]=mergeCounter(L[mode] and L[mode][field],
                R[mode] and R[mode][field],B[mode] and B[mode][field])
        end
        out[mode]=record
    end
    return out
end
return M
