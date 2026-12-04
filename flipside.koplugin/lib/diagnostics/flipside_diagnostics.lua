-- FlipSide Diagnostics v1: lightweight, always-on failure reports.
-- Purely observational. Never modifies review, audit, sync or CRAM data.
-- All disk writes are contained in protected calls and occur ONLY on alerts.
local Diagnostics = {}
local logger = require("logger")
local DataStorage = require("datastorage")
local util = require("util")
local MAX_BYTES = 128 * 1024
local KEEP_BACKUPS = 2
local HISTORY_MAX = 16
local history, recent = {}, {}
local writing, storage_warning_sent = false, false
local file_path

local definitions = {
    PLUGIN_LOAD_FAILED = {"A FlipSide module failed to load.", "The plugin may not open.", "Check the named module and disable incompatible older patches."},
    CRAM_STORE_OPEN_FAILED = {"The saved CRAM progress could not be opened or verified.", "CRAM is unavailable; the previous file must not be overwritten.", "Back up cram_progress.lua and inspect its readable copy and .old backup."},
    CRAM_CHECKPOINT_FAILED = {"The CRAM checkpoint could not be verified after saving.", "Recent training progress may not be durable.", "Keep KOReader open; check storage space and permissions."},
    CRAM_CATALOG_UNAVAILABLE = {"The complete flashcard catalog could not be loaded.", "CRAM is paused to avoid discarding saved words.", "Check database availability and reopen the collection."},
    CRAM_MISS_NOT_SAVED = {"A missed card could not be saved to both CRAM queues.", "The normal review or Practice answer may be saved without CRAM progress.", "Inspect the checkpoint error; do not delete saved settings."},
    CRAM_QUEUE_INCONSISTENT = {"Saved CRAM queue has missing, repeated, or invalid entries.", "Restoring the queue may omit a word or progress.", "Back up the original cram_progress.lua and its .old file before changing anything."},
    CRAM_COUNTER_UNAVAILABLE = {"CRAM counts cannot be calculated from current storage/catalog.", "A dash may appear instead of a number.", "Confirm a full catalog and readable CRAM progress file."},
    CRAM_TRAINING_COUNTER_FAILED = {"Independent CRAM training statistics did not save.", "The training queue may be safe but attempt counts could differ.", "Check settings write permissions."},
    CRAM_UNDO_FAILED = {"Undo could not restore a CRAM queue checkpoint.", "CRAM may contain a stale missed word; the native Undo is independent.", "Retain the checkpoint and logs for recovery."},
    CRAM_PREFERENCE_FAILED = {"CRAM mode or placement could not be saved.", "The new option may not persist after restart.", "Check settings storage and retry."},
    SRS_ANSWER_FAILED = {"The native answer handler did not commit the review.", "This review should not be counted as saved.", "Check the Vocabulary Builder database and native handler error."},
    SRS_COMMIT_UNVERIFIED = {"A submitted review could not be verified for Undo.", "The answer may have committed but Undo metadata is incomplete.", "Inspect the native SQLite review row; do not resubmit blindly."},
    LEARNING_AUDIT_ERROR = {"Learning Analysis did not confirm a review event.", "The SRS review may be saved without matching accuracy history.", "Check the audit event journal and database."},
    LEARNING_AUDIT_DB_FAILED = {"A Learning Analysis database operation raised an error.", "History or statistics may be incomplete until repaired.", "Inspect SQLite error and journal; keep all existing databases."},
    LEARNING_AUDIT_CACHE_FAILED = {"The accuracy cache tracking trigger could not be prepared.", "Accuracy may need a slower fallback query.", "Inspect the SQL engine error; do not clear the database."},
    UNDO_SRS_FAILED = {"Native Undo could not safely restore the review.", "The review is not confirmed restored.", "Inspect the original answer and current SQLite row."},
    UNDO_STATS_PENDING = {"Native Undo completed, but statistics correction did not.", "Learning Analysis or Activity Stats still needs a safe retry.", "Keep undo_statistics_recovery.lua and inspect the exact error."},
    UNDO_JOURNAL_FAILED = {"Protected Undo recovery journal could not be opened or saved.", "Automatic repair of statistics may not be durable.", "Back up the journal and its .old file; check storage."},
    UNDO_REPLAY_INCOMPLETE = {"A pending Undo statistics correction could not be replayed.", "An older accuracy entry may remain pending.", "Inspect Learning Analysis and the recovery journal."},
    UNDO_DUAL_HISTORY_FAILED = {"Adaptive Retrieval statistics did not revert with Undo.", "Model-specific accuracy may be inconsistent.", "Inspect the retrieval-history settings file."},
    CLOUD_SYNC_STAGE_FAILED = {"A Cloud Sync stage failed.", "The related component might not be synchronized.", "Review stage result and retry only after the previous transfer ends."},
    CLOUD_SYNC_TIMEOUT = {"A Cloud Sync stage did not complete before the timeout.", "New transfers are blocked to avoid overlapping writes.", "Restart KOReader before another sync."},
    CLOUD_SYNC_CACHE_FAILED = {"Cloud upload succeeded but the local sync cache copy failed.", "A later sync may need to recompare remote and local files.", "Check free storage, backup and local cache."},
    CLOUD_SYNC_RELOAD_FAILED = {"Sync finished but the visible card list could not refresh.", "The display may show stale words until reopening.", "Reopen the Flashcards view."},
    APP_UI_ERROR = {"A FlipSide UI operation failed.", "This screen might not update correctly.", "Check the recorded function and traceback."},
}

-- Only non-identifying state fields are accepted. Never accept word, book,
-- sentence, account, URL, filename or cloud credentials from the caller.
local allowed = {
    mode=true, timing=true, stage=true, practice=true, retry=true,
    queue=true, pending=true, count=true, status=true, has_catalog=true,
    journal=true, native_saved=true, stats_saved=true, attempt=true,
    answer=true, version=true, result=true, stage_index=true,
}
local function cleanValue(value)
    if type(value) == "boolean" then return tostring(value) end
    if type(value) == "number" then
        if value ~= value then return "invalid-number" end
        return tostring(value)
    end
    if type(value) == "string" then
        -- Values are deliberately short enumeration-like tokens, not raw data.
        if #value > 40 or not value:match("^[%w_%- ]+$") then return "[private]" end
        return value
    end
    return "[omitted]"
end
local function safeContext(ctx)
    local items = {}
    if type(ctx) ~= "table" then return "none" end
    for key in pairs(allowed) do
        if ctx[key] ~= nil then
            items[#items + 1] = key .. "=" .. cleanValue(ctx[key])
        end
    end
    table.sort(items)
    return #items > 0 and table.concat(items, ", ") or "none"
end
local function scrub(text)
    text = tostring(text or "unspecified error")
    -- Keep function names and line numbers, but not personal paths, URLs,
    -- credentials or content from books/SQLite values.
    text = text:gsub("[%a][%w+.-]*://[^%s]+", "[private-url]")
    text = text:gsub("([Pp]assword%s*[:=]%s*)[^,%s;]+", "%1[redacted]")
    text = text:gsub("([Tt]oken%s*[:=]%s*)[^,%s;]+", "%1[redacted]")
    text = text:gsub("([Aa]uthorization%s*[:=]%s*)[^,%s;]+", "%1[redacted]")
    text = text:gsub("([Uu]sername%s*[:=]%s*)[^,%s;]+", "%1[redacted]")
    text = text:gsub("([Ww]ord%s*[:=]%s*)[^,%s;]+", "%1[private]")
    text = text:gsub("([Bb]ook%s*[:=]%s*)[^,%s;]+", "%1[private]")
    text = text:gsub("'[^'\n]+'", "'[private-text]'")
    text = text:gsub('"[^"\n]+"', '"[private-text]"')
    text = text:gsub("[/\\][%w_ %-%./\\]+[/\\]([%w_.%-]+%.lua)", "[path]/%1")
    -- Keep a bounded amount of diagnostic context on e-ink devices.
    return text:sub(1, 2400)
end
local function addHistory(area, action, ctx)
    history[#history + 1] = string.format("%s %-12s %-23s %s",
        os.date("%H:%M:%S"), tostring(area):sub(1, 12),
        tostring(action):sub(1, 23), safeContext(ctx))
    if #history > HISTORY_MAX then table.remove(history, 1) end
end
function Diagnostics.event(area, action, ctx)
    -- In RAM only: there is no flash write for a normal answer or redraw.
    local ok = pcall(addHistory, area, action, ctx)
    return ok
end
local function logPath()
    if file_path then return file_path end
    local dir = DataStorage:getSettingsDir() .. "/flipside"
    util.makePath(dir)
    file_path = dir .. "/diagnostics.log"
    return file_path
end
local function rotate(path)
    local f = io.open(path, "rb")
    if not f then return end
    local bytes = f:seek("end") or 0
    f:close()
    if bytes < MAX_BYTES then return end
    os.remove(path .. "." .. KEEP_BACKUPS)
    for i = KEEP_BACKUPS - 1, 1, -1 do
        os.rename(path .. "." .. i, path .. "." .. (i + 1))
    end
    local moved, err = os.rename(path, path .. ".1")
    if not moved then error("log rotation failed: " .. tostring(err)) end
end
local function writeRecord(record)
    local path = logPath()
    rotate(path)
    local out, err = io.open(path, "ab")
    if not out then error("diagnostic file cannot be opened: " .. tostring(err)) end
    local wrote, reason = out:write(record)
    local flushed, flusherr = out:flush()
    local closed, closeerr = out:close()
    if not wrote or not flushed or not closed then
        error("diagnostic write failed: " .. tostring(reason or flusherr or closeerr))
    end
end
function Diagnostics.report(level, code, ctx, detail)
    if writing then return false end
    writing = true
    local ok, result = pcall(function()
        local now = os.time()
        local severity = level == "CRITICAL" and "CRITICAL"
            or level == "ERROR" and "ERROR" or "WARNING"
        code = type(code) == "string" and code or "UNKNOWN"
        if not code:match("^[A-Z0-9_]+$") then code = "UNKNOWN" end
        local rate_key = severity .. ":" .. code
        if recent[rate_key] and now - recent[rate_key] < 10 then
            return false -- bound repeated errors and flash writes
        end
        recent[rate_key] = now
        local entry = definitions[code]
            or {"The operation failed; the exact cause is not verified.",
                "A FlipSide function may be unavailable.", "Inspect the error and source line."}
        local lines = {
            "=== FLIPSIDE DIAGNOSTIC v1 ===",
            "Time: " .. os.date("%Y-%m-%d %H:%M:%S", now),
            "Level: " .. severity,
            "Code: " .. code,
            "Observed: " .. entry[1],
            "Impact: " .. entry[2],
            "Suggested check: " .. entry[3],
            "State: " .. safeContext(ctx),
            "Runtime detail (sanitized): " .. scrub(detail),
            "Call location (may be a catch point, not the root cause):",
            scrub(debug and debug.traceback and debug.traceback("", 3) or "No Lua traceback available"),
            "Recent FlipSide operations (no card text):",
        }
        for _, event in ipairs(history) do lines[#lines + 1] = event end
        lines[#lines+1] = "=== END FLIPSIDE DIAGNOSTIC ===\n\n"
        local record = table.concat(lines, "\n")
        writeRecord(record)
        -- Link to the same error code in KOReader crash.log.
        if severity == "CRITICAL" or severity == "ERROR" then
            logger.err("FlipSide diagnostics: " .. code .. " (see settings/flipside/diagnostics.log)")
        else
            logger.warn("FlipSide diagnostics: " .. code .. " (see settings/flipside/diagnostics.log)")
        end
        return true
    end)
    writing = false
    if not ok then
        if not storage_warning_sent then
            storage_warning_sent = true
            pcall(logger.err, "FlipSide diagnostics: log storage unavailable (diagnostic report could not be written)")
        end
        return false
    end
    return result
end
-- Sleep/wake trace: disk writes are limited to lifecycle edges and a bounded
-- number of suspicious redraw requests. Not a per-frame logger.
-- A separate record type avoids claiming that every native screensaver
-- refresh is an error. Records include only code location / window classes.
function Diagnostics.sleepEvent(code, state, detail)
    if writing then return false end
    writing = true
    local ok = pcall(function()
        code = type(code) == "string" and code:upper() or "SLEEP_EVENT"
        if not code:match("^[A-Z0-9_]+$") then code = "SLEEP_EVENT" end
        local record = table.concat({
            "=== FLIPSIDE SLEEP TRACE v2 ===",
            "Time: " .. os.date("%Y-%m-%d %H:%M:%S"),
            "Event: " .. code,
            "State: " .. scrub(state),
            "Origin / detail: " .. scrub(detail),
            "=== END SLEEP TRACE ===\n\n",
        }, "\n")
        writeRecord(record)
        -- In addition to the dedicated trace, make suspicious FlipSide
        -- redraws discoverable in KOReader's own crash/verbose logs.
        if code == "FLIPSIDE_DIRTY_WHILE_SLEEP"
                or code == "FLIPSIDE_DRAW_BLOCKED"
                or code == "FLIPSIDE_WINDOW_SHOWN_DURING_SLEEP" then
            pcall(logger.warn, "FlipSide sleep trace: " .. code
                .. " (see settings/flipside/diagnostics.log)")
        end
    end)
    writing = false
    return ok
end

-- Read-only integrity check. Never repairs a queue, never writes to the
-- CRAM checkpoint, never includes words in the report. Called on startup.
function Diagnostics.inspectCramSnapshots(snapshots)
    if type(snapshots) ~= "table" then return false end
    local bad, inspected = 0, 0
    for key, snapshot in pairs(snapshots) do
        if inspected >= 120 then break end -- hard cap on corrupt files
        inspected = inspected + 1
        local seen = {}
        if type(key) ~= "string" or type(snapshot) ~= "table"
                or snapshot.version ~= 1 or type(snapshot.queue) ~= "table"
                or type(snapshot.completed) ~= "table" then
            bad = bad + 1
        else
            for _, field in ipairs({"queue", "completed"}) do
                local entries = snapshot[field]
                local max = math.min(#entries, 2500)
                for i = 1, max do
                    local entry = entries[i]
                    if type(entry) ~= "table" or type(entry.word) ~= "string"
                            or entry.word == "" or seen[entry.word] then
                        bad = bad + 1
                    else
                        seen[entry.word] = true
                        if field == "queue" and (type(entry.streak) ~= "number"
                                or entry.streak < 0) then bad = bad + 1 end
                    end
                end
            end
        end
    end
    if bad > 0 then
        Diagnostics.report("ERROR", "CRAM_QUEUE_INCONSISTENT",
            {stage="store_open", count=bad},
            "Read-only queue validation found invalid or duplicate entries")
    end
    return bad == 0
end
function Diagnostics.path()
    -- Read-only path helper; no file is created until there is a problem.
    local ok, result = pcall(logPath)
    return ok and result or nil
end
-- Opt-in stability trace. Separate from legacy diagnostic logs. Never accept
-- raw labels, errors, widget text, paths, identifiers, credentials or words.
local trace_enabled, trace_ui, trace_path = false, nil, nil
local trace_seq, trace_busy = 0, false
local trace_ids = setmetatable({}, {__mode="k"})
local next_id = 0
local last_sample = {}
local events = {start=true,show=true,shown=true,close=true,closed=true,dirty=true,
    menu_tap=true,main_menu_geometry=true,back=true,outside=true,auto_capture=true,auto_enqueue=true,
    auto_kick=true,auto_tick=true,auto_block=true,auto_block_detail=true,auto_wait_access=true,auto_access_changed=true,auto_manual_success=true,auto_manual_success_deferred=true,auto_schedule=true,auto_toggle=true,
    auto_suspend=true,auto_resume=true,auto_network=true,auto_result=true,
    lookup=true,lookup_popup=true,dictionary_action=true,center_mask=true,auto_phase=true,auto_gate=true,auto_runner=true,auto_transport=true}
local codes = {missing_api_key=true,invalid_provider=true,invalid_key=true,invalid_token_response=true,invalid_model=true,plan_permission_missing=true,subscription_not_configured=true,refresh_expired=true,oauth_invalid_grant=true,configuration=true,permission=true,session_expired=true,subscription_model_missing=true,subscription_not_connected=true,quota=true,tls=true,storage_error=true,worker_error=true,authentication=true,rate_limit=true,provider_overload=true,
    model_unavailable=true,network=true,interrupted=true,timeout=true,
    worker_exception=true,cursor_unavailable=true,cursor_corrupt=true,
    cursor_write_failed=true,cursor_ahead_of_inbox=true,cursor_behind_compacted_inbox=true,
    storage_unavailable=true,queue_unavailable=true,job_identity_changed=true,
    prepare_failed=true,runner_busy=true,card_deleted=true,context_changed=true,
    invalid_context=true,existing_meaning=true,deleted_today=true,target_met=true,
    disabled=true,sleeping=true,scheduled=true,blocked=true,manual=true,
    paused=true,running=true,completed=true,failed=true,saved=true,skipped=true,
    idle=true,none=true,unknown=true,ui=true,partial=true,full=true,fast=true,
    flashui=true,flashpartial=true,a2=true,auto=true,all=true,
    search=true,cram=true,advance=true,recall=true,stats=true,calendar=true,cloud=true,ai=true,style=true,exit=true,
    collection=true,appearance=true,practice=true,waiting_manual=true,waiting_provider=true,waiting_network=true,waiting_setup=true,waiting_authentication=true,waiting_model=true,waiting_ai=true}
-- Only fixed phase/policy/route/error tokens are emitted. Never log raw errors.
for v in ('off cover handoff access_wait empty_inbox head_found head_existing head_created head_skipped attach_begin attach_ok attach_failed start_runner cursor_ack access_signal manual_signal signal_refused claim_begin claim_ok claim_failed prepare_begin prepare_ok config_ready prompt_ready generate_begin generate_returned generate_failed callback_received callback_ignored callback_exception commit_begin commit_result journal_begin journal_result runner_error reconcile_begin reconcile_result transport_begin transport_rejected transport_result transport_callback_error fork_begin fork_ok fork_failed poll_begin abort pipe_invalid worker_finished busy_retry busy subprocess_unavailable subprocess_error invalid_subprocess_result start_exception invalid_callback invalid_request invalid_prompt request_deadline network_error tls_verification_failed ca_bundle_unavailable transport_unavailable cancelled empty_response malformed_response truncated_response duplicate_meaning cefr constraint provider_error invalid_definition invalid_response invalid_json invalid_stream output_truncated incomplete_stream response_too_large provider_stopped retry_auto requeue retry_response retry_prompt retry_model retry_later pause manual none api subscription generate add openai anthropic google gemini deepseek cloudflare configuration prepare prompt start request response storage runner recovery settings_unavailable settings_invalid settings_write_failed refresh_failed jwks_unavailable token_exchange_failed no_queue queue_complete callback_notification_exception'):gmatch('%S+') do codes[v]=true end
for v in ("dict_build_show dict_build_hidden dict_init_begin dict_init_end dict_show dict_restore_begin dict_restore_closed dict_restore_switch dict_restore_end dict_change_begin dict_change_end dict_close dict_tap_shield dict_tap_pass dict_callback dict_no_button dict_invalid_word dict_add_failed dict_added dict_remove_requested dict_remove_done"):gmatch("%S+") do codes[v]=true end
local numeric = {button_id=true,table_id=true,result_index=true,status=true,id=true,top=true,depth=true,x=true,y=true,w=true,h=true,
    lookup_bytes=true,selected_bytes=true,context_bytes=true,pending=true,
    completed=true,quantity=true,delay=true,cursor=true,elapsed=true,retry_after=true,
    screen_w=true,screen_h=true,layout_w=true,layout_h=true,target_x=true,target_y=true,
    top_gap=true,bottom_gap=true,left_gap=true,right_gap=true}
local flags = {enabled=true,ok=true,manual=true,active=true,sleeping=true,
    scheduled=true,parked=true,blocked=true,concealed=true,external_patch=true,
    has_event=true,same=true,background=true,accepted=true,button_present=true,button_enabled=true,hit_button=true,selection_shield=true,action_remove=true,measured=true,cropped=true}
local function traceId(w)
    if type(w)~='table' then return 0 end
    if not trace_ids[w] then next_id=next_id+1;trace_ids[w]=next_id end
    return trace_ids[w]
end
local function traceOrigin()
    local caller,patch=nil,false
    if debug and debug.getinfo then
        for level=3,22 do
            local info=debug.getinfo(level,'Sl');if not info then break end
            local src=info.source or ''
            local name=src:match('([%w_]+%.lua)$')
            if not caller and name and (src:find('flipside.koplugin/',1,true) or src:match('^@lib/') or src:match('^@ai/')) and name:match('^flipside_')
                and name~='flipside_diagnostics.lua' and name~='flipside_sleep_trace.lua' then
                caller=name..':'..math.max(0,info.currentline or 0)
            end
            if src:find('/patches/',1,true) or src:find('\\patches\\',1,true) then patch=true end
        end
    end
    return caller,patch
end
function Diagnostics.traceEnabled() return trace_enabled end
function Diagnostics.trace(event, fields)
    if not trace_enabled or trace_busy or not events[event] then return false end
    trace_busy=true
    local ok,result=pcall(function()
        local caller,patch=traceOrigin()
        local data={event, 'source='..(caller or 'native_or_unknown')}
        if patch then data[#data+1]='external_patch=true' end
        fields=type(fields)=='table' and fields or {}
        for k,v in pairs(fields) do
            if numeric[k] and type(v)=='number' and v==v and math.abs(v)<1e10 then
                data[#data+1]=k..'='..string.format('%.2f',v)
            elseif flags[k] and type(v)=='boolean' then data[#data+1]=k..'='..tostring(v)
            elseif (k=='sequence' or k=='slot' or k=='claim') and type(v)=='number' and v>=0 and v<=9007199254740991 and v%1==0 then
                data[#data+1]=k..'='..string.format('%.0f',v)
            elseif k=='code' or k=='mode' or k=='phase' or k=='policy' or k=='route' or k=='category' then
                data[#data+1]=k..'='..(type(v)=='string' and codes[v] and v or 'unknown')
            end
        end
        table.sort(data)
        local line=table.concat(data,' ')
        -- Repeated redraw/tick observations are sampled; actions are not.
        local now=os.time()
        if event=='dirty' or event=='auto_tick' or event=='auto_schedule' or event=='center_mask' or event=='auto_gate' then
            local sample=last_sample[event]
            if sample and sample.line==line and now-sample.time<(event=='auto_gate' and 10 or 2) then return true end
            last_sample[event]={line=line,time=now}
        end
        trace_seq=trace_seq+1
        rotate(trace_path)
        local f=assert(io.open(trace_path,'ab'))
        local written=f:write(os.date('%Y-%m-%d %H:%M:%S')..' #'..trace_seq..' '..line..'\n')
        local closed=f:close()
        return written~=nil and closed~=nil
    end)
    trace_busy=false
    return ok and result or false
end
-- Read-only, opt-in probe. Identifiers are process-local counters, never text.
function Diagnostics.dictionaryTrace(phase, popup, ges)
    if not trace_enabled or trace_busy or type(popup) ~= 'table' or popup.is_wiki then return false end
    local ok, result = pcall(function()
        local t = popup.button_table
        local button
        if type(t) == 'table' then
            if type(t.getButtonById) == 'function' then
                local found, value = pcall(t.getButtonById, t, 'flipside')
                if found then button = value end
            end
            if not button and type(t.button_by_id) == 'table' then button = t.button_by_id.flipside end
        end
        local fields = {phase=phase,id=traceId(popup),table_id=traceId(t),button_id=traceId(button),
            button_present=type(button)=='table',result_index=popup.dict_index,
            selection_shield=popup._flipside_tap_fallback_shield==true,
            action_remove=popup._flipside_action_state==false}
        if type(button)=='table' then
            fields.button_enabled=button.enabled~=false
            local d,p=button.dimen, type(ges)=='table' and ges.pos
            if d and p and type(d.x)=='number' and type(d.y)=='number' and type(d.w)=='number' and type(d.h)=='number' and type(p.x)=='number' and type(p.y)=='number' then
                fields.hit_button=p.x>=d.x and p.x<d.x+d.w and p.y>=d.y and p.y<d.y+d.h
            end
        end
        local stack=trace_ui and trace_ui._window_stack
        if type(stack)=='table' then fields.depth=#stack;fields.top=traceId(stack[#stack] and stack[#stack].widget) end
        return Diagnostics.trace('dictionary_action',fields)
    end)
    return ok and result or false
end
local function traceOwned(w)
    return type(w)=='table' and (w.name=='vocab_flashcards' or w._fs_popup_owned
        or w._fs_standard_menu or w._fs_floating_owner or w._flipside_settings_popup)
end
local function observeUI(ui,event,w,mode,region)
    local caller,patch=traceOrigin()
    local stack=ui._window_stack
    local depth=type(stack)=='table' and #stack or 0
    local top=depth>0 and stack[depth] and stack[depth].widget
    local relevant=caller or traceOwned(w) or (type(w)=='table' and trace_ids[w])
    if not relevant and type(stack)=='table' then
        for i=1,depth do
            local v=stack[i] and stack[i].widget
            if traceOwned(v) then relevant=true;break end
        end
    end
    if not relevant then return end
    local fields={id=traceId(w),top=traceId(top),depth=depth,external_patch=patch}
    if event=='dirty' then fields.mode=mode; if w=='all' then fields.code='all' end end
    local rect=type(region)=='table' and region or type(w)=='table' and w.dimen
    if type(rect)=='table' then for _,k in ipairs({'x','y','w','h'}) do fields[k]=rect[k] end end
    Diagnostics.trace(event,fields)
end
function Diagnostics.installStabilityTrace(ui,device)
    if trace_ui then return true end
    local ok,enabled=pcall(function()
        local dir=DataStorage:getSettingsDir()..'/flipside'
        local marker=io.open(dir..'/trace.enabled','rb')
        if not marker then return false end
        marker:close();trace_path=dir..'/stability-trace.log';return true
    end)
    if not ok or not enabled or type(ui)~='table' then return false end
    trace_enabled=true;trace_ui=ui
    -- Opt-in process-local observers only. Native methods still run exactly
    -- once, with original arguments, return values and exceptions unchanged.
    for _,spec in ipairs({{'show','show','shown'},{'close','close','closed'},{'setDirty','dirty'}}) do
        local method,before,after=spec[1],spec[2],spec[3]
        local native=ui[method]
        if type(native)=='function' then
            ui[method]=function(self,w,...)
                pcall(observeUI,self,before,w,...)
                if not after then return native(self,w,...) end
                local function finished(...)
                    pcall(observeUI,self,after,w)
                    return ...
                end
                return finished(native(self,w,...))
            end
        end
    end
    local fields={}
    pcall(function() fields.w=device.screen:getWidth();fields.h=device.screen:getHeight() end)
    Diagnostics.trace('start',fields)
    return true
end
return Diagnostics
