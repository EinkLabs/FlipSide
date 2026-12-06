--[[
Vocabulary Builder - Learning Audit v2.14.23 (fix actions disabled in FileManager)
Original v2.7 Learning Audit database and all native KOReader data are preserved.
Imported reviews live ONLY in a separate manual-sync SQLite database.
Install as: koreader/patches/2-vocabulary-builder-learning-audit.lua

Only the Vocabulary Builder database is used for reading words and confirming
native Undo. Learning history lives in a separate SQLite file. The old
vocabulary_builder_learning_audit.lua settings file is preserved as a read-only
baseline; it is not removed or overwritten.

Learning categories, deletion/reset, scheduling and native KOReader data
are preserved. Statistics view shows saved answers by day and recorded model.
Accuracy summaries use validated, persistent, automatically invalidated cache.
]]

local userpatch = require("flipside_compat")
local logger = require("logger")
local Diag = require("flipside_diagnostics")
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")
local UIManager = require("ui/uimanager")
local ButtonDialog = require('flipside_ai_batch_typography').class(require("ui/widget/buttondialog"))
local InputDialog = require('flipside_ai_batch_typography').class(require("ui/widget/inputdialog"))
local ConfirmBox = require('flipside_ai_batch_typography').class(require("ui/widget/confirmbox"))
local InfoMessage = require('flipside_ai_batch_typography').class(require("ui/widget/infomessage"))
local Menu = require("ui/widget/menu")
local TextBoxWidget = require("ui/widget/textboxwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalSpan = require("ui/widget/verticalspan")
local LineWidget = require("ui/widget/linewidget")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Size = require("ui/size")
local ButtonTable = require("ui/widget/buttontable")
local Font = require("ui/font")
local util = require("util")
local _ = require("gettext")

-- Tag only Audit-owned windows for Flashcards' scoped e-ink feedback.
-- No global reader setting or touch behavior is changed by this patch.
local function showAuditWidget(widget, ...)
    if type(widget) == "table" then
        widget._vocab_no_flash_surface = true
    end
    return UIManager:show(widget, ...)
end

local VERSION = "2.14.23"
local REQUIRED = 5
local GAP = 20 * 60 * 60
local DIR = DataStorage:getSettingsDir() .. "/flipside"
local DB_PATH = DIR .. "/vocabulary_builder_learning_audit.sqlite3"
local JOURNAL_PATH = DIR .. "/vocabulary_builder_learning_audit.pending"
local old_settings = LuaSettings:open(DIR .. "/vocabulary_builder_learning_audit.lua")
local legacy = old_settings:readSetting("records", {})
if type(legacy) ~= "table" then legacy = {} end

local function warn(...)
    logger.warn("[Vocabulary Learning Audit v2]", ...)
end

local function copy(src)
    local out = {}
    if type(src) == "table" then
        for k, v in pairs(src) do
            if type(v) == "table" then
                local t = {}
                for i, x in ipairs(v) do t[i] = x end
                out[k] = t
            else out[k] = v end
        end
    end
    return out
end

local function trimWord(word)
    return type(word) == "string" and word ~= "" and word or nil
end

local function sqlRows(conn, sql)
    local rows = conn:exec(sql)
    return type(rows) == "table" and rows or {}
end

local function sqlQuote(value)
    return "'" .. tostring(value):gsub("'", "''") .. "'"
end

local schema = [[
CREATE TABLE IF NOT EXISTS audit_events (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  event_key TEXT NOT NULL UNIQUE,
  word TEXT NOT NULL,
  review_time INTEGER NOT NULL,
  got INTEGER NOT NULL,
  undone INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  review_mode TEXT NOT NULL DEFAULT 'unknown'
);
CREATE INDEX IF NOT EXISTS audit_events_word ON audit_events(word, seq);
CREATE TABLE IF NOT EXISTS audit_archived_words (word TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS audit_undo_ops (op_key TEXT PRIMARY KEY, event_seq INTEGER NOT NULL);
-- Reset events are masked, not deleted, to avoid losing a recovery trail.
CREATE TABLE IF NOT EXISTS audit_hidden_events (event_seq INTEGER PRIMARY KEY, cleared_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS audit_legacy_excluded (word TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS audit_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
]]

-- Private cache-revision counters. KOReader's ljsqlite3 exec splits
-- statements on semicolons; CREATE TRIGGER contains a semicolon inside BEGIN
-- ... END, and therefore fails with "incomplete input" when sent through
-- conn:exec(schema). Prepare each complete trigger individually instead.
-- Existing history tables and contents are never rebuilt or cleared here.
local function ensureAccuracyRevisionTriggers(db, remote)
    local prefix = remote and "synced" or "audit"
    local revision = prefix .. "_accuracy_revision"
    db:exec("CREATE TABLE IF NOT EXISTS " .. revision
        .. " (id INTEGER PRIMARY KEY CHECK(id=1),"
        .. " revision INTEGER NOT NULL DEFAULT 0);")
    db:exec("INSERT OR IGNORE INTO " .. revision
        .. " (id, revision) VALUES(1, 0);")
    local tables = remote and { "synced_events" } or {
        "audit_events", "audit_hidden_events", "audit_archived_words",
        "audit_legacy_excluded", "audit_meta",
    }
    local table_suffix = {
        audit_events = "events", audit_hidden_events = "hidden",
        audit_archived_words = "archive", audit_legacy_excluded = "legacy",
        audit_meta = "meta", synced_events = "events",
    }
    for _, table_name in ipairs(tables) do
        local base = prefix .. "_accuracy_" .. table_suffix[table_name]
        for _, action in ipairs({{"i", "INSERT"}, {"u", "UPDATE"}, {"d", "DELETE"}}) do
            local sql = "CREATE TRIGGER IF NOT EXISTS " .. base .. "_" .. action[1]
                .. " AFTER " .. action[2] .. " ON " .. table_name
                .. " BEGIN UPDATE " .. revision
                .. " SET revision=revision+1 WHERE id=1; END;"
            local stmt = db:prepare(sql)
            if not stmt then error("Cannot prepare accuracy revision trigger: " .. base) end
            local ok, err = pcall(function() stmt:step() end)
            pcall(stmt.close, stmt)
            if not ok then error(err, 0) end
        end
    end
end

-- Add a nullable-by-history column once, preserving all previously saved events.
-- Existing rows have no trustworthy review-mode information.
local function ensureReviewModeColumn(db, table_name)
    assert(table_name == "audit_events" or table_name == "synced_events")
    local rows = sqlRows(db, "PRAGMA table_info(" .. table_name .. ");")
    for _, name in ipairs(rows.name or {}) do
        if name == "review_mode" then return end
    end
    db:exec("ALTER TABLE " .. table_name
        .. " ADD COLUMN review_mode TEXT NOT NULL DEFAULT 'unknown';")
end

local schema_ready = false
local function withDB(fn)
    local conn
    local ok, result = pcall(function()
        conn = SQ3.open(DB_PATH)
        if not schema_ready then
            conn:exec(schema)
            ensureReviewModeColumn(conn, "audit_events")
            local tracked, tracking_err = pcall(ensureAccuracyRevisionTriggers, conn, false)
            if not tracked then
                warn("Accuracy cache tracking unavailable (local):", tracking_err)
                Diag.report("WARNING", "LEARNING_AUDIT_CACHE_FAILED", {stage="local"}, tracking_err)
            end
            schema_ready = tracked and true or "uncached"
        end
        return fn(conn)
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then
        Diag.report("ERROR", "LEARNING_AUDIT_DB_FAILED", {stage="local"}, result)
        return nil, tostring(result)
    end
    return result, nil
end

local function execute(conn, sql, ...)
    local stmt = conn:prepare(sql)
    if not stmt then error("SQLite prepare failed") end
    local nparams = select("#", ...)
    local params = { ... }
    local ok, err = pcall(function()
        if nparams > 0 then stmt:bind(unpack(params, 1, nparams)) end
        stmt:step()
    end)
    pcall(stmt.close, stmt)
    if not ok then error(err, 0) end
end

--[[ MANUAL SYNC -- independent extension to the ORIGINAL v2.7.
This is deliberately NOT a migration of the abandoned v2.8 sync patch.
The original Learning Audit DB is never modified by import. Its locally
recorded reviews, resets, Undo and legacy baseline retain their own tables.
Foreign review events and visibility overlays live in a separate database.
Only the Learning Analysis VIEW merges both sources by immutable event_key.
The stock vocabulary_builder.sqlite3 DB is never opened by this module.
]]
local SYNC_DIR = DIR .. "/learning_audit_manual_exchange_v1"
local SYNC_DB_PATH = DIR .. "/vocabulary_builder_learning_audit_remote_v1.sqlite3"
local SYNC_EXPORT = SYNC_DIR .. "/export.laex1"
local SYNC_IMPORT = SYNC_DIR .. "/import.laex1"
-- Read both exchange generations; v2 carries the answer mode of each event.
-- The existing .laex1 filenames and cloud path remain unchanged.
local SYNC_MAGIC_V1 = "LEARNING_AUDIT_MANUAL_EXCHANGE_V1"
local SYNC_MAGIC = "LEARNING_AUDIT_MANUAL_EXCHANGE_V2"
local function normalizeReviewMode(mode)
    return (mode == "meaning" or mode == "contextual" or mode == "sentence"
        or mode == "adaptive_meaning" or mode == "adaptive_contextual" or mode == "adaptive_sentence")
        and mode or "unknown"
end
local function encodeReviewMode(mode)
    mode = normalizeReviewMode(mode)
    return mode == "meaning" and "M" or mode == "contextual" and "C"
        or mode == "sentence" and "S"
        or mode == "adaptive_meaning" and "A" or mode == "adaptive_contextual" and "B"
        or mode == "adaptive_sentence" and "D" or "U"
end
local function decodeReviewMode(code)
    return code == "M" and "meaning" or code == "C" and "contextual"
        or code == "S" and "sentence"
        or code == "A" and "adaptive_meaning" or code == "B" and "adaptive_contextual"
        or code == "D" and "adaptive_sentence" or "unknown"
end
local SYNC_LIMIT = 16 * 1024 * 1024  -- protect small Kindle memory
local SYNC_EVENT_LIMIT = 90000
local sync_schema = [[
CREATE TABLE IF NOT EXISTS synced_events (
  event_key TEXT PRIMARY KEY,
  word TEXT NOT NULL,
  review_time INTEGER NOT NULL,
  got INTEGER NOT NULL,
  undone INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  hidden INTEGER NOT NULL DEFAULT 0,
  review_mode TEXT NOT NULL DEFAULT 'unknown'
);
CREATE INDEX IF NOT EXISTS synced_events_word ON synced_events(word, review_time);
]]
local sync_schema_ready = false
local function withSyncDB(fn)
    local conn
    local ok, result = pcall(function()
        conn = SQ3.open(SYNC_DB_PATH)
        if not sync_schema_ready then
            conn:exec(sync_schema)
            ensureReviewModeColumn(conn, "synced_events")
            local tracked, tracking_err = pcall(ensureAccuracyRevisionTriggers, conn, true)
            if not tracked then
                warn("Accuracy cache tracking unavailable (sync):", tracking_err)
                Diag.report("WARNING", "LEARNING_AUDIT_CACHE_FAILED", {stage="sync"}, tracking_err)
            end
            sync_schema_ready = tracked and true or "uncached"
        end
        return fn(conn)
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then
        Diag.report("ERROR", "LEARNING_AUDIT_DB_FAILED", {stage="sync"}, result)
        return nil, tostring(result)
    end
    return result, nil
end

local function syncEncode(s)
    return (tostring(s):gsub("[^%w%-_%.]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end
local function syncDecode(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
local function syncFlag(x)
    return tonumber(x) == 1 and 1 or 0
end
local function syncAdler32(data)
    -- Change-detection checksum, not a cryptographic authentication code.
    local a, b = 1, 0
    for i = 1, #data do
        a = (a + data:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return string.format("%08X", b * 65536 + a)
end
local function syncEventRows(rows)
    local events = {}
    for i, key in ipairs(rows.event_key or {}) do
        events[#events + 1] = {
            event_key = tostring(key),
            word = tostring((rows.word or {})[i] or ""),
            review_time = tonumber((rows.review_time or {})[i]) or 0,
            got = syncFlag((rows.got or {})[i]),
            undone = syncFlag((rows.undone or {})[i]),
            archived = syncFlag((rows.archived or {})[i]),
            hidden = syncFlag((rows.hidden or {})[i]),
            review_mode = normalizeReviewMode((rows.review_mode or {})[i]),
            seq = tonumber((rows.seq or {})[i]),
        }
    end
    return events
end
local function syncLocalEvents(word)
    return withDB(function(db)
        local query = [[SELECT e.seq AS seq, e.event_key AS event_key,
            e.word AS word, e.review_time AS review_time, e.got AS got,
            e.undone AS undone, e.archived AS archived,
            CASE WHEN h.event_seq IS NULL THEN 0 ELSE 1 END AS hidden,
            e.review_mode AS review_mode
            FROM audit_events e LEFT JOIN audit_hidden_events h ON h.event_seq=e.seq]]
        if word then query = query .. " WHERE e.word=" .. sqlQuote(word) end
        return syncEventRows(sqlRows(db, query .. ";"))
    end)
end
local function syncRemoteEvents(word)
    return withSyncDB(function(db)
        local query = [[SELECT event_key, word, review_time, got, undone,
            archived, hidden, review_mode FROM synced_events]]
        if word then query = query .. " WHERE word=" .. sqlQuote(word) end
        return syncEventRows(sqlRows(db, query .. ";"))
    end)
end
local function syncSameIdentity(a, b)
    return a.word == b.word and a.review_time == b.review_time
        and a.got == b.got
end
local function syncMergeLists(local_events, remote_events)
    local map, combined = {}, {}
    for _, event in ipairs(local_events) do
        map[event.event_key] = event
        combined[#combined + 1] = event
    end
    for _, event in ipairs(remote_events) do
        local old = map[event.event_key]
        if old then
            if not syncSameIdentity(old, event) then
                return nil, "conflicting event identity: " .. event.event_key
            end
            old.undone = math.max(old.undone, event.undone)
            old.archived = math.max(old.archived, event.archived)
            old.hidden = math.max(old.hidden, event.hidden)
            if old.review_mode ~= "unknown" and event.review_mode ~= "unknown"
                and old.review_mode ~= event.review_mode then
                return nil, "conflicting recorded review mode: " .. event.event_key
            end
            if old.review_mode == "unknown" then
                old.review_mode = event.review_mode
            end
        else
            map[event.event_key] = event
            combined[#combined + 1] = event
        end
    end
    table.sort(combined, function(a, b)
        if a.review_time ~= b.review_time then return a.review_time < b.review_time end
        -- Within a timestamp, preserve local SQLite insertion order, then
        -- order remote-only events by ID. Mixing sequence and key comparisons
        -- without separating the two groups violates transitivity.
        if (a.seq ~= nil) ~= (b.seq ~= nil) then return a.seq ~= nil end
        if a.seq and b.seq and a.seq ~= b.seq then return a.seq < b.seq end
        return a.event_key < b.event_key
    end)
    return combined
end
local function syncCollect(word, strict)
    local local_events, err = syncLocalEvents(word)
    if not local_events then return nil, err end
    local remote_events, sync_err = syncRemoteEvents(word)
    if not remote_events then
        if strict then return nil, sync_err end
        warn("Manual sync store not accessible; local history remains readable:", sync_err)
        return local_events
    end
    if #remote_events == 0 then
        -- With no imported events, retain the exact original v2.7 order:
        -- local SQLite insertion sequence, not wall-clock timestamps.
        table.sort(local_events, function(a, b)
            return (a.seq or 0) < (b.seq or 0)
        end)
        return local_events
    end
    local combined, conflict = syncMergeLists(local_events, remote_events)
    if not combined then
        if strict then return nil, conflict end
        warn("Manual sync collision; showing local history only:", conflict)
        return local_events
    end
    return combined
end
local function syncIsVisible(e)
    return e.undone == 0 and e.archived == 0 and e.hidden == 0
end
-- Local resets/word deletion must also suppress imported foreign events.
-- This operation touches only the separately owned sync database.
local function syncMark(word, from_time, before_time, column)
    assert(column == "hidden" or column == "archived")
    return withSyncDB(function(db)
        local q = "UPDATE synced_events SET " .. column .. "=1 WHERE 1=1"
        if word then q = q .. " AND word=" .. sqlQuote(word) end
        if from_time then q = q .. " AND review_time >= " .. math.floor(from_time) end
        if before_time then q = q .. " AND review_time < " .. math.floor(before_time) end
        db:exec(q .. ";")
        return true
    end)
end
local function syncRemotePreviewCount(word, from_time, before_time)
    local rows, err = syncCollect(word, true)
    if not rows then return nil, err end
    local n = 0
    for _, e in ipairs(rows) do
        if syncIsVisible(e) and (not from_time or e.review_time >= from_time)
            and (not before_time or e.review_time < before_time) then
            n = n + 1
        end
    end
    return n
end
-- The exchange folder NEVER reuses the old v2.8 import.lasync files.
local function syncEnsureFolder()
    local attr = lfs.attributes(SYNC_DIR)
    if attr then
        if attr.mode == "directory" then return true end
        return nil, "sync path is not a directory"
    end
    local ok, err = lfs.mkdir(SYNC_DIR)
    if not ok then return nil, tostring(err) end
    return true
end
local function syncSerialize(events)
    if #events > SYNC_EVENT_LIMIT then return nil, "too many review events" end
    local parts = {SYNC_MAGIC .. "\n"}
    for _, e in ipairs(events) do
        if #e.event_key > 400 or #e.word > 1200 or e.word == "" then
            return nil, "invalid or oversized word / event identifier"
        end
        parts[#parts + 1] = table.concat({"E", syncEncode(e.event_key),
            syncEncode(e.word), tostring(math.floor(e.review_time)),
            tostring(e.got), tostring(e.undone), tostring(e.archived),
            tostring(e.hidden), encodeReviewMode(e.review_mode)}, "\t") .. "\n"
    end
    local content = table.concat(parts)
    local text = content .. "END\t" .. tostring(#events) .. "\t"
        .. syncAdler32(content) .. "\n"
    if #text > SYNC_LIMIT then return nil, "export exceeds the 16 MB safety limit" end
    return text
end
local function syncParse(data)
    if type(data) ~= "string" or #data > SYNC_LIMIT then
        return nil, "file too large or unreadable"
    end
    local payload, footer = data:match("^(.-)(END\t%d+\t%x%x%x%x%x%x%x%x\n)$")
    if not payload or not footer then return nil, "incomplete sync file" end
    local count, digest = footer:match("^END\t(%d+)\t(%x+)\n$")
    count = tonumber(count)
    if not count or count > SYNC_EVENT_LIMIT then return nil, "event count exceeds limit" end
    if digest ~= syncAdler32(payload) then return nil, "checksum mismatch" end
    local old_format = payload:sub(1, #SYNC_MAGIC_V1 + 1) == SYNC_MAGIC_V1 .. "\n"
    if not old_format and payload:sub(1, #SYNC_MAGIC + 1) ~= SYNC_MAGIC .. "\n" then
        return nil, "unsupported learning-audit sync format"
    end
    local events, seen = {}, {}
    local body = payload:sub((old_format and #SYNC_MAGIC_V1 or #SYNC_MAGIC) + 2)
    for line in body:gmatch("([^\n]*)\n") do
        if line == "" then return nil, "blank review row" end
        local raw_key, raw_word, at, got, undone, archived, hidden, mode_code
        if old_format then
            raw_key, raw_word, at, got, undone, archived, hidden =
                line:match("^E\t([^\t]+)\t([^\t]+)\t(%d+)\t([01])\t([01])\t([01])\t([01])$")
            mode_code = "U"
        else
            raw_key, raw_word, at, got, undone, archived, hidden, mode_code =
                line:match("^E\t([^\t]+)\t([^\t]+)\t(%d+)\t([01])\t([01])\t([01])\t([01])\t([MCUSABD])$")
        end
        if not raw_key then return nil, "invalid review row" end
        local function validEncoded(part)
            if not part:match("^[%w%%%.%-%_]+$") then return false end
            return not part:gsub("%%%x%x", ""):find("%", 1, true)
        end
        if not validEncoded(raw_key) or not validEncoded(raw_word) then
            return nil, "invalid encoded word / identifier"
        end
        local event = {
            event_key = syncDecode(raw_key), word = syncDecode(raw_word),
            review_time = tonumber(at), got = tonumber(got),
            undone = tonumber(undone), archived = tonumber(archived),
            hidden = tonumber(hidden),
            review_mode = decodeReviewMode(mode_code),
        }
        if #event.event_key > 400 or event.event_key == ""
            or #event.word > 1200 or event.word == ""
            or not event.review_time or event.review_time > 10000000000 then
            return nil, "invalid event data"
        end
        if seen[event.event_key] then return nil, "duplicated event identifier in file" end
        seen[event.event_key] = true
        events[#events + 1] = event
    end
    if #events ~= count then return nil, "incomplete event list" end
    return events
end
local function syncReadFile(path)
    local f, err = io.open(path, "rb")
    if not f then return nil, tostring(err) end
    local data = f:read(SYNC_LIMIT + 1)
    f:close()
    if not data then return nil, "could not read sync file" end
    local events, err = syncParse(data)
    if not events then return nil, err end
    return events, nil, syncAdler32(data)
end
local function syncWriteFile(path, data)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return nil, tostring(err) end
    local written = f:write(data)
    local flushed = f:flush()
    local closed = f:close()
    if not written or not flushed or not closed then
        os.remove(tmp)
        return nil, "could not finish writing export"
    end
    local ok, rename_err = os.rename(tmp, path)
    if not ok then os.remove(tmp); return nil, tostring(rename_err) end
    return true
end
local function syncBackupStore()
    local f, err = io.open(SYNC_DB_PATH, "rb")
    if not f then return nil, "cannot read sync store: " .. tostring(err) end
    local target
    for i = 1, 999 do
        local name = SYNC_DIR .. "/remote-before-import-"
            .. os.date("%Y%m%d-%H%M%S") .. "-" .. i .. ".sqlite3.bak"
        local check = io.open(name, "rb")
        if check then check:close() else target = name; break end
    end
    if not target then f:close(); return nil, "backup directory is full" end
    local g, err2 = io.open(target, "wb")
    if not g then f:close(); return nil, tostring(err2) end
    local good = true
    while true do
        local chunk = f:read(32768)
        if not chunk then break end
        if not g:write(chunk) then good = false; break end
    end
    local flush = g:flush()
    local close = g:close()
    f:close()
    if not good or not flush or not close then
        os.remove(target)
        return nil, "could not copy sync-store backup"
    end
    -- Verify bytes from disk, not just the values in the write buffers.
    local original = io.open(SYNC_DB_PATH, "rb")
    local copy_file = io.open(target, "rb")
    if not original or not copy_file then
        if original then original:close() end
        if copy_file then copy_file:close() end
        os.remove(target)
        return nil, "cannot verify sync-store backup"
    end
    while true do
        local a = original:read(32768)
        local b = copy_file:read(32768)
        if a ~= b then good = false; break end
        if not a then break end
    end
    original:close()
    copy_file:close()
    if not good then
        os.remove(target)
        return nil, "sync-store backup verification failed"
    end
    return target
end
local function syncPreview(events)
    local current, err = syncCollect(nil, true)
    if not current then return nil, err end
    local map = {}
    for _, e in ipairs(current) do map[e.event_key] = e end
    local new, flags, existing = 0, 0, 0
    for _, e in ipairs(events) do
        local old = map[e.event_key]
        if old then
            if not syncSameIdentity(e, old) then
                return nil, "event ID collision (different review): " .. e.event_key
            end
            existing = existing + 1
            if e.review_mode ~= "unknown" and old.review_mode ~= "unknown"
                and e.review_mode ~= old.review_mode then
                return nil, "conflicting recorded review mode: " .. e.event_key
            end
            if e.undone > old.undone or e.archived > old.archived
                or e.hidden > old.hidden
                or (old.review_mode == "unknown" and e.review_mode ~= "unknown") then
                flags = flags + 1
            end
        else
            new = new + 1
        end
    end
    return {new = new, updated = flags, existing = existing, total = #events}
end
local function syncApply(events)
    -- Import only writes synced_events, never audit_events, Vocabulary Builder,
    -- the legacy v1 settings or the previous v2.8 exchange directory.
    return withSyncDB(function(db)
        db:exec("BEGIN IMMEDIATE;")
        local ok, result = pcall(function()
            for _, e in ipairs(events) do
                local old = sqlRows(db, "SELECT word, review_time, got, undone, archived, hidden, review_mode "
                    .. "FROM synced_events WHERE event_key=" .. sqlQuote(e.event_key) .. ";")
                local old_word = (old.word or {})[1]
                if old_word then
                    local old_event = {
                        word = tostring(old_word), review_time = tonumber((old.review_time or {})[1]),
                        got = syncFlag((old.got or {})[1]),
                    }
                    if not syncSameIdentity(old_event, e) then
                        error("conflicting event ID during import")
                    end
                    local old_mode = normalizeReviewMode((old.review_mode or {})[1])
                    if old_mode ~= "unknown" and e.review_mode ~= "unknown"
                        and old_mode ~= e.review_mode then
                        error("conflicting recorded review mode during import")
                    end
                    local merged_mode = old_mode == "unknown" and e.review_mode or old_mode
                    execute(db, [[UPDATE synced_events SET
                        undone=MAX(undone,?), archived=MAX(archived,?),
                        hidden=MAX(hidden,?), review_mode=? WHERE event_key=?;]],
                        e.undone, e.archived, e.hidden, merged_mode, e.event_key)
                else
                    execute(db, [[INSERT INTO synced_events
                        (event_key,word,review_time,got,undone,archived,hidden,review_mode)
                        VALUES (?,?,?,?,?,?,?,?);]], e.event_key, e.word,
                        e.review_time, e.got, e.undone, e.archived, e.hidden,
                        e.review_mode)
                end
            end
            return true
        end)
        if not ok then db:exec("ROLLBACK;"); error(result, 0) end
        db:exec("COMMIT;")
        return true
    end)
end
-- End of isolated storage and exchange format helpers.

local archived = {}
local legacy_hidden = {}
local legacy_disabled = false
local function loadMetadata()
    local result, err = withDB(function(db)
        local words = sqlRows(db, "SELECT word FROM audit_archived_words;")
        local excluded = {}
        for _index, word in ipairs(words.word or {}) do excluded[word] = true end
        local hidden_rows = sqlRows(db, "SELECT word FROM audit_legacy_excluded;")
        local hidden_legacy = {}
        for index, word in ipairs(hidden_rows.word or {}) do hidden_legacy[word] = true end
        local meta = sqlRows(db, "SELECT value FROM audit_meta WHERE key='legacy_disabled';")
        return { excluded = excluded, legacy_hidden = hidden_legacy,
            disabled = (meta.value or {})[1] == "1" }
    end)
    if result then archived, legacy_hidden, legacy_disabled =
        result.excluded, result.legacy_hidden, result.disabled
    else warn("Could not open the learning database:", err) end
    return result ~= nil, err
end
loadMetadata()

local function newRecord()
    return {
        total = 0, correct = 0, wrong = 0, success_streak = 0,
        recent = {}, mastery_streak_timestamps = {}, spaced_progress = 0,
        ever_mastered = false, demoted = false,
        needs_spaced_revalidation = false,
    }
end

local function startRecord(word)
    local r
    if not legacy_disabled and not archived[word] and not legacy_hidden[word] then
        r = copy(legacy[word])
    end
    if not r or not next(r) then return newRecord() end
    r.recent = type(r.recent) == "table" and r.recent or {}
    r.mastery_streak_timestamps = type(r.mastery_streak_timestamps) == "table"
        and r.mastery_streak_timestamps or {}
    if r.ever_mastered and not r.demoted and legacy[word]
        and legacy[word].mastery_streak_timestamps == nil then
        r.needs_spaced_revalidation = true
    end
    -- Previous v1 releases stored every correct tap, not only genuinely spaced
    -- attempts. Rebuild its progress from the timestamps without mutating legacy.
    local count, previous = 0, nil
    for i = 1, #r.mastery_streak_timestamps do
        local at = tonumber(r.mastery_streak_timestamps[i])
        if at and (not previous or (at - previous >= GAP
            and os.date("%Y-%m-%d", at) ~= os.date("%Y-%m-%d", previous))) then
            count = count + 1
            previous = at
        end
    end
    r.spaced_progress = math.min(REQUIRED, count)
    return r
end

local function recentWrong(r, amount)
    local recent = r.recent or {}
    local count = 0
    for i = math.max(1, #recent - amount + 1), #recent do
        if recent[i] == false then count = count + 1 end
    end
    return count
end

local function trailingWrong(r)
    local n = 0
    for i = #(r.recent or {}), 1, -1 do
        if r.recent[i] == false then n = n + 1 else break end
    end
    return n
end

local function updateRecord(r, at, got)
    r.total = (tonumber(r.total) or 0) + 1
    r.recent = type(r.recent) == "table" and r.recent or {}
    r.mastery_streak_timestamps = type(r.mastery_streak_timestamps) == "table"
        and r.mastery_streak_timestamps or {}
    r.last_review = at
    if got then
        r.correct = (tonumber(r.correct) or 0) + 1
        r.success_streak = (tonumber(r.success_streak) or 0) + 1
        table.insert(r.recent, true)
        -- Extra answers in the same study session do not undo existing spaced
        -- progress. Only a qualifying new day advances the mastery chain.
        local last = tonumber(r.mastery_streak_timestamps[#r.mastery_streak_timestamps])
        if not last or (at - last >= GAP
            and os.date("%Y-%m-%d", at) ~= os.date("%Y-%m-%d", last)) then
            table.insert(r.mastery_streak_timestamps, at)
            r.spaced_progress = math.min(REQUIRED, (tonumber(r.spaced_progress) or 0) + 1)
        end
        while #r.mastery_streak_timestamps > REQUIRED do
            table.remove(r.mastery_streak_timestamps, 1)
        end
    else
        r.wrong = (tonumber(r.wrong) or 0) + 1
        r.success_streak = 0
        r.mastery_streak_timestamps = {}
        r.spaced_progress = 0
        table.insert(r.recent, false)
    end
    while #r.recent > 10 do table.remove(r.recent, 1) end

    local total = r.total
    local recent_size = math.min(10, #r.recent)
    local recent_correct = recent_size - recentWrong(r, recent_size)
    -- The overall percentage is always shown, but recent retention allows a
    -- recovering card to reach Learned without old mistakes blocking forever.
    local recent_rate = recent_size > 0 and recent_correct / recent_size or 0
    local overall_rate = (tonumber(r.correct) or 0) / math.max(1, total)
    local strong_recent = (recent_size >= 5 and recent_rate >= .80)
    local good_rate = overall_rate >= .80 or strong_recent
    local spaced = (tonumber(r.spaced_progress) or 0) >= REQUIRED
    if r.ever_mastered and not r.demoted then
        if trailingWrong(r) >= 2 or recentWrong(r, 5) >= 3 then
            r.demoted = true
        end
    end
    if total >= 8 and spaced and good_rate then
        r.ever_mastered = true
        r.demoted = false
        r.needs_spaced_revalidation = false
    end
end

local function classify(r)
    if type(r) ~= "table" or (tonumber(r.total) or 0) <= 0 then return "untracked" end
    if r.ever_mastered and r.demoted then return "demoted" end
    if r.ever_mastered and not r.needs_spaced_revalidation then return "mastered" end
    local total, wrong = tonumber(r.total) or 0, tonumber(r.wrong) or 0
    if total >= 5 and ((wrong >= 3 and wrong / total >= .60) or recentWrong(r, 5) >= 3) then
        return "problematic"
    end
    return "learning"
end

local state = {}
local function rebuildWord(word)
    local r = startRecord(word)
    local events, err = syncCollect(word)
    if not events then warn("Cannot rebuild word", word, err) end
    for _, ev in ipairs(events or {}) do
        if syncIsVisible(ev) then updateRecord(r, ev.review_time, ev.got == 1) end
    end
    state[word] = r
    return r
end

local function rebuildAll()
    state = {}
    if not legacy_disabled then
        for word in pairs(legacy) do
            if not archived[word] then state[word] = startRecord(word) end
        end
    end
    local events, err = syncCollect()
    if not events then warn("Could not read recorded reviews:", err); return end
    for _, ev in ipairs(events) do
        if syncIsVisible(ev) then
            local r = state[ev.word]
            if not r then r = startRecord(ev.word); state[ev.word] = r end
            updateRecord(r, ev.review_time, ev.got == 1)
        end
    end
end

-- Pending journal is used ONLY if SQLite cannot accept an event. It is not
-- allowed to prevent the normal Vocabulary Builder action from completing.
local function encode(s)
    return (s:gsub("[^%w%-_%.]", function(c) return string.format("%%%02X", c:byte()) end))
end
local function decode(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
local seq = {value=0}
local session = tostring(os.time()) .. "-" .. tostring({}):gsub("table: ", "")
-- A random session namespace plus a monotonic serial identifies the answer,
-- not the word, timestamp, rating or mutable SRS counter. No per-answer I/O
-- once the namespace has been established. Existing learning-v2 keys stay intact.
local function nextKey(review)
    if review and not seq.nonce then
        local f = io.open("/dev/urandom", "rb")
        local bytes = f and f:read(16)
        if f then f:close() end
        local nonce
        if bytes and #bytes == 16 then
            nonce = (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
        else
            nonce = withDB(function(db)
                local rows = sqlRows(db, "SELECT lower(hex(randomblob(16))) AS nonce;")
                return (rows.nonce or {})[1]
            end)
        end
        if type(nonce) ~= "string" or #nonce ~= 32 or not nonce:match("^[0-9a-f]+$") then
            return nil
        end
        seq.nonce = nonce
    end
    seq.value = seq.value + 1
    if review then return "review-v1:" .. seq.nonce .. ":" .. tostring(seq.value) end
    return "learning-v2:" .. session .. ":" .. tostring(seq.value)
end
local function insertEvent(ev)
    return withDB(function(db)
        execute(db, [[INSERT OR IGNORE INTO audit_events
          (event_key,word,review_time,got,review_mode) VALUES (?,?,?,?,?);]],
          ev.key, ev.word, ev.time, ev.got and 1 or 0,
          normalizeReviewMode(ev.review_mode))
        local changes = sqlRows(db, "SELECT changes() AS n;")
        if tonumber((changes.n or {})[1]) == 1 then return "inserted" end
        -- Only duplicate/retry needs a readback here; the ordinary answer
        -- is verified by confirmCommittedReview after native commit.
        local rows = sqlRows(db, "SELECT word, review_time, got FROM audit_events WHERE event_key="
            .. sqlQuote(ev.key) .. ";")
        if (rows.word or {})[1] ~= ev.word
                or tonumber((rows.review_time or {})[1]) ~= tonumber(ev.time)
                or tonumber((rows.got or {})[1]) ~= (ev.got and 1 or 0) then
            error("Review identity conflicts with stored event", 0)
        end
        return "existing"
    end)
end
local function persistUndo(key, word, at)
    local target = key:match("^learning%-undo%-v4:(review%-v1:[%w:%-]+)$")
    return withDB(function(db)
        db:exec("BEGIN IMMEDIATE;")
        local good, result = pcall(function()
            local old = sqlRows(db, "SELECT event_seq FROM audit_undo_ops WHERE op_key="
                .. sqlQuote(key) .. ";")
            local previous_id=tonumber((old.event_seq or {})[1])
            if previous_id and not target then return true end
            -- Older FlipSide versions generated a fresh operation ID on retry.
            -- Recognize their already-committed Undo by the *exact* event
            -- identity, so recovery cannot mark a second same-second entry.
            if target then
                local selected = sqlRows(db, "SELECT seq, word, review_time FROM audit_events WHERE event_key="
                    .. sqlQuote(target) .. ";")
                local id = tonumber((selected.seq or {})[1])
                if not id then return false end
                if (selected.word or {})[1] ~= word or tonumber((selected.review_time or {})[1]) ~= at
                        or (previous_id and previous_id~=id) then
                    error("Undo review identity conflict", 0)
                end
                execute(db, "UPDATE audit_events SET undone=1 WHERE seq=?;", id)
                execute(db, "INSERT OR IGNORE INTO audit_undo_ops(op_key,event_seq) VALUES(?,?);", key, id)
                return true
            end
            if at and at > 0 then
                local previously_undone = sqlRows(db, [[SELECT o.event_seq AS seq
                    FROM audit_undo_ops o JOIN audit_events e ON e.seq=o.event_seq
                    WHERE e.word=]] .. sqlQuote(word)
                    .. " AND e.review_time=" .. math.floor(at)
                    .. " AND e.undone=1 LIMIT 1;")
                if tonumber((previously_undone.seq or {})[1]) then return true end
            end
            local query = "SELECT seq FROM audit_events WHERE word=" .. sqlQuote(word)
                .. " AND undone=0 AND archived=0"
                .. " AND seq NOT IN (SELECT event_seq FROM audit_hidden_events)"
            if at and at > 0 then query = query .. " AND review_time=" .. math.floor(at) end
            query = query .. " ORDER BY seq DESC LIMIT 1;"
            local selected = sqlRows(db, query)
            local id = tonumber((selected.seq or {})[1])
            if not id then return false end
            execute(db, "UPDATE audit_events SET undone=1 WHERE seq=?;", id)
            execute(db, "INSERT OR IGNORE INTO audit_undo_ops(op_key,event_seq) VALUES(?,?);", key, id)
            return true
        end)
        if not good then db:exec("ROLLBACK;"); error(result, 0) end
        db:exec("COMMIT;")
        return result
    end)
end
local function writeJournal(ev)
    local file = io.open(JOURNAL_PATH, "ab")
    if not file then return false end
    local code = ev.undo and "U" or (ev.got and "1" or "0")
    local success = file:write(ev.key .. "|" .. encode(ev.word) .. "|"
        .. tostring(ev.time or 0) .. "|" .. code .. "|"
        .. encodeReviewMode(ev.review_mode) .. "\n")
    local flushed = file:flush()
    local closed = file:close()
    return success ~= nil and flushed ~= nil and closed ~= nil
end
local function readJournal()
    local f = io.open(JOURNAL_PATH, "rb")
    if not f then return {} end
    local rows = {}
    for line in f:lines() do
        local key, word, at, code, mode_code =
            line:match("^([^|]+)|([^|]+)|(%d+)|([01U])|([MCSUABD])$")
        if not key then
            -- Journals left by earlier versions had no mode field.
            key, word, at, code = line:match("^([^|]+)|([^|]+)|(%d+)|([01U])$")
            mode_code = "U"
        end
        if key then
            rows[#rows + 1] = {key = key, word = decode(word),
                time = tonumber(at), got = code == "1", undo = code == "U",
                review_mode = decodeReviewMode(mode_code)}
        end
    end
    f:close()
    return rows
end
local function replayJournal()
    local rows = readJournal()
    if #rows == 0 then return true end
    for _index, ev in ipairs(rows) do
        local ok, err
        if ev.undo then ok, err = persistUndo(ev.key, ev.word, ev.time)
        else ok, err = insertEvent(ev) end
        if ok == nil or (ev.undo and ev.key:match("^learning%-undo%-v4:") and ok ~= true) then warn("Journal needs retry:", err); return false end
    end
    local ok, err = os.remove(JOURNAL_PATH)
    if not ok then warn("Could not remove replayed journal:", err) end
    return true
end
replayJournal()
rebuildAll()

local function reportSaveFailure(err)
    warn("Learning event not written to SQLite:", err)
    -- Do not block native Vocabulary Builder review with a modal popup.
end
local function storeAttempt(word, got, at, review_mode, event_key)
    if not trimWord(word) then return end
    -- Older pending events must be replayed before newer ones are recorded.
    replayJournal()
    local ev = {key = event_key or nextKey(), word = word, got = got, time = at or os.time(),
        review_mode = normalizeReviewMode(review_mode)}
    local ok, err = insertEvent(ev)
    if ok == nil and not writeJournal(ev) then
        reportSaveFailure("SQLite and recovery journal unavailable: " .. tostring(err))
    end
    if ok == "existing" then return end
    local r = state[word]
    if not r then r = startRecord(word); state[word] = r end
    updateRecord(r, ev.time, got)
end

-- Check a flashcard answer *after* the native database says it is committed.
-- This is an idempotent fallback for KOReader versions or third-party patches
-- where the gotOrForgot/batchUpdateItems hook does not see the same item.
-- Never manufacture a mode for an old review: the caller supplies the exact
-- timestamp of the just-committed native answer, not the card's current mode.
-- Used only after the native KOReader review was committed successfully.
-- Verify the exact word, time, result and recorded mode in SQLite before
-- telling Flashcards that the review has been captured. Native hooks may have
-- saved the event first: those are enriched, not duplicated.
local function confirmCommittedReview(word, got, review_time, review_mode, event_key)
    if not trimWord(word) or type(got) ~= "boolean" then
        return false, "Invalid review data"
    end
    local at = tonumber(review_time)
    if not at or at <= 0 then return false, "No saved review timestamp" end
    at = math.floor(at)
    local mode = normalizeReviewMode(review_mode)

    -- The old version silently accepted a pending UNKNOWN journal entry as
    -- "recorded", even if SQLite was inaccessible. Replay and verify instead.
    if not replayJournal() then
        return false, "Could not replay saved review history"
    end

    local function matchingEvent()
        return withDB(function(db)
            local rows = sqlRows(db, [[SELECT e.seq AS seq, e.review_mode AS review_mode, e.event_key AS event_key
                FROM audit_events e
                LEFT JOIN audit_hidden_events h ON h.event_seq=e.seq
                WHERE e.word=]] .. sqlQuote(word)
                .. " AND e.review_time=" .. at
                .. " AND e.got=" .. (got and 1 or 0)
                .. (event_key and " AND e.event_key=" .. sqlQuote(event_key) or "")
                .. " AND e.undone=0 AND e.archived=0 AND h.event_seq IS NULL"
                .. " ORDER BY e.seq DESC LIMIT 1;")
            local seq_id = tonumber((rows.seq or {})[1])
            if not seq_id then return false end
            local saved_mode = normalizeReviewMode((rows.review_mode or {})[1])
            if mode ~= "unknown" and saved_mode == "unknown" then
                execute(db, "UPDATE audit_events SET review_mode=? WHERE seq=?;",
                    mode, seq_id)
                saved_mode = mode
            end
            if mode ~= "unknown" and saved_mode ~= mode then
                return "conflict"
            end
            return (rows.event_key or {})[1]
        end)
    end

    local found, read_err = matchingEvent()
    if found == nil then return false, "Cannot read review history: " .. tostring(read_err) end
    if found == "conflict" then
        return false, "The saved review has a different retrieval model"
    end
    if found then return true, nil, found end

    -- The stock hook did not capture this answer. Save a NEW event with its
    -- exact, already committed timestamp and the mode used on that card.
    local ev = {key = event_key or nextKey(), word = word, time = at, got = got,
        review_mode = mode}
    local saved, write_err = insertEvent(ev)
    if not saved then
        -- Retain the answer for later recovery, but do not falsely claim that
        -- the requested accuracy statistics are already available.
        if not writeJournal(ev) then
            reportSaveFailure(write_err or "recovery journal unavailable")
            return false, "Cannot write review history or recovery journal"
        end
        return false, "Review queued; statistics database was unavailable"
    end
    -- Keep the Learning dashboard's in-memory record in sync with the event.
    local r = state[word]
    if not r then r = startRecord(word); state[word] = r end
    if saved == "inserted" then updateRecord(r, at, got) end
    local verified, verify_err = matchingEvent()
    if verified ~= ev.key then
        return false, "Cannot verify recorded retrieval model: "
            .. tostring(verify_err or verified)
    end
    return true, nil, ev.key
end

local function undoAttempt(word, review_time, identity)
    if not trimWord(word) then return false end
    if not replayJournal() then return nil end
    local at = tonumber(review_time) or 0
    -- Stable ID across restarts: an interrupted recovery is the *same* Undo,
    -- not a new request that might remove another review in that second.
    local key = identity and ("learning-undo-v4:" .. identity)
        or (at > 0 and ("learning-undo-v3:" .. encode(word) .. ":"
        .. tostring(math.floor(at))) or nextKey())
    local ev = {key = key, word = word, time = at, undo = true}
    local changed, err = persistUndo(ev.key, word, at)
    if changed then rebuildWord(word)
    elseif changed == nil and not identity then
        if not writeJournal(ev) then
            reportSaveFailure("Undo journal unavailable: " .. tostring(err))
        end
    end
    return changed
end

-- A reset only changes what Learning Analysis counts. It never touches the
-- stock Vocabulary Builder DB, review scheduling, or the Activity Stats DB.
-- Old v1 records generally contain aggregates rather than individual events.
-- For an aggregate with precisely ONE review, its last_review timestamp is the
-- timestamp of that review, so it is safe to apply the period filter to it.
-- For two or more reviews, last_review does NOT tell us the dates of the
-- earlier ones. Never attribute those undated aggregates to a chosen period.
-- Hidden events remain on disk for backup; stock Vocabulary Builder and the
-- independent Activity Stats database are never modified by this reset.
local function legacyReviewCount(word)
    if legacy_disabled or archived[word] or legacy_hidden[word] then return 0 end
    local r = legacy[word]
    if type(r) ~= "table" then return 0 end
    return math.max(0, math.floor(tonumber(r.total) or 0))
end

local function singletonLegacyTimestamp(word)
    if legacyReviewCount(word) ~= 1 then return nil end
    local r = legacy[word]
    local at = tonumber(r.last_review)
    -- Older variants may have saved the one correct answer only in this array.
    if not at and tonumber(r.correct) == 1 and tonumber(r.wrong) == 0 then
        local stamps = r.mastery_streak_timestamps
        if type(stamps) == "table" and #stamps == 1 then
            at = tonumber(stamps[1])
        end
    end
    -- Exclude empty and obviously invalid timestamps. Never invent a date.
    if at and at >= 946684800 and at <= os.time() + 300 then
        return math.floor(at)
    end
    return nil
end

local function legacyCountInPeriod(word, from_time, before_time, all_history)
    local count = legacyReviewCount(word)
    if count == 0 then return 0 end
    if all_history then return count end
    local at = singletonLegacyTimestamp(word)
    if at and (not from_time or at >= from_time)
        and (not before_time or at < before_time) then
        return 1
    end
    return 0
end

local function startDay(days_ago)
    local today = os.date("*t")
    return os.time({year=today.year, month=today.month,
        day=today.day-(days_ago or 0), hour=0, min=0, sec=0})
end

local function parseCalendarDate(s)
    local y,m,d = tostring(s or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    y,m,d = tonumber(y),tonumber(m),tonumber(d)
    if not y or not m or not d or y < 1970 or y > 2100 then return nil end
    local noon = os.time({year=y,month=m,day=d,hour=12,min=0,sec=0})
    if not noon or os.date("%Y-%m-%d",noon) ~= s then return nil end
    local from = os.time({year=y,month=m,day=d,hour=0,min=0,sec=0})
    local to = os.time({year=y,month=m,day=d+1,hour=0,min=0,sec=0})
    return from, to
end

local function resetWhere(word, from_time, before_time)
    local clause = "word=" .. sqlQuote(word) .. " AND undone=0 AND archived=0"
        .. " AND seq NOT IN (SELECT event_seq FROM audit_hidden_events)"
    if from_time then clause = clause .. " AND review_time >= " .. math.floor(from_time) end
    if before_time then clause = clause .. " AND review_time < " .. math.floor(before_time) end
    return clause
end

local function resetPreview(word, from_time, before_time, all_history)
    return withDB(function(db)
        local result = sqlRows(db, "SELECT COUNT(*) AS n FROM audit_events WHERE "
            .. resetWhere(word, from_time, before_time) .. ";")
        local count = tonumber((result.n or {})[1]) or 0
        -- Include imported reviews without adding them to the original DB.
        local merged_count, merge_error = syncRemotePreviewCount(word, from_time, before_time)
        if not merged_count then error(merge_error or "cannot read sync history") end
        count = merged_count
        local legacy_count = legacyCountInPeriod(word, from_time, before_time, all_history)
        return {
            count = count,
            legacy_count = legacy_count,
            older_total = legacyReviewCount(word),
            singleton_time = singletonLegacyTimestamp(word),
        }
    end)
end

local function resetReviews(word, from_time, before_time, all_history)
    if not trimWord(word) then return nil, "missing word" end
    -- Do not replay a pre-reset attempt after the reset. Pending writes must be
    -- reconciled first or the reset is aborted without changing anything.
    if not replayJournal() then return nil, "pending reviews could not be saved" end
    local legacy_in_period = legacyCountInPeriod(word, from_time, before_time, all_history)
    local before_count, count_error = syncRemotePreviewCount(word, from_time, before_time)
    if not before_count then return nil, count_error end
    local hide_legacy = all_history or legacy_in_period > 0
    local result, err = withDB(function(db)
        db:exec("BEGIN IMMEDIATE;")
        local good, outcome = pcall(function()
            local where = resetWhere(word, from_time, before_time)
            local existing = sqlRows(db, "SELECT COUNT(*) AS n FROM audit_events WHERE " .. where .. ";")
            local count = tonumber((existing.n or {})[1]) or 0
            -- Keep all old data intact; a per-word exclusion prevents the
            -- read-only legacy baseline from being counted again.
            if hide_legacy then
                execute(db, "INSERT OR IGNORE INTO audit_legacy_excluded(word) VALUES (?);", word)
            end
            if count > 0 then
                db:exec("INSERT OR IGNORE INTO audit_hidden_events(event_seq,cleared_at) "
                    .. "SELECT seq, " .. math.floor(os.time())
                    .. " FROM audit_events WHERE " .. where .. ";")
            end
            return count + legacy_in_period
        end)
        if not good then db:exec("ROLLBACK;"); error(outcome, 0) end
        db:exec("COMMIT;")
        return outcome
    end)
    if result == nil then return nil, err end
    if hide_legacy then legacy_hidden[word] = true end
    local marked, mark_err = syncMark(word, from_time, before_time, "hidden")
    if not marked then
        rebuildWord(word)
        warn("Could not hide imported reviews after local reset:", mark_err)
        return nil, "local reset saved, but remote sync reset failed: " .. tostring(mark_err)
    end
    rebuildWord(word)
    return before_count + legacy_in_period
end

-- Archiving is deliberately non-destructive. Deleted cards disappear from the
-- analysis, but their event rows remain available for recovery. Re-adding the
-- same spelling starts a fresh history instead of reviving old attempts.
local function archiveWord(word)
    if not trimWord(word) then return end
    local ok, err = withDB(function(db)
        db:exec("BEGIN IMMEDIATE;")
        local done, problem = pcall(function()
            execute(db, "INSERT OR IGNORE INTO audit_archived_words(word) VALUES (?);", word)
            execute(db, "UPDATE audit_events SET archived=1 WHERE word=?;", word)
        end)
        if not done then db:exec("ROLLBACK;"); error(problem, 0) end
        db:exec("COMMIT;")
        return true
    end)
    if ok then
        local marked, mark_err = syncMark(word, nil, nil, "archived")
        if not marked then warn("Could not archive imported word events:", mark_err) end
        archived[word] = true
        state[word] = newRecord()
    else warn("Could not archive deleted word:", err) end
end

local function archiveAll()
    local ok, err = withDB(function(db)
        db:exec("BEGIN IMMEDIATE;")
        local done, problem = pcall(function()
            db:exec("UPDATE audit_events SET archived=1 WHERE archived=0;")
            execute(db, "INSERT OR REPLACE INTO audit_meta(key,value) VALUES ('legacy_disabled','1');")
        end)
        if not done then db:exec("ROLLBACK;"); error(problem, 0) end
        db:exec("COMMIT;")
        return true
    end)
    if ok then
        local marked, mark_err = syncMark(nil, nil, nil, "archived")
        if not marked then warn("Could not archive imported history:", mark_err) end
        legacy_disabled = true
        state = {}
        -- Pending events from before an explicit full purge must not reappear.
        local f = io.open(JOURNAL_PATH, "wb")
        if f then f:close() end
    else warn("Could not archive learning history after purge:", err) end
end

local categories = {
    problematic = _("Difficult"),
    demoted = _("Needs relearning"),
    mastered = _("Learned"),
    learning = _("Learning"),
    untracked = _("Not reviewed"),
}
-- Fixed order requested by the user. Do not read old saved custom orders.
local CATEGORY_ORDER = {"mastered", "learning", "demoted", "problematic", "untracked"}
local function orderLabel(key)
    if key == "help" then return _("About these categories") end
    return categories[key] or tostring(key)
end
-- Keep UI callback failures from propagating into KOReader's main event loop.
-- Kindle diagnostic build: independently persist caught UI exceptions because
-- the ordinary launcher's crash.log may be missing or inaccessible.
-- This does not write to the review databases or modify any review state.
local function writeAuditDiagnostic(name, traceback)
    local target = DIR .. "/vocabulary_builder_audit_diagnostic.log"
    local ok, failure = pcall(function()
        local file, error_message = io.open(target, "a")
        if not file then error(error_message or "Cannot open diagnostic file") end
        file:write("\n--- Learning Audit UI error ",
            os.date("%Y-%m-%d %H:%M:%S"), " ---\n",
            tostring(name), "\n", tostring(traceback), "\n")
        file:close()
    end)
    return ok, (ok and target or tostring(failure))
end

local function safeUI(name, fn)
    local ok, err = xpcall(fn, function(e)
        return debug.traceback(tostring(e), 2)
    end)
    if not ok then
        warn("Learning Audit UI / " .. name .. ":", err)
        local saved, location_or_error = writeAuditDiagnostic(name, err)
        pcall(function()
            local first_line = tostring(err):match("^[^\r\n]+") or "Unknown error"
            if #first_line > 180 then first_line = first_line:sub(1, 180) .. "..." end
            local message = "Learning Audit error: " .. first_line
            if saved then
                message = message .. "\nDiagnostic: vocabulary_builder_audit_diagnostic.log (settings)"
            else
                message = message .. "\nCould not save diagnostic: " .. tostring(location_or_error)
            end
            showAuditWidget(InfoMessage:new{
                text = message,
                timeout = 15,
            })
        end)
    end
    return ok
end

-- Use the same live family and configured UI size as every FlipSide menu.
-- Keep explicit metric sizes (bold values, symbols) instead of replacing
-- them with the nominal size, and keep KOReader's global fonts untouched.
package.loaded["flipside_audit_style"] = {
    name = function()
        return require("flipside_ai_batch_typography").name()
    end,
    face = function(size)
        return require("flipside_ai_batch_typography").face(size)
    end,
}

local function minimalText(text)
    local screen = Device.screen
    local dialog_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * .92)
    local width = dialog_width
        - 2 * (Size.border.window + Size.padding.button)
        - 2 * math.max(Size.padding.default + Size.margin.default,
            Size.padding.large + Size.margin.title) - 8
    local widget = TextBoxWidget:new{
        text = text, width = math.max(150, width),
        face = package.loaded["flipside_audit_style"].face(), bold = false, alignment = "left",
    }
    widget.not_focusable = true
    return widget
end

-- KOReader v2026.07.2 ButtonDialog:onCloseWidget() queues "flashui".
-- Override ONLY the calendar/statistics ButtonDialog instances: the native
-- method does nothing else besides requesting a flashing repaint.
-- All callbacks (tap-outside, menu navigation, recording) remain native.
package.loaded["flipside_audit_style"].closeDialogWithoutFlash = function(dialog)
    dialog.onCloseWidget = function(self)
        UIManager:setDirty(nil, function()
            return "ui", self.movable and self.movable.dimen
        end)
    end
end

local function minimalDialog(title, widgets, buttons, cover_card_frame, owner, prepare)
    -- The native ButtonTable allows exact control of face, size and weight
    -- for each row. This avoids changing the global KOReader Button class.
    for _, row in ipairs(buttons or {}) do
        for _, button in ipairs(row) do
            button.font_face = package.loaded["flipside_audit_style"].name()
            button.font_size = require("flipside_ai_batch_typography").SIZE or 17
            button.font_bold = false
        end
    end
    local dialog = ButtonDialog:new{
        title = title, use_info_style = false,
        title_face = package.loaded["flipside_audit_style"].face(), title_align = "center",
        width_factor = .92, _added_widgets = widgets, buttons = buttons,
    }
    if cover_card_frame then
        -- Only the Study Calendar is created through this covered-dialog path.
        package.loaded["flipside_audit_style"].closeDialogWithoutFlash(dialog)
        require("flipside_review_popup_position").centerNative(dialog, Device.screen:getHeight())
        require("flipside_frame_cover").attach(dialog, { preserve_card = true, pin_popup = true })
    end
    if owner then
        -- Native UIManager inserts nonmodal windows below retained modal
        -- menus. Bind the actual list/detail owner BEFORE showing so the
        -- private popup policy keeps this child in front and closes only
        -- its own descendants, never its parents.
        dialog._fs_explicit_owner = owner
        dialog.modal = true
        dialog.dismissable = true
    end
    if prepare then prepare(dialog) end
    showAuditWidget(dialog)
    return dialog
end

local function minimalInfo(text, timeout)
    showAuditWidget(InfoMessage:new{
        text = text, timeout = timeout, show_icon = false,
        width_factor = .88,
    })
end

local function detailText(card)
    local r = card.record or newRecord()
    local total = tonumber(r.total) or 0
    local correct = tonumber(r.correct) or 0
    local wrong = tonumber(r.wrong) or 0
    local percent = total > 0 and math.floor(correct / total * 100 + .5) or 0
    local last = tonumber(r.last_review)
    local when = last and os.date("%d/%m/%Y", last) or _("Never")
    local history = {}
    for _, got in ipairs(r.recent or {}) do
        history[#history + 1] = got and "✓" or "×"
    end
    return {
        minimalText(string.upper(categories[card.category] or "Learning"), "smallinfofont", 15),
        minimalText(total > 0 and (tostring(percent) .. "% correct") or "No reviews yet", "infofont", 23),
        minimalText(string.format("%d correct  ·  %d wrong   (%d reviews)",
            correct, wrong, total), "smallinfofont", 17),
        minimalText(string.format("Streak %d  ·  Mastery %d/%d",
            tonumber(r.success_streak) or 0,
            math.min(REQUIRED, tonumber(r.spaced_progress) or 0), REQUIRED), "smallinfofont", 17),
        minimalText("Last review: " .. when, "smallinfofont", 16),
        minimalText(#history > 0 and ("Recent: " .. table.concat(history, "  "))
            or "No recent answers", "smallinfofont", 16),
    }
end

-- Word details: the selected Mastery Dashboard presentation. Native widgets
-- and existing action callbacks only; no changes to audit records or SRS.
local function wordDetailsDialog(card, actions, owner, compact_rect, model_pages)
    local Frame = require("ui/widget/container/framecontainer")
    local Center = require("ui/widget/container/centercontainer")
    local Text = require("ui/widget/textwidget")
    local Button = require("ui/widget/button")
    local style = package.loaded.flipside_audit_style
    local typography = require("flipside_ai_batch_typography")
    local screen = Device.screen:getSize()
    local popup_width = compact_rect and compact_rect.w or owner and owner._fs_panel and owner._fs_panel:getSize().w
        or math.floor(math.min(screen.w,screen.h)*.79)
    popup_width = math.min(popup_width,math.floor(screen.w*.94))
    -- The native dialog already supplies its border and button padding.
    -- Center the entire body in that inner width: a narrower unwrapped
    -- _added_widgets child is otherwise left-aligned by ButtonDialog.
    local outer = popup_width-2*(Size.border.window+Size.padding.button)
    local rim = math.max(2,math.floor(popup_width*.032)-Size.border.window-Size.padding.button)
    local width = outer-2*rim
    local height_limit = screen.h-2*(Size.border.window+Size.padding.button)-12
    if compact_rect then
        popup_width=compact_rect.w
        outer=popup_width-2*Size.border.window
        rim=math.max(2,math.floor(popup_width*.025))
        width=outer-2*rim
        height_limit=compact_rect.h-(compact_rect.footer_h or 0)-2*Size.border.window-2*rim
    end
    local by_id = {}
    for _,row in ipairs(actions) do for _,action in ipairs(row) do by_id[action.id]=action end end
    local border = math.max(1,Size.line.medium)
    local radius = math.max(Size.radius.window,math.floor(width*.018))
    local gray = Blitbuffer.COLOR_LIGHT_GRAY
    local white = Blitbuffer.COLOR_WHITE
    local dark = Blitbuffer.COLOR_DARK_GRAY
    local function build(font_size, compact, selected_card)
        local card = selected_card or card
        local r = card.record or newRecord()
        local total,correct,wrong = tonumber(r.total) or 0,tonumber(r.correct) or 0,tonumber(r.wrong) or 0
        local fraction = total>0 and math.max(0,math.min(1,correct/total)) or 0
        local percent = total>0 and (tostring(math.floor(100*fraction+.5)).."%") or "N/A"
        local last = tonumber(r.last_review)
        local date = last and os.date("%d/%m/%Y",last) or _("Never")
        -- Reference geometry (relative to the inner band width), not
        -- multiples of the font line height. In short/landscape screens
        -- reduce the vertical budget as well as the nominal point size.
        local vscale=math.min(1, height_limit/(width*(compact_rect and .56 or 1.48)))
        if compact and not compact_rect then vscale=vscale*.85 end
        local function px(ratio) return math.max(1,math.floor(width*ratio+.5)) end
        local function vy(ratio) return math.max(1,math.floor(width*ratio*vscale+.5)) end
        local gap = vy(.018)
        local pad = px(.009)
        local big = math.max(font_size+1,math.floor(font_size*1.36+.5))
        local label_h, value_h = vy(.073), vy(.094)
        local band_h, tile_h, button_h = vy(.108), vy(.182), vy(.108)
        if compact_rect then
            gap=vy(.018)
            label_h,value_h=vy(.073),vy(.094)
            band_h,tile_h=vy(.081),vy(.172)
        end
        -- Give the compact dashboard's descriptive labels their own larger
        -- typography role. Keep the header, numbers and parent rectangle on
        -- their existing sizing policy; fit each label to its measured cell.
        local detail_label_size=compact_rect and math.floor(font_size*1.45+.5) or font_size
        local function glyph(label, size, bold, available, max_h, native_padding)
            label=tostring(label)
            local w
            for n=size,max_h and 5 or 9,-1 do
                w=Text:new{text=label,face=style.face(n),bold=bold==true,padding=not native_padding and 0 or nil,fgcolor=Blitbuffer.COLOR_BLACK}
                local z=w:getSize()
                if (not available or z.w<=available) and (not max_h or z.h<=max_h) then w._fs_font_size=n;return w end
                if w.free then w:free() end
            end
            -- Long words and translations wrap instead of clipping.
            return TextBoxWidget:new{text=label,width=math.max(1,available),face=style.face(9),
                bold=bold==true,alignment="center",fgcolor=Blitbuffer.COLOR_BLACK,bgcolor=white,_fs_font_size=9}
        end
        local function center(child,w,h)
            return Center:new{dimen=Geom:new{w=w,h=h or child:getSize().h},child}
        end
        local function measureInk(label,size,bold,probe_size)
            local w=Text:new{text=label,face=style.face(size),bold=bold,
                padding=0,fgcolor=Blitbuffer.COLOR_BLACK}
            w._fs_font_size=size
            local z=w:getSize()
            local left,top,right,bottom
            local probe={getWidth=function() return math.max(probe_size or width,z.w)+16 end,
                getHeight=function() return math.max(probe_size or height_limit,z.h)+16 end,
                colorblitFrom=function(_,_,x,y,_,_,gw,gh)
                    if gw<=0 or gh<=0 then return end
                    left=math.min(left or x,x); top=math.min(top or y,y)
                    right=math.max(right or x+gw,x+gw); bottom=math.max(bottom or y+gh,y+gh)
                end}
            local ok=pcall(w.paintTo,w,probe,0,0)
            -- For a native variant without the glyph-blit interface, keep
            -- the conservative measured line rectangle instead.
            if not ok or not left then left,top,right,bottom=0,0,z.w,z.h end
            return {widget=w,left=left,top=top,right=right,bottom=bottom}
        end
        -- Size regular compact labels by their painted ink rather than the
        -- font's full line box. Reserve two pixels for raster rounding. The
        -- wrapper never enlarges its assigned cell and owns the text widget.
        local function detailGlyph(label,available,max_h,bold,preferred)
            if not compact_rect then return glyph(label,font_size,bold,available,max_h) end
            for n=preferred or detail_label_size,5,-1 do
                local m=measureInk(label,n,bold)
                local w,h=m.right-m.left+2,m.bottom-m.top+2
                if w<=available and h<=max_h then
                    local result=center(m.widget,w,h)
                    function result:paintTo(bb,x,y)
                        m.widget:paintTo(bb,math.floor(x)+1-m.left,math.floor(y)+1-m.top)
                    end
                    return result
                end
                if m.widget.free then m.widget:free() end
            end
            return glyph(label,font_size,bold,available,max_h)
        end
        local function frame(child, fill, stroke, rounding, padding)
            return Frame:new{radius=rounding or radius,margin=0,padding=padding or 0,
                bordersize=stroke or 0,color=dark,background=fill or white,child}
        end
        local function vgap(n) return VerticalSpan:new{width=n or gap} end
        local function hgap(n) return HorizontalSpan:new{width=n or gap} end
        local function labelBar(label)
            local text=glyph(label,font_size,false,width-2*pad,label_h)
            return frame(center(text,width,math.max(band_h,text:getSize().h)),gray,0,radius,0)
        end
        local function actionButton(action,w,filled)
            local stroke=filled and 0 or border
            local text=glyph(action.text,font_size,false,w-2*(pad+stroke),math.max(5,button_h-2*stroke),true)
            local size=text._fs_font_size or font_size
            local text_h=text:getSize().h
            if text.free then text:free() end
            -- Native Button.height is the LABEL container height, not the
            -- outer frame height. Its vertical padding and border are added
            -- afterwards. White must be implicit: explicit background=white
            -- makes KOReader choose a white border as well.
            local target=math.max(button_h,text_h+2*stroke)
            local button=Button:new{text=action.text,id=action.id,width=w,
                height=target-2*stroke,margin=0,
                text_font_face=style.name(),text_font_size=size,text_font_bold=false,
                background=filled and gray or nil,bordersize=stroke,
                radius=radius,padding_h=pad,padding_v=0,avoid_text_truncation=true,
                callback=action.callback}
            if not filled and button.frame then button.frame.color=dark end
            return button
        end
        local status=categories[card.category] or "Learning"
        if not compact_rect then status=string.upper(status) end
        local function modelBar()
            local status_w=math.floor(width*.30)
            local rule=math.max(1,Size.line.thin)
            local model_w=width-status_w-rule
            local left,right
            if compact_rect then
                -- Fit painted header glyphs into the existing gray band,
                -- rather than shrinking to the full font line height.
                local header_size=math.floor(font_size*1.75+.5)
                local header_h=math.max(5,band_h-2*pad)
                -- Use Meaning Recall as the reference for every concrete
                -- review mode. Its descender must not make it smaller than
                -- the other modes. Check all three names at the same size
                -- so narrow displays cannot pick a different font per page.
                local mode_available=model_w-4*pad
                local mode_size=header_size
                for _,label in ipairs{"Meaning Recall","Contextual Retrieval","Sentence Card"} do
                    local reference=detailGlyph(label,mode_available,header_h,true,mode_size)
                    mode_size=math.min(mode_size,(reference[1] or reference)._fs_font_size or mode_size)
                    if reference.free then reference:free() end
                end
                -- Keep the established mode font as the shared target.  Size
                -- both labels against the full band first, not fixed columns.
                -- Only reduce the common size when their combined measured
                -- ink and margins cannot fit.  Allocate the status its actual
                -- width and move the divider, keeping the mode hit region live.
                local available=width-rule-6*pad
                local label=card.model_label or "All models"
                for n=mode_size,5,-1 do
                    local l=detailGlyph(label,available,header_h,true,n)
                    local r=detailGlyph(status,available,header_h,false,n)
                    if l:getSize().w+r:getSize().w<=available then
                        left,right=l,r
                        break
                    end
                    if l.free then l:free() end
                    if r.free then r:free() end
                end
                if not left then
                    -- Pathological narrow/localized screens retain the bounded
                    -- existing fallback instead of overflowing the header.
                    left=detailGlyph(label,math.max(1,mode_available),header_h,true,mode_size)
                    right=detailGlyph(status,math.max(1,status_w-2*pad),header_h,false,mode_size)
                else
                    status_w=right:getSize().w+2*pad
                    model_w=width-status_w-rule
                end
            else
                left=glyph(card.model_label or "All models",font_size,true,model_w-4*pad,label_h)
                right=glyph(status,font_size,false,status_w-2*pad,label_h)
            end
            local h=math.max(band_h,left:getSize().h,right:getSize().h)
            local row=HorizontalGroup:new{align="center",hgap(2*pad),left,
                hgap(math.max(0,model_w-2*pad-left:getSize().w)),
                LineWidget:new{dimen=Geom:new{w=rule,h=math.max(1,math.floor(h*.60))},background=dark},
                center(right,status_w,h)}
            local header=frame(center(row,width,h),gray,0,radius,0)
            if compact_rect then header._fs_model_width=model_w end
            return header
        end
        if compact_rect and card.comparison then
            -- The four-mode page repeats the exact two-column tile layout
            -- in a second row, with its own taller, centered shell.
            local entries=card.comparison
            local n=#entries
            local H=height_limit
            -- The normal two-column row is the reference geometry. On a
            -- short screen only, reduce the row height to fit both rows
            -- within the safe band; never resize the other pages.
            local grid_limit=compact_rect.grid_max_h and (compact_rect.grid_max_h-(compact_rect.footer_h or 0)-2*Size.border.window-2*rim) or H
            local function rowGeometry(h)
                local header=math.max(1,math.floor(h*.14))
                local space=math.max(1,math.floor(h*.015))
                return 2*h-header+math.max(2,math.floor(h*.025))-space
            end
            if n==4 then
                while H>0 and rowGeometry(H)>grid_limit do H=H-1 end
                if H<50 then return nil end
            end
            local header_h=math.max(1,math.floor(H*.14))
            local names_h=math.max(1,math.floor(H*.10))
            local space=math.max(1,math.floor(H*.015))
            local panel_h=H-header_h-names_h-2*space
            local column_gap=math.max(2,math.floor(width*.035))
            local columns=n==4 and 2 or n
            local cw=math.floor((width-(columns-1)*column_gap)/columns)
            local stroke=math.max(1,Size.line.thin)
            local inset=math.max(2,math.floor(cw*.075))
            local iw=cw-2*stroke-2*inset
            local ih=panel_h-2*stroke
            if iw<15 or ih<30 then return nil end
            local comparison_fits=true
            -- Individual compact statistics define the preferred text sizes.
            -- Fit painted ink into fixed rows, reducing only for actual constraints.
            local function height(f,h) return math.max(1,math.floor(f*h+.5)) end
            local function sized(label,size,bold,w,h,ink_h)
                local text=detailGlyph(label,w,ink_h,bold,size)
                local z=text:getSize()
                if z.w>w or z.h>ink_h or z.h>h then comparison_fits=false end
                return center(text,w,h)
            end
            local title_cap=math.max(5,header_h-2*pad)
            local title=detailGlyph("Review Comparison",width-4*pad,title_cap,true,math.floor(font_size*1.75+.5))
            local tz=title:getSize()
            if tz.w>width-4*pad or tz.h>title_cap then comparison_fits=false end
            local header=frame(center(HorizontalGroup:new{align="center",hgap(2*pad),title,
                hgap(math.max(0,width-2*pad-title:getSize().w))},width,header_h),gray,0,radius,0)
            header._fs_model_width=width -- the full comparison title advances the cycle
            local cols=HorizontalGroup:new{align="center"}
            -- All column labels share a common fitted font, including the
            -- longest name. Keep the percentages visually dominant.
            local name_cap=math.max(1,names_h-2)
            local pct_cap=height(.14,ih)
            local metric_cap=height(.15,ih)
            local name_size=math.floor(font_size*1.75+.5)
            local pct_size=math.floor(font_size*2.1+.5)
            local metric_size=detail_label_size
            local function sharedSize(label,size,bold,w,h)
                local fitted=detailGlyph(label,w,h,bold,size)
                local n=(fitted[1] or fitted)._fs_font_size or size
                if fitted.free then fitted:free() end
                return math.min(size,n)
            end
            for _,entry in ipairs(entries) do
                local r=entry.record
                local count=tonumber(r.total) or 0
                local frac=math.max(0,math.min(1,(tonumber(r.correct) or 0)/math.max(1,count)))
                local level=math.max(0,math.min(REQUIRED,tonumber(r.spaced_progress) or 0))
                name_size=sharedSize(entry.label,name_size,false,cw-2,name_cap)
                pct_size=sharedSize(count>0 and (tostring(math.floor(frac*100+.5)).."%") or "N/A",pct_size,true,iw,pct_cap)
                for _,label in ipairs{"Reviews · "..count,"Streak · "..(tonumber(r.success_streak) or 0),"Mastery "..level.."/"..REQUIRED} do
                    metric_size=sharedSize(label,metric_size,false,iw,metric_cap)
                end
            end
            -- Small rounded grayscale bars drawn as integer scanlines.
            -- No bitmaps, timers or extra refreshes; widths are exact.
            local function rounded(bb,x,y,w,h,c)
                if w<=0 or h<=0 then return end
                local rad=math.min(math.floor(h/3),math.floor(w/2))
                for yy=0,h-1 do
                    local dy=math.max(0,rad-yy-.5,yy+.5-(h-rad))
                    local cut=math.floor(rad-math.sqrt(math.max(0,rad*rad-dy*dy))+.5)
                    if w>2*cut then bb:paintRect(x+cut,y+yy,w-2*cut,1,c) end
                end
            end
            local function bar(w,h,fraction)
                local widget=Center:new{dimen=Geom:new{w=w,h=h},LineWidget:new{dimen=Geom:new{w=w,h=h},background=gray}}
                widget._fs_comparison_fraction=fraction
                function widget:paintTo(bb,x,y)
                    rounded(bb,x,y,w,h,Blitbuffer.Color8(221))
                    rounded(bb,x,y,math.floor(w*fraction+.5),h,Blitbuffer.Color8(51))
                end
                return widget
            end
            local function mastery(w,h,level)
                local widget=Center:new{dimen=Geom:new{w=w,h=h},LineWidget:new{dimen=Geom:new{w=w,h=h},background=white}}
                widget._fs_comparison_mastery=level
                function widget:paintTo(bb,x,y)
                    local g=math.max(1,math.floor(w*.035))
                    local cell=math.floor((w-(REQUIRED-1)*g)/REQUIRED)
                    local start=math.floor((w-REQUIRED*cell-(REQUIRED-1)*g)/2)
                    for j=1,REQUIRED do
                        rounded(bb,x+start+(j-1)*(cell+g),y,cell,h,Blitbuffer.Color8(j<=level and 51 or 221))
                    end
                end
                return widget
            end
            local rows={}
            for i,entry in ipairs(entries) do
                local record=entry.record
                local count=tonumber(record.total) or 0
                local accuracy=math.max(0,math.min(1,(tonumber(record.correct) or 0)/math.max(1,count)))
                local streak=tonumber(record.success_streak) or 0
                local level=math.max(0,math.min(REQUIRED,tonumber(record.spaced_progress) or 0))
                local pct=count>0 and (tostring(math.floor(accuracy*100+.5)).."%") or "N/A"
                -- Vertical anchors measured from the approved reference's
                -- tile: accuracy ~15%, bar 26%, reviews ~40%, separator
                -- 49%, streak ~58%, mastery ~74%, five blocks 84–92%.
                -- Separate the text ink budget from the row's vertical span.
                local metrics=VerticalGroup:new{align="center"}
                local cursor=0
                local function place(role,top,child)
                    local y=height(top,ih)
                    local z=child:getSize()
                    if y<cursor or y+z.h>ih then comparison_fits=false end
                    if y>cursor then metrics[#metrics+1]=vgap(y-cursor) end
                    child._fs_comparison_role=role
                    metrics[#metrics+1]=child
                    cursor=math.max(y,cursor)+z.h
                end
                local text_h=height(.155,ih)
                place("percent",.06,sized(pct,pct_size,true,iw,height(.19,ih),pct_cap))
                place("bar",.26,bar(iw,height(.055,ih),accuracy))
                place("reviews",.319,sized("Reviews · "..count,metric_size,false,iw,text_h,metric_cap))
                place("divider",.485,LineWidget:new{dimen=Geom:new{w=iw,h=stroke},background=gray})
                place("streak",.501,sized("Streak · "..streak,metric_size,false,iw,text_h,metric_cap))
                place("mastery",.662,sized("Mastery "..level.."/"..REQUIRED,metric_size,false,iw,text_h,metric_cap))
                -- Keep blocks close to the reference aspect even with two
                -- wide columns; the accuracy bar still spans the tile.
                local blocks_w=math.min(iw,height(.73,ih))
                place("blocks",.835,mastery(blocks_w,height(.085,ih),level))
                if cursor<ih then metrics[#metrics+1]=vgap(ih-cursor) end
                local panel=frame(center(metrics,cw-2*stroke,ih),white,stroke,radius,0)
                local col=VerticalGroup:new{align="center",sized(entry.label,name_size,false,cw,names_h,name_cap),vgap(space),panel}
                col._fs_comparison_mode=entry.key
                if #cols>0 then cols[#cols+1]=hgap(column_gap) end
                cols[#cols+1]=col
                if i%columns==0 then
                    rows[#rows+1]=center(cols,width)
                    cols=HorizontalGroup:new{align="center"}
                end
            end
            local body=VerticalGroup:new{align="center",header,vgap(space),rows[1]}
            if n==4 then
                body[#body+1]=vgap(math.max(2,math.floor(H*.025)))
                body[#body+1]=rows[2]
                body._fs_comparison_grid=true
                -- Match the first row's full height, including its names.
                body._fs_comparison_row_height=rows[1]:getSize().h
                body._fs_comparison_reference_height=H
                if body:getSize().h>grid_limit then comparison_fits=false end
            end
            if not comparison_fits then
                if body.free then body:free() end
                return nil
            end
            body._fs_review_comparison=true
            return body
        end
        if compact_rect and compact then
            -- Very constrained displays retain all metrics in the same rectangle, without
            -- reintroducing the removed headword or accuracy action.
            local symbols={}
            for _,got in ipairs(r.recent or {}) do symbols[#symbols+1]=got and "✓" or "×" end
            local lines={
                string.format("%s Accuracy · %d correct · %d wrong · %d reviews",percent,correct,wrong,total),
                string.format("Streak %d · Mastery %d/%d",tonumber(r.success_streak) or 0,
                    math.min(REQUIRED,tonumber(r.spaced_progress) or 0),REQUIRED),
                "Last review · "..date,
                #symbols>0 and table.concat(symbols,"  ") or "No recent answers"}
            local body=VerticalGroup:new{align="center",modelBar(),vgap(1)}
            for i,line in ipairs(lines) do
                local item=glyph(line,font_size,i==1,width,height_limit)
                body[#body+1]=center(item,width)
            end
            return body
        end
        local function metric(label,value,w)
            local inside=w-2*(border+pad)
            local number=glyph(value,big,true,inside,value_h)
            local space=vy(.008)
            return VerticalGroup:new{align="center",number,vgap(space),detailGlyph(label,inside,label_h)}
        end
        local tile_gap=px(.012)
        local half=compact_rect and math.floor(width*.32) or math.floor((width-tile_gap)/2)
        local second=compact_rect and half or width-tile_gap-half
        local first_metric,second_metric=metric("Streak",tonumber(r.success_streak) or 0,half),
            metric("Mastery",string.format("%d/%d",math.min(REQUIRED,tonumber(r.spaced_progress) or 0),REQUIRED),second)
        local mh=math.max(tile_h-2*(border+pad),first_metric:getSize().h,second_metric:getSize().h)
        local tile1=frame(center(first_metric,half-2*(border+pad),mh),white,border,radius,pad)
        local tile2=frame(center(second_metric,second-2*(border+pad),mh),white,border,radius,pad)
        local tiles
        if compact_rect then
            tiles=VerticalGroup:new{align="center",tile1,vgap(gap),tile2}
        else
            tiles=HorizontalGroup:new{align="center",tile1,hgap(tile_gap),tile2}
        end
        -- The circular gauge is drawn with cached horizontal pixel runs. No
        -- temporary image files, FFI allocations or per-repaint trigonometry.
        -- The light track remains visible at 0%; 100% is a complete ring.
        local ring_size=math.max(20,math.min(px(compact_rect and .315 or .306),vy(compact_rect and .35 or .306)))
        local thickness=math.max(2,math.floor(ring_size*.085+.5))
        -- TextWidget:getSize() includes the font's full line box, which can
        -- be much taller than the actual glyphs. Measuring that box and
        -- shrinking only Accuracy can produce an unreadably small caption.
        -- Measure the glyph blits used by native TextWidget (both shaping
        -- paths); no real framebuffer writes or temporary bitmap allocation.
        local inner_radius=ring_size/2-.7-thickness
        local safe_radius=inner_radius-math.max(3,math.ceil(ring_size*.04))
        local c=ring_size/2
        -- Reference: the visible inter-line gap is about 13% of the ring diameter.
        local ink_gap=math.max(2,math.floor(ring_size*.13+.5))
        local function horizontalBounds(m)
            local x=math.floor(c-(m.left+m.right)/2+.5)
            local dx=math.max(math.abs(x+m.left-c),math.abs(x+m.right-c))+1
            if dx>=safe_radius then return end
            return x,math.sqrt(safe_radius*safe_radius-dx*dx)-1
        end
        local function placement(value,label)
            local vx,vr=horizontalBounds(value)
            local lx,lr=horizontalBounds(label)
            if not vx or not lx then return end
            local vh=value.bottom-value.top
            local lh=label.bottom-label.top
            local offset=vh+ink_gap
            -- Choose a common top position for two separated ink
            -- rectangles. Move the pair as needed to exploit the wider
            -- central chord, while keeping both lines horizontally centered.
            local low=math.ceil(math.max(c-vr,c-lr-offset))
            local high=math.floor(math.min(c+vr-vh,c+lr-offset-lh))
            if low>high then return end
            local y=math.max(low,math.min(high,math.floor(c+ring_size*.035-(offset+lh)/2+.5)))
            return {{x=vx,y=y-value.top},{x=lx,y=y+offset-label.top}}
        end
        local ring_labels,ring_offsets
        local values,labels={},{}
        local function candidate(cache,text,size,bold)
            if not cache[size] then cache[size]=measureInk(text,size,bold,ring_size) end
            return cache[size]
        end
        -- Keep the percentage visually dominant. Maximize the caption first
        -- within that hierarchy, allowing a modest percentage reduction.
        -- Only on constrained displays relax the preferred percentage floor.
        for _,floor in ipairs{math.max(5,math.floor(big*.80)),5} do
            -- The compact caption can grow independently, but never at the
            -- expense of the circular ink margin or percentage hierarchy.
            local caption_max=compact_rect and math.min(detail_label_size,math.floor(big*.90)) or font_size
            for label_size=math.max(5,caption_max),5,-1 do
                local label=candidate(labels,"Accuracy",label_size,false)
                for value_size=big,math.max(floor,label_size+1),-1 do
                    local value=candidate(values,percent,value_size,true)
                    local offsets=placement(value,label)
                    if offsets then
                        ring_labels=VerticalGroup:new{align="center",value.widget,label.widget}
                        ring_offsets=offsets
                        break
                    end
                end
                if ring_labels then break end
            end
            if ring_labels then break end
        end
        for _,cache in ipairs{values,labels} do
            for _,m in pairs(cache) do
                if not ring_labels or (m.widget~=ring_labels[1] and m.widget~=ring_labels[2]) then
                    if m.widget.free then m.widget:free() end
                end
            end
        end
        -- An exceptionally constrained font/display must not show a clipped
        -- gauge. Let the existing layout retry, then use the complete text
        -- detail fallback if no safe rendering is possible.
        if not ring_labels then
            if tiles.free then tiles:free() end
            return nil
        end
        local ring=center(ring_labels,ring_size,ring_size)
        ring._fs_accuracy_fraction=fraction
        local runs
        function ring:paintTo(bb,x,y)
            x,y=math.floor(x),math.floor(y)
            if not runs then
                runs={}
                local center_at=ring_size/2
                local outer_r=center_at-.7
                local inner_r=outer_r-thickness
                local mid=(outer_r+inner_r)/2
                local cap=thickness/2
                local turn=2*math.pi
                local finish=fraction*turn
                local ex,ey=mid*math.sin(finish),-mid*math.cos(finish)
                local atan2=math.atan2 or function(a,b) return math.atan(a,b) end
                -- The old renderer antialiases only the inner/outer radii;
                -- the rounded dark caps still switch abruptly to the track.
                -- For compact cards sample both colors together at geometric
                -- boundaries, quantized to the 16 e-ink grayscale levels.
                local sin_end,cos_end=math.sin(finish),math.cos(finish)
                local outer2,inner2,cap2=outer_r^2,inner_r^2,cap^2
                local function activeAt(dx,dy)
                    if fraction>=1 then return true end
                    if fraction<=0 then return false end
                    local after_start=dx>=0
                    local before_end=-cos_end*dx-sin_end*dy>=0
                    local sector=(fraction<=.5 and after_start and before_end)
                        or (fraction>.5 and (after_start or before_end))
                    return sector or dx*dx+(dy+mid)^2<=cap2
                        or (dx-ex)^2+(dy-ey)^2<=cap2
                end
                local function smoothPixel(dx,dy,distance)
                    -- A unit pixel fits in a radius sqrt(1/2) about its
                    -- center. Skip fully interior/exterior pixels, sample
                    -- only near radial, sector or cap boundaries.
                    local margin=.708
                    if distance>outer_r+margin or distance<inner_r-margin then return end
                    local edge=math.abs(distance-outer_r)<margin or math.abs(distance-inner_r)<margin
                    if fraction>0 and fraction<1 then
                        edge=edge or math.abs(dx)<margin or math.abs(-cos_end*dx-sin_end*dy)<margin
                            or math.abs(math.sqrt(dx*dx+(dy+mid)^2)-cap)<margin
                            or math.abs(math.sqrt((dx-ex)^2+(dy-ey)^2)-cap)<margin
                    end
                    local ink
                    if not edge then
                        ink=activeAt(dx,dy) and 51 or 221
                    else
                        local sum=0
                        for sy=0,7 do
                            local py=dy+(sy+.5)/8-.5
                            for sx=0,7 do
                                local px=dx+(sx+.5)/8-.5
                                local d2=px*px+py*py
                                if d2>outer2 or d2<inner2 then sum=sum+255
                                else sum=sum+(activeAt(px,py) and 51 or 221) end
                            end
                        end
                        ink=sum/64
                    end
                    return math.floor(ink/17+.5)*17
                end
                local colors={}
                local function color(level)
                    if not colors[level] then colors[level]=Blitbuffer.Color8(level) end
                    return colors[level]
                end
                for yy=0,ring_size-1 do
                    local prev,start=nil,0
                    for xx=0,ring_size do
                        local level
                        if xx<ring_size then
                            local dx,dy=xx+.5-center_at,yy+.5-center_at
                            local distance=math.sqrt(dx*dx+dy*dy)
                            if compact_rect then
                                level=smoothPixel(dx,dy,distance)
                                if level==255 then level=nil end
                            else
                                local coverage=math.min(1,outer_r-distance+.5,distance-inner_r+.5)
                                if coverage>0 then
                                    local a=atan2(dx,-dy); if a<0 then a=a+turn end
                                    local active=fraction>=1 or (fraction>0 and (a<=finish
                                        or dx*dx+(dy+mid)^2<=cap*cap
                                        or (dx-ex)^2+(dy-ey)^2<=cap*cap))
                                    local ink=active and 51 or 221
                                    level=math.max(0,math.min(255,math.floor((255-(255-ink)*coverage)/17+.5)*17))
                                    if level==255 then level=nil end
                                end
                            end
                        end
                        if level~=prev then
                            if prev then runs[#runs+1]={start,yy,xx-start,color(prev)} end
                            prev,start=level,xx
                        end
                    end
                end
            end
            for _,span in ipairs(runs) do bb:paintRect(x+span[1],y+span[2],span[3],1,span[4]) end
            for i,m in ipairs(ring_offsets) do
                ring_labels[i]:paintTo(bb,x+m.x,y+m.y)
            end
        end
        local summary_rim=compact_rect and 0 or px(.055)
        local summary_gap=px(compact_rect and .027 or .075)
        local counts_width=width-2*summary_rim-ring_size-summary_gap
        if compact_rect then counts_width=counts_width-half-summary_gap end
        local counts=VerticalGroup:new{align="center"}
        local divider=math.max(1,Size.line.thin)
        for _,pair in ipairs{{"Correct",correct},{"Wrong",wrong},{compact_rect and "Reviews" or "Total reviews",total}} do
            local value=glyph(pair[2],big,true,math.floor(counts_width*.36),value_h)
            local available=math.max(1,counts_width-value:getSize().w-pad)
            local row_h=vy(compact_rect and .114 or .092)-divider
            local text=detailGlyph(pair[1],available,compact_rect and math.min(row_h,label_h) or label_h)
            local row=HorizontalGroup:new{align="center",text,
                hgap(math.max(0,counts_width-text:getSize().w-value:getSize().w)),value}
            counts[#counts+1]=center(row,counts_width,math.max(row_h,row:getSize().h))
            counts[#counts+1]=LineWidget:new{dimen=Geom:new{w=counts_width,h=divider},background=gray}
        end
        local summary
        if compact_rect then
            summary=HorizontalGroup:new{align="center",hgap(summary_rim),ring,hgap(summary_gap),counts,hgap(summary_gap),tiles,hgap(summary_rim)}
        else
            summary=HorizontalGroup:new{align="center",hgap(summary_rim),ring,hgap(summary_gap),counts,hgap(summary_rim)}
        end
        local recent=r.recent or {}
        if compact_rect then
            -- The reference has a single last-review/history row. Reserve
            -- room for all ten recorded results, not just the six in the image.
            local history_w=math.floor(width*.40)
            local date_w=width-history_w-gap
            local history=HorizontalGroup:new{align="center"}
            local chip_gap=math.max(1,math.min(px(.012),math.floor(history_w/(math.max(1,#recent)*6))))
            local chip_size=math.floor(math.min(vy(.067),(history_w-math.max(0,#recent-1)*chip_gap)/math.max(1,#recent)))
            if #recent>0 and chip_size<=2*border+2 then
                if summary.free then summary:free() end
                return nil
            end
            for i,got in ipairs(recent) do
                if i>1 then history[#history+1]=hgap(chip_gap) end
                local symbol=glyph(got and "✓" or "×",math.max(5,math.floor(font_size*(got and .68 or .92))),false,
                    chip_size-2*border,chip_size-2*border)
                local z=symbol:getSize()
                if z.w>chip_size-2*border or z.h>chip_size-2*border then
                    if symbol.free then symbol:free() end
                    if history.free then history:free() end
                    if summary.free then summary:free() end
                    return nil
                end
                history[#history+1]=frame(center(symbol,chip_size-2*border,chip_size-2*border),
                    got and gray or white,border,math.floor(chip_size/2),0)
            end
            local recent_text=#recent>0 and history or glyph("No recent answers",font_size,false,history_w,label_h)
            -- Reclaim only the unused leading half of the history area. The
            -- chips retain their original center, even with one or two answers.
            local reclaim=math.max(0,math.floor((history_w-recent_text:getSize().w)/2))
            date_w=date_w+reclaim
            local date_text=detailGlyph("Last review · "..date,date_w,label_h)
            local row=HorizontalGroup:new{align="center",date_text,
                hgap(math.max(gap,date_w-date_text:getSize().w+gap)),
                center(recent_text,history_w-2*reclaim)}
            if reclaim>0 then row[#row+1]=hgap(reclaim) end
            local body=VerticalGroup:new{align="center",
                modelBar(),vgap(),summary,vgap(),row}
            return body
        end
        local recent_rows=VerticalGroup:new{align="center"}
        local per_row=math.min(10,#recent)
        local chip_gap=px(.027)
        local chip_size=math.floor(math.min(vy(.073),(width-math.max(0,per_row-1)*chip_gap)/math.max(1,per_row)))
        chip_size=math.max(2*border+1,chip_size)
        for first=1,#recent,10 do
            local history=HorizontalGroup:new{align="center"}
            for i=first,math.min(first+9,#recent) do
                local got=recent[i]
                if i>first then history[#history+1]=hgap(chip_gap) end
                local symbol=glyph(got and "✓" or "×",math.max(9,math.floor(font_size*(got and .68 or .92))),false,
                    chip_size-2*border,chip_size-2*border)
                history[#history+1]=frame(center(symbol,chip_size-2*border,chip_size-2*border),
                    got and gray or white,border,math.floor(chip_size/2),0)
            end
            if #recent_rows>0 then recent_rows[#recent_rows+1]=vgap() end
            recent_rows[#recent_rows+1]=center(history,width)
        end
        local recent_widget=#recent>0 and recent_rows or center(glyph("No recent answers",font_size,false,width),width)
        local body=VerticalGroup:new{align="center",
            vgap(vy(.016)),center(glyph(card.word,big,true,width,vy(.09)),width),vgap(vy(.025)),
            labelBar(string.upper(categories[card.category] or "Learning")),vgap(vy(.036)),
            summary,vgap(vy(.033)),labelBar("LEARNING PROGRESS"),vgap(vy(.016)),tiles,vgap(vy(.023)),
            center(glyph("Last review · "..date,font_size,false,width,label_h),width),vgap(),recent_widget,vgap(vy(.026)),
            actionButton(by_id.fs_accuracy,width,true),vgap(vy(.024)),
            HorizontalGroup:new{align="center",actionButton(by_id.fs_reset,half,false),hgap(tile_gap),actionButton(by_id.fs_delete,second,false)},
        }
        if by_id.fs_select then body[#body+1]=vgap();body[#body+1]=actionButton(by_id.fs_select,width,false) end
        body[#body+1]=vgap(vy(.022))
        return center(body,outer)
    end
    local function configure(dialog)
        dialog._fs_word=card.word
        dialog._fs_explicit_owner=owner
        dialog.modal=true
        dialog.dismissable=true
        style.closeDialogWithoutFlash(dialog)
        -- The shared native outside handler normally closes the retained
        -- chain. These details must dismiss only themselves.
        local original_tap=dialog.onTapClose
        local policy=require("flipside_popup_dismiss")
        function dialog:onTapClose(arg,ges,...)
            if ges and policy.outside(ges.pos,self.movable and self.movable.dimen) then
                if policy.isTop(UIManager,self) then UIManager:close(self) end
                return true
            end
            if original_tap then return original_tap(self,arg,ges,...) end
        end
        return dialog
    end
    local function fallback()
        if compact_rect then return nil end -- never overflow the standard compact envelope
        return minimalDialog(card.word,detailText(card),actions,false,owner,configure)
    end
    if compact_rect then
        -- The headword is tappable only after its parent is painted. Without
        -- measured bounds we cannot erase/restore that parent region safely.
        local parent_rect=owner.movable and owner.movable.dimen
        if not parent_rect or type(parent_rect.x)~="number" or type(parent_rect.y)~="number"
                or type(parent_rect.w)~="number" or type(parent_rect.h)~="number"
                or parent_rect.w<=0 or parent_rect.h<=0
                or parent_rect.x+parent_rect.w<=0 or parent_rect.y+parent_rect.h<=0
                or parent_rect.x>=screen.w or parent_rect.y>=screen.h then return nil end
        -- Fit against the standard screen-relative statistics envelope.
        -- Construct the final shell before showing or measuring native layout.
        local nominal=math.floor((typography.SIZE or 17)*1.45+.5)
        if width<90 or height_limit<50 then return nil end
        local function fits(body)
            if not body then return false end
            local limit=height_limit
            if body._fs_comparison_grid then
                limit=(compact_rect.grid_max_h or compact_rect.h)-(compact_rect.footer_h or 0)-2*Size.border.window-2*rim
            end
            return body:getSize().w<=width and body:getSize().h<=limit
        end
        local function fitModel(selected)
            for _,fallback in ipairs{false,true} do
                for size=nominal,5,-1 do
                    local body=build(size,fallback,selected)
                    if fits(body) then return body,fallback end
                    if body and body.free then body:free() end
                end
            end
        end
        for _,text_fallback in ipairs{false,true} do
        for size=nominal,5,-1 do
            local body=build(size,text_fallback)
            if fits(body) then
                local b=Size.border.window
                local shell=Frame:new{radius=math.max(1,math.floor(compact_rect.w*12/614+.5)),margin=0,padding=0,
                    bordersize=b,color=Blitbuffer.COLOR_BLACK,background=white,
                    Center:new{dimen=Geom:new{w=compact_rect.w-2*b,h=compact_rect.h-2*b},body}}
                local candidate=ButtonDialog:new{width=compact_rect.w,buttons={},_added_widgets={body},
                    use_info_style=true,info_padding=0,info_margin=0,dismissable=true}
                local movable=candidate.movable
                if movable and movable.setMovedOffset then
                    movable[1]=shell
                    local measured=shell:getSize()
                    if measured.w==compact_rect.w and measured.h==compact_rect.h then
                        -- Native MovableContainer caches dimen on first paint;
                        -- explicitly seed the final geometry before showing.
                        movable.dimen=Geom:new{x=compact_rect.x,y=compact_rect.y,w=measured.w,h=measured.h}
                        movable.unmovable=true;movable.is_movable_with_keys=false;movable.ges_events={}
                        if movable.key_events then
                            movable.key_events.MovePositionTop=nil;movable.key_events.MovePositionBottom=nil
                        end
                        movable:setMovedOffset(Geom:new{x=compact_rect.x-math.floor((screen.w-measured.w)/2),
                            y=compact_rect.y-math.floor((screen.h-measured.h)/2)})
                        configure(candidate)
                        candidate._fs_compact_word=true
                        candidate._fs_review_primary_meaning=true -- keep existing review footer visible
                        candidate._fs_priority_child=true
                        candidate._fs_compact_rect=compact_rect
                        candidate._fs_compact_text_fallback=text_fallback
                        require("flipside_ai_smooth_frame").attach(shell,nil,nil,nil,true)
                        local selected_index=1
                        local active_rect=compact_rect
                        local tap_policy=require("flipside_popup_dismiss")
                        -- Omit a comparison that cannot fit this device from the
                        -- pager itself, so its dots represent reachable pages.
                        local pages={}
                        for _,page in ipairs(model_pages or {card}) do
                            if page.comparison then
                                local probe=fitModel(page)
                                if probe then
                                    pages[#pages+1]=page
                                    if probe.free then probe:free() end
                                end
                            else
                                pages[#pages+1]=page
                            end
                        end
                        -- A real footer row, outside the original body envelope.
                        -- Match the AI meaning-card pager: 12pt, two spaces,
                        -- filled/hollow native font glyphs (not gray tiny dots).
                        local footer_h=compact_rect.footer_h or 0
                        local function pageCenter(content,target)
                            local inner_w=target.w-2*b
                            local body_center=Center:new{dimen=Geom:new{w=inner_w,h=target.h-2*b-footer_h},content}
                            local marks={}
                            for i=1,#pages do marks[i]=i==selected_index and "●" or "○" end
                            local dots
                            for n=12,5,-1 do
                                local text=Text:new{text=table.concat(marks,"  "),face=style.face(n),bold=false,padding=0,fgcolor=Blitbuffer.COLOR_BLACK}
                                local z=text:getSize()
                                if z.w<=inner_w and z.h<=footer_h-2 then
                                    dots=text;dots._fs_word_dot_font=n;break
                                end
                                if text.free then text:free() end
                            end
                            local footer=Center:new{dimen=Geom:new{w=inner_w,h=footer_h},
                                dots or VerticalSpan:new{width=0}}
                            local host=VerticalGroup:new{align="center",body_center,footer}
                            host._fs_word_pager_count=#pages
                            host._fs_word_pager_index=selected_index
                            return host
                        end
                        shell[1]=pageCenter(body,compact_rect)
                        local function modelHit(content)
                            local z=content:getSize()
                            local header=content[1]
                            local hz=header:getSize()
                            -- The header is the first row of the centered body;
                            -- only its model column, not the status, is active.
                            return Geom:new{x=active_rect.x+math.floor((active_rect.w-hz.w)/2),
                                y=active_rect.y+math.floor((active_rect.h-footer_h-z.h)/2),
                                w=header._fs_model_width,h=hz.h}
                        end
                        candidate._fs_model_hit=modelHit(body)
                        local function advance(self,delta)
                            if #pages<2 or not UIManager:isWidgetShown(self) or not tap_policy.isTop(UIManager,self) then return end
                            safeUI("compact word model",function()
                                local next_index=(selected_index-1+delta)%#pages+1
                                local replacement,fallback
                                -- Both directions use the same wrap rule. If a
                                -- page unexpectedly cannot fit, continue in the
                                -- requested direction instead of jumping to 1.
                                while next_index~=selected_index do
                                    replacement,fallback=fitModel(pages[next_index])
                                    if replacement then break end
                                    next_index=(next_index-1+delta)%#pages+1
                                end
                                if not replacement then return end
                                -- Resize only the four-mode comparison. The
                                -- same modal and ownership chain remain alive.
                                local previous_rect=active_rect
                                local target=compact_rect
                                if replacement._fs_comparison_grid then
                                    local h=replacement:getSize().h+2*b+2*rim+footer_h
                                    target={x=compact_rect.x,y=math.floor((compact_rect.center_y or screen.h/2)-h/2),w=compact_rect.w,h=h}
                                end
                                local old_center=shell[1]
                                selected_index=next_index
                                shell[1]=pageCenter(replacement,target)
                                active_rect=target
                                self._fs_compact_rect=target
                                -- The movable container caches the measured rectangle.
                                -- Refresh both its size and center-relative offset before paint.
                                movable.dimen=Geom:new{x=target.x,y=target.y,w=target.w,h=target.h}
                                movable:setMovedOffset(Geom:new{x=target.x-math.floor((screen.w-target.w)/2),
                                    y=target.y-math.floor((screen.h-target.h)/2)})
                                self._added_widgets[1]=replacement
                                self._fs_compact_text_fallback=fallback
                                self._fs_model_hit=modelHit(replacement)
                                if old_center.free then old_center:free() end
                                local smooth=require("flipside_ai_smooth_frame")
                                if smooth.attachPopupTree then smooth.attachPopupTree(self) end
                                -- Refresh the union so no enlarged-panel ghost remains on e-ink.
                                local x=math.min(previous_rect.x,target.x)
                                local y=math.min(previous_rect.y,target.y)
                                local right=math.max(previous_rect.x+previous_rect.w,target.x+target.w)
                                local bottom=math.max(previous_rect.y+previous_rect.h,target.y+target.h)
                                UIManager:setDirty("all","ui",Geom:new{x=x,y=y,w=right-x,h=bottom-y})
                            end)
                        end
                        function candidate:onClose()
                            -- Back dismisses only this live topmost modal, never
                            -- the retained meaning or an unrelated window above it.
                            if UIManager:isWidgetShown(self) and tap_policy.isTop(UIManager,self) then
                                UIManager:close(self)
                            end
                            return true
                        end
                        function candidate:onTapClose(_,ges)
                            if not UIManager:isWidgetShown(self) or not tap_policy.isTop(UIManager,self) then return true end
                            local pos=ges and ges.pos
                            if tap_policy.outside(pos,active_rect) then
                                UIManager:close(self)
                            elseif pos and type(pos.x)=="number" and type(pos.y)=="number"
                                and not tap_policy.outside(pos,self._fs_model_hit) then
                                advance(self,1)
                            end
                            return true
                        end
                        candidate.ges_events=candidate.ges_events or {}
                        candidate.ges_events.SwipeWordStatistics={require("ui/gesturerange"):new{
                            -- GestureRange:match calls range:contains(gs.pos).
                            -- active_rect is a plain layout table; use the
                            -- native Geom updated on every page transition.
                            ges="swipe",range=function() return movable.dimen end,
                        }}
                        function candidate:onSwipeWordStatistics(_,ges)
                            if not UIManager:isWidgetShown(self) or not tap_policy.isTop(UIManager,self) then return true end
                            local pos=ges and (ges.start_pos or ges.pos)
                            if not pos or type(pos.x)~="number" or type(pos.y)~="number"
                                or tap_policy.outside(pos,active_rect) then return true end
                            if ges.direction=="west" then advance(self,1)
                            elseif ges.direction=="east" then advance(self,-1) end
                            return true
                        end
                        -- Track descendants of this exact retained parent, so a
                        -- programmatic close cannot leave an orphaned overlay.
                        -- The meaning card remains a live modal owner, but
                        -- must not peek out behind a differently sized stats
                        -- panel. Suppress only this instance's paint while
                        -- the child is open; no opaque mask or global hook.
                        local previous_priority=owner._fs_priority_child
                        local inherited_paint=rawget(owner,"paintTo")
                        local previous_paint=owner.paintTo
                        local restored=false
                        -- Snapshot the original parent bounds. Every transition
                        -- uses an explicit clipped region; never fall back to a
                        -- screen-wide request when geometry is unavailable.
                        local dirty=Geom:new{x=math.max(0,math.min(parent_rect.x,compact_rect.x)),
                            y=math.max(0,math.min(parent_rect.y,compact_rect.y)),
                            w=0,h=0}
                        dirty.w=math.min(screen.w,math.max(parent_rect.x+parent_rect.w,compact_rect.x+compact_rect.w))-dirty.x
                        dirty.h=math.min(screen.h,math.max(parent_rect.y+parent_rect.h,compact_rect.y+compact_rect.h))-dirty.y
                        local function redraw()
                            local x=math.min(dirty.x,active_rect.x)
                            local y=math.min(dirty.y,active_rect.y)
                            local right=math.max(dirty.x+dirty.w,active_rect.x+active_rect.w)
                            local bottom=math.max(dirty.y+dirty.h,active_rect.y+active_rect.h)
                            UIManager:setDirty("all","ui",Geom:new{x=x,y=y,w=right-x,h=bottom-y})
                        end
                        local hidden_paint=function() end
                        local function restore()
                            if restored then return end
                            restored=true
                            if owner.paintTo==hidden_paint then owner.paintTo=inherited_paint end
                            redraw()
                        end
                        -- configure() installed a repaint-only native close
                        -- replacement. restore already includes the child and
                        -- parent; do not enqueue a second close repaint.
                        function candidate:onCloseWidget()
                            restore()
                        end
                        if type(previous_paint)=="function" then owner.paintTo=hidden_paint end
                        owner._fs_priority_child=true
                        local ok,err=pcall(showAuditWidget,candidate)
                        owner._fs_priority_child=previous_priority
                        if not ok then restore();error(err,0) end
                        if not UIManager:isWidgetShown(candidate) then restore();return nil end
                        redraw()
                        return candidate
                    end
                end
                if candidate.free then candidate:free() end
            elseif body and body.free then body:free() end
        end
        end
        return nil
    end
    if width<100 or height_limit<100 then
        return fallback()
    end
    -- Larger text without changing the shared interface setting. Measure every
    -- glyph against the approved geometry and reduce only on constrained screens.
    local nominal=math.floor((typography.SIZE or 17)*1.20+.5)
    local dialog
    for size=nominal,9,-1 do
        local body=build(size,size<nominal)
        if body and body:getSize().h<=height_limit and body:getSize().w<=outer then
            local candidate=ButtonDialog:new{width=popup_width,buttons={},_added_widgets={body},
                use_info_style=true,info_padding=0,info_margin=0,dismissable=true}
            local measured=candidate.movable and candidate.movable[1] and candidate.movable[1]:getSize()
            if not measured or (measured.h<=screen.h and measured.w<=screen.w) then
                dialog=candidate;break
            end
            if candidate.free then candidate:free() end
        elseif body and body.free then body:free() end
    end
    -- Keep all actions accessible on an exceptionally small display rather
    -- than creating a clipped or undismissable dialog.
    if not dialog then
        warn("Word dashboard cannot fit this display")
        return fallback()
    end
    configure(dialog)
    showAuditWidget(dialog)
    return dialog
end

local function readAllCards(DB)
    local conn = SQ3.open(DB.path)
    local ok, rows = pcall(sqlRows, conn, "SELECT word FROM vocabulary ORDER BY word COLLATE NOCASE;")
    pcall(conn.close, conn)
    if not ok then error(rows) end
    local cards = {}
    for _index, word in ipairs(rows.word or {}) do
        local r = state[word] or newRecord()
        cards[#cards + 1] = {word = word, record = r, category = classify(r)}
    end
    -- Do not delete invisible/missing history: cloud sync may restore it later.
    return cards
end


-- Daily and all-time accuracy use committed, visible dated events. Old v1
-- aggregates have no event-level mode/dates and are counted only as unknown
-- in the all-time denominator. Never infer their mode from today's card setting.
local REVIEW_MODE_LABELS = {
    all = "All models", meaning = "Meaning Recall only",
    contextual = "Contextual Retrieval only", sentence = "Sentence Card",
    unknown = "Unidentified model",
}
local REVIEW_MODE_ORDER = {"all", "meaning", "contextual", "sentence"}
-- The previous implementation made one "seen words" dictionary for every
-- model and period. A 30-bit per-word presence mask (exact in Lua numbers)
-- gives exactly the same unique/first-try results with far less memory
-- on small e-ink devices. No review data is removed or approximated.
local function blankAccuracy()
    return {total = 0, correct = 0, wrong = 0, unique = 0,
        first_total = 0, first_correct = 0}
end
local function newAccuracyGroup()
    return {
        today = blankAccuracy(), week = blankAccuracy(),
        month = blankAccuracy(), quarter = blankAccuracy(), year = blankAccuracy(),
        overall = blankAccuracy(),
        unknown = 0, undated_legacy = 0,
    }
end
local ACCURACY_ALL_MODES = {"all", "meaning", "contextual", "sentence", "unknown"}
local ACCURACY_FLAGS = {
    all = {overall = 1, today = 2, week = 4, month = 8, quarter = 1048576, year = 2097152},
    meaning = {overall = 16, today = 32, week = 64, month = 128, quarter = 4194304, year = 8388608},
    contextual = {overall = 256, today = 512, week = 1024, month = 2048, quarter = 16777216, year = 33554432},
    unknown = {overall = 4096, today = 8192, week = 16384, month = 32768, quarter = 67108864, year = 134217728},
    sentence = {overall = 65536, today = 131072, week = 262144, month = 524288, quarter = 268435456, year = 536870912},
}
local function unseenFlag(mask, flag)
    return math.floor(mask / flag) % 2 == 0
end
local function addAccuracyEvent(bucket, mask, flag, got, first)
    bucket.total = bucket.total + 1
    if got then bucket.correct = bucket.correct + 1
    else bucket.wrong = bucket.wrong + 1 end
    if unseenFlag(mask, flag) then
        mask = mask + flag
        bucket.unique = bucket.unique + 1
        if first then
            bucket.first_total = bucket.first_total + 1
            if got then bucket.first_correct = bucket.first_correct + 1 end
        end
    end
    return mask
end

-- Calculate every filter in ONE chronological pass. Identical totals, correct,
-- wrong, unique words and first-today results for each of the 4 models.
local function calculateAllAccuracy(events, word_filter)
    local stats = {}
    for _, mode in ipairs(ACCURACY_ALL_MODES) do stats[mode] = newAccuracyGroup() end
    local next_day = startDay(-1)
    local today = startDay(0)
    local week = startDay(6)
    local month = startDay(29)
    local quarter = startDay(89)
    local year = startDay(364)
    local seen_mask = {}
    local function add(mode, ev, got, at)
        local group = stats[mode]
        local flags = ACCURACY_FLAGS[mode]
        local mask = seen_mask[ev.word] or 0
        mask = addAccuracyEvent(group.overall, mask, flags.overall, got, false)
        if at >= today and at < next_day then
            mask = addAccuracyEvent(group.today, mask, flags.today, got, true)
        end
        if at >= week and at < next_day then
            mask = addAccuracyEvent(group.week, mask, flags.week, got, false)
        end
        if at >= month and at < next_day then
            mask = addAccuracyEvent(group.month, mask, flags.month, got, false)
        end
        -- Undated legacy records belong only to overall, never a dated window.
        if at > 0 and at >= quarter and at < next_day then
            mask = addAccuracyEvent(group.quarter, mask, flags.quarter, got, false)
        end
        if at > 0 and at >= year and at < next_day then
            mask = addAccuracyEvent(group.year, mask, flags.year, got, false)
        end
        seen_mask[ev.word] = mask
    end
    -- Events are sorted once by timestamp, then key, by getAccuracySummary.
    for _, ev in ipairs(events or {}) do
        if syncIsVisible(ev) and (not word_filter or ev.word == word_filter) then
            local mode = normalizeReviewMode(ev.review_mode)
            -- Global accuracy and study time remain presentation-based.
            mode=mode:match("^adaptive_(.+)$") or mode
            local at = tonumber(ev.review_time) or 0
            local got = ev.got == 1
            add("all", ev, got, at)
            add(mode, ev, got, at)
            if mode == "unknown" then
                stats.all.unknown = stats.all.unknown + 1
                stats.unknown.unknown = stats.unknown.unknown + 1
            end
        end
    end
    for word, r in pairs(legacy) do
        if (not word_filter or word == word_filter)
            and not legacy_disabled and not archived[word] and not legacy_hidden[word]
            and type(r) == "table" then
            local total = math.max(0, math.floor(tonumber(r.total) or 0))
            local correct = math.max(0, math.min(total,
                math.floor(tonumber(r.correct) or 0)))
            if total > 0 then
                local mask = seen_mask[word] or 0
                for _, mode in ipairs({"all", "unknown"}) do
                    local group = stats[mode]
                    local overall = group.overall
                    overall.total = overall.total + total
                    overall.correct = overall.correct + correct
                    overall.wrong = overall.wrong + total - correct
                    local flag = ACCURACY_FLAGS[mode].overall
                    if unseenFlag(mask, flag) then
                        overall.unique = overall.unique + 1
                        mask = mask + flag
                    end
                    group.undated_legacy = group.undated_legacy + total
                end
                seen_mask[word] = mask
            end
        end
    end
    return stats
end

-- A small versioned snapshot, separate from BOTH the native Vocabulary Builder
-- database and the review-history databases. The original events stay the
-- sole source of truth. A failed cache write cannot affect reviews or sync.
local ACCURACY_CACHE_VERSION = "accuracy-v2.14.0-sentence-v3-validated-periods"
local ACCURACY_CACHE_PATH = DIR .. "/vocabulary_builder_learning_audit_accuracy_cache.lua"
local accuracy_settings = LuaSettings:open(ACCURACY_CACHE_PATH)
local accuracy_memory = {}
local accuracy_memory_order = {}
local ACCURACY_WORD_CACHE_LIMIT = 16
local LEGACY_PATH = DIR .. "/vocabulary_builder_learning_audit.lua"
local legacy_file_stat, legacy_file_hash

local function fileStat(path)
    local a = lfs.attributes(path)
    if not a then return "missing" end
    return tostring(a.size) .. ":" .. tostring(a.modification)
        .. ":" .. tostring(a.change)
end

local function legacyFileSignature()
    local current = fileStat(LEGACY_PATH)
    if legacy_file_stat == current and legacy_file_hash then return legacy_file_hash end
    local f = io.open(LEGACY_PATH, "rb")
    if not f then
        legacy_file_stat, legacy_file_hash = current, "missing"
        return legacy_file_hash
    end
    -- Streamed fingerprint: never place a potentially large legacy file in
    -- Kindle memory just to validate a small cached result.
    local a, b, size = 1, 0, 0
    while true do
        local chunk = f:read(65536)
        if not chunk then break end
        size = size + #chunk
        for i = 1, #chunk do
            a = (a + chunk:byte(i)) % 65521
            b = (b + a) % 65521
        end
    end
    f:close()
    legacy_file_stat = current
    legacy_file_hash = string.format("%08X:%d", b * 65536 + a, size)
    return legacy_file_hash
end

local function currentAccuracyToken()
    local local_revision, local_err = withDB(function(db)
        local rows = sqlRows(db, "SELECT revision FROM audit_accuracy_revision WHERE id=1;")
        return tonumber((rows.revision or {})[1])
    end)
    if schema_ready ~= true or not local_revision then
        return nil, local_err or "local revision tracking not available"
    end
    local remote_revision, remote_err = withSyncDB(function(db)
        local rows = sqlRows(db, "SELECT revision FROM synced_accuracy_revision WHERE id=1;")
        return tonumber((rows.revision or {})[1])
    end)
    if sync_schema_ready ~= true or not remote_revision then
        return nil, remote_err or "sync revision tracking not available"
    end
    -- Calendar boundaries, not elapsed 24-hour windows: midnight and timezone
    -- changes must invalidate the daily/weekly/monthly statistics.
    return table.concat({ACCURACY_CACHE_VERSION, tostring(local_revision),
        tostring(remote_revision), tostring(startDay(0)), tostring(startDay(-1)),
        tostring(startDay(6)), tostring(startDay(29)),
        tostring(startDay(89)), tostring(startDay(364)), legacyFileSignature(),
        fileStat(DB_PATH), fileStat(SYNC_DB_PATH)}, "|")
end

local function validAccuracySnapshot(snapshot)
    if type(snapshot) ~= "table" then return false end
    local function count(n)
        return type(n) == "number" and n >= 0 and n < math.huge and n == math.floor(n)
    end
    local periods = {"today", "week", "month", "quarter", "year", "overall"}
    local fields = {"total", "correct", "wrong", "unique", "first_total", "first_correct"}
    for _, mode in ipairs(ACCURACY_ALL_MODES) do
        local group = snapshot[mode]
        if type(group) ~= "table" or not count(group.unknown)
            or not count(group.undated_legacy) then return false end
        local previous
        for _, period in ipairs(periods) do
            local t = group[period]
            if type(t) ~= "table" then return false end
            for _, field in ipairs(fields) do
                if not count(t[field]) then return false end
            end
            if t.correct + t.wrong ~= t.total or t.unique > t.total
                or t.first_total > t.unique or t.first_correct > t.first_total
                or t.first_correct > t.correct then return false end
            if previous then
                for _, field in ipairs({"total", "correct", "wrong", "unique"}) do
                    if previous[field] > t[field] then return false end
                end
            end
            previous = t
        end
        if group.unknown + group.undated_legacy > group.overall.total then return false end
    end
    -- Overall counts partition by model; unique words do not (one word can
    -- occur in multiple models). Never sum unique words across models.
    for _, period in ipairs(periods) do
        for _, field in ipairs({"total", "correct", "wrong"}) do
            local sum = 0
            for _, mode in ipairs(ACCURACY_ALL_MODES) do
                if mode ~= "all" then sum = sum + snapshot[mode][period][field] end
            end
            if sum ~= snapshot.all[period][field] then return false end
        end
    end
    return true
end

local function memorizeAccuracy(key, token, snapshot)
    if key ~= "__global__" and not accuracy_memory[key] then
        accuracy_memory_order[#accuracy_memory_order + 1] = key
        if #accuracy_memory_order > ACCURACY_WORD_CACHE_LIMIT then
            local evicted = table.remove(accuracy_memory_order, 1)
            accuracy_memory[evicted] = nil
        end
    end
    accuracy_memory[key] = {token = token, stats = snapshot}
end

local function getAccuracySummary(word_filter)
    -- A missing/unwritable revision counter only disables caching; original
    -- history calculation still works (never show stale cached results).
    local key = word_filter and ("word:" .. word_filter) or "__global__"
    for attempt = 1, 2 do
        local token, token_err = currentAccuracyToken()
        if token then
            local memory = accuracy_memory[key]
            if memory and memory.token == token and validAccuracySnapshot(memory.stats) then
                return memory.stats
            end
            if not word_filter then
                local saved = accuracy_settings:readSetting("global_snapshot")
                if type(saved) == "table" and saved.token == token
                    and validAccuracySnapshot(saved.stats) then
                    memorizeAccuracy(key, token, saved.stats)
                    return saved.stats
                end
            end
        elseif attempt == 1 then
            warn("Accuracy cache disabled; calculating from source:", token_err)
        end
        -- Refresh metadata before rebuilding: another patch or a prior sync
        -- may have changed the SQLite exclusions while this screen was closed.
        local metadata_ok, metadata_err = loadMetadata()
        if not metadata_ok then return nil, metadata_err or "Review metadata unavailable" end
        -- Reload the read-only legacy baseline on a cache miss, not just
        -- its fingerprint: a restored legacy file must not be cached with
        -- the old in-memory records under a new token.
        local legacy_ok, records = pcall(function()
            return LuaSettings:open(LEGACY_PATH):readSetting("records", {})
        end)
        if not legacy_ok then return nil, tostring(records) end
        legacy = type(records) == "table" and records or {}
        local events, err = syncCollect(word_filter, true)
        if not events then return nil, err end
        table.sort(events, function(a, b)
            if a.review_time ~= b.review_time then return a.review_time < b.review_time end
            return tostring(a.event_key) < tostring(b.event_key)
        end)
        local snapshot = calculateAllAccuracy(events, word_filter)
        if not validAccuracySnapshot(snapshot) then return nil, "Invalid review statistics" end
        if not token then return snapshot end
        local after_token = currentAccuracyToken()
        if after_token == token then
            memorizeAccuracy(key, token, snapshot)
            if not word_filter then
                local saved, save_err = pcall(function()
                    accuracy_settings:saveSetting("global_snapshot", {token=token, stats=snapshot})
                    accuracy_settings:flush()
                end)
                if not saved then warn("Accuracy cache not saved:", save_err) end
            end
            return snapshot
        end
        -- An external edit occurred during the scan; retry once. Never
        -- cache potentially inconsistent data against the wrong revision.
    end
    return nil, "Review history changed while calculating; open the screen again."
end
-- Read local foreground seconds plus verified per-device cloud snapshots.
-- Do not reinterpret answer counts as time or mutate the local recorder.
local function readStudyTime(mode)
    local ok, result = pcall(function()
        return require("lib.sync.flipside_study_clock_sync").readSummary(mode)
    end)
    if ok then return result end
    warn("Study clock unavailable:", result)
    return {today="unavailable",week="unavailable",month="unavailable",
        quarter="unavailable",year="unavailable",overall="unavailable"}
end

local function studyTimeLabel(seconds)
    if seconds == "unavailable" then return "Unavailable" end
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    local secs = seconds % 60
    if hours > 0 then return string.format("%dh %02dm %02ds", hours, minutes, secs) end
    return string.format("%dm %02ds", minutes, secs)
end

-- Compact e-ink report: large primary percentage, small supporting counts,
-- and one button for each filter. Modes with unknown historical labels appear
-- only in All models, never as a separate tab.
local function accuracyText(value)
    return minimalText(value)
end

local function accuracyWidgets(label, stats, study_seconds)
    local widgets = {accuracyText(label)}
    if stats.total == 0 then
        widgets[#widgets + 1] = accuracyText("No reviews yet")
    else
        widgets[#widgets + 1] = accuracyText(string.format("%.1f%% correct",
            100 * stats.correct / stats.total))
        widgets[#widgets + 1] = accuracyText(string.format(
            "%.1f%% wrong  ·  %d reviews", 100 * stats.wrong / stats.total,
            stats.total))
        widgets[#widgets + 1] = accuracyText(string.format(
            "%d correct  ·  %d wrong", stats.correct, stats.wrong))
    end
    if study_seconds ~= nil then
        widgets[#widgets + 1] = accuracyText(
            "Study time  ·  " .. studyTimeLabel(study_seconds))
    end
    return widgets
end

-- Today's schedule is taken from the native Vocabulary Builder due_time,
-- never from the Learning Audit event log. Group future reviews by EXACT
-- minute, with overdue ones grouped into "Due now". This is all books,
-- independent of the currently selected accuracy model.
local function readTodaySchedule()
    local result = { total = 0, saved_total = 0, overdue = 0, sections = {
        morning = {title = "MORNING", total = 0, slots = {}},
        afternoon = {title = "AFTERNOON", total = 0, slots = {}},
        night = {title = "NIGHT", total = 0, slots = {}},
    } }
    local now = os.time()
    local date = os.date("*t", now)
    date.hour, date.min, date.sec = 0, 0, 0
    local midnight = os.time{ year=date.year, month=date.month, day=date.day + 1,
        hour=0, min=0, sec=0 }
    local conn = SQ3.open(DIR .. "/vocabulary_builder.sqlite3")
    local ok_total, count = pcall(conn.rowexec, conn, "SELECT COUNT(*) FROM vocabulary;")
    if ok_total then result.saved_total = tonumber(count) or 0 end
    local ok, rows = pcall(sqlRows, conn,
        "SELECT due_time FROM vocabulary WHERE due_time < " .. midnight ..
        " ORDER BY due_time ASC;")
    pcall(conn.close, conn)
    if not ok then error(rows) end
    for _, stamp in ipairs((rows and rows.due_time) or {}) do
        local due = tonumber(stamp)
        if due then
            result.total = result.total + 1
            if due <= now then
                result.overdue = result.overdue + 1
            else
                local h = tonumber(os.date("%H", due)) or 0
                local section = result.sections[h >= 6 and h < 12 and "morning"
                    or h >= 12 and h < 18 and "afternoon" or "night"]
                section.total = section.total + 1
                local label = os.date("%H:%M", due)
                local last = section.slots[#section.slots]
                if last and last.time == label then
                    last.count = last.count + 1
                else
                    section.slots[#section.slots+1] = {time=label, count=1}
                end
            end
        end
    end
    return result
end

-- Statistics pages: shared native dashboard for models and periods.
-- Keep full precision and the existing font preference; widen/wrap before
-- considering the measured, scrollbar-free body pagination.
local function accuracyNativeDashboard(period1, period2, stats1, stats2,
        study1, study2, older, schedule, popup_width, font_size, density,
        page_height, page_index, open_schedule, open_analysis)
    local Frame = require("ui/widget/container/framecontainer")
    local Center = require("ui/widget/container/centercontainer")
    local Button = require("ui/widget/button")
    local TextWidget = require("ui/widget/textwidget")
    local style = package.loaded["flipside_audit_style"]
    local face_name = style.name()
    local outer_width = popup_width - 2*(Size.border.window + Size.padding.button) - 8
    local inset = math.max(2, math.floor(outer_width * .022))
    local width = outer_width - 2*inset
    local radius = math.max(Size.radius.window, math.floor(width * .015))
    local border = math.max(1, Size.line.medium)
    local pad = density == 0 and math.max(2, Size.padding.small, math.floor(font_size*.16)) or 1
    local gap = density == 0 and math.max(2, math.floor(font_size*.12)) or 1
    local vertical_gap = density == 0 and math.max(gap, math.floor(font_size*.32)) or 1
    -- Keep a visible gap between each gray heading and its metric tiles.
    local heading_gap = math.max(vertical_gap, math.ceil(font_size * (density == 0 and .65 or density == 1 and .32 or density == 2 and .16 or .06)))
    local function text(str, w, size, background, bold)
        local widget = TextBoxWidget:new{
            text = str, width = math.max(1,w), alignment = "center",
            face = style.face(size or font_size), bold = bold == true,
            fgcolor = Blitbuffer.COLOR_BLACK, bgcolor=background or Blitbuffer.COLOR_WHITE,
        }
        widget.not_focusable = true
        return widget
    end
    local function fits(str, w, size, bold)
        local probe = TextWidget:new{
            text = str, face = style.face(size), bold = bold == true,
        }
        local ok = probe:getSize().w <= w
        if probe.free then probe:free() end
        return ok
    end
    local function frame(widget, filled, padding)
        local f = Frame:new{
            radius = radius, margin = 0, padding = padding or pad,
            bordersize = filled and 0 or border,
            color = Blitbuffer.COLOR_DARK_GRAY,
            background = filled and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
            widget,
        }
        f.not_focusable = true
        return f
    end
    local heading_height
    local function heading(label)
        -- TextBoxWidget paints an opaque white buffer over its parent.
        -- Use the transparent native glyph renderer on the gray frame.
        local glyph = TextWidget:new{ text=label,
            face=style.face(font_size), bold=false, padding=0,
            fgcolor=Blitbuffer.COLOR_BLACK, }
        glyph.not_focusable = true
        local size = glyph:getSize()
        if size.w > width-2*pad then
            if glyph.free then glyph:free() end
            -- Rare extremely narrow screen: wrap on the matching gray fill.
            local wrapped = text(label, width-2*pad, font_size, Blitbuffer.COLOR_LIGHT_GRAY)
            return frame(wrapped, true)
        end
        local h = size.h
        local box = frame(Center:new{
            dimen=Geom:new{w=width-2*pad,h=h+2*pad}, glyph,
        }, true)
        heading_height = math.max(heading_height or 0, box:getSize().h)
        return box
    end
    local function metrics(stats, seconds)
        stats = stats or {total=0,correct=0,wrong=0}
        return {
            {tostring(stats.total), "Reviews"},
            {stats.total > 0 and string.format("%.1f%%",100*stats.correct/stats.total) or "—", "Accuracy",
                {tostring(stats.correct), tostring(stats.wrong)}},
            {studyTimeLabel(seconds == nil and "unavailable" or seconds), "Study time"},
        }
    end
    -- Andika/fallback glyphs have very different ink bounds for ✓ and ×.
    -- Measure each separately; only the checkmark is made smaller.
    local function countRow(counts, inside)
        local function glyph(str, size)
            return TextWidget:new{text=str, face=style.face(size or font_size),
                bold=false, fgcolor=Blitbuffer.COLOR_BLACK}
        end
        local check_size = math.max(1,math.floor(font_size*.65+.5))
        local left = HorizontalGroup:new{align="center", glyph(counts[1]),
            HorizontalSpan:new{width=gap}, glyph("✓",check_size)}
        local right = HorizontalGroup:new{align="center", glyph(counts[2]),
            HorizontalSpan:new{width=gap}, glyph("×")}
        local dot = glyph("·")
        local total = left:getSize().w+right:getSize().w+dot:getSize().w+2*gap
        if total <= inside then
            return HorizontalGroup:new{align="center",left,HorizontalSpan:new{width=gap},
                dot,HorizontalSpan:new{width=gap},right}
        end
        if dot.free then dot:free() end
        -- Keep the counts and their meanings even for unusually large numbers.
        if left:getSize().w <= inside and right:getSize().w <= inside then
            return VerticalGroup:new{align="center",left,right}
        end
        if left.free then left:free() end
        if right.free then right:free() end
        return VerticalGroup:new{align="center",text(counts[1],inside),glyph("✓",check_size),
            text(counts[2],inside),glyph("×")}
    end
    local function tileContent(metric, w)
        local inside = math.max(1,w-2*(border+pad))
        local preferred = font_size + math.max(1,math.floor(font_size*.30))
        local value_size = fits(metric[1],inside,preferred,true) and preferred or font_size
        local content = VerticalGroup:new{align="center", text(metric[1],inside,value_size,nil,true),
            text(metric[2],inside)}
        if metric[3] then
            content[#content+1] = VerticalSpan:new{width=gap}
            content[#content+1] = LineWidget:new{
                dimen=Geom:new{w=math.max(1,inside-2*gap),h=math.max(1,Size.line.thin)},
                background=Blitbuffer.COLOR_LIGHT_GRAY,
            }
            content[#content+1] = VerticalSpan:new{width=gap}
            content[#content+1] = countRow(metric[3],inside)
        end
        return content
    end
    local widths, used = {}, 0
    for i=1,3 do
        local edge = math.floor((width-2*gap)*i/3)
        widths[i], used = edge-used, edge
    end
    local function metricRows(values, min_height)
        -- Very narrow screens or large configured fonts: never split an
        -- unbroken numeric token or shorten a duration to fit three tiles.
        local horizontal = true
        for i, metric in ipairs(values) do
            local inside = widths[i]-2*(border+pad)
            for field=1,2 do
                for token in metric[field]:gmatch("%S+") do
                    if not fits(token,inside,font_size,field == 1) then horizontal = false end
                end
            end
        end
        if not horizontal then
            local rows = {}
            for _, metric in ipairs(values) do rows[#rows+1] = frame(tileContent(metric,width),false) end
            return rows
        end
        local contents, maxh = {}, min_height or 0
        for i, metric in ipairs(values) do
            contents[i] = tileContent(metric,widths[i])
            maxh = math.max(maxh,contents[i]:getSize().h)
        end
        if page_height and maxh+2*(border+pad)>page_height then
            -- A single three-tile row can exceed a very short page. Rebuild
            -- full-width individual tiles so wrapped values become shorter.
            for _, content in ipairs(contents) do if content.free then content:free() end end
            local rows={}
            for _, metric in ipairs(values) do rows[#rows+1]=frame(tileContent(metric,width),false) end
            return rows
        end
        local row = HorizontalGroup:new{align="center"}
        for i=1,3 do
            if i>1 then row[#row+1] = HorizontalSpan:new{width=gap} end
            row[#row+1] = frame(Center:new{
                dimen=Geom:new{w=widths[i]-2*(border+pad),h=maxh}, contents[i],
            },false)
        end
        return {row}
    end
    local blocks, before = {}, {}
    local function add(w, spacing)
        blocks[#blocks+1] = w
        before[#blocks] = spacing or vertical_gap
    end
    local function emptyContent(seconds)
        local inside = math.max(1,width-2*(border+pad))
        -- Larger empty-state calendar; compact densities retain enough room on small screens.
        local icon_scale = density == 0 and 3.2 or density == 1 and 2.8 or density == 2 and 2.4 or 1.6
        local icon_size = math.max(1,math.min(inside,math.floor(font_size*icon_scale)))
        local icon = require("ui/widget/iconwidget"):new{
            file = require("lib.core.flipside_loader").resource("assets/icons/floating-calendar.svg"),
            width = icon_size, height = icon_size,
        }
        return VerticalGroup:new{align="center",
            Center:new{dimen=Geom:new{w=inside,h=icon_size},icon},
            VerticalSpan:new{width=vertical_gap},
            text("No reviews yet",inside),
            VerticalSpan:new{width=gap},
            text("Study time · " .. studyTimeLabel(seconds == nil and "unavailable" or seconds),inside),
        }
    end
    -- A shared nominal row height keeps the gray headers aligned even when
    -- switching between an empty model and one with real review metrics.
    local empty_probe = emptyContent(0)
    local nominal_h = empty_probe:getSize().h
    if empty_probe.free then empty_probe:free() end
    local sample = tileContent({"100.0%", "Accuracy", {"0","0"}}, widths[2])
    nominal_h = math.max(nominal_h, sample:getSize().h)
    if sample.free then sample:free() end
    local function sectionRows(stats, seconds, minimum)
        if not stats or stats.total == 0 then
            local empty = emptyContent(seconds)
            return {frame(Center:new{dimen=Geom:new{
                w=width-2*(border+pad),h=math.max(minimum,empty:getSize().h)},empty},false)}
        end
        return metricRows(metrics(stats,seconds),minimum)
    end
    local rows1, rows2 = sectionRows(stats1,study1,nominal_h), sectionRows(stats2,study2,nominal_h)
    -- Align the two periods even if a long actual duration/count wraps.
    if #rows1 == 1 and #rows2 == 1 then
        local h1,h2=rows1[1]:getSize().h,rows2[1]:getSize().h
        local common=math.max(h1,h2)-2*(pad+border)
        if h1<h2 then
            if rows1[1].free then rows1[1]:free() end
            rows1=sectionRows(stats1,study1,common)
        elseif h2<h1 then
            if rows2[1].free then rows2[1]:free() end
            rows2=sectionRows(stats2,study2,common)
        end
    end
    local function section(label, rows)
        add(heading(label),heading_gap)
        for i, row in ipairs(rows) do
            add(row, i == 1 and heading_gap or nil)
        end
    end
    section(period1,rows1)
    section(period2,rows2)
    if open_schedule or open_analysis then
        local action_label = open_analysis and "LEARNING ANALYSIS" or
            (schedule and string.format("Today's schedule · %d due ›",schedule.total)
                or "Today's schedule ›")
        local probe = text(action_label,width-2*(pad+border))
        local button_h = heading_height or (probe:getSize().h + 2*pad)
        if not fits(action_label,width-2*pad,font_size,false) then
            button_h = math.max(button_h,probe:getSize().h+2*pad)
        end
        if probe.free then probe:free() end
        add(Button:new{
            text=action_label, width=width, height=button_h,
            callback=open_analysis or open_schedule, text_font_face=face_name, text_font_size=font_size,
            text_font_bold=false, bordersize=0, radius=radius,
            background=Blitbuffer.COLOR_LIGHT_GRAY,
            padding_h=pad, padding_v=pad,
            avoid_text_truncation=true,
        },heading_gap)
    end
    local pages = {VerticalGroup:new{align="center"}}
    local used_h = 0
    for i, block in ipairs(blocks) do
        local stack = pages[#pages]
        local h = block:getSize().h
        local spacing = before[i]
        if page_height and h > page_height then
            for _, page in ipairs(pages) do if page.free then page:free() end end
            for j=i,#blocks do if blocks[j].free then blocks[j]:free() end end
            return nil,0,0
        end
        if page_height and #stack > 0 and used_h+spacing+h > page_height then
            stack = VerticalGroup:new{align="center"}
            pages[#pages+1] = stack
            used_h = 0
        end
        if #stack > 0 then stack[#stack+1] = VerticalSpan:new{width=spacing}; used_h=used_h+spacing end
        stack[#stack+1] = block
        used_h=used_h+h
    end
    local index = math.max(1,math.min(page_index or 1,#pages))
    for i, page in ipairs(pages) do if i ~= index and page.free then page:free() end end
    local stack = pages[index]
    -- The schedule button must receive normal native tap dispatch.
    return {Center:new{dimen=Geom:new{w=outer_width,h=stack:getSize().h},stack}},#pages,index
end

local function showExactSchedule(schedule, dashboard_details, navigation)
    if not schedule then
        minimalInfo("Schedule unavailable")
        return
    end
    local items = {}
    items[#items+1] = {text=string.format("%d saved cards",schedule.saved_total)}
    items[#items+1] = {text=string.format("%d due today",schedule.total)}
    if schedule.overdue > 0 then
        table.insert(items, {text="DUE NOW / OVERDUE · " .. schedule.overdue})
    end
    for _, key in ipairs({"morning", "afternoon", "night"}) do
        local group = schedule.sections[key]
        table.insert(items, {text=group.title .. " · " .. group.total .. " cards", bold=true})
        for _, slot in ipairs(group.slots) do
            table.insert(items, {text=slot.time .. "    " .. slot.count .. " card(s)"})
        end
    end
    if #items == 0 then items = {{text="No reviews remaining today"}} end
    local has_exact_times = false
    for _, key in ipairs({"morning", "afternoon", "night"}) do
        if #schedule.sections[key].slots > 0 then has_exact_times = true end
    end
    local menu
    -- Exactly the same capsule, circular X and pager styling as Aa >
    -- Flashcards appearance, with unchanged schedule rows and callbacks.
    menu = require("flipside_rounded_menu").new{
        title = "Today's review times",
        item_table = items,
        fixed_rect = navigation and navigation.fixed_rect,
        schedule_grid = schedule,
        schedule_has_details = has_exact_times,
        on_close = navigation and navigation.on_close,
        onMenuSelect = function() return true end,
    }
    showAuditWidget(menu)
end

-- A compact, truly native KOReader pop-up rather than a full-screen patch.
-- ButtonDialog already implements tap-outside-to-close, centering and e-ink
-- repaint on dismissal; keep those event paths intact. The only new UI here
-- is the information cards and a small pager made from native ButtonTable.
-- Compact vertical spacing first; exceptional overflow uses body pages, not scrolling.
local function showAccuracyStats(word_filter, from_flashcards, owner)
    -- The footer chart has its own model-picker label. Keep the original
    -- Learning analysis / Review accuracy wording and behavior unchanged.
    local function modelLabel(mode)
        if from_flashcards and mode == "sentence" then
            return "Sentence Card only"
        end
        return REVIEW_MODE_LABELS[mode]
    end
    local selected_mode = "all"
    local selected_page = 1
    local show_trends = false
    local period_trends = true
    local pages = {"Model", "Periods"}
    local dialog
    local popup_fixed_top, dashboard_fixed_top
    local body_page = 1
    -- Keep model selection on page one only; action/trend pages show all models.
    -- Redraws validate the revision cache; unchanged history is not rescanned.
    local navigator_label, navigator_dots, navigator_dots_box, navigator_row
    local popup_closed = false
    local redraw_pending = false
    local summary_snapshot, schedule_snapshot
    local time_snapshots = {}
    local function displayedMode()
        return selected_page == 1 and selected_mode or "all"
    end
    -- The dashboard and its information dialog must use exactly the same
    -- buckets. Page one remains Today/All time, page two is historical only.
    local function dashboardPeriods()
        if selected_page == 2 then
            if period_trends then
                return {{"Last 7 days", "week"}, {"Last 30 days", "month"}}
            end
            return {{"Last 90 days", "quarter"}, {"Last 365 days", "year"}}
        end
        return {{"Today", "today"}, {"All time", "overall"}}
    end
    local function pageLabel()
        if selected_page == 1 then
            return "Model: " .. modelLabel(selected_mode)
        end
        if selected_page == 2 then
            return period_trends and "Last 7 + 30 days" or "Last 90 + 365 days"
        end
        return pages[selected_page]
    end
    local function pageDots()
        local dots = {}
        for i = 1, #pages do dots[i] = i == selected_page and "●" or "○" end
        return table.concat(dots, "  ")
    end
    local function updatePagerOnly()
        if not dialog or not navigator_label or not navigator_dots then return end
        -- Button:setText(text, same_width) preserves its hitbox and native
        -- parent widget when possible. TextWidget:setText keeps the dots row.
        navigator_label:setText(pageLabel(), navigator_label.width)
        navigator_dots:setText(pageDots())
        -- Queue one repaint on the original dialog. Prefer only the two pager
        -- rows when the native geometry is available after first paint.
        UIManager:setDirty(dialog, function()
            local row = navigator_row and navigator_row.dimen
            local dots = navigator_dots_box and navigator_dots_box.dimen
            if row and dots and row.y and dots.y and row.y > 0 and dots.y >= row.y then
                return "ui", Geom:new{
                    x=math.min(row.x, dots.x), y=row.y,
                    w=math.max(row.x+row.w, dots.x+dots.w)-math.min(row.x,dots.x),
                    h=math.max(row.y+row.h, dots.y+dots.h)-row.y,
                }
            end
            return "ui", dialog.movable and dialog.movable.dimen
        end)
    end
    -- Make the model explicit instead of cycling through an invisible list
    -- one tap at a time. This also makes Sentence Card selectable with ZERO
    -- existing reviews; only the displayed filter changes, never review data.
    local function showModelPicker(on_change)
        local picker
        local items = {}
        for _, mode in ipairs(REVIEW_MODE_ORDER) do
            local checked = selected_mode == mode
            items[#items+1] = {
                text = (checked and "●  " or "○  ") .. modelLabel(mode),
                bold = checked,
                audit_model_choice = mode,
            }
        end
        items[#items+1] = {text="Done", audit_model_done=true, bold=true}
        picker = require("flipside_rounded_menu").new{
            title = "Review model",
            item_table = items,
            onMenuSelect = function(_, item)
                if not item then return true end
                if item.audit_model_done then
                    UIManager:close(picker)
                    return true
                end
                local mode = item.audit_model_choice
                if mode then
                    UIManager:close(picker)
                    if selected_mode ~= mode then
                        selected_mode = mode
                        on_change()
                    end
                end
                return true
            end,
        }
        showAuditWidget(picker)
    end

    -- Keep word-specific audits as their original minimal native dialog.
    -- The compact three-card popup is only for the global statistics view.
    if word_filter ~= nil then
        local function showWord()
            local data, err = getAccuracySummary(word_filter)
            if not data then minimalInfo("Cannot refresh reviews: " .. tostring(err)); return end
            local stats = data[selected_mode]
            local widgets = {accuracyText(modelLabel(selected_mode))}
            local a = accuracyWidgets(show_trends and "LAST 7 DAYS" or "TODAY",
                show_trends and stats.week or stats.today)
            local b = accuracyWidgets(show_trends and "LAST 30 DAYS" or "ALL TIME",
                show_trends and stats.month or stats.overall)
            for _, widget in ipairs(a) do widgets[#widgets+1] = widget end
            for _, widget in ipairs(b) do widgets[#widgets+1] = widget end
            local buttons = {
                {{text="Model: " .. modelLabel(selected_mode),callback=function()
                    showModelPicker(function()
                        UIManager:nextTick(function() safeUI("word model",showWord) end)
                    end)
                end}},
                {{text=show_trends and "Today + all time" or "Last 7 + 30 days",
                    callback=function()
                        show_trends=not show_trends
                        UIManager:nextTick(function() safeUI("word period",showWord) end)
                    end}},
                {{text="Close",callback=function()
                    if dialog then UIManager:close(dialog); dialog=nil end
                end}},
            }
            if dialog then UIManager:close(dialog) end
            dialog=minimalDialog(nil,widgets,buttons,false,owner,
                owner and owner._fs_compact_word and function(d)
                    local native=d.onTapClose
                    local policy=require("flipside_popup_dismiss")
                    function d:onTapClose(arg,ges,...)
                        if policy.outside(ges and ges.pos,self.movable and self.movable.dimen) then
                            if policy.isTop(UIManager,self) then UIManager:close(self) end
                            return true
                        end
                        if native then return native(self,arg,ges,...) end
                    end
                end or nil)
        end
        showWord()
        return
    end
    local openDialog
    local function requestRedraw()
        -- Multiple quick taps update the selected page synchronously, but
        -- queue at most one expensive redraw. A dismissed popup is never
        -- resurrected by a pending nextTick callback.
        if redraw_pending or popup_closed then return end
        redraw_pending = true
        UIManager:nextTick(function()
            redraw_pending = false
            if popup_closed then return end
            if dialog and type(UIManager.isWidgetShown)=="function"
                and not UIManager:isWidgetShown(dialog) then return end
            safeUI("refresh popup statistics", openDialog)
        end)
    end
    openDialog = function()
        local fresh, fresh_err = getAccuracySummary(word_filter)
        if not fresh then
            minimalInfo("Cannot refresh reviews: " .. tostring(fresh_err))
            return
        end
        if fresh ~= summary_snapshot then schedule_snapshot = nil end
        summary_snapshot = fresh
        local display_mode = displayedMode()
        local stats = summary_snapshot[display_mode]
        -- Clock sync and elapsed study time can change independently of reviews.
        time_snapshots[display_mode] = readStudyTime(display_mode)
        local times = time_snapshots[display_mode]
        local unknown_stats = summary_snapshot.unknown
        if schedule_snapshot == nil then
            local ok_schedule, loaded_schedule = pcall(readTodaySchedule)
            if ok_schedule then schedule_snapshot = loaded_schedule or false
            else
                warn("Could not load today's schedule:", loaded_schedule)
                schedule_snapshot = false
            end
        end
        local schedule = schedule_snapshot or nil
        local small = math.min(Device.screen:getWidth(), Device.screen:getHeight())
        local height = Device.screen:getHeight()
        -- 80% leaves a large reliable tap-outside target on both sides.
        local normal_width = math.floor(small * .80)
        local style = package.loaded["flipside_audit_style"]
        local current_label = pageLabel()
        local function changePage(delta)
            if popup_closed then return end
            local old_page = selected_page
            selected_page = (selected_page - 1 + delta) % #pages + 1
            -- Keep the period toggle independent of the model filter and
            -- retain it when returning to the second page in this popup.
            show_trends = selected_page == 2 and period_trends
            if old_page ~= selected_page then
                body_page = 1
                updatePagerOnly()
                requestRedraw()
            end
        end
        local function activatePage()
            if selected_page == 1 then
                if from_flashcards then
                    -- The footer chart's model label cycles in one tap, just
                    -- like the flashcard model carousel: no second menu.
                    -- This is deliberately scoped to the chart shortcut;
                    -- Learning Analysis keeps its original model picker.
                    local next_index = 1
                    for i, mode in ipairs(REVIEW_MODE_ORDER) do
                        if mode == selected_mode then
                            next_index = i % #REVIEW_MODE_ORDER + 1
                            break
                        end
                    end
                    selected_mode = REVIEW_MODE_ORDER[next_index]
                    body_page = 1
                    updatePagerOnly()
                    requestRedraw()
                else
                    showModelPicker(function()
                        body_page = 1
                        updatePagerOnly()
                        requestRedraw()
                    end)
                end
                return
            end
            if selected_page == 2 then
                period_trends = not period_trends
                show_trends = period_trends
                body_page = 1
                updatePagerOnly()
                requestRedraw()
                return
            end
        end
        local function submenuNavigation(previous)
            local frame = previous.movable and previous.movable[1]
            local size = frame and frame:getSize()
            local actual = frame and frame.dimen
            local rect = size and {w=size.w,h=size.h,
                y=actual and actual.y or dashboard_fixed_top}
            popup_closed = true
            dialog = nil
            UIManager:close(previous)
            local underlying = UIManager:getTopmostVisibleWidget()
            local returned = false
            return {fixed_rect=rect, on_close=function()
                if returned then return end
                returned = true
                UIManager:nextTick(function()
                    if UIManager:getTopmostVisibleWidget() ~= underlying then return end
                    popup_closed = false
                    safeUI("return to Statistics", openDialog)
                end)
            end}
        end
        local function openDashboardAnalysis()
            -- Replace Statistics, not stack it. Reject taps queued on stale pages.
            local previous = dialog
            UIManager:nextTick(function()
                if popup_closed or selected_page ~= 2 or not previous or dialog ~= previous
                    or not UIManager:isWidgetShown(previous)
                    or UIManager:getTopmostVisibleWidget() ~= previous then return end
                safeUI("open dashboard analysis", function()
                    local bridge = package.loaded["flipside_learning_audit_bridge"]
                    if bridge and bridge.showLearningAnalysis then
                        bridge.showLearningAnalysis(submenuNavigation(previous))
                    else
                        minimalInfo("This section is unavailable.", 3)
                    end
                end)
            end)
        end
        local function openDashboardSchedule()
            local previous = dialog
            UIManager:nextTick(function()
                if popup_closed or selected_page ~= 1 or not previous or dialog ~= previous
                    or not UIManager:isWidgetShown(previous)
                    or UIManager:getTopmostVisibleWidget() ~= previous then return end
                safeUI("open dashboard schedule", function()
                    local ok, fresh = pcall(readTodaySchedule)
                    if not ok or not fresh then
                        minimalInfo("Schedule unavailable")
                        return
                    end
                    showExactSchedule(fresh, true, submenuNavigation(previous))
                end)
            end)
        end
        -- We build once at the configured UI size, including on the Kindle.
        -- On overflow, measure progressively tighter spacing, not smaller text.
        -- Never discard schedule rows, compact the scores, or shrink the font.
        -- Keep a small tap-outside margin and reserve the native dialog chrome
        -- BEFORE constructing its empty outer ButtonTable (Kindle crash guard).
        local font_size = require("flipside_ai_batch_typography").SIZE or 17
        local safe_content_height = math.max(1, math.floor(math.min(
            height * .95,
            height - 2 * Size.padding.buttontable
                - 2 * Size.margin.default
                - Size.line.medium
                - 2 * (Size.border.window + Size.padding.button) - 6)))
        local function buildReport(popup_width, density)
            density = density or 0
            local row_width = popup_width - 2*(Size.border.window + Size.padding.button) - 8
            local header = require("flipside_popup_header").new(
                "STATISTICS", row_width, nil, font_size)
            local function makeBody(width, page_height, index)
                if selected_page == 1 then
                    return accuracyNativeDashboard("TODAY", "ALL TIME",
                        stats.today, stats.overall,
                        times and times.today, times and times.overall,
                        display_mode == "all" and unknown_stats.overall.total or 0,
                        schedule, width, font_size, density, page_height, index,
                        openDashboardSchedule)
                end
                local periods = dashboardPeriods()
                local first, second = periods[1], periods[2]
                return accuracyNativeDashboard(
                    first[1]:upper(), second[1]:upper(),
                    stats[first[2]], stats[second[2]],
                    times and times[first[2]], times and times[second[2]],
                    0, nil, width, font_size, density, page_height, index, nil,
                    openDashboardAnalysis)
            end
            local body = makeBody(popup_width)[1]
            local probe = require("ui/widget/textwidget"):new{
                text=current_label, face=style.face(font_size), bold=false,
            }
            -- Preserve the compact period/model selector below the gray action.
            local button_height = probe:getSize().h + 2*math.max(1,math.floor(font_size*.08))
            if probe.free then probe:free() end
            local control_button = require("ui/widget/button"):new{
                text=current_label,id="audit_current_section",
                width=row_width,height=button_height,
                padding_h=0,padding_v=0,bordersize=0,radius=0,
                text_font_face=style.name(),text_font_size=font_size,
                text_font_bold=false,callback=activatePage,avoid_text_truncation=true,
            }
            local controls = control_button
            local dots_widget = require("ui/widget/textwidget"):new{
                text=pageDots(),
                face=style.face(math.max(13, font_size-5)),
                bold=false,
            }
            dots_widget.not_focusable = true
            local dots_box = require("ui/widget/container/centercontainer"):new{
                dimen=Geom:new{w=row_width,h=dots_widget:getSize().h}, dots_widget,
            }
            local footer = VerticalGroup:new{
                VerticalSpan:new{width=math.max(1,math.floor(font_size*.16))},
            }
            footer[#footer+1] = controls
            footer[#footer+1] = dots_box
            local body_limit = safe_content_height - header:getSize().h - footer:getSize().h
            return {width=popup_width, row_width=row_width, header=header, body=body,
                footer=footer, body_limit=body_limit, makeBody=makeBody,
                controls=controls, control_button=control_button, dots=dots_widget, dots_box=dots_box}
        end
        local function releaseReport(report)
            for _, w in ipairs({report.header, report.body, report.footer}) do
                if w.free then w:free() end
            end
        end
        local report = buildReport(normal_width)
        -- First grow vertically. If still needed, use more of the screen width
        -- to avoid wrapping, but keep an outside-tap margin on each side.
        local wide_width = math.floor(Device.screen:getWidth() * .92)
        if report.body:getSize().h > report.body_limit and wide_width > normal_width then
            releaseReport(report)
            report = buildReport(wide_width)
        end
        if report.body_limit < 1 then
            releaseReport(report)
            warn("Statistics header/footer exceed screen", safe_content_height)
            minimalInfo("This screen cannot fit the statistics controls.", 8)
            return
        end
        -- Preserve normal spacing whenever it fits; on smaller displays only
        -- tighten leading, card padding and the footer's excess whitespace.
        local density = 0
        while report.body:getSize().h > report.body_limit and density < 3 do
            density = density + 1
            local width = report.width
            releaseReport(report)
            report = buildReport(width, density)
        end
        local page_count = 1
        local page_hint
        if report.body:getSize().h > report.body_limit then
            -- No ScrollableContainer: exceptionally large fonts or tiny
            -- screens get vertical body pages; horizontal swipes retain the
            -- two Statistics sections. Reserve the hint's real height.
            local hint = require("ui/widget/textwidget"):new{
                text="↑ ↓  1/2", face=style.face(font_size), bold=false,
            }
            local limit = report.body_limit - hint:getSize().h
            if hint.free then hint:free() end
            local pages, count, index = report.makeBody(report.width, limit, body_page)
            if not pages then
                releaseReport(report)
                warn("Statistics screen too small for a single report row", limit)
                minimalInfo("This screen cannot fit the statistics controls.", 8)
                return
            end
            if report.body.free then report.body:free() end
            report.body = pages[1]
            page_count, body_page = count, index
            local label = require("ui/widget/textwidget"):new{
                text=string.format("↑ ↓  %d/%d", body_page, page_count),
                face=style.face(font_size), bold=false,
            }
            page_hint = require("ui/widget/container/centercontainer"):new{
                dimen=Geom:new{w=report.row_width,h=label:getSize().h}, label,
            }
        else
            body_page = 1
        end
        local content = VerticalGroup:new{report.header, report.body}
        if page_hint then table.insert(content, page_hint) end
        table.insert(content, report.footer)
        content.not_focusable = true
        if content:getSize().h > safe_content_height then
            if content.free then content:free() end
            warn("Statistics content exceeded measured safe height", safe_content_height)
            minimalInfo("This screen cannot fit the statistics controls.", 8)
            return
        end
        local candidate = ButtonDialog:new{
            width=report.width,buttons={},_added_widgets={content},
            dismissable=true,use_info_style=true,
            info_padding=0,info_margin=0,
            tap_close_callback=function() popup_closed=true end,
        }
        local measured = candidate.movable[1]:getSize().h
        if measured > height then
            if candidate.free then candidate:free() end
            warn("Statistics native dialog exceeded screen", measured)
            minimalInfo("This screen cannot fit the statistics controls.", 8)
            return
        end
        local popup = {widget=candidate,height=measured,
            controls=report.controls,control_button=report.control_button,dots=report.dots,dots_box=report.dots_box}
        if dialog then UIManager:close(dialog) end
        dialog = popup.widget
        -- Keep the same top edge across Statistics pages even if another
        -- model/time selection produces a differently sized content panel.
        -- This is only visual placement: no data or other windows change.
        local natural_top = math.floor((height - popup.height) / 2)
        if popup_fixed_top == nil then popup_fixed_top = natural_top end
        local pinned_top = math.max(0, math.min(popup_fixed_top, height - popup.height))
        local position = require("flipside_review_popup_position")
        if selected_page <= 2 and dialog.movable and dialog.movable.setMovedOffset then
            -- Keep the dashboard's top edge constant across period/model changes.
            -- Clamp to the existing safe review band rather than recentering a
            -- shorter empty state or the page without Today's schedule.
            local api = package.loaded["flipside_flashcards_menu_api"]
            local bounds
            if api and type(api.getMenuSafeBounds)=="function" then
                local ok, rect=pcall(api.getMenuSafeBounds)
                if ok then bounds=rect end
            end
            local first,last=0,height
            if type(bounds)=="table" and type(bounds.y)=="number" and type(bounds.h)=="number" then
                local lo,hi=math.max(0,math.ceil(bounds.y)),math.min(height,math.floor(bounds.y+bounds.h))
                if hi-lo>=popup.height then first,last=lo,hi end
            end
            if not dashboard_fixed_top then
                dashboard_fixed_top=math.max(first,math.min(natural_top,last-popup.height))
            end
            local top=math.max(first,math.min(dashboard_fixed_top,last-popup.height))
            dialog.movable:setMovedOffset(Geom:new{x=0,y=top-natural_top})
        elseif not position.centerNative(dialog,height) and dialog.movable and dialog.movable.setMovedOffset then
            dialog.movable:setMovedOffset(Geom:new{x=0,y=pinned_top-natural_top})
        end
        navigator_row = popup.controls
        navigator_label = popup.control_button or navigator_row:getButtonById("audit_current_section")
        navigator_dots = popup.dots
        navigator_dots_box = popup.dots_box
        -- Keep the card visible behind the pinned Statistics panel.
        -- Suppress native close flash without erasing the review center.
        package.loaded["flipside_audit_style"].closeDialogWithoutFlash(dialog)
        require("flipside_frame_cover").attach(dialog, {
            preserve_card = true,
            pin_popup = true,
        })
        dialog.ges_events = dialog.ges_events or {}
        dialog.ges_events.SwipePage = {
            require("ui/gesturerange"):new{
                ges = "swipe",
                range = function()
                    return (dialog.movable and dialog.movable.dimen) or Geom:new{
                        x = 0, y = 0,
                        w = Device.screen:getWidth(),
                        h = Device.screen:getHeight(),
                    }
                end,
            },
        }
        function dialog:onSwipePage(_, ges)
            if popup_closed or not ges or not ges.direction then return false end
            if ges.direction == "west" then
                changePage(1)
                return true
            elseif ges.direction == "east" then
                changePage(-1)
                return true
            elseif page_count > 1 and (ges.direction == "north" or ges.direction == "south") then
                local delta = ges.direction == "north" and 1 or -1
                local next_page = math.max(1, math.min(page_count, body_page + delta))
                if next_page ~= body_page then
                    body_page = next_page
                    requestRedraw()
                end
                return true
            end
            return false
        end
        showAuditWidget(dialog)
    end
    openDialog()
end

local function minimalMenu(title, items, on_select, on_hold, navigation)
    local opts = {
        title = title,
        item_table = items,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuSelect = on_select,
        fixed_rect = navigation and navigation.fixed_rect,
        learning_grid = navigation and navigation.learning_grid,
        category_progress = navigation and navigation.category_progress,
        category_width = navigation and navigation.category_width,
        category_parent = navigation and navigation.category_parent,
        on_close = navigation and navigation.on_close,
    }
    if on_hold then opts.onMenuHold = on_hold end
    -- Preserve onMenuSelect/onMenuHold, selection and counters. Replace
    -- only the native menu style; no global patches or changed data paths.
    return require("flipside_rounded_menu").new(opts)
end

local showDashboard
local active_dashboard
local active_dashboard_refresh
local active_category_refresh
-- The dashboard/category menus cache their displayed rows while open. After a
-- confirmed FlipSide deletion, refresh only those UI rows from the live private
-- vocabulary database; do not change review history or SRS scheduling.
local function refreshOpenLearningMenus()
    -- A visible category can outlive its parent dashboard's foreground state.
    -- Refresh each open menu independently without navigating away from it.
    if active_dashboard and UIManager:isWidgetShown(active_dashboard)
            and type(active_dashboard_refresh) == "function" then
        local ok, err = pcall(active_dashboard_refresh)
        if not ok then warn("Could not refresh Learning analysis after deletion:", err) end
    end
    if type(active_category_refresh) == "function" then
        local list_ok, list_err = pcall(active_category_refresh)
        if not list_ok then warn("Could not refresh Learning category after deletion:", list_err) end
    end
end

local function scheduleLearningMenuRefresh()
    -- Defer repaint until the DB.remove / DB.purge callback and any deletion
    -- confirmation have finished, avoiding mutations during touch dispatch.
    UIManager:nextTick(refreshOpenLearningMenus)
end

local function showCategory(plugin, DB, kind, cards, dashboard, on_data_changed)
    if type(cards) ~= "table" or #cards == 0 then
        local notice = InfoMessage:new{text = _("No words in this category."), timeout = 3}
        -- Empty categories use a native InfoMessage, not the regional list
        -- adapter. Keep the same notice, timeout and concealed dashboard,
        -- but invalidate the exact two panels on e-ink, including on timeout.
        if dashboard and dashboard._fs_panel_rect and Device.hasEinkScreen
                and Device:hasEinkScreen() and UIManager:isWidgetShown(dashboard) then
            notice._fs_explicit_owner = dashboard
            notice._fs_category_parent = dashboard
            local function region()
                if not UIManager:isWidgetShown(dashboard) then return nil end
                local a = dashboard._fs_panel_rect
                if not a then return nil end
                local b = notice.movable and notice.movable.dimen
                -- Before the first paint the native notice schedules its own
                -- measured UI refresh. The parent bounds suffice for erasing
                -- the dashboard at this point.
                if not b or not b.x or not b.y or not b.w or not b.h
                        or b.w <= 0 or b.h <= 0 then return a end
                local x, y = math.min(a.x,b.x), math.min(a.y,b.y)
                return Geom:new{x=x,y=y,w=math.max(a.x+a.w,b.x+b.w)-x,
                    h=math.max(a.y+a.h,b.y+b.h)-y}
            end
            notice._fs_category_region = region
            local native_close = notice.onCloseWidget
            notice.onCloseWidget = function(self, ...)
                local r = region()
                if r then
                    -- Native CloseWidget precedes stack removal. Tell the
                    -- retained dashboard not to enqueue a fullscreen repaint
                    -- when it becomes visible again. The native notice still
                    -- cancels its timeout and runs its original close hooks.
                    dashboard._fs_category_return_region = r
                    self.no_refresh_on_close = true
                    UIManager:setDirty('all','ui',r)
                end
                if native_close then return native_close(self, ...) end
            end
        end
        showAuditWidget(notice)
        return
    end
    local list
    local selected = {}
    local quick_delete = kind == "quick_deletion"
    local category_title = quick_delete and _("Quick deletion") or categories[kind]
    local can_delete = quick_delete or kind == "problematic" or kind == "demoted"
    -- Assigned after the row builders; the word details callback uses it.
    local refreshCategoryAfterReset

    local function removeWord(word)
        local ok, result = pcall(DB.remove, DB, {word = word})
        if not ok or result == false then
            warn("Could not delete", word, result)
            showAuditWidget(InfoMessage:new{text = _("Could not delete this word.")})
            return false
        end
        return true
    end

    local function showDetails(card)
        local dialog

        local function confirmReset(label, from_time, before_time, all_history)
            local preview, read_err = resetPreview(card.word, from_time, before_time, all_history)
            if not preview then
                showAuditWidget(InfoMessage:new{text = "Could not read review history: " .. tostring(read_err)})
                return
            end
            if preview.count == 0 and preview.legacy_count == 0 then
                if not all_history and preview.older_total > 0
                    and preview.singleton_time == nil then
                    -- Several old attempts were saved only as totals. Do not
                    -- attribute them to any arbitrary day. Offer a safe,
                    -- explicitly confirmed whole-history reset instead.
                    showAuditWidget(ConfirmBox:new{
                        text = string.format(
                            "No dated reviews found for '%s' in %s.\n\n"
                            .. "%d older review(s) do not have individual dates, "
                            .. "so they cannot be cleared by period.\n\n"
                            .. "Open All history instead?",
                            card.word, label, preview.older_total),
                        ok_text = "All history",
                        ok_callback = function()
                            confirmReset("All history", nil, nil, true)
                        end,
                    })
                else
                    showAuditWidget(InfoMessage:new{
                        text = all_history and "This word already has no review history."
                            or "No reviews found in the selected period.",
                        timeout = 4,
                    })
                end
                return
            end
            local prompt = string.format(
                "Reset reviews for '%s'?\n\nPeriod: %s\nReviews: %d",
                card.word, label, preview.count)
            if preview.legacy_count > 0 then
                prompt = prompt .. string.format(
                    all_history and "\nOlder review(s): %d"
                        or "\nDated older single review: %d", preview.legacy_count)
            end
            prompt = prompt .. "\n\nOnly Learning Audit history changes. Words, review dates and Activity Stats stay unchanged."
            showAuditWidget(ConfirmBox:new{
                text = prompt,
                ok_text = "Reset reviews",
                ok_callback = function()
                    safeUI("reset word reviews", function()
                        local n, reset_err = resetReviews(card.word, from_time, before_time, all_history)
                        if n == nil then
                            showAuditWidget(InfoMessage:new{
                                text = "Reset failed: " .. tostring(reset_err), timeout = 5})
                            return
                        end
                        -- Keep both the category and the user's current page.
                        -- Update the existing list and dashboard rather than
                        -- closing both menus and reopening Learning analysis.
                        UIManager:close(dialog)
                        refreshCategoryAfterReset(card)
                        -- Stay in the word details with the freshly calculated
                        -- totals. Closing it returns to the same category page.
                        showDetails(card)
                        showAuditWidget(InfoMessage:new{
                            text = string.format("Cleared %d review(s) for '%s'.",
                                n, card.word),
                            timeout = 4,
                        })
                    end)
                end,
            })
        end

        local function customReset()
            local input_dialog
            input_dialog = InputDialog:new{
                title = "Custom review period",
                input = os.date("%Y-%m-%d") .. " to " .. os.date("%Y-%m-%d"),
                hint = "YYYY-MM-DD to YYYY-MM-DD",
                buttons = {{
                    {text = "Cancel", id = "close", callback = function()
                        UIManager:close(input_dialog)
                    end},
                    {text = "Continue", is_enter_default = true, callback = function()
                        local entry = (input_dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                        local first, last = entry:match("^(%d%d%d%d%-%d%d%-%d%d)%s+to%s+(%d%d%d%d%-%d%d%-%d%d)$")
                        if not first then first, last = entry:match("^(%d%d%d%d%-%d%d%-%d%d)%s*%.%.%s*(%d%d%d%d%-%d%d%-%d%d)$") end
                        local from_time = first and parseCalendarDate(first) or nil
                        local end_from, end_before = last and parseCalendarDate(last) or nil
                        if not from_time or not end_from or from_time > end_from then
                            showAuditWidget(InfoMessage:new{
                                text = "Use valid dates, earliest first: YYYY-MM-DD to YYYY-MM-DD",
                                timeout = 5,
                            })
                            return
                        end
                        UIManager:close(input_dialog)
                        confirmReset(first .. " – " .. last, from_time, end_before, false)
                    end},
                }},
            }
            showAuditWidget(input_dialog)
            if input_dialog.onShowKeyboard then input_dialog:onShowKeyboard() end
        end

        local function showResetOptions()
            local choices
            local next_day = startDay(-1)
            local options = {
                {text = "Today", label = "Today", start = startDay(0), finish = next_day},
                {text = "Yesterday", label = "Yesterday", start = startDay(1), finish = startDay(0)},
                {text = "Last 7 days", label = "Last 7 days", start = startDay(6), finish = next_day},
                {text = "Last 30 days", label = "Last 30 days", start = startDay(29), finish = next_day},
                {text = "Custom period…", action = "custom"},
                {text = "All history", label = "All history", all_history = true},
            }
            choices = minimalMenu("Reset reviews · " .. card.word, options,
                function(_, item)
                    safeUI("select reset period", function()
                        if not item then return end
                        UIManager:close(choices)
                        if item.action == "custom" then
                            customReset()
                        else
                            confirmReset(item.label, item.start, item.finish,
                                item.all_history == true)
                        end
                    end)
                    return true
                end)
            showAuditWidget(choices)
        end
        local buttons = {
            {{id = "fs_close", text = _("Close"), callback = function() UIManager:close(dialog) end}},
        }
        if can_delete then
            table.insert(buttons, 1, {{
                id = "fs_select", text = selected[card.word] and _("Deselect") or _("Select"),
                callback = function()
                    safeUI("toggle selection", function()
                        selected[card.word] = not selected[card.word] or nil
                        UIManager:close(dialog)
                        if list then list:updateItems() end
                    end)
                end,
            }})
        end
        table.insert(buttons, 1, {{id = "fs_accuracy", text = "Review accuracy", callback = function()
            safeUI("word review statistics", function() showAccuracyStats(card.word, nil, dialog) end)
        end}})
        table.insert(buttons, 1, {{id = "fs_reset", text = "Reset reviews", callback = function()
            safeUI("reset options", showResetOptions)
        end}})
        table.insert(buttons, {{id = "fs_delete", text = _("Delete word…"), callback = function()
            safeUI("delete confirmation", function()
                local owner = dialog
                local policy = require("flipside_popup_dismiss")
                -- Keep the live details panel painted underneath the modal.
                -- A second tap must not create another confirmation.
                if not UIManager:isWidgetShown(owner) or not policy.isTop(UIManager, owner) then return end
                local rect = owner.movable and owner.movable.dimen
                if not rect or not rect.x or not rect.y or not rect.w or not rect.h then return end
                local inset = math.max(2, math.floor(rect.w*.035))
                local safe = {x=rect.x+inset,y=rect.y+inset,w=rect.w-2*inset,h=rect.h-2*inset,
                    alternatives={{x=rect.x,y=rect.y,w=rect.w,h=rect.h}}}
                local confirmed = false
                local options = {
                    text = string.format(_("Delete '%s' from FlipSide?"), card.word),
                    ok_text = _("Delete"),
                    cancel_text = _("Cancel"),
                    dismissable = true, modal = true,
                    ok_callback = function()
                        if confirmed then return end
                        confirmed = true
                        -- Native ConfirmBox closes itself AFTER the callback.
                        -- Do not close its owner until the child is gone.
                        UIManager:nextTick(function()
                            safeUI("delete word", function()
                                if not UIManager:isWidgetShown(owner) or not policy.isTop(UIManager, owner) then return end
                                if removeWord(card.word) then UIManager:close(owner) end
                            end)
                        end)
                    end,
                }
                local confirmation = require("flipside_dialog_design").fitReviewConfirm(options, safe, true)
                if not confirmation then
                    -- Never display an oversized destructive confirmation.
                    local notice = InfoMessage:new{text=_("Not enough space to confirm deletion."),timeout=3}
                    notice._fs_explicit_owner=owner; notice.modal=true
                    showAuditWidget(notice)
                    return
                end
                confirmation._fs_explicit_owner = owner
                confirmation.modal = true
                showAuditWidget(confirmation)
            end)
        end}})
        dialog = wordDetailsDialog(card, buttons, list)
    end

    -- SortWidget is for rearranging items, not opening vocabulary entries.
    -- A normal Menu avoids its moving/checkbox state machine and uses the
    -- same native list presentation as the dashboard.
    local function selectedCount()
        local n = 0
        for _, checked in pairs(selected) do if checked then n = n + 1 end end
        return n
    end
    local function buildRows()
        local rows = {}
        for _, card in ipairs(cards) do
            local r = card.record or {}
            local total = tonumber(r.total) or 0
            rows[#rows + 1] = {
                text = card.word,
                mandatory = total > 0 and string.format("%d/%d", tonumber(r.correct) or 0, total) or nil,
                audit_card = card,
                checked_func = can_delete and function() return selected[card.word] == true end or nil,
            }
        end
        if #cards == 0 then
            -- Keep the category open even when resetting its last word moves
            -- that word to Not reviewed (or to another category).
            rows[#rows + 1] = {
                text = _("No words in this category."), select_enabled = false,
            }
        end
        if can_delete and selectedCount() > 0 then
            rows[#rows + 1] = {
                text = string.format("Delete selected (%d)…", selectedCount()),
                action = "delete_selected",
            }
        end
        return rows
    end
    local function updateList()
        if list and type(list.updateItems) == "function" then
            -- Menu:updateItems() preserves the page and clamps it when the
            -- number of pages shrinks, avoiding a jump back to page 1.
            local current_page = list.page or 1
            list.item_table = buildRows()
            local new_title = category_title .. "  ·  " .. #cards
            list.title = new_title
            if list.title_bar and type(list.title_bar.setTitle) == "function" then
                list.title_bar:setTitle(new_title, true)
            end
            list.page = current_page
            list:updateItems()
        end
    end
    active_category_refresh = function()
        if not list or not UIManager:isWidgetShown(list) then return end
        -- The dashboard replaces its bucket tables on refresh, so the category
        -- cannot keep using the old `cards` array after a deletion. Re-read
        -- the existing private word database and rebuild the displayed category.
        local ok, current_cards = pcall(readAllCards, DB)
        if not ok then
            warn("Could not refresh open Learning category:", current_cards)
            return
        end
        local remaining = {}
        local present = {}
        for _, current in ipairs(current_cards) do
            if quick_delete or current.category == kind then
                remaining[#remaining + 1] = current
                present[current.word] = true
            end
        end
        table.sort(remaining, function(a, b)
            return a.word:lower() < b.word:lower()
        end)
        cards = remaining
        for word in pairs(selected) do
            if not present[word] then selected[word] = nil end
        end
        updateList()
    end
    refreshCategoryAfterReset = function(card)
        local updated = state[card.word] or newRecord()
        local new_kind = classify(updated)
        card.record = updated
        card.category = new_kind
        if not quick_delete and new_kind ~= kind then
            -- This word no longer belongs to the open category. Keep the
            -- surrounding list, page, and selection of other words intact.
            for i = #cards, 1, -1 do
                if cards[i].word == card.word then
                    table.remove(cards, i)
                    break
                end
            end
            selected[card.word] = nil
        end
        updateList()
        -- Refresh counters behind this menu. Do not close/reopen that menu.
        if on_data_changed then on_data_changed() end
    end
    local function deleteSelected()
        local chosen = {}
        for word, checked in pairs(selected) do
            if checked then chosen[#chosen + 1] = word end
        end
        if #chosen == 0 then return end
        table.sort(chosen)
        showAuditWidget(ConfirmBox:new{
            text = string.format(_("Delete %d selected words?"), #chosen),
            ok_text = _("Delete"),
            ok_callback = function()
                safeUI("delete selected", function()
                    local removed = 0
                    for _, word in ipairs(chosen) do
                        if removeWord(word) then removed = removed + 1 end
                    end
                    if plugin and plugin.widget and type(plugin.widget.reloadItems) == "function" then
                        pcall(plugin.widget.reloadItems, plugin.widget)
                    end
                    showAuditWidget(InfoMessage:new{
                        text = string.format(_("Deleted %d of %d words."), removed, #chosen),
                    })
                    -- Keep this category and its current page open; the
                    -- deletion hooks update both visible lists on next tick.
                end)
            end,
        })
    end

    list = minimalMenu(category_title .. "  ·  " .. #cards, buildRows(),
        function(menu_widget, item)
            safeUI("category entry", function()
                if type(item) ~= "table" then return end
                if item.action == "delete_selected" then
                    deleteSelected()
                elseif item.audit_card then
                    if quick_delete then
                        local word = item.audit_card.word
                        selected[word] = not selected[word] or nil
                        updateList()
                    else
                        showDetails(item.audit_card)
                    end
                end
            end)
            return true
        end,
        function(menu_widget, item)
            if not can_delete or type(item) ~= "table" or not item.audit_card then
                return false
            end
            safeUI("category selection", function()
                local word = item.audit_card.word
                selected[word] = not selected[word] or nil
                updateList()
            end)
            return true
        end, not quick_delete and {
            category_progress = true,
            category_parent = dashboard,
            category_width = dashboard and dashboard._fs_panel and dashboard._fs_panel:getSize().w,
        } or nil)
    showAuditWidget(list)
end

local function showRules()
    local tips = {
        {text = "Learned", detail = "5 successful reviews on different days (20h apart), at least 8 reviews total, and 80% success overall or in the last 10 reviews."},
        {text = "Learning", detail = "Reviewed words that have not yet reached the Learned criteria."},
        {text = "Needs relearning", detail = "A previously learned word with 2 consecutive misses, or 3 misses in the last 5 attempts."},
        {text = "Difficult", detail = "At least 5 reviews with frequent misses."},
        {text = "Not reviewed", detail = "Words without recorded Learning Audit attempts."},
        {text = "Review rules", detail = "Skipped Practice cards do not count. Undo cancels the corresponding recorded attempt. Resetting Learning Audit history does not change Vocabulary Builder due dates or Activity Stats."},
    }
    local menu = minimalMenu("Learning categories", tips, function(_, item)
        if item and item.detail then minimalInfo(item.text .. "\n\n" .. item.detail) end
        return true
    end)
    showAuditWidget(menu)
end

-- A manual, two-way exchange using a NEW isolated format, independent of
-- any prior attempt. This menu never edits the stock Vocabulary Builder DB.
local function showManualSync(refresh_dashboard)
    local dlg
    local function closeDialog()
        if dlg then UIManager:close(dlg); dlg = nil end
    end
    local function showInstructions()
        local sections = {
            {
                text = "Transfer steps",
                detail = "1. Kindle: Export sync data.\n"
                    .. "2. Copy export.laex1 to Android as import.laex1.\n"
                    .. "3. Android: Preview & import, then Export sync data.\n"
                    .. "4. Copy Android export.laex1 to Kindle as import.laex1.\n"
                    .. "5. Kindle: Preview & import.",
            },
            {
                text = "File location",
                detail = "Place import.laex1 inside:\n"
                    .. "koreader/settings/learning_audit_manual_exchange_v1/\n\n"
                    .. "An export creates export.laex1 in the same directory.",
            },
            {
                text = "What sync includes",
                detail = "Dated answers, their recorded modes, Undo, reset markers "
                    .. "and archived flags. Imports go into a separate Learning Audit "
                    .. "SQLite database; they never replace Vocabulary Builder "
                    .. "words, schedules or due dates. Older undated totals are not transferred.",
            },
            {
                text = "Before syncing",
                detail = "Install this updated patch on both devices, correct both "
                    .. "device clocks and keep backups. Sync both devices before "
                    .. "resetting or deleting a word. Earlier abandoned sync formats "
                    .. "are not compatible with this exchange file.",
            },
        }
        local help = minimalMenu("Manual sync help", sections, function(_, item)
            if item and item.detail then minimalInfo(item.text .. "\n\n" .. item.detail) end
            return true
        end)
        showAuditWidget(help)
    end
    local function exportData()
        local activity=package.loaded["flipside_activity_stats_v7"]
        if type(activity)~="table" or type(activity.recoverCalendar)~="function"
                or activity.recoverCalendar(true)~=true then
            error("Calendar recovery incomplete; review-history export cancelled.")
        end
        if not replayJournal() then
            showAuditWidget(InfoMessage:new{
                text = "Export cancelled: pending local reviews could not be saved."})
            return
        end
        local folder, folder_err = syncEnsureFolder()
        if not folder then error(folder_err) end
        local events, err = syncCollect(nil, true)
        if not events then error(err) end
        table.sort(events, function(a, b) return a.event_key < b.event_key end)
        local content, ser_err = syncSerialize(events)
        if not content then error(ser_err) end
        local saved, save_err = syncWriteFile(SYNC_EXPORT, content)
        if not saved then error(save_err) end
        showAuditWidget(InfoMessage:new{
            text = string.format("Export complete: %d dated events.\n\n%s\n\n"
                .. "Transfer this file manually and rename it to import.laex1 on the other device.",
                #events, SYNC_EXPORT),
        })
    end
    local function importData()
        if not replayJournal() then
            showAuditWidget(InfoMessage:new{
                text = "Import cancelled: pending local reviews could not be saved."})
            return
        end
        local folder, folder_err = syncEnsureFolder()
        if not folder then error(folder_err) end
        local events, read_err, file_fingerprint = syncReadFile(SYNC_IMPORT)
        if not events then
            showAuditWidget(InfoMessage:new{
                text = "Cannot open import.laex1: " .. tostring(read_err)
                    .. "\n\nCopy the file into:\n" .. SYNC_DIR,
            })
            return
        end
        local preview, prev_err = syncPreview(events)
        if not preview then
            showAuditWidget(InfoMessage:new{text = "Import rejected: " .. tostring(prev_err)})
            return
        end
        if preview.new == 0 and preview.updated == 0 then
            showAuditWidget(InfoMessage:new{
                text = string.format("Already synchronized.\n%d events checked; no changes needed.",
                    preview.total),
            })
            return
        end
        showAuditWidget(ConfirmBox:new{
            text = string.format("PREVIEW - MANUAL SYNC\n\n"
                .. "Incoming events: %d\nNew events: %d\n"
                .. "Visibility / Undo updates: %d\nAlready known: %d\n\n"
                .. "Only the separate remote-sync database will change. "
                .. "The original local Learning Audit database and Vocabulary Builder "
                .. "will NOT be overwritten. A backup is required before import.\n\n"
                .. "Import these changes?",
                preview.total, preview.new, preview.updated, preview.existing),
            ok_text = "Import & merge",
            ok_callback = function()
                safeUI("manual sync confirmed import", function()
                    -- Re-validate the exact source after confirmation to avoid
                    -- importing a file swapped between Preview and Import.
                    local fresh, fresh_err, new_fingerprint = syncReadFile(SYNC_IMPORT)
                    if not fresh then error(fresh_err) end
                    if new_fingerprint ~= file_fingerprint then
                        error("import file changed since preview; please preview again")
                    end
                    local recheck, recheck_err = syncPreview(fresh)
                    if not recheck then error(recheck_err) end
                    if recheck.new ~= preview.new or recheck.updated ~= preview.updated
                        or recheck.total ~= preview.total then
                        error("import file changed since preview; please preview again")
                    end
                    -- Establish the schema and close all handles before backup.
                    local ready, open_err = withSyncDB(function(db) return true end)
                    if not ready then error(open_err) end
                    local backup, backup_err = syncBackupStore()
                    if not backup then error(backup_err) end
                    local ok, apply_err = syncApply(fresh)
                    if not ok then error(apply_err) end
                    rebuildAll()
                    if type(refresh_dashboard) == "function" then refresh_dashboard() end
                    showAuditWidget(InfoMessage:new{
                        text = string.format("Manual sync complete.\n"
                            .. "Imported %d new events; applied %d history updates.\n\n"
                            .. "Remote store backup:\n%s",
                            recheck.new, recheck.updated, backup),
                    })
                end)
            end,
        })
    end
    local function guarded(action, fn)
        local ok, err = pcall(fn)
        if not ok then
            warn("Manual sync / " .. action .. ":", err)
            showAuditWidget(InfoMessage:new{
                text = "Manual sync " .. action .. " failed:\n" .. tostring(err),
            })
        end
    end
    dlg = minimalMenu("Manual sync", {
        {text = "Export sync data", action = "export"},
        {text = "Preview & import", action = "import"},
        {text = "How manual sync works", action = "help"},
    }, function(_, item)
        if not item then return true end
        if item.action == "export" then guarded("export", exportData)
        elseif item.action == "import" then guarded("preview", importData)
        elseif item.action == "help" then showInstructions() end
        return true
    end)
    showAuditWidget(dlg)
end

-- CLOUD SYNC v1 -- Transport layer around the *existing* isolated audit merge.
-- The native KOReader Cloud storage plugin owns network access, credentials,
-- conditional HTTP upload and conflict retries. No custom HTTP requests, no
-- changes to the Vocabulary Builder DB or to the v2.7 local audit database.
-- The cloud file has its own basename and is not the manual import/export file.
local CLOUD_FILE = DIR .. "/learning_audit_cloud_exchange_v1.laex1"
local CLOUD_SETTINGS_PATH = DIR .. "/learning_audit_cloud_sync.lua"
local cloud_settings = LuaSettings:open(CLOUD_SETTINGS_PATH)
local cloud_sync_started

-- The KOReader PluginLoader wraps on* handlers in callable HandlerSandbox
-- tables. Checking type(onShowCloudStorageList) == "function" incorrectly
-- rejects a working cloud plugin; registered plugins may also live in a
-- different UI context (e.g. the file manager rather than ReaderUI).
-- Resolve the official cloud service without touching KOReader plugin files,
-- settings or cloud account credentials.
local cloud_service_adapter
local function cloudHandlerCallable(handler)
    if type(handler) == "function" then return true end
    if type(handler) ~= "table" then return false end
    local mt = getmetatable(handler)
    return type(mt) == "table" and type(mt.__call) == "function"
end

local function cloudUsable(cs)
    return cs and type(cs.sync) == "function"
        and cloudHandlerCallable(cs.onShowCloudStorageList)
        and type(cs.loadSettings) == "function"
        and type(cs.providers) == "table"
end

local function cloudGetPlugin(plugin)
    -- Preferred: use the fully initialized, enabled KOReader plugin.
    local cs = plugin and plugin.ui and plugin.ui.cloudstorage
    if cloudUsable(cs) then return cs end

    local loaded, loader = pcall(require, "pluginloader")
    if not loaded or type(loader) ~= "table" then
        return nil, "KOReader PluginLoader is not available."
    end
    if type(loader.getPluginInstance) == "function" then
        local ok, live = pcall(loader.getPluginInstance, loader, "cloudstorage")
        if ok and cloudUsable(live) then return live end
    end

    -- ReaderUI can have no cloudstorage property even if the service is
    -- enabled in the file manager. Make a small, detached transport adapter
    -- from the *already loaded and enabled* official plugin class instead of
    -- initializing a second plugin (which would register duplicate menus).
    if cloudUsable(cloud_service_adapter) then return cloud_service_adapter end
    for _, module in ipairs(loader.enabled_plugins or {}) do
        if module.name == "cloudstorage" and type(module.getProviders) == "function"
                and type(module.loadSettings) == "function"
                and type(module.path) == "string" then
            local adapter = setmetatable({path = module.path}, {__index = module})
            local ok, reason = pcall(function()
                adapter:getProviders()
                adapter:loadSettings()
                assert(type(adapter.servers) == "table", "No cloud accounts loaded")
            end)
            if ok and cloudUsable(adapter) then
                cloud_service_adapter = adapter
                return adapter
            end
            warn("Could not access enabled Cloud storage service:", reason)
        end
    end
    return nil, "Cloud storage service could not be accessed. Check the KOReader plugin manager."
end

-- Optional explicit folder is used only by Calendar; the default remains
-- the Statistics folder. Credentials are always resolved from KOReader.
local function cloudServer(plugin, folder_override, use_override)
    local cs, issue = cloudGetPlugin(plugin)
    if not cs then return nil, nil, issue end
    local selection = use_override and folder_override or cloud_settings:readSetting("selected_folder")
    if type(selection) ~= "table" or type(selection.type) ~= "string"
        or type(selection.url) ~= "string" then
        return cs, nil, "Choose a cloud folder first on this device."
    end
    -- Read the credentials only from the existing KOReader Cloud storage
    -- configuration. Never duplicate or export passwords in our patch files.
    if type(cs.loadSettings) == "function" then cs:loadSettings() end
    for _, server in ipairs(cs.servers or {}) do
        if server.type == selection.type
            and tostring(server.address or "") == tostring(selection.address or "")
            and tostring(server.username or "") == tostring(selection.username or "") then
            local configured = {}
            for k, v in pairs(server) do configured[k] = v end
            configured.url = selection.url
            return cs, configured
        end
    end
    return cs, nil, "Cloud account is no longer configured. Choose its folder again."
end

local function cloudMakeSnapshot(destination)
    local activity = package.loaded["flipside_activity_stats_v7"]
    if type(activity) ~= "table" or type(activity.recoverCalendar) ~= "function"
            or activity.recoverCalendar(true) ~= true then
        return nil, "Calendar recovery incomplete; review-history upload cancelled."
    end
    if not replayJournal() then
        return nil, "Pending local review entries could not be persisted."
    end
    local events, err = syncCollect(nil, true)
    if not events then return nil, err end
    table.sort(events, function(a, b) return a.event_key < b.event_key end)
    local data, serialize_err = syncSerialize(events)
    if not data then return nil, serialize_err end
    local written, write_err = syncWriteFile(destination, data)
    if not written then return nil, write_err end
    return #events
end

local function cloudMergeDownloaded(incoming)
    -- Cloud storage uses HTTP 404 to mean the first device has no cloud file.
    -- Its native service will simply upload our snapshot in that case.
    local f = io.open(incoming, "rb")
    if not f then return 0, 0 end
    f:close()
    local events, err = syncReadFile(incoming)
    if not events then return nil, nil, "Cloud data rejected: " .. tostring(err) end
    local preview, preview_err = syncPreview(events)
    if not preview then return nil, nil, "Cloud merge rejected: " .. tostring(preview_err) end
    if preview.new == 0 and preview.updated == 0 then return 0, 0 end

    local folder, folder_err = syncEnsureFolder()
    if not folder then return nil, nil, folder_err end
    -- Do not touch even the separate import store unless a verified on-disk
    -- backup has been created. An import never touches the local v2.7 database.
    local ready, store_err = withSyncDB(function(_) return true end)
    if not ready then return nil, nil, store_err end
    local backup, backup_err = syncBackupStore()
    if not backup then return nil, nil, backup_err end
    local applied, apply_err = syncApply(events)
    if not applied then return nil, nil, apply_err end
    rebuildAll()
    return preview.new, preview.updated
end

-- KOReader's native Cloud:sync passes *only the downloaded filename* to
-- its merge callback, not the HTTP status. WebDAV and Dropbox both create
-- the destination file BEFORE performing a GET; on HTTP 404 the destination
-- therefore often contains a 404 HTML/JSON body. Checking if the file exists
-- mistakenly treats that error body as valid review data.
--
-- Use KOReader's EXISTING cloud provider and credentials with a tiny guarded
-- download/merge/upload transaction. We never replace or patch the native
-- Cloud storage plugin, and we distinguish HTTP 404 from HTTP 200 before
-- even parsing a remote file. A malformed HTTP 200 is rejected without upload.
-- Retain KOReader's ETag collision handling with a bounded retry loop.
local function cloudSyncNow(plugin, refresh_dashboard, silent, completion)
    pcall(function() require("lib.sync.flipside_study_clock_sync").note("statistics_sync_begin") end)
    -- One-shot callback: the coordinator only advances when upload has
    -- actually finished, never merely when the provider was started.
    local completion_called = false
    local function complete(ok, detail)
        if completion_called then return end
        completion_called = true
        pcall(function()
            require("lib.sync.flipside_study_clock_sync").note(ok and "statistics_stage_complete" or "statistics_stage_failed")
        end)
        if completion then
            local success, reason = pcall(completion, ok, detail)
            if not success then warn("Cloud sync completion callback:", reason) end
        end
    end
    local cs, server, server_err = cloudServer(plugin)
    if not server then
        if not silent then
            showAuditWidget(InfoMessage:new{text=server_err or "Cloud storage is unavailable."})
        end
        complete(false, server_err or "Cloud storage is unavailable")
        return false
    end
    local provider = cs.providers and cs.providers[server.type]
    if not provider or type(provider.run) ~= "function"
        or type(provider.downloadFile) ~= "function"
        or type(provider.uploadFile) ~= "function" then
        if not silent then showAuditWidget(InfoMessage:new{
            text="This cloud account does not support review-history synchronization."
        }) end
        complete(false, "Provider does not support Learning Analysis cloud sync")
        return false
    end
    local started_at = os.time()
    if cloud_sync_started and started_at - cloud_sync_started < 120 then
        if not silent then showAuditWidget(InfoMessage:new{
            text="Cloud sync is already in progress."
        }) end
        complete(false, "Learning Analysis cloud sync already in progress")
        return false
    end
    local count, err = cloudMakeSnapshot(CLOUD_FILE)
    if not count then
        if not silent then showAuditWidget(InfoMessage:new{
            text="Cloud sync cancelled: " .. tostring(err)
        }) end
        complete(false, "Could not prepare Learning Analysis: " .. tostring(err))
        return false
    end
    cloud_sync_started = started_at
    local incoming_path = CLOUD_FILE .. ".temp"
    local basename = CLOUD_FILE:match("([^/]+)$")

    local function reportFailure(msg)
        cloud_sync_started = nil
        os.remove(incoming_path)
        warn("Learning Audit cloud sync:", msg)
        complete(false, tostring(msg))
        if not silent then showAuditWidget(InfoMessage:new{
            text="Cloud sync stopped safely: " .. tostring(msg),
        }) end
    end

    local function perform(provider)
        -- The official Cloud:sync does exactly this setup. Providers retain
        -- the KOReader account data, including any existing authentication.
        provider.base = util.tableDeepCopy(server)
        local imported, changed = 0, 0
        for attempt = 1, 4 do
            os.remove(incoming_path)
            local code, etag = provider.downloadFile(
                server.url:gsub("/+$", "") .. "/" .. basename, incoming_path)
            local missing = code == 404 or (server.type == "ftp" and code == 550)
            if server.type == "dropbox" and code == 409 then
                local f = io.open(incoming_path, "rb")
                local body = f and f:read(8192) or ""
                if f then f:close() end
                missing = body:match('"error_summary"%s*:%s*"path/not_found') ~= nil
            end
            if code ~= 200 and not missing then
                return false, "Download failed (HTTP " .. tostring(code)
                    .. "). Check the cloud account and folder."
            end
            if code == 200 then
                -- Both sides contain the exact same verified history: avoid
                -- re-importing SQL rows and uploading the same file.
                -- Download can yield to timers/reviews. Refresh before the
                -- equality shortcut so it cannot acknowledge a stale snapshot.
                local current, current_err = cloudMakeSnapshot(CLOUD_FILE)
                if not current then return false, tostring(current_err) end
                local same = require("lib.sync.flipside_sync_utils").sameFile(
                    incoming_path, CLOUD_FILE)
                if same then
                    os.remove(incoming_path)
                    return true, imported, changed
                end
                local incoming_file = io.open(incoming_path, "rb")
                if not incoming_file then
                    return false, "Cloud returned HTTP 200 without a downloaded file."
                end
                local size = incoming_file:seek("end")
                incoming_file:close()
                if not size or size == 0 then
                    return false, "Cloud returned an empty review-history file."
                end
                -- A 200 response MUST be a complete, checksummed .laex1.
                -- Never turn an invalid remote file into an empty snapshot.
                local added, updated, merge_err = cloudMergeDownloaded(incoming_path)
                if added == nil then
                    return false, tostring(merge_err)
                end
                imported = imported + added
                changed = changed + updated
            end
            os.remove(incoming_path)
            -- Rebuild from BOTH stores only after a verified merge, including
            -- on retry after ETag 412. Never upload a partially built file.
            local fresh, snapshot_err = cloudMakeSnapshot(CLOUD_FILE)
            if not fresh then return false, tostring(snapshot_err) end
            local upload_code = provider.uploadFile(
                server.url, CLOUD_FILE, etag, true)
            if type(upload_code) == "number"
                and upload_code >= 200 and upload_code < 300 then
                return true, imported, changed
            end
            if upload_code ~= 412 then
                return false, "Upload failed (HTTP " .. tostring(upload_code) .. ")."
            end
            -- HTTP 412: another device uploaded meanwhile; download again
            -- and merge its latest events before retrying.
        end
        return false, "The cloud file changed repeatedly. Please retry synchronization."
    end

    local function executeTransfer()
        -- Keep I/O outside the current input handler, as KOReader itself does.
        require("lib.sync.flipside_sync_utils").runTransfer(provider,function(provider)
            local ok, success, added, updated = pcall(function()
                local succeeded, new_count, changed_count = perform(provider)
                if succeeded then
                    local clock = require("lib.sync.flipside_study_clock_sync")
                    clock.note("review_history_complete")
                    assert(clock.sync(provider, server) == true, "Study clock sync incomplete")
                else
                    pcall(function() require("lib.sync.flipside_study_clock_sync").note("review_history_failed") end)
                end
                return succeeded, new_count, changed_count
            end)
            if not ok then
                reportFailure(success)
                return
            end
            if not success then
                reportFailure(added)
                return
            end
            cloud_sync_started = nil
            os.remove(incoming_path)
            complete(true, string.format("%d new, %d updated", added, updated))
            if (added > 0 or updated > 0) and refresh_dashboard then
                local refreshed, refresh_err = pcall(refresh_dashboard)
                if not refreshed then warn("Cloud sync dashboard refresh:", refresh_err) end
            end
            if not silent then showAuditWidget(InfoMessage:new{
                text=string.format(
                    "Learning Audit synchronized.\nNew reviews: %d\nUpdated review flags: %d",
                    added, updated),
                timeout=4,
            }) end
        end,reportFailure)
    end
    local ok, call_err = pcall(function()
        -- Provider.run handles the KOReader network manager (including
        -- Wi-Fi availability) and Dropbox token renewal when relevant.
        provider.base = util.tableDeepCopy(server)
        provider.run(executeTransfer)
    end)
    if not ok then
        reportFailure(call_err)
        return false
    end
    -- Started or queued; the actual result is reported by executeTransfer.
    return true
end
local function showCloudSync(plugin, refresh_dashboard)
    local dialog
    local function close()
        if dialog then UIManager:close(dialog); dialog = nil end
    end
    local function chooseFolder()
        local cs, err = cloudGetPlugin(plugin)
        if not cs then
            showAuditWidget(InfoMessage:new{text=err}); return
        end
        close()
        cs:onShowCloudStorageList(function(chosen)
            if type(chosen) ~= "table" or type(chosen.url) ~= "string" then
                showAuditWidget(InfoMessage:new{text="No cloud folder selected."})
                return
            end
            -- Keep only a reference to a KOReader-configured cloud account.
            -- No password or token is copied to Learning Audit settings.
            cloud_settings:saveSetting("selected_folder", {
                type=chosen.type, name=chosen.name, address=chosen.address,
                username=chosen.username, url=chosen.url,
            })
            cloud_settings:flush()
            showAuditWidget(InfoMessage:new{
                text="Cloud folder saved. Choose the same folder on the other device. "
                    .. "Then use Sync now to transfer your Learning Audit history."
            })
        end)
    end
    local auto = cloud_settings:readSetting("sync_on_open", true) ~= false
    local _, selected, note = cloudServer(plugin)
    local function cloudItems()
        return {
            {text = "STATUS", select_enabled = false},
            {text = "Cloud folder", mandatory = selected and "Configured" or "Not set", action = "status"},
            {text = "Sync now", action = "sync"},
            {text = "Choose cloud folder", action = "folder"},
            {text = "Auto-sync on opening", mandatory = auto and "On" or "Off", action = "auto"},
        }
    end
    dialog = minimalMenu("Cloud sync", cloudItems(), function(_, item)
        if not item or not item.action then return true end
        safeUI("cloud sync menu", function()
            if item.action == "sync" then
                close()
                cloudSyncNow(plugin, refresh_dashboard, false)
            elseif item.action == "folder" then
                chooseFolder()
            elseif item.action == "status" then
                minimalInfo(selected and ("Selected folder:\n" .. tostring(selected.url))
                    or (note or "No cloud folder selected."))
            elseif item.action == "auto" then
                auto = not auto
                cloud_settings:saveSetting("sync_on_open", auto)
                cloud_settings:flush()
                dialog.item_table = cloudItems()
                dialog:updateItems()
            end
        end)
        return true
    end)
    showAuditWidget(dialog)
end

showDashboard = function(plugin, DB, navigation)
    local ok, cards = pcall(readAllCards, DB)
    if not ok then
        warn("Could not read vocabulary:", cards)
        showAuditWidget(InfoMessage:new{text = _("Cannot read Vocabulary Builder words.")})
        return
    end
    -- Buckets are always keyed by category, independent of presentation order.
    local buckets = {}
    for key in pairs(categories) do buckets[key] = {} end
    for _, card in ipairs(cards) do
        if buckets[card.category] then
            buckets[card.category][#buckets[card.category] + 1] = card
        end
    end
    for _, list in pairs(buckets) do
        table.sort(list, function(a, b) return a.word:lower() < b.word:lower() end)
    end

    local function dashboardItems()
        local rows = {}
        for _, key in ipairs(CATEGORY_ORDER) do
            rows[#rows + 1] = {
                text = orderLabel(key),
                mandatory = tostring(#buckets[key]),
                category = key,
            }
        end
        return rows
    end
    local screen
    local function refreshDashboardCounters()
        -- The parent dashboard stays alive behind the current category.
        -- Rebuild its counters in place, so Back shows accurate totals.
        local current_ok, updated_cards = pcall(readAllCards, DB)
        if not current_ok then
            warn("Could not refresh category counts:", updated_cards)
            return
        end
        for key in pairs(buckets) do buckets[key] = {} end
        for _, updated_card in ipairs(updated_cards) do
            local bucket = buckets[updated_card.category]
            if bucket then bucket[#bucket + 1] = updated_card end
        end
        for _, bucket in pairs(buckets) do
            table.sort(bucket, function(a, b)
                return a.word:lower() < b.word:lower()
            end)
        end
        if screen and type(screen.updateItems) == "function" then
            local current_page = screen.page or 1
            screen.item_table = dashboardItems()
            screen.page = current_page
            screen:updateItems()
        end
    end
    local prior_dashboard, prior_refresh = active_dashboard, active_dashboard_refresh
    local menu_navigation = {learning_grid=true, fixed_rect=navigation and navigation.fixed_rect,
        on_close=navigation and function()
            if active_dashboard == screen then
                active_dashboard, active_dashboard_refresh = prior_dashboard, prior_refresh
            end
            navigation.on_close()
        end}
    active_dashboard_refresh = refreshDashboardCounters
    screen = minimalMenu(_("CARD STATUS"), dashboardItems(),
        function(menu_widget, item)
            safeUI("dashboard category", function()
                if type(item) ~= "table" or item.select_enabled == false
                    or not item.category then return end
                local bucket = buckets[item.category]
                -- Both populated and empty categories share the same exact
                -- dashboard ownership and regional transition policy.
                showCategory(plugin, DB, item.category, bucket, screen, refreshDashboardCounters)
            end)
            return true
        end, nil, menu_navigation)
    active_dashboard = screen
    showAuditWidget(screen)
    -- Cloud transfers are now triggered explicitly in Appearance > Sync settings
    -- or from the single Sync all action. Opening statistics does not start I/O.

end

-- Hooking is intentionally limited to real Vocabulary Builder DB operations.
-- No direct interception of the Flashcards UI or their gesture handlers.
local pending = setmetatable({}, {__mode = "k"})
-- Flashcards explicitly mark the current answer phase for the duration of a
-- synchronous committed review. Native list reviews remain unidentified.
local activeAnswerModes = {}
local function markAnswerMode(word, mode, event_key)
    if trimWord(word) then
        local key = event_key or nextKey(true)
        activeAnswerModes[word] = {mode=normalizeReviewMode(mode), key=key}
        return key
    end
end
local function clearAnswerMode(word)
    if trimWord(word) then activeAnswerModes[word] = nil end
end
-- A single Undo must affect both the Learning Audit history and the optional
-- Activity Stats recorder. In particular, Flashcards v2.4.2 restored the stock
-- SQLite row directly, bypassing VocabItemWidget:undo and this patch's hooks.
-- Explicitly expose a small bridge so Flashcards can report that restoration.
local suppressStatsAuditUndo = false
local statsUndoOriginal
local statsUndoWrapper
local function wrapStatsUndo()
    local bridge = package.loaded["flipside_stats_bridge"]
    if type(bridge) ~= "table" or type(bridge.undoReview) ~= "function" then return end
    -- Re-wrap safely if Stats replaced its function after Learning Audit loaded.
    if bridge.undoReview == statsUndoWrapper then return end
    local original = bridge.undoReview
    statsUndoOriginal = original
    statsUndoWrapper = function(word, stamp, identity, ...)
        local results = {original(word, stamp, identity, ...)}
        -- External callers of Stats.undoReview still correct Learning Audit.
        -- Our own bridge sets the guard to avoid undoing two matching events.
        if not suppressStatsAuditUndo and results[1] ~= false and results[1] ~= nil then
            local reverted = undoAttempt(word, stamp, identity)
            if not reverted then
                warn("Stats Undo did not find a matching Learning Audit event:", word, stamp)
            end
        end
        return unpack(results)
    end
    bridge.undoReview = statsUndoWrapper
    bridge._learning_audit_undo_wrapped = true
end
wrapStatsUndo()

local function notifyBothUndoHistories(word, stamped, identity)
    -- Undo affects only a committed attempt. We do not accept an absent stamp
    -- because guessing would accidentally remove an older review.
    if not trimWord(word) or not tonumber(stamped) then
        return false, "missing word or committed timestamp"
    end
    if identity ~= nil and (type(identity) ~= "string" or not identity:match("^review%-v1:[%w:%-]+$")) then
        return false, "invalid exact review identity"
    end
    local corrected = undoAttempt(word, stamped, identity)
    if identity and corrected ~= true then
        -- The activity-only copy can survive an Audit write failure. Recover
        -- that verified answer before retrying, without guessing a rating.
        local activity = package.loaded["flipside_activity_stats_v7"]
        if activity and type(activity.recoverCalendar)=="function" then
            local ok, saved = pcall(activity.recoverCalendar, true)
            if ok and saved == true then corrected = undoAttempt(word, stamped, identity) end
        end
        if corrected ~= true then return false, "Exact review Undo is pending" end
    end
    -- The user may still have an older Vocabulary Builder Activity Stats patch
    -- installed. That patch can overwrite vocabulary_builder_stats (v7 -> v6)
    -- after FlipSide loads. Never trust that shared bridge for FlipSide Undo:
    -- the dedicated v7 snapshot keeps the same database and idempotent Undo
    -- marker even if other patches replace shared functions later.
    local stats = package.loaded["flipside_activity_stats_v7"]
    if type(stats) ~= "table" or type(stats.undoReview) ~= "function" then
        return false, "FlipSide Activity Stats v7 handler is unavailable"
    end
    local called, result, detail = pcall(stats.undoReview, word, stamped, identity)
    local stats_ok = called and result == true
    if stats_ok and type(stats.flush) == "function" then
        local flushed, saved = pcall(stats.flush)
        stats_ok = flushed and saved == true
        if not stats_ok then
            detail = flushed and "v7 Activity Stats event queue is not empty"
                or tostring(saved)
        end
    end
    if not stats_ok then
        warn("FlipSide Activity Stats v7 Undo failed:", word, stamped,
            called and tostring(detail or result) or tostring(result))
    end
    if corrected == nil or not stats_ok then
        return false, corrected == nil and "Learning Analysis SQLite Undo unavailable"
            or "FlipSide Activity Stats v7 Undo could not be verified"
    end
    -- A false return means the attempt was never registered in Learning Audit
    -- (e.g. it predates the patch); it can still exist in Stats and is handled.
    return true
end

local auditBridge = package.loaded["flipside_learning_audit_bridge"]
if type(auditBridge) ~= "table" then auditBridge = {} end
auditBridge.undoReview = notifyBothUndoHistories
-- Stable private bridge: outside patches must not replace FlipSide's
-- verified Undo/accuracy handler by reusing the generic module name.
package.loaded["flipside_learning_audit_undo_v2"] = {
    undoReview = notifyBothUndoHistories,
}
auditBridge.beginReviewMode = markAnswerMode
auditBridge.endReviewMode = clearAnswerMode
auditBridge.confirmCommittedReview = confirmCommittedReview
-- Shared, read-only entry point. Both the Learning analysis menu and the
-- Flashcards shortcut display the SAME cached review events and filters.
-- Safe to call from native menus, from a flashcard, or from a Dispatcher gesture.
auditBridge.showReviewAccuracy = function()
    if auditBridge.recordStreakScheduleSnapshot then
        auditBridge.recordStreakScheduleSnapshot()
    end
    -- Keep errors inside the audit plugin, and propagate failure to callers.
    -- The pop-up and all filters use exactly the same verified cached data as
    -- Learning analysis > Review accuracy.
    return safeUI("Review accuracy shortcut", function()
        showAccuracyStats(nil)
    end)
end
-- Only the FlipSide footer-chart shortcut asks for this scoped label.
-- The underlying sentence filter, totals, review history and menu layout are
-- identical to Review accuracy; no changes to Learning analysis are needed.
auditBridge.showFlashcardsReviewAccuracy = function()
    if auditBridge.recordStreakScheduleSnapshot then
        auditBridge.recordStreakScheduleSnapshot()
    end
    return safeUI("Flashcards footer review accuracy", function()
        showAccuracyStats(nil, true)
    end)
end
-- Open the exact same native review schedule already displayed by the
-- Learning Audit statistics menu. This is read-only: neither the review
-- database nor the scheduling algorithm is modified by the shortcut.
auditBridge.showReviewSchedule = function()
    return safeUI("Review schedule shortcut", function()
        showExactSchedule(readTodaySchedule())
    end)
end
-- Read-only card overlay. Use the same in-memory merged records and classifier
-- as readAllCards, keyed by the actual flashcard, not the AI display spelling.
auditBridge.showCompactWordDetails = function(word, owner, review_mode)
    if type(word)~="string" or word=="" or not owner then return nil end
    local policy=require("flipside_popup_dismiss")
    if not UIManager:isWidgetShown(owner) or not policy.isTop(UIManager,owner) then return nil end
    -- Reuse the meaning viewer's selected, clipped template interior,
    -- not the variable height of the current definition.
    local screen=Device.screen:getSize()
    local sw,sh=screen.w,screen.h
    local margin=math.max(2,math.floor(math.min(sw,sh)*.02+.5))
    local frame=owner._fs_word_statistics_frame
    local left,right,top,bottom=margin,sw-margin,margin,sh-margin
    local center_x,center_y=sw/2,sh/2
    if frame then
        if type(frame.x)~="number" or type(frame.y)~="number"
                or type(frame.w)~="number" or type(frame.h)~="number"
                or frame.w<=0 or frame.h<=0 then return nil end
        left=math.max(0,math.ceil(frame.x)); right=math.min(sw,math.floor(frame.x+frame.w))
        top=math.max(0,math.ceil(frame.y)); bottom=math.min(sh,math.floor(frame.y+frame.h))
        center_x,center_y=(left+right)/2,(top+bottom)/2
    else
        -- Center on screen, reducing height symmetrically to protect controls.
        local api=package.loaded.flipside_flashcards_menu_api
        if api and type(api.getMenuSafeBounds)=="function" then
            local ok,band=pcall(api.getMenuSafeBounds)
            if ok and band and type(band.y)=="number" and type(band.h)=="number" then
                top=math.max(top,math.ceil(band.y)+margin)
                bottom=math.min(bottom,math.floor(band.y+band.h)-margin)
            end
        end
        -- An exceptionally displaced band cannot contain screen center.
        -- Prefer containment over covering controls in that case.
        if center_y<=top or center_y>=bottom then center_y=(top+bottom)/2 end
    end
    local available=math.floor(2*math.min(center_y-top,bottom-center_y))
    local available_w=math.floor(2*math.min(center_x-left,right-center_x))
    if available<=0 or available_w<=0 then return nil end
    -- Preserve the reference proportions and measured font fitting; shrink
    -- the shell only as needed. Include the dots in the measured envelope.
    local w=math.min(math.floor(sw*614/709+.5),available_w,math.floor(available*614/378))
    local body_h,footer_h,h
    while w>0 do
        body_h=math.floor(w*334/614+.5)
        footer_h=math.max(1,math.floor(w*44/614+.5))
        h=body_h+footer_h
        if h<=available then break end
        w=w-1
    end
    if w<1 or h<1 then return nil end
    local rect={x=math.floor(center_x-w/2),y=math.floor(center_y-h/2),w=w,h=h,
        footer_h=footer_h,grid_max_h=available,center_y=center_y}
    local child
    safeUI("compact word details",function()
        local strategy=type(review_mode)=="table" and review_mode.strategy or nil
        local mode=normalizeReviewMode(type(review_mode)=="table" and review_mode.mode or review_mode)
        if strategy=="adaptive" or mode:match("^adaptive_") then mode="adaptive" end
        local labels={meaning="Meaning Recall",contextual="Contextual Retrieval",sentence="Sentence Card",adaptive="Adaptive"}
        -- One merged, visible snapshot for every page. Switching pages never
        -- calls the review provider, changes the scheduler, or writes state.
        local events,err=syncCollect(word,true)
        if not events then warn("Compact word history unavailable",err);return end
        local records={meaning=newRecord(),contextual=newRecord(),sentence=newRecord(),adaptive=newRecord(),unknown=newRecord()}
        for _,ev in ipairs(events) do
            if syncIsVisible(ev) then
                local key=normalizeReviewMode(ev.review_mode)
                if key:match("^adaptive_") then key="adaptive" end
                updateRecord(records[key],ev.review_time,ev.got==1)
            end
        end
        local pages={}
        local function addPage(key,active)
            local label=labels[key] or "Unclassified"
            if active and strategy=="off" and key=="unknown" then
                -- Off and older untagged answers share the same stored tag.
                label="Original / unknown"
            end
            local record=records[key]
            pages[#pages+1]={word=word,record=record,category=classify(record),model_label=label}
        end
        addPage(mode,true) -- always open on the current presentation
        for _,key in ipairs{"meaning","contextual","sentence","adaptive"} do
            if key~=mode and records[key].total>0 then addPage(key,false) end
        end
        -- Stable column order, independent of which presentation opened the
        -- dialog. Only compare concrete modes with real visible answers.
        local comparison={}
        for _,key in ipairs{"meaning","contextual","sentence","adaptive"} do
            if records[key].total>0 then
                comparison[#comparison+1]={key=key,label=labels[key],record=records[key]}
            end
        end
        if #comparison>=2 then
            pages[#pages+1]={word=word,comparison=comparison}
        end
        -- Untagged history is not evidence of any particular historical mode.
        -- Preserve it in the existing aggregate statistics, not this selector.
        child=wordDetailsDialog(pages[1],{},owner,rect,pages)
        if not child then warn("Compact word details cannot fit standard screen envelope") end
    end)
    return child
end
-- Public read-only bridge for CRAM's seven-day recurring-error selection.
-- Use the SAME merged/visible dated events as Learning Analysis (local +
-- imported/synced, with Undo/reset/archive flags), not a second SQL reader
-- that silently ignores imported history. No SRS update occurs here.
auditBridge.getRecentCramErrors = function(days, minimum_errors, limit)
    days = math.max(1, math.min(30, math.floor(tonumber(days) or 7)))
    minimum_errors = math.max(1, math.min(20, math.floor(tonumber(minimum_errors) or 2)))
    limit = math.max(1, math.min(200, math.floor(tonumber(limit) or 40)))
    local cutoff = os.time() - days * 86400
    local events, err = syncCollect(nil, true)
    local partial = false
    if not events then
        -- Imported events may be temporarily unreadable (e.g. storage
        -- permission failure). Still use safe local history, but tell the UI
        -- that the historical count is only partial, never silently complete.
        events, err = syncCollect(nil, false)
        partial = events ~= nil
    end
    if not events then return nil, nil, tostring(err or "Learning Analysis unavailable") end
    local counts, last_seen = {}, {}
    local reviews, errors = 0, 0
    for _, event in ipairs(events) do
        local when = tonumber(event.review_time)
        local word = event.word
        if type(word) == "string" and word ~= ""
                and when and when >= cutoff and when <= os.time()
                and syncIsVisible(event) and not archived[word]
                and not legacy_hidden[word] then
            reviews = reviews + 1
            if tonumber(event.got) == 0 then
                errors = errors + 1
                counts[word] = (counts[word] or 0) + 1
                last_seen[word] = math.max(last_seen[word] or 0, when)
            end
        end
    end
    local ranked = {}
    for word, count in pairs(counts) do
        if count >= minimum_errors then
            ranked[#ranked + 1] = {word = word, count = count,
                last = last_seen[word] or 0}
        end
    end
    table.sort(ranked, function(a,b)
        if a.count ~= b.count then return a.count > b.count end
        if a.last ~= b.last then return a.last > b.last end
        return a.word < b.word
    end)
    local result = {}
    for i = 1, math.min(limit, #ranked) do result[i] = ranked[i].word end
    return result, {
        dated_reviews = reviews,
        error_attempts = errors,
        recurring_total = #ranked,
        selected = #result,
        partial = partial,
        days = days,
        minimum_errors = minimum_errors,
        -- Legacy undated totals are intentionally NOT assumed to be recent.
    }
end

package.loaded["flipside_learning_audit_bridge"] = auditBridge

-- A read-only SRS study calendar over the Activity Stats patch's existing days.
-- No data migration is needed or performed. We record only lightweight daily
-- due-schedule observations in separate LuaSettings to classify future missed
-- and genuine no-review days. Unknown historical days remain unknown.
-- The statement separator is crucial: otherwise Lua treats the preceding
-- auditBridge table as a callable value when it sees this IIFE.
;(function()
    local activity_file = DIR .. "/vocabulary_builder_activity.sqlite3"
    local native_file = DIR .. "/vocabulary_builder.sqlite3"
    local checkpoints = LuaSettings:open(DIR .. "/vocabulary_builder_streak_observations.lua")
    local calendar = { view = "Month", date = os.time(), dialog = nil }
    local function dateKey(ts) return os.date("%Y-%m-%d", ts) end
    local function dayAt(y, m, d)
        return os.time{year=y, month=m, day=d, hour=12, min=0, sec=0}
    end
    local function moveDays(ts, delta)
        local t = os.date("*t", ts)
        return dayAt(t.year, t.month, t.day + delta)
    end
    local function monthLength(y, m)
        return tonumber(os.date("%d", dayAt(y, m+1, 0))) or 30
    end
    local function mondayOrSundayWeek(ts)
        -- Weekly UI is Monday-first; the monthly grid remains Sunday-first.
        local dt = os.date("*t", ts)
        return dayAt(dt.year, dt.month, dt.day - ((dt.wday + 5) % 7))
    end
    local function sqlRead(path, query)
        if lfs.attributes(path, "mode") ~= "file" then return nil end
        local db, result
        local ok, err = pcall(function()
            db = SQ3.open(path, "ro")
            db:exec("PRAGMA busy_timeout=500;")
            result = sqlRows(db, query)
        end)
        if db then pcall(db.close, db) end
        if not ok then warn("Streak calendar read failed:", err); return nil end
        return result
    end
    -- Streak evidence model v2.14.21:
    -- Studied   = confirmed rated review/day in Activity Stats (Undo-aware).
    -- Missed    = an observed outstanding review on a finished day, or an
    --             overdue review independently verified after an earlier due forecast.
    -- Rest      = no pending reviews near the day's close OR a still-valid
    --             forecast of a gap before the next due date.
    -- Unknown   = insufficient evidence; never a fabricated missed day.
    -- Forecasts are invalidated by review, addition, cloud sync, or a
    -- conflicting later observation. Activity data and SRS due times remain
    -- in the same original stores; no rewriting of review history.
    local function saveObservationRecords(records)
        checkpoints:saveSetting("observations", records)
        checkpoints:flush()
    end
    local function snapshotNow()
        if lfs.attributes(native_file, "mode") ~= "file" then return end
        local now = os.time()
        local t = os.date("*t", now)
        local midnight = os.time{year=t.year, month=t.month, day=t.day+1,
            hour=0, min=0, sec=0}
        local rows = sqlRead(native_file,
            "SELECT COUNT(*) AS n, MIN(due_time) AS oldest FROM vocabulary WHERE "
            .. "due_time IS NOT NULL AND due_time < " .. midnight .. ";")
        local count = rows and rows.n and tonumber(rows.n[1])
        if not count then return end
        local oldest = rows.oldest and tonumber(rows.oldest[1])
        local upcoming = sqlRead(native_file,
            "SELECT MIN(due_time) AS first_due FROM vocabulary WHERE due_time >= "
            .. midnight .. ";")
        local first_due = upcoming and upcoming.first_due
            and tonumber(upcoming.first_due[1])
        local records = checkpoints:readSetting("observations", {})
        if type(records) ~= "table" then records = {} end
        local key = dateKey(now)
        local prev = type(records[key]) == "table" and records[key] or {}
        -- "due" is the MAX seen on this date, not the current total. This
        -- remembers a morning obligation even if later cleared by an answer.
        local max_due = math.max(tonumber(prev.due) or 0, count)
        local oldest_due = tonumber(prev.oldest_due)
        if oldest and (not oldest_due or oldest < oldest_due) then
            oldest_due = oldest
        end
        records[key] = {
            due = max_due,
            -- This is the count *after* the latest review/sync. If it is
            -- zero, the day may legitimately forecast a gap even when it had
            -- due cards earlier (due>0 is still retained for Missed checks).
            remaining_due = count,
            oldest_due = oldest_due,
            -- A zero observed at 23:xx establishes a rest day only if NO
            -- outstanding review was previously observed on that date.
            late_zero = (prev.late_zero == true or (count == 0 and t.hour == 23))
                and max_due == 0,
            first_future_due = count == 0 and first_due or nil,
            seen_at = now,
        }
        saveObservationRecords(records)
    end
    local function validKey(key)
        if type(key) ~= "string" or not key:match("^%d%d%d%d%-%d%d%-%d%d$") then
            return false
        end
        local y,m,d=key:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
        y,m,d=tonumber(y),tonumber(m),tonumber(d)
        return y and y>=2000 and y<=2200 and m>=1 and m<=12
            and d>=1 and d<=monthLength(y,m)
    end
    local function prepareForecasts(history)
        if history._prepared then return end
        history._prepared=true
        history.forecast_rest={}
        history.forecast_missed={}
        local today=dateKey(os.time())
        local snapshots={}
        local blockers={}
        for key in pairs(history.days) do blockers[key]=true end
        for key in pairs(history.additions or {}) do blockers[key]=true end
        for key in pairs(history.sync_days or {}) do blockers[key]=true end
        for key,item in pairs(history.checkpoints) do
            if validKey(key) and type(item)=="table" then
                snapshots[#snapshots+1]={key=key, row=item}
                -- Every newer observation supersedes older projections,
                -- even when it has zero due cards (next due may have moved).
                blockers[key]=true
            end
        end
        table.sort(snapshots,function(a,b)return a.key<b.key end)
        -- One dated forecast can cover days while the Kindle is off, but
        -- stops immediately on the first local sign of a changed schedule.
        -- An unrecorded remote change cannot be known until that device syncs.
        for _,item in ipairs(snapshots) do
            local row=item.row
            local remaining=tonumber(row.remaining_due)
            -- Old checkpoints have no remaining_due field: honor those only
            -- if their historic peak due count was zero (safe fallback).
            local schedule_cleared = remaining==0
                or (remaining==nil and (tonumber(row.due) or 0)==0)
            if schedule_cleared then
                local due_ts=tonumber(row.first_future_due)
                local sy,sm,sd=item.key:match("^(%d+)%-(%d+)%-(%d+)$")
                local from=dayAt(tonumber(sy),tonumber(sm),tonumber(sd))
                local future_key=due_ts and dateKey(due_ts) or nil
                if future_key==nil or future_key>item.key then
                    local cursor=moveDays(from,1)
                    -- Cap the CPU cost of extremely long SRS schedules.
                    for _=1,3660 do
                        local k=dateKey(cursor)
                        if k>=today or (future_key and k>=future_key) then break end
                        if blockers[k] then break end
                        history.forecast_rest[k]=true
                        cursor=moveDays(cursor,1)
                    end
                    -- Only infer missed days during an OFFLINE GAP when a
                    -- later observation proves that the forecast due card
                    -- remained outstanding. Forecast alone never proves Missed.
                    if future_key and future_key<today then
                        local verifying
                        for _,candidate in ipairs(snapshots) do
                            if candidate.key>future_key and candidate.key>item.key then
                                local oldest=tonumber(candidate.row.oldest_due)
                                if oldest and dateKey(oldest)<=future_key
                                    and (tonumber(candidate.row.due) or 0)>0 then
                                    verifying=candidate.key
                                    break
                                end
                            end
                        end
                        if verifying then
                            cursor=moveDays(from,1)
                            local clean=true
                            for _=1,3660 do
                                local k=dateKey(cursor)
                                if k>=verifying or k>=today then break end
                                if blockers[k] then
                                    -- Any newer checkpoint or native change
                                    -- defeats an old offline forecast; trust
                                    -- only the gap with no contradictory data.
                                    clean=false
                                end
                                if not clean then break end
                                if k>=future_key then history.forecast_missed[k]=true end
                                cursor=moveDays(cursor,1)
                            end
                        end
                    end
                end
            end
        end
    end
    local function readHistory()
        local history={days={},count={},estimated={},unresolved={},evidence={},checkpoints={},additions={},sync_days={}}
        local stats=package.loaded["flipside_activity_stats_v7"]
        -- Recover from durable evidence before reading days, even if a prior
        -- activity flush was lost. Prefer our own bridge over legacy patches.
        local ok, ready = false, false
        if type(stats)=="table" and type(stats.recoverCalendar)=="function" then
            ok, ready = pcall(stats.recoverCalendar)
        end
        history.incomplete = not ok or ready ~= true
        local recorder=stats
        stats=package.loaded["flipside_stats_bridge"]
        local today=dateKey(os.time())
        local rows=sqlRead(activity_file,
            "SELECT day_key, source FROM activity_days ORDER BY day_key;")
        if not rows then history.incomplete=true end
        if rows and rows.day_key then
            for i,key in ipairs(rows.day_key) do
                if validKey(key) and key<=today then
                    history.days[key]=true
                    history.evidence[key]=rows.source and rows.source[i] or "recorded"
                end
            end
        end
        rows=sqlRead(activity_file,
            "SELECT day_key, event_type, COUNT(*) AS n FROM activity_events "
            .. "WHERE event_type IN ('review','add') GROUP BY day_key,event_type;")
        if not rows then history.incomplete=true end
        if rows and rows.day_key then
            for i,key in ipairs(rows.day_key) do
                if validKey(key) and key<=today then
                    if rows.event_type and rows.event_type[i]=="review" then
                        -- Day markers remain compatible with legacy history.
                        -- The raw local count is not an exact merged review count.
                        history.days[key]=true
                    elseif rows.event_type and rows.event_type[i]=="add" then
                        history.additions[key]=true
                    end
                end
            end
        end
        -- One merged projection per calendar opening, no extra network calls
        -- or work during card answers. On read failure keep historical day
        -- markers, but do not mislabel the raw Activity count as confirmed.
        if type(recorder)=="table" and type(recorder.readCalendarReviewCounts)=="function" then
            local count_ok, projection, problem=pcall(recorder.readCalendarReviewCounts,0,os.time())
            if count_ok and type(projection)=="table" then
                history.incomplete=history.incomplete or projection.incomplete
                for key,day in pairs(projection.days) do
                    if validKey(key) and key<=today then
                        if day.confirmed>0 then
                            history.count[key]=day.confirmed
                            history.days[key]=true
                            history.evidence[key]="recorded"
                        end
                        if day.estimated>0 then
                            history.estimated[key]=day.estimated
                            history.days[key]=true
                            if not history.count[key] then history.evidence[key]="estimated_legacy" end
                        end
                        if day.unresolved>0 then history.unresolved[key]=day.unresolved end
                    end
                end
            else
                history.incomplete=true
                warn("Calendar review counts unavailable:",count_ok and problem or projection)
            end
        else
            history.incomplete=true
        end
        -- Native word creations are extra invalidation evidence. Activity
        -- events may have been pruned, but current native words still expose
        -- their creation timestamps (which do NOT count as study).
        rows=sqlRead(native_file,
            "SELECT DISTINCT date(create_time, 'unixepoch', 'localtime') AS day_key "
            .. "FROM vocabulary WHERE create_time IS NOT NULL;")
        if rows and rows.day_key then
            for _,key in ipairs(rows.day_key) do
                if validKey(key) then history.additions[key]=true end
            end
        end
        local saved=checkpoints:readSetting("observations", {})
        history.checkpoints=type(saved)=="table" and saved or {}
        local syncs=checkpoints:readSetting("sync_days", {})
        history.sync_days=type(syncs)=="table" and syncs or {}
        -- Display verified calendar days received from other devices without
        -- writing to activity_days, activity_events or existing observations.
        local synced_ok, synced=pcall(function()
            return require("flipside_calendar_cloud").syncedDays()
        end)
        if synced_ok and type(synced)=="table" then
            for key,source in pairs(synced) do
                if validKey(key) and key<=today then
                    history.days[key]=true
                    if not history.evidence[key] or (source=="recorded"
                            and history.evidence[key]=="estimated_legacy") then
                        history.evidence[key]=source
                    end
                end
            end
        elseif not synced_ok then
            warn("Calendar cloud cache could not be read:", synced)
        end
        local best=0
        if type(stats)=="table" and type(stats.getBestStreak)=="function" then
            local ok,value=pcall(stats.getBestStreak)
            if ok then best=tonumber(value) or 0 end
        end
        if best==0 then
            local known=sqlRead(native_file,
                "SELECT value FROM vocabulary_stats_meta WHERE key='best_streak' LIMIT 1;")
            best=known and known.value and tonumber(known.value[1]) or 0
        end
        history.best=math.max(0,math.floor(best))
        prepareForecasts(history)
        return history
    end
    local function dayState(history,ts)
        local key=dateKey(ts)
        local now_key=dateKey(os.time())
        if key>now_key then return "upcoming" end
        if history.days[key] then return "studied" end
        if key==now_key then return "upcoming" end
        prepareForecasts(history)
        local record=history.checkpoints[key]
        if type(record)=="table" then
            if (tonumber(record.due) or 0)>0 then
                -- A sync on this date may have satisfied that obligation
                -- on another device without importing its activity history.
                if history.sync_days[key] then return "unknown" end
                return "missed"
            end
            if record.late_zero==true
                and not history.additions[key] and not history.sync_days[key] then
                return "rest"
            end
        end
        if history.forecast_missed[key] then return "missed" end
        if history.forecast_rest[key] then return "rest" end
        return "unknown" -- No observation is not proof of a missed review.
    end
    local function streakTotals(history)
        local now=os.time()
        local dt=os.date("*t",now)
        local today=dayAt(dt.year,dt.month,dt.day)
        local cursor=today
        if dayState(history,cursor)~="studied" then cursor=moveDays(cursor,-1) end
        local current=0
        for _=1,12000 do
            local state=dayState(history,cursor)
            if state=="studied" then current=current+1
            elseif state~="rest" then break end
            cursor=moveDays(cursor,-1)
        end
        -- Unknown days delimit the VERIFIED run, but are NEVER shown as ×.
        -- This is a conservative count, not an invented historical break.
        local first
        for key in pairs(history.days) do
            if not first or key<first then first=key end
        end
        for key in pairs(history.checkpoints) do
            if validKey(key) and (not first or key<first) then first=key end
        end
        local longest,longest_finalized,run=0,0,0
        if first then
            local y,m,d=first:match("^(%d+)%-(%d+)%-(%d+)$")
            local tick=dayAt(tonumber(y),tonumber(m),tonumber(d))
            for _=1,12000 do
                if tick>now then break end
                local state=dayState(history,tick)
                if state=="studied" then run=run+1
                elseif state~="rest" then run=0 end
                if run>longest then longest=run end
                if dateKey(tick)<dateKey(today) and run>longest_finalized then
                    longest_finalized=run
                end
                tick=moveDays(tick,1)
            end
        end
        local best=math.max(longest,current,history.best or 0)
        -- Persist only COMPLETED days. If today's sole review is Undone,
        -- its temporary streak must not become an irreversible record.
        local persistent_best=math.max(longest_finalized,history.best or 0)
        if persistent_best>(history.best or 0) then
            local stats=package.loaded["flipside_stats_bridge"]
            if type(stats)=="table" and type(stats.setBestStreak)=="function" then
                local ok,value=pcall(stats.setBestStreak,persistent_best)
                if ok then
                    history.best=math.max(persistent_best,tonumber(value) or persistent_best)
                    best=math.max(best,history.best)
                else
                    warn("Could not persist new longest streak:",value)
                end
            end
        end
        return current,best
    end
    local function monthlyPerformance(history,y,m)
        local studied,missed,unknown=0,0,0
        for d=1,monthLength(y,m) do
            local state=dayState(history,dayAt(y,m,d))
            if state=="studied" then studied=studied+1
            elseif state=="missed" then missed=missed+1
            elseif state=="unknown" then unknown=unknown+1 end
        end
        if studied+missed==0 then return "—" end
        -- A month with incomplete historical evidence is NOT known to be
        -- 100% consistent: flag the conditional rate as approximate.
        return string.format("%s%d%%",unknown>0 and "~" or "",
            math.floor(100*studied/(studied+missed)+.5))
    end
    -- Exposed to the embedded stats sync hook below. Synchronizing native
    -- vocabulary can replace its due schedule without a corresponding local
    -- review event, so it invalidates pre-sync rest forecasts from that day.
    auditBridge.captureStreakScheduleQuietly=function()
        local ok,err=pcall(snapshotNow)
        if not ok then warn("Streak schedule snapshot:",err) end
        return ok
    end
    auditBridge.noteStreakSync = function()
        local syncs=checkpoints:readSetting("sync_days", {})
        if type(syncs)~="table" then syncs={} end
        syncs[dateKey(os.time())]=true
        checkpoints:saveSetting("sync_days",syncs)
        checkpoints:flush()
    end
    -- E-ink calendar design v2: use native KOReader Button/FrameContainer
    -- widgets instead of a borderless ButtonTable. Every view shares the
    -- same native geometry, font, monochrome palette, and touch feedback.
    -- The SRS schedule/historical streak logic above is unchanged.
    local CalendarButton = require("ui/widget/button")
    local CalendarFrame = require("ui/widget/container/framecontainer")
    local CalendarCenter = require("ui/widget/container/centercontainer")
    local calendar_width = function()
        local short = math.min(Device.screen:getWidth(),Device.screen:getHeight())
        return math.max(254, math.floor(short*.92)
            - 2*(Size.border.window+Size.padding.button)
            - 2*math.max(Size.padding.default+Size.margin.default,
                         Size.padding.large+Size.margin.title)-16)
    end
    local function cFace(size)
        local style = package.loaded["flipside_audit_style"]
        return style.face(size)
    end
    local function cText(text, width, size, bold, align)
        local widget = TextBoxWidget:new{
            text = text, width = width, face = cFace(size), bold = false, italic = false,
            alignment = align or "center", fgcolor = Blitbuffer.COLOR_BLACK,
        }
        widget.not_focusable = true
        return widget
    end
    local function cButton(text, width, callback, opts)
        opts = opts or {}
        return CalendarButton:new{
            text = text, width = width, callback = callback or function() end,
            enabled = opts.enabled ~= false,
            height = opts.height or Device.screen:scaleBySize(24),
            text_font_face = package.loaded["flipside_audit_style"].name(),
            text_font_size = opts.size or require("flipside_ai_batch_typography").SIZE or 17,
            text_font_bold = false,
            bordersize = opts.border == false and 0 or (Size.border.button or Size.border.window),
            radius = Size.radius.button,
            background = opts.background,
            padding_h = Size.padding.small,
            padding_v = Size.padding.small,
            avoid_text_truncation = true,
        }
    end
    local function cBox(widget, padding)
        return CalendarFrame:new{
            radius = Size.radius.window,
            bordersize = Size.border.window,
            background = Blitbuffer.COLOR_WHITE,
            margin = 0,
            padding = padding or Size.padding.default,
            widget,
        }
    end
    local function cGap()
        return math.max(2, Device.screen:scaleBySize(2))
    end
    local function cSpace()
        return VerticalSpan:new{width = cGap()}
    end
    local function cRow(items, gap)
        local group = HorizontalGroup:new{align="center"}
        for i, widget in ipairs(items) do
            if i > 1 then
                group[#group+1] = HorizontalSpan:new{width=gap or cGap()}
            end
            group[#group+1] = widget
        end
        return group
    end
    local function cColumns(total, count, gap)
        -- Distribute remainder without overflowing on 600px e-ink screens.
        local widths, used = {}, 0
        gap = gap or cGap()
        local content = total - gap*(count-1)
        for i=1,count do
            local next_width = math.floor(content*i/count)
            widths[i] = next_width-used
            used = next_width
        end
        return widths
    end
    -- Calendar-only typography: measure the real selected face before growing
    -- a label. Keep column widths and button heights, even on smaller screens.
    local function cFitSize(text, width, preferred, minimum, height)
        local TextWidget = require("ui/widget/textwidget")
        for size = preferred, minimum, -1 do
            local probe = TextWidget:new{
                text = text, face = cFace(size), bold = false, italic = false,
            }
            local dimen = probe:getSize()
            local fits = dimen.w <= width and (not height or dimen.h <= height)
            probe:free()
            if fits then return size end
        end
        return minimum
    end
    local function cStat(label, n, width)
        local inside = width - 2*(Size.border.window + Size.padding.default)
        local group = VerticalGroup:new{}
        local value = n .. " days"
        group[#group+1] = cText(value, inside, cFitSize(value, inside, 23, 21), true, "center")
        group[#group+1] = cText(label, inside, cFitSize(label, inside, 15, 13), true, "center")
        return cBox(group, Size.padding.default)
    end
    local function cCell(state, number, width, callback, compact)
        local mark = ({studied="✓",missed="×",rest="—"})[state] or ""
        -- A fill distinguishes studied dates even when text has poor contrast.
        -- Missing (×), rest (—), and unknown/upcoming (blank) remain white.
        local label = number .. (mark ~= "" and "\n"..mark or "")
        local height = Device.screen:scaleBySize(compact and 29 or 31)
        local border = Size.border.button or Size.border.window
        local inset = 2*(border + Size.padding.small)
        -- Native button text renders the marker beside the date. Measure the
        -- combined label conservatively rather than sizing only the numeral.
        local size = cFitSize(label:gsub("\n", " "), math.max(1,width-inset),
            compact and 14 or 16, compact and 12 or 14, math.max(1,height-inset))
        return cButton(label, width, callback, {
            size = size,
            background = state=="studied" and Blitbuffer.COLOR_LIGHT_GRAY or nil,
            height = height,
        })
    end
    local function cLegend(inner)
        local label = "✓ Studied     × Missed     — Rest     □ Future"
        return cText(label, inner, cFitSize(label, inner, 14, 12), false, "center")
    end
    local function cPeriodHeading(inner, period, prev, following)
        local arrow = math.max(34, Device.screen:scaleBySize(38))
        return cRow({
            cButton("‹",arrow,prev,{size=20,border=false}),
            cText(period,inner-arrow*2-2*cGap(),
                cFitSize(period,inner-arrow*2-2*cGap(),18,17),true,"center"),
            cButton("›",arrow,following,{size=20,border=false}),
        })
    end
    local render
    local function defer(action)
        UIManager:nextTick(function()
            if calendar.dialog then UIManager:close(calendar.dialog); calendar.dialog=nil end
            action()
        end)
    end
    local function btn(label, fn, enabled)
        return {text=label, callback=fn or function() end,
            enabled=enabled~=false, font_face=package.loaded["flipside_audit_style"].name(),
            font_size=require("flipside_ai_batch_typography").SIZE or 17, font_bold=false}
    end
    local function showDetails(history, ts)
        -- Keep the calendar mounted below this modal. Closing and rebuilding
        -- the calendar here exposed the underlying flashcard on some devices.
        -- A native ButtonDialog with no buttons closes when tapped OUTSIDE it.
        -- Its onCloseWidget requests an e-ink refresh of just the modal area.
        if calendar.day_dialog then return end
        local key=dateKey(ts)
        local status=dayState(history,ts)
        local labels={studied="Studied ✓",missed="Missed ×",rest="Rest day —",
            upcoming="Upcoming",unknown="No reliable record"}
        if key == dateKey(os.time()) and status == "upcoming" then
            labels.upcoming = "Not finished yet"
        end
        local small=math.min(Device.screen:getWidth(), Device.screen:getHeight())
        local modal_width=math.floor(small*.76)
        local text_width=math.max(150,modal_width
            -2*(Size.border.window+Size.padding.button)
            -2*(Size.padding.default+Size.margin.default)-12)
        local lines=VerticalGroup:new{}
        lines[#lines+1]=cText(os.date("%B %d, %Y",ts),text_width,17,true,"left")
        lines[#lines+1]=cSpace()
        lines[#lines+1]=cText("Status: "..(labels[status] or "Unknown"),
            text_width,17,false,"left")
        local n=history.count[key]
        if n and n>0 then
            lines[#lines+1]=cSpace()
            lines[#lines+1]=cText(string.format("Recorded reviews: %d",n),
                text_width,17,false,"left")
        elseif status=="studied" then
            lines[#lines+1]=cSpace()
            lines[#lines+1]=cText("Older review details may be unavailable.",
                text_width,15,false,"left")
        end
        -- These are evidence-row counts, not extra recorded reviews. Older
        -- devices may not have sent enough identity information to link them.
        local estimated=history.estimated[key]
        local unresolved=history.unresolved[key]
        if estimated and estimated>0 then
            lines[#lines+1]=cSpace()
            lines[#lines+1]=cText(string.format("Estimated review records: %d",estimated),
                text_width,15,false,"left")
        end
        if unresolved and unresolved>0 then
            lines[#lines+1]=cSpace()
            lines[#lines+1]=cText(string.format("Unlinked review records: %d",unresolved),
                text_width,15,false,"left")
        end
        if history.evidence[key]=="estimated_legacy" then
            lines[#lines+1]=cSpace()
            lines[#lines+1]=cText("Historical study day (estimated from native data).",
                text_width,15,false,"left")
        end
        local detail
        detail=ButtonDialog:new{
            width=modal_width,
            use_info_style=true,
            -- Empty button grid: no X, Back, or Close. Outside taps
            -- dismiss only this day detail, keeping the calendar mounted.
            buttons={},
            _added_widgets={lines},
            dismissable=true,
            tap_close_callback=function()
                if calendar.day_dialog==detail then
                    calendar.day_dialog=nil
                end
            end,
        }
        -- Typography adapts native ButtonDialog outside taps to close an
        -- owned chain. This overlay is intentionally a single-level exception.
        -- Native onClose still runs the tap callback and native close lifecycle.
        local Dismiss=require("flipside_popup_dismiss")
        detail.modal=true
        detail.onTapClose=function(self,arg,ges,...)
            if calendar.day_dialog~=self or not Dismiss.isTop(UIManager,self) then return true end
            if Dismiss.outside(ges and ges.pos,self.movable and self.movable.dimen) then
                return self:onClose()
            end
            return true
        end
        -- Clear the exact reference on all close paths, including raw close
        -- during teardown. Keep the existing regional repaint, no flashui.
        package.loaded["flipside_audit_style"].closeDialogWithoutFlash(detail)
        local regional_close=detail.onCloseWidget
        detail.onCloseWidget=function(self,...)
            if calendar.day_dialog==self then calendar.day_dialog=nil end
            return regional_close(self,...)
        end
        require("flipside_frame_cover").pin(detail)
        calendar.day_dialog=detail
        showAuditWidget(detail)
    end
    local function movePeriod(direction)
        local t=os.date("*t",calendar.date)
        if calendar.view=="Week" then
            calendar.date=moveDays(calendar.date,7*direction)
        elseif calendar.view=="Month" then
            calendar.date=dayAt(t.year,t.month+direction,math.min(t.day,28))
        else
            calendar.date=dayAt(t.year+direction,t.month,math.min(t.day,28))
        end
        calendar.return_to_year = false
    end
    local function openMonth(y, m)
        calendar.date=dayAt(y,m,1)
        calendar.view="Month"
        calendar.return_to_year=true
        render()
    end
    local function calendarHeader(content_width, history)
        local current,best=streakTotals(history)
        local gap=cGap()
        local widths=cColumns(content_width,2,gap)
        return cRow({cStat("Current streak",tostring(current),widths[1]),
                     cStat("Longest streak",tostring(best),widths[2])},gap)
    end
    local function calendarTabs(content_width)
        local gap=cGap()
        local widths=cColumns(content_width,3,gap)
        local items={}
        for i, name in ipairs({"Week","Month","Year"}) do
            local selected=calendar.view==name
            items[#items+1]=cButton(name,widths[i],function()
                defer(function()
                    calendar.view=name
                    calendar.return_to_year=false
                    render()
                end)
            end,{size=16,height=Device.screen:scaleBySize(20),
                background=selected and Blitbuffer.COLOR_LIGHT_GRAY or nil})
        end
        return cRow(items,gap)
    end
    local function calendarWeekMonth(content_width, history)
        local inside = content_width-2*(Size.border.window+Size.padding.default)
        local t=os.date("*t",calendar.date)
        local weekStart=mondayOrSundayWeek(calendar.date)
        local first = calendar.view=="Week" and weekStart or dayAt(t.year,t.month,1)
        local period = calendar.view=="Week"
            and (os.date("%b %d",first) .. " – " .. os.date("%b %d, %Y",moveDays(first,6)))
            or os.date("%B %Y",calendar.date)
        local group=VerticalGroup:new{}
        group[#group+1]=cPeriodHeading(inside, period,
            function() defer(function() movePeriod(-1);render() end) end,
            function() defer(function() movePeriod(1);render() end) end)
        group[#group+1]=cSpace()
        local days={}
        if calendar.view=="Week" then
            for i=0,6 do days[#days+1]=moveDays(weekStart,i) end
        else
            local weekday=tonumber(os.date("%w",first))
            for _=1,weekday do days[#days+1]=false end
            for d=1,monthLength(t.year,t.month) do
                days[#days+1]=dayAt(t.year,t.month,d)
            end
            while #days%7~=0 do days[#days+1]=false end
        end
        local gap=cGap()
        local widths=cColumns(inside,7,gap)
        local headers={}
        local day_names=calendar.view=="Week"
            and {"Mon","Tue","Wed","Thu","Fri","Sat","Sun"}
            or {"Sun","Mon","Tue","Wed","Thu","Fri","Sat"}
        for i, label in ipairs(day_names) do
            headers[i]=cText(label,widths[i],cFitSize(label,widths[i],13,11),true,"center")
        end
        group[#group+1]=cRow(headers,gap)
        group[#group+1]=cSpace()
        for index=1,#days,7 do
            local row={}
            for col=1,7 do
                local ts=days[index+col-1]
                if ts then
                    local status=dayState(history,ts)
                    row[col]=cCell(status,tostring(tonumber(os.date("%d",ts))),
                        widths[col],function()
                            -- Open ON TOP of the calendar; do not call defer(),
                            -- whose old behavior closes calendar.dialog first.
                            UIManager:nextTick(function()showDetails(history,ts)end)
                        end,calendar.view=="Month")
                else
                    row[col]=HorizontalSpan:new{width=widths[col]}
                end
            end
            group[#group+1]=cRow(row,gap)
            if index+7<=#days then group[#group+1]=cSpace() end
        end
        return cBox(group,Size.padding.default)
    end
    local function calendarYear(content_width,history)
        local inside = content_width-2*(Size.border.window+Size.padding.default)
        local t=os.date("*t",calendar.date)
        local group=VerticalGroup:new{}
        group[#group+1]=cPeriodHeading(inside,tostring(t.year),
            function()defer(function()movePeriod(-1);render()end)end,
            function()defer(function()movePeriod(1);render()end)end)
        group[#group+1]=cSpace()
        local gap=cGap()
        local widths=cColumns(inside,4,gap)
        local names={"Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"}
        for rowIndex=0,2 do
            local row={}
            for col=1,4 do
                local month=rowIndex*4+col
                local percentage=monthlyPerformance(history,t.year,month)
                local value=tonumber(percentage:match("^(%d+)%%$"))
                local blocks={}
                for b=1,5 do
                    blocks[#blocks+1]=value and (b<=math.ceil(value/20) and "■" or "□") or "□"
                end
                local text=names[month].."\n"..table.concat(blocks).."\n"..percentage
                local height=Device.screen:scaleBySize(42)
                local inset=2*((Size.border.button or Size.border.window)+Size.padding.small)
                local available=math.max(1,widths[col]-inset)
                local line_height=math.max(1,math.floor((height-inset)/3))
                local font_size=math.min(cFitSize(names[month],available,13,11,line_height),
                    cFitSize(table.concat(blocks),available,13,11,line_height),
                    cFitSize(percentage,available,13,11,line_height))
                row[col]=cButton(text,widths[col],function()
                    defer(function()openMonth(t.year,month)end)
                end,{size=font_size,height=height,
                    background=(t.year==os.date("*t").year and month==os.date("*t").month)
                        and Blitbuffer.COLOR_LIGHT_GRAY or nil})
            end
            group[#group+1]=cRow(row,gap)
            if rowIndex<2 then group[#group+1]=cSpace() end
        end
        group[#group+1]=cSpace()
        group[#group+1]=cText("Tap a month to open it",inside,12,false,"center")
        return cBox(group,Size.padding.default)
    end
    local function calendarWeekSummary(content_width,history)
        local start=mondayOrSundayWeek(calendar.date)
        local studied,missed=0,0
        for i=0,6 do
            local status=dayState(history,moveDays(start,i))
            if status=="studied" then studied=studied+1
            elseif status=="missed" then missed=missed+1 end
        end
        local denom=studied+missed
        local percent=denom>0 and tostring(math.floor(100*studied/denom+0.5)).."%" or "—"
        local inside=content_width-2*(Size.border.window+Size.padding.default)
        local text=string.format("%d / %d studied days     %s consistency",studied,denom,percent)
        return cBox(cText(text,inside,15,true,"center"),Size.padding.default)
    end
    render=function()
        local history=calendar.history or readHistory()
        local w=calendar_width()
        local widgets={}
        widgets[#widgets+1] = require("flipside_popup_header").new(
            "REVIEW CALENDAR", w, nil, 17)
        widgets[#widgets+1]=calendarHeader(w,history)
        widgets[#widgets+1]=cSpace()
        widgets[#widgets+1]=calendarTabs(w)
        widgets[#widgets+1]=cSpace()
        if calendar.view=="Year" then
            widgets[#widgets+1]=calendarYear(w,history)
        else
            widgets[#widgets+1]=calendarWeekMonth(w,history)
            if calendar.view=="Week" then
                widgets[#widgets+1]=cSpace()
                widgets[#widgets+1]=calendarWeekSummary(w,history)
            end
        end
        widgets[#widgets+1]=cSpace()
        widgets[#widgets+1]=cLegend(w)
        -- No Back row in Week, Month or Year. Native tap-outside dismissal
        -- remains active. Dates still open their separate overlay as before.
        calendar.dialog=minimalDialog(nil,widgets,{},true)
    end
    auditBridge.showStudyCalendar=function()
        return safeUI("SRS calendar",function()
            snapshotNow()
            calendar.history=readHistory() -- one DB scan per opening, not per swipe
            calendar.date=os.time()
            calendar.view="Month"
            calendar.return_to_year=false
            if calendar.day_dialog then
                local detail=calendar.day_dialog
                if UIManager:isWidgetShown(detail) then UIManager:close(detail) end
                if calendar.day_dialog==detail then calendar.day_dialog=nil end
            end
            if calendar.dialog then UIManager:close(calendar.dialog);calendar.dialog=nil end
            render()
            if calendar.history.incomplete then
                showAuditWidget(InfoMessage:new{
                    text=_("Review Calendar could not verify all saved activity. Please reopen it to retry."),
                    timeout=5,
                })
            end
        end)
    end
    auditBridge.recordStreakScheduleSnapshot=function()
        return safeUI("record SRS schedule",snapshotNow)
    end
end)()

-- Register the Dispatcher action during patch loading, not only after
-- Vocabulary Builder's instance is attached. This mirrors the working
-- Flashcards gesture registration and makes the action visible to gestures.
local function registerAccuracyAction()
    local ok, err = pcall(function()
        require("dispatcher"):registerAction("learning_audit_streak_calendar", {
            category = "none", event = "ShowLearningAuditStreakCalendar",
            title = "Review Calendar", general = true,
            -- General actions work in BOTH ReaderUI and FileManager.
            -- reader=true would disable the action in the file browser.
        })
    end)
    if not ok then warn("Could not register Review calendar gesture:", err) end
    ok, err = pcall(function()
        require("dispatcher"):registerAction("learning_audit_review_accuracy", {
            category = "none", event = "ShowLearningAuditReviewAccuracy",
            title = "Review Stats", general = true,
            -- General actions work in BOTH ReaderUI and FileManager.
            -- reader=true would disable the action in the file browser.
        })
    end)
    if not ok then warn("Could not register Review accuracy action:", err) end
    -- User-selectable gesture action in BOTH contexts. Gesture Manager uses
    -- separate configurations for an open book and the file browser. It is
    -- important to register this as general only, and to
    -- reuse the exact same statistics popup as the Flashcards stats icon.
    -- Keep the older action above so existing user gesture bindings survive.
    ok, err = pcall(function()
        require("dispatcher"):registerAction("learning_audit_stats_popup", {
            category = "none", event = "ShowLearningAuditStatsPopup",
            title = "Stats Popup",
            general = true, -- General actions work in BOTH ReaderUI and FileManager.
            -- reader=true would disable the action in the file browser.
        })
    end)
    if not ok then warn("Could not register statistics popup gesture:", err) end
end
registerAccuracyAction()

local function registerAccuracyGesture(plugin)
    if type(plugin) ~= "table" then return end
    if plugin.onShowLearningAuditReviewAccuracy == nil then
        plugin.onShowLearningAuditReviewAccuracy = function(self)
            -- Defer the dialog until after the gesture's current UI event;
            -- never add/remove widgets while it is being dispatched.
            UIManager:nextTick(function()
                auditBridge.showReviewAccuracy()
            end)
            return true
        end
    end
    if plugin.onShowLearningAuditStreakCalendar == nil then
        plugin.onShowLearningAuditStreakCalendar = function(self)
            UIManager:nextTick(function()
                auditBridge.showStudyCalendar()
            end)
            return true
        end
    end
    -- Separate event name to make the popup easy to find under Gestures,
    -- without changing the existing Review accuracy action or the popup UI.
    -- Events are handled by Vocabulary Builder's active plugin instance in
    -- both ReaderUI and FileManager, just like the existing gesture handlers.
    -- Coalesce rapid consecutive invocations until the next UI cycle.
    if plugin.onShowLearningAuditStatsPopup == nil then
        plugin.onShowLearningAuditStatsPopup = function(self)
            if self._learning_audit_stats_popup_pending then return true end
            self._learning_audit_stats_popup_pending = true
            UIManager:nextTick(function()
                self._learning_audit_stats_popup_pending = false
                auditBridge.showReviewAccuracy()
            end)
            return true
        end
    end
    -- Also cover builds loading Dispatcher after this userpatch ran.
    registerAccuracyAction()
end

local function attach(plugin)
    registerAccuracyGesture(plugin)
    UIManager:scheduleIn(5, function()
        if auditBridge.recordStreakScheduleSnapshot then
            auditBridge.recordStreakScheduleSnapshot()
        end
    end)
    -- The FlipSide engine returns its own live DB and UI classes directly.
    -- Keep the interface explicit so closure refactors cannot disable Undo
    -- or the Learning Analysis menu without a visible warning.
    local DB, Widget, Row, MenuDialog
    local getInternals = plugin and plugin.getFlipSideAuditInternals
    if type(getInternals) == "table" and type(getInternals.f) == "function" then
        getInternals = getInternals.f -- KOReader's HandlerSandbox wrapper
    end
    if type(getInternals) == "function" then
        local ok, private_db, private_widget, private_row, private_menu =
            pcall(getInternals, plugin)
        if ok then
            DB, Widget, Row, MenuDialog =
                private_db, private_widget, private_row, private_menu
        end
    end
    if type(DB) ~= "table" or type(Widget) ~= "table" then
        warn("Could not locate FlipSide audit internals")
        if type(plugin) == "table" then plugin._flipside_audit_load_failed = true end
        return
    end
    -- A KOReader API change must not silently disable audit recording.
    -- Normal review and Undo methods are unchanged; this is a read-only check.
    if type(DB.gotOrForgot) ~= "function"
            or type(DB.batchUpdateItems) ~= "function" then
        warn("FlipSide audit: required review recording API unavailable")
        if type(plugin) == "table" then plugin._flipside_audit_load_failed = true end
    end
    -- The compact statistics dialog can open the exact same Learning analysis
    -- dashboard used by the native Vocabulary Builder menu. Never create a
    -- second database, statistics engine or detached copy of the records.
    auditBridge.showLearningAnalysis = function(navigation)
        return safeUI("Learning analysis shortcut", function()
            if not navigation and active_dashboard and UIManager:isWidgetShown(active_dashboard) then
                -- A previous dashboard can remain behind the flashcards popup.
                -- Update cached counts before returning to that same menu.
                refreshOpenLearningMenus()
                return
            end
            showDashboard(plugin, DB, navigation)
        end)
    end

    -- Visible selection UI for the former hidden-list Quick deletion tool.
    -- Reuse the existing audited bulk delete, explicit confirmation and hooks.
    auditBridge.showQuickDeletion = function()
        return safeUI("Quick deletion shortcut", function()
            local cards = readAllCards(DB)
            if type(cards) ~= "table" then error("Cannot read FlipSide cards") end
            table.sort(cards, function(a,b) return a.word:lower() < b.word:lower() end)
            showCategory(plugin, DB, "quick_deletion", cards)
        end)
    end

    if not DB._learning_audit_v2_hooks then
        if type(DB.gotOrForgot) == "function" then
            local orig = DB.gotOrForgot
            DB.gotOrForgot = function(self, item, got, ...)
                local result = {orig(self, item, got, ...)}
                if type(item) == "table" and trimWord(item.word) then
                    local context = activeAnswerModes[item.word]
                    local key = context and context.key or nextKey(true)
                    item._flipside_review_key = key
                    pending[item] = {word = item.word, time = tonumber(item.review_time),
                        got = got == true, key = key,
                        review_mode = normalizeReviewMode(context and context.mode)}
                end
                return unpack(result)
            end
        end
        if type(DB.batchUpdateItems) == "function" then
            local orig = DB.batchUpdateItems
            DB.batchUpdateItems = function(self, items, ...)
                local candidates = {}
                for _index, item in ipairs(type(items) == "table" and items or {}) do
                    local p = pending[item]
                    if p and p.time and p.time == tonumber(item.review_time) then
                        candidates[#candidates+1] = {item = item, op = p}
                    end
                end
                local result = {orig(self, items, ...)}
                if result[1] ~= false then
                    -- Refresh due-time evidence AFTER the native SRS write.
                    -- Defer work to avoid blocking touch/review feedback.
                    if #candidates>0 then
                        -- Debounce avoids one SQLite read/settings write for
                        -- every touch on slow Kindle e-ink hardware. The
                        -- final SRS schedule is captured after the last card.
                        if not plugin._audit_streak_snapshot_debounced then
                            plugin._audit_streak_snapshot_debounced=UIManager:debounce(
                                4,false,function()
                                    if auditBridge.captureStreakScheduleQuietly then
                                        auditBridge.captureStreakScheduleQuietly()
                                    end
                                end)
                        end
                        plugin._audit_streak_snapshot_debounced()
                    end
                    for _index, c in ipairs(candidates) do
                        if c.item.review_time == nil then
                            pending[c.item] = nil
                            local ok, err = pcall(storeAttempt, c.op.word, c.op.got,
                                c.op.time, c.op.review_mode, c.op.key)
                            if not ok then warn("Could not record committed review:", err) end
                        end
                    end
                end
                return unpack(result)
            end
        end
        if type(DB.remove) == "function" then
            local orig = DB.remove
            DB.remove = function(self, item, ...)
                local result = {orig(self, item, ...)}
                if result[1] ~= false and item and trimWord(item.word) then
                    archiveWord(item.word)
                    scheduleLearningMenuRefresh()
                end
                return unpack(result)
            end
        end
        if type(DB.purge) == "function" then
            local orig = DB.purge
            DB.purge = function(self, ...)
                local result = {orig(self, ...)}
                if result[1] ~= false then
                    archiveAll()
                    scheduleLearningMenuRefresh()
                end
                return unpack(result)
            end
        end
        DB._learning_audit_v2_hooks = true
    end

    if type(Row) ~= "table" or type(Row.undo) ~= "function" then
        warn("FlipSide audit: native Undo hook API unavailable")
        if type(plugin) == "table" then plugin._flipside_audit_load_failed = true end
    end
    if type(Row) == "table" and not Row._learning_audit_v2_undo
            and type(Row.undo) == "function" then
        local orig = Row.undo
        Row.undo = function(self, ...)
            local item = self.item
            if not item or not item.last_due_time then return orig(self, ...) end
            local word = item.word
            local had_pending = pending[item] ~= nil
            local identity = item._flipside_review_key
            local old_due = tonumber(item.last_due_time)
            local old_review_time = tonumber(item.last_review_time)
            local old_count = tonumber(item.last_review_count) or 0
            local old_streak = tonumber(item.last_streak_count) or 0
            local stamped = nil
            local db_ok, db_time = pcall(function()
                local conn = SQ3.open(DB.path)
                local results = sqlRows(conn, "SELECT review_time FROM vocabulary WHERE word=" .. sqlQuote(word) .. ";")
                conn:close()
                return tonumber((results.review_time or {})[1])
            end)
            if db_ok then stamped = db_time end
            local result = {orig(self, ...)}
            -- Native Undo changes memory only and may leave review_time=nil,
            -- in which case the stock batch writer would skip the row.
            local persisted, err = pcall(function()
                local conn = SQ3.open(DB.path)
                local done, problem = pcall(function()
                    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
                    execute(conn, [[UPDATE vocabulary SET review_count=?, streak_count=?,
                        review_time=?, due_time=? WHERE word=?;]],
                        old_count, old_streak, old_review_time, old_due, word)
                end)
                conn:close()
                if not done then error(problem, 0) end
            end)
            if persisted then
                pending[item] = nil
                if not had_pending then
                    local notified, reason = notifyBothUndoHistories(word, stamped, identity)
                    if not notified then
                        warn("Could not synchronize native Undo statistics:", reason)
                    end
                end
            else warn("Could not persist native Undo:", err) end
            return unpack(result)
        end
        Row._learning_audit_v2_undo = true
    end
    wrapStatsUndo()

    if type(MenuDialog) ~= "table"
            or type(MenuDialog.setupPluginMenu) ~= "function" then
        warn("Cannot add Learning analysis to the menu")
        if type(plugin) == "table" then plugin._flipside_audit_load_failed = true end
        return
    end
    if MenuDialog._learning_audit_v2_menu then return end
    local original_setup = MenuDialog.setupPluginMenu
    MenuDialog.setupPluginMenu = function(menu, ...)
        local original_new = ButtonTable.new
        local previous_raw = rawget(ButtonTable, "new")
        local function isVocabActionButtons(rows)
            if type(rows) ~= "table" then return false end
            for _index, row in ipairs(rows) do
                if type(row) == "table" then
                    for _index, button in ipairs(row) do
                        if type(button) == "table" and
                            (button.text == _("Clean all words")
                                or button.text == _("Reset all progress")) then
                            return true
                        end
                    end
                end
            end
            return false
        end
        ButtonTable.new = function(class, args, ...)
            if args and args.show_parent == menu and isVocabActionButtons(args.buttons)
                and not args._learning_audit_added then
                args._learning_audit_added = true
                table.insert(args.buttons, {{
                    text = _("Learning analysis"),
                    font_face = menu._flipside_library_font,
                    font_size = menu._flipside_library_font and 17 or nil,
                    callback = function()
                        local widget = menu.vocabbuilder
                        local owner = widget and widget.vocabbuilder
                        menu:onClose()
                        showDashboard(owner, DB)
                    end,
                }})
            end
            return original_new(class, args, ...)
        end
        local ok, result = pcall(original_setup, menu, ...)
        rawset(ButtonTable, "new", previous_raw)
        if not ok then error(result, 0) end
        return result
    end
    MenuDialog._learning_audit_v2_menu = true
    logger.info("[Vocabulary Learning Audit] v" .. VERSION .. " ready")
end

userpatch.registerPatchPluginFunc("flipside", attach, "learning_audit")
logger.info("[Vocabulary Learning Audit] v" .. VERSION .. " loaded")


--[[ Integrated Activity Statistics recorder (former standalone v7).
     It is intentionally scoped to its own Lua function so there is no collision
     with Learning Audit locals or Lua's per-function register/local limits.
     NO MIGRATION: retains the same activity SQLite file, review events, daily
     streak records, original cloud best-streak table, and public bridge.
     Do not install the standalone 2-vocabulary-builder-stats.lua alongside it.
]]
do
    local function initializeEmbeddedActivityRecorder()
--[[-
Vocabulary Builder Stats -- KOReader user patch (v7)

Records Vocabulary Builder activity (new words and reviews) in a separate
database -- koreader/settings/vocabulary_builder_activity.sqlite3 -- so the stock
Vocabulary Builder schema is never touched. Install in koreader/patches/ and
restart KOReader. The Bookshelf micro-module "vocabulary_stats.lua" reads it.

What changed in v7: integrate Activity Stats Undo with Learning Audit, without touching native review state.

What changed in v5 (bug fixes)
  * "Reviews today" no longer counts a word's creation moment as a review. The v4
    snapshot treated review_time == create_time (a word that was only looked up)
    as a review, so every sync/startup inflated the counter by the number of
    words added that day and could turn a day with no review into a streak day.
    A one-time cleanup removes those fake events and the streak days they made.
  * Events are idempotent. The key is now word + time + review count (instead of
    a per-session serial), so a batch that Vocabulary Builder reports twice (page
    change + close, retry after a failed flush) counts once. Live events and
    sync snapshots are matched inside a +-60 s window, so the same review is never
    counted once live and once more as "synced". Existing duplicates are removed
    once.
  * Timestamps in the future (clock ahead, data synced from another device) are
    ignored. They used to create a "tomorrow" streak day, which zeroed the
    current streak.

What changed in v4
  * Sync-aware reconciliation recovers today's identifiable review/addition
    timestamps from the stock Vocabulary Builder database after cloud sync.
  * Hooks DB.onSync and refreshes totals, daily activity, and deleted-word events.
  * Event keys allow two genuine reviews of the same word in the same second
    without collapsing them, while keeping sync backfill idempotent.

What changed in v3
  * Built for large vocabularies (20 000+ words):
      - writes are queued and flushed in ONE transaction (the old version opened
        a connection, ran three CREATE TABLEs and committed every row on its own);
      - no full scan of the vocabulary table on every Bookshelf refresh: legacy
        review days are seeded once per day with a single SQL statement;
      - indexes for every lookup, duplicate-proof inserts;
      - old review events are pruned (streak days are kept forever).
  * Deleting a word in Vocabulary Builder also deletes its activity here
    (exact hook on the stock remove method + a reconcile pass that removes the
    activity of any word that no longer exists, e.g. after "delete all").
    Your streak is NOT lost when a word is deleted: streak days live in their own
    table.
  * Exposes a tiny bridge (package.loaded["flipside_stats_bridge"]) so the
    micro-module can flush pending writes, invalidate its cache and run a full
    reconciliation/snapshot recovery from its settings menu.

New daily activity tracking starts when this patch is installed. On first
activation the patch also estimates some pre-patch review days from the latest
review_time stored for each existing word (partial by nature: older timestamps
are overwritten by later reviews).
--]]

local userpatch = require("flipside_compat")
local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

----------------------------------------------------------------------------
-- Tunables
----------------------------------------------------------------------------
local VERSION = 7
local MATCH_WINDOW = 60         -- seconds; a live event and a synced snapshot this close are the same event
local FUTURE_TOLERANCE = 300    -- seconds; timestamps further ahead than this are clock errors, not activity
local RETENTION_DAYS = 730      -- review/add events older than this are pruned
local FLUSH_DELAY = 0.4         -- seconds; coalesces bursts (imports, review sessions)
local FLUSH_NOW_ROWS = 400      -- flush immediately when this many events are queued
local RETRY_DELAY = 30          -- seconds before retrying a failed flush
local FLUSH_WARNING_INTERVAL = 5 -- report repeated failures, never discard the batch
local STARTUP_DELAY = 6         -- seconds after plugin load before maintenance runs
local RECONCILE_DELAY = 2       -- seconds after a delete/purge before reconciling

local settings_dir = DataStorage:getSettingsDir() .. "/flipside"
local activity_path = settings_dir .. "/vocabulary_builder_activity.sqlite3"
local vocabulary_path = settings_dir .. "/vocabulary_builder.sqlite3"

local bridge = package.loaded["flipside_stats_bridge"]
if type(bridge) ~= "table" then
    bridge = {}
    package.loaded["flipside_stats_bridge"] = bridge
end
bridge.version = VERSION
bridge.generation = bridge.generation or 0
local function touch() bridge.generation = bridge.generation + 1 end

----------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------
local function fileExists(path)
    return type(path) == "string" and path ~= "" and lfs.attributes(path, "mode") == "file"
end

-- Best streak metadata lives in the stock Vocabulary Builder database so the
-- regular Vocabulary Builder cloud sync can carry it between devices. The stock
-- app ignores this additional table; our onSync wrapper merges its one record.
local function readBestStreakFromPath(path)
    if not fileExists(path) then return 0 end
    local conn
    local ok, value = pcall(function()
        conn = SQ3.open(path, "ro")
        conn:exec("PRAGMA busy_timeout=1000;")
        local table_stmt = conn:prepare(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='vocabulary_stats_meta';")
        local table_row = table_stmt:step()
        table_stmt:close()
        if not table_row then return 0 end
        local stmt = conn:prepare(
            "SELECT value FROM vocabulary_stats_meta WHERE key='best_streak' LIMIT 1;")
        local row = stmt:step()
        stmt:close()
        return row and tonumber(row[1]) or 0
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then return 0 end
    return math.max(0, math.floor(tonumber(value) or 0))
end

local function writeBestStreakToPath(path, value)
    if not fileExists(path) then return nil, "Vocabulary Builder database not found" end
    value = math.max(0, math.floor(tonumber(value) or 0))
    local conn
    local ok, result = pcall(function()
        conn = SQ3.open(path)
        conn:exec("PRAGMA busy_timeout=2000;")
        conn:exec([[
            CREATE TABLE IF NOT EXISTS vocabulary_stats_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
        ]])
        local stmt = conn:prepare(
            "SELECT value FROM vocabulary_stats_meta WHERE key='best_streak' LIMIT 1;")
        local row = stmt:step()
        stmt:close()
        local existing = math.max(0, tonumber(row and row[1]) or 0)
        local best = math.max(existing, value)
        stmt = conn:prepare(
            "INSERT OR REPLACE INTO vocabulary_stats_meta (key, value) VALUES ('best_streak', ?);")
        stmt:bind(tostring(best))
        stmt:step()
        stmt:close()
        return best
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then return nil, result end
    return result
end

local function openActivity()
    local conn = SQ3.open(activity_path)
    conn:exec("PRAGMA busy_timeout=500;")
    return conn
end

local function runStatement(conn, sql, ...)
    local stmt = assert(conn:prepare(sql), "Cannot prepare activity SQL")
    local n, params = select("#", ...), {...}
    local ok, row = pcall(function()
        if n > 0 then stmt:bind(unpack(params, 1, n)) end
        return stmt:step()
    end)
    pcall(stmt.close, stmt)
    if not ok then error(row, 0) end
    return row
end

local function scalar(conn, sql, ...)
    local row = runStatement(conn, sql, ...)
    return tonumber(row and row[1]) or 0
end

local function getMeta(conn, key)
    local row = runStatement(conn, "SELECT value FROM activity_meta WHERE key = ?;", key)
    return row and row[1] or nil
end

local function setMeta(conn, key, value)
    runStatement(conn, "INSERT OR REPLACE INTO activity_meta (key, value) VALUES (?, ?);",
        key, tostring(value))
end

local function inTransaction(conn, fn)
    conn:exec("BEGIN IMMEDIATE;")
    local ok, err = pcall(function()
        fn()
        conn:exec("COMMIT;")
    end)
    if not ok then
        pcall(conn.exec, conn, "ROLLBACK;")
        error(err, 0)
    end
end

local function hasColumn(conn, table_name, column_name)
    -- table_name is a fixed internal identifier, never user input.
    local stmt = conn:prepare("PRAGMA table_info(" .. table_name .. ");")
    local found = false
    while true do
        local row = stmt:step()
        if not row then break end
        if row[2] == column_name then
            found = true
            break
        end
    end
    stmt:close()
    return found
end

local function ensureSchema(conn)
    conn:exec([[
        CREATE TABLE IF NOT EXISTS activity_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            event_time INTEGER NOT NULL,
            day_key TEXT NOT NULL,
            event_type TEXT NOT NULL CHECK (event_type IN ('review', 'add')),
            word TEXT,
            outcome TEXT,
            event_key TEXT
        );
        CREATE INDEX IF NOT EXISTS activity_time_index
            ON activity_events(event_time);
        CREATE INDEX IF NOT EXISTS activity_day_index
            ON activity_events(day_key, event_type);
        CREATE INDEX IF NOT EXISTS activity_word_index
            ON activity_events(word);
        CREATE TABLE IF NOT EXISTS activity_days (
            day_key TEXT PRIMARY KEY,
            source TEXT NOT NULL DEFAULT 'estimated_legacy'
        );
        CREATE TABLE IF NOT EXISTS flipside_calendar_day_removals (
            day_key TEXT PRIMARY KEY,
            source TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS activity_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        -- Each official Undo is applied at most once, even when a pending
        -- recovery operation is replayed after the app closes unexpectedly.
        CREATE TABLE IF NOT EXISTS activity_undo_events (
            word TEXT NOT NULL,
            review_time INTEGER NOT NULL,
            PRIMARY KEY (word, review_time)
        );
        CREATE TABLE IF NOT EXISTS activity_undo_identities (
            event_key TEXT PRIMARY KEY,
            word TEXT NOT NULL,
            review_time INTEGER NOT NULL
        );
    ]])

    -- ljsqlite3 exec splits on semicolons. A trigger body must be prepared
    -- as ONE statement, just like the Learning Audit cache triggers above.
    runStatement(conn, [[CREATE TRIGGER IF NOT EXISTS flipside_calendar_clear_removal
        AFTER INSERT ON activity_days BEGIN
            DELETE FROM flipside_calendar_day_removals WHERE day_key=NEW.day_key;
        END;]])

    -- Upgrade activity databases created by v3 without touching the stock DB.
    if not hasColumn(conn, "activity_events", "event_key") then
        conn:exec("ALTER TABLE activity_events ADD COLUMN event_key TEXT;")
    end
    -- Give legacy rows stable unique keys before changing the old uniqueness rule.
    conn:exec([[UPDATE activity_events
        SET event_key = 'legacy:' || id
        WHERE event_key IS NULL OR event_key = '';]])
    -- v3's (event_type, word, event_time) index accidentally collapsed two reviews
    -- of the same word in the same second. Idempotency is now based on event_key.
    conn:exec("DROP INDEX IF EXISTS activity_event_unique;")
    conn:exec([[CREATE UNIQUE INDEX IF NOT EXISTS activity_event_key_unique
        ON activity_events(event_key);]])
end

-- Attach the stock vocabulary database (read-only use) as "vb".
local function attachVocabulary(conn)
    if not fileExists(vocabulary_path) then return false end
    runStatement(conn, "ATTACH DATABASE ? AS vb;", vocabulary_path)
    local has_table = scalar(conn,
        "SELECT COUNT(*) FROM vb.sqlite_master WHERE type='table' AND name='vocabulary';")
    return has_table > 0
end

-- Pass-through helper: run `post` after the original call returned, keep its results.
local function after(post, ...)
    local ok, err = pcall(post)
    if not ok then logger.warn("[vocabulary stats] post-hook failed:", err) end
    return ...
end

----------------------------------------------------------------------------
-- Stock vocabulary lookups (canonical spelling of a word)
----------------------------------------------------------------------------
-- Returns the word exactly as the stock database stores it, or nil if the word is
-- not there. `false` is returned when the stock database cannot be read at all.
local function canonicalWord(word)
    if type(word) ~= "string" or word == "" then return nil end
    local conn
    local ok, result = pcall(function()
        conn = SQ3.open(vocabulary_path, "ro")
        conn:exec("PRAGMA busy_timeout=200;")
        local row = runStatement(conn, "SELECT word FROM vocabulary WHERE word = ? LIMIT 1;", word)
        if not row then
            row = runStatement(conn,
                "SELECT word FROM vocabulary WHERE word = ? COLLATE NOCASE LIMIT 1;", word)
        end
        return row and row[1] or nil
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then return false end
    return result
end

----------------------------------------------------------------------------
-- Write queue
----------------------------------------------------------------------------
local queue = {}
local flush_scheduled = false
local flush_failures = 0
local flush

local function scheduleIn(delay, fn)
    local ok, UIManager = pcall(require, "ui/uimanager")
    if ok and UIManager and UIManager.scheduleIn then
        UIManager:scheduleIn(delay, fn)
        return true
    end
    return false
end

local function scheduleFlush(delay)
    if flush_scheduled then return end
    flush_scheduled = true
    if not scheduleIn(delay or FLUSH_DELAY, function()
        flush_scheduled = false
        flush()
    end) then
        flush_scheduled = false
        flush()
    end
end

local schema_ready = false

flush = function()
    if #queue == 0 then return true end
    local batch = queue
    queue = {}

    local conn, insert_event, insert_day, delete_word
    local ok, err = pcall(function()
        conn = openActivity()
        if not schema_ready then
            ensureSchema(conn)
            schema_ready = true
        end
        inTransaction(conn, function()
            -- Legacy rows retain their existing snapshot heuristic for now.
            -- Canonical review keys are never deduplicated by proximity;
            -- legacy aliases will be reconciled separately in Stage 4.2.
            insert_event = conn:prepare([[
                INSERT OR IGNORE INTO activity_events
                    (event_time, day_key, event_type, word, outcome, event_key)
                SELECT ?1, ?2, ?3, ?4, ?5, ?6
                WHERE (?6 LIKE 'review-v1:%' OR NOT EXISTS (
                    SELECT 1 FROM activity_events
                    WHERE event_type = ?3 AND word = ?4
                      AND day_key = ?2
                      AND ((event_key LIKE 'snapshot:%'
                        AND event_time BETWEEN ?1 - ]] .. MATCH_WINDOW .. [[ AND ?1 + ]] .. MATCH_WINDOW .. [[)
                        OR (event_key LIKE 'audit-recovered:%' AND event_time=?1))
                )) AND NOT EXISTS (
                    SELECT 1 FROM activity_undo_events
                    WHERE ?3='review' AND word=?4 AND review_time=?1
                ) AND NOT EXISTS (
                    SELECT 1 FROM activity_undo_identities WHERE event_key=?6
                );
            ]])
            insert_day = conn:prepare([[
                INSERT OR IGNORE INTO activity_days (day_key, source)
                VALUES (?, 'recorded');
            ]])
            delete_word = conn:prepare("DELETE FROM activity_events WHERE word = ?;")
            for _, event in ipairs(batch) do
                if event.type == "delete" then
                    delete_word:bind(event.word)
                    delete_word:step()
                    delete_word:clearbind():reset()
                else
                    local timestamp = math.floor(event.time)
                    local day_key = os.date("%Y-%m-%d", timestamp)
                    insert_event:bind(timestamp, day_key, event.type, event.word,
                        event.outcome or "", event.key)
                    insert_event:step()
                    insert_event:clearbind():reset()
                    if event.type == "review" and scalar(conn, [[SELECT EXISTS(SELECT 1 FROM activity_events
                        WHERE event_type='review' AND day_key=?);]], day_key) > 0 then
                        insert_day:bind(day_key)
                        insert_day:step()
                        insert_day:clearbind():reset()
                    end
                end
            end
            insert_event:close(); insert_event=nil
            insert_day:close(); insert_day=nil
            delete_word:close(); delete_word=nil
        end)
    end)
    if insert_event then pcall(insert_event.close, insert_event) end
    if insert_day then pcall(insert_day.close, insert_day) end
    if delete_word then pcall(delete_word.close, delete_word) end
    if conn then pcall(conn.close, conn) end

    if ok then
        flush_failures = 0
        touch()
        return true
    end

    logger.warn("[vocabulary stats] Could not record activity:", err)
    flush_failures = flush_failures + 1
    schema_ready = false
    if flush_failures == 1 or flush_failures % FLUSH_WARNING_INTERVAL == 0 then
        Diag.report("ERROR", "ACTIVITY_FLUSH_FAILED", {attempt=flush_failures,
            queued=#batch}, tostring(err))
    end
    -- Preserve the batch and ordering. Confirmed reviews also have the
    -- independent durable Learning Audit record for recovery after restart.
    for _, event in ipairs(queue) do batch[#batch + 1] = event end
    queue = batch
    -- Do not recurse synchronously if UIManager scheduling is unavailable.
    if not flush_scheduled then
        flush_scheduled = scheduleIn(RETRY_DELAY, function()
            flush_scheduled = false
            flush()
        end)
    end
    return false
end

-- Deterministic key: the same review/addition reported twice produces the same
-- key, so INSERT OR IGNORE keeps repeated batches and flush retries idempotent.
-- The review count keeps two genuinely different reviews of one word apart.
local function liveEventKey(event)
    return table.concat({
        "live", event.type, event.word,
        tostring(math.floor(event.time)), tostring(event.count or 0),
    }, ":")
end

local function enqueue(event)
    if event.type ~= "delete" and not event.key then
        event.key = liveEventKey(event)
    end
    -- The explicit post-commit confirmation and native hook can report the
    -- same event. Keep only one queued copy (SQLite also enforces the key).
    if event.key then
        for i = #queue, 1, -1 do
            if queue[i].key == event.key then return end
        end
    end
    queue[#queue + 1] = event
    if #queue >= FLUSH_NOW_ROWS then
        flush()
    else
        scheduleFlush()
    end
end

----------------------------------------------------------------------------
-- Current-day snapshot recovery
----------------------------------------------------------------------------
local function dayBounds(timestamp)
    local t = os.date("*t", timestamp)
    local first = os.time {
        year = t.year, month = t.month, day = t.day,
        hour = 0, min = 0, sec = 0,
    }
    local next_day = os.time {
        year = t.year, month = t.month, day = t.day + 1,
        hour = 0, min = 0, sec = 0,
    }
    return first, next_day, os.date("%Y-%m-%d", timestamp)
end

-- The stock Vocabulary Builder DB has only one review_time per word. This
-- recovers any identifiable latest reviews/additions for today after cloud sync
-- or while the patch was not loaded. Existing live events win, so sync won't
-- inflate the counters with a duplicate snapshot of the same timestamp.
local function backfillTodayFromVocabulary(conn, timestamp)
    local first, next_day = dayBounds(timestamp)
    local reviews, additions = 0, 0

    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_events
            (event_time, day_key, event_type, word, outcome, event_key)
        SELECT CAST(v.review_time AS INTEGER),
               strftime('%Y-%m-%d', v.review_time, 'unixepoch', 'localtime'),
               'review', v.word, 'synced',
               'snapshot:review:' || v.word || ':' || CAST(v.review_time AS TEXT)
        FROM vb.vocabulary AS v
        WHERE v.review_time IS NOT NULL
          AND v.review_time >= ? AND v.review_time < ? AND v.review_time <= ?
          -- A real review: the word was reviewed before, or review_time moved past
          -- create_time. A word that was only looked up has review_time == create_time.
          AND (v.review_count > 0 OR v.review_time > v.create_time)
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
              WHERE u.word=v.word AND u.review_time=CAST(v.review_time AS INTEGER))
          AND NOT EXISTS (
              SELECT 1 FROM main.activity_events AS e
              WHERE e.event_type = 'review'
                AND e.word = v.word
                AND e.day_key = strftime('%Y-%m-%d', v.review_time, 'unixepoch', 'localtime')
                AND e.event_time BETWEEN CAST(v.review_time AS INTEGER) - ]] .. MATCH_WINDOW .. [[
                                     AND CAST(v.review_time AS INTEGER) + ]] .. MATCH_WINDOW .. [[
          );
    ]], first, next_day, timestamp)
    reviews = scalar(conn, "SELECT changes();")

    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_days (day_key, source)
        SELECT DISTINCT day_key, 'recorded'
        FROM main.activity_events
        WHERE event_type = 'review' AND event_time >= ? AND event_time < ?;
    ]], first, next_day)

    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_events
            (event_time, day_key, event_type, word, outcome, event_key)
        SELECT CAST(v.create_time AS INTEGER),
               strftime('%Y-%m-%d', v.create_time, 'unixepoch', 'localtime'),
               'add', v.word, 'synced',
               'snapshot:add:' || v.word || ':' || CAST(v.create_time AS TEXT)
        FROM vb.vocabulary AS v
        WHERE v.create_time IS NOT NULL
          AND v.create_time >= ? AND v.create_time < ? AND v.create_time <= ?
          AND NOT EXISTS (
              SELECT 1 FROM main.activity_events AS e
              WHERE e.event_type = 'add'
                AND e.word = v.word
                AND e.event_time BETWEEN CAST(v.create_time AS INTEGER) - ]] .. MATCH_WINDOW .. [[
                                     AND CAST(v.create_time AS INTEGER) + ]] .. MATCH_WINDOW .. [[
          );
    ]], first, next_day, timestamp)
    additions = scalar(conn, "SELECT changes();")
    return reviews, additions
end

----------------------------------------------------------------------------
-- Reconcile confirmed local history before displaying the calendar, at
-- startup and around Sync. The source is the committed Learning Audit DB;
-- no Practice/CRAM-only attempts, guessed timestamps or SRS mutations.
----------------------------------------------------------------------------
local function recoverAuditEvents(conn, timestamp)
    -- Learning Analysis resets hide events from accuracy only, not Calendar.
    -- Deleted/archived words are not restored. Undo markers are authoritative.
    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_events
            (event_time,day_key,event_type,word,outcome,event_key)
        SELECT CAST(a.review_time AS INTEGER),
            strftime('%Y-%m-%d', a.review_time, 'unixepoch','localtime'),
            'review', a.word, CASE WHEN a.got=1 THEN 'got' ELSE 'forgot' END,
            'audit-recovered:' || MIN(a.seq)
        FROM la.audit_events a JOIN vb.vocabulary v ON v.word=a.word
        WHERE a.undone=0 AND a.archived=0
          AND a.review_time>=? AND a.review_time<=?
          AND a.got IN (0,1) AND a.event_key NOT LIKE 'review-v1:%'
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
              WHERE u.word=a.word AND u.review_time=a.review_time)
          AND NOT EXISTS (SELECT 1 FROM main.activity_events e
              WHERE e.event_type='review' AND e.word=a.word
                AND e.event_time=a.review_time)
        GROUP BY a.word,a.review_time;
    ]], timestamp - RETENTION_DAYS * 86400, timestamp)
    local legacy_count = scalar(conn, "SELECT changes();")
    -- New answers already have a shared identity. No grouping by word/time,
    -- and no new recovery-local sequence identifier for those events.
    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_events
            (event_time,day_key,event_type,word,outcome,event_key)
        SELECT CAST(a.review_time AS INTEGER),
            strftime('%Y-%m-%d', a.review_time, 'unixepoch','localtime'),
            'review', a.word, CASE WHEN a.got=1 THEN 'got' ELSE 'forgot' END,
            a.event_key
        FROM la.audit_events a JOIN vb.vocabulary v ON v.word=a.word
        WHERE a.undone=0 AND a.archived=0
          AND a.review_time>=? AND a.review_time<=?
          AND a.got IN (0,1) AND a.event_key LIKE 'review-v1:%'
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_identities u WHERE u.event_key=a.event_key)
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
              WHERE u.word=a.word AND u.review_time=a.review_time);
    ]], timestamp - RETENTION_DAYS * 86400, timestamp)
    return legacy_count + scalar(conn, "SELECT changes();")
end

-- Before a merge replaces a card's last review timestamp, retain the
-- same legacy day evidence that startup maintenance normally seeds. Never
-- infer a day from creation alone, future timestamps, or an explicit removal.
local function preserveNativeReviewDays(conn, timestamp)
    runStatement(conn, [[
        INSERT OR IGNORE INTO main.activity_days(day_key,source)
        SELECT DISTINCT strftime('%Y-%m-%d',v.review_time,'unixepoch','localtime'),
            'estimated_legacy'
        FROM vb.vocabulary v
        WHERE v.review_time IS NOT NULL AND v.review_time>0 AND v.review_time<=?
          AND (v.review_count>0 OR v.review_time>v.create_time)
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
              WHERE u.word=v.word AND u.review_time=v.review_time)
          AND NOT EXISTS (SELECT 1 FROM main.flipside_calendar_day_removals r
              WHERE r.day_key=strftime('%Y-%m-%d',v.review_time,'unixepoch','localtime'));
    ]], timestamp)
    return scalar(conn, "SELECT changes();")
end

-- Stage 4.2: lossless local evidence projection. Never rewrite legacy IDs,
-- delete rows, or infer two attempts are identical merely from their timing.
-- Only explicit shared IDs and verified local audit-sequence aliases are
-- treated as duplicates. This API is consumed by the Stage 4.3 calendar;
-- the existing display/Sync/Undo paths are intentionally unchanged here.
local REVIEW_EVIDENCE_SQL = [[
WITH activity AS (
    SELECT e.*,
        CASE WHEN EXISTS (SELECT 1 FROM activity_undo_events u
            WHERE u.word=e.word AND u.review_time=e.event_time)
            OR (e.event_key LIKE 'live:review:%' AND EXISTS (
                SELECT 1 FROM activity_undo_identities u
                WHERE u.word=e.word AND u.review_time=e.event_time))
            THEN 1 ELSE 0 END AS legacy_undo
    FROM main.activity_events e
    WHERE e.event_type='review' AND e.event_time>=?1 AND e.event_time<=?2
), linked AS (
    SELECT e.*, a.event_key AS audit_key, a.word AS audit_word,
        a.review_time AS audit_time, a.got AS audit_got,
        a.undone AS audit_undone, a.archived AS audit_archived,
        CASE WHEN EXISTS (SELECT 1 FROM la.audit_events b
            WHERE b.word=e.word AND b.review_time=e.event_time
                AND b.got IN (0,1) AND b.undone=0 AND b.archived=0) THEN 1 ELSE 0 END AS audit_overlap,
        CASE WHEN e.event_key LIKE 'snapshot:%' AND EXISTS (
            SELECT 1 FROM main.activity_events b
            WHERE b.event_type='review' AND b.word=e.word AND b.event_time=e.event_time
                AND b.event_key NOT LIKE 'snapshot:%' AND b.outcome IN ('got','forgot')
                AND NOT EXISTS (SELECT 1 FROM activity_undo_events u
                    WHERE u.word=b.word AND u.review_time=b.event_time)) THEN 1 ELSE 0 END AS rated_overlap
    FROM activity e
    LEFT JOIN la.audit_events a ON a.seq=COALESCE(
        (SELECT b.seq FROM la.audit_events b WHERE b.event_key=e.event_key),
        CASE WHEN e.event_key LIKE 'audit-recovered:%'
            AND e.event_key='audit-recovered:' || CAST(CAST(substr(e.event_key,17) AS INTEGER) AS TEXT)
            THEN CAST(substr(e.event_key,17) AS INTEGER) END)
), classified AS (
    SELECT e.*,
        CASE
        WHEN audit_key IS NOT NULL THEN CASE
            WHEN audit_word<>word OR audit_time<>event_time
                OR audit_got NOT IN (0,1) OR outcome IS NULL
                OR outcome<>CASE WHEN audit_got=1 THEN 'got' ELSE 'forgot' END
                THEN 'conflict'
            WHEN audit_undone<>0 OR audit_archived<>0 THEN 'excluded'
            ELSE 'alias' END
        WHEN legacy_undo=1 THEN 'ambiguous_undo'
        WHEN word IS NULL OR word='' OR event_key IS NULL OR event_key='' THEN 'conflict'
        WHEN event_key LIKE 'review-v1:%' AND outcome IN ('got','forgot') THEN 'confirmed'
        WHEN event_key LIKE 'snapshot:%' THEN CASE
            WHEN audit_overlap=1 OR rated_overlap=1 THEN 'snapshot_overlap'
            ELSE 'estimated' END
        WHEN event_key LIKE 'audit-recovered:%' THEN 'ambiguous'
        WHEN outcome IN ('got','forgot') THEN CASE
            WHEN audit_overlap=1 THEN 'ambiguous' ELSE 'legacy' END
        ELSE 'ambiguous' END AS disposition
    FROM linked e
)
SELECT 'audit' AS origin, a.event_key, a.word, a.review_time AS event_time,
    strftime('%Y-%m-%d',a.review_time,'unixepoch','localtime') AS day_key,
    CASE WHEN a.got=1 THEN 'got' WHEN a.got=0 THEN 'forgot' ELSE '' END AS outcome,
    CASE WHEN a.undone<>0 OR a.archived<>0 THEN 'excluded'
         WHEN a.got NOT IN (0,1) OR a.word='' OR a.event_key='' THEN 'conflict'
         ELSE 'confirmed' END AS disposition,
    '' AS related_key
FROM la.audit_events a WHERE a.review_time>=?1 AND a.review_time<=?2
UNION ALL
SELECT 'activity', event_key, word, event_time, day_key, outcome, disposition,
    CASE WHEN disposition='alias' OR disposition='excluded' THEN audit_key ELSE '' END
FROM classified
ORDER BY event_time, origin, event_key;
]]

-- Remote Learning Analysis rows have globally exchanged identities. Hidden is
-- an accuracy-view reset, not a study deletion; archived/undone retain the
-- existing evidence projection exclusion rules. Do not initialize or modify
-- the remote database merely to open the calendar.
local REMOTE_REVIEW_EVIDENCE_SQL = [[
SELECT 'remote', event_key, word, review_time,
    strftime('%Y-%m-%d',review_time,'unixepoch','localtime'),
    CASE WHEN got=1 THEN 'got' WHEN got=0 THEN 'forgot' ELSE '' END,
    CASE WHEN got NOT IN (0,1) OR word='' OR event_key='' THEN 'conflict'
         WHEN undone<>0 OR archived<>0 THEN 'excluded'
         ELSE 'confirmed' END, ''
FROM synced_events WHERE review_time>=?1 AND review_time<=?2;
]]

local function readReviewEvidence(first, last, include_remote)
    first, last = tonumber(first), tonumber(last)
    if not first or not last or first<0 or last<first or last>os.time() then
        return nil, "Invalid evidence time range"
    end
    if not fileExists(activity_path) or not fileExists(DB_PATH) then
        return nil, "Review evidence database unavailable"
    end
    local conn, stmt
    local ok, result = pcall(function()
        conn = SQ3.open(activity_path, "ro")
        conn:exec("PRAGMA busy_timeout=500;")
        runStatement(conn, "ATTACH DATABASE ? AS la;", DB_PATH)
        -- Both attached stores are read-only for the remainder of this call.
        conn:exec("PRAGMA query_only=ON;")
        local evidence = {rows={}, days={}}
        local function collect(sql)
            stmt = assert(conn:prepare(sql))
            stmt:bind(math.floor(first), math.floor(last))
            while true do
                local row = stmt:step()
                if not row then break end
                local item = {origin=row[1], key=row[2], word=row[3],
                    time=tonumber(row[4]), day=row[5], outcome=row[6],
                    disposition=row[7], related_key=row[8]}
                evidence.rows[#evidence.rows+1] = item
                if item.day then
                    local day = evidence.days[item.day] or {}
                    day[item.disposition] = (day[item.disposition] or 0) + 1
                    evidence.days[item.day] = day
                end
            end
            stmt:close(); stmt=nil
        end
        collect(REVIEW_EVIDENCE_SQL)
        if include_remote then
            -- A missing store means no imported events yet. An existing but
            -- unreadable store must not masquerade as an empty remote history.
            local mode, attr_err, errno = lfs.attributes(SYNC_DB_PATH, "mode")
            if mode == "file" then
                conn:close(); conn=nil
                conn = SQ3.open(SYNC_DB_PATH, "ro")
                conn:exec("PRAGMA busy_timeout=500;")
                conn:exec("PRAGMA query_only=ON;")
                collect(REMOTE_REVIEW_EVIDENCE_SQL)
            elseif mode or (errno and errno~=2) then
                error(attr_err or "Remote review evidence database unavailable")
            end
        end
        return evidence
    end)
    if stmt then pcall(stmt.close, stmt) end
    if conn then pcall(conn.close, conn) end
    if not ok then return nil, tostring(result) end
    return result
end

-- Stage 4.3: calendar-only projection. A historical snapshot or an unlinked
-- legacy activity row is evidence, not a proven unique answer. It must never
-- be added to the exact count. No changes to native schedules or source rows.
local function projectCalendarReviewCounts(evidence)
    local days, identities, incomplete = {}, {}, false
    local estimates, covered = {}, {}
    local legacy_slots = {}
    -- A snapshot records the last native review timestamp, not a distinct
    -- answer. Compare it with the final valid local/remote identities only.
    -- Never use word/time to collapse two confirmed review IDs.
    local function snapshotSlot(row, create)
        if type(row.word)~="string" or row.word=="" or type(row.time)~="number"
                or row.time<=0 or row.time~=math.floor(row.time) then return nil end
        local by_day=covered[row.day]
        if not by_day then
            if not create then return nil end
            by_day={}; covered[row.day]=by_day
        end
        local by_word=by_day[row.word]
        if not by_word then
            if not create then return nil end
            by_word={}; by_day[row.word]=by_word
        end
        if create and by_word[row.time]==nil then by_word[row.time]=false end
        return by_word
    end
    local function dayFor(key)
        if type(key) ~= "string" or not key:match("^%d%d%d%d%-%d%d%-%d%d$") then
            incomplete=true; return nil
        end
        local d=days[key]
        if not d then d={confirmed=0, estimated=0, unresolved=0}; days[key]=d end
        return d
    end
    -- Older native and audit writers recorded the same committed answer with
    -- independent IDs. Reconcile only their known formats and a unique local
    -- correspondence, never two confirmed identities. This is a display-only
    -- inference; all source rows remain intact, including ambiguous evidence.
    local function legacySlotKey(row)
        if type(row.day)~="string" or type(row.word)~="string" or row.word==""
                or type(row.time)~="number" or row.time<=0 or row.time~=math.floor(row.time) then return nil end
        return row.day .. ":" .. tostring(row.time) .. ":" .. row.word
    end
    local function isLegacyLive(row)
        if row.origin~="activity" or row.disposition~="ambiguous"
                or type(row.key)~="string" or not legacySlotKey(row)
                or (row.outcome~="got" and row.outcome~="forgot") then return false end
        local prefix="live:review:" .. row.word .. ":" .. tostring(row.time) .. ":"
        if row.key:sub(1,#prefix)~=prefix then return false end
        local serial=row.key:sub(#prefix+1)
        return serial=="0" or serial:match("^[1-9]%d*$")~=nil
    end
    for _, row in ipairs(evidence.rows) do
        local day=dayFor(row.day)
        local disposition=row.disposition
        local shared=type(row.key)=="string" and row.key~="" and
            (row.origin=="audit" or row.origin=="remote" or
             (row.origin=="activity" and row.key:match("^review%-v1:")))
        -- Verified local aliases are already represented by the audit row.
        -- A legacy sequence key is never treated as global across devices.
        if disposition=="alias" then
            -- skip exact alias
        elseif shared and (disposition=="confirmed" or disposition=="excluded"
                or disposition=="conflict" or disposition=="ambiguous_undo") then
            local old=identities[row.key]
            if not old then
                old={row=row, days={}, excluded=false, conflict=false, ambiguous=false, confirmed=false}
                identities[row.key]=old
            elseif old.row.word~=row.word or old.row.time~=row.time
                    or old.row.outcome~=row.outcome or old.row.day~=row.day then
                old.conflict=true
            end
            if day then old.days[row.day]=true end
            if disposition=="excluded" then old.excluded=true end
            if disposition=="conflict" then old.conflict=true end
            if disposition=="ambiguous_undo" then old.ambiguous=true end
            if disposition=="confirmed" then old.confirmed=true end
        elseif day then
            if disposition=="estimated" then
                estimates[#estimates+1]=row
                snapshotSlot(row,true)
            elseif disposition=="snapshot_overlap" or disposition=="excluded" then
                -- Overlapping snapshots are neither confirmed nor additional estimates.
            elseif isLegacyLive(row) then
                local key=legacySlotKey(row)
                local slot=legacy_slots[key]
                if not slot then slot={candidates={},rows={}}; legacy_slots[key]=slot end
                slot.candidates[#slot.candidates+1]=row
            else
                day.unresolved=day.unresolved+1
                if disposition=="conflict" then incomplete=true end
            end
        end
    end
    for _, entry in pairs(identities) do
        local day=dayFor(entry.row.day)
        if entry.conflict then
            incomplete=true
            -- A conflicting ID may claim different days. Report uncertainty
            -- on every affected day, independent of database/import order.
            for key in pairs(entry.days) do
                local affected=dayFor(key)
                affected.unresolved=affected.unresolved+1
            end
        elseif day then
            if entry.ambiguous and not entry.confirmed and not entry.excluded then
                day.unresolved=day.unresolved+1
            elseif not entry.excluded and entry.confirmed then
                day.confirmed=day.confirmed+1
                local slot=snapshotSlot(entry.row,false)
                if slot and slot[entry.row.time]~=nil then slot[entry.row.time]=true end
            end
        end
    end
    -- Inspect every local/remote answer in each candidate's exact slot. A
    -- different outcome, extra ID, ambiguous alias, archive or Undo prevents
    -- reconciliation. Remote copies of the same local ID are not competitors.
    if next(legacy_slots) then
        for _, row in ipairs(evidence.rows) do
            local key=legacySlotKey(row)
            local slot=key and legacy_slots[key]
            if slot then slot.rows[#slot.rows+1]=row end
        end
        for _, slot in pairs(legacy_slots) do
            local candidate=slot.candidates[1]
            local local_key, local_count, safe=nil,0,#slot.candidates==1
            for _, row in ipairs(slot.rows) do
                if row.origin=="audit" then
                    local_count=local_count+1
                    local_key=row.key
                end
            end
            if local_count~=1 or type(local_key)~="string"
                    or not local_key:match("^learning%-v2:%d+%-0x[%da-fA-F]+:[1-9]%d*$") then safe=false end
            local entry=local_key and identities[local_key]
            if not entry or not entry.confirmed or entry.excluded or entry.conflict or entry.ambiguous then safe=false end
            for _, row in ipairs(slot.rows) do
                if row==candidate then
                    -- The single legacy live record under consideration.
                elseif row.origin=="activity" and type(row.key)=="string"
                        and row.key:match("^snapshot:review:") and row.outcome=="synced"
                        and (row.disposition=="estimated" or row.disposition=="snapshot_overlap") then
                    -- Native snapshots are not separate rated answers.
                elseif (row.origin=="audit" or row.origin=="remote") and row.key==local_key
                        and row.disposition=="confirmed" and row.outcome==candidate.outcome then
                    -- Same valid historical audit ID, locally and/or imported.
                else safe=false end
            end
            if not safe then
                local day=dayFor(candidate.day)
                day.unresolved=day.unresolved+#slot.candidates
            end
        end
    end
    -- Keep unmatched historical evidence visible. A matching snapshot is
    -- redundant evidence only; its database row is deliberately retained.
    -- A conflict or an undone-only identity cannot cover a snapshot.
    for _, row in ipairs(estimates) do
        local slot=snapshotSlot(row,false)
        if not slot or slot[row.time]~=true then
            local day=dayFor(row.day)
            day.estimated=day.estimated+1
        end
    end
    return {days=days,incomplete=incomplete}
end

local function readCalendarReviewCounts(first,last)
    local evidence, err=readReviewEvidence(first,last,true)
    if not evidence then return nil,err end
    return projectCalendarReviewCounts(evidence)
end

-- Exact, rated Activity-only rows are a durable fallback after a failed
-- Audit write. Only promote the canonical identity, never a snapshot or legacy
-- guess; the original event remains intact and the exchange format stays v2.
local function recoverSharedAuditEvents(conn, now)
    runStatement(conn, [[INSERT OR IGNORE INTO la.audit_events
        (event_key,word,review_time,got,review_mode,undone)
        SELECT e.event_key,e.word,e.event_time,
            CASE WHEN e.outcome='got' THEN 1 ELSE 0 END,'unknown',0
        FROM main.activity_events e
        WHERE e.event_type='review' AND e.event_key LIKE 'review-v1:%'
          AND e.word<>'' AND e.event_time>0 AND e.event_time<=?
          AND e.outcome IN ('got','forgot')
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
              WHERE u.word=e.word AND u.review_time=e.event_time)
          AND NOT EXISTS (SELECT 1 FROM main.activity_undo_identities u WHERE u.event_key=e.event_key);]], now)
    return scalar(conn, "SELECT changes();")
end

local function recoverCalendar(preserve_history)
    local flushed = flush()
    local replayed = replayJournal()
    local conn, recovered, snapshots, preserved, promoted = nil, 0, 0, 0, 0
    local ok, err = pcall(function()
        conn = openActivity()
        if not schema_ready then ensureSchema(conn); schema_ready = true end
        if not attachVocabulary(conn) then error("Vocabulary database unavailable") end
        if not fileExists(DB_PATH) then error("Learning Audit database unavailable") end
        runStatement(conn, "ATTACH DATABASE ? AS la;", DB_PATH)
        if scalar(conn, "SELECT COUNT(*) FROM la.sqlite_master WHERE type='table' AND name='audit_events';") ~= 1 then
            error("Learning Audit history unavailable")
        end
        local now = os.time()
        inTransaction(conn, function()
            -- A restored older Audit DB must not resurrect a known exact Undo.
            -- Re-create only from a matching, rated row if it is still available.
            runStatement(conn, [[INSERT OR IGNORE INTO la.audit_events
                (event_key,word,review_time,got,review_mode,undone)
                SELECT e.event_key,e.word,e.event_time,CASE WHEN e.outcome='got' THEN 1 ELSE 0 END,'unknown',1
                FROM main.activity_events e JOIN main.activity_undo_identities u
                    ON u.event_key=e.event_key AND u.word=e.word AND u.review_time=e.event_time
                WHERE e.event_type='review' AND e.outcome IN ('got','forgot') AND e.event_time<=?;]], now)
            promoted = scalar(conn,"SELECT changes();")
            runStatement(conn, [[UPDATE la.audit_events SET undone=1 WHERE undone=0 AND EXISTS (
                SELECT 1 FROM main.activity_undo_identities u WHERE u.event_key=audit_events.event_key
                    AND u.word=audit_events.word AND u.review_time=audit_events.review_time);]])
            promoted = promoted + scalar(conn,"SELECT changes();")
            if preserve_history == true then
                if flushed ~= true or replayed ~= true then error("Pending review writes not saved") end
                -- Do not publish an identity whose two durable copies disagree.
                if scalar(conn, [[SELECT COUNT(*) FROM main.activity_events e
                    JOIN la.audit_events a ON a.event_key=e.event_key
                    WHERE e.event_type='review' AND e.event_key LIKE 'review-v1:%'
                    AND (e.word<>a.word OR e.event_time<>a.review_time OR e.outcome IS NULL
                         OR e.outcome<>CASE WHEN a.got=1 THEN 'got' WHEN a.got=0 THEN 'forgot' ELSE '' END);]])>0 then
                    error("Conflicting shared review identity; sync cancelled")
                end
                promoted = promoted + recoverSharedAuditEvents(conn, now)
            end
            recovered = recoverAuditEvents(conn, now)
            snapshots = backfillTodayFromVocabulary(conn, now)
            if preserve_history == true then
                preserved = preserveNativeReviewDays(conn, now)
            end
            -- Restore day markers for proven events, including older rows.
            runStatement(conn, [[INSERT OR IGNORE INTO activity_days(day_key,source)
                SELECT DISTINCT day_key,'recorded' FROM activity_events
                WHERE event_type='review' AND event_time<=?;]], now)
        end)
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then
        schema_ready = false
        Diag.report("ERROR", "ACTIVITY_RECOVERY_FAILED", {}, tostring(err))
        return false
    end
    if promoted>0 then rebuildAll() end
    if recovered>0 or snapshots>0 or preserved>0 or promoted>0 then
        touch()
        Diag.event("activity", "calendar_recovered", {audit=recovered, native=snapshots, days=preserved})
    end
    return flushed == true and replayed == true
end

----------------------------------------------------------------------------
-- Reconcile: drop the activity of words that no longer exist
----------------------------------------------------------------------------
local function reconcileNow()
    if not fileExists(activity_path) or not fileExists(vocabulary_path) then return 0 end
    local conn
    local removed = 0
    local ok, err = pcall(function()
        conn = openActivity()
        ensureSchema(conn)
        if not attachVocabulary(conn) then return end
        -- An uncorrelated NOT IN is evaluated once into a temporary index, so this is
        -- a single pass even with tens of thousands of words.
        conn:exec([[
            DELETE FROM main.activity_events
            WHERE word <> '' AND word NOT IN (SELECT word FROM vb.vocabulary);
        ]])
        removed = scalar(conn, "SELECT changes();")
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then
        logger.warn("[vocabulary stats] Reconcile failed:", err)
        return 0
    end
    if removed > 0 then
        logger.info("[vocabulary stats] Removed activity of", removed, "deleted-word events")
        touch()
    end
    return removed
end

local maintenance
local reconcile_scheduled = false
local function scheduleReconcile()
    if reconcile_scheduled then return end
    reconcile_scheduled = true
    if not scheduleIn(RECONCILE_DELAY, function()
        reconcile_scheduled = false
        if maintenance then
            maintenance()
        else
            flush()
            reconcileNow()
        end
    end) then
        reconcile_scheduled = false
        if maintenance then maintenance() end
    end
end

----------------------------------------------------------------------------
-- Maintenance (once per KOReader session, shortly after start)
----------------------------------------------------------------------------
local last_sync_summary = { removed = 0, reviews = 0, additions = 0 }

maintenance = function()
    flush()
    last_sync_summary = { removed = 0, reviews = 0, additions = 0 }
    local conn
    local ok, err = pcall(function()
        conn = openActivity()
        ensureSchema(conn)
        schema_ready = true

        local function step(name, fn)
            local step_ok, step_err = pcall(fn)
            if not step_ok then
                logger.warn("[vocabulary stats] Maintenance step failed:", name, step_err)
            end
        end

        local today = os.date("%Y-%m-%d")

        -- 1. De-duplicate once, then enforce uniqueness so re-flushed items never
        --    count twice.
        step("dedupe", function()
            if getMeta(conn, "dedupe_v3") ~= "done" then
                inTransaction(conn, function()
                    conn:exec([[
                        DELETE FROM activity_events
                    WHERE event_key LIKE 'legacy:%'
                      AND id NOT IN (
                          SELECT MIN(id) FROM activity_events
                          WHERE event_key LIKE 'legacy:%'
                          GROUP BY event_type, word, event_time
                      );
                    ]])
                end)
                setMeta(conn, "dedupe_v3", "done")
            end
            -- event_key provides retry idempotency without collapsing two real
            -- reviews of the same word that happened within one second.
            conn:exec("DROP INDEX IF EXISTS activity_event_unique;")
            conn:exec([[
                CREATE UNIQUE INDEX IF NOT EXISTS activity_event_key_unique
                    ON activity_events(event_key);
            ]])
        end)

        -- 1b. One-time (v5): remove duplicates that v4 could write. v4 keyed live
        --     events with a per-session serial, so the same review reported twice by
        --     Vocabulary Builder was counted twice, and a live event could sit next to
        --     a "synced" snapshot of the very same review.
        step("dedupe-live", function()
            if getMeta(conn, "dedupe_live_v5") == "done" then return end
            inTransaction(conn, function()
                conn:exec([[
                    DELETE FROM activity_events
                    WHERE event_key LIKE 'live:%'
                      AND id NOT IN (
                          SELECT MIN(id) FROM activity_events
                          WHERE event_key LIKE 'live:%'
                          GROUP BY event_type, word, event_time
                      );
                ]])
                conn:exec([[
                    DELETE FROM activity_events
                    WHERE event_key LIKE 'snapshot:%'
                      AND EXISTS (
                          SELECT 1 FROM activity_events AS l
                          WHERE l.event_key LIKE 'live:%'
                            AND l.event_type = activity_events.event_type
                            AND l.word = activity_events.word
                            AND l.event_time BETWEEN activity_events.event_time - ]] .. MATCH_WINDOW .. [[
                                                 AND activity_events.event_time + ]] .. MATCH_WINDOW .. [[
                      );
                ]])
            end)
            setMeta(conn, "dedupe_live_v5", "done")
        end)

        -- 1c. Streak days dated in the future can only come from a clock that was
        --     ahead. They are re-derivable from the stock data if they were real.
        step("future-days", function()
            inTransaction(conn, function()
                runStatement(conn, [[INSERT OR REPLACE INTO flipside_calendar_day_removals
                    SELECT day_key,source FROM activity_days
                    WHERE source='estimated_legacy' AND day_key>?;]],today)
                runStatement(conn,
                    "DELETE FROM activity_days WHERE source = 'estimated_legacy' AND day_key > ?;", today)
            end)
        end)

        -- 2. Streak days that only exist as events (data written by older versions).
        step("days-from-events", function()
            if getMeta(conn, "days_from_events_v3") ~= "done" then
                conn:exec([[
                    INSERT OR IGNORE INTO activity_days (day_key, source)
                    SELECT DISTINCT day_key, 'recorded' FROM activity_events
                    WHERE event_type = 'review';
                ]])
                setMeta(conn, "days_from_events_v3", "done")
            end
        end)

        local vocabulary_ready = false
        step("attach", function() vocabulary_ready = attachVocabulary(conn) end)

        if vocabulary_ready then
            -- 2b. One-time (v5): v4 recovered a word's creation time as if it were a
            -- review (review_time == create_time for a word that was only looked up).
            -- Drop those fake events, and the streak days that only they created.
            -- Days with genuine evidence are re-seeded by the next step.
            step("cleanup-creation-reviews", function()
                if getMeta(conn, "creation_reviews_cleanup_v5") == "done" then return end
                local fake_where = [[
                    e.event_type = 'review'
                    AND e.event_key LIKE 'snapshot:review:%'
                    AND e.event_time = CAST(v.create_time AS INTEGER)
                ]]
                local fake_days = {}
                local stmt = conn:prepare([[
                    SELECT DISTINCT e.day_key
                    FROM main.activity_events AS e
                    JOIN vb.vocabulary AS v ON v.word = e.word
                    WHERE ]] .. fake_where .. ";")
                while true do
                    local row = stmt:step()
                    if not row then break end
                    fake_days[#fake_days + 1] = row[1]
                end
                stmt:close()

                conn:exec([[
                    DELETE FROM main.activity_events
                    WHERE id IN (
                        SELECT e.id
                        FROM main.activity_events AS e
                        JOIN vb.vocabulary AS v ON v.word = e.word
                        WHERE ]] .. fake_where .. [[
                    );
                ]])
                for _, day in ipairs(fake_days) do
                    local left = scalar(conn, [[
                        SELECT COUNT(*) FROM main.activity_events
                        WHERE event_type = 'review' AND day_key = ?;
                    ]], day)
                    if left == 0 then
                        inTransaction(conn,function()
                            runStatement(conn, [[INSERT OR REPLACE INTO main.flipside_calendar_day_removals
                                SELECT day_key,source FROM main.activity_days WHERE day_key=?;]],day)
                            runStatement(conn, "DELETE FROM main.activity_days WHERE day_key = ?;", day)
                        end)
                    end
                end
                setMeta(conn, "creation_reviews_cleanup_v5", "done")
            end)

            -- 3. Idempotently seed all days represented by current stock records.
            -- Run this again after sync so newly imported review dates are included;
            -- this is still one set-based SQL statement, never a per-word Lua loop.
            -- Timestamps in the future (clock errors) never become streak days.
            step("legacy-days", function()
                runStatement(conn, [[
                    INSERT OR IGNORE INTO activity_days (day_key, source)
                    SELECT DISTINCT
                        strftime('%Y-%m-%d', review_time, 'unixepoch', 'localtime'),
                        'estimated_legacy'
                    FROM vb.vocabulary
                    WHERE review_time IS NOT NULL AND review_time > 0
                      AND review_time <= ?
                        AND (review_count > 0 OR review_time > create_time)
                        AND NOT EXISTS (SELECT 1 FROM main.activity_undo_events u
                            WHERE u.word=vb.vocabulary.word AND u.review_time=vb.vocabulary.review_time);
                ]], os.time())
                setMeta(conn, "legacy_seed_day", today)
            end)

            -- 4. Recover same-day additions and latest review timestamps that arrived
            -- through the stock sync path (which doesn't call batchUpdateItems).
            step("snapshot-today", function()
                local reviews, additions = backfillTodayFromVocabulary(conn, os.time())
                last_sync_summary.reviews = reviews or 0
                last_sync_summary.additions = additions or 0
            end)

            -- 5. Words deleted while the patch was not running, including cloud sync.
            step("reconcile", function()
                conn:exec([[
                    DELETE FROM main.activity_events
                    WHERE word <> '' AND word NOT IN (SELECT word FROM vb.vocabulary);
                ]])
                last_sync_summary.removed = scalar(conn, "SELECT changes();")
            end)
        end

        -- 6. Prune old events, once per day. activity_days is kept forever.
        step("prune", function()
            if getMeta(conn, "prune_day") ~= today then
                local cutoff = os.time() - RETENTION_DAYS * 86400
                runStatement(conn, "DELETE FROM activity_events WHERE event_time < ?;", cutoff)
                setMeta(conn, "prune_day", today)
            end
        end)

        -- The micro-module may rely on activity_days alone once this is set.
        step("mark", function() setMeta(conn, "days_synced_v3", "done") end)
    end)
    if conn then pcall(conn.close, conn) end
    if not ok then
        logger.warn("[vocabulary stats] Maintenance failed:", err)
    else
        logger.info("[vocabulary stats] Maintenance finished")
    end
    recoverCalendar()
    touch()
end

----------------------------------------------------------------------------
-- Bridge for the micro-module
----------------------------------------------------------------------------
bridge.flush = function() return flush() == true and #queue == 0 end
bridge.recoverCalendar = recoverCalendar
-- Only called after the flashcard's native commit was read back and verified.
bridge.confirmReview = function(word, stamp, got, count, audit_ok, event_key)
    if type(word) ~= "string" or word == "" or type(got) ~= "boolean"
            or not tonumber(stamp) or not tonumber(count) then return false end
    enqueue({type="review", word=word, time=tonumber(stamp), count=tonumber(count),
        key=event_key, outcome=got and "got" or "forgot"})
    -- Ordinary answers already have a durable Audit record. Keep batching to
    -- avoid another blocking SQLite transaction on every Kindle touch. If
    -- Audit was not confirmed, try to save the activity immediately instead.
    if not audit_ok then return bridge.flush() end
    return true
end
bridge.getBestStreak = function()
    return readBestStreakFromPath(vocabulary_path)
end
bridge.setBestStreak = function(value)
    local best, err = writeBestStreakToPath(vocabulary_path, value)
    if best == nil then error(err or "could not save best streak", 0) end
    touch()
    return best
end
-- A confirmed native Flashcards Undo is relayed by Learning Audit with its
-- exact committed timestamp. Correct only the corresponding Activity event;
-- never reverse a review in the stock Vocabulary Builder here.
bridge.undoReview = function(word, stamped, identity)
    if type(word) ~= "string" or not tonumber(stamped) then return false end
    flush()
    -- Never mark Undo as complete while the matching original attempt could
    -- still be queued for writing. Recovery will retry after a successful flush.
    if #queue > 0 then
        logger.warn("[vocabulary stats] Undo deferred: activity event queue not flushed")
        return false
    end
    if not fileExists(activity_path) then return true end
    local conn, removed = nil, 0
    local ok, err = pcall(function()
        conn = openActivity()
        ensureSchema(conn)
        local ts = math.floor(tonumber(stamped))
        inTransaction(conn, function()
            if identity then
                if type(identity) ~= "string" or not identity:match("^review%-v1:[%w:%-]+$") then error("Invalid Undo identity") end
                local prior = runStatement(conn, [[SELECT word,review_time FROM activity_undo_identities WHERE event_key=?;]], identity)
                if prior then
                    if prior[1]~=word or tonumber(prior[2])~=ts then error("Conflicting Undo identity") end
                    return
                end
                local row = runStatement(conn, [[SELECT id,day_key,word,event_time FROM activity_events
                    WHERE event_key=? AND event_type='review';]], identity)
                if row then
                    if row[3]~=word or tonumber(row[4])~=ts then error("Conflicting Activity review identity") end
                    runStatement(conn, "DELETE FROM activity_events WHERE id=?;", tonumber(row[1]))
                    removed=scalar(conn,"SELECT changes();")
                    local remaining=scalar(conn, [[SELECT COUNT(*) FROM activity_events WHERE event_type='review' AND day_key=?;]],row[2])
                    if removed>0 and remaining==0 then
                        runStatement(conn, [[INSERT OR REPLACE INTO flipside_calendar_day_removals
                            SELECT day_key,source FROM activity_days WHERE day_key=? AND source='recorded';]],row[2])
                        runStatement(conn, [[DELETE FROM activity_days WHERE day_key=? AND source='recorded';]],row[2])
                    end
                end
                runStatement(conn, [[INSERT INTO activity_undo_identities(event_key,word,review_time) VALUES(?,?,?);]],identity,word,ts)
                return
            end
            local applied = scalar(conn, [[SELECT COUNT(*) FROM activity_undo_events
                WHERE word=? AND review_time=?;]], word, ts)
            if applied > 0 then return end
            -- Delete at most ONE attempt. The previous +/-2-second DELETE
            -- could remove several real reviews of the same word, and a
            -- second call after a partial failure could delete yet another.
            local row = runStatement(conn, [[SELECT id, day_key
                FROM activity_events
                WHERE event_type='review' AND word=?
                    AND event_time BETWEEN ? AND ?
                ORDER BY ABS(event_time-?) ASC, id DESC LIMIT 1;]],
                word, ts-2, ts+2, ts)
            if row then
                local id, key = tonumber(row[1]), row[2]
                if id then
                    runStatement(conn, "DELETE FROM activity_events WHERE id=?;", id)
                    removed = scalar(conn, "SELECT changes();")
                    if removed > 0 and type(key) == "string" then
                        local remaining = scalar(conn, [[SELECT COUNT(*) FROM activity_events
                            WHERE event_type='review' AND day_key=?;]], key)
                        if remaining == 0 then
                            runStatement(conn, [[INSERT OR REPLACE INTO flipside_calendar_day_removals
                                SELECT day_key,source FROM activity_days
                                WHERE day_key=? AND source='recorded';]],key)
                            runStatement(conn, [[DELETE FROM activity_days
                                WHERE day_key=? AND source='recorded';]], key)
                        end
                    end
                end
            end
            -- Write the idempotency marker in the SAME transaction as the
            -- deletion, so a crash cannot leave one without the other.
            runStatement(conn, [[INSERT OR IGNORE INTO activity_undo_events
                (word, review_time) VALUES(?,?);]], word, ts)
        end)
    end)
    if conn then pcall(conn.close,conn) end
    if not ok then
        logger.warn("[vocabulary stats] Undo event correction failed:", err)
        return false
    end
    if removed > 0 then touch() end
    -- Absence of a matching event is not a native Undo failure: this device
    -- might never have recorded that exact attempt (older history/sync).
    return true
end

-- Keep direct references to the embedded v7 implementation. Legacy v6
-- patches may redefine the shared "vocabulary_builder_stats" functions on
-- startup, even when FlipSide loaded v7 first.
package.loaded["flipside_activity_stats_v7"] = {
    version = VERSION,
    undoReview = bridge.undoReview,
    flush = bridge.flush,
    recoverCalendar = recoverCalendar,
    readReviewEvidence = readReviewEvidence,
    readCalendarReviewCounts = readCalendarReviewCounts,
    confirmReview = bridge.confirmReview,
}

bridge.sync = function()
    -- Run the same full reconciliation/backfill used after cloud sync and at startup.
    maintenance()
    return last_sync_summary.removed or 0,
        last_sync_summary.reviews or 0,
        last_sync_summary.additions or 0
end

----------------------------------------------------------------------------
-- Hooks
----------------------------------------------------------------------------
local REMOVE_METHODS = { "remove", "removeWord", "deleteWord", "delete", "deleteItem", "removeItem" }
local PURGE_METHODS = { "purge", "clear", "clearAll", "deleteAll", "removeAll", "wipe" }

local function collectWords(arg, out)
    out = out or {}
    if type(arg) == "string" then
        out[#out + 1] = arg
    elseif type(arg) == "table" then
        if type(arg.word) == "string" then
            out[#out + 1] = arg.word
        elseif type(arg.item) == "table" and type(arg.item.word) == "string" then
            out[#out + 1] = arg.item.word
        else
            for _, value in ipairs(arg) do
                if type(value) == "table" or type(value) == "string" then
                    collectWords(value, out)
                end
            end
        end
    end
    return out
end

userpatch.registerPatchPluginFunc("flipside", function(_plugin)
    -- The Vocabulary Builder has already required its local db.lua module when
    -- this callback runs, so require("db") should return that same module table.
    local ok, DB = pcall(require, "flipside_db")
    if not ok or type(DB) ~= "table" then
        logger.warn("[vocabulary stats] Could not access Vocabulary Builder database module")
        if type(_plugin) == "table" then _plugin._flipside_audit_load_failed = true end
        return
    end
    if DB._vocabulary_stats_patch_applied then return end

    local patched = false

    -- Reviews: queue each reviewed word only after the stock update succeeded.
    if type(DB.batchUpdateItems) == "function" then
        local originalBatchUpdateItems = DB.batchUpdateItems
        DB.batchUpdateItems = function(self, items, ...)
            local pending = {}
            local now = os.time()
            for _, item in ipairs(items or {}) do
                local reviewed = item and tonumber(item.review_time)
                if item and item.word and reviewed and reviewed > 0
                    and reviewed <= now + FUTURE_TOLERANCE then
                    local count = tonumber(item.review_count) or 0
                    local created = tonumber(item.create_time)
                    -- review_time == create_time with no reviews is a word that was
                    -- only looked up: an addition, not a review.
                    if count > 0 or not created or reviewed > created then
                        pending[#pending + 1] = {
                            type = "review",
                            time = reviewed,
                            word = item.word,
                            count = count,
                            key = item._flipside_review_key,
                            outcome = (tonumber(item.streak_count) or 0) > 0 and "got" or "forgot",
                        }
                    end
                end
            end
            return after(function()
                for _, event in ipairs(pending) do enqueue(event) end
            end, originalBatchUpdateItems(self, items, ...))
        end
        patched = true
    else
        logger.warn("[vocabulary stats] DB.batchUpdateItems was not found; review tracking is disabled")
        if type(_plugin) == "table" then _plugin._flipside_audit_load_failed = true end
    end

    -- New words: counted only if the word was absent before the stock insert.
    if type(DB.insertOrUpdate) == "function" then
        local originalInsertOrUpdate = DB.insertOrUpdate
        DB.insertOrUpdate = function(self, entry, ...)
            local word = type(entry) == "table" and entry.word or nil
            local existed = true
            if type(word) == "string" then
                local found = canonicalWord(word)
                if found ~= false then existed = found ~= nil end
            end
            return after(function()
                if type(word) ~= "string" or existed then return end
                local stored = canonicalWord(word)
                if type(stored) == "string" then
                    enqueue({
                        type = "add",
                        time = tonumber(entry.time) or os.time(),
                        word = stored,
                        outcome = "new",
                    })
                end
            end, originalInsertOrUpdate(self, entry, ...))
        end
        patched = true
    else
        logger.warn("[vocabulary stats] DB.insertOrUpdate was not found; new-word tracking is disabled")
        if type(_plugin) == "table" then _plugin._flipside_audit_load_failed = true end
    end

    -- Deleting a word: remove its activity too.
    for _, name in ipairs(REMOVE_METHODS) do
        local original = DB[name]
        if type(original) == "function" then
            DB[name] = function(self, arg, ...)
                local words = collectWords(arg)
                return after(function()
                    for _, word in ipairs(words) do
                        enqueue({ type = "delete", word = word })
                    end
                    scheduleReconcile()
                end, original(self, arg, ...))
            end
            patched = true
        end
    end

    -- Cloud sync merges databases through DB.onSync rather than batchUpdateItems.
    -- The callback replaces/merges the stock data but never emits review events.
    if type(DB.onSync) == "function" then
        local originalOnSync = DB.onSync
        local function packReturns(...)
            return { n = select("#", ...), ... }
        end
        DB.onSync = function(local_path, cached_path, income_path, ...)
            -- This field is a historical record, so merge it with max(): a sync
            -- from either device must not erase the larger Best streak value.
            local shared_best = math.max(
                readBestStreakFromPath(local_path),
                readBestStreakFromPath(cached_path),
                readBestStreakFromPath(income_path))
            local recovery_ok, recovered = pcall(recoverCalendar, true)
            if not recovery_ok or recovered ~= true then
                logger.warn("[vocabulary stats] Pre-sync calendar recovery incomplete; merge cancelled")
                Diag.report("ERROR", "ACTIVITY_SYNC_RECOVERY_FAILED", {stage="before_merge"},
                    "Calendar evidence could not be preserved; card merge cancelled")
                return false
            end
            local results = packReturns(originalOnSync(local_path, cached_path, income_path, ...))
            if results[1] then
                local ok, value, err = pcall(writeBestStreakToPath, local_path, shared_best)
                if not ok or value == nil then
                    logger.warn("[vocabulary stats] Could not merge shared best streak:", ok and err or value)
                end
            end
            if results[1] and type(auditBridge)=="table" then
                if type(auditBridge.noteStreakSync)=="function" then
                    local ok,err=pcall(auditBridge.noteStreakSync)
                    if not ok then logger.warn("[vocabulary stats] Streak sync marker:",err) end
                end
                if type(auditBridge.captureStreakScheduleQuietly)=="function" then
                    scheduleIn(2,auditBridge.captureStreakScheduleQuietly)
                end
            end
            if results[1] then
                -- A committed merge is not rolled back here. If recovery fails,
                -- keep the merged local DB and pre-sync backup; the caller must
                -- not publish it as a successful cloud sync. A retry is safe.
                local post_ok, post_recovered = pcall(recoverCalendar, true)
                if not post_ok or post_recovered ~= true then
                    Diag.report("ERROR", "ACTIVITY_SYNC_RECOVERY_FAILED", {stage="after_merge"},
                        "Cards merged locally; calendar recovery incomplete; upload cancelled")
                    scheduleReconcile()
                    return false
                end
            end
            scheduleReconcile()
            return unpack(results, 1, results.n)
        end
        patched = true
    end

    -- Bulk operations whose exact scope we cannot know: reconcile afterwards.
    for _, name in ipairs(PURGE_METHODS) do
        local original = DB[name]
        if type(original) == "function" then
            DB[name] = function(self, ...)
                return after(scheduleReconcile, original(self, ...))
            end
            patched = true
        end
    end

    if patched then
        DB._vocabulary_stats_patch_applied = true
        if not scheduleIn(STARTUP_DELAY, maintenance) then
            maintenance()
        end
        logger.info("[vocabulary stats] Activity tracking enabled (v" .. VERSION .. ")")
    end
end, "activity_stats")

    end
    initializeEmbeddedActivityRecorder()
end

-- One-folder chooser used exclusively from Appearance > Sync settings.
-- No account secrets are copied: only an account reference and chosen path.
local function chooseAuditFolder(plugin, completion)
    local cs, err = cloudGetPlugin(plugin)
    if not cs then
        if completion then completion(false, err) end
        return false
    end
    cs:onShowCloudStorageList(function(chosen)
        if type(chosen) ~= "table" or type(chosen.type) ~= "string"
                or type(chosen.url) ~= "string" then
            if completion then completion(false, "No folder selected") end
            return
        end
        local selection = {
            type = chosen.type, name = chosen.name, address = chosen.address,
            username = chosen.username, url = chosen.url,
        }
        local ok, err = pcall(function()
            cloud_settings:saveSetting("selected_folder", selection)
            cloud_settings:flush()
        end)
        if completion then completion(ok, ok and selection or err) end
    end)
    return true
end
local function selectedAuditFolder()
    return cloud_settings:readSetting("selected_folder")
end
return {
    syncNow = function(plugin, completion)
        return cloudSyncNow(plugin, nil, true, completion)
    end,
    chooseFolder = chooseAuditFolder,
    getFolder = selectedAuditFolder,
    -- Share only the KOReader cloud transport adapter with Calendar.
    -- An explicit folder can be resolved without modifying Statistics settings.
    getCloudTransport = cloudServer,
    getCloudService = cloudGetPlugin,
}
