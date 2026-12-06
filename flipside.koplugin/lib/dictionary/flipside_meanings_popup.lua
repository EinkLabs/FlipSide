-- FlipSide saved meanings: uncluttered, theme-aware single-meaning carousel.
-- Dictionary definitions use a numbered, gray single-meaning card.
-- Manual definitions and settings retain their original presentation.
-- AI, dictionary and manual meanings inherit the live FlipSide UI family.
-- The saved-meaning viewer keeps the underlying card frame visible.
-- Submenus suppress the review center through its own renderer.
local Blitbuffer = require('ffi/blitbuffer')
local ButtonDialog = require('ui/widget/buttondialog')
local Button = require('ui/widget/button')
local Menu = require('ui/widget/menu')
local TextWidget = require('ui/widget/textwidget')
local TextBoxWidget = require('ui/widget/textboxwidget')
local ScrollTextWidget = require('ui/widget/scrolltextwidget')
local InputDialog = require('flipside_ai_batch_typography').class(require('ui/widget/inputdialog'))
local VerticalGroup = require('ui/widget/verticalgroup')
local HorizontalGroup = require('ui/widget/horizontalgroup')
local HorizontalSpan = require('ui/widget/horizontalspan')
local VerticalSpan = require('ui/widget/verticalspan')
local CenterContainer = require('ui/widget/container/centercontainer')
local Widget = require('ui/widget/widget')
local Geom = require('ui/geometry')
local GestureRange = require('ui/gesturerange')
local Size = require('ui/size')
local Device = require('device')
local Screen = Device.screen
local function kindleMeaningList()
    return type(Device.isKindle)=='function' and Device:isKindle()
end
local UIManager = require('ui/uimanager')
local ConfirmBox = require('flipside_ai_batch_typography').class(require('ui/widget/confirmbox'))
local Typography = require('flipside_ai_batch_typography')
local logger = require('logger')
local M = {}
local Sections = require('flipside_ai_sections')
local AIPages = require('flipside_ai_meaning_pages')
local AICards = require('flipside_ai_meaning_cards')
local SmoothAI = require('flipside_ai_smooth_frame')

local function gap(px) return VerticalSpan:new{width=math.max(0,math.floor(px))} end
local function snippet(str, limit, word_boundary)
    local s=tostring(str or ''):gsub('%s+', ' ')
    local chars=require('util').splitToChars(s)
    if #chars<=limit then return s end
    local out={}
    for i=1,limit-1 do out[i]=chars[i] end
    local preview=table.concat(out)
    if word_boundary and not chars[limit]:match('%s') then
        -- Do not end a framed Kindle preview halfway through a word.
        local whole=preview:match('^(.*)%s+%S+$')
        if whole and whole~='' then preview=whole end
    end
    if word_boundary then preview=preview:gsub('%s+$','') end
    return preview..'…'
end
-- Kindle framed lists use the existing fixed-size centered pager row.
local function meaningListDots(page,pages)
    local dots={}
    for i=1,pages do dots[i]=i==page and '●' or '○' end
    return {text=table.concat(dots,pages>10 and '' or ' '),action='page_dots',center_pager=true}
end
local function fontKey(store)
    -- The active FlipSide UI family is authoritative, including when opened
    -- from the reader. Legacy popup_font_id must not shadow Choose font.
    return Typography.name()
end
local function face(store, size)
    return Typography.face(size or store.getPopupFontSize(),fontKey(store))
end

-- Meaning dialogs retain the non-interactive lifecycle/geometry widget, but never paint
-- a backdrop. The review renderer determines visibility from the stack.
-- Measured bounds still serve popup sizing in the default style.
local function activeCardContentRect()
    local api = package.loaded['flipside_flashcards_menu_api']
    if type(api) ~= 'table' or type(api.getMenuSafeBounds) ~= 'function' then
        return nil
    end
    local ok, rect = pcall(api.getMenuSafeBounds)
    return ok and rect or nil
end
-- Compact meaning settings keep the review footer visible. All candidate
-- rectangles, including decorator alternatives, must leave clearance above it.
-- Default has no decorator interior; use the measured card band instead.
local function meaningSettingsBounds(interior)
    return require('flipside_review_popup_position').settingsBounds(Screen,activeCardContentRect(),interior)
end
local LocalBackdrop = Widget:extend{}
function LocalBackdrop:getSize() return Screen:getSize() end
function LocalBackdrop:paintTo(bb,x,y)
    local sw,sh=Screen:getWidth(),Screen:getHeight()
    self.dimen=Geom:new{x=x,y=y,w=sw,h=sh}
end
function LocalBackdrop:onShow() UIManager:setDirty('all','ui') end
function LocalBackdrop:onCloseWidget() UIManager:setDirty('all','ui') end

-- Saved text on a flashcard never needs a native scroll viewport. Try the configured
-- size first, then reduce only the body. At the readable floor, split at
-- UTF-8 boundaries using the same lossless paginator as AI meanings.
local function fitCardText(store,state,row,width,max_h,alignment,bg)
    local requested=store.getPopupFontSize()
    local minimum=math.min(requested,12)
    local function make(text,n)
        return TextBoxWidget:new{text=text,face=face(store,n),width=width,
            bold=false,bgcolor=bg,alignment=alignment,justified=false}
    end
    local function fits(widget)
        local z=widget:getSize()
        return z.w<=width and z.h<=max_h
    end
    local cache=state.detail_fit
    local key=fontKey(store)
    if not cache or cache.text~=row.text or cache.id~=row.id or cache.width~=width
            or cache.height~=max_h or cache.requested~=requested or cache.font~=key
            or cache.alignment~=alignment then
        cache={text=row.text,id=row.id,width=width,height=max_h,requested=requested,font=key,alignment=alignment}
        state.detail_fit=cache
        -- The normal case needs just one measurement. Check the minimum
        -- before searching intermediate sizes to avoid repeated allocations
        -- for entries that will need pagination anyway.
        local widget=make(row.text,requested)
        if fits(widget) then
            cache.size=requested;cache.pages={{text=row.text}}
            state.detail_count=1;state.detail_page=1
            return widget
        end
        if widget.free then widget:free() end
        if minimum<requested then
            widget=make(row.text,minimum)
            if fits(widget) then
                local best=minimum
                local lo,hi=minimum+1,requested-1
                while lo<=hi do
                    local n=math.floor((lo+hi)/2)
                    local trial=make(row.text,n)
                    if fits(trial) then
                        if widget.free then widget:free() end
                        widget=trial;best=n;lo=n+1
                    else
                        if trial.free then trial:free() end
                        hi=n-1
                    end
                end
                cache.size=best;cache.pages={{text=row.text}}
                state.detail_count=1;state.detail_page=1
                return widget
            end
            if widget.free then widget:free() end
        end
        local pages=AIPages.adaptive({{text=row.text}},width,minimum,
            function(n) return face(store,n) end,function(n) return n end,max_h,nil,nil,
            function(blocks) return make(blocks[1].text,minimum) end)
        if not pages or #pages==0 then state.detail_fit=nil;return nil end
        cache.size=minimum;cache.pages={}
        for _,page in ipairs(pages) do
            cache.pages[#cache.pages+1]={text=page[1].text}
        end
    end
    state.detail_count=#cache.pages
    state.detail_page=math.max(1,math.min(state.detail_count,state.detail_page or 1))
    local widget=make(cache.pages[state.detail_page].text,cache.size)
    if not fits(widget) then
        if widget.free then widget:free() end
        state.detail_fit=nil;return nil
    end
    return widget
end

-- Keep the popup fixed: KOReader's ButtonDialog is movable by default.
-- Disable only its own reposition gestures; embedded text scrolling and
-- button gestures remain untouched. For changing definitions, preserve the
-- initial top edge as long as there is physical space on the display.
local function pinDialog(dialog,fixed_top,safe_rect)
    local movable=dialog and dialog.movable
    if not movable then return nil end
    movable.unmovable=true
    movable.is_movable_with_keys=false
    movable.ges_events={}
    if movable.key_events then
        movable.key_events.MovePositionTop=nil
        movable.key_events.MovePositionBottom=nil
    end
    local inner=movable[1]
    local dims=inner and inner:getSize()
    if not dims or not dims.h then return nil end
    local sh=Screen:getHeight()
    local natural_y=math.floor((sh-dims.h)/2)
    local desired=fixed_top or natural_y
    if not fixed_top and safe_rect and safe_rect.x then
        desired=math.floor(safe_rect.y+(safe_rect.h-dims.h)/2)
    end
    local y=math.max(0,math.min(desired,sh-dims.h))
    if safe_rect and safe_rect.y and safe_rect.h and dims.h<=safe_rect.h then
        y=math.max(safe_rect.y,math.min(y,safe_rect.y+safe_rect.h-dims.h))
    end
    local dx=0
    if safe_rect and safe_rect.x and safe_rect.w and dims.w then
        local natural_x=math.floor((Screen:getWidth()-dims.w)/2)
        dx=math.floor(safe_rect.x+(safe_rect.w-dims.w)/2)-natural_x
    end
    dialog._flipside_meaning_position={dx=dx,y=y}
    if movable.setMovedOffset then
        movable:setMovedOffset(Geom:new{x=dx,y=y-natural_y})
    end
    return y
end

function M.open(store, word, openDictionary, startInOptions, frame_provider, openAI, initialId, onStepCard, interior_provider, prompt_overlay, review_model_provider)
    local state={position=1,popup=nil,shield=nil,dialog=nil,closed=false,
                 selected=nil,list_offset=nil,fixed_top=nil,navigating=false,detail_page=1,detail_count=1,detail_id=nil,ai_tab='meanings',ai_first=nil,ai_last=nil,ai_page=1,ai_count=1,ai_focus=false}
    local render,options,prioritize,editList,fontSizeMenu
    local function hasCardBackground()
        return interior_provider~=nil and type(store.getCardBackground)=='function'
            and type(store.setCardBackground)=='function'
    end
    local function cardBackground()
        if hasCardBackground() and store.getCardBackground()=='white' then
            return Blitbuffer.COLOR_WHITE
        end
        return Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_LIGHT_GRAY
    end

    local function removePopup()
        if state.word_stats and UIManager:isWidgetShown(state.word_stats) then
            UIManager:close(state.word_stats)
        end
        state.word_stats=nil
        if state.popup then
            local old=state.popup
            state.popup=nil
            UIManager:close(old)
        end
    end
    local function removeDialog()
        if state.dialog then
            local old=state.dialog
            state.dialog=nil
            UIManager:close(old)
        end
    end
    local function finish()
        if state.closed then return end
        state.closed=true
        removeDialog()
        removePopup()
        if state.shield then
            UIManager:close(state.shield)
            state.shield=nil
        end
        if prompt_overlay then prompt_overlay(nil) end
        UIManager:setDirty('all','ui')
    end
    local function currentId()
        local row=store.list(word)[state.position]
        return row and row.id
    end
    local function focusId(id)
        if not id then return end
        for i,row in ipairs(store.list(word)) do
            if row.id==id then state.position=i;state.detail_page=1;state.detail_id=nil;state.ai_tab='meanings';state.ai_page=1;state.ai_focus=true;return end
        end
    end
    local function refresh(id)
        if state.closed then return end
        if id then focusId(id) end
        if #store.list(word)==0 then finish();return end
        UIManager:nextTick(render)
    end
    local function ensureShield()
        if not state.shield then
            state.shield=LocalBackdrop:new{
                dimen=Screen:getSize(),frame_provider=frame_provider,
                _fs_review_meaning_shield=prompt_overlay~=nil,
                _fs_review_meaning_options_footer=prompt_overlay~=nil,
            }
            UIManager:show(state.shield)
            if prompt_overlay then prompt_overlay(state.shield) end
        end
    end
    local function shieldFor(dialog)
        ensureShield()
        local widget=dialog and dialog.movable and dialog.movable[1]
        local sz=widget and widget:getSize()
        if not sz or not sz.w or not sz.h then
            state.shield.box=nil -- Native fullscreen editors paint their own backing.
            return
        end
        local sw,sh=Screen:getWidth(),Screen:getHeight()
        local pad=math.max(0,Screen:scaleBySize(2))
        local offset=dialog.movable and dialog.movable._moved_offset_y or 0
        local w=math.min(sw,sz.w+2*pad)
        local h=math.min(sh,sz.h+2*pad)
        local previous_box=state.shield.box
        local position=dialog._flipside_meaning_position
        local next_box={x=math.floor((sw-w)/2)+(position and position.dx or 0),
            y=(position and position.y or math.floor((sh-sz.h)/2)+offset)-pad,w=w,h=h}
        state.shield.box=next_box
        if state.navigating and previous_box then
            -- The close & reopen cycle should touch only the union of both
            -- meaning rectangles, not repaint the entire Kindle screen.
            -- The underlying card and shield are repainted inside this small
            -- region, cleaning up ink from a longer previous definition.
            local x=math.max(0,math.min(previous_box.x,next_box.x))
            local y=math.max(0,math.min(previous_box.y,next_box.y))
            local r=math.min(sw,math.max(previous_box.x+previous_box.w,next_box.x+next_box.w))
            local b=math.min(sh,math.max(previous_box.y+previous_box.h,next_box.y+next_box.h))
            if r>x and b>y then
                UIManager:setDirty('all','ui',Geom:new{x=x,y=y,w=r-x,h=b-y})
            end
        else
            UIManager:setDirty('all','ui')
        end
    end
    -- Compact menu using ButtonDialog rows instead of the fullscreen Menu.
    -- ButtonTable exposes per-item font_face: unlike Menu's internal
    -- smallinfofont, this respects the user's global saved popup font.
    local function showRows(title, entries, onChoose, onBack, opts)
        if state.closed then return end
        removeDialog()
        removePopup()
        ensureShield()
        state.shield.show_card_behind=false
        local rows={}
        local measured_kindle=opts and opts.kindle_list and kindleMeaningList()
            and prompt_overlay and interior_provider and interior_provider()~=nil
        -- Only the review meaning settings and their two list pickers get
        -- the Kindle readability boost. Keep the global preference relative
        -- and within its existing maximum; card content fonts stay separate.
        local kindle_typography=prompt_overlay and kindleMeaningList() and opts
            and (opts.kindle_list or opts.normal_framed_font)
        local size=Typography.SIZE or 17
        if kindle_typography then size=math.min(28,math.floor(size*1.2+.5)) end
        local key=require('flipside_ai_batch_typography').name()
        if onBack then
            rows[#rows+1]={{
                text='‹  Back',font_face=key,font_size=size,
                font_bold=false,align='left',
                callback=function()
                    removeDialog()
                    UIManager:nextTick(onBack)
                end,
            }}
        end
        for _,entry in ipairs(entries) do
            local e=entry
            rows[#rows+1]={{
                text=e.text or '', font_face=key,font_size=e.center_pager and 12 or size,
                _fs_fixed_pager_font=e.center_pager and 12 or nil,
                _fs_measure_preview=measured_kindle and e.id~=nil or nil,
                _fs_kindle_preview=kindle_typography and opts.kindle_list and e.id~=nil or nil,
                font_bold=false, align=e.center_pager and 'center' or 'left',
                enabled=e.enabled~=false,
                callback=function()
                    if opts and opts.remember_scroll and state.dialog and state.dialog.getScrolledOffset then
                        local ok,offset=pcall(state.dialog.getScrolledOffset,state.dialog)
                        if ok and offset then state.list_offset=offset end
                    end
                    local old=state.dialog
                    -- Closing the old dialog explicitly does NOT invoke its
                    -- outside-tap handler (which dismisses the session).
                    state.dialog=nil
                    if old then UIManager:close(old) end
                    if onChoose then onChoose(e) end
                end,
            }}
        end
        -- Native bold heading, using the same global meaning font as rows.
        -- ButtonDialog's built-in title only accepts a face, not a bold flag.
        -- The supported _added_widgets title slot lets us use TextBoxWidget
        -- with bold=true without changing the user's chosen font family.
        local dlg
        local function build(width, font_size, compact)
            local heading_width=math.max(1,width
                -2*Size.border.window-2*Size.padding.button
                -2*(Size.padding.default+Size.margin.default))
            local heading=TextBoxWidget:new{
                text=title,width=heading_width,
                face=Typography.face(font_size),
                bold=true,alignment='left',not_focusable=true,
            }
            for _,row in ipairs(rows) do for _,button in ipairs(row) do
                -- The page indicator is not interface text: keep its nominal
                -- size independent of the UI preference and fit attempts.
                button.font_size=button._fs_fixed_pager_font or font_size
                if button._fs_measure_preview then
                    -- ButtonDialog subtracts its border/padding before building
                    -- ButtonTable; ButtonTable then adds left/right button padding.
                    -- Measure the wrapped label at that actual usable width.
                    local label_width=math.max(1,width-2*Size.border.window
                        -2*Size.padding.button-2*(Size.padding.large or Size.padding.button))
                    local probe=TextBoxWidget:new{text=button.text,width=label_width,
                        face=Typography.face(button.font_size,key),bold=false,
                        alignment='left',justified=false,line_height=.10}
                    local clearance=math.max(2,Screen:scaleBySize(4))
                    button.height=math.ceil(probe:getSize().h)+2*clearance
                    if probe.free then probe:free() end
                end
            end end
            local dialog_options={
                width=width, _added_widgets={heading},
                info_face=Typography.face(font_size),
                buttons=rows, use_info_style=true, dismissable=true,
                tap_close_callback=function()
                    if state.dialog==dlg then state.dialog=nil end
                    if onBack then UIManager:nextTick(onBack) else finish() end
                end,
            }
            if not compact and not kindle_typography then return ButtonDialog:new(dialog_options) end
            -- The native ButtonTable supplies vertical padding and two spans
            -- per row. For this menu alone, make room for the normal-size
            -- glyphs by reducing those gaps, not the text. The synchronous
            -- adapters apply only to children of this exact dialog and are
            -- restored even if construction fails.
            local ok,ButtonTable=pcall(require,'ui/widget/buttontable')
            if not ok or type(ButtonTable.new)~='function' or type(Button.new)~='function'
                    or not Size.span or not Size.padding.buttontable then
                return ButtonDialog:new(dialog_options)
            end
            local original_button_new,original_table_new=Button.new,ButtonTable.new
            local raw_button_new,raw_table_new=rawget(Button,'new'),rawget(ButtonTable,'new')
            local previews={}
            for _,row in ipairs(rows) do
                local entry=row[1]
                if entry._fs_kindle_preview then previews[entry.text]=entry end
            end
            Button.new=function(class,o)
                if not (o.show_parent and o.show_parent.buttons==rows) then
                    return original_button_new(class,o)
                end
                if compact then
                    o.padding_v=math.floor(Size.padding.buttontable*compact)
                    if measured_kindle then
                        -- Never compress the separator clearance to zero.
                        o.padding_v=math.max(math.max(1,Screen:scaleBySize(1)),o.padding_v)
                    end
                end
                -- Native Button may silently reduce a long label to fit a
                -- one-line reference height. Measure the actual inner width
                -- and install a wrapped label at the chosen size instead.
                local entry=previews[o.text]
                local fresh
                if entry and type(o.width)=='number' then
                    local pad=o.padding_h or o.padding or Size.padding.buttontable
                    local width=o.width-2*(pad+(o.margin or 0)+(o.bordersize or 0))
                    if width>0 then
                        fresh=TextBoxWidget:new{text=o.text,width=width,
                            face=Typography.face(entry.font_size,key),bold=false,
                            alignment='left',justified=false,line_height=.10,
                            fgcolor=o.enabled==false and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK,
                            bgcolor=o.background or Blitbuffer.COLOR_WHITE}
                        local z=fresh:getSize()
                        o.height=math.max(o.height or 0,math.ceil(z.h)+2*math.max(2,Screen:scaleBySize(4)))
                    end
                end
                local b=original_button_new(class,o)
                if fresh then
                    local container,old=b.label_container,b.label_widget
                    local d=container and container.dimen
                    local z=fresh:getSize()
                    if d and old and container[1]==old and z.w<=d.w and z.h<=d.h then
                        if old.free then old:free(true) end
                        container[1]=fresh;b.label_widget=fresh
                        b.text_font_size=entry.font_size;b.did_truncation_tweaks=true
                    elseif fresh.free then fresh:free() end
                end
                return b
            end
            ButtonTable.new=function(class,o)
                if compact and o.show_parent and o.show_parent.buttons==rows then
                    o.addVerticalSpan=function(self)
                        local h=math.floor(Size.span.vertical_default*compact)
                        if h>0 then table.insert(self.container,VerticalSpan:new{width=h}) end
                    end
                end
                return original_table_new(class,o)
            end
            local made,result=pcall(ButtonDialog.new,ButtonDialog,dialog_options)
            Button.new=raw_button_new
            ButtonTable.new=raw_table_new
            if not made then error(result,0) end
            return result
        end
        -- Both framed single-meaning pickers use the same horizontal gesture
        -- range and lifecycle guards. Endpoints wrap in their selection callbacks.
        local function bindFramedSwipe(candidate,event,spec)
            candidate.ges_events=candidate.ges_events or {}
            candidate.ges_events[event]={GestureRange:new{ges='swipe',range=function()
                return candidate.movable and candidate.movable.dimen
            end}}
            candidate['on'..event]=function(_,_,ges)
                if state.closed or state.dialog~=candidate then return false end
                local direction=ges and ges.direction
                local action=direction=='west' and 'next' or direction=='east' and 'prev'
                if not action then return false end
                if spec.count<2 then return true end
                removeDialog()
                onChoose({action=action})
                return true
            end
        end
        -- The framed priority picker has its own measured layout. It keeps
        -- the ordinary list (and its multi-selection pagination) untouched.
        local function buildPriority(bounds,n,pad)
            local spec=opts.framed_priority
            local border=Size.border.window
            local width=bounds.w-2*(border+pad)-2
            if width<=0 then return end
            local Line=require('ui/widget/linewidget')
            local function px(v) return math.max(1,Screen:scaleBySize(v)) end
            local content=VerticalGroup:new{align='center'}
            local heading=TextBoxWidget:new{text=title,width=width,face=Typography.face(n),
                bold=true,alignment='left',justified=false}
            local rule=function() return Line:new{dimen=Geom:new{w=width,h=px(1)},
                background=Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK} end
            local buttons={}
            local function choose(entry)
                if state.closed or state.dialog~=dlg or entry.enabled==false then return end
                removeDialog()
                onChoose(entry)
            end
            local function cell(label,w,entry)
                local probe=TextWidget:new{text=label,face=Typography.face(n)}
                local sz=probe:getSize()
                local height=math.max(px(30),sz.h+2*pad)
                if probe.free then probe:free() end
                if sz.w+2*px(2)>w then return nil end
                local button=Button:new{text=label,width=w,height=height,padding_h=0,padding_v=0,
                    bordersize=0,radius=0,text_font_face=key,text_font_size=n,text_font_bold=false,
                    enabled=entry.enabled~=false,_vocab_no_feedback=true,
                    callback=function() choose(entry) end}
                buttons[#buttons+1]=button
                return button
            end
            local half=math.floor(width/2)
            local up=cell('↑ Move up',half,{action='up',enabled=spec.position>1})
            local down=cell('↓ Move down',width-half,{action='down',enabled=spec.position<spec.count})
            local third=math.floor(width/3)
            local dots_width=width-2*third
            local back=cell('‹ Back',third,{action='back'})
            local done=cell('Done',third,{action='done'})
            -- Preserve the original indicator for ordinary lists. When it
            -- cannot fit, compact the dots independently of the controls.
            -- Extremely large lists use a window of dots with ellipses at
            -- the hidden ends, without changing the selection or swipe range.
            local function makeDots()
                local function marks(first,last)
                    local out={}
                    if first>1 then out[#out+1]='…' end
                    for i=first,last do out[#out+1]=(i==spec.position) and '●' or '○' end
                    if last<spec.count then out[#out+1]='…' end
                    return out
                end
                local function measured(text,dn)
                    local w=TextWidget:new{text=text,face=Typography.face(dn),bold=false}
                    if w:getSize().w<=dots_width then return w end
                    if w.free then w:free() end
                end
                -- At most one distinct dot per pixel can ever be visible.
                if spec.count<=dots_width then
                    local all=marks(1,spec.count)
                    local original=measured(table.concat(all,' '),n)
                    if original then return original end
                    for dn=math.min(n,13),7,-1 do
                        local compact=measured(table.concat(all,''),dn)
                        if compact then return compact end
                    end
                end
                for k=math.min(9,spec.count),1,-1 do
                    local first=math.max(1,math.min(spec.count-k+1,spec.position-math.floor(k/2)))
                    local compact=measured(table.concat(marks(first,first+k-1),''),math.min(n,10))
                    if compact then return compact end
                end
                return measured('●',7)
            end
            local function discard()
                if heading.free then heading:free() end
                for _,b in ipairs(buttons) do if b.free then b:free() end end
            end
            if not(up and down and back and done) then discard();return end
            -- Back needs the same close/nextTick ordering as the native list.
            back.callback=function()
                if state.dialog~=dlg or state.closed then return end
                removeDialog();UIManager:nextTick(onBack)
            end
            local moves=HorizontalGroup:new{align='center',up,down}
            local dots=makeDots()
            if not dots then discard();return end
            local action_height=math.max(back:getSize().h,done:getSize().h,dots:getSize().h)
            local actions=HorizontalGroup:new{align='center',back,
                CenterContainer:new{dimen=Geom:new{w=dots_width,h=action_height},dots},done}
            local r1,r2,r3=rule(),rule(),rule()
            local overhead=heading:getSize().h+moves:getSize().h+actions:getSize().h
                +r1:getSize().h+r2:getSize().h+r3:getSize().h+2*pad+2*(border+pad)+2
            local available=bounds.h-overhead
            -- This is a priority picker, not the extended AI details view.
            -- Strip recognized appended AI fields for display only; keep the
            -- headword, part of speech and complete primary definition.
            local raw=tostring(spec.row.text or '')
            if spec.row.ai_key or Sections.parse(raw,spec.row.target or word) then
                raw=Sections.preview(nil,raw)
            end
            local text='●  '..spec.position..'. '..raw
            local probe=TextWidget:new{text='Ag',face=Typography.face(n)}
            local min_body=probe:getSize().h*2
            if probe.free then probe:free() end
            if available<min_body then
                for _,w in ipairs({heading,moves,actions,r1,r2,r3}) do if w.free then w:free() end end
                return
            end
            -- The framed priority picker should not show a side scroll bar.
            -- Use the freed vertical space and, only if needed, gently shrink
            -- the definition text while keeping controls unchanged.
            local body_width=math.max(1,width-2*px(4))
            local body
            for candidate_n=n,10,-1 do
                body=TextBoxWidget:new{text=text,width=body_width,face=Typography.face(candidate_n),
                    bold=false,alignment='left',justified=false}
                if body:getSize().h<=available and body:getSize().w<=body_width then break end
                if body.free then body:free() end
                body=nil
            end
            if not body then
                -- Match the Edit meanings fallback: show a bounded preview
                -- only when the full text cannot fit at the minimum size.
                -- The stored meaning is never shortened or rewritten.
                local chars=require('util').splitToChars(text)
                local lo,hi=1,#chars
                while lo<=hi do
                    local mid=math.floor((lo+hi)/2)
                    local sample=TextBoxWidget:new{text=table.concat(chars,'',1,mid)..'…',width=body_width,
                        face=Typography.face(10),bold=false,alignment='left',justified=false}
                    if sample:getSize().h<=available and sample:getSize().w<=body_width then
                        if body and body.free then body:free() end
                        body=sample;lo=mid+1
                    else
                        if sample.free then sample:free() end;hi=mid-1
                    end
                end
            end
            if not body then
                for _,w in ipairs({heading,moves,actions,r1,r2,r3}) do if w.free then w:free() end end
                return
            end
            local body_space=VerticalGroup:new{align='center',body}
            local unused=available-body:getSize().h
            if unused>0 then body_space[#body_space+1]=gap(unused) end
            for _,w in ipairs({heading,r1,moves,r2,gap(pad),body_space,gap(pad),r3,actions}) do
                content[#content+1]=w
            end
            local candidate=ButtonDialog:new{width=width,buttons={},_added_widgets={content},
                use_info_style=true,info_padding=0,info_margin=0,dismissable=true,
                _vocab_no_flash_surface=true,tap_close_callback=function()
                    if state.dialog==dlg then state.dialog=nil end
                    UIManager:nextTick(onBack)
                end}
            local shell=candidate.movable and candidate.movable[1]
            if not shell then if candidate.free then candidate:free() end;return end
            -- Same native shell/content pattern as the saved meaning viewer.
            shell[1]=content
            shell.padding=pad;shell.padding_top=pad;shell.padding_bottom=pad
            shell.padding_left=pad;shell.padding_right=pad
            shell.background=Blitbuffer.COLOR_WHITE
            shell.radius=px(8)
            local z=shell:getSize()
            if z.w>bounds.w or z.h>bounds.h then
                if candidate.free then candidate:free() end;return
            end
            for _,b in ipairs(buttons) do b.show_parent=candidate end
            body.dialog=candidate
            if body.text_widget then body.text_widget.dialog=candidate end
            candidate._fs_framed_priority=true
            bindFramedSwipe(candidate,'PrioritySwipe',spec)
            return candidate
        end
        local function buildEditCarousel(bounds,n,pad)
            local spec=opts.framed_edit
            local border=Size.border.window
            local width=bounds.w-2*(border+pad)-2
            if width<=0 then return end
            local Line=require('ui/widget/linewidget')
            local function px(v) return math.max(1,Screen:scaleBySize(v)) end
            local content=VerticalGroup:new{align='center'}
            local heading=TextBoxWidget:new{text=title,width=width,face=Typography.face(n),
                bold=true,alignment='left',justified=false}
            local rule=function() return Line:new{dimen=Geom:new{w=width,h=px(1)},
                background=Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK} end
            local buttons={}
            local function choose(entry)
                if state.closed or state.dialog~=dlg or entry.enabled==false then return end
                removeDialog()
                onChoose(entry)
            end
            local function cell(label,w,entry)
                local probe=TextWidget:new{text=label,face=Typography.face(n)}
                local sz=probe:getSize()
                local height=math.max(px(30),sz.h+2*pad)
                if probe.free then probe:free() end
                if sz.w+2*px(2)>w then return nil end
                local button=Button:new{text=label,width=w,height=height,padding_h=0,padding_v=0,
                    bordersize=0,radius=0,text_font_face=key,text_font_size=n,text_font_bold=false,
                    enabled=entry.enabled~=false,_vocab_no_feedback=true,
                    callback=function() choose(entry) end}
                buttons[#buttons+1]=button
                return button
            end
            local side=math.floor(width*.30)
            local right=math.floor(width*.34)
            local dots_width=width-side-right
            local back=cell('‹ Back',side,{action='back'})
            local delete=cell('Delete ALL',right,{action='delete_all'})
            local edit=cell('Edit',width,{id=spec.row.id})
            local function discard()
                if heading.free then heading:free() end
                for _,b in ipairs(buttons) do if b.free then b:free() end end
            end
            if not(back and delete and edit) then discard();return end
            back.callback=function()
                if state.dialog~=dlg or state.closed then return end
                removeDialog();UIManager:nextTick(onBack)
            end
            local marks={}
            for i=1,spec.count do marks[i]=i==spec.position and '●' or '○' end
            local dots_text=table.concat(marks,' ')
            local dots
            for dn=math.min(n,13),7,-1 do
                dots=TextWidget:new{text=dots_text,face=Typography.face(dn),bold=false}
                if dots:getSize().w<=dots_width then break end
                if dots.free then dots:free() end;dots=nil
            end
            if not dots then
                dots=TextBoxWidget:new{text=dots_text,width=dots_width,face=Typography.face(7),alignment='center',justified=false}
            end
            local action_height=math.max(back:getSize().h,delete:getSize().h,dots:getSize().h)
            local actions=HorizontalGroup:new{align='center',back,
                CenterContainer:new{dimen=Geom:new{w=dots_width,h=action_height},dots},delete}
            local r1,r2,r3=rule(),rule(),rule()
            local overhead=heading:getSize().h+edit:getSize().h+actions:getSize().h
                +r1:getSize().h+r2:getSize().h+r3:getSize().h+2*pad+2*(border+pad)+2
            local available=bounds.h-overhead
            -- The edit picker previews the definition; the editor retains all fields.
            -- Strip recognized appended AI fields for display only; keep the
            -- headword, part of speech and complete primary definition.
            local raw=tostring(spec.row.text or '')
            if spec.row.ai_key or Sections.parse(raw,spec.row.target or word) then
                raw=Sections.preview(nil,raw)
            end
            local text=spec.position..'. '..raw
            local probe=TextWidget:new{text='Ag',face=Typography.face(n)}
            local min_body=probe:getSize().h*2
            if probe.free then probe:free() end
            if available<min_body then
                for _,w in ipairs({heading,edit,actions,r1,r2,r3}) do if w.free then w:free() end end
                return
            end
            -- The framed edit picker should not show a side scroll bar.
            -- Use the freed vertical space and, only if needed, gently shrink
            -- the definition text while keeping controls unchanged.
            local body_width=math.max(1,width-2*px(4))
            local body
            for candidate_n=n,10,-1 do
                body=TextBoxWidget:new{text=text,width=body_width,face=Typography.face(candidate_n),
                    bold=false,alignment='left',justified=false}
                if body:getSize().h<=available then break end
                if body.free then body:free() end
                body=nil
            end
            if not body then
                local chars=require('util').splitToChars(text)
                local lo,hi=1,#chars
                while lo<=hi do
                    local mid=math.floor((lo+hi)/2)
                    local sample=TextBoxWidget:new{text=table.concat(chars,'',1,mid)..'…',width=body_width,
                        face=Typography.face(10),bold=false,alignment='left',justified=false}
                    if sample:getSize().h<=available then
                        if body and body.free then body:free() end
                        body=sample;lo=mid+1
                    else
                        if sample.free then sample:free() end;hi=mid-1
                    end
                end
            end
            if not body then
                for _,w in ipairs({heading,edit,actions,r1,r2,r3}) do if w.free then w:free() end end
                return
            end
            local body_space=VerticalGroup:new{align='center',body}
            local unused=available-body:getSize().h
            if unused>0 then body_space[#body_space+1]=gap(unused) end
            for _,w in ipairs({heading,r1,gap(pad),body_space,gap(pad),r2,edit,r3,actions}) do
                content[#content+1]=w
            end
            local candidate=ButtonDialog:new{width=width,buttons={},_added_widgets={content},
                use_info_style=true,info_padding=0,info_margin=0,dismissable=true,
                _vocab_no_flash_surface=true,tap_close_callback=function()
                    if state.dialog==dlg then state.dialog=nil end
                    UIManager:nextTick(onBack)
                end}
            local shell=candidate.movable and candidate.movable[1]
            if not shell then if candidate.free then candidate:free() end;return end
            -- Same native shell/content pattern as the saved meaning viewer.
            shell[1]=content
            shell.padding=pad;shell.padding_top=pad;shell.padding_bottom=pad
            shell.padding_left=pad;shell.padding_right=pad
            shell.background=Blitbuffer.COLOR_WHITE
            shell.radius=px(8)
            local z=shell:getSize()
            if z.w>bounds.w or z.h>bounds.h then
                if candidate.free then candidate:free() end;return
            end
            for _,b in ipairs(buttons) do b.show_parent=candidate end
            body.dialog=candidate
            if body.text_widget then body.text_widget.dialog=candidate end
            candidate._fs_framed_edit=true
            bindFramedSwipe(candidate,'EditMeaningSwipe',spec)
            return candidate
        end
        local interior=interior_provider and interior_provider()
        local safe=prompt_overlay and meaningSettingsBounds(interior)
        if prompt_overlay and not safe then finish();return end
        local fitted
        -- Long framed lists should retain readable UI typography. Re-page
        -- instead of fitting all the choices at a tiny point size. Back and
        -- the original selection callbacks are recreated on every page.
        local function paged(page,perpage)
            local pages=math.ceil(#entries/perpage)
            page=math.max(1,math.min(pages,page))
            local list={}
            for i=(page-1)*perpage+1,math.min(page*perpage,#entries) do list[#list+1]=entries[i] end
            local dots_pager=opts and opts.dots_pager
            if pages>1 then
                local label='‹  '..page..' / '..pages..'  ›'
                if dots_pager then
                    local dots={}
                    for i=1,pages do dots[i]=i==page and '●' or '○' end
                    label=table.concat(dots,pages>10 and '' or ' ')
                end
                list[#list+1]={text=label,_page=true,center_pager=dots_pager}
            end
            local flags={}
            for k,v in pairs(opts or {}) do flags[k]=v end
            flags.fitted_page=true
            flags.page_swipe=dots_pager and pages>1 and function(delta)
                paged((page-1+delta)%pages+1,perpage)
            end or nil
            flags.retry_normal_font=perpage>1 and function()
                paged(math.floor(((page-1)*perpage)/(perpage-1))+1,perpage-1)
            end or nil
            flags.retry_page=flags.retry_normal_font
            showRows(title,list,function(item)
                if item._page then paged(page%pages+1,perpage) elseif onChoose then onChoose(item) end
            end,onBack,flags)
        end
        if safe and prompt_overlay then
            local sw,sh=Screen:getWidth(),Screen:getHeight()
            local candidates={safe}
            for _,rect in ipairs(safe.alternatives or {}) do candidates[#candidates+1]=rect end
            local function tryFit(n,compact)
                for _,rect in ipairs(candidates) do
                    local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
                    local r,b=math.min(sw,math.floor(rect.x+rect.w)),math.min(sh,math.floor(rect.y+rect.h))
                    local bounds={x=x,y=y,w=r-x,h=b-y}
                    local width=bounds.w-2*Size.border.window-2*Size.padding.button
                    if width>0 and bounds.h>0 then
                        local candidate=build(width,n,compact)
                        local widget=candidate.movable and candidate.movable[1]
                        local z=widget and widget:getSize()
                        if z and z.w<=bounds.w and z.h<=bounds.h and not candidate.cropping_widget then
                            dlg=candidate;fitted=bounds;return true
                        end
                        if candidate.free then candidate:free() end
                    end
                end
                return false
            end
            if opts and (opts.framed_priority or opts.framed_edit) then
                -- Try normal typography in every measured interior first;
                -- reduce padding before allowing a smaller type size.
                for n=size,10,-1 do
                    for _,padding in ipairs({math.max(2,Screen:scaleBySize(5)),math.max(1,Screen:scaleBySize(2))}) do
                        for _,rect in ipairs(candidates) do
                            local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
                            local r,b=math.min(sw,math.floor(rect.x+rect.w)),math.min(sh,math.floor(rect.y+rect.h))
                            local bounds={x=x,y=y,w=r-x,h=b-y}
                            if opts.framed_edit then
                                dlg=buildEditCarousel(bounds,n,padding)
                            else
                                dlg=buildPriority(bounds,n,padding)
                            end
                            if dlg then fitted=bounds;break end
                        end
                        if dlg then break end
                    end
                    if dlg then break end
                end
                if not dlg then finish();return end
            else
            for n=size,10,-1 do
                if tryFit(n) then break end
                if prompt_overlay then
                    -- Prefer the same font as Default; compact only as much
                    -- as necessary. Preserve the existing small-screen fallback.
                    for _,factor in ipairs({.75,.5,.25,0}) do
                        if tryFit(n,factor) then break end
                    end
                    if dlg then break end
                end
                if n==size then
                    if opts and opts.retry_normal_font then return opts.retry_normal_font() end
                    if opts and opts.prefer_paging and not opts.fitted_page and #entries>2 then
                        return paged(1,math.min(8,#entries-1))
                    end
                end
            end
            end
        end
        -- Use smaller pages instead of hiding the template for a long list.
        -- Page navigation is local to this menu, not the review card.
        if not dlg and safe and prompt_overlay and not (opts and opts.fitted_page) and #entries>2 then
            return paged(1,math.min(5,#entries-1))
        end
        if not dlg and opts and opts.retry_page then return opts.retry_page() end
        if not dlg then
            -- On an unusably small interior, never paint a larger settings
            -- menu over (or instead of) the template. Return to the viewer.
            if safe and prompt_overlay then finish();return end
            dlg=build(math.floor(Screen:getWidth()*.91),size)
            if kindle_typography and opts.retry_normal_font and dlg.cropping_widget then
                if dlg.free then dlg:free() end
                return opts.retry_normal_font()
            end
        end
        local shell=dlg.movable and dlg.movable[1]
        if shell and shell[1] and shell.radius and SmoothAI.attach then
            SmoothAI.attach(shell,nil,nil,nil,fitted~=nil and interior~=nil)
        end
        state.shield.show_card_behind=fitted~=nil and interior~=nil
        dlg._fs_review_meaning_options_fit=fitted~=nil and interior~=nil
        -- Every list depth dismisses the entire local session on outside tap.
        -- Explicit Back and hardware Back retain their navigation.
        require("flipside_popup_dismiss").mark(dlg,finish)
        do
            dlg.onTapClose=function(self,_,ges)
                local p=ges and ges.pos
                local r=self.movable and self.movable.dimen
                if not p or not r or not r.w or not r.h then return true end
                if p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h then
                    if state.dialog==self then require("flipside_popup_dismiss").dismiss(UIManager,self,finish) end
                end
                -- Consume the dismissal: never activate the review card below.
                return true
            end
        end
        -- Native ButtonDialog:close requests flashui. Keep the meaning
        -- picker/priority/options transitions nonflashing as well.
        dlg.onCloseWidget=function(self)
            UIManager:setDirty(nil,function() return 'ui',self.movable.dimen end)
        end
        -- Keep the footer only in this card's compact meaning-settings session.
        -- Do not mark the fullscreen editor or reading viewer.
        if prompt_overlay then dlg._fs_review_meaning_options_shield=state.shield end
        state.dialog=dlg
        pinDialog(dlg,nil,fitted)
        if fitted and opts and opts.page_swipe then
            local current=dlg
            current.ges_events=current.ges_events or {}
            current.ges_events.FontPageSwipe={GestureRange:new{ges='swipe',range=function()
                return current.movable and current.movable.dimen
            end}}
            current.onFontPageSwipe=function(self,_,ges)
                if state.closed or state.dialog~=current then return false end
                local direction=ges and ges.direction
                local delta=direction=='west' and 1 or direction=='east' and -1
                if not delta then return false end
                local pos=ges.start_pos or ges.pos
                local r=current.movable and current.movable.dimen
                if not pos or not r or pos.x<r.x or pos.y<r.y or pos.x>=r.x+r.w or pos.y>=r.y+r.h then return false end
                opts.page_swipe(delta)
                return true
            end
        end
        shieldFor(dlg)
        UIManager:show(dlg)
        if opts and opts.offset and dlg.setScrolledOffset then
            pcall(dlg.setScrolledOffset,dlg,opts.offset)
        end
    end
    local function dictionary()
        finish()
        if not openDictionary then return end
        -- KOReader's dictionary close callback runs after its window closes.
        -- Reopen only the Meaning options screen that launched this lookup.
        -- This does not affect other dictionary windows or the card itself.
        UIManager:nextTick(function()
            local returned=false
            openDictionary(function()
                if returned then return end
                returned=true
                UIManager:nextTick(function()
                    if store.get(word) then
                        M.open(store,word,openDictionary,true,frame_provider,openAI,nil,onStepCard,interior_provider,prompt_overlay,review_model_provider)
                    end
                end)
            end)
        end)
    end
    local function navigate(step,meaning_only)
        if state.closed then return end
        local list=store.list(word)
        if #list==0 then finish();return end
        local row=list[state.position]
        if row and row.ai_key then
            local p=state.ai_page+step
            if state.ai_independent and state.ai_tab=='details' and not meaning_only then
                if state.ai_count<2 then return end
                state.ai_page=(state.ai_page-1+step)%state.ai_count+1
            elseif not meaning_only and p>=1 and p<=state.ai_count then
                state.ai_page=p
            elseif not meaning_only and state.ai_tab=='details' then
                return -- Details never navigate into another meaning.
            elseif state.card_view and not meaning_only and state.ai_count>1 and #list==1 then
                state.ai_page=(state.ai_page-1+step)%state.ai_count+1
            else
                if #list<2 then return end
                local next_position=(state.position-1+step)%#list+1
                state.position=next_position; state.ai_page=(not meaning_only and step<0 and (not state.ai_independent or state.card_view and state.ai_tab=='meanings')) and math.huge or 1
                state.detail_page=step<0 and math.huge or 1;state.detail_count=1
                -- A swipe on the expanded gray panel changes the selected
                -- meaning, not its detail page. Keep AI details expanded.
                local keep_expanded=meaning_only and state.ai_tab=='details' and list[next_position].ai_key
                state.ai_tab=keep_expanded and 'details' or 'meanings'
                state.ai_focus=false; state.ai_reveal=false
            end
        else
            local p=state.detail_page+step
            if p>=1 and p<=state.detail_count and state.detail_count>1 then
                state.detail_page=p
            elseif #list==1 and state.detail_count>1 then
                state.detail_page=(state.detail_page-1+step)%state.detail_count+1
            else
                if #list<2 then return end
                local next_position=(state.position-1+step)%#list+1
                state.position=next_position; state.ai_tab='meanings'
                state.detail_page=step<0 and math.huge or 1;state.detail_count=1
                state.ai_page=step<0 and math.huge or 1; state.ai_focus=false
            end
        end
        -- Only this meaning-to-meaning transition suppresses KOReader's
        -- ButtonDialog flashui close. Exiting/other dialogs behave normally.
        state.navigating=true
        local ok,err=pcall(render)
        state.navigating=false
        if not ok then error(err) end
    end

    -- A multiline native editor, not a one-line/compact input popup.
    local function editor(row,returnTo)
        if state.closed then return end
        removeDialog()
        removePopup()
        ensureShield()
        state.shield.box=nil
        local dlg
        local returned=false
        local function returnScreen(id)
            if returned then return end
            returned=true
            UIManager:nextTick(function()
                if state.closed then return end
                if id then focusId(id) end
                if returnTo then returnTo() else refresh(id) end
            end)
        end
        local buttons={{
            {text='Cancel',id='close',callback=function()
                UIManager:close(dlg)
                returnScreen(row and row.id)
            end},
            {text='Save',is_enter_default=true,callback=function()
                local text=dlg:getInputText()
                local ok,err,id
                if row then
                    ok,err=store.update(word,row.id,text)
                    id=row.id
                else
                    ok,id=store.save(word,text,'Manual')
                    if not ok then err=id end
                end
                if not ok then
                    UIManager:show(require('ui/widget/infomessage'):new{text=tostring(err),timeout=4})
                    return
                end
                UIManager:close(dlg)
                returnScreen(id)
            end},
        }}
        if row then
            -- Individual deletion belongs to the edit workflow, not to the
            -- clean carousel's primary menu.
            table.insert(buttons[1],2,{text='Delete',callback=function()
                UIManager:show(ConfirmBox:new{
                    text='Delete this saved meaning?',ok_text='Delete',
                    ok_callback=function()
                        local ok,err=store.delete(word,row.id)
                        if not ok then
                            UIManager:show(require('ui/widget/infomessage'):new{text=tostring(err or 'Could not delete meaning.'),timeout=4})
                            return
                        end
                        UIManager:close(dlg)
                        returnScreen(nil)
                    end,
                })
            end})
        end
        dlg=InputDialog:new{
            inputtext_class=require('flipside_meaning_editor'),
            title=(row and 'Edit meaning' or 'Add meaning')..' — '..tostring(word),
            input=row and row.text or '',
            input_hint='Definition',
            fullscreen=true,condensed=true,allow_newline=true,
            add_nav_bar=true,cursor_at_end=false,
            buttons=buttons,
            -- This screen is a native fullscreen editor. No extra blanking.
            close_callback=function()
                if not state.closed then returnScreen(row and row.id) end
            end,
        }
        -- KOReader's fullscreen InputDialog:onCloseWidget explicitly asks
        -- for a full-screen flash. Match its cleanup/onClose behavior, but
        -- redraw as ordinary UI for this one FlipSide meaning editor only.
        dlg.onCloseWidget=function(self)
            self:onClose()
            UIManager:setDirty(nil,'ui')
        end
        UIManager:show(dlg)
        if dlg.onShowKeyboard then dlg:onShowKeyboard() end
    end

    -- Direct selection, with controls always accessible. Small pages avoid
    -- having to scroll through 31 dictionaries just to reach Move up/down.
    -- Every row is one saved meaning, never a dictionary/source.
    prioritize=function()
        local rows=store.list(word)
        if #rows==0 then finish();return end
        local position
        for i,row in ipairs(rows) do
            if row.id==state.selected then position=i;break end
        end
        if not position then
            state.selected=rows[1].id
            position=1
        end
        if not kindleMeaningList() and prompt_overlay and interior_provider and interior_provider() then
            showRows('Prioritize meanings',{},function(choice)
                if choice.action=='done' then
                    state.priority_page=nil;state.priority_perpage=nil;options();return
                elseif choice.action=='prev' or choice.action=='next' then
                    local next_position=(position-1+(choice.action=='next' and 1 or -1))%#rows+1
                    state.selected=rows[next_position].id
                elseif choice.action=='up' or choice.action=='down' then
                    store.move(word,state.selected,choice.action=='up' and -1 or 1)
                end
                prioritize()
            end,function()state.priority_page=nil;state.priority_perpage=nil;options() end,{
                framed_priority={row=rows[position],position=position,count=#rows},
            })
            return
        end
        local perpage=state.priority_perpage or (kindleMeaningList() and math.min(5,#rows) or ((Screen:getHeight()<900) and 3 or 5))
        local pages=math.ceil(#rows/perpage)
        if not state.priority_page then state.priority_page=math.ceil(position/perpage) end
        state.priority_page=math.max(1,math.min(pages,state.priority_page))
        local page=state.priority_page
        local items={
            {text='↑  Move selected up',action='up',bold=true,enabled=position>1},
            {text='↓  Move selected down',action='down',bold=true,enabled=position<#rows},
        }
        local first=(page-1)*perpage+1
        local framed_kindle=kindleMeaningList() and prompt_overlay and interior_provider and interior_provider()
        for index=first,math.min(#rows,first+perpage-1) do
            local row=rows[index]
            items[#items+1]={
                text=(row.id==state.selected and '●  ' or '○  ')..
                    tostring(index)..'. '..snippet(row.text,75,framed_kindle),
                id=row.id,bold=row.id==state.selected,
            }
        end
        if pages>1 then
            if framed_kindle then
                items[#items+1]=meaningListDots(page,pages)
            else
                items[#items+1]={text='‹  Previous ('..page..'/'..pages..')',action='prev',enabled=page>1}
                items[#items+1]={text='Next ('..page..'/'..pages..')  ›',action='next',enabled=page<pages}
            end
        end
        local function pageSwipe(delta)
            state.priority_page=(page-1+delta)%pages+1
            prioritize()
        end
        items[#items+1]={text='Done',action='done',bold=true}
        showRows('Prioritize meanings',items,function(choice)
            if choice.action=='done' then state.priority_page=nil;state.priority_perpage=nil;options();return end
            if choice.id then
                state.selected=choice.id
            elseif choice.action=='page_dots' and framed_kindle then
                pageSwipe(1);return
            elseif choice.action=='prev' then
                state.priority_page=math.max(1,page-1)
            elseif choice.action=='next' then
                state.priority_page=math.min(pages,page+1)
            elseif choice.action=='up' or choice.action=='down' then
                store.move(word,state.selected,choice.action=='up' and -1 or 1)
                local ordered=store.list(word)
                for i,row in ipairs(ordered) do
                    if row.id==state.selected then
                        state.priority_page=math.ceil(i/perpage)
                        break
                    end
                end
            end
            prioritize()
        end,function()state.priority_page=nil;state.priority_perpage=nil;options() end,{
            kindle_list=kindleMeaningList(),
            fitted_page=framed_kindle and true or nil,
            page_swipe=framed_kindle and pages>1 and pageSwipe or nil,
            retry_normal_font=perpage>1 and #rows>1 and function()
                state.priority_perpage=math.min(perpage-1,#rows-1)
                -- A later page may need fewer rows. Preserve the viewed page
                -- rather than jumping back to a selection on another page.
                state.priority_page=math.ceil((framed_kindle and first or position)/state.priority_perpage)
                prioritize()
            end or nil,
        })
    end

    editList=function()
        local rows=store.list(word)
        if #rows==0 then refresh(nil);return end
        local entries={}
        local framed_kindle=kindleMeaningList() and prompt_overlay and interior_provider and interior_provider()
        for i,row in ipairs(rows) do
            entries[#entries+1]={text=tostring(i)..'. '..snippet(row.text,90,framed_kindle),id=row.id}
        end
        entries[#entries+1]={text='Delete ALL',action='delete_all',bold=true}
        local function chooseEdit(item)
            if item.action=='back' then options();return end
            if item.action=='delete_all' then
                -- The list has already closed. Own this confirmation until
                -- native CloseWidget, then restore the list or finish. Native
                -- Cancel/Back/outside callbacks run BEFORE UIManager:close.
                local confirm, accepted
                local confirmOptions={
                    text='Permanently delete ALL saved meanings for '..tostring(word)..'?',
                    ok_text='Delete ALL',
                    ok_callback=function() accepted=true end,
                    cancel_callback=function() accepted=false end,
                }
                local interior=interior_provider and interior_provider()
                local safe=prompt_overlay and meaningSettingsBounds(interior)
                if prompt_overlay and not safe then editList();return end
                if safe then
                    -- Use the same readable warning and native buttons as Delete card.
                    confirm=require('flipside_dialog_design').fitReviewConfirm(confirmOptions,safe,true)
                    if not confirm then editList();return end
                    -- This fitted confirmation is a prompt, even in Default.
                    -- Keep the review counter, not the underlying card text.
                    -- Ordinary meaning settings retain their own paint policy.
                    confirm._fs_review_meaning_options_fit=true
                    state.shield.show_card_behind=true
                    local shell=confirm.movable and confirm.movable[1]
                    if shell and shell[1] and shell.radius then SmoothAI.attach(shell,nil,nil,nil,true) end
                else confirm=ConfirmBox:new(confirmOptions) end
                if prompt_overlay then
                    confirm._fs_review_meaning_options_shield=state.shield
                end
                local nativeClose=confirm.onCloseWidget
                confirm.onCloseWidget=function(self,...)
                    local owned=state.dialog==self and not state.closed
                    if owned then state.dialog=nil end
                    if nativeClose then nativeClose(self,...) end
                    if not owned then return end
                    UIManager:nextTick(function()
                        if state.closed or state.dialog or state.popup then return end
                        if not accepted then editList();return end
                        local called,ok,err=pcall(store.delete,word)
                        if not called or not ok then
                            -- Restore navigation first; the error message must
                            -- never leave the invisible session shield alone.
                            editList()
                            UIManager:show(require('ui/widget/infomessage'):new{text=tostring((called and err or (not called and ok)) or 'Could not delete meanings.'),timeout=4})
                            return
                        end
                        finish()
                    end)
                end
                state.dialog=confirm
                UIManager:show(confirm)
                return
            end
            if item.id then
                for _,row in ipairs(store.list(word)) do
                    if row.id==item.id then editor(row,editList);return end
                end
            end
        end
        if not kindleMeaningList() and prompt_overlay and interior_provider and interior_provider() then
            local position=math.max(1,math.min(#rows,state.edit_position or state.position))
            state.edit_position=position
            showRows('Edit meanings',{},function(item)
                if item.action=='prev' or item.action=='next' then
                    state.edit_position=(position-1+(item.action=='next' and 1 or -1))%#rows+1
                    state.navigating=true
                    local ok,err=pcall(editList)
                    state.navigating=false
                    if not ok then error(err) end
                else
                    chooseEdit(item)
                end
            end,options,{framed_edit={row=rows[position],position=position,count=#rows}})
            return
        end
        if kindleMeaningList() then
            -- Keep Back and Delete ALL accessible on every page. Reduce the
            -- number of definitions before reducing the menu typography.
            local perpage=math.max(1,math.min(#rows,state.edit_list_perpage or 5))
            local pages=math.ceil(#rows/perpage)
            local page=math.max(1,math.min(pages,state.edit_list_page or 1))
            state.edit_list_page=page
            local visible={}
            for i=(page-1)*perpage+1,math.min(page*perpage,#rows) do
                visible[#visible+1]=entries[i]
            end
            if pages>1 then
                if framed_kindle then
                    visible[#visible+1]=meaningListDots(page,pages)
                else
                    visible[#visible+1]={text='‹  Previous ('..page..'/'..pages..')',action='prev',enabled=page>1}
                    visible[#visible+1]={text='Next ('..page..'/'..pages..')  ›',action='next',enabled=page<pages}
                end
            end
            visible[#visible+1]=entries[#entries]
            local function pageSwipe(delta)
                state.edit_list_page=(page-1+delta)%pages+1
                editList()
            end
            showRows('Edit meanings',visible,function(item)
                if item.action=='page_dots' and framed_kindle then
                    pageSwipe(1)
                elseif item.action=='prev' or item.action=='next' then
                    state.edit_list_page=math.max(1,math.min(pages,page+(item.action=='next' and 1 or -1)))
                    editList()
                else chooseEdit(item) end
            end,options,{
                kindle_list=true,
                fitted_page=framed_kindle and true or nil,
                page_swipe=framed_kindle and pages>1 and pageSwipe or nil,
                retry_normal_font=perpage>1 and function()
                    state.edit_list_perpage=perpage-1
                    state.edit_list_page=math.ceil(((page-1)*perpage+1)/state.edit_list_perpage)
                    editList()
                end or nil,
            })
            return
        end
        showRows('Edit meanings',entries,chooseEdit,options)
    end

    fontSizeMenu=function()
        local sizes={16,18,20,21,22,24,26,28,30}
        local entries={}
        for _,n in ipairs(sizes) do
            entries[#entries+1]={text=(store.getPopupFontSize()==n and '●  ' or '○  ')..n,value=n}
        end
        showRows('Font size',entries,function(item)
            if item.value then
                store.setPopupFontSize(item.value)
                options()
            end
        end,options,{prefer_paging=true,dots_pager=true})
    end
    options=function()
        if not store.get(word) then finish();return end
        local entries={
            {text='Prioritize meanings',action='priority'},
            {text='Dictionary',action='dictionary',enabled=openDictionary~=nil},
            {text='Add meaning',action='add'},
            {text='Edit meanings',action='edit'},
            {text='Font size: '..tostring(store.getPopupFontSize()),action='size'},
        }
        if openAI then
            table.insert(entries,3,{text='AI Define',action='ai'})
        end
        showRows('Meaning options',entries,function(item)
            local a=item.action
            if a=='priority' then prioritize()
            elseif a=='dictionary' then dictionary()
            elseif a=='ai' and openAI then finish(); UIManager:nextTick(openAI)
            elseif a=='add' then editor(nil,options)
            elseif a=='edit' then state.edit_position=nil;state.edit_list_page=nil;state.edit_list_perpage=nil;editList()
            elseif a=='size' then fontSizeMenu()
            end
        end,render,{close_all_on_outside=true,normal_framed_font=true,
            -- A short but height-constrained Kindle frame must not force all
            -- six options into tiny type. Page at the requested size first.
            prefer_paging=kindleMeaningList(),dots_pager=kindleMeaningList()})
    end

    render=function()
        if state.closed then return false end
        local list=store.list(word)
        if #list==0 then finish();return false end
        state.position=math.max(1,math.min(#list,state.position))
        local row=list[state.position]
        removeDialog()
        removePopup()
        ensureShield()
        state.shield.show_card_behind=true
        local sw,sh=Screen:getWidth(),Screen:getHeight()
        local total_w=math.floor(math.min(sw*.90,Screen:scaleBySize(650)))
        local framed_safe
        if interior_provider then framed_safe=interior_provider() end
        local function clampFrame(rect)
            local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
            local r,b=math.min(sw,math.floor(rect.x+rect.w)),math.min(sh,math.floor(rect.y+rect.h))
            return {x=x,y=y,w=r-x,h=b-y}
        end
        local exclusive_faces=interior_provider~=nil
        state.card_view=exclusive_faces
        local frame_alternatives
        if framed_safe then
            frame_alternatives=framed_safe.alternatives
            framed_safe=clampFrame(framed_safe)
            if framed_safe.w<=0 or framed_safe.h<=0 then finish();return false end
            total_w=framed_safe.w
        end
        local inner_w=math.max(120,total_w-2*(Size.border.window+Size.padding.button)-14)
        -- Keep definition text evenly inset from both popup borders.
        local body_side_margin=math.max(Screen:scaleBySize(14), math.floor(inner_w*.05))
        local text_w=math.max(80,inner_w-2*body_side_margin)
        local body_face=face(store)
        local structured=row.ai_key and Sections.parse(row.text,row.target or word)
        -- Also keep unrecognized older AI text readable and lossless.
        local ai_data=structured or (row.ai_key and {word=row.target or word,sections={{text=row.text}}})
        local has_ai_details=ai_data and #AICards.details(list,state.position,word)>0
        -- Never open an empty white face, including when browsing from a full entry.
        if ai_data and not has_ai_details and state.ai_tab=='details' then
            state.ai_tab='meanings'; state.ai_page=1; state.ai_reveal=false; state.ai_focus=true
        end
        -- Apply this style only to dictionary-sourced records. Manual and AI
        -- rows retain their own viewers even when interleaved in one list.
        if not ai_data then state.ai_independent=false end
        local dictionary_number
        if not ai_data and row.dictionary and row.dictionary ~= 'Manual' then
            dictionary_number=0
            for i=1,state.position do
                local item=list[i]
                if not item.ai_key and item.dictionary and item.dictionary ~= 'Manual' then
                    dictionary_number=dictionary_number+1
                end
            end
        end
        local dictionary_text
        local body
        local max_body_h=math.floor(sh*.48)
        -- Keep the shared upright UI family for all ordinary text. Only the
        -- translation requests a real italic face; never modify the shared face.
        local ai_faces, ai_italic_faces={},{}
        local italic_name
        local function aiFace(n,italic)
            if not ai_faces[n] then ai_faces[n]=face(store,n) end
            local regular=ai_faces[n]
            if not italic then return regular end
            if ai_italic_faces[n] then return ai_italic_faces[n] end
            local Font=require('ui/font')
            local function get(name)
                local ok,f=pcall(Font.getFace,Font,name,n)
                if ok and f then return f end
            end
            local chosen=italic_name and get(italic_name)
            if not chosen then
                local filename=regular.realname or regular.orig_font or fontKey(store)
                local stem,ext=filename:match('^(.*)(%.[TtOo][Tt][Ff])$')
                local candidates={}
                if stem then
                    stem=stem:gsub('[%-%_ ]?[Rr]egular$',''):gsub('[%-%_ ]?[Rr]oman$',''):gsub('[%-%_ ]?[Bb]ook$',''):gsub('[%-%_ ]?[Mm]edium$','')
                    for _,suffix in ipairs({'-Italic',' Italic','_Italic','Italic','-Oblique',' Oblique','_Oblique','Oblique'}) do
                        candidates[#candidates+1]=stem..suffix..ext
                    end
                end
                -- KOReader supplies NotoSans-Italic on supported builds.
                -- If a custom family lacks italics, prefer this native face.
                candidates[#candidates+1]='NotoSans-Italic.ttf'
                for _,name in ipairs(candidates) do
                    chosen=get(name)
                    if chosen then italic_name=name;break end
                end
            end
            ai_italic_faces[n]=chosen or regular
            return ai_italic_faces[n]
        end
        local ai_size=store.getPopupFontSize()
        local ai_safe
        local ai_header
        local ai_flush=false
        local dialog, toggleCardDetails
        -- Keep input on the statistics modal, including during synchronous
        -- construction before the native stack has inserted the child.
        local function wordStatsBlocksInput()
            return state.word_stats_opening or (state.word_stats
                and UIManager:isWidgetShown(state.word_stats))
        end
        -- All saved-meaning sources share the same live review and modal guards.
        local function openWordStats()
            local policy=require("flipside_popup_dismiss")
            if state.closed or state.popup~=dialog or state.dialog or not dialog
                    or wordStatsBlocksInput()
                    or not UIManager:isWidgetShown(dialog) or not policy.isTop(UIManager,dialog) then return end
            local bridge=package.loaded.flipside_learning_audit_bridge
            if bridge and bridge.showCompactWordDetails then
                local review_model=review_model_provider and review_model_provider()
                if not review_model then return end
                state.word_stats_opening=true
                local ok,child=pcall(bridge.showCompactWordDetails,word,dialog,review_model)
                state.word_stats_opening=nil
                if not ok then error(child,0) end
                state.word_stats=child
                if child then
                    local nativeClose=child.onCloseWidget
                    function child:onCloseWidget(...)
                        if state.word_stats==self then state.word_stats=nil end
                        if nativeClose then return nativeClose(self,...) end
                    end
                end
            end
        end
        local wordTap=prompt_overlay and openWordStats or nil
        local gear=Button:new{
            text='⚙',text_font_face='smallinfofont',text_font_size=22,
            bordersize=0,padding_h=Screen:scaleBySize(6),
            padding_v=Screen:scaleBySize(3),callback=function()
                if not wordStatsBlocksInput() then return options() end
            end,
        }
        if framed_safe and frame_alternatives and ai_data then
            -- Prefer a safe rectangle that can display the whole active face
            -- at the configured font. Circuit may offer taller alternatives.
            local first=AIPages.run(list,state.position)
            local expanded=state.ai_tab=='details'
            local blocks=AICards.singleBlocks(list,first,state.position,expanded,word)
            if expanded then
                local details={}
                for _,block in ipairs(blocks) do if block.kind=='detail' then details[#details+1]=block end end
                blocks=details
            end
            local scale=function(v) return math.max(1,Screen:scaleBySize(v)) end
            local shell_pad=math.max(2,scale(4))
            local function fits(rect)
                local w=rect.w-2*(Size.border.window+shell_pad)
                if w<=gear:getSize().w+scale(30) or rect.h<=0 then return false end
                local gd=gear:getSize()
                -- A real child keeps CenterContainer disposal/layout native-safe.
                local probe=CenterContainer:new{dimen=Geom:new{w=gd.w,h=gd.h},
                    HorizontalSpan:new{width=gd.w}}
                local header=AICards.header(AICards.data(row,word),w,ai_size,aiFace,scale,probe)
                local nav=expanded and {count=1,position=1} or {count=#list,position=state.position,gesture_only=not has_ai_details}
                local body=AICards.build(blocks,w,ai_size,aiFace,scale,state.position,first,expanded,nil,nil,nil,nav)
                local budget=rect.h-header:getSize().h-math.max(3,scale(5))-shell_pad-2*Size.border.window-2
                local result=header:getSize().w<=w and body:getSize().w<=w and body:getSize().h<=budget
                if header.free then header:free() end
                if body.free then body:free() end
                return result
            end
            if not fits(framed_safe) then
                for _,candidate in ipairs(frame_alternatives) do
                    local rect=clampFrame(candidate)
                    if fits(rect) then framed_safe=rect;break end
                end
            end
            total_w=framed_safe.w
        end
        -- Use measured font widths, rather than a fixed screen percentage.
        -- Only genuinely framed cards use adaptive sizing. Default and the
        -- standalone reader retain the original pre-frame popup sizing.
        if framed_safe and not (ai_data and state.ai_tab=='details') then
            local function measure(value,f,bold)
                local widest=0
                for line in (tostring(value or '')..'\n'):gmatch('(.-)\n') do
                    local probe=TextWidget:new{text=line,face=f,bold=bold,padding=0,
                        max_width=total_w*3}
                    widest=math.max(widest,probe:getSize().w)
                    if probe.free then probe:free() end
                    if widest>=total_w*2 then break end
                end
                return widest
            end
            local function px(n) return math.max(1,Screen:scaleBySize(n)) end
            local shell_extra=2*(Size.border.window+Size.padding.button)+14
            local body_extra=ai_data and px(90) or (dictionary_number and px(65) or px(36))
            local natural=0
            if ai_data then
                local first=AIPages.run(list,state.position)
                for _,block in ipairs(AICards.singleBlocks(list,first,state.position,false,word)) do
                    natural=math.max(natural,measure(block.text,body_face,false))
                end
            else natural=measure(row.text,body_face,false) end
            -- Prefer two or three compact lines for medium-length prose.
            local preferred=natural
            local header_size=math.min(32,math.floor(math.max(12,math.min(22,math.floor(ai_size*.72+.5)))*1.65+.5))
            local header_w=measure(ai_data and ai_data.word or word,aiFace(header_size),false)+gear:getSize().w+px(24)
            if ai_data then
                if ai_data.pos then header_w=header_w+measure(ai_data.pos,aiFace(math.max(11,math.floor(header_size*.52))),false)+px(30) end
                for _,section in ipairs(ai_data.sections or {}) do
                    if section.label=='Pronunciation' then header_w=header_w+measure(section.text,aiFace(math.max(12,math.floor(header_size*.55))),false)+px(10);break end
                end
            end
            local min_w=math.max(px(220),math.floor(total_w*.90))
            if not ai_data and #list>1 then
                min_w=math.max(min_w,measure(string.rep('○  ',math.min(#list,9)),face(store,14),false)+shell_extra)
            end
            total_w=math.min(total_w,math.max(min_w,preferred+body_extra+shell_extra,header_w+shell_extra))
            inner_w=math.max(1,total_w-shell_extra)
            body_side_margin=math.max(px(14),math.floor(inner_w*.05))
            text_w=math.max(1,inner_w-2*body_side_margin)
        elseif framed_safe then
            inner_w=math.max(1,total_w-2*(Size.border.window+Size.padding.button)-14)
            body_side_margin=math.max(Screen:scaleBySize(14),math.floor(inner_w*.05))
            text_w=math.max(1,inner_w-2*body_side_margin)
        end
        if ai_data then
            -- All elements share one inset; no double margins as in the old carousel.
            local inset=math.max(Screen:scaleBySize(5),math.floor(inner_w*.018))
            text_w=math.max(80,inner_w-2*inset)
            local safe=activeCardContentRect()
            if framed_safe then
                ai_safe=framed_safe
                -- The custom shell replaces ButtonDialog padding below.
                -- Its real horizontal overhead is just the border and the
                -- measured shell padding, not the native button-table space.
                local shell_pad=math.max(2,Screen:scaleBySize(4))
                inner_w=math.max(1,total_w-2*(Size.border.window+shell_pad))
                text_w=inner_w
            elseif safe and safe.h and safe.y and safe.h>0 then
                -- Same maximum vertical envelope as Classic/Circuit/Angular:
                -- measured center area minus the templates' frame_gap.
                -- Do not use the current (possibly very short) decorated card height.
                local pad=exclusive_faces and math.max(2,Screen:scaleBySize(6)) or math.min(Screen:scaleBySize(24),
                    math.max(Screen:scaleBySize(15),math.floor(safe.h*.04+.5)))
                ai_safe={y=math.ceil(safe.y+pad),h=math.max(1,math.floor(safe.h-2*pad))}
                local margin=(Size.padding.large or Size.padding.default)*2
                local side=exclusive_faces and math.max(2,Screen:scaleBySize(6)) or math.max(Screen:scaleBySize(15),math.floor(margin*.76+.5))
                ai_safe.w=math.max(1,(safe.w or sw)-2*side)
                -- The outer shell is normally narrower already. Cap it if necessary.
                total_w=math.min(total_w,ai_safe.w)
                inner_w=math.max(1,total_w-2*(Size.border.window+Size.padding.button)-14)
                inset=math.max(Screen:scaleBySize(5),math.floor(inner_w*.018))
                text_w=math.max(1,inner_w-2*inset)
            end
            local first,last=AIPages.run(list,state.position)
            state.ai_first,state.ai_last=first,last
            local expanded=state.ai_tab=='details'
            local function rerender()
                state.navigating=true
                local ok,err=pcall(render)
                state.navigating=false
                if not ok then error(err) end
            end
            local function toggleDetails()
                if not has_ai_details or state.closed or state.popup~=dialog or state.dialog
                        or wordStatsBlocksInput()
                        or not require("flipside_popup_dismiss").isTop(UIManager,dialog) then return end
                state.ai_tab=expanded and 'meanings' or 'details'
                state.ai_reveal=not expanded
                state.ai_focus=true
                rerender()
            end
            if has_ai_details then toggleCardDetails=toggleDetails end
            -- Flashcard faces are exclusive in every style. The standalone
            -- dictionary viewer retains its original layout and controls.
            local navigation={count=#list,position=state.position,gesture_only=not has_ai_details}
            local function expandedNavigation(count,position)
                return {meanings={count=#list,position=state.position},
                    details={count=count,position=position}}
            end
            if expanded then navigation=exclusive_faces and {count=2,position=1} or expandedNavigation(2,1) end
            local blocks=AICards.singleBlocks(list,first,state.position,expanded,word)
            local scale=function(v) return math.max(1,Screen:scaleBySize(v)) end
            local pages
            -- Measure with the configured size. Overflow is paginated, not
            -- handled by silently shrinking the definition font.
            ai_header=AICards.header(AICards.data(row,word),text_w,ai_size,aiFace,scale,gear,
                has_ai_details and toggleDetails or nil,wordTap)
            local available=ai_safe and ai_safe.h or math.floor(sh*.79)
            -- Reserve the measured footer even before we know how many pages
            -- are needed, plus shell padding, borders and header spacing.
            local probe=TextWidget:new{text='●',face=aiFace(12),padding=0}
            local footer_h=probe:getSize().h
            if probe.free then probe:free() end
            local shell_pad=math.max(2,scale(4))
            local header_gap=math.max(3,scale(5))
            max_body_h=available-ai_header:getSize().h-footer_h-header_gap-scale(1)-shell_pad-math.max(1,scale(2))-2*Size.border.window-2*Size.padding.button
            if exclusive_faces then
                -- AICards.build includes its own dots. The
                -- shell has no bottom padding for AI and no separate footer.
                max_body_h=available-ai_header:getSize().h-header_gap-shell_pad-2*Size.border.window-2
            end
            local render_size=ai_size
            state.ai_independent=exclusive_faces
            if max_body_h>0 then
                if exclusive_faces and expanded then
                    -- The details face owns the entire body. Its page count
                    -- is independent of the saved meanings on the front.
                    local details={}
                    for _,block in ipairs(blocks) do
                        if block.kind=='detail' then details[#details+1]=block end
                    end
                    blocks=details
                    navigation={count=2,position=1}
                    if framed_safe then
                        -- Fit complete detail rows before pagination. Keep the
                        -- configured size if every row fits on its own page;
                        -- shrink only the framed details face, not the header
                        -- or the user's saved font setting. Reserve the pager
                        -- in every measurement, exactly as the paginator does.
                        local function fitsDetail(block,n)
                            local widget=AICards.build({block},text_w,n,aiFace,scale,state.position,first,true,nil,nil,nil,navigation)
                            local dims=widget:getSize()
                            local fits=dims.h<=max_body_h and dims.w<=text_w
                            if widget.free then widget:free() end
                            return fits
                        end
                        -- Keep unusually large fields pageable rather than
                        -- forcing all details into tiny print. For numbered
                        -- examples, use complete sentences as overflow units.
                        local floor=math.min(ai_size,math.max(6,math.ceil(ai_size*.75)))
                        local prepared={}
                        for _,block in ipairs(blocks) do
                            if (block.label=='Example' or block.label=='Examples') and block.text:match('^%s*%d+%.%s+') and not fitsDetail(block,math.min(floor,6)) then
                                local sentences={}
                                local current
                                for line in (block.text..'\n'):gmatch('(.-)\n') do
                                    if line:match('^%s*%d+%.%s+') then
                                        if current then sentences[#sentences+1]=current end
                                        current=line
                                    elseif current then current=current..'\n'..line
                                    else current=line end
                                end
                                if current then sentences[#sentences+1]=current end
                                if #sentences>1 then
                                    for _,sentence in ipairs(sentences) do
                                        local item={}
                                        for k,v in pairs(block) do item[k]=v end
                                        item.text=sentence
                                        prepared[#prepared+1]=item
                                    end
                                else prepared[#prepared+1]=block end
                            else prepared[#prepared+1]=block end
                        end
                        blocks=prepared
                        for _,block in ipairs(blocks) do
                            -- An enormous unnumbered field retains its existing
                            -- lossless pagination instead of shrinking all rows.
                            local example=block.label=='Example' or block.label=='Examples'
                            local numbered=example and block.text:match('^%s*%d+%.%s+')
                            local legacy_multiple=example and not numbered and block.text:match('[%.!?]%s+%S')
                            local minimum=example and math.min(floor,6) or floor
                            if not legacy_multiple and fitsDetail(block,minimum) then
                                while render_size>minimum and not fitsDetail(block,render_size) do
                                    render_size=render_size-1
                                end
                            end
                        end
                    end
                    pages=AICards.paginate(blocks,text_w,render_size,aiFace,scale,max_body_h,state.position,first,true,navigation)
                    -- Let each detail page use its own measured height;
                    -- the dots follow the last visible row without filler.
                elseif exclusive_faces then
                    -- Keep the entire definition, translation and General
                    -- section together when possible. On a flashcard,
                    -- paginate exceptional overflow at the readable floor.
                    -- Never insert a scroll viewport.
                    navigation.fit_front=true
                    local minimum=math.min(ai_size,12)
                    for n=ai_size,minimum,-1 do
                        local widget=AICards.build(blocks,text_w,n,aiFace,scale,state.position,first,false,nil,nil,true,navigation)
                        local dims=widget:getSize()
                        local fits=dims.h<=max_body_h and dims.w<=text_w
                        if widget.free then widget:free() end
                        if fits then render_size=n;pages={blocks};break end
                    end
                    if not pages then
                        render_size=minimum
                        pages=AICards.paginate(blocks,text_w,render_size,aiFace,scale,max_body_h,
                            state.position,first,false,{count=2,position=1,fit_front=true,gesture_only=not has_ai_details})
                    end
                else
                    pages=AICards.paginate(blocks,text_w,ai_size,aiFace,scale,max_body_h,state.position,first,expanded,navigation)
                end
            end
            if pages and #pages>1 and not expanded and #list==1 and not exclusive_faces then
                -- The page-dot row needs the same translation clearance as meaning dots.
                pages=AICards.paginate(blocks,text_w,ai_size,aiFace,scale,max_body_h,state.position,first,expanded,{count=2,position=1,gesture_only=not has_ai_details})
            end
            if not pages or #pages==0 then
                logger.warn('FlipSide AI meaning cannot fit in display bounds')
                if ai_header and ai_header.free then ai_header:free() end
                finish(); return false
            end
            if state.ai_focus then
                local found
                for i,p in ipairs(pages) do
                    for _,block in ipairs(p) do
                        if block.index==state.position then found=i; break end
                    end
                    if found then break end
                end
                state.ai_page=found or 1
                if state.ai_reveal and expanded then
                    -- When cards fill the page, show the first details page on expansion.
                    for i,p in ipairs(pages) do
                        local has=false
                        for _,block in ipairs(p) do if block.kind=='detail' then has=true;break end end
                        if has then state.ai_page=i;break end
                    end
                end
                state.ai_reveal=false
                state.ai_focus=false
            end
            state.ai_count=#pages
            state.ai_page=math.max(1,math.min(#pages,state.ai_page))
            local page=pages[state.ai_page]
            if expanded then
                navigation=exclusive_faces and {count=#pages,position=state.ai_page} or expandedNavigation(#pages,state.ai_page)
            elseif #pages>1 then
                navigation={count=#pages,position=state.ai_page,fit_front=exclusive_faces,gesture_only=not has_ai_details}
            end
            -- A single meaning uses the original seamless gray shell even
            -- when other meanings are saved for this word.
            ai_flush=AICards.flushCard(page,state.position,expanded) and #pages==1
            body=AICards.build(page,text_w,render_size,aiFace,scale,state.position,first,expanded,nil,toggleDetails,ai_flush,navigation,cardBackground())
        elseif dictionary_number then
            state.ai_tab='meanings'; state.ai_count=1
            if not exclusive_faces then state.detail_page=1;state.detail_count=1 end
            local function scale(n) return math.max(1,Screen:scaleBySize(n)) end
            local gray=cardBackground()
            local Frame=require('ui/widget/container/framecontainer')
            -- Match the approved reference: a left-aligned word, gear at
            -- right, and a single gray region with a numbered black badge.
            ai_header=AICards.header({word=word,sections={}},inner_w,ai_size,aiFace,scale,gear,nil,wordTap)
            local badge_face=face(store,math.max(12,math.min(24,store.getPopupFontSize())))
            local badge_text=TextWidget:new{text=tostring(dictionary_number),face=badge_face,bold=false,
                fgcolor=Blitbuffer.COLOR_WHITE,bgcolor=Blitbuffer.COLOR_BLACK,padding=0}
            local badge_dims=badge_text:getSize()
            local edge=scale(1)
            local badge_w=math.max(scale(32),badge_dims.w+2*scale(5))
            local badge_h=math.max(scale(29),badge_dims.h+2*scale(3))
            local badge=SmoothAI.attach(Frame:new{
                CenterContainer:new{dimen=Geom:new{w=badge_w,h=badge_h},badge_text},
                padding=0,margin=0,bordersize=edge,radius=scale(5),
                background=Blitbuffer.COLOR_BLACK,color=Blitbuffer.COLOR_BLACK,
            })
            local inset=scale(6)
            local number_gap=scale(9)
            local definition_w=math.max(1,inner_w-2*inset-badge:getSize().w-number_gap)
            local original_max=math.floor(sh*.53)
            if framed_safe then
                local probe=TextWidget:new{text='●',face=face(store,14)}
                local footer_h=probe:getSize().h
                if probe.free then probe:free() end
                original_max=framed_safe.h-ai_header:getSize().h
                    -scale(18)-scale(15)-footer_h-2*Size.border.window-2*Size.padding.button-scale(12)
                if original_max<badge:getSize().h then finish();return false end
            end
            if exclusive_faces then
                dictionary_text=fitCardText(store,state,row,definition_w,original_max,'left',gray)
                if not dictionary_text then finish();return false end
            else
                dictionary_text=TextBoxWidget:new{text=row.text,face=body_face,width=definition_w,
                    bold=false,bgcolor=gray,alignment='left',justified=false}
            end
            if not exclusive_faces and dictionary_text:getSize().h>original_max then
                if dictionary_text.free then dictionary_text:free() end
                -- Preserve the entire saved text (including unusual dictionary
                -- entries); only exceptionally long entries need vertical scroll.
                dictionary_text=ScrollTextWidget:new{text=row.text,face=body_face,width=definition_w,height=original_max,
                    bold=false,bgcolor=gray,alignment='left',justified=false}
                -- Native ScrollTextWidget does not forward bgcolor to its TextBoxWidget.
                -- Match the existing gray shell and rebuild the already rendered bitmap
                -- locally, without resetting scroll geometry or scheduling a refresh.
                local inner=dictionary_text.text_widget
                if inner and inner.bgcolor~=gray then
                    inner.bgcolor=gray
                    if type(inner._renderText)=='function' and type(inner.virtual_line_num)=='number'
                            and type(inner.lines_per_page)=='number' then
                        inner:_renderText(inner.virtual_line_num,inner.virtual_line_num+inner.lines_per_page-1)
                    end
                end
            end
            local line=HorizontalGroup:new{align='top',HorizontalSpan:new{width=inset},badge,
                HorizontalSpan:new{width=number_gap},dictionary_text,HorizontalSpan:new{width=inset}}
            body=VerticalGroup:new{align='left',gap(scale(9)),line,gap(scale(9))}
        else
            state.ai_tab='meanings'; state.ai_count=1
            if not exclusive_faces then state.detail_page=1;state.detail_count=1 end
            local original_max=math.floor(sh*.53)
            if framed_safe then
                local title_probe=TextWidget:new{text=tostring(word),face=face(store,math.min(25,store.getPopupFontSize())),bold=true}
                local footer_probe=TextWidget:new{text='●',face=face(store,14)}
                local overhead=math.max(gear:getSize().h,title_probe:getSize().h)+footer_probe:getSize().h
                    +Screen:scaleBySize(28)+2*Size.border.window+2*Size.padding.button
                if title_probe.free then title_probe:free() end
                if footer_probe.free then footer_probe:free() end
                original_max=framed_safe.h-overhead
                if original_max<=0 then finish();return false end
            end
            if exclusive_faces then
                body=fitCardText(store,state,row,text_w,original_max,'center')
                if not body then finish();return false end
            else
                body=TextBoxWidget:new{text=row.text,face=body_face,width=text_w,
                    alignment='center',justified=false}
            end
            if not exclusive_faces and body:getSize().h>original_max then
                if body.free then body:free() end
                body=ScrollTextWidget:new{text=row.text,face=body_face,width=text_w,height=original_max,
                    alignment='center',justified=false}
            end
        end
        local header=ai_header
        if not ai_data and not dictionary_number then
        local title=TextWidget:new{
            text=tostring(ai_data and ai_data.word or word),face=ai_data and aiFace(math.min(25,ai_size+2)) or face(store,math.min(25,store.getPopupFontSize())),
            bold=true,max_width=math.max(60,inner_w-gear:getSize().w-6),
        }
        local title_w=title:getSize().w
        local gear_w=gear:getSize().w
        local before=math.max(0,math.min(math.floor((inner_w-title_w)/2),inner_w-title_w-gear_w))
        local after=math.max(0,inner_w-before-title_w-gear_w)
        header=HorizontalGroup:new{
            align='center',HorizontalSpan:new{width=before},AICards.tapHeadword(title,wordTap),
            HorizontalSpan:new{width=after},gear,
        }
        end
        -- The AI disclosure row owns all indicators. Native meaning dots
        -- are unchanged, and no second page-dot row can be added.
        local dots={}
        local first=math.max(1,math.min(state.position-4,#list-8))
        local last=math.min(#list,first+8)
        for n=first,last do
            dots[#dots+1]=(n==state.position and '●' or '○')
        end
        local progress=(ai_data or (dictionary_number and #list==1)) and '' or table.concat(dots,'  ')
        if exclusive_faces and not ai_data and state.detail_count>1 then
            -- Keep the existing single pager row. For an overflowing entry,
            -- its dots track the internal pages; the next swipe at the end
            -- continues to the next saved meaning (or wraps if there is one).
            local count=state.detail_count
            for limit=math.min(count,9),1,-1 do
                dots={}
                local start=math.max(1,math.min(state.detail_page-math.floor(limit/2),count-limit+1))
                for n=start,start+limit-1 do
                    dots[#dots+1]=n==state.detail_page and '●' or '○'
                end
                progress=table.concat(dots,'  ')
                local probe=TextWidget:new{text=progress,face=face(store,14)}
                local fits=probe:getSize().w<=inner_w
                if probe.free then probe:free() end
                if fits then break end
            end
        end
        local spacing=(ai_data or dictionary_number) and math.max(3,Screen:scaleBySize(5)) or math.max(4,Screen:scaleBySize(8))
        local content=VerticalGroup:new{align='center',header,gap(spacing)}
        content[#content+1]=body
        if (not ai_data and not dictionary_number) or progress~='' then
            local footer_text=TextWidget:new{text=progress,face=ai_data and aiFace(12) or face(store,14),
                padding=ai_data and 0 or nil,bgcolor=dictionary_number and cardBackground() or (ai_data and Blitbuffer.COLOR_WHITE or nil)}
            local footer=CenterContainer:new{dimen=Geom:new{w=ai_data and text_w or inner_w,h=footer_text:getSize().h},footer_text}
            content[#content+1]=gap(ai_data and math.max(1,Screen:scaleBySize(1)) or spacing);content[#content+1]=footer
            if dictionary_number then content[#content+1]=gap(spacing) end
        end
        if content:getSize().h>((framed_safe or ai_safe) and (framed_safe or ai_safe).h or sh*.83) then
            logger.warn('FlipSide meaning popup exceeds safe screen height')
            finish()
            return false
        end
        dialog=ButtonDialog:new{
            width=total_w,buttons={},_added_widgets={content},
            dismissable=true,use_info_style=true,info_padding=0,info_margin=0,
            -- Use FlipSide's existing no-inversion button handler only here;
            -- the reader's normal buttons and dictionary are untouched.
            _vocab_no_flash_surface=true,
            tap_close_callback=function()
                -- ButtonDialog:onClose itself removes the window after this
                -- callback. Release the background on the following UI tick
                -- to keep the stack order safe on Kindle as well as Android.
                if state.popup==dialog then state.popup=nil end
                UIManager:nextTick(finish)
            end,
        }
        if (ai_data or dictionary_number) and dialog.movable and dialog.movable[1] then
            -- ButtonDialog inserts a separator and empty ButtonTable even
            -- when buttons={}. Use its event handling but only our content
            -- in the existing outer frame. No global widget changes.
            local shell=dialog.movable[1]
            shell[1]=content
            shell.padding=math.max(2,Screen:scaleBySize(4))
            shell.padding_top=shell.padding
            shell.padding_bottom=dictionary_number and 0 or (ai_data and (progress=='' and 0 or math.max(1,Screen:scaleBySize(2))) or shell.padding)
            shell.padding_left=shell.padding
            shell.padding_right=shell.padding
            shell.background=Blitbuffer.COLOR_WHITE
            shell.radius=math.max(3,Screen:scaleBySize(8))
            local split,lower
            if ai_flush or dictionary_number then
                split=(shell.bordersize or 0)+shell.padding_top+header:getSize().h+spacing
                lower=cardBackground()

            end
            SmoothAI.attach(shell,split,lower,nil,framed_safe~=nil)
            if ai_safe then
                local measured=shell:getSize()
                if measured.h>ai_safe.h or measured.w>ai_safe.w then
                    logger.warn('FlipSide AI meaning exceeds template envelope')
                    if dialog.free then dialog:free() end
                    finish(); return false
                end
            end
            -- Keep a native parent for button feedback after replacing layout.
            gear.show_parent=dialog
        end
        if framed_safe and dialog.movable and dialog.movable[1] then
            local shell=dialog.movable[1]
            if not (ai_data or dictionary_number) and shell[1] and shell.radius then
                SmoothAI.attach(shell,nil,nil,nil,true)
            end
            local measured=shell:getSize()
            if measured.w>framed_safe.w or measured.h>framed_safe.h then
                logger.warn('FlipSide saved meaning exceeds actual frame interior')
                if dialog.free then dialog:free() end
                finish();return false
            end
        end
        -- Start inside: navigate meanings/detail pages. Start outside: browse
        -- flashcards through the owner's existing stepCard (no rating).
        -- Reader-only viewers keep their original local swipe zone.
        dialog.ges_events.SwipeMeaning={GestureRange:new{
            ges='swipe',
            range=function()
                if onStepCard then return Geom:new{x=0,y=0,w=sw,h=sh} end
                return dialog.movable and dialog.movable.dimen
            end,
        }}
        dialog.onSwipeMeaning=function(_,_,ges)
            if state.closed or state.popup~=dialog then return false end
            -- The saved meaning may be retained beneath its options/editor.
            -- A swipe on that child must never browse the underlying card.
            if state.dialog or wordStatsBlocksInput() or not require("flipside_popup_dismiss").isTop(UIManager,dialog) then return true end
            local direction=ges and ges.direction
            local step=direction=='west' and 1 or direction=='east' and -1
            local expanded=state.ai_tab=='details'
            if step then
                local pos=ges.start_pos or ges.pos
                local rect=state.shield and state.shield.box
                if onStepCard and pos and rect and pos.x and pos.y
                        and (pos.x<rect.x or pos.x>=rect.x+rect.w
                        or pos.y<rect.y or pos.y>=rect.y+rect.h) then
                    onStepCard(step,finish)
                else
                    local gray=body.ai_meaning_frame and body.ai_meaning_frame.dimen
                    local meaning_only=state.ai_tab=='details' and pos and gray
                        and pos.x and pos.y and pos.x>=gray.x and pos.x<gray.x+gray.w
                        and pos.y>=gray.y and pos.y<gray.y+gray.h
                    if state.ai_independent and expanded and pos and pos.x and pos.y and gray then
                        -- Header swipes do not alter either carousel. Only
                        -- a start below the gray frame belongs to details.
                        if not meaning_only and pos.y<gray.y+gray.h then return true end
                    end
                    navigate(step,meaning_only)
                end
            end
            return true
        end
        -- This popup must never request a flashing update, not even on
        -- Done/outside-tap. Navigation and close use the same regional UI mode.
        -- Scope the override to this FlipSide dialog instance only.
        dialog.onCloseWidget=function(self)
            UIManager:setDirty(nil,function() return 'ui',self.movable.dimen end)
        end
        require("flipside_popup_dismiss").mark(dialog,finish)
        local nativeClose=dialog.onClose
        dialog.onClose=function(self,...)
            if wordStatsBlocksInput() then return true end
            if nativeClose then return nativeClose(self,...) end
        end
        local nativeTap=dialog.onTapClose
        dialog.onTapClose=function(self,arg,ges,...)
            if wordStatsBlocksInput() then return true end
            if require("flipside_popup_dismiss").outside(ges and ges.pos,self.movable and self.movable.dimen) then
                if state.popup==self then return require("flipside_popup_dismiss").dismiss(UIManager,self,finish) end
                return true
            end
            -- Native child widgets (gear and disclosure arrow) get first
            -- refusal. Any remaining tap within this painted AI card toggles
            -- the same face, including body text, detail rows and padding.
            local pos=ges and ges.pos
            local rect=self.movable and self.movable.dimen
            if toggleCardDetails and pos and rect and pos.x and pos.y
                    and rect.x and rect.y and rect.w and rect.h
                    and pos.x>=rect.x and pos.x<rect.x+rect.w
                    and pos.y>=rect.y and pos.y<rect.y+rect.h then
                toggleCardDetails()
                return true
            end
            if nativeTap then return nativeTap(self,arg,ges,...) end
            return true
        end
        state.popup=dialog
        dialog._fs_review_primary_meaning=prompt_overlay~=nil
        local anchor=state.fixed_top
        if ai_data then anchor=nil end -- recenter both disclosure states
        -- Reuse the actual selected meaning frame interior for word statistics.
        -- No frame means the statistics center on the physical screen.
        dialog._fs_word_statistics_frame=framed_safe
        local actual_top=pinDialog(dialog,anchor,framed_safe or ai_safe)
        -- Traditional meanings retain the first placement. AI disclosure
        -- always re-centers from its newly measured size.
        if not ai_data and state.fixed_top==nil then state.fixed_top=actual_top end
        shieldFor(dialog)
        if dictionary_text then
            if dictionary_text.dialog==nil then dictionary_text.dialog=dialog end
            if dictionary_text.text_widget and dictionary_text.text_widget.dialog==nil then
                dictionary_text.text_widget.dialog=dialog
            end
        end
        if body.dialog==nil then body.dialog=dialog end
        if body.text_widget and body.text_widget.dialog==nil then
            body.text_widget.dialog=dialog
        end
        UIManager:show(dialog)
        return true
    end
    if initialId then focusId(initialId) end
    if startInOptions then
        UIManager:nextTick(options)
        return true
    end
    return render()
end
return M
