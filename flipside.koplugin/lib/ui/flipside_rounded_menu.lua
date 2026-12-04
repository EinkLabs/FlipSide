-- Compatibility entry point for Learning Analysis and other legacy lists.
-- Use exactly the same FlipSide-only list popup as the Flashcards menus.
local M={}
function M.new(settings)
    return require('flipside_standard_menu').new(settings)
end
return M
