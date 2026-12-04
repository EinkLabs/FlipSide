-- Local visual adapters for two approved dialogs. No global widget changes.
local M = {}
local root = require("lib.core.flipside_loader").root()
local function widgets()
    local BB = require('ffi/blitbuffer')
    local Screen = require('device').screen
    return BB, Screen, require('ui/widget/container/framecontainer'),
        require('ui/widget/container/centercontainer'), require('ui/geometry'),
        require('ui/widget/horizontalgroup'), require('ui/widget/verticalgroup'),
        require('ui/widget/verticalspan'), require('ui/widget/linewidget')
end
local function px(screen, n) return math.max(1, screen:scaleBySize(n)) end
local function copy(t) local o = {}; for k,v in pairs(t) do o[k]=v end; return o end

function M.search(options)
    local Native = require('ui/widget/inputdialog')
    local BB, Screen, Frame, Center, Geom, H, V, VS = widgets()
    local Font = require('ui/font')
    local Icon = require('ui/widget/iconwidget')
    local InputText = require('ui/widget/inputtext')
    local Smooth = require('flipside_ai_smooth_frame')
    local Search = Native:extend{}
    local Field = InputText:extend{bordersize=0}
    function Search:init(reinit)
        local b, pad = px(Screen, 1), px(Screen, 8)
        local side = px(Screen, 29)
        self.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * .82)
        self.text_width = math.max(1, self.width - 2*pad - side - 2*b - 2*self.input_padding)
        Native.init(self, reinit)
        -- Keep InputDialog's actual input, keyboard, buttons and focus layout.
        local row = self.vgroup and self.vgroup[3]
        if not row or row[1] ~= self._input_widget or not self.dialog_frame then return end
        local input = self._input_widget
        local sz = input:getSize()
        local icon_size = math.min(px(Screen, 19), sz.h, side)
        local icon = Icon:new{file=root..'assets/icons/floating-search.svg',width=icon_size,height=icon_size,alpha=true}
        local icon_cell = Frame:new{background=BB.Color8(238),bordersize=0,padding=0,margin=0,radius=px(Screen,5),
            Center:new{dimen=Geom:new{w=side,h=sz.h},icon}}
        local field = Smooth.attach(Frame:new{background=BB.COLOR_WHITE,color=BB.COLOR_BLACK,
            bordersize=b,padding=0,margin=0,radius=px(Screen,7),H:new{align='center',icon_cell,input}})
        local height = field:getSize().h
        -- Detach the old container without freeing its live InputText.
        row[1] = nil
        self.vgroup[3] = Center:new{dimen=Geom:new{w=self.width,h=height},field}
        self.vgroup:resetLayout()
        self.dialog_frame.radius = px(Screen, 10)
        Smooth.attach(self.dialog_frame)
    end
    local opts = copy(options)
    opts.buttons = {}
    for i,row in ipairs(options.buttons or {}) do
        opts.buttons[i] = {}
        for j,button in ipairs(row) do
            local entry = copy(button)
            entry.font_face, entry.font_size, entry.font_bold = "cfont", 19, true
            opts.buttons[i][j] = entry
        end
    end
    opts.inputtext_class = Field
    opts.input_face = Font:getFace('x_smallinfofont')
    opts.input_padding = px(Screen, 4)
    opts.input_margin = 0
    opts.border_size = px(Screen, 1)
    return Search:new(opts)
end

function M.autoConfirm(options)
    local Native = require('ui/widget/confirmbox')
    local BB, Screen, Frame, Center, Geom, H, V, VS, Line = widgets()
    local Device = require('device')
    local Font = require('ui/font')
    local Text = require('ui/widget/textboxwidget')
    local Buttons = require('ui/widget/buttontable')
    local Move = require('ui/widget/container/movablecontainer')
    local Gesture = require('ui/gesturerange')
    local Smooth = require('flipside_ai_smooth_frame')
    local UI = require('ui/uimanager')
    local _ = require('gettext')
    local Design = Native:extend{}
    function Design:init()
        local sw, sh = Screen:getWidth(), Screen:getHeight()
        local pad, b = px(Screen,9), px(Screen,1)
        local width = math.floor(math.min(sw, sh*1.5)*.86) - 2*(pad+b)
        local gap = px(Screen,8)
        local function block(s,n,bold,alignment)
            return Text:new{text=s,width=width,face=Font:getFace('cfont',n),bold=bold,
                alignment=alignment or 'left',justified=false,fgcolor=BB.COLOR_BLACK,bgcolor=BB.COLOR_WHITE}
        end
        local buttons = Buttons:new{width=width,zero_sep=true,show_parent=self,buttons={{
            {text=self.cancel_text or _('Cancel'),font_face='cfont',font_size=19,font_bold=true,callback=function() self.cancel_callback(); UI:close(self) end},
            {text=self.ok_text,font_face='cfont',font_size=19,font_bold=true,callback=function() self.ok_callback(); if not self.keep_dialog_open then UI:close(self) end end},
        }}}
        local title, question, details
        local function freeBlocks()
            if title then title:free(); question:free(); details:free() end
        end
        local function measure(n)
            title=block(self.design_title,n+2,true,'center')
            question=block(self.design_question,n,true)
            details=block(self.design_details,math.max(10,n-1),false)
            return title:getSize().h+question:getSize().h+details:getSize().h
                +buttons:getSize().h+4*gap+2*(pad+b)+b
        end
        local n=19
        while measure(n)>sh*.94 and n>11 do freeBlocks(); n=n-1 end
        local content=V:new{align='left',title,VS:new{width=gap},
            Line:new{dimen=Geom:new{w=width,h=b},background=BB.COLOR_DARK_GRAY},
            VS:new{width=gap}}
        local fixed=title:getSize().h+buttons:getSize().h+3*gap+2*(pad+b)+b
        if fixed+question:getSize().h+details:getSize().h+gap>sh then
            -- Preserve the whole consent notice and both buttons on short screens.
            -- Do not reintroduce the native question icon in this fallback.
            question:free(); details:free()
            local Scroll=require('ui/widget/scrolltextwidget')
            content[#content+1]=Scroll:new{text=self.design_question..'\n\n'..self.design_details,
                face=Font:getFace('cfont',11),width=width,height=math.max(1,sh-fixed-px(Screen,2)),
                alignment='left',justified=false,bgcolor=BB.COLOR_WHITE}
        else
            content[#content+1]=question; content[#content+1]=VS:new{width=gap}; content[#content+1]=details
        end
        content[#content+1]=VS:new{width=gap}; content[#content+1]=buttons
        local frame=Smooth.attach(Frame:new{background=BB.COLOR_WHITE,color=BB.COLOR_BLACK,
            radius=px(Screen,10),bordersize=b,padding=pad,margin=0,content})
        self.movable=Move:new{frame,unmovable=self.unmovable}
        self[1]=Center:new{dimen=Geom:new{w=sw,h=sh},self.movable}
        if self.dismissable then
            if Device:isTouchDevice() then
                self.ges_events.TapClose={Gesture:new{ges='tap',range=Geom:new{x=0,y=0,w=sw,h=sh}}}
            end
            if Device:hasKeys() then self.key_events.Close={{Device.input.group.Back}} end
        end
    end
    return Design:new(options)
end
-- Strip only the native question diamond from FlipSide-owned confirmation
-- instances. Keep the native button table, callbacks, focus and dismiss logic.
-- Guard the native layout shape: unknown KOReader versions keep their dialog.
function M.withoutQuestion(w)
    if w.icon ~= 'notice-question' then return w end
    local frame = w.movable and w.movable[1]
    local vertical = frame and frame[1]
    local row = vertical and vertical[1]
    local group = w.text_group
    if not row or not group or #row ~= 3 or row[3] ~= group
        or not row[1] or row[1].icon ~= 'notice-question'
        or not group[1] or not group.resetLayout or not row.resetLayout
        or not vertical.resetLayout then return w end
    local width = row:getSize().w
    local old = group[1]
    local text = require('ui/widget/textboxwidget'):new{
        text=w.text, face=old.face or w.face, width=width,
    }
    -- Build the replacement first, then detach and free only removed widgets.
    local icon, spacer = row[1], row[2]
    group[1] = text
    row[1], row[2], row[3] = group, nil, nil
    w.text_widget_width = width
    if old.free then old:free() end
    if icon.free then icon:free() end
    if spacer.free then spacer:free() end
    group:resetLayout(); row:resetLayout(); vertical:resetLayout()
    return w
end
-- Delete card only: use the exact same decorator interior as Saved Meanings.
-- Retain ConfirmBox's native show/close and outside-tap lifecycle. Its normal
-- init chooses a screen-relative width and cannot accept a template envelope.
function M.fitReviewConfirm(options, safe, cardDelete)
    if not safe then return nil end
    local Native = require('ui/widget/confirmbox')
    local BB, Screen, Frame, Center, Geom, H, V, VS = widgets()
    local Device = require('device')
    local Size = require('ui/size')
    local Text = require('ui/widget/textboxwidget')
    local Scroll = require('ui/widget/scrolltextwidget')
    local Buttons = require('ui/widget/buttontable')
    local Move = require('ui/widget/container/movablecontainer')
    local Gesture = require('ui/gesturerange')
    local UI = require('ui/uimanager')
    local Typography = require('flipside_ai_batch_typography')
    local _ = require('gettext')
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local Design = Native:extend{}
    function Design:init()
        local function clamp(rect)
            local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
            local r,b=math.min(sw,math.floor(rect.x+rect.w)),math.min(sh,math.floor(rect.y+rect.h))
            return {x=x,y=y,w=r-x,h=b-y}
        end
        local rects={clamp(safe)}
        for _,rect in ipairs(safe.alternatives or {}) do rects[#rects+1]=clamp(rect) end
        local pad,border=Size.padding.default,Size.border.window
        local spacing=Size.margin.default+pad
        local start=math.max(11,Typography.SIZE or 17)
        local preferredMin=11
        if cardDelete then
            -- Destructive card confirmation is not a compact settings row.
            -- Give its warning body a dedicated readable target.
            local kindle=Device.isKindle and Device:isKindle()
            start=math.max(start,kindle and 23 or 20)
            preferredMin=kindle and 20 or 17
        end
        local function build(rect,n,scrolling)
            local width=rect.w-2*(pad+border)
            if width<px(Screen,80) or rect.h<=0 then return nil end
            local face=Typography.face(n)
            -- Card deletion must use the same native ButtonTable typography
            -- as the unframed ConfirmBox. Keep warning text independently fitted.
            local buttonFace=not cardDelete and Typography.name() or nil
            local buttonSize=not cardDelete and n or nil
            local buttons=Buttons:new{width=width,zero_sep=true,show_parent=self,buttons={{
                {text=self.cancel_text or _('Cancel'),font_face=buttonFace,font_size=buttonSize,callback=function() self.cancel_callback();UI:close(self) end},
                {text=self.ok_text,font_face=buttonFace,font_size=buttonSize,callback=function() self.ok_callback();if not self.keep_dialog_open then UI:close(self) end end},
            }}}
            local body=Text:new{text=self.text,width=width,face=face}
            local content=V:new{align='left',body,VS:new{width=spacing},buttons}
            local frame=Frame:new{background=BB.COLOR_WHITE,radius=Size.radius.window,
                bordersize=border,margin=0,padding=pad,padding_bottom=0,content}
            local z=frame:getSize()
            if scrolling and z.h>rect.h and z.w<=rect.w then
                local available=rect.h-(z.h-body:getSize().h)
                if available>=px(Screen,24) then
                    -- Keep the full warning, never truncate the word or consent.
                    content[1]=Scroll:new{text=self.text,width=width,height=available,
                        face=face,bgcolor=BB.COLOR_WHITE,alignment='left',justified=false}
                    body:free();content:resetLayout()
                    z=frame:getSize()
                end
            end
            if z.w<=rect.w and z.h<=rect.h then return frame,z end
            frame:free()
            return nil
        end
        local chosen,frame,z
        -- First try full readable text, then a scrollable body on tiny frames.
        for n=start,preferredMin,-1 do
            for _,rect in ipairs(rects) do
                frame,z=build(rect,n,false)
                if frame then chosen=rect;break end
            end
            if frame then break end
        end
        if not frame then
            -- Prefer a readable scrollable warning over tiny text. For very
            -- short envelopes, reduce only as much as needed to fit buttons.
            for n=preferredMin,11,-1 do
                for _,rect in ipairs(rects) do
                    frame,z=build(rect,n,true)
                    if frame then chosen=rect;break end
                end
                if frame then break end
            end
        end
        if not frame then return end
        require('flipside_ai_smooth_frame').attach(frame,nil,nil,nil,true)
        self.movable=Move:new{frame,unmovable=true,is_movable_with_keys=false}
        self[1]=Center:new{dimen=Screen:getSize(),self.movable}
        local x=chosen.x+math.floor((chosen.w-z.w)/2)
        local y=chosen.y+math.floor((chosen.h-z.h)/2)
        self.movable:setMovedOffset(Geom:new{x=x-math.floor((sw-z.w)/2),y=y-math.floor((sh-z.h)/2)})
        self._fs_delete_fit={x=x,y=y,w=z.w,h=z.h}
        if self.dismissable then
            if Device:isTouchDevice() then
                self.ges_events.TapClose={Gesture:new{ges='tap',range=Geom:new{x=0,y=0,w=sw,h=sh}}}
            end
            if Device:hasKeys() then self.key_events.Close={{Device.input.group.Back}} end
        end
    end
    local dialog=Design:new(copy(options))
    if dialog._fs_delete_fit then return dialog end
    -- No usable interior (e.g. an extremely short viewport): caller retains
    -- the native confirmation rather than hiding the warning or its buttons.
    if dialog.free then dialog:free() end
    return nil
end
return M
