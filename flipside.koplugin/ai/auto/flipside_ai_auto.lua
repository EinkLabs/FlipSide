-- Auto AI Define 7.13: origin-qualified detection and durable inbox.
-- No API, timers, or meaning lookups; still OFF by default.
local M = {setting_key = 'flipside_auto_ai_enabled'}
local function active(ui, settings)
    return type(ui) == 'table' and ui.document ~= nil and ui.document ~= false
        and settings ~= nil and settings:readSetting(M.setting_key) == true
end
function M.capture(ui, settings, db, word, title, origin)
    if origin ~= 'manual_reading' and origin ~= 'automatic_lookup' then return nil end
    if not active(ui, settings) or type(word) ~= 'string' or word == '' then return nil end
    -- Called ONLY after the engine found no existing exact word and completed
    -- its normal insert. Read the committed row, never a mutable selection.
    local row = db:hasWord(word)
    if type(row) ~= 'table' or row.word ~= word or row.book_title ~= title
        or type(row.create_time) ~= 'number' then return nil end
    return {word = row.word, book_title = row.book_title, created = row.create_time,
        prev_context = row.prev_context, next_context = row.next_context,
        highlight = row.highlight, origin = origin}
end
function M.record(event, settings)
    if type(event) ~= 'table' or not settings or settings:readSetting(M.setting_key) ~= true then return false end
    return require('flipside_ai_auto_queue').enqueue(event)
end
return M
