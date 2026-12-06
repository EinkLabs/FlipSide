local DataStorage = require("datastorage")
local Device = require("device")
local SQ3 = require("lua-ljsqlite3/init")
local LuaData = require("luadata")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local db_location = DataStorage:getSettingsDir() .. "/flipside/vocabulary_builder.sqlite3"

local DB_SCHEMA_VERSION = 20240905
local VOCABULARY_DB_SCHEMA = [[
    -- To store looked up words
    CREATE TABLE IF NOT EXISTS vocabulary (
        word          TEXT NOT NULL UNIQUE,
        title_id      INTEGER,
        create_time   INTEGER NOT NULL,
        review_time   INTEGER,
        due_time      INTEGER NOT NULL,
        review_count  INTEGER NOT NULL DEFAULT 0,
        prev_context  TEXT,
        next_context  TEXT,
        streak_count  INTEGER NOT NULL DEFAULT 0,
        highlight     TEXT,
        PRIMARY KEY(word)
    );
    CREATE TABLE IF NOT EXISTS title (
        id            INTEGER NOT NULL UNIQUE,
        name          TEXT UNIQUE,
        filter        INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY(id)
    );
    CREATE INDEX IF NOT EXISTS due_time_index ON vocabulary(due_time);
    CREATE INDEX IF NOT EXISTS title_name_index ON title(name);
]]

-- Explicit deletion evidence lives in the same SQLite database as the cards.
-- Keep the original schema version and remote filename: this is an additive
-- table, created idempotently for existing installations. Never infer a
-- deletion from a missing row, an old cache or a restored database.
local DELETION_SCHEMA = [[
    CREATE TABLE IF NOT EXISTS flipside_card_deletions (
        word TEXT NOT NULL,
        create_time INTEGER NOT NULL,
        PRIMARY KEY(word, create_time)
    );
]]

-- Creation time is the existing card incarnation identifier. If an explicit
-- re-add collides with a locally known deleted incarnation (e.g. same second),
-- reserve another identifier; keep the actual review/due timestamps unchanged.
local function newCreationTime(conn, word, time)
    local stmt = conn:prepare([[SELECT 1 FROM flipside_card_deletions
        WHERE word = ? AND create_time = ?;]])
    local ok, result = pcall(function()
        local candidate = time
        while true do
            stmt:bind(word, candidate)
            local found = stmt:step()
            stmt:clearbind():reset()
            if not found then return candidate end
            candidate = candidate + 1
        end
    end)
    stmt:close()
    if not ok then error(result, 0) end
    return result
end

local VocabularyBuilder = {
    path = db_location
}

function VocabularyBuilder:init()
    VocabularyBuilder:createDB()
end

function VocabularyBuilder:selectCount(vocab_widget)
    local db_conn = SQ3.open(db_location)
    local sql
    if vocab_widget.search_text_sql then
        sql = "SELECT count(0) FROM vocabulary WHERE word LIKE '" .. vocab_widget.search_text_sql .. "'"
    else
        local where_clause = vocab_widget:check_reverse() and " WHERE due_time <= " .. vocab_widget.reload_time or ""
        sql = "SELECT count(0) FROM vocabulary INNER JOIN title ON filter=true AND title_id=id" .. where_clause .. ";"
    end
    local count = tonumber(db_conn:rowexec(sql))
    db_conn:close()
    return count
end

function VocabularyBuilder:createDB()
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local db_conn = SQ3.open(db_location)
    -- Make it WAL, if possible
    if Device:canUseWAL() then
        db_conn:exec("PRAGMA journal_mode=WAL;")
    else
        db_conn:exec("PRAGMA journal_mode=TRUNCATE;")
    end
    -- Create db
    db_conn:exec(VOCABULARY_DB_SCHEMA)
    -- Check version
    local db_version = tonumber(db_conn:rowexec("PRAGMA user_version;"))
    -- Version zero may also belong to an old database whose metadata was
    -- lost. Verify and migrate its actual columns instead of assuming that
    -- every version-zero database has a brand-new schema.
    if db_version == nil then
        pcall(db_conn.close, db_conn)
        error("Cannot determine FlipSide database schema version")
    end
    if db_version < DB_SCHEMA_VERSION then
        -- Atomic, idempotent upgrade. Never claim a new schema version after a
        -- failed ALTER/UPDATE; SQLite rolls back ALL migration steps together.
        local in_transaction = false
        local function columns(table_name)
            local result = db_conn:exec("PRAGMA table_info(" .. table_name .. ");")
            if type(result) ~= "table" or type(result.name) ~= "table" then
                error("Cannot inspect FlipSide " .. table_name .. " schema")
            end
            local present = {}
            for _, name in ipairs(result.name) do present[tostring(name)] = true end
            return present
        end
        local function addColumn(table_name, present, column_name, sql)
            if not present[column_name] then
                db_conn:exec(sql)
                present[column_name] = true
            end
        end
        local function migrate()
            db_conn:exec("BEGIN IMMEDIATE;")
            in_transaction = true
            local v = columns("vocabulary")
            local t = columns("title")
            if db_version < 20220608 then
                addColumn("vocabulary", v, "prev_context", "ALTER TABLE vocabulary ADD prev_context TEXT;")
                addColumn("vocabulary", v, "next_context", "ALTER TABLE vocabulary ADD next_context TEXT;")
                addColumn("vocabulary", v, "title_id", "ALTER TABLE vocabulary ADD title_id INTEGER;")
                if v.book_title then
                    db_conn:exec("INSERT OR IGNORE INTO title (name) SELECT DISTINCT book_title FROM vocabulary;")
                    db_conn:exec("UPDATE vocabulary SET title_id = (SELECT id FROM title WHERE name = book_title) WHERE title_id IS NULL;")
                    db_conn:exec("ALTER TABLE vocabulary DROP COLUMN book_title;")
                    v.book_title = nil
                end
            end
            if db_version < 20220730 then
                addColumn("title", t, "filter", "ALTER TABLE title ADD filter INTEGER NOT NULL DEFAULT 1;")
            end
            if db_version < 20221002 and not v.streak_count then
                db_conn:exec("ALTER TABLE vocabulary ADD streak_count INTEGER NULL DEFAULT 0;")
                db_conn:exec("UPDATE vocabulary SET streak_count = review_count;")
                v.streak_count = true
            end
            if db_version < 20240905 then
                addColumn("vocabulary", v, "highlight", "ALTER TABLE vocabulary ADD highlight TEXT;")
            end
            -- Missing columns in a partially upgraded legacy DB must not be
            -- disguised by an updated PRAGMA user_version.
            v, t = columns("vocabulary"), columns("title")
            for _, col in ipairs({"word", "title_id", "create_time", "review_time",
                    "due_time", "review_count", "prev_context", "next_context",
                    "streak_count", "highlight"}) do
                if not v[col] then error("FlipSide migration missing vocabulary." .. col) end
            end
            for _, col in ipairs({"id", "name", "filter"}) do
                if not t[col] then error("FlipSide migration missing title." .. col) end
            end
            db_conn:exec("CREATE INDEX IF NOT EXISTS title_id_index ON vocabulary(title_id);")
            if tostring(db_conn:rowexec("PRAGMA quick_check;")) ~= "ok" then
                error("FlipSide migration database integrity check failed")
            end
            db_conn:exec(string.format("PRAGMA user_version=%d;", DB_SCHEMA_VERSION))
            db_conn:exec("COMMIT;")
            in_transaction = false
        end
        local ok, err = pcall(migrate)
        if not ok then
            if in_transaction then pcall(db_conn.exec, db_conn, "ROLLBACK;") end
            pcall(db_conn.close, db_conn)
            logger.warn("FlipSide database migration safely aborted:", err)
            error("FlipSide database migration failed; original version preserved: " .. tostring(err))
        end
    end
    db_conn:exec(DELETION_SCHEMA)
    db_conn:close()
end

function VocabularyBuilder:insertLookupData(db_conn)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local file_path = DataStorage:getSettingsDir() .. "/lookup_history.lua"

    local lookup_history = LuaData:open(file_path, "LookupHistory")
    if lookup_history:has("lookup_history") then
        local lookup_history_table = lookup_history:readSetting("lookup_history")
        local book_titles = {}
        local stmt = db_conn:prepare("INSERT INTO title (name) values (?);")
        for i = #lookup_history_table, 1, -1 do
            local book_title = lookup_history_table[i].book_title or ""
            if not book_titles[book_title] then
                stmt:bind(book_title)
                stmt:step()
                stmt:clearbind():reset()
                book_titles[book_title] = true
            end
        end

        local words = {}
        local insert_sql = [[INSERT OR REPLACE INTO vocabulary
                            (word, title_id, create_time, due_time, review_time) values
                            (?, (SELECT id FROM title WHERE name = ?), ?, ?, ?);]]
        stmt = db_conn:prepare(insert_sql)
        for i = #lookup_history_table, 1, -1 do
            local value = lookup_history_table[i]
            if not words[value.word] then
                stmt:bind(value.word, value.book_title or "", newCreationTime(db_conn, value.word, value.time), value.time + 5*60, value.time)
                stmt:step()
                stmt:clearbind():reset()
                words[value.word] = true
            end
        end

    end
end

function VocabularyBuilder:_select_items(items, start_idx, reload_time, search_text)
    local conn = SQ3.open(db_location)
    local sql
    if search_text then
        sql = string.format("SELECT * FROM vocabulary INNER JOIN title ON title_id = title.id WHERE word LIKE '%s' LIMIT 32 OFFSET %d", search_text, start_idx-1)
    elseif not reload_time then
        sql = string.format("SELECT * FROM vocabulary INNER JOIN title ON title_id = title.id AND filter = true ORDER BY due_time limit %d OFFSET %d;", 32, start_idx-1)
    else
        sql = string.format([[SELECT * FROM vocabulary INNER JOIN title
                              ON title_id = title.id AND filter = true
                              WHERE due_time <= ]] .. reload_time ..
                            " ORDER BY due_time desc limit %d OFFSET %d;", 32, start_idx-1)
    end

    local results = conn:exec(sql)
    conn:close()
    if not results then return end

    local current_time = os.time()

    for i = 1, #results.word do
        local item = items[start_idx+i-1]
        if item and not item.word then
            item.word = results.word[i]
            item.review_count = math.max(0, tonumber(results.review_count[i]))
            item.streak_count = math.max(0, tonumber(results.streak_count[i]))
            item.book_title = results.name[i] or ""
            item.highlight = results.highlight[i]
            item.create_time = tonumber( results.create_time[i])
            item.review_time = nil --use this field to flag change
            item.due_time = tonumber(results.due_time[i])
            item.is_dim = tonumber(results.due_time[i]) > current_time
            item.prev_context = results.prev_context[i]
            item.next_context = results.next_context[i]
            item.got_it_callback = function(item_input)
                VocabularyBuilder:gotOrForgot(item_input, true)
            end
            item.forgot_callback = function(item_input)
                VocabularyBuilder:gotOrForgot(item_input, false)
            end
            item.remove_callback = function(item_input)
                VocabularyBuilder:remove(item_input)
            end
        end
    end


end

function VocabularyBuilder:select_items(vocab_widget, start_idx, end_idx)
    local items = vocab_widget.item_table
    local start_cursor
    if #items == 0 then
        start_cursor = 0
    else
        for i = start_idx+1, end_idx do
            if not items[i].word then
                start_cursor = i
                break
            end
        end
    end

    if not start_cursor then return end
    self:_select_items(items, start_cursor, vocab_widget:check_reverse() and vocab_widget.reload_time, vocab_widget.search_text_sql)
end


function VocabularyBuilder:gotOrForgot(item, isGot)
    local current_time = os.time()

    local due_time
    local target_review_count = math.max(item.review_count + (isGot and 1 or -1), 0)
    local target_count = isGot and item.streak_count + 1 or 0
    if target_count == 0 then
        due_time = current_time + 5 * 60
    elseif target_count == 1 then
        due_time = current_time + 30 * 60
    elseif target_count == 2 then
        due_time = current_time + 12 * 3600
    elseif target_count == 3 then
        due_time = current_time + 24 * 3600
    elseif target_count == 4 then
        due_time = current_time + 48 * 3600
    elseif target_count == 5 then
        due_time = current_time + 96 * 3600
    elseif target_count == 6 then
        due_time = current_time + 24 * 7 * 3600
    elseif target_count == 7 then
        due_time = current_time + 24 * 15 * 3600
    else
        due_time = current_time + 24 * 3600 * 30 * 2 ^ (math.min(target_count - 8, 6))
    end

    item.last_streak_count = item.streak_count
    item.last_review_count = item.review_count
    item.last_review_time = item.review_time
    item.last_due_time = item.due_time

    item.streak_count = target_count
    item.review_count = target_review_count
    item.review_time = current_time
    item.due_time = due_time
end

function VocabularyBuilder:batchUpdateItems(items)
    -- Closing the list also calls this method with no dirty reviews.
    -- Keep the discovery cache in that case; actual writes still invalidate
    -- before execution, and the file revision covers orphan-title cleanup.
    local batchCache=package.loaded.flipside_ai_batch_cache
    local invalidated=false
    local sql = [[UPDATE vocabulary
                SET review_count = ?,
                    streak_count = ?,
                    review_time = ?,
                        due_time = ?
                    WHERE word = ?;]]

    local conn = SQ3.open(db_location)
    local stmt, verify
    local dirty = {}
    local in_transaction = false
    local ok, err = pcall(function()
        for _, item in ipairs(items) do
            if item.review_time then dirty[#dirty + 1] = item end
        end
        if #dirty > 0 then
            conn:exec("BEGIN IMMEDIATE;")
            in_transaction = true
            stmt = conn:prepare(sql)
            verify = conn:prepare([[SELECT review_count, streak_count, review_time, due_time
                FROM vocabulary WHERE word = ?;]])
            for _, item in ipairs(dirty) do
                if batchCache and not invalidated then batchCache.invalidate();invalidated=true end
                stmt:bind(item.review_count, item.streak_count, item.review_time, item.due_time, item.word)
                stmt:step()
                stmt:clearbind():reset()
                verify:bind(item.word)
                local saved = verify:step()
                if not saved or tonumber(saved[1]) ~= tonumber(item.review_count)
                        or tonumber(saved[2]) ~= tonumber(item.streak_count)
                        or tonumber(saved[3]) ~= tonumber(item.review_time)
                        or tonumber(saved[4]) ~= tonumber(item.due_time) then
                    error("FlipSide: review write verification failed", 0)
                end
                verify:clearbind():reset()
            end
            stmt:close(); stmt = nil
            verify:close(); verify = nil
        end
        conn:exec("DELETE FROM title WHERE NOT EXISTS( SELECT title_id FROM vocabulary WHERE id = title_id );")
        if in_transaction then
            conn:exec("COMMIT;")
            in_transaction = false
        end
        -- Audit hooks rely on this flag; only clear it after COMMIT.
        for _, item in ipairs(dirty) do item.review_time = nil end
    end)
    if stmt then pcall(stmt.close, stmt) end
    if verify then pcall(verify.close, verify) end
    if in_transaction then pcall(conn.exec, conn, "ROLLBACK;") end
    local closed, close_err = pcall(conn.close, conn)
    if not ok then error(err, 0) end
    if not closed then logger.warn("FlipSide: database close after review:", close_err) end

end

function VocabularyBuilder:insertOrUpdate(entry)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local conn = SQ3.open(db_location)
    local stmt = conn:prepare("INSERT OR IGNORE INTO title (name) VALUES (?);")
    stmt:bind(entry.book_title)
    stmt:step()
    stmt:clearbind():reset()

    stmt = conn:prepare([[INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time, prev_context, next_context, highlight)
                        VALUES (?, (SELECT id FROM title WHERE name = ?), ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(word) DO UPDATE SET title_id = excluded.title_id,
                        create_time = excluded.create_time,
                        review_count = MAX(review_count-1, 0),
                        streak_count = 0,
                        due_time = ?,
                        prev_context = ifnull(nullif(excluded.prev_context, ''), prev_context),
                        next_context = ifnull(nullif(excluded.next_context, ''), next_context),
                        highlight = ifnull(nullif(excluded.highlight, ''), highlight);]]);
    stmt:bind(entry.word, entry.book_title, newCreationTime(conn, entry.word, entry.time), entry.time+300, entry.time,
              entry.prev_context, entry.next_context, entry.highlight, entry.time+300)
    stmt:step()
    stmt:clearbind():reset()
    conn:close()
end

-- Refresh only missing/short captured book context. Never modify any
-- SRS fields, title assignment, creation time, or review counters.
function VocabularyBuilder:updateContextOnly(word, prev_context, next_context, highlight)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    if type(word) ~= "string" or word == "" then return false end
    if type(prev_context) ~= "string" and type(next_context) ~= "string" then return false end
    local conn = SQ3.open(db_location)
    local stmt = conn:prepare([[UPDATE vocabulary SET
        prev_context = COALESCE(NULLIF(?, ''), prev_context),
        next_context = COALESCE(NULLIF(?, ''), next_context),
        highlight = COALESCE(NULLIF(?, ''), highlight)
        WHERE word = ?;]])
    stmt:bind(prev_context, next_context, highlight, word)
    stmt:step()
    stmt:close()
    conn:close()
    return true
end

function VocabularyBuilder:hasWord(word)
    local conn = SQ3.open(db_location)
    local sql = [[SELECT title.name as book_title, vocabulary.word, create_time, review_time, due_time, review_count, streak_count, prev_context, next_context, highlight
          FROM vocabulary INNER JOIN title ON title_id = title.id WHERE word = ?]]
    local stmt = conn:prepare(sql)
    stmt:bind(word)
    local result = stmt:step()
    stmt:close()
    conn:close()
    if result then
        return {
            book_title = result[1],
            word = result[2],
            create_time = tonumber(result[3]),
            review_time = tonumber(result[4]),
            due_time = tonumber(result[5]),
            review_count = tonumber(result[6]),
            streak_count = tonumber(result[7]),
            prev_context = result[8],
            next_context = result[9],
            highlight = result[10],
        }
    else
        return nil
    end
end

function VocabularyBuilder:toggleBookFilter(ids)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local id_string = ""
    for key, _ in pairs(ids) do
        id_string = id_string .. (id_string == "" and "" or ",") .. key
    end
    local conn = SQ3.open(db_location)
    conn:exec("UPDATE title SET filter = (filter | 1) - (filter & 1) WHERE id in ("..id_string..");")
    conn:close()
end

function VocabularyBuilder:updateBookIdOfWord(word, id)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    if not word or type(id) ~= "number" then return end
    local conn = SQ3.open(db_location)
    local stmt = conn:prepare("UPDATE vocabulary SET title_id = ? WHERE word = ?;")
    stmt:bind(id, word)
    stmt:step()
    stmt:clearbind():reset()
    conn:close()
end

function VocabularyBuilder:insertNewBook(title)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local conn = SQ3.open(db_location)
    local stmt = conn:prepare("INSERT INTO title (name) VALUES (?);")
    stmt:bind(title):step()
    stmt:clearbind():reset()
    stmt = conn:prepare("SELECT id FROM title WHERE name = ?")
    local result = stmt:bind(title):step()
    stmt:clearbind():reset()
    conn:close()
    return tonumber(result[1])
end

function VocabularyBuilder:changeBookTitle(old_title, title)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local conn = SQ3.open(db_location)
    local stmt = conn:prepare("UPDATE title SET name = ? WHERE name = ?;")
    stmt:bind(title, old_title):step()
    stmt:clearbind():reset()
    conn:close()
end

function VocabularyBuilder:selectBooks()
    local conn = SQ3.open(db_location)
    local sql = string.format("SELECT * FROM title")

    local results = conn:exec(sql)
    conn:close()

    local items = {}
    if not results then return items end

    for i = 1, #results.id do
        table.insert(items, {
            id = tonumber(results.id[i]),
            name = results.name[i],
            filter = tonumber(results.filter[i]) ~= 0
        })
    end
    return items
end

function VocabularyBuilder:hasFilteredBook()
    local conn = SQ3.open(db_location)
    local has_filter = tonumber(conn:rowexec("SELECT count(0) FROM title WHERE filter = false limit 1;"))
    conn:close()
    return has_filter ~= 0
end

function VocabularyBuilder:remove(item)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    -- Capture the original highlight before removing the vocabulary row.
    -- All individual deletion entry points use this same private DB method.
    local before = self:hasWord(item.word)
    local conn = SQ3.open(db_location)
    local stmt
    local ok, why = pcall(function()
        conn:exec("BEGIN IMMEDIATE;")
        -- Record only a card that actually exists. Both writes must commit
        -- together, including when a card has no saved meanings.
        stmt = conn:prepare([[INSERT OR IGNORE INTO flipside_card_deletions (word, create_time)
            SELECT word, create_time FROM vocabulary WHERE word = ?;]])
        stmt:bind(item.word)
        stmt:step()
        stmt:close(); stmt = nil
        stmt = conn:prepare("DELETE FROM vocabulary WHERE word = ? ;")
        stmt:bind(item.word)
        stmt:step()
        stmt:close(); stmt = nil
        conn:exec("COMMIT;")
    end)
    if not ok then
        if stmt then pcall(stmt.close, stmt) end
        pcall(conn.exec, conn, "ROLLBACK;")
        pcall(conn.close, conn)
        error(why, 0)
    end
    conn:close()
    -- Never touch definitions on a failed or no-op card deletion. Verify
    -- the committed removal before writing either independent meaning store.
    if not before or self:hasWord(item.word) then return end
    local failed = false
    local function cleanup(module, method, ...)
        local args = {...}
        local n = select('#', ...)
        local ok, result = pcall(function()
            return require(module)[method]((unpack or table.unpack)(args,1,n))
        end)
        if not ok or result ~= true then
            failed = true
            logger.warn("FlipSide: deleted card meaning cleanup failed:", module)
        end
    end
    cleanup("flipside_ai_context_store", "clearWord", before.word)
    cleanup("flipside_saved_meanings", "deleteForCard", before.word, before.highlight)
    if failed then
        -- The card removal already committed. Report a partial failure
        -- without claiming it was rolled back or crashing the reader.
        pcall(function()
            local UI = require("ui/uimanager")
            UI:nextTick(function()
                UI:show(require("ui/widget/infomessage"):new{
                    text="Card deleted, but some saved meanings could not be removed. Check local storage.",
                    timeout=5,
                })
            end)
        end)
    end
end

function VocabularyBuilder:resetProgress()
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local conn = SQ3.open(db_location)
    local due_time = os.time()
    conn:exec(string.format("UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = %d;", due_time))
    conn:close()
end

-- A destructive clean MUST have a verified, consistent SQLite snapshot.
-- VACUUM INTO includes committed WAL pages, unlike a file-system copy of
-- a live .sqlite3 file. All backups are outside the installable plugin tree.
function VocabularyBuilder:purge()
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local conn = SQ3.open(db_location)
    if not conn then error("Cannot open FlipSide cards database; nothing was deleted") end
    local in_transaction = false
    local function work()
        local backup_dir = DataStorage:getSettingsDir() .. "/flipside/clean-backups"
        local kind = lfs.attributes(backup_dir, "mode")
        if kind ~= "directory" then
            if kind then error("FlipSide backup directory is not a directory") end
            local made, why = lfs.mkdir(backup_dir)
            if not made and lfs.attributes(backup_dir, "mode") ~= "directory" then
                error("Cannot create FlipSide backup directory: " .. tostring(why))
            end
        end
        local before_words = tonumber(conn:rowexec("SELECT COUNT(*) FROM vocabulary;"))
        local before_titles = tonumber(conn:rowexec("SELECT COUNT(*) FROM title;"))
        if before_words == nil or before_titles == nil then
            error("Cannot count FlipSide records before clean")
        end
        local stamp = os.date("!%Y%m%dT%H%M%SZ")
        local backup_path
        for i = 0, 999 do
            local candidate = backup_dir .. "/cards-before-clean-" .. stamp .. "-" .. i .. ".sqlite3"
            if not lfs.attributes(candidate, "mode") then
                backup_path = candidate
                break
            end
        end
        if not backup_path then error("Could not reserve a unique FlipSide backup filename") end
        -- The SQLite engine creates a consistent, standalone DB copy.
        conn:exec("VACUUM main INTO '" .. backup_path:gsub("'", "''") .. "';")
        local snapshot = SQ3.open(backup_path)
        if not snapshot then error("Cannot reopen the FlipSide clean backup") end
        local valid, why = pcall(function()
            if tostring(snapshot:rowexec("PRAGMA integrity_check;")) ~= "ok" then
                error("Backup integrity check failed")
            end
            if tonumber(snapshot:rowexec("SELECT COUNT(*) FROM vocabulary;")) ~= before_words
                or tonumber(snapshot:rowexec("SELECT COUNT(*) FROM title;")) ~= before_titles then
                error("Backup record counts do not match live FlipSide data")
            end
        end)
        pcall(snapshot.close, snapshot)
        if not valid then error("FlipSide clean backup unverified: " .. tostring(why)) end
        conn:exec("BEGIN IMMEDIATE;")
        in_transaction = true
        -- Refuse to delete any rows added between creating the snapshot and
        -- acquiring the write transaction.
        if tonumber(conn:rowexec("SELECT COUNT(*) FROM vocabulary;")) ~= before_words
            or tonumber(conn:rowexec("SELECT COUNT(*) FROM title;")) ~= before_titles then
            error("Cards changed during backup; clean cancelled")
        end
        conn:exec([[INSERT OR IGNORE INTO flipside_card_deletions (word, create_time)
            SELECT word, create_time FROM vocabulary;
            DELETE FROM vocabulary; DELETE FROM title;]])
        conn:exec("COMMIT;")
        in_transaction = false
        logger.info("FlipSide clean completed; verified backup:", backup_path)
        return true
    end
    local ok, result = pcall(work)
    if in_transaction then pcall(conn.exec, conn, "ROLLBACK;") end
    pcall(conn.close, conn)
    if not ok then
        logger.warn("FlipSide clean cancelled, data preserved:", result)
        error(result, 0)
    end
    return result
end


-- Synchronization
function VocabularyBuilder.onSync(local_path, cached_path, income_path, options)
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    -- we try to open income db
    local conn_income = SQ3.open(income_path)
    local ok1, v1 = pcall(conn_income.rowexec, conn_income, "PRAGMA schema_version")
    if not ok1 or tonumber(v1) == 0 then
        -- no income db or wrong db, first time sync
        logger.dbg("vocabbuilder open income DB failed", v1)
        conn_income:close()
        return true
    end

    -- Handle possible inconsistensies in db version
    pcall(conn_income.exec, conn_income, "ALTER TABLE vocabulary ADD highlight TEXT;")

    local sql = "attach '" .. income_path:gsub("'", "''") .."' as income_db;"
    conn_income:close()
    -- cached_path is kept for callers' compatibility, but never used as
    -- evidence of deletion. The same merge works after a partial restore.
    -- Legacy remote DBs have no deletion table; treat them as empty evidence.
    sql = sql .. "BEGIN IMMEDIATE;" .. DELETION_SCHEMA .. [[
        CREATE TABLE IF NOT EXISTS income_db.flipside_card_deletions (
            word TEXT NOT NULL,
            create_time INTEGER NOT NULL,
            PRIMARY KEY(word, create_time)
        );
        INSERT OR IGNORE INTO main.flipside_card_deletions (word, create_time)
            SELECT word, create_time FROM income_db.flipside_card_deletions;
        -- Only explicitly deleted incarnations are removed, not a newly
        -- added version of the same word or an absent cached row.
        DELETE FROM main.vocabulary WHERE EXISTS (
            SELECT 1 FROM main.flipside_card_deletions AS d
            WHERE d.word = vocabulary.word AND d.create_time = vocabulary.create_time
        );
        DELETE FROM income_db.vocabulary WHERE EXISTS (
            SELECT 1 FROM main.flipside_card_deletions AS d
            WHERE d.word = income_db.vocabulary.word AND d.create_time = income_db.vocabulary.create_time
        );
    ]]
    local conn = SQ3.open(local_path)
    local ok3, v3 = pcall(conn.exec, conn, "PRAGMA schema_version")
    if not ok3 or tonumber(v3) == 0 then
        -- no local db, this is an error
        logger.err("vocabbuilder open local DB", v3)
        conn:close()
        return false
    end

    sql = sql .. [[
        -- We merge the local db with income db to form the synced db.
        -- First we do the books
        INSERT INTO title (name) SELECT name FROM income_db.title WHERE name NOT IN (SELECT name FROM title);

        -- Then update income db's book title id references
        UPDATE income_db.vocabulary SET title_id = ifnull(
            (SELECT mid FROM (
                SELECT m.id as mid, title_id as i_tid FROM title as m -- main db
                INNER JOIN income_db.title as i -- income db
                ON m.name = i.name
                LEFT JOIN income_db.vocabulary
                on title_id = i.id
            ) WHERE income_db.vocabulary.title_id = i_tid
        ) , title_id);

        -- Then we merge the income_db's contents into the local db
        INSERT INTO vocabulary
              (word, create_time, review_time, due_time, review_count, prev_context, next_context, title_id, streak_count, highlight)
        SELECT word, create_time, review_time, due_time, review_count, prev_context, next_context, title_id, streak_count, highlight
        FROM income_db.vocabulary WHERE true
        ON CONFLICT(word) DO UPDATE SET
        due_time = CASE WHEN create_time = excluded.create_time THEN
            CASE WHEN REVIEW_REMOTE_WINS THEN excluded.due_time ELSE due_time END
            ELSE MAX(due_time, excluded.due_time) END,
        review_count = CASE
            WHEN create_time = excluded.create_time THEN
                CASE WHEN REVIEW_REMOTE_WINS THEN excluded.review_count ELSE review_count END
            ELSE review_count + excluded.review_count
        END,
        prev_context = ifnull(excluded.prev_context, prev_context),
        next_context = ifnull(excluded.next_context, next_context),
        highlight = ifnull(excluded.highlight, highlight),
        streak_count = CASE WHEN create_time = excluded.create_time THEN
            CASE WHEN REVIEW_REMOTE_WINS THEN excluded.streak_count ELSE streak_count END
            WHEN review_time > excluded.review_time THEN streak_count
            ELSE excluded.streak_count
        END,
        review_time = CASE WHEN create_time = excluded.create_time THEN
            CASE WHEN REVIEW_REMOTE_WINS THEN excluded.review_time ELSE review_time END
            ELSE MAX(review_time, excluded.review_time) END,
        create_time = excluded.create_time, -- existing duplicate-incarnation policy
        title_id = excluded.title_id -- use remote in case re-assignable book id be supported
    ]]
    -- For the same card incarnation, pick the complete review tuple from one
    -- side. Never combine a newer Forgot with an older, later due date or
    -- a higher counter. Timestamp ties prefer earlier due, then lower streak
    -- and counter, independent of the direction of sync. Legacy NULL times
    -- rank before known timestamps. Distinct incarnations retain the existing
    -- duplicate policy; explicit deletion evidence still commits atomically.
    local remote_wins = [[(COALESCE(excluded.review_time, -1) > COALESCE(vocabulary.review_time, -1)
            OR (COALESCE(excluded.review_time, -1) = COALESCE(vocabulary.review_time, -1)
                AND (excluded.due_time, COALESCE(excluded.streak_count, 0), excluded.review_count)
                    < (vocabulary.due_time, COALESCE(vocabulary.streak_count, 0), vocabulary.review_count)))]]
    sql = sql:gsub("REVIEW_REMOTE_WINS", function() return remote_wins end)
    -- Deletion evidence and the merge commit together; SQL errors roll back.
    local applied, merge_err = pcall(function()
        conn:exec(sql)
        conn:exec("COMMIT;")
    end)
    if not applied then
        pcall(conn.exec, conn, "ROLLBACK;")
        pcall(conn.close, conn)
        logger.warn("FlipSide: card merge rolled back:", tostring(merge_err))
        return false
    end
    conn:exec("DETACH income_db;")
    conn:exec("PRAGMA temp_store = 2;") -- use memory for temp files
    -- Avoid an expensive full-database VACUUM on Kindle cloud sync.
    -- The SQLite data merge above is unchanged; only compaction is optional.
    if not (options and options.skip_vacuum) then
        local ok, errmsg = pcall(conn.exec, conn, "VACUUM;")
        if not ok then logger.warn("Failed compacting vocab database:", errmsg) end
    end
    conn:close()
    return true
end

VocabularyBuilder:init()

return VocabularyBuilder
