-- FlipSide module registry and installation-relative paths (Lua 5.1/LuaJIT).
-- Keep canonical require keys stable across moves; update the registry and
-- STRUCTURE.json together. No global package.path or package.loaded rewrites.
local M = {}
local source = debug.getinfo(1, "S").source
local root = assert(source:match("^@(.*)lib/core/flipside_loader%.lua$"),
    "FlipSide: cannot determine installation root")
if root == "" then root = "./" end
local registry = {
    ["flipside_ai_auto"] = "ai/auto/flipside_ai_auto.lua",
    ["flipside_ai_auto_monitor"] = "ai/auto/flipside_ai_auto_monitor.lua",
    ["flipside_ai_auto_queue"] = "ai/auto/flipside_ai_auto_queue.lua",
    ["flipside_ai_auto_ui"] = "ai/auto/flipside_ai_auto_ui.lua",
    ["flipside_ai_auto_worker"] = "ai/auto/flipside_ai_auto_worker.lua",
    ["flipside_ai_batch_baseline"] = "ai/batch/flipside_ai_batch_baseline.lua",
    ["flipside_ai_batch_cache"] = "ai/batch/flipside_ai_batch_cache.lua",
    ["flipside_ai_batch_diagnostics"] = "ai/batch/flipside_ai_batch_diagnostics.lua",
    ["flipside_ai_batch_discovery"] = "ai/batch/flipside_ai_batch_discovery.lua",
    ["flipside_ai_batch_popup"] = "ai/batch/flipside_ai_batch_popup.lua",
    ["flipside_ai_batch_queue"] = "ai/batch/flipside_ai_batch_queue.lua",
    ["flipside_ai_batch_recovery"] = "ai/batch/flipside_ai_batch_recovery.lua",
    ["flipside_ai_batch_runner"] = "ai/batch/flipside_ai_batch_runner.lua",
    ["flipside_ai_batch_service"] = "ai/batch/flipside_ai_batch_service.lua",
    ["flipside_ai_batch_storage"] = "ai/batch/flipside_ai_batch_storage.lua",
    ["flipside_ai_batch_typography"] = "ai/batch/flipside_ai_batch_typography.lua",
    ["flipside_ai_batch_worker"] = "ai/batch/flipside_ai_batch_worker.lua",
    ["flipside_cefr_lexicon"] = "ai/definitions/flipside_cefr_lexicon.lua",
    ["flipside_ai_cefr_review"] = "ai/definitions/flipside_ai_cefr_review.lua",
    ["flipside_ai_config"] = "ai/settings/flipside_ai_config.lua",
    ["flipside_ai_context"] = "ai/context/flipside_ai_context.lua",
    ["flipside_ai_context_popup"] = "ai/context/flipside_ai_context_popup.lua",
    ["flipside_ai_context_store"] = "ai/context/flipside_ai_context_store.lua",
    ["flipside_ai_define"] = "ai/definitions/flipside_ai_define.lua",
    ["flipside_ai_define_view"] = "ai/definitions/flipside_ai_define_view.lua",
    ["flipside_ai_definition_only"] = "ai/definitions/flipside_ai_definition_only.lua",
    ["flipside_ai_device_auth"] = "ai/auth/flipside_ai_device_auth.lua",
    ["flipside_ai_device_menu"] = "ai/auth/flipside_ai_device_menu.lua",
    ["flipside_ai_device_store"] = "ai/auth/flipside_ai_device_store.lua",
    ["flipside_ai_device_worker"] = "ai/auth/flipside_ai_device_worker.lua",
    ["flipside_ai_fast"] = "ai/providers/flipside_ai_fast.lua",
    ["flipside_ai_generation_log"] = "ai/definitions/flipside_ai_generation_log.lua",
    ["flipside_ai_generation_metadata"] = "ai/definitions/flipside_ai_generation_metadata.lua",
    ["flipside_ai_local_settings"] = "ai/settings/flipside_ai_local_settings.lua",
    ["flipside_ai_languages"] = "ai/settings/flipside_ai_languages.lua",
    ["flipside_ai_meaning_cards"] = "ai/definitions/flipside_ai_meaning_cards.lua",
    ["flipside_ai_meaning_pages"] = "ai/definitions/flipside_ai_meaning_pages.lua",
    ["flipside_ai_model_discovery"] = "ai/providers/flipside_ai_model_discovery.lua",
    ["flipside_ai_models"] = "ai/providers/flipside_ai_models.lua",
    ["flipside_ai_preferences"] = "ai/settings/flipside_ai_preferences.lua",
    ["flipside_ai_providers"] = "ai/providers/flipside_ai_providers.lua",
    ["flipside_ai_reading"] = "ai/context/flipside_ai_reading.lua",
    ["flipside_ai_response"] = "ai/definitions/flipside_ai_response.lua",
    ["flipside_ai_sections"] = "ai/definitions/flipside_ai_sections.lua",
    ["flipside_ai_settings"] = "ai/settings/flipside_ai_settings.lua",
    ["flipside_ai_siwc"] = "ai/auth/flipside_ai_siwc.lua",
    ["flipside_ai_siwc_crypto"] = "ai/auth/flipside_ai_siwc_crypto.lua",
    ["flipside_ai_siwc_menu"] = "ai/auth/flipside_ai_siwc_menu.lua",
    ["flipside_ai_siwc_store"] = "ai/auth/flipside_ai_siwc_store.lua",
    ["flipside_ai_smooth_frame"] = "ai/definitions/flipside_ai_smooth_frame.lua",
    ["flipside_ai_transport"] = "ai/providers/flipside_ai_transport.lua",
    ["flipside_calendar_cloud"] = "lib/sync/flipside_calendar_cloud.lua",
    ["flipside_card_meanings"] = "lib/cards/flipside_card_meanings.lua",
    ["flipside_compat"] = "lib/core/flipside_compat.lua",
    ["flipside_cram_cloud"] = "lib/sync/flipside_cram_cloud.lua",
    ["flipside_cram_store"] = "lib/review/flipside_cram_store.lua",
    ["flipside_db"] = "lib/database/flipside_db.lua",
    ["flipside_diagnostics"] = "lib/diagnostics/flipside_diagnostics.lua",
    ["flipside_dialog_design"] = "lib/ui/flipside_dialog_design.lua",
    ["flipside_dictionary_char_selection"] = "lib/dictionary/flipside_dictionary_char_selection.lua",
    ["flipside_dictionary_locks"] = "lib/dictionary/flipside_dictionary_locks.lua",
    ["flipside_dictionary_reference"] = "lib/dictionary/flipside_dictionary_reference.lua",
    ["flipside_dictionary_touch_offset"] = "lib/dictionary/flipside_dictionary_touch_offset.lua",
    ["flipside_engine"] = "lib/core/flipside_engine.lua",
    ["flipside_flashcards"] = "lib/cards/flipside_flashcards.lua",
    ["flipside_floating_review_menu"] = "lib/ui/flipside_floating_review_menu.lua",
    ["flipside_font_picker"] = "lib/ui/flipside_font_picker.lua",
    ["flipside_frame_cover"] = "lib/ui/flipside_frame_cover.lua",
    ["flipside_full_sentence"] = "lib/cards/flipside_full_sentence.lua",
    ["flipside_import"] = "lib/database/flipside_import.lua",
    ["flipside_intensive"] = "lib/review/flipside_intensive.lua",
    ["flipside_learning_audit"] = "lib/statistics/flipside_learning_audit.lua",
    ["flipside_mainmenu_style"] = "lib/ui/flipside_mainmenu_style.lua",
    ["flipside_meaning_editor"] = "lib/dictionary/flipside_meaning_editor.lua",
    ["flipside_meanings_popup"] = "lib/dictionary/flipside_meanings_popup.lua",
    ["flipside_migrate"] = "lib/database/flipside_migrate.lua",
    ["flipside_popup_dismiss"] = "lib/ui/flipside_popup_dismiss.lua",
    ["flipside_popup_header"] = "lib/ui/flipside_popup_header.lua",
    ["flipside_quick_cefr"] = "ai/definitions/flipside_quick_cefr.lua",
    ["flipside_quick_cefr_words"] = "ai/definitions/flipside_quick_cefr_words.lua",
    ["flipside_review_mode"] = "lib/review/flipside_review_mode.lua",
    ["flipside_review_popup_position"] = "lib/ui/flipside_review_popup_position.lua",
    ["flipside_rounded_menu"] = "lib/ui/flipside_rounded_menu.lua",
    ["flipside_saved_meanings"] = "lib/dictionary/flipside_saved_meanings.lua",
    ["flipside_selection_handles"] = "lib/dictionary/flipside_selection_handles.lua",
    ["flipside_settings_panel"] = "lib/ui/flipside_settings_panel.lua",
    ["flipside_sleep_trace"] = "lib/diagnostics/flipside_sleep_trace.lua",
    ["flipside_standard_menu"] = "lib/ui/flipside_standard_menu.lua",
    ["flipside_sync"] = "lib/sync/flipside_sync.lua",
    ["flipside_undo_recovery"] = "lib/database/flipside_undo_recovery.lua",
    ["flipside_virtual_filters"] = "lib/review/flipside_virtual_filters.lua",
    ["flipside_whats_new"] = "lib/ui/flipside_whats_new.lua",
    ["lib.cards.flipside_card_buttons"] = "lib/cards/flipside_card_buttons.lua",
    ["lib.cards.flipside_card_content_layout"] = "lib/cards/flipside_card_content_layout.lua",
    ["lib.cards.flipside_card_style_angular"] = "lib/cards/flipside_card_style_angular.lua",
    ["lib.cards.flipside_card_style_circuit"] = "lib/cards/flipside_card_style_circuit.lua",
    ["lib.cards.flipside_card_style_classic"] = "lib/cards/flipside_card_style_classic.lua",
    ["lib.core.flipside_loader"] = "lib/core/flipside_loader.lua",
    ["lib.sync.flipside_calendar_merge"] = "lib/sync/flipside_calendar_merge.lua",
    ["lib.sync.flipside_cram_merge"] = "lib/sync/flipside_cram_merge.lua",
    ["lib.sync.flipside_study_clock_sync"] = "lib/sync/flipside_study_clock_sync.lua",
    ["lib.sync.flipside_sync_utils"] = "lib/sync/flipside_sync_utils.lua",
    ["lib.ui.flipside_icon_store"] = "lib/ui/flipside_icon_store.lua",
    ["lib.ui.flipside_pager_bounds"] = "lib/ui/flipside_pager_bounds.lua",
    ["lib.ui.flipside_tap_bounds"] = "lib/ui/flipside_tap_bounds.lua",
}
local aliases = {}
for canonical, path in pairs(registry) do
    local qualified = path:sub(1, -5):gsub("/", ".")
    if qualified ~= canonical then
        assert(not registry[qualified] and not aliases[qualified], "FlipSide: module alias collision")
        aliases[qualified] = canonical
    end
end

-- During normal startup make the root absolute, even if KOReader loaded main.lua
-- with a relative path. Standalone tests may import the path helper without install.
local function absoluteRoot()
    if root:sub(1, 1) == "/" or root:match("^%a:[/\\]") then return end
    local ok, fs = pcall(require, "libs/libkoreader-lfs")
    if not ok or type(fs) ~= "table" or type(fs.currentdir) ~= "function" then
        ok, fs = pcall(require, "lfs")
    end
    if ok and type(fs) == "table" and type(fs.currentdir) == "function" then
        local cwd = fs.currentdir()
        if type(cwd) == "string" and cwd ~= "" then root = cwd .. "/" .. root; return end
    end
    error("FlipSide: cannot resolve absolute installation root")
end

function M.root() return root end
function M.resource(path)
    assert(type(path) == "string" and path ~= "" and not path:match("^[/\\]")
        and not path:find("\\", 1, true) and not path:find(":", 1, true)
        and not path:find("%c"), "FlipSide: invalid resource path")
    for segment in path:gmatch("[^/]+") do
        assert(segment ~= ".." and segment ~= ".", "FlipSide: invalid resource path")
    end
    return root .. path
end

local function search(name)
    local normalized = name:gsub("/", ".")
    local canonical = aliases[normalized] or normalized
    local path = registry[canonical]
    if not path then return nil end -- leave all unrelated KOReader modules alone
    if name ~= canonical then
        -- A qualified path to a relocated module delegates to its original key.
        return function() return require(canonical) end
    end
    local filename = M.resource(path)
    local chunk, err = loadfile(filename)
    if not chunk then error("FlipSide: cannot load " .. canonical .. ": " .. tostring(err), 0) end
    return chunk, filename
end

function M.install()
    absoluteRoot()
    local searchers = package.searchers or package.loaders
    assert(type(searchers) == "table", "FlipSide: missing Lua module searchers")
    for _, existing in ipairs(searchers) do if existing == search then return M end end
    -- Respect package.preload, but do not fall through to stale flat files
    -- for names owned by this registry. Preserve native require cache semantics.
    table.insert(searchers, 2, search)
    return M
end
return M
