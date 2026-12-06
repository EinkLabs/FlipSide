-- FlipSide CRAM Cloud Sync.
-- Uploads an independent JSON checkpoint, never the native LuaSettings file.
-- Downloaded JSON is data-only: never execute a remote Lua file.
local UIManager = require('ui/uimanager')
local logger = require('logger')
local DataStorage = require('datastorage')
local util = require('util')
local rapidjson = require('rapidjson')
local CramStore = require('flipside_cram_store')
local Merge = require('lib.sync.flipside_cram_merge')
local Diag = require('flipside_diagnostics')
local Compare = require('lib.sync.flipside_sync_utils')
local M = {}
local FILE_NAME = 'flipside_cram_progress.json'
local FORMAT = 'FlipSide-CRAM-Cloud-v1'
local STATS_KEY = 'flipside_intensive_training_stats_v1'
local MAX_BYTES = 4 * 1024 * 1024
local function basename(path) return path:match('[^/]+$') end
local function folderFingerprint(server)
    local input=tostring(server.type or '')..'|'..tostring(server.url or '')
        ..'|'..tostring(server.address or '')
    local h1,h2=0,7
    for i=1,#input do
        local byte=input:byte(i)
        h1=(h1*131+byte)%2147483647
        h2=(h2*257+byte)%2147483629
    end
    return string.format('%08x%08x',h1,h2)
end
local function getCloud(plugin)
    local cs=plugin and plugin.ui and plugin.ui.cloudstorage
    if cs and type(cs.providers)=='table' then return cs end
    local ok,loader=pcall(require,'pluginloader')
    if ok and loader and type(loader.getPluginInstance)=='function' then
        local fine,live=pcall(loader.getPluginInstance,loader,'cloudstorage')
        if fine and live and type(live.providers)=='table' then return live end
    end
    -- KOReader often enables Cloud Storage in the file manager rather than
    -- ReaderUI. Reuse its already-enabled class as a transport adapter; do
    -- not initialize another plugin or alter CRAM's selected cloud folder.
    if ok and type(loader)=='table' then
        for _,module in ipairs(loader.enabled_plugins or {}) do
            if module.name=='cloudstorage' and type(module.getProviders)=='function'
                    and type(module.loadSettings)=='function'
                    and type(module.path)=='string' then
                local adapter=setmetatable({path=module.path},{__index=module})
                local ready=pcall(function()
                    adapter:getProviders()
                    adapter:loadSettings()
                end)
                if ready and type(adapter.providers)=='table' then return adapter end
            end
        end
    end
end
local function missingRemote(status,type_,path)
    if status == 404 or (type_=='ftp' and status==550) then return true end
    if type_=='dropbox' and status==409 then
        local f=io.open(path,'rb'); local data=f and f:read(8192) or ''
        if f then f:close() end
        return data:match('"error_summary"%s*:%s*"path/not_found') ~= nil
    end
    return false
end
local function readFile(path)
    local f,err=io.open(path,'rb')
    if not f then error('Cannot open sync file: '..tostring(err)) end
    local data=f:read(MAX_BYTES + 1)
    f:close()
    if not data or #data == 0 or #data > MAX_BYTES then
        error('CRAM cloud file is empty or too large; no upload attempted')
    end
    return data
end
local function decodeFile(path)
    local data=readFile(path)
    local obj,err=rapidjson.decode(data)
    if type(obj)~='table' or obj.format~=FORMAT or obj.version~=1 then
        error('Remote CRAM format is invalid or unsupported; original cloud file kept: '..tostring(err or 'format'))
    end
    local evidence=Merge.normalizeEvidence(obj.evidence)
    if evidence.reset and evidence.reset.stats_pending then error('Remote CRAM reset incomplete; keep both backups') end
    return {format=FORMAT,version=1,
        snapshots=Merge.normalizeSnapshots(obj.snapshots),
        stats=Merge.normalizeStats(obj.stats),
        evidence=next(evidence) and evidence or nil}
end
local function encode(data)
    local encoded,err=rapidjson.encode(data)
    if not encoded then error('Cannot encode CRAM cloud data: '..tostring(err)) end
    if #encoded > MAX_BYTES then error('CRAM cloud snapshot exceeds 4 MB; upload stopped') end
    return encoded
end
local function atomicWrite(path, content)
    local temp=path..'.writing'
    local out,err=io.open(temp,'wb')
    if not out then error('Cannot write CRAM cloud file: '..tostring(err)) end
    local written,werr=out:write(content)
    local flushed,ferr=out:flush()
    local closed,cerr=out:close()
    if not written or not flushed or not closed then
        os.remove(temp)
        error('Cannot flush CRAM cloud file: '..tostring(werr or ferr or cerr))
    end
    local ok,reason=os.rename(temp,path)
    if not ok then os.remove(temp);error('Cannot move CRAM cloud file: '..tostring(reason)) end
end
local function backupFile(src,dst)
    local input,reason,code=io.open(src,'rb')
    if not input then
        if code==2 then return true end
        error('CRAM backup failed: '..tostring(reason))
    end
    assert(input:close(), 'CRAM backup source could not be closed')
    local lfs=require('libs/libkoreader-lfs')
    if lfs.attributes(dst,'mode')=='file' then
        if Compare.sameFile(src,dst) then return true end
        local stamp=os.date('%Y%m%d-%H%M%S')
        local archived=false
        for i=1,100 do
            local path=dst..'.'..stamp..'-'..i
            if not lfs.attributes(path,'mode') then
                local ok,err=Compare.copyFile(dst,path,'.writing')
                if not ok then error('CRAM previous backup could not be preserved: '..tostring(err)) end
                archived=true;break
            end
        end
        if not archived then error('CRAM could not reserve backup path') end
    end
    local ok, err, code = Compare.copyFile(src, dst, '.writing')
    if ok or code == 2 then return true end -- ENOENT only: fresh installation
    error('CRAM backup failed: '..tostring(err))
end
local function settings()
    return rawget(_G,'G_reader_settings')
end
local function currentStats()
    local settings_=settings()
    return Merge.normalizeStats(settings_ and settings_:readSetting(STATS_KEY) or {})
end
local function attachEvidence(state,evidence)
    evidence=Merge.normalizeEvidence(evidence)
    if next(evidence) then state.evidence=evidence end
    return state
end
local function snapshot(store)
    if store.evidence and store.evidence.reset and store.evidence.reset.stats_pending then
        error('CRAM reset incomplete; prior counters preserved in checkpoint; no upload attempted')
    end
    return attachEvidence({format=FORMAT,version=1,
        snapshots=Merge.normalizeSnapshots(store.snapshots),
        stats=currentStats()},store.evidence)
end
-- Read only the Stage 2 card deletion ledger, matching the exact creation
-- identifier. Never create a DB or infer deletion from a missing card.
local function deletionProof()
    local checked={}
    return function(word,created)
        local key=word..'\0'..tostring(created)
        if checked[key]~=nil then return checked[key] end
        local path=DataStorage:getSettingsDir()..'/flipside/vocabulary_builder.sqlite3'
        local lfs=require('libs/libkoreader-lfs')
        if lfs.attributes(path,'mode')~='file' then return false end
        local db,stmt
        local ok,found=pcall(function()
            db=require('lua-ljsqlite3/init').open(path,'ro')
            if not db then return false end
            stmt=db:prepare([[SELECT 1 FROM flipside_card_deletions
                WHERE word=? AND create_time=?;]])
            stmt:bind(word,created)
            return stmt:step()~=nil
        end)
        if stmt then pcall(stmt.close,stmt) end
        if db then pcall(db.close,db) end
        checked[key]=ok and found or false
        return checked[key]
    end
end
local function guardRestoration(state,base,deleted)
    if not base then return end
    -- A restored pre-reset checkpoint without the acknowledged reset ID is
    -- not a new training session. Never resurrect it as fresh progress.
    if base.evidence and base.evidence.reset and not (state.evidence and state.evidence.reset)
            and (not Compare.sameData(state.snapshots,base.snapshots)
                or not Compare.sameData(Merge.mergeStats(state.stats,{},{}),Merge.mergeStats(base.stats,{},{}))) then
        error('CRAM checkpoint lacks the acknowledged reset ID; keep both backups')
    end
    local ok,reason=Merge.checkRestoration(state.snapshots,state.stats,
        base.snapshots,base.stats,deleted,state.evidence,base.evidence)
    if not ok then error('CRAM sync stopped to protect progress: '..reason
        ..'. Keep both backups; sync Flashcards first if words were deleted.') end
end
local function mergeData(local_,remote,base,remote_missing)
    remote=remote or {snapshots={},stats={}}
    local known_base=base
    base=base or {snapshots={},stats={}}
    if remote_missing then
        -- The original base has already guarded local restoration. Do not
        -- reinterpret a missing cloud file as an independent reset.
        return attachEvidence({format=FORMAT,version=1,snapshots=local_.snapshots,
            stats=Merge.mergeStats(local_.stats,{}, {})},local_.evidence),0
    end
    local function sameState(a,b)
        return Compare.sameData(a.snapshots,b.snapshots)
            and Compare.sameData(Merge.mergeStats(a.stats,{},{}),Merge.mergeStats(b.stats,{},{}))
    end
    local function emptyState(a)
        return not next(a.snapshots) and sameState(a,{snapshots={},stats={}})
    end
    local lreset=known_base and Merge.newResetSince(local_.evidence,base.evidence)
        or (not known_base and local_.evidence and local_.evidence.reset)
    local rreset=known_base and Merge.newResetSince(remote.evidence,base.evidence)
        or (not known_base and remote.evidence and remote.evidence.reset)
    local chosen,reset
    if lreset or rreset then
        if lreset and rreset then
            if lreset.id~=rreset.id or not sameState(local_,remote)
                    or not Compare.sameData(lreset,rreset) then
                error('Concurrent CRAM resets or training after reset; keep both backups')
            end
            chosen,reset=local_,lreset
        else
            local other
            if lreset then chosen,other,reset=local_,remote,lreset
            else chosen,other,reset=remote,local_,rreset end
            -- A reset is a destructive epoch change, never merge its lower
            -- counters with unacknowledged training on the other device.
            if not ((known_base and sameState(other,base))
                    or (not known_base and emptyState(other))) then
                error('CRAM reset conflicts with other-device progress; keep both backups')
            end
        end
        local evidence=Merge.combineEvidence(local_.evidence,remote.evidence,base.evidence,chosen.snapshots,reset)
        return attachEvidence({format=FORMAT,version=1,snapshots=chosen.snapshots,
            stats=Merge.mergeStats(chosen.stats,{}, {})},evidence),0
    end
    local snaps,conflicts=Merge.merge(local_.snapshots,remote.snapshots,base.snapshots)
    if conflicts > 0 then
        error('CRAM conflict on '..conflicts..' word(s). Local and cloud progress were NOT replaced. Back up both devices; finish training on one device before retrying.')
    end
    local evidence=Merge.combineEvidence(local_.evidence,remote.evidence,base.evidence,snaps)
    return attachEvidence({format=FORMAT,version=1,snapshots=snaps,
        stats=Merge.mergeStats(local_.stats,remote.stats,base.stats)},evidence),conflicts
end
local function withProvider(plugin, done)
    local server=plugin and plugin.getFlipSideCramSyncServer and plugin:getFlipSideCramSyncServer()
    if not server or not server.type or not server.url then
        done(false,'Set the FlipSide cloud folder first');return
    end
    local cloud=getCloud(plugin)
    local provider=cloud and cloud.providers[server.type]
    if not provider or type(provider.run)~='function'
            or type(provider.downloadFile)~='function'
            or type(provider.uploadFile)~='function' then
        done(false,'Cloud Storage provider is unavailable');return
    end
    local api=package.loaded["flipside_flashcards_menu_api"]
    local widget=api and api.getActiveFlashcards and api.getActiveFlashcards(plugin)
    if widget and widget.retry_round then
        done(false,'Finish the current CRAM card before syncing; progress was not changed')
        return
    end
    if widget and widget.training and not widget:_persistIntensiveProgress() then
        done(false,'Cannot checkpoint current CRAM progress. No cloud transfer started')
        return
    end
    provider.base=util.tableDeepCopy(server)
    local began,reason=pcall(provider.run,function()
        require("lib.sync.flipside_sync_utils").runTransfer(provider,function(provider)
            local ok,result=pcall(function()
                local store=(widget and widget._cram_store) or CramStore.open()
                if not store then error('CRAM storage unavailable; nothing was uploaded') end
                local seq=store.sequence
                local function checkDiskSequence()
                    local current=CramStore.open()
                    if current.sequence~=seq or not Compare.sameData(current.snapshots,store.snapshots)
                            or not Compare.sameData(current.evidence or {},store.evidence or {}) then
                        error('CRAM changed in another window during sync; nothing imported. Retry sync.')
                    end
                end
                checkDiskSequence()
                local local_state=snapshot(store)
                local dir=DataStorage:getSettingsDir()..'/flipside'
                util.makePath(dir)
                local staging=dir..'/'..FILE_NAME
                local incoming=staging..'.incoming'
                local base_path=staging..'.base-'..folderFingerprint(server)
                local base
                local bf=io.open(base_path,'rb')
                if bf then
                    bf:close()
                    -- Invalid baseline must not silently cause a destructive merge.
                    base=decodeFile(base_path)
                end
                local remote_url=server.url:gsub('/+$','')..'/'..basename(staging)
                local result_conflicts=0
                local merged
                local upload_skipped = false
                for attempt=1,4 do
                    os.remove(incoming)
                    local status,etag=provider.downloadFile(remote_url,incoming)
                    local remote
                    if status==200 then
                        remote=decodeFile(incoming)
                    elseif missingRemote(status,server.type,incoming) then
                        -- A deleted/missing cloud file must NEVER be treated as
                        -- deletion of every previously synced local word.
                        -- Rebuild it from local checkpoints as a new remote.
                        remote={snapshots={},stats={}}
                    else
                        os.remove(incoming)
                        error('CRAM download failed (HTTP '..tostring(status)..'); no upload attempted')
                    end
                    os.remove(incoming)
                    -- Re-snapshot in case a UI callback advanced a card before
                    -- our network request completed; never upload stale progress.
                    if store.sequence~=seq then
                        error('CRAM changed during cloud transfer; retry to avoid losing progress')
                    end
                    checkDiskSequence()
                    local_state=snapshot(store)
                    local deleted=deletionProof()
                    local effective_local=local_state
                    if base and status==200 then
                        guardRestoration(remote,base,deleted)
                        -- A completely missing checkpoint is distinguishable from
                        -- an explicit reset, which writes a new sequence/file.
                        local lfs=require('libs/libkoreader-lfs')
                        local missing_store=seq==0 and not next(local_state.snapshots)
                            and not lfs.attributes(store.file,'mode')
                            and not lfs.attributes(store.file..'.old','mode')
                        local g=settings()
                        local missing_stats=g and g:readSetting(STATS_KEY)==nil
                        if missing_store or missing_stats then
                            effective_local={snapshots=missing_store and base.snapshots or local_state.snapshots,
                                stats=missing_stats and base.stats or local_state.stats,
                                evidence=missing_store and base.evidence or local_state.evidence}
                        end
                    end
                    -- Repair only a narrow, independently corroborated loss:
                    -- the remote and last verified ancestor agree, local slot
                    -- counters and surviving entries are unchanged, and SQLite
                    -- still contains the exact card incarnation. No new answers.
                    if base and status == 200 then
                        local repaired, restored = Merge.recoverMissingCompleted(effective_local,
                            remote, base, CramStore.cardGenerationStatus, Compare.sameData)
                        if restored > 0 then
                            effective_local = repaired
                            Diag.event('sync','cram_checkpoint_recovered',{stage='cram',count=restored})
                        end
                    end
                    guardRestoration(effective_local,base,deleted)
                    merged,result_conflicts=mergeData(effective_local,remote,base,status~=200)
                    -- A download remains necessary to detect changes from
                    -- Android, but an unchanged remote never needs reupload.
                    -- Skip writing a JSON staging file, too.
                    if status == 200 and Compare.sameData(merged,remote) then
                        upload_skipped = true
                        Diag.event('sync','unchanged',{stage='cram'})
                        break
                    end
                    -- Preserve the local checkpoint before publishing a merge.
                    -- A later local disk failure must not be our first backup attempt.
                    if not Compare.sameData(local_state.snapshots,merged.snapshots)
                            or not Compare.sameData(local_state.stats,merged.stats)
                            or not Compare.sameData(local_state.evidence,merged.evidence) then
                        backupFile(store.file,store.file..'.pre-cloud-sync-backup')
                    end
                    atomicWrite(staging,encode(merged))
                    local code=provider.uploadFile(server.url,staging,etag,true)
                    if type(code)=='number' and code>=200 and code<300 then break end
                    if code~=412 then error('CRAM upload failed (HTTP '..tostring(code)..')') end
                    if attempt==4 then error('CRAM remote file changed repeatedly (HTTP 412); retry') end
                end
                if store.sequence~=seq then
                    error('CRAM changed while uploading. Cloud copy contains prior state; sync again')
                end
                checkDiskSequence()
                -- Remote upload is verified. Preserve a local backup before
                -- importing any remote word, and NEVER touch the SRS database.
                local local_changed = not Compare.sameData(local_state.snapshots,merged.snapshots)
                    or not Compare.sameData(local_state.stats,merged.stats)
                    or not Compare.sameData(local_state.evidence,merged.evidence)
                if local_changed then
                    backupFile(store.file,store.file..'.pre-cloud-sync-backup')
                    if not Compare.sameData(local_state.snapshots,merged.snapshots)
                            or not Compare.sameData(local_state.evidence,merged.evidence) then
                        store:_commitSnapshots(merged.snapshots,merged.evidence or {})
                    end
                    if not Compare.sameData(local_state.stats,merged.stats) then
                        local g=settings()
                        if g then
                            g:saveSetting(STATS_KEY,merged.stats)
                            g:flush()
                        end
                    end
                end
                -- New common ancestor for the next three-way merge. Do not
                -- needlessly rewrite it for an identical cloud checkpoint.
                local unchanged_base = false
                if base then
                    unchanged_base = Compare.sameData(base.snapshots,merged.snapshots)
                        and Compare.sameData(base.stats,merged.stats)
                        and Compare.sameData(base.evidence,merged.evidence)
                end
                if not unchanged_base then atomicWrite(base_path,encode(merged)) end
                -- Rebuild only when actual new CRAM progress was imported.
                if local_changed and widget and widget._cram_store==store then
                    -- Never reconstruct from the pre-Sync All catalog. Drop
                    -- the stale in-memory queue and rebuild at the final UI
                    -- refresh, once the authoritative cards are available.
                    widget.training=nil
                    widget._cram_slot=nil
                    widget._cram_import_pending=true
                    widget:requestSyncRefresh()
                end
                if upload_skipped and not local_changed then
                    return 'Already up to date'
                end
                return string.format('%s%s',
                    upload_skipped and 'Progress received' or 'Progress sent and received',
                    result_conflicts>0 and ('; '..result_conflicts..' overlapping changes merged') or '')
            end)
            if ok then
                Diag.event('sync','cram_done',{stage='cram',status='ok'})
                done(true,result)
            else
                logger.warn('FlipSide CRAM cloud sync:',tostring(result))
                Diag.report('ERROR','CLOUD_SYNC_STAGE_FAILED',{stage='cram'},result)
                done(false,tostring(result))
            end
        end,function(err) done(false, err) end)
    end)
    if not began then done(false,'Cannot start CRAM cloud provider: '..tostring(reason)) end
end
function M.sync(plugin,done)
    return withProvider(plugin,done)
end
return M
