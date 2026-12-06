-- Shared native e-ink popup header: centered title with an optional information button.
-- This module is layout-only. It does not read or change any review data.
local Button = require("ui/widget/button")
local TextWidget = require("ui/widget/textwidget")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local FrameContainer = require("ui/widget/container/framecontainer")
local Font = require("ui/font")
local Screen = require("device").screen

local Header = {}
function Header.new(title, width, showHelp, text_size)
    width = math.max(110, math.floor(width))
    local Typography=require("flipside_ai_batch_typography")
    if not showHelp then
        local label
        for n=Typography.SIZE or 17,10,-1 do
            label=TextWidget:new{text=title,face=Typography.face(n),bold=false,
                max_width=n==10 and width or nil}
            if label:getSize().w<=width or n==10 then break end
            label:free()
        end
        local remaining=math.max(0,width-label:getSize().w)
        local left=math.floor(remaining/2)
        return FrameContainer:new{
            bordersize=0, margin=0,
            padding_left=0, padding_right=0,
            padding_top=Screen:scaleBySize(3),
            padding_bottom=Screen:scaleBySize(3),
            HorizontalGroup:new{
                align="center", HorizontalSpan:new{width=left}, label,
                HorizontalSpan:new{width=remaining-left},
            },
        }
    end
    local info = Button:new{
        text = "ⓘ",
        text_font_face = require("flipside_ai_batch_typography").name(),
        text_font_size = require("flipside_ai_batch_typography").SIZE or 17,
        text_font_bold = false,
        bordersize = 0,
        padding_h = Screen:scaleBySize(5),
        padding_v = Screen:scaleBySize(3),
        callback = showHelp,
        vsync = true,
    }
    local info_w = info:getSize().w
    local inset = math.max(2, Screen:scaleBySize(4))
    local available=math.max(1,width-info_w-inset)
    local label
    for n=Typography.SIZE or 17,10,-1 do
        label=TextWidget:new{text=title,face=Typography.face(n),bold=false,max_width=n==10 and available or nil}
        if label:getSize().w<=available or n==10 then break end
        label:free()
    end
    local title_w=label:getSize().w
    local free = math.max(0, width - title_w - info_w - inset)
    local left = math.min(math.max(0, math.floor((width - title_w)/2)), free)
    local right = math.max(0, width - left - title_w - info_w - inset)
    local row = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{width=left}, label,
        HorizontalSpan:new{width=right}, info,
        HorizontalSpan:new{width=inset},
    }
    return FrameContainer:new{
        bordersize = 0,
        padding_left = 0, padding_right = 0,
        padding_top = 0, padding_bottom = 0,
        margin = 0,
        row,
    }
end
return Header
