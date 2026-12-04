-- Private input widget for the saved-meaning editor only.
-- Reuse KOReader's text highlighting and UTF-8 deletion, not its clipboard popup.
local InputText = require('ui/widget/inputtext')
local GestureRange = require('ui/gesturerange')
local Geom = require('ui/geometry')
local Device = require('device')
local Editor = InputText:extend{}

local function textbox(self)
    local widget = self.text_widget
    return widget and (widget.text_widget or widget)
end

local function clear(self)
    self._fs_selecting = nil
    self._fs_selection = nil
    local box = textbox(self)
    if box and box.clearHighlight and box.redrawHighlight then
        if box:clearHighlight() then box:redrawHighlight() end
    end
end

function Editor:initEventListener()
    InputText.initEventListener(self)
    if not Device:isTouchDevice() or not self.ges_events then return end
    -- Own the drag only while it started in this text field.
    local function activeRange()
        if self._fs_selecting then
            return Geom:new{x=0,y=0,w=Device.screen:getWidth(),h=Device.screen:getHeight()}
        end
        return self.dimen
    end
    self.ges_events.HoldPanTextBox = {
        GestureRange:new{ges='hold_pan',range=activeRange},
    }
    self.ges_events.HoldReleaseTextBox = {
        GestureRange:new{ges='hold_release',range=activeRange},
    }
end

function Editor:onHoldTextBox(arg,ges)
    local box = textbox(self)
    if not box or not box.onHoldStartText or not box.onHoldPanText
        or not box.onHoldReleaseText or not box.clearHighlight
        or not box.redrawHighlight or not self.delSelection then
        return InputText.onHoldTextBox(self,arg,ges)
    end
    clear(self)
    if not self.charlist or #self.charlist == 0 or not self:isTextEditable(true) then
        return true
    end
    box.highlight_text_selection = true
    self._fs_selecting = box:onHoldStartText(arg,ges) and box or nil
    return true
end

function Editor:onHoldPanTextBox(arg,ges)
    local box = self._fs_selecting
    if not box or box ~= textbox(self) then return false end
    -- Clamp to the visible text region, rather than selecting outside the field.
    local d = box.dimen
    if not d or not ges or not ges.pos then return true end
    local pos = Geom:new{
        x=math.max(d.x,math.min(ges.pos.x,d.x+d.w-1)),
        y=math.max(d.y+1,math.min(ges.pos.y,d.y+d.h-1)),
    }
    box:onHoldPanText(arg,{pos=pos})
    return true
end

function Editor:onHoldReleaseTextBox(arg,ges)
    local box = self._fs_selecting
    self._fs_selecting = nil
    if not box then return InputText.onHoldReleaseTextBox(self,arg,ges) end
    if box ~= textbox(self) then return true end
    box:onHoldReleaseText(function(_,_,first,last)
        if type(first)=='number' and type(last)=='number'
            and first>=1 and last>=first and last<=#self.charlist then
            self._fs_selection={first,last,chars=self.charlist}
        end
    end,ges)
    return true
end

function Editor:onTapTextBox(arg,ges)
    clear(self)
    return InputText.onTapTextBox(self,arg,ges)
end

-- A recreated widget no longer has a visible selection.
function Editor:initTextBox(...)
    self._fs_selecting=nil
    self._fs_selection=nil
    return InputText.initTextBox(self,...)
end

local function deleteSelected(self)
    local range=self._fs_selection
    if not range then return false end
    self._fs_selection=nil
    if range.chars~=self.charlist or range[2]>#self.charlist then
        clear(self)
        return false
    end
    self:delSelection(range[1],range[2])
    return true
end

function Editor:delChar(...)
    if deleteSelected(self) then return end
    return InputText.delChar(self,...)
end

function Editor:delNextChar(...)
    if deleteSelected(self) then return end
    return InputText.delNextChar(self,...)
end

-- Other editing/navigation operations retain their normal behavior.
function Editor:addChars(...)
    clear(self)
    return InputText.addChars(self,...)
end
for _,name in ipairs({'leftChar','rightChar','upLine','downLine','moveCursorToCharPos','goToStartOfLine','goToEndOfLine','scrollUp','scrollDown','scrollToTop','scrollToBottom'}) do
    local method=InputText[name]
    if type(method)=='function' then
        Editor[name]=function(self,...)
            clear(self)
            return method(self,...)
        end
    end
end

return Editor
