-- FlipSide: legacy modal attachment; pinning and completion lifecycle only.
-- No backdrop pixels are drawn by this module.
local UIManager = require("ui/uimanager")
local M = {}

-- Preserve the existing attachment API. Review concealment is now owned
-- by the flashcard renderer, not by painting over a card from a popup.
function M.attach(dialog, options)
    if type(dialog) ~= "table" or dialog._flipside_frame_cover then return end
    local old_paint = dialog.paintTo
    if type(old_paint) ~= "function" then return end
    dialog._flipside_frame_cover = true
    local pin_popup = options and options.pin_popup == true
    -- Calendar/Statistics keep native transparency and pinning. Their
    -- foreground presence now hides the review center through its renderer.
    if options and options.preserve_card == true then
        if pin_popup and dialog.movable then
            dialog.movable.unmovable = true
            dialog.movable.is_movable_with_keys = false
            dialog.movable.ges_events = {}
            if dialog.movable.key_events then
                dialog.movable.key_events.MovePositionTop = nil
                dialog.movable.key_events.MovePositionBottom = nil
            end
        end
        dialog.covers_fullscreen = false
        return
    end
    if pin_popup and dialog.movable then
        dialog.movable.unmovable = true
        dialog.movable.is_movable_with_keys = false
        dialog.movable.ges_events = {}
        if dialog.movable.key_events then
            dialog.movable.key_events.MovePositionTop = nil
            dialog.movable.key_events.MovePositionBottom = nil
        end
    end

    local function refreshCoveredArea()
        UIManager:setDirty("all", "ui")
    end
    -- These are the three already-covered FlipSide overlays. Temporarily
    -- remove the completion contents underneath instead of painting a fixed
    -- rectangle. It works for every measured screen size and DPI.
    local completion_api = package.loaded["flipside_flashcards_menu_api"]
    local completion_concealed = false
    if completion_api and type(completion_api.concealCompletionPanel) == "function" then
        local ok, hidden = pcall(completion_api.concealCompletionPanel, true)
        completion_concealed = ok and hidden == true
    end
    -- Explicit full UI-only repaint on opening and closing ensures the
    -- erased outline never leaves ghost pixels on e-ink outside the dialog.
    -- Keep native lifecycle handlers (tap outside, close, focus) unchanged.
    local old_show = dialog.onShow
    dialog.onShow = function(self, ...)
        if old_show then old_show(self, ...) end
        refreshCoveredArea()
    end
    local old_close = dialog.onCloseWidget
    dialog.onCloseWidget = function(self, ...)
        -- Release only once and only after the modal is removed from the
        -- stack. Native close behavior is otherwise left untouched.
        local result
        if old_close then result = old_close(self, ...) end
        if completion_concealed then
            completion_concealed = false
            UIManager:nextTick(function()
                if completion_api and type(completion_api.concealCompletionPanel) == "function" then
                    completion_api.concealCompletionPanel(false)
                end
            end)
        end
        refreshCoveredArea()
        return result
    end
end

return M
