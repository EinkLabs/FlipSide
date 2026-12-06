-- FlipSide: serialized Cloud sync for cards, CRAM, Learning Analysis and dictionary locks.
-- This module neither changes KOReader Cloud Storage nor combines the three
-- independent file formats. Sync All waits for real completion callbacks.
local UIManager = require('ui/uimanager')
local InfoMessage = require('flipside_ai_batch_typography').class(require('ui/widget/infomessage'))
local logger = require('logger')
local Diag = require('flipside_diagnostics')
local util = require('util')
local SQL = require('lua-ljsqlite3/init')
local lfs = require('libs/libkoreader-lfs')
local Device = require('device')
local DB = require('flipside_db')
local Compare = require('lib.sync.flipside_sync_utils')
local M = { running = false, blocked = false }
local STAGE_TIMEOUT = 300 -- abort whole sequence on timeout; never overlap transfers

local names = {cards='Flashcards', cram='CRAM progress', audit='Learning Analysis', calendar='Review calendar', dictionary='Dictionary positions',meanings='Saved meanings'}
local stages = { 'cards', 'cram', 'audit', 'calendar', 'dictionary', 'meanings' }

local function message(msg, sync_parent)
    -- Never open a popup over the Kindle cover/sleep screen.
    if Device.screen_saver_mode then
        logger.info('FlipSide Cloud sync: result available in diagnostics after sleep')
        return
    end
    -- Only the exact menu that started this sync may remain visible.
    -- The result uses the same paint exception as progress, but keeps native
    -- timeout/tap dismissal. Never attach it to an unrelated newly opened menu.
    local popup = require('flipside_popup_dismiss')
    if sync_parent and popup.top(UIManager) == sync_parent
            and sync_parent._fs_floating_owner and sync_parent._fs_visibility_attached
            and UIManager:isWidgetShown(sync_parent) then
        local result = InfoMessage:new{ text=msg, timeout=4, modal=true,
            dismissable=true, covers_fullscreen=false }
        result._fs_sync_progress_parent = sync_parent
        UIManager:show(result)
        return
    end
    local floating=package.loaded.flipside_floating_review_menu
    if floating and floating.beforeChild then floating.beforeChild() end
    UIManager:show(InfoMessage:new{ text=msg, timeout=4 })
end

local function getCloud(plugin)
    local cs = plugin and plugin.ui and plugin.ui.cloudstorage
    if cs and type(cs.providers) == 'table' then return cs end
    local ok, loader = pcall(require, 'pluginloader')
    if ok and loader and type(loader.getPluginInstance) == 'function' then
        local good, live = pcall(loader.getPluginInstance, loader, 'cloudstorage')
        if good and live and type(live.providers) == 'table' then return live end
    end
end

local function copyFile(src, dst)
    return Compare.copyFile(src, dst)
end

-- The cache is only a destination-bound equality optimization.
-- Card deletion evidence is stored in the database, never inferred from cache absence.
-- One active baseline only: returning to a previous folder is also a fresh
-- merge, since local cards may have changed while connected elsewhere.
local function cardsCache(path) return path .. '.flipside-cards-v2.sync' end
local function cardsIdentity(server)
    local fields = {'type','address','username','name','account_id','accountId','url'}
    local parts = {'FlipSide cards baseline v2'}
    for _, key in ipairs(fields) do
        local value = tostring(server[key] or '')
        parts[#parts+1] = #value .. ':' .. value
    end
    -- Do not persist credentials or raw account URLs in a new file.
    local ok, digest = pcall(function()
        return require('flipside_ai_siwc_crypto').sha256(table.concat(parts, '|'))
    end)
    if not ok or type(digest) ~= 'string' or #digest ~= 32 then return nil end
    return (digest:gsub('.', function(c) return string.format('%02x', c:byte()) end))
end
local function clearBinding(cache)
    local ok, err, code = os.remove(cache .. '.identity')
    if ok or code == 2 then return true end -- ENOENT: already absent
    return false, err
end
function M.invalidateCardsBaseline()
    if M.running or M.blocked then return false, 'Cards sync is busy' end
    return clearBinding(cardsCache(DB.path))
end
local function matchingBinding(cache, identity)
    if not identity then return false end
    local f = io.open(cache .. '.identity', 'rb')
    if not f then return false end
    local value = f:read(65)
    local closed = f:close()
    return closed and value == identity
end
local function saveBinding(cache, identity, src)
    -- Invalidate BEFORE replacing the database; a failed marker removal
    -- must never leave a new database associated with an old destination.
    local cleared, err = clearBinding(cache)
    if not cleared then return false, err end
    if not identity then return true end -- safe merge-only fallback
    local copied, why = copyFile(src, cache)
    if not copied then return false, why end
    if not Compare.sameFile(src, cache) then return false, 'Baseline copy differs' end
    local tmp = cache .. '.identity.writing'
    local f, reason = io.open(tmp, 'wb')
    if not f then return false, reason end
    local written, we = f:write(identity)
    local flushed, fe = f:flush()
    local closed, ce = f:close()
    if not written or not flushed or not closed then
        os.remove(tmp); return false, we or fe or ce
    end
    local renamed, re = os.rename(tmp, cache .. '.identity')
    if not renamed then os.remove(tmp); return false, re end
    return true
end

-- Never create an empty SQLite file while trying to validate a missing one.
-- Check required columns too: a partially restored schema is not safe to send.
local function validCardsDB(path)
    if lfs.attributes(path, 'mode') ~= 'file' then return false end
    local ok, valid = pcall(function()
        local conn = SQL.open(path)
        local good, result = pcall(function()
            if tostring(conn:rowexec('PRAGMA quick_check;') or '') ~= 'ok' then return false end
            local tables = tonumber(conn:rowexec([[
                SELECT COUNT(*) FROM sqlite_master
                WHERE type='table' AND name IN ('vocabulary', 'title');
            ]])) or 0
            if tables ~= 2 then return false end
            -- Legacy remote snapshots may not yet have highlight or deletion evidence.
            conn:exec('SELECT word,title_id,create_time,review_time,due_time,review_count,prev_context,next_context,streak_count FROM vocabulary LIMIT 0;')
            conn:exec('SELECT id,name,filter FROM title LIMIT 0;')
            return true
        end)
        local closed, close_result = pcall(conn.close, conn)
        return good and result and closed and close_result ~= false
    end)
    return ok and valid
end

-- Preserve the previous recovery point before replacing the conventional
-- pre-sync backup. No automatic pruning or importing old/deleted cards.
local function preserveBackup(path)
    local backup = path .. '.pre-sync-backup.sqlite3'
    if not validCardsDB(path) then return false, 'Local cards database is invalid' end
    local kind = lfs.attributes(backup, 'mode')
    if kind then
        if kind ~= 'file' then return false, 'Backup path is not a file' end
        if Compare.sameFile(path, backup) then return true end
        local dir = path:match('^(.*/)') .. 'sync-backups'
        if lfs.attributes(dir, 'mode') ~= 'directory' then
            local made, err = lfs.mkdir(dir)
            if not made and lfs.attributes(dir, 'mode') ~= 'directory' then return false, err end
        end
        local stamp = os.date('!%Y%m%dT%H%M%SZ')
        local archived
        for i=0,999 do
            local candidate = dir .. '/cards-before-sync-' .. stamp .. '-' .. i .. '.sqlite3'
            if not lfs.attributes(candidate, 'mode') then archived = candidate; break end
        end
        if not archived then return false, 'Cannot reserve backup filename' end
        local copied, err = copyFile(backup, archived)
        if not copied or not Compare.sameFile(backup, archived) then
            return false, err or 'Previous backup archive verification failed'
        end
    end
    local copied, err = copyFile(path, backup)
    if not copied then return false, err end
    if not Compare.sameFile(path, backup) or not validCardsDB(backup) then
        return false, 'New backup verification failed'
    end
    return true
end

-- SQLite reports checkpoint contention in a RESULT ROW, not necessarily as
-- a Lua error. A successful pcall(exec) alone can therefore export a stale
-- main .sqlite3 file while newer card pages remain in its -wal journal.
-- Only the private FlipSide cards database is checked; no provider settings
-- or Cloud Storage callbacks are changed by this guard.
local function checkpointCards(path)
    if lfs.attributes(path, 'mode') ~= 'file' then error('Local cards database is missing; restart KOReader before syncing') end
    local conn = SQL.open(path)
    if not conn then error('Cannot open FlipSide cards database for checkpoint') end
    -- KOReader's rowexec returns busy, WAL frames, checkpointed frames.
    local ok, busy, wal_frames, copied_frames = pcall(conn.rowexec, conn,
        'PRAGMA wal_checkpoint(FULL);')
    local closed, close_err = pcall(conn.close, conn)
    if not ok then error('Cards checkpoint failed: ' .. tostring(busy)) end
    if not closed or close_err == false then
        error('Cannot close checkpoint connection: ' .. tostring(close_err))
    end
    busy = tonumber(busy)
    wal_frames = tonumber(wal_frames)
    copied_frames = tonumber(copied_frames)
    if busy ~= 0 or wal_frames == nil or copied_frames == nil
        or wal_frames < -1 or copied_frames < -1
        or (wal_frames >= 0 and copied_frames ~= wal_frames)
        or (wal_frames == -1 and copied_frames ~= -1) then
        error('Cards checkpoint incomplete or busy; cloud transfer cancelled')
    end
end

-- Use the provider behind Cloud Storage, so the completion callback reflects
-- *actual successful upload* (the stock Cloud:sync() doesn't expose one).
local function syncCards(plugin, done)
    local server = plugin.getFlipSideSyncServer and plugin:getFlipSideSyncServer()
    if not server or not server.type or not server.url then
        done(false, 'Set Flashcards cloud folder in Appearance > Sync settings')
        return
    end
    local cloud = getCloud(plugin)
    local provider = cloud and cloud.providers[server.type]
    if not provider or type(provider.run)~='function'
        or type(provider.downloadFile)~='function' or type(provider.uploadFile)~='function' then
        done(false, 'Enable KOReader Cloud storage and configure this provider')
        return
    end
    if lfs.attributes(DB.path, 'mode') ~= 'file' then
        done(false, 'Local cards database is missing; restart KOReader before syncing')
        return
    end
    local ok, err = pcall(function()
        if plugin.prepareFlipSideSync then plugin:prepareFlipSideSync() end
    end)
    if not ok then
        Diag.report("ERROR", "CLOUD_SYNC_STAGE_FAILED", {stage="cards_prepare"}, err)
        done(false, 'Cannot save pending card edits: ' .. tostring(err)); return
    end

    -- Capture the selected destination before asynchronous provider work.
    server = util.tableDeepCopy(server)
    local db_path = DB.path
    local incoming = db_path .. '.temp'
    -- Separate remote name and sync baseline from the official Vocabulary Builder.
    -- This does not change the configured server, folder or stored credentials.
    local remote_name = 'flipside-cards-v1.sqlite3'
    local cache = cardsCache(db_path)
    local identity = cardsIdentity(server)
    if not identity then
        logger.warn("FlipSide: destination identity unavailable; cards sync will not use cached equality")
    end
    local staged_upload = db_path:match('^(.*/)') .. remote_name
    local remote = server.url:gsub('/+$','') .. '/' .. remote_name
    local backed_up = false
    local function transfer()
        -- The proxy yields each blocking provider file request to the worker.
        -- Local database merges and provider setup remain on the UI process.
        require("lib.sync.flipside_sync_utils").runTransfer(provider,function(provider)
            local success, result = pcall(function()
                -- Include pending WAL pages before comparing files. Never
                -- infer equality from only mtime/size or an old local cache.
                checkpointCards(db_path)
                if not validCardsDB(db_path) then error('Local cards database is invalid; upload cancelled') end
                local active_cache = matchingBinding(cache, identity) and cache or nil
                if not active_cache then
                    local cleared, why = clearBinding(cache)
                    if not cleared then error('Cannot invalidate sync baseline: '..tostring(why)) end
                end
                for attempt=1,4 do
                    os.remove(incoming)
                    local status, etag = provider.downloadFile(remote, incoming)
                    local missing = status == 404 or (server.type == 'ftp' and status == 550)
                    if status == 409 and server.type == 'dropbox' then
                        local f = io.open(incoming, 'rb')
                        local body = f and f:read(8192) or ''
                        if f then f:close() end
                        missing = body:match('"error_summary"%s*:%s*"path/not_found') ~= nil
                    end
                    if status ~= 200 and not missing then
                        error('Cloud download failed (HTTP '..tostring(status)..'); no upload attempted')
                    end
                    -- The download can yield to the event loop. Re-check the
                    -- live DB and include any WAL writes made during that wait
                    -- before comparing with the remote or the cached snapshot.
                    checkpointCards(db_path)
                    if not validCardsDB(db_path) then error('Local cards database changed or is invalid; upload cancelled') end
                    if missing then
                        -- A lost remote plus a restored local database is ambiguous.
                        -- Keep the last known snapshot and do not publish an incomplete
                        -- replacement. Explicit cloud-folder selection invalidates the
                        -- binding and permits an intentional new remote to be created.
                        if active_cache and not Compare.sameFile(db_path, active_cache) then
                            error('Remote cards file is missing and local data differs from last sync; preserve backups and verify cloud folder before reselecting')
                        end
                        -- Keep the bound recovery point until a successful upload
                        -- replaces it. A lost response or failed recreation must
                        -- not remove the protection on the next attempt. Cache
                        -- is never used as deletion evidence by the merge.
                    end
                    local remote_same_as_cache = status == 200 and active_cache ~= nil
                        and Compare.sameFile(incoming, active_cache)
                    local local_same_as_cache = active_cache ~= nil and Compare.sameFile(db_path, active_cache)
                    -- Record BEFORE DB.onSync: SQLite's merge may modify
                    -- the downloaded income_db, so comparing AFTER the merge
                    -- can falsely claim the cloud has the updated contents.
                    local remote_identical_before_merge = status == 200
                        and Compare.sameFile(db_path, incoming)
                    if status == 200 and not validCardsDB(incoming) then
                        error('Remote flashcard database is invalid; upload cancelled')
                    end
                    -- Both snapshots have now been verified; the previous completed sync
                    -- copy, and the local DB did not change: no merge/upload.
                    -- Even a huge SQLite VACUUM is entirely bypassed.
                    if remote_same_as_cache and local_same_as_cache then
                        os.remove(incoming)
                        Diag.event('sync', 'unchanged', {stage='cards'})
                        return 'Already up to date'
                    end
                    if status == 200 then
                        if not remote_identical_before_merge then
                            if not backed_up then
                                local backed, backup_err = preserveBackup(db_path)
                                if not backed then error('Cannot backup local cards before merge: ' .. tostring(backup_err)) end
                                backed_up = true
                            end
                            -- An unchanged remote can still contain cards missing
                            -- from a partially restored local DB. Always merge
                            -- divergent snapshots, even if the remote matches cache.
                            local merged = DB.onSync(db_path, nil, incoming, {skip_vacuum=true})
                            if not merged then error('Database merge declined; upload cancelled') end
                        end
                    end
                    -- Merge may have written SQLite WAL pages; checkpoint
                    -- before upload or byte comparison with the remote file.
                    checkpointCards(db_path)
                    if not validCardsDB(db_path) then error('Merged cards database is invalid; upload cancelled') end
                    -- When local/remote already contain the same bytes, no
                    -- network upload is necessary; still refresh the local
                    -- baseline for future three-way merges.
                    os.remove(incoming)
                    if remote_identical_before_merge then
                        local cached, why = saveBinding(cache, identity, db_path)
                        if not cached then error('Cannot refresh sync baseline: '..tostring(why)) end
                        Diag.event('sync', 'unchanged', {stage='cards'})
                        return 'Already up to date'
                    end
                    -- Cloud providers derive the remote basename from the local
                    -- upload path. Stage a private copy: never rename the live DB.
                    local staged, stage_err = copyFile(db_path, staged_upload)
                    if not staged then error('Cannot stage FlipSide cards: ' .. tostring(stage_err)) end
                    local sent, code = pcall(provider.uploadFile, server.url, staged_upload, etag, true)
                    if not sent then error('Cloud upload failed: ' .. tostring(code)) end
                    if type(code)=='number' and code>=200 and code<300 then
                        local cache_ok, cache_err = saveBinding(cache, identity, staged_upload)
                        if not cache_ok then
                            logger.warn('FlipSide: sync succeeded but local cache copy failed: ' .. tostring(cache_err))
                            Diag.report('WARNING', 'CLOUD_SYNC_CACHE_FAILED', {stage='cards'}, cache_err)
                        end
                        return status == 200 and 'Changes sent and received' or 'Uploaded'
                    end
                    if code ~= 412 then
                        error('Cloud upload failed (HTTP '..tostring(code)..')')
                    end
                end
                error('Remote changed repeatedly (HTTP 412); retry sync')
            end)
            os.remove(incoming)
            os.remove(staged_upload)
            if success then
                done(true, result)
            else
                logger.warn('FlipSide cloud cards:', tostring(result))
                Diag.report('ERROR', 'CLOUD_SYNC_STAGE_FAILED', {stage='cards'}, result)
                done(false, tostring(result))
            end
        end,function(err) done(false, err) end)
    end
    provider.base = util.tableDeepCopy(server)
    local started, reason = pcall(provider.run, transfer)
    if not started then
        Diag.report("ERROR", "CLOUD_SYNC_STAGE_FAILED", {stage="cloud_provider"}, reason)
        done(false, tostring(reason))
    end
end

local function syncAudit(plugin, done)
    local mod = require('flipside_learning_audit')
    if not mod or type(mod.syncNow) ~= 'function' then
        done(false, 'Learning Analysis synchronizer unavailable')
        return
    end
    mod.syncNow(plugin, done)
end

local function syncDictionary(plugin, done)
    local mod = require('flipside_dictionary_locks')
    if not mod or type(mod.syncNow) ~= 'function' then
        done(false, 'Dictionary positions synchronizer unavailable')
        return
    end
    mod.syncNow(plugin.ui, done, true)
end

local function syncMeanings(plugin, done)
    return require('flipside_saved_meanings').syncNow(plugin, done)
end

local operations={cards=syncCards, cram=function(plugin,done)
    require('flipside_cram_cloud').sync(plugin,done)
end, audit=syncAudit, calendar=function(plugin,done)
    require('flipside_calendar_cloud').sync(plugin,done)
end, dictionary=syncDictionary, meanings=syncMeanings}

function M.start(plugin, requested)
    if M.blocked then
        message('FlipSide: a previous cloud transfer timed out. Restart KOReader before trying again, to avoid overlapping unfinished transfers.')
        return true
    end
    if M.running then
        message('FlipSide: synchronization is already in progress.')
        return true
    end
    if not operations[requested] and requested ~= 'all' then
        message('Unknown FlipSide synchronization action.')
        return true
    end
    local queue = requested == 'all' and stages or {requested}
    M.running = true
    Diag.event("sync", "begin", {stage=requested})
    local statuses = {}
    local index = 0
    local complete = false
    -- A modal status window prevents edits/reviews while network operations
    -- yield; the main event loop continues processing repaint and timers.
    local progress = InfoMessage:new{ text='Synchronizing…', modal=true, dismissable=false, covers_fullscreen=false }
    progress.onTap=function() return true end
    progress.onClose=function() return true end
    progress.onBack=function() return true end
    progress.onSwipe=function() return true end
    local popup = require('flipside_popup_dismiss')
    local parent = popup.top(UIManager)
    if parent and parent._fs_floating_owner and parent._fs_visibility_attached then
        progress._fs_sync_progress_parent = parent
    else
        local floating=package.loaded.flipside_floating_review_menu
        if floating and floating.beforeChild then floating.beforeChild() end
    end
    UIManager:show(progress)

    local function finish(aborted)
        if complete then return end
        complete=true
        M.running=false
        if progress and UIManager:isWidgetShown(progress) then UIManager:close(progress) end
        -- Notify the actual flashcard screen, not the hidden backing list.
        -- Defer drawing until all stages and the result dialog are finished.
        local api = package.loaded["flipside_flashcards_menu_api"]
        if api and api.refreshAfterSync then
            local ok, err = pcall(api.refreshAfterSync, plugin)
            if not ok then logger.warn("FlipSide: live sync refresh:", err) end
        end
        local passed, failed, broken = 0, 0, {}
        for _, kind in ipairs(queue) do
            local r = statuses[kind]
            if r and r.ok then
                passed = passed + 1
            else
                failed = failed + 1
                local compact = ({audit='Stats',calendar='Calendar',dictionary='Dictionary',meanings='Meanings',cards='Cards',cram='CRAM'})[kind]
                broken[#broken + 1] = compact
                -- Detailed error stays in the diagnostic log, not the UI.
                if not r then
                    Diag.report('WARNING','CLOUD_SYNC_STAGE_NOT_RUN',{stage=kind},'Sync interrupted before this stage')
                end
            end
        end
        local line = string.format('Cloud sync: %d/%d complete', passed, #queue)
        if failed > 0 then line = line .. '\nFailed: ' .. table.concat(broken, ', ') end
        message(line, progress._fs_sync_progress_parent)
    end

    local function nextStage()
        if complete then return end
        if Device.screen_saver_mode then
            -- Complete the current network operation, but do not begin
            -- another potentially blocking stage while Kindle is asleep.
            Diag.event('sync', 'stopped_for_sleep', {stage=requested})
            finish(true)
            return
        end
        index=index+1
        local kind=queue[index]
        if not kind then finish(false); return end
        local completed=false
        Diag.event("sync", "stage_started", {stage=kind, stage_index=index})
        local timeout
        local function done(ok, detail)
            if completed or complete then return end
            completed=true
            if timeout then UIManager:unschedule(timeout) end
            statuses[kind]={ok=ok == true, detail=tostring(detail or (ok and 'Complete' or 'Unknown error'))}
            Diag.event("sync", "stage_finished", {stage=kind, status=ok and "ok" or "failed"})
            if ok ~= true then
                Diag.report("ERROR", "CLOUD_SYNC_STAGE_FAILED", {stage=kind}, detail)
            end
            UIManager:nextTick(nextStage)
        end
        timeout=function()
            if completed or complete then return end
            completed=true
            M.blocked = true
            statuses[kind]={ok=false,detail='Timed out; restart KOReader before retrying'}
            Diag.report("CRITICAL", "CLOUD_SYNC_TIMEOUT", {stage=kind}, "Sync callback exceeded five minutes")
            -- Never start the next transfer when an old one might still run.
            finish(true)
        end
        UIManager:scheduleIn(STAGE_TIMEOUT,timeout)
        local ok, err = pcall(operations[kind], plugin, done)
        if not ok then done(false,tostring(err)) end
    end
    UIManager:nextTick(nextStage)
    return true
end

return M
