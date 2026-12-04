-- FlipSide AI Define only: native widgets, no global UI or dictionary changes.
local M={}
local Sections=require('flipside_ai_sections')
local BatchTypography=require('flipside_ai_batch_typography')
local Device=require('device')
local Screen=Device.screen
local Gesture=require('ui/gesturerange')
local Smooth=require('flipside_ai_smooth_frame')
local TapBounds=require('lib.ui.flipside_tap_bounds')
local logOK,logger=pcall(require,'logger')
local function trace(...)
    if logOK and logger and logger.info then logger.info('FlipSide AI Define:',...) end
end
local UI=require('ui/uimanager')
local Input=require('ui/widget/container/inputcontainer')
local Button=require('ui/widget/button')
local Text=require('ui/widget/textboxwidget')
local TextWidget=require('ui/widget/textwidget')
local Scroll=require('ui/widget/scrolltextwidget')
local V=require('ui/widget/verticalgroup')
local H=require('ui/widget/horizontalgroup')
local VS=require('ui/widget/verticalspan')
local HS=require('ui/widget/horizontalspan')
local Frame=require('ui/widget/container/framecontainer')
local Center=require('ui/widget/container/centercontainer')
local Line=require('ui/widget/linewidget')
local Icon=require('ui/widget/iconwidget')
local Font=require('ui/font')
local Geom=require('ui/geometry')
local Size=require('ui/size')
local BB=require('ffi/blitbuffer')
local root=require("lib.core.flipside_loader").root()
-- Read on construction; generation views share the local card preference.
local function whiteCards()
    local ok,store=pcall(require,'flipside_saved_meanings')
    if not ok or type(store.getCardBackground)~='function' then return false end
    local read,value=pcall(store.getCardBackground)
    return read and value=='white'
end
local function menuSize() return BatchTypography.SIZE or 17 end
local function px(n) return math.max(1,Screen:scaleBySize(n)) end
local function space(n) return VS:new{width=n} end
local function hspace(n) return HS:new{width=n} end
local function popupFont()
    -- Saved and generated meanings share the current UI family; only the
    -- definition size remains independently configurable.
    local key=BatchTypography.name()
    local ok,store=pcall(require,'flipside_saved_meanings')
    if ok then
        local read,size=pcall(store.getPopupFontSize)
        if read then return key,math.max(14,math.min(32,tonumber(size) or 21)) end
    end
    return key,21
end
local function getFace(key,n)
    local ok,f=pcall(Font.getFace,Font,key or 'cfont',n)
    if ok and f then return f end
    trace('font fallback at size',n)
    return Font:getFace('cfont',n)
end
local function text(s,w,n,bold,align,key,bg)
    return Text:new{text=s,width=w,face=getFace(key,n),bgcolor=bg or BB.COLOR_WHITE,
        bold=bold==true,alignment=align or 'center',justified=false,line_height=0.12}
end
-- ScrollTextWidget may leave its already-rendered TextBoxWidget white even
-- when the outer widget receives bgcolor. Fix only these framed AI previews.
local function previewScroll(options, framed)
    local scroll=Scroll:new(options)
    local inner=scroll.text_widget
    local bg=options.bgcolor
    if framed and bg and inner and inner.bgcolor~=bg then
        inner.bgcolor=bg
        -- Same native redraw path used by the saved dictionary meanings view.
        -- Do not reinitialize the scroll widget or change its visible position.
        if type(inner._renderText)=='function' and type(inner.virtual_line_num)=='number'
                and type(inner.lines_per_page)=='number' then
            inner:_renderText(inner.virtual_line_num,inner.virtual_line_num+inner.lines_per_page-1)
        end
    end
    return scroll
end
local function center(widget,w,h)
    return Center:new{dimen=Geom:new{w=w,h=h or widget:getSize().h},widget}
end
-- A quantity tile is deliberately inset for its rounded selection fill.
-- Its native Button otherwise only accepts taps inside that inset rectangle.
-- Bind the *tap range*, not the paint dimensions, to the full allocated cell.
-- Include the row's inner padding at its outer edges, but never its border
-- or another cell. Bind after painting so swapped/reinitialized Buttons have
-- the current range, and so no unpainted cell can catch a touch.
local function quantityHitbox(cell,padding,first,last)
    local paint=cell.paintTo
    if not paint then return cell end
    local rect=Geom:new{x=0,y=0,w=0,h=0}
    local left,right=first and padding or 0,last and padding or 0
    cell.paintTo=function(self,bb,x,y)
        local result=paint(self,bb,x,y)
        local child=self[1]
        local taps=child and child.ges_events and child.ges_events.TapSelectButton
        if taps then
            rect.x,rect.y=x-left,y-padding
            rect.w,rect.h=self.dimen.w+left+right,self.dimen.h+2*padding
            for _,range in ipairs(taps) do
                if range.ges=='tap' then range.range=rect end
            end
        end
        return result
    end
    return cell
end
-- Lab-only alternative: one native Button and hitbox per numeric cell.
-- Allocate for the checkmark from the beginning; mutate only native state.
local function labPermanentTile(make,n,chosen,w,h,selected,white,radius)
    local tile=make(true)
    local cell=center(tile,w,h)
    cell._fs_lab_set_selected=function(active)
        tile:setText((active and '✓ ' or '')..n,tile.width)
        local bg=active and selected or white
        tile.background=active and selected or nil
        tile.radius=active and radius or 0
        if tile.frame then
            tile.frame.background=bg
            tile.frame.color=active and selected or BB.COLOR_BLACK
            tile.frame.radius=tile.radius
        end
    end
    cell._fs_lab_set_selected(chosen)
    return cell
end
-- Explicitly marked AI buttons in a completed control row; decorative icons
-- and dividers never receive independent actions. Left/right padding is owned
-- by the outermost buttons; interior separators remain noninteractive.
local function tapRow(row,pad,fill_edges)
    local buttons={}
    local function collect(node)
        if node._fs_ai_button then buttons[#buttons+1]=node;return end
        for _,child in ipairs(node) do collect(child) end
    end
    collect(row)
    return TapBounds.bind(row,buttons,pad,fill_edges)
end
local function line(w,h)
    return Line:new{dimen=Geom:new{w=w,h=h},background=BB.COLOR_DARK_GRAY}
end
local function frame(widget,border,pad,bg,radius,protect_corners)
    local f=Frame:new{widget,bordersize=border or px(1),padding=pad or px(3),margin=0,radius=radius or px(7),
        background=bg or BB.COLOR_WHITE,color=BB.COLOR_BLACK}
    -- The layout-cache failure was fixed in 5.16; use the same local
    -- antialiased painter as saved meanings on both platforms.
    Smooth.attach(f,nil,nil,nil,protect_corners)
    if widget._fs_ai_button then
        TapBounds.bind(f,{widget},-(f.bordersize or 0),true)
    end
    return f
end
local function iconPath(id) return root..'assets/icons/ai-'..id..'.svg' end
function M.icon(id,w,h) return Icon:new{file=iconPath(id),width=w,height=h or w,alpha=true} end
-- Native button handles taps and key focus. Scope the icon path override to
-- this synchronous constructor, restoring it even if construction fails.
-- On the framed Kindle setup only, use the existing button's entire inner
-- envelope for a measured single-line label. Do not change its outer size.
-- Explicitly install the actual TextWidget rather than trusting the native
-- Button's nominal font option or its automatic truncation adjustment.
local function framedSetupLabel(b,label,key,target,w,h)
    local container,old=b.label_container,b.label_widget
    if not container or not container.dimen or not old or container[1]~=old then return end
    local d=container.dimen
    local width,height=math.min(w,d.w),math.min(h,d.h)
    local chosen
    for n=target,10,-1 do
        local probe=TextWidget:new{text=label,face=getFace(key,n),bold=false,
            fgcolor=b.enabled==false and BB.COLOR_DARK_GRAY or BB.COLOR_BLACK}
        local z=probe:getSize()
        local fits=z.w<=width and z.h<=height
        if probe.free then probe:free() end
        if fits then chosen=n;break end
    end
    -- Create the final native label only at a measured fitting size. This
    -- label is owned by the original button/container, including free(),
    -- enable/disable, focus, tap and local repaint handling.
    if not chosen then return end
    local fresh=TextWidget:new{text=label,face=getFace(key,chosen),bold=false,
        fgcolor=b.enabled==false and BB.COLOR_DARK_GRAY or BB.COLOR_BLACK,max_width=width}
    if old.free then old:free(true) end
    container[1]=fresh;b.label_widget=fresh;b.text_font_size=chosen
    b.did_truncation_tweaks=false
end
local function button(s,w,h,n,cb,enabled,align,ico,iw,ih,hold,key,style,framedFont)
    -- Native Button resolves its own font; validate this exact size first.
    if key and key~='cfont' then
        local ok,face=pcall(Font.getFace,Font,key,n)
        if not ok or not face then trace('button font fallback at size',n); key='cfont' end
    end
    if not ico and n>17 and type(s)=='string' then
        -- Large interface preferences may not fit fixed-width controls.
        while n>10 do
            local probe=TextWidget:new{text=s,face=getFace(key,n),bold=false,padding=0}
            local z=probe:getSize();if probe.free then probe:free() end
            if z.w<=math.max(1,w-2*px(2)) and z.h<=math.max(1,h-2*px(2)) then break end
            n=n-1
        end
    end
    local options={text=s,width=w,height=math.max(1,h-2*px(2)),bordersize=0,radius=0,padding_h=px(2),padding_v=px(2),
        text_font_face=key or 'cfont',text_font_size=n,text_font_bold=false,align=align or 'center',
        callback=cb,hold_callback=hold,enabled=enabled~=false,_fs_ai_button=true,_vocab_no_feedback=true}
    if style then
        options.background=style.background;options.radius=style.radius or 0
        -- Menu controls always use regular weight.
    end
    if not ico then
        if framedFont and s~='' then
            -- Transfer unused native padding into label space, keeping the
            -- same total button height and width. No row/moldura changes.
            options.padding_h=1;options.padding_v=1
            options.height=math.max(1,h-2)
            options.avoid_text_truncation=false
            local b=Button:new(options)
            framedSetupLabel(b,s,key,framedFont,w-2,options.height)
            return b
        end
        return Button:new(options)
    end
    local old=Icon.init; local id='flipside-ai-'..ico
    options.text=nil; options.icon=id; options.alpha=true; options.icon_width=iw or px(20); options.icon_height=ih or options.icon_width
    Icon.init=function(self,...) if self.icon==id then self.file=iconPath(ico) end; return old(self,...) end
    local ok,result=pcall(Button.new,Button,options); Icon.init=old
    if ok then return result end
    options.icon=nil; options.alpha=nil; options.icon_width=nil; options.icon_height=nil; options.text=s
    return Button:new(options)
end
local function dims()
    local sw,sh=Screen:getWidth(),Screen:getHeight()
    local outer=math.floor(math.min(sw*.94,px(650)))
    local inset=2*(Size.border.window+Size.padding.button+Size.padding.default+Size.margin.default)
    local w=math.max(80,outer-inset-px(8))
    return outer,w,sh
end
local function dialog(outer,content,dismiss,back,review_center,safe)
    local panel=frame(content,px(2),px(6),BB.COLOR_WHITE,px(10),safe~=nil)
    local sz=panel:getSize()
    local sw,sh=Screen:getWidth(),Screen:getHeight()
    local top=math.floor((sh-sz.h)/2)
    local root
    local left=math.floor((sw-sz.w)/2)
    if safe then
        if sz.w>safe.w or sz.h>safe.h then
            if panel.free then panel:free() end
            return nil
        end
        top=math.floor(safe.y+(safe.h-sz.h)/2)
        left=math.floor(safe.x+(safe.w-sz.w)/2)
        local row=H:new{align='center',hspace(left),panel,hspace(sw-left-sz.w)}
        root=V:new{align='center',space(top),row,space(sh-top-sz.h)}
    elseif review_center then
        local target,fits=require('flipside_review_popup_position').reviewTop(sh,sz.h)
        if fits then
            top=target
            -- Reuse the panel in a measured vertical layout, so hitboxes,
            -- repaint and tap-outside all use the actual painted rectangle.
            root=V:new{align='center',space(top),center(panel,sw,sz.h),space(sh-top-sz.h)}
        end
    end
    root=root or Center:new{dimen=Geom:new{w=sw,h=sh},panel}
    local rect=Geom:new{x=left,y=top,w=sz.w,h=sz.h}
    -- Full-screen hit-testing/layout does not mean an opaque full-screen widget.
    -- A modal accepts single taps, not double taps. Explicitly declare this
    -- preference: native UIManager.close restores the uppermost non-nil flag
    -- when a child closes, otherwise it can inherit false from the card below.
    -- Closing this modal still restores the card's double-tap gesture.
    local d=Input:new{modal=true,covers_fullscreen=false,disable_double_tap=true,_vocab_no_flash_surface=true,root}
    d.onShow=function(self) UI:setDirty(self,function() return 'ui',panel.dimen or rect end) end
    d.onCloseWidget=function(self)
        -- Repaint the actual panel footprint, including the exposed card.
        UI:setDirty('all',function() return 'ui',panel.dimen or rect end)
    end
    if dismiss then
        -- Use the actual painted rectangle, not the full-screen CenterContainer.
        d.ges_events=d.ges_events or {}
        d.ges_events.TapOutsideAIDefine={Gesture:new{ges='tap',range=Geom:new{x=0,y=0,w=Screen:getWidth(),h=Screen:getHeight()}}}
        d.onTapOutsideAIDefine=function(self,_,ges)
            local p=ges and ges.pos
            if not p then return false end
            local r=panel.dimen or rect
            if p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h then
                trace('outside tap dismissal'); return require('flipside_popup_dismiss').dismiss(UI,self,dismiss)
            end
            return false
        end
        if Device.hasKeys and Device:hasKeys() then
            d.key_events=d.key_events or {}
            d.key_events.CloseAIDefine={{Device.input.group.Back}}
            d.onCloseAIDefine=function(self) if not self._fs_outside_closing then (back or dismiss)() end; return true end
        end
    end
    -- Own parent reference for native button highlighting, never the review card.
    local function parent(node)
        if node._fs_ai_button then node.show_parent=d; return end
        for _,v in ipairs(node) do parent(v) end
    end
    parent(content)
    require("flipside_popup_dismiss").mark(d,dismiss)
    d._fs_ai_panel=panel
    return d
end
-- A local, fixed-size spinner: only the icon's rectangle is refreshed.
-- All eight images share geometry; no font glyph, relayout, or full refresh.
local function generationSpinner(size)
    local frames={}
    for i=1,8 do frames[i]=M.icon('spinner-'..i,size) end
    local widget=Center:new{dimen=Geom:new{w=size,h=size},frames[1]}
    local phase=1
    widget.paintTo=function(self,bb,x,y)
        self.dimen.x=x; self.dimen.y=y; self._fs_painted=true
        bb:paintRect(x,y,size,size,BB.COLOR_WHITE)
        frames[phase]:paintTo(bb,x,y)
    end
    widget.advance=function() phase=phase%#frames+1 end
    local free=widget.free
    widget.free=function(self)
        for i=2,#frames do if frames[i].free then frames[i]:free() end end
        if free then free(self) end
    end
    return widget
end
local function animateSpinner(d,spinner)
    local show,close=d.onShow,d.onCloseWidget
    local pending,active
    local eink=(Device.hasEinkScreen and Device:hasEinkScreen())
        or (Device.isKindle and Device:isKindle())
    local interval=eink and 0.45 or 0.12
    local function cancel()
        local task=pending; pending=nil
        if task then
            task.run=nil
            if UI.unschedule then pcall(UI.unschedule,UI,task.callback) end
        end
    end
    local function stop()
        active=false
        cancel()
    end
    local function arm()
        local task={}
        task.callback=function()
            local run=task.run; task.run=nil
            if run then run() end
        end
        task.run=function()
            if pending~=task or not active then return end
            pending=nil
            local ok,err=pcall(function()
                if not UI:isWidgetShown(d) then stop(); return end
                spinner.advance()
                local r=spinner.dimen
                if spinner._fs_painted and r and r.x and r.y then
                    UI:setDirty(d,function() return 'ui',r end)
                end
                if active then arm() end
            end)
            if not ok then stop(); pcall(trace,'spinner callback failed') end
        end
        pending=task
        local ok,result=pcall(UI.scheduleIn,UI,interval,task.callback)
        if not ok or result==false then
            stop(); pcall(trace,'spinner scheduling failed')
        end
    end
    d.onShow=function(self,...)
        if show then show(self,...) end
        if not active and UI.scheduleIn and UI.unschedule and UI.isWidgetShown then
            active=true; arm()
        end
    end
    d.onCloseWidget=function(self,...)
        stop()
        if close then close(self,...) end
    end
end
-- Review-card individual AI editor: three content-sized stages.  The old
-- reader/definition-only layout and Advanced options factory stay independent.
local function individual(o)
    local outer,w,sh=dims()
    local safe=o.frameSafe
    if safe then
        outer=math.min(outer,safe.w)
        if not safe.plain then outer=safe.w end
        w=math.min(w,outer-2*(px(2)+px(6)))
        if not safe.plain then w=outer-2*(px(2)+px(6)) end
        sh=safe.h
    end
    local white=BB.COLOR_WHITE
    local useWhite=whiteCards()
    local pale=useWhite and white or (BB.COLOR_GRAY_E or BB.COLOR_LIGHT_GRAY or white)
    local track=BB.COLOR_LIGHT_GRAY or pale
    local selected=useWhite and white or track
    local dark=BB.COLOR_DARK_GRAY
    local border,pad=px(1),px(3)
    local inset=2*(border+pad)
    local bw=w-inset
    local key=BatchTypography.name()
    local contentKey,preferred=popupFont()
    local compact=sh<px(400)
    local gap=px(compact and 3 or 5)
    local bh=px(compact and 26 or 34)
    local size=math.max(10,menuSize()-(compact and 3 or 0))
    -- The review-card setup has its own fixed-height controls. On Kindle,
    -- enlarge the control font and its vertical budget together; enlarging
    -- only the font lets the native button fitting shrink it back down.
    -- Keep the configured menu size as the base and leave Android, progress,
    -- result previews and all other popup factories unchanged.
    local kindleSetup=not o.pending and (not o.hasDraft or o.setup)
        and Device.isKindle and Device:isKindle()
    if kindleSetup then
        local step=math.max(0,math.min(3,o._kindle_setup_fit or 0))
        local factor=1+0.30*(3-step)/3
        size=math.floor(size*factor+0.5)
        bh=math.floor(bh*factor+0.5)
    end
    -- Kindle's physical font metrics (DPI) need not follow scaleBySize.
    -- In a template, measure the actual glyphs before choosing the row
    -- budget; the shared button fitter otherwise shrinks all controls to
    -- the small fixed row even when the frame has ample vertical space.
    local framedKindleSetup=safe and not safe.plain and kindleSetup
    local function setupMeasure(label)
        local probe=TextWidget:new{text=label,face=getFace(key,size),bold=false,padding=0}
        local z=probe:getSize()
        local width,height=z.w,z.h
        if probe.free then probe:free() end
        return width,height
    end
    if framedKindleSetup then
        local tallest=0
        local labels={'Meanings per card','✓ 5','Generate again','+  Add meaning (definition only)'}
        for _,item in ipairs(o.quick or {}) do labels[#labels+1]=item.text end
        for _,label in ipairs(labels) do
            local _,height=setupMeasure(label)
            tallest=math.max(tallest,height)
        end
        -- b() receives bh-inset; button() reserves two native vertical
        -- paddings before fitting the label. Include both in the budget.
        bh=math.max(bh,tallest+inset+2*px(2)+px(2))
    end
    local framedResult=safe and not safe.plain and o.hasDraft and not o.setup and not o.pending
    if framedResult and o._frame_result_compact then
        size=math.max(10,size-o._frame_result_compact)
        bh=math.max(px(18),bh-px(2*o._frame_result_compact))
        gap=math.max(1,gap-px(o._frame_result_compact))
    end
    -- Individual result actions and framed progress need their own measured
    -- typography: the fixed menu row otherwise shrinks native button labels.
    local progressStage=safe and not safe.plain and o.pending
    local retry=progressStage and (o._frame_progress_compact or 0) or (o._frame_result_compact or 0)
    local actionSize=math.max(size,math.floor(menuSize()*1.18+0.5)-2*retry)
    local progressSize=progressStage and actionSize or size
    local progressActionSize=math.max(size,math.max(20,menuSize())-2*(o._frame_progress_compact or 0))
    local function t(s,width,align,bg,n,bold)
        return text(s,width,n or size,bold,align or 'center',key,bg)
    end
    local function b(s,width,height,cb,enabled,ico,bg,hold)
        local iw=math.max(1,math.min(px(19),width-px(4),height-px(4)))
        return button(s,width,height,size,cb,enabled,nil,ico,iw,iw,hold,key,
            bg and {background=bg,radius=px(4)},
            framedKindleSetup and math.floor(size*1.20+0.5) or nil)
    end
    local function box(widget,bg) return frame(widget,border,pad,bg or white,px(7)) end
    local function action(s,width,cb,enabled,bg,hold)
        return box(b(s,width-inset,bh-inset,cb,enabled,nil,bg,hold),bg)
    end
    -- Measure the glyphs at the desired size and enlarge the row itself,
    -- rather than forcing larger text into the old short native button.
    local function largeAction(label,width,cb,enabled,target)
        local innerW=width-inset
        local n=target or actionSize
        local height
        while n>=10 do
            local probe=TextWidget:new{text=label,face=getFace(key,n),bold=false,padding=0}
            local z=probe:getSize()
            height=z.h
            local fits=z.w<=math.max(1,innerW-2*px(3))
            if probe.free then probe:free() end
            if fits or n==10 then break end
            n=n-1
        end
        local rowH=math.max(bh-inset,height+2*px(2)+px(4))
        local widget=button(label,innerW,rowH,n,cb,enabled,nil,nil,nil,nil,nil,key,
            {background=white,radius=px(4)},n)
        return box(widget,white),widget
    end
    local content=V:new{align='center'}
    local quantityCells,quantityClipped
    local function add(node) if #content>0 then content[#content+1]=space(gap) end;content[#content+1]=node end
    local toolW=math.min(px(36),math.floor(w*.14))
    local function tool()
        return box(b('Tools',toolW-inset,bh-inset,o.tools,true,'wrench'))
    end
    local saveButton,body
    if o.pending then
        local p=o.progress or {ready=0,target=1}
        local headingW=bw
        local pctW=math.min(px(48),math.floor(headingW*.22))
        if progressStage then
            local probe=TextWidget:new{text='100%',face=getFace(key,progressSize),padding=0}
            pctW=math.min(math.floor(headingW*.30),math.max(pctW,probe:getSize().w+px(4)))
            if probe.free then probe:free() end
        end
        local iconW=math.min(px(25),math.floor(headingW*.13))
        local fraction=math.max(0,math.min(1,p.ready/math.max(1,p.target)))
        local title=p.paused and 'Paused' or (p.retrying and 'Retrying meanings…' or 'Generating meanings…')
        local head=H:new{align='center',center(M.icon('batch-refresh',math.max(1,iconW-px(3))),iconW,bh),
            t(title,headingW-iconW-pctW,'left',pale,progressSize),t(math.floor(fraction*100)..'%',pctW,'right',pale,progressSize)}
        local barH=px(9)
        local bar=Line:new{dimen=Geom:new{w=bw,h=barH},background=track}
        bar._fs_individual_fill=math.floor(bw*fraction)
        bar.paintTo=function(self,bb,x,y)
            self.dimen.x=x; self.dimen.y=y
            local radius=math.floor(barH/2)
            Smooth.paint(bb,x,y,bw,barH,0,radius,track,track)
            if self._fs_individual_fill>0 then Smooth.paint(bb,x,y,self._fs_individual_fill,barH,0,radius,dark,dark) end
        end
        add(box(V:new{align='center',head,space(gap),bar,space(gap),
            t(p.ready..' / '..p.target..' meanings',bw,'left',pale,progressSize),
            t('Current: '..o.word..' ('..math.min(p.ready+1,p.target)..'/'..p.target..')',bw,'center',pale,progressSize),
            t('Saved: 0  |  Failed: 0',bw,'center',pale,progressSize)},pale))
        local left=math.floor((w-gap)/2)
        -- All individual progress views use measured labels, including Default.
        -- Keep progress-body typography separate from these three actions.
        local pause=largeAction(p.paused and 'Resume' or 'Pause',left,o.pause,true,progressActionSize)
        local stop=largeAction('Stop',w-left-gap,o.stop or o.cancel,true,progressActionSize)
        add(H:new{align='center',pause,hspace(gap),stop})
    elseif o.hasDraft and not o.setup then
        local arrow=math.min(px(34),math.floor(w*.13))
        -- Result header consists exclusively of the two borderless arrows.
        add(H:new{align='center',b('‹',arrow,bh,o.prev,o.canPrev,'left'),
            hspace(w-2*arrow),b('›',arrow,bh,o.next,o.canNext,'right')})
        -- Meaning-only preview. The saved response still contains every
        -- example and optional field; the badge reports the visible meaning index.
        local bodyText,notice=Sections.preview(o.structured,o.body)
        bodyText=o.previewDefinition or bodyText
        local badgeSize=math.min(px(34),math.floor(bw*.17))
        local badgeEdge=px(1)
        local count=math.max(1,tonumber(o.meaningCount) or 1)
        local position=math.max(1,math.min(count,tonumber(o.meaningPosition) or 1))
        local badgeText=TextWidget:new{text=tostring(position),face=getFace(contentKey,math.max(10,math.min(20,preferred))),
            bold=false,fgcolor=white,bgcolor=BB.COLOR_BLACK,padding=0}
        local labelSize=badgeText:getSize()
        badgeSize=math.max(badgeSize,labelSize.w+2*px(3)+2*badgeEdge,labelSize.h+2*badgeEdge)
        local badge=frame(center(badgeText,badgeSize-2*badgeEdge,badgeSize-2*badgeEdge),badgeEdge,0,BB.COLOR_BLACK,px(5))
        local bodyW=math.max(1,bw-badgeSize-gap)
        body=text(bodyText,bodyW,preferred,false,'left',contentKey,pale)
        local dots
        if count>1 then
            local limit=math.min(9,count)
            while limit>0 do
                local start=math.max(1,math.min(position-math.floor(limit/2),count-limit+1))
                local marks={}
                for i=start,start+limit-1 do marks[#marks+1]=i==position and '●' or '○' end
                dots=TextWidget:new{text=table.concat(marks,'  '),face=getFace(contentKey,12),bold=false,bgcolor=pale,padding=0}
                if dots:getSize().w<=bw then break end
                if dots.free then dots:free() end
                dots=nil;limit=limit-1
            end
        end
        local dotsH=dots and (dots:getSize().h+gap) or 0
        -- Construct and measure the actual controls and warnings before the
        -- meaning. A long CEFR advisory must never push Save off the frame.
        local notices={}
        if o.resultShortfall then notices[#notices+1]=t(o.resultShortfall,w,'center',white) end
        if notice and not notice:match('^Draft: Length target .-: best available draft%.$') then
            notices[#notices+1]=t(notice,w,'left',white)
        end
        local left=math.floor((w-gap)/2)
        local generate=largeAction('Generate again',left,o.openSetup or o.generate,true)
        local save
        save,saveButton=largeAction(o.saved and 'Saved' or 'Save meanings',w-left-gap,o.save,not o.saved and not o.saveDisabled)
        local footer=H:new{align='center',generate,hspace(gap),save}
        local maxH=math.max(px(30),math.min(math.floor(sh*.48),sh-bh-footer:getSize().h-4*gap-2*inset-px(22)-dotsH))
        if framedResult then
            -- Use the exact inner envelope, including all frames, dots and
            -- inter-row spacing. Do not introduce any scroll widget here.
            local reserved=2*(px(2)+px(6))+inset+dotsH+footer:getSize().h+gap*(2+#notices)
            for _,node in ipairs(content) do reserved=reserved+node:getSize().h end
            for _,node in ipairs(notices) do reserved=reserved+node:getSize().h end
            maxH=sh-reserved
            if maxH<badge:getSize().h then
                if body.free then body:free() end
                if badge.free then badge:free() end
                if dots and dots.free then dots:free() end
                if footer.free then footer:free() end
                for _,node in ipairs(notices) do if node.free then node:free() end end
                if content.free then content:free() end
                local retry=o._frame_result_compact or 0
                if retry>=4 then return nil end
                local options={};for k,v in pairs(o) do options[k]=v end
                options._frame_result_compact=retry+1
                return individual(options)
            end
            local n=preferred
            while (body:getSize().h>maxH or body:getSize().w>bodyW) and n>8 do
                if body.free then body:free() end
                n=n-1
                body=text(bodyText,bodyW,n,false,'left',contentKey,pale)
            end
            if body:getSize().h>maxH or body:getSize().w>bodyW then
                -- Exceptional oversized definitions: bound the preview, not
                -- the stored definition. No hidden scroll area or cut controls.
                if body.free then body:free() end
                body=Text:new{text=bodyText,width=bodyW,height=maxH,height_overflow_show_ellipsis=true,
                    face=getFace(contentKey,n),bgcolor=pale,alignment='left',justified=false,line_height=0.12}
            end
        elseif body:getSize().h>maxH then
            if body.free then body:free() end
            body=previewScroll({text=bodyText,width=bodyW,height=maxH,face=getFace(contentKey,preferred),bold=false,bgcolor=pale,alignment='left',justified=false},false)
        end
        local inside=V:new{align='center',H:new{align='top',badge,hspace(gap),body}}
        if dots then inside[#inside+1]=space(gap);inside[#inside+1]=center(dots,bw) end
        add(box(inside,pale))
        for _,node in ipairs(notices) do add(node) end
        add(footer)
    else
        local quickW=w-toolW-gap
        local row=H:new{align='center'}
        local icons={'batch-globe','synonyms','batch-tag','batch-noexamples'}
        local remain=quickW-2*(border+pad)-3*border
        local widths={math.floor(remain*.23),math.floor(remain*.20),math.floor(remain*.32)}
        widths[4]=remain-widths[1]-widths[2]-widths[3]
        if framedKindleSetup then
            -- Give long localized labels the width they actually need, not
            -- the same fixed percentages as short EN / B2 labels. Reserve
            -- the icon width and the native horizontal padding in each cell.
            local needed,total={},0
            for i,item in ipairs(o.quick) do
                local labelWidth=setupMeasure(item.text)
                needed[i]=labelWidth+px(19)+2*px(2)+px(2)
                total=total+needed[i]
            end
            if #needed==4 and total<=remain then
                local surplus=remain-total
                local used=0
                for i=1,3 do
                    widths[i]=needed[i]+math.floor(surplus*widths[i]/remain)
                    used=used+widths[i]
                end
                widths[4]=remain-used
            end
        end
        for i,item in ipairs(o.quick) do
            if i>1 then row[#row+1]=line(border,math.floor(bh*.6)) end
            local cell=widths[i]
            local iw=math.min(px(19),math.floor(cell*.27))
            -- Keep narrow language and CEFR labels readable on small screens.
            if cell>=px(48) then
                row[#row+1]=H:new{align='center',b('',iw,bh-inset,item.callback,true,icons[i]),b(item.text,cell-iw,bh-inset,item.callback,true,nil,nil,item.hold_callback)}
            else row[#row+1]=b(item.text,cell,bh-inset,item.callback,true,nil,nil,item.hold_callback) end
        end
        add(H:new{align='center',box(tapRow(row,pad,true)),hspace(gap),tool()})
        add(t('Meanings per card',w,'left'))
        local qty=H:new{align='center'}
        local unit=math.floor((bw-4*border)/5)
        quantityCells={}
        for i=1,5 do
            local n=i
            if i>1 then qty[#qty+1]=line(border,math.floor(bh*.65)) end
            local width=i==5 and bw-4*(unit+border) or unit
            local inner=math.min(px(2),math.floor(width/8))
            -- Keep the lateral inset, but use the full allocated cell height
            -- for the selection fill so the checkmark stays inside it. The
            -- row frame already provides vertical padding above and below.
            local function variant(chosen)
                return b((chosen and '✓ ' or '')..n,width-2*inner,bh-inset,
                    function() o.chooseQuantity(n) end,not o.quantityLocked or chosen,nil,chosen and selected or nil)
            end
            local chosen=o.quantity==n
            local cell
            if o._fs_lab_quantity_mode=='permanent' and not o.quantityLocked then
                cell=labPermanentTile(variant,n,chosen,width,bh-inset,selected,white,px(4))
                quantityCells[n]=cell
            else
                local tile=variant(chosen)
                cell=center(tile,width,bh-inset)
                if not o.quantityLocked then
                    -- Prebuild both native visual states ONCE. The fixed-size cell
                    -- stays in its original group; no relayout, allocations or frees
                    -- on a selection change. Only the active button receives events.
                    local other=variant(not chosen)
                    cell._fs_qty_normal=chosen and other or tile
                    cell._fs_qty_selected=chosen and tile or other
                    local nativePaint,nativeFree=cell.paintTo,cell.free
                    cell.paintTo=function(self,bb,x,y)
                        local r=self._fs_qty_rect
                        if not r then r=Geom:new{w=width,h=bh-inset};self._fs_qty_rect=r end
                        r.x,r.y=x,y
                        -- Clear only this white cell, including rounded corners of
                        -- a formerly selected tile. No screen-wide white overlay.
                        bb:paintRect(x,y,width,bh-inset,white)
                        return nativePaint(self,bb,x,y)
                    end
                    cell.free=function(self,full)
                        local inactive=self[1]==self._fs_qty_normal and self._fs_qty_selected or self._fs_qty_normal
                        if inactive and inactive.free then inactive:free(full) end
                        if nativeFree then return nativeFree(self,full) end
                    end
                    quantityCells[n]=cell
                end
            end
            qty[#qty+1]=quantityHitbox(cell,pad,i==1,i==5)
        end
        add(box(qty))
        add(action(o.status=='failed' and 'Generate again' or 'Generate',w,o.generate,true,pale))
        if o.addMeaning then add(action('+  Add meaning (definition only)',w,o.addMeaning,true)) end
    end
    -- Frame-safe review cards may offer a particularly short region.  Limit
    -- only overflow, never allocate a common blank height to the three stages.
    if framedResult then
        local measured=content:getSize()
        if measured.h+2*(px(2)+px(6))>sh or measured.w>w then
            if content.free then content:free() end
            local retry=o._frame_result_compact or 0
            if retry>=4 then return nil end
            local options={};for k,v in pairs(o) do options[k]=v end
            options._frame_result_compact=retry+1
            return individual(options)
        end
    elseif content:getSize().h+2*(px(2)+px(6))>sh then
        if o.pending and (o._frame_progress_compact or 0)<8 and
                (progressSize>size or progressActionSize>size) then
            if content.free then content:free() end
            local options={};for k,v in pairs(o) do options[k]=v end
            options._frame_progress_compact=(o._frame_progress_compact or 0)+1
            return individual(options)
        end
        if kindleSetup and (o._kindle_setup_fit or 0)<3 then
            if content.free then content:free() end
            local options={};for k,v in pairs(o) do options[k]=v end
            options._kindle_setup_fit=(o._kindle_setup_fit or 0)+1
            return individual(options)
        end
        quantityClipped=true
        local Scroller=require('ui/widget/container/scrollablecontainer')
        content=Scroller:new{dimen=Geom:new{w=w,h=math.max(1,sh-2*(px(2)+px(6)))},content}
    end
    local d=dialog(outer,content,o.dismiss or o.close,o.close,false,safe)
    if not d then return nil end
    -- Use KOReader's native immediate subwidget repaint + refresh-only
    -- request. setDirty(d, ...) alone would paint the complete modal.
    if quantityCells and not o.quantityLocked then
        for _,cell in ipairs(quantityCells) do
            if cell._fs_lab_set_selected then
                cell[1].show_parent=d
            else
                cell._fs_qty_normal.show_parent=d
                cell._fs_qty_selected.show_parent=d
            end
        end
        local function inside(r,p)
            return r and p and type(r.x)=='number' and type(r.y)=='number'
                and type(r.w)=='number' and type(r.h)=='number' and r.w>0 and r.h>0
                and type(p.x)=='number' and type(p.y)=='number' and type(p.w)=='number' and type(p.h)=='number'
                and r.x>=math.max(0,p.x) and r.y>=math.max(0,p.y)
                and r.x+r.w<=math.min(Screen:getWidth(),p.x+p.w)
                and r.y+r.h<=math.min(Screen:getHeight(),p.y+p.h)
        end
        d._fs_ai_update_quantity=function(n)
            if type(n)~='number' or n%1~=0 or n<1 or n>5 then return false end
            local prev=o.quantity
            if prev==n then return true end
            local a,z=quantityCells[prev],quantityCells[n]
            if not a or not z or (UI.isWidgetShown and not UI:isWidgetShown(d)) then return false end
            if o._fs_lab_quantity_mode=='permanent' then
                a._fs_lab_set_selected(false);z._fs_lab_set_selected(true)
            else
                a[1],z[1]=a._fs_qty_normal,z._fs_qty_selected
            end
            o.quantity=n
            -- Avoid touching framebuffer coordinates while covered, clipped,
            -- suspended, or before the first paint. Normal native paint is the
            -- fallback for geometry changes; the visual state is already set.
            local p=d._fs_ai_panel.dimen
            local ra,rz=a._fs_qty_rect,z._fs_qty_rect
            if not o._fs_lab_quantity_mode and not quantityClipped and not Device.screen_saver_mode and UI.widgetRepaint and UI.setDirty
                and UI.getTopmostVisibleWidget and UI:getTopmostVisibleWidget()==d
                and inside(ra,p) and inside(rz,p) then
                UI:widgetRepaint(a,ra.x,ra.y)
                UI:widgetRepaint(z,rz.x,rz.y)
                -- One bounded refresh, even when the old/new tiles are far
                -- apart; the untouched cells already contain the right pixels.
                local x,y=math.min(ra.x,rz.x),math.min(ra.y,rz.y)
                UI:setDirty(nil,'ui',Geom:new{x=x,y=y,
                    w=math.max(ra.x+ra.w,rz.x+rz.w)-x,
                    h=math.max(ra.y+ra.h,rz.y+rz.h)-y})
            elseif UI.setDirty and not Device.screen_saver_mode then
                UI:setDirty(d,function() return 'ui',d._fs_ai_panel.dimen end)
            end
            return true
        end
    end
    d._fs_ai_save=saveButton
    if body then
        body.dialog=d;if body.text_widget then body.text_widget.dialog=d end
        -- Only the individual result popup owns horizontal swipes beginning
        -- inside its actual panel. Vertical scrolling and other gestures remain native.
        local panel=d._fs_ai_panel
        d.ges_events=d.ges_events or {}
        local function swipeRect()
            if panel.dimen then return panel.dimen end
            if safe then
                local z=panel:getSize()
                return Geom:new{x=math.floor(safe.x+(safe.w-z.w)/2),y=math.floor(safe.y+(safe.h-z.h)/2),w=z.w,h=z.h}
            end
        end
        d.ges_events.SwipeIndividualMeaning={Gesture:new{ges='swipe',range=function()
            return swipeRect() or Geom:new{x=0,y=0,w=Screen:getWidth(),h=Screen:getHeight()}
        end}}
        d.onSwipeIndividualMeaning=function(self,_,ges)
            if UI.isWidgetShown and not UI:isWidgetShown(self) then return false end
            local direction=ges and ges.direction
            if direction~='west' and direction~='east' then return false end
            local rect=swipeRect()
            local pos=ges.start_pos or ges.pos
            if not rect or not pos or not pos.x or not pos.y or pos.x<rect.x or pos.y<rect.y
                or pos.x>=rect.x+rect.w or pos.y>=rect.y+rect.h then return false end
            if direction=='west' then if o.canNext and o.next then o.next() end
            elseif o.canPrev and o.prev then o.prev() end
            return true
        end
    end
    return d
end
function M.main(o)
    if o.individual then return individual(o) end
    trace('building main view','smooth frames')
    local outer,w,sh=dims()
    local safe=o.frameSafe
    if safe then
        if safe.plain then
            outer=math.min(outer,safe.w)
            w=math.min(w,outer-2*(px(2)+px(6)))
        else
            outer=safe.w
            w=outer-2*(px(2)+px(6))
        end
        sh=safe.h
    end
    local compact=sh<px(400); local gap=px(compact and 3 or 6)
    local contentKey,preferred=popupFont()
    local key=BatchTypography.name()
    local function fs(n) return math.max(11,math.floor(n*preferred/21+.5)) end
    local function fittedMenuSize() return math.max(10,menuSize()-(compact and 2 or 0)) end
    local function t(s,w,n,bold,align,bg) return text(s,w,fittedMenuSize(),false,align,key,bg) end
    local function b(s,w,h,n,cb,enabled,align,ico,iw,ih,hold,style)
        return button(s,w,h,fittedMenuSize(),cb,enabled,align,ico,iw,ih,hold,key,style)
    end
    local edge=math.min(px(42),math.floor(w*.15)); local bh=px((compact and 28 or 35)+math.max(0,fs(16)-16))
    local border=px(1); local pad=px(3); local inset=2*(border+pad)
    local middle=w-2*edge
    -- Separate tools row; both navigation arrows share the title's baseline.
    local top=H:new{align='center',hspace(w-edge),o.definitionOnly and hspace(edge) or
        frame(b('Tools',edge-inset,bh-inset,16,o.tools,true,nil,'wrench',px(compact and 16 or 19)),border,pad)}
    local head=text(o.word,middle,fs(compact and 23 or 30),true,'center',contentKey)
    if head:getSize().h>px(65) then
        if head.free then head:free() end
        head=Text:new{text=o.word,width=middle,height=px(65),height_overflow_show_ellipsis=true,face=getFace(contentKey,fs(compact and 19 or 25)),bold=true,alignment='center',justified=false}
    end
    local title=H:new{align='center',b('‹',edge,bh,25,o.prev,o.canPrev,nil,'left',px(18)),head,b('›',edge,bh,25,o.next,o.canNext,nil,'right',px(18),nil,nil,key)}
    local content=V:new{align='center',top,title}
    if o.pos and o.pos~='' then content[#content+1]=text(o.pos,w,fs(compact and 14 or 18),false,'center',contentKey) end
    content[#content+1]=space(gap)
    local bodySize=fs(compact and 15 or 19)
    local useWhite=whiteCards()
    local gray=useWhite and BB.COLOR_WHITE or (BB.COLOR_GRAY_E or BB.COLOR_LIGHT_GRAY or BB.COLOR_WHITE)
    local bp=px(compact and 4 or 7); local bw=w-2*(bp+border)
    -- Preview the primary definition only. The controller retains the entire
    -- generated answer for Save, navigation, and the saved-meanings viewer.
    local preview=o.body
    local draftNotice
    if o.hasDraft then
        preview,draftNotice=Sections.preview(o.structured,o.body)
    end
    if o.resultList then
        local parts={}
        for i,item in ipairs(o.resultList) do
            parts[i]=(item.selected and '› ' or '')..i..'. '..item.text
        end
        preview=table.concat(parts,'\n\n')
    end
    local body=text(preview,bw,bodySize,false,'center',contentKey,gray)
    local noticeWidget=not o.progress and draftNotice and t(draftNotice,w,compact and 12 or 14,false) or nil
    -- VerticalGroup caches its size AND offsets on first getSize().
    -- Measure only the existing children until the entire group is assembled.
    local headerH=0
    for _,widget in ipairs(content) do headerH=headerH+widget:getSize().h end
    if noticeWidget then headerH=headerH+noticeWidget:getSize().h end
    local maxH=math.max(px(24),math.min(math.floor(sh*.44),sh-headerH-(o.addMeaning and 3 or 2)*bh-(o.quantity and (2*bh+gap) or 0)-2*inset-5*gap-2*(bp+border)-px(35)))
    if o._frame_body_limit then maxH=math.max(1,math.min(maxH,o._frame_body_limit)) end
    if o.progress then
        -- Static, truthful individual progress: only validated draft meanings count.
        -- No polling, spinner timer, queue or auto-save semantics.
        if body.free then body:free() end
        local p=o.progress
        local fraction=math.max(0,math.min(1,p.ready/math.max(1,p.target)))
        local selected=BB.COLOR_LIGHT_GRAY or gray
        local dark=BB.COLOR_DARK_GRAY
        local barH=px(compact and 7 or 10)
        local bar=Line:new{dimen=Geom:new{w=bw,h=barH},background=selected}
        bar.paintTo=function(self,bb,x,y)
            self.dimen.x=x; self.dimen.y=y
            local radius=math.floor(barH/2)
            Smooth.paint(bb,x,y,bw,barH,0,radius,selected,selected)
            local fill=math.floor(bw*fraction)
            if fill>0 then Smooth.paint(bb,x,y,fill,barH,0,radius,dark,dark) end
        end
        local edge=math.min(px(26),math.floor(bw*.12))
        local pctW=math.min(px(48),math.floor(bw*.20))
        local heading=H:new{align='center',center(M.icon('batch-refresh',math.max(1,edge-px(4))),edge,bh-inset),
            t(p.retrying and 'Retrying meanings…' or 'Generating meanings…',bw-edge-pctW,15,false,'left',gray),
            t(math.floor(fraction*100)..'%',pctW,14,false,'right',gray)}
        body=V:new{align='center',heading,space(gap),bar,space(gap),
            t('Meanings ready: '..p.ready..' / '..p.target,bw,14,false,'center',gray),
            t('Current word: '..o.word,bw,13,false,'center',gray)}
    elseif o.resultList then
        -- Show every result in the same panel, with native scrolling rather than ellipsis.
        local height=math.min(maxH,body:getSize().h)
        if body.free then body:free() end
        body=previewScroll({text=preview,width=bw,height=height,face=getFace(contentKey,bodySize),bgcolor=gray,alignment='left',justified=false},safe~=nil)
    elseif o.hasDraft then
        -- Keep the compact gray panel, even for a long definition. Reduce the
        -- preview size only when necessary; never truncate the saved answer.
        local minSize=math.min(bodySize,11)
        while body:getSize().h>maxH and bodySize>minSize do
            if body.free then body:free() end
            bodySize=bodySize-1
            body=text(preview,bw,bodySize,false,'center',contentKey,gray)
        end
        if body:getSize().h>maxH then
            if body.free then body:free() end
            body=Text:new{text=preview,width=bw,height=maxH,height_overflow_show_ellipsis=true,
                face=getFace(contentKey,bodySize),bgcolor=gray,alignment='center',justified=false,line_height=0.12}
        end
    elseif body:getSize().h>maxH then
        -- Preserve the complete initial privacy/context notice on tiny screens.
        if body.free then body:free() end
        body=previewScroll({text=preview,width=bw,height=maxH,face=getFace(contentKey,bodySize),bgcolor=gray,alignment='center',justified=false},safe~=nil)
    end
    content[#content+1]=frame(body,border,bp,gray)
    if noticeWidget and not o.progress then content[#content+1]=noticeWidget end
    content[#content+1]=space(gap); content[#content+1]=line(w,border)
    if o.definitionOnly then
        content[#content+1]=center(t('Definition only',w,compact and 13 or 16,true),w,bh)
    else
        local quick=H:new{align='center'}; local remaining=w-3*border
        local widths={math.floor(remaining*.23),math.floor(remaining*.20),math.floor(remaining*.32)}
        widths[4]=remaining-widths[1]-widths[2]-widths[3]
        for i,item in ipairs(o.quick) do
            if i>1 then quick[#quick+1]=line(border,math.floor(bh*.55)) end
            quick[#quick+1]=b(item.text,widths[i],bh,compact and 13 or 16,item.callback,true,nil,nil,nil,nil,item.hold_callback)
        end
        content[#content+1]=tapRow(quick,0,true)
    end
    if not o.definitionOnly and o.quantity then
        content[#content+1]=space(gap)
        content[#content+1]=t(o.quantitySummary or 'Meanings per card',w,15,false,'left')
        local qty=H:new{align='center'}
        local qw=w-inset;local unit=math.floor((qw-4*border)/5)
        for i=1,5 do
            local n=i
            if i>1 then qty[#qty+1]=line(border,math.floor(bh*.65)) end
            local width=i==5 and qw-4*(unit+border) or unit
            local inner=math.min(px(3),math.floor(width/8),math.floor((bh-inset)/8))
            local chosen=o.quantity==i
            qty[#qty+1]=quantityHitbox(center(b((chosen and '✓ ' or '')..i,width-2*inner,bh-inset-2*inner,16,function() o.chooseQuantity(n) end,not o.pending and (not o.quantityLocked or chosen),nil,nil,nil,nil,nil,chosen and {background=useWhite and BB.COLOR_WHITE or (BB.COLOR_LIGHT_GRAY or gray),radius=px(5)} or nil),width,bh-inset),pad,i==1,i==5)
        end
        content[#content+1]=frame(qty,border,pad)
    end
    content[#content+1]=space(gap)
    local actionW=w-inset; local left=math.floor((actionW-border)/2)
    local saveButton=b(o.saved and 'Saved' or '✓  Save',actionW-left-border,bh-inset,compact and 13 or 16,o.save,not o.pending and o.hasDraft and not o.saved and not o.saveDisabled)
    local spinner,generateButton
    if o.pending then
        local n=math.max(10,menuSize()-(compact and 2 or 0))
        local iconSize=math.min(px(19),math.floor(left*.18),bh-inset)
        local gapW=px(5)
        local available=left-iconSize-gapW
        local label='Generating…'
        local labelW
        repeat
            local probe=TextWidget:new{text=label,face=getFace(key,n),bold=false,italic=false,padding=0}
            labelW=probe:getSize().w+2*px(2)
            if probe.free then probe:free() end
            if labelW<=available or n<=9 then break end
            n=n-1
        until false
        labelW=math.max(1,math.min(available,labelW))
        local indicator
        if o.progress then indicator=M.icon('batch-refresh',iconSize) else spinner=generationSpinner(iconSize);indicator=spinner end
        local row=H:new{align='center',indicator,hspace(gapW),button(label,labelW,bh-inset,n,o.cancel,true,nil,nil,nil,nil,nil,key)}
        local cell=center(row,left,bh-inset)
        generateButton=Input:new{cell}
        generateButton.ges_events={TapGenerateSpinner={Gesture:new{ges='tap',range=function() return cell.dimen end}}}
        generateButton.onTapGenerateSpinner=function() if o.cancel then o.cancel() end; return true end
    else
        local label=o.status=='success' and '✓  Success' or (o.status=='failed' and '×  Failed' or (o.hasDraft and '↻  Regenerate' or 'Generate'))
        generateButton=b(label,left,bh-inset,compact and 12 or 16,o.generate,true)
    end
    local a=H:new{align='center',generateButton,line(border,math.floor(bh*.65)),saveButton}
    content[#content+1]=frame(not o.pending and tapRow(a,pad,true) or a,border,pad)
    if o.addMeaning then
        content[#content+1]=space(gap)
        content[#content+1]=frame(b(o.definitionOnly and 'Full definition' or '+  Add meaning (definition only)',w-inset,bh-inset,compact and 12 or 15,o.addMeaning,not o.pending),border,pad)
    end
    -- The former Close button is replaced by outside tap / hardware Back.
    -- Respect measured panel height. Rebuild with a shorter preview if
    -- needed; on exceptionally short frames scroll the entire editor.
    if safe then
        local overflow=content:getSize().h+2*(px(2)+px(6))-safe.h
        if overflow>0 then
            local next_limit=body:getSize().h-overflow
            if not o.progress and next_limit>0 and (not o._frame_body_limit or next_limit<o._frame_body_limit) then
                local retry={}; for k,v in pairs(o) do retry[k]=v end
                retry._frame_body_limit=next_limit
                if content.free then content:free() end
                return M.main(retry)
            end
            local Scroller=require('ui/widget/container/scrollablecontainer')
            content=Scroller:new{dimen=Geom:new{w=w,h=math.max(1,safe.h-2*(px(2)+px(6)))},content}
        end
    end
    local d=dialog(outer,content,o.dismiss or o.close,o.close,false,safe)
    if not d then return nil end
    d._fs_ai_save=saveButton; if body.dialog==nil then body.dialog=d end
    if body.text_widget and body.text_widget.dialog==nil then body.text_widget.dialog=d end
    if spinner then animateSpinner(d,spinner) end
    trace('main view built')
    return d
end
-- Batch setup reuses the individual AI Define frame, font, tools and selectors.
-- No generation is initiated by this view; the controller owns the queue.
-- Prebuilt, equal-size states for one Batch field. The parent retains the
-- same layout and hitbox; inactive widgets are freed with their owning cell.
local function batchSlot(states,index,w,h,bg)
    local cell=center(states[index],w,h)
    local nativePaint,nativeFree=cell.paintTo,cell.free
    cell._fs_batch_states=states
    cell.paintTo=function(self,bb,x,y)
        local r=self._fs_batch_rect
        if not r then r=Geom:new{w=w,h=h};self._fs_batch_rect=r end
        r.x,r.y=x,y
        bb:paintRect(x,y,w,h,bg)
        return nativePaint(self,bb,x,y)
    end
    cell.free=function(self,full)
        -- Release the unused variants as well as the native active child.
        for _,v in pairs(states) do if v~=self[1] and v.free then v:free(full) end end
        if nativeFree then return nativeFree(self,full) end
    end
    return cell
end
local function batchTextSlot(make,initial,w,bg,labMode)
    if labMode=='permanent' then
        local widget=make(initial)
        local cell=center(widget,w,widget:getSize().h)
        -- Derive all five labels once, keep only the original native widget.
        local labels={}
        for i=1,5 do
            local other=i==initial and widget or make(i)
            labels[i]=other.text
            if other~=widget and other.free then other:free() end
        end
        cell._fs_lab_set_text=function(i) widget:setText(labels[i]) end
        return cell,cell
    end
    local states={}
    for i=1,5 do states[i]=make(i) end
    local size=states[initial]:getSize()
    for _,v in ipairs(states) do
        local z=v:getSize()
        if z.w~=size.w or z.h~=size.h then
            for j,other in ipairs(states) do if j~=initial and other.free then other:free() end end
            return states[initial],nil
        end
    end
    local cell=batchSlot(states,initial,w,size.h,bg)
    return cell,cell
end
local function bindBatchQuantity(d,o,cells,estimate,summary)
    if not d or not cells or not summary or (o.cardCount~=nil and not estimate) then return end
    for _,cell in ipairs(cells) do
        if cell._fs_lab_set_selected then cell[1].show_parent=d
        else for _,v in pairs(cell._fs_batch_states) do v.show_parent=d end end
    end
    local function inside(r,p)
        return r and p and r.x and r.y and r.w and r.h and p.x and p.y and p.w and p.h
            and r.w>0 and r.h>0 and r.x>=math.max(0,p.x) and r.y>=math.max(0,p.y)
            and r.x+r.w<=math.min(Screen:getWidth(),p.x+p.w) and r.y+r.h<=math.min(Screen:getHeight(),p.y+p.h)
    end
    d._fs_batch_update_quantity=function(n)
        if type(n)~='number' or n%1~=0 or n<1 or n>5 or (UI.isWidgetShown and not UI:isWidgetShown(d)) then return false end
        local prev=o.quantity;if prev==n then return true end
        local a,z=cells[prev],cells[n]
        if not a or not z then return false end
        if o._fs_lab_quantity_mode=='permanent' then
            a._fs_lab_set_selected(false);z._fs_lab_set_selected(true)
            summary._fs_lab_set_text(n)
            if estimate then estimate._fs_lab_set_text(n) end
        else
            a[1],z[1]=a._fs_batch_states[1],z._fs_batch_states[2]
            summary[1]=summary._fs_batch_states[n]
            if estimate then estimate[1]=estimate._fs_batch_states[n] end
        end
        o.quantity=n
        local p=d._fs_ai_panel.dimen
        local ra,rz,rs,re=a._fs_batch_rect,z._fs_batch_rect,summary._fs_batch_rect,estimate and estimate._fs_batch_rect
        if not o._fs_lab_quantity_mode and not Device.screen_saver_mode and UI.widgetRepaint and UI.setDirty
            and UI.getTopmostVisibleWidget and UI:getTopmostVisibleWidget()==d
            and inside(ra,p) and inside(rz,p) and inside(rs,p) and (not estimate or inside(re,p)) then
            local function refresh(r)
                UI:setDirty(nil,'ui',Geom:new{x=r.x,y=r.y,w=r.w,h=r.h})
            end
            local ok=pcall(function()
                UI:widgetRepaint(a,ra.x,ra.y);UI:widgetRepaint(z,rz.x,rz.y)
                UI:widgetRepaint(summary,rs.x,rs.y)
                if estimate then UI:widgetRepaint(estimate,re.x,re.y) end
                local x,y=math.min(ra.x,rz.x),math.min(ra.y,rz.y)
                refresh{x=x,y=y,w=math.max(ra.x+ra.w,rz.x+rz.w)-x,h=math.max(ra.y+ra.h,rz.y+rz.h)-y}
                refresh(rs);if estimate then refresh(re) end
            end)
            if ok then return true end
        end
        -- State remains correct even when native geometry is not ready or
        -- the panel is covered. A normal repaint is safer than drawing over it.
        if UI.setDirty and not Device.screen_saver_mode then UI:setDirty(d,function() return 'ui',d._fs_ai_panel.dimen end) end
        return true
    end
end
function M.batch(o)
    local outer,w,sh=dims()
    local white=BB.COLOR_WHITE
    local useWhite=whiteCards()
    local pale=useWhite and white or (BB.COLOR_GRAY_E or BB.COLOR_LIGHT_GRAY)
    local track=BB.COLOR_LIGHT_GRAY or pale
    local selected=useWhite and white or track
    local gray=BB.COLOR_DARK_GRAY
    local border=px(1)
    local pad=px(3)
    local inset=2*(border+pad)
    local bw=w-inset
    -- Match the actual Flashcards system family, preserving Batch sizes.
    local key=BatchTypography.name()
    local function build(compact,full)
        local cells,estimateCell,summaryCell
        local live=o.liveQuantity and not o.progress and not o.locked and not o.quantityLocked
        local gap=px(compact and 2 or 5)
        local bh=px(compact and 24 or 32)
        local function fs(n) return math.max(10,menuSize()-(compact and 2 or 0)) end
        local function t(s,width,n,bold,align,bg) return text(s,width,fs(n),false,align or 'center',key,bg) end
        local function b(s,width,height,n,cb,enabled,ico,bg,align,rounded,fontOverride)
            local iw=math.max(1,math.min(px(compact and 16 or 20),width-2*px(2),height-2*px(2)))
            return button(s,width,height,fontOverride or fs(n),cb,enabled,align,ico,iw,nil,nil,key,bg and {background=bg,radius=rounded and px(5) or 0})
        end
        local function box(widget,bg)
            local f=frame(widget,border,pad,bg or white,px(7));f.color=gray;return f
        end
        local function add(v,node) v[#v+1]=node end
        local function rowIcon(s,width,n,cb,enabled,ico,bg)
            local iw=math.min(px(29),math.floor(width*.28))
            return H:new{align='center',b('',iw,bh,n,cb,enabled,ico,bg),b(s,width-iw,bh,n,cb,enabled,nil,bg,'left')}
        end
        local edge=math.min(px(40),math.floor(bw*.16))
        local head=box(H:new{align='center',center(M.icon('synonyms',px(compact and 20 or 26)),edge,bh),
            t('Batch AI Define',bw-2*edge,compact and 18 or 22,true,'left',pale),
            center(box(b('Tools',edge-inset,bh-inset,14,o.tools,not o.settingsLocked,'batch-gear',white),white),edge,bh)},pale)
        local content=V:new{align='center',head,space(gap)}
        local p=o.progress
        if not p or full then
            local arrow=math.min(px(28),math.floor(bw*.12))
            add(content,box(tapRow(H:new{align='center',rowIcon(o.scope,bw-arrow,17,o.chooseScope,not o.locked,'book'),
                b('',arrow,bh,13,o.chooseScope,not o.locked,'down')},pad,true)))
            add(content,space(gap))
            local estimateText
            if live and o.cardCount~=nil then
                estimateText,estimateCell=batchTextSlot(function(i) return t('Estimated requests: '..o.cardCount*i,bw-edge,13,false,'left',pale) end,o.quantity,bw-edge,pale,o._fs_lab_quantity_mode)
            else estimateText=t(o.estimate,bw-edge,13,false,'left',pale) end
            add(content,box(H:new{align='center',center(M.icon('batch-cards',px(22)),edge,bh),
                V:new{align='left',t(o.count,bw-edge,15,true,'left',pale),estimateText}},pale))
            add(content,space(gap))
            add(content,t(o.appendMode and 'New meanings per card' or 'Meanings per card',w,15,true,'left'))
            -- Leave clearance for descenders in the user's chosen serif font.
            add(content,space(px(compact and 4 or 6)))
            -- The selected tile has its own rounded corners; use a narrow, even
            -- inset instead of the larger padding of the information panels.
            local qtyPad=px(1)
            local qtyW=w-2*(border+qtyPad)
            local qty=H:new{align='center'};local unit=math.floor((qtyW-4*border)/5)
            if live then cells={} end
            for i=1,5 do
                local n=i
                if i>1 then add(qty,line(border,bh)) end
                local width=i==5 and qtyW-4*(unit+border) or unit
                -- Give the selected fill breathing room on every side;
                -- the whole cell retains its original layout allocation.
                local inner=math.min(px(3),math.floor(width/8),math.floor(bh/8))
                local chosen=o.quantity==i
                local function variant(active)
                    return b((active and '✓ ' or '')..i,width-2*inner,bh-2*inner,16,function() o.chooseQuantity(n) end,not o.locked and (not o.quantityLocked or active),nil,active and selected or nil,nil,active,math.max(10,math.floor(fs(16)*.80+.5)))
                end
                if live then
                    local cell
                    if o._fs_lab_quantity_mode=='permanent' then
                        cell=labPermanentTile(variant,n,chosen,width,bh,selected,white,px(5))
                    else
                        cell=batchSlot({variant(false),variant(true)},chosen and 2 or 1,width,bh,white)
                    end
                    cells[n]=cell;add(qty,quantityHitbox(cell,qtyPad,i==1,i==5))
                else add(qty,quantityHitbox(center(variant(chosen),width,bh),qtyPad,i==1,i==5)) end
            end
            local qtyFrame=frame(qty,border,qtyPad,white,px(7));qtyFrame.color=gray
            add(content,qtyFrame);add(content,space(gap))
        end
        local quick=H:new{align='center'};local remain=bw-3*border
        local widths={math.floor(remain*.22),math.floor(remain*.20),math.floor(remain*.32)}
        widths[4]=remain-widths[1]-widths[2]-widths[3]
        local icons={'batch-globe','synonyms','batch-tag','batch-noexamples'}
        for i,item in ipairs(o.quick) do
            if i>1 then add(quick,line(border,math.floor(bh*.65))) end
            -- Keep controls readable on narrow screens; both halves have the same action.
            if widths[i]>=px(65) then add(quick,rowIcon(item.text,widths[i],13,item.callback,not o.settingsLocked,icons[i]))
            else add(quick,b(item.text,widths[i],bh,13,item.callback,not o.settingsLocked)) end
        end
        add(content,box(tapRow(quick,pad,true)));add(content,space(gap))
        if not p or full then
            local function summary(i) return t(o.appendMode and ('Add meanings: '..i) or ('Generate: 1  |  Add meaning: '..(i-1)),w,13,false) end
            local summaryText
            if live then summaryText,summaryCell=batchTextSlot(summary,o.quantity,w,white,o._fs_lab_quantity_mode) else summaryText=summary(o.quantity) end
            add(content,summaryText)
            add(content,t('Automatically save: On',w,13,false));add(content,space(gap))
        end
        if p then
            local done=p.saved+p.failed+p.skipped
            local status=({ready='Ready',running='Generating meanings…',paused=p.active and 'Pausing…' or 'Paused',stopped=p.active and 'Stopping…' or 'Stopped',completed='Completed'})[p.mode] or p.mode
            if p.deferred_active and p.mode=='running' then status='Retrying…' end
            if p.waitingAuto then status='Waiting for Auto AI…' end
            if p.error then status='Queue error' end
            -- Progress reflects durable meaning saves, not completed cards.
            -- Failed/skipped/cancelled entries never masquerade as saved work.
            local target=p.total*p.quantity
            local fraction=math.max(0,math.min(1,(p.meanings_saved or 0)/math.max(1,target)))
            local pct=math.floor(fraction*100)
            local statusW=bw-edge
            local percentW=math.min(px(48),math.floor(statusW*.24))
            local barH=px(compact and 7 or 10)
            local barW=statusW
            local fillW=math.floor(barW*fraction)
            local bar=Line:new{dimen=Geom:new{w=barW,h=barH},background=track}
            -- Static rounded track; no timers, no animation and no global widget patch.
            bar._fs_batch_fill=fillW
            bar.paintTo=function(self,bb,x,y)
                self.dimen.x=x;self.dimen.y=y
                local radius=math.floor(barH/2)
                Smooth.paint(bb,x,y,barW,barH,0,radius,track,track)
                if fillW>0 then Smooth.paint(bb,x,y,fillW,barH,0,radius,gray,gray) end
            end
            local statLine=H:new{align='center',t(status,statusW-percentW,15,true,'left',pale),t(pct..'%',percentW,14,true,'right',pale)}
            local right=V:new{align='left',statLine,space(gap),bar,space(gap),t(done..' / '..p.total..' cards',statusW,13,false,'left',pale)}
            local progress=V:new{align='center',H:new{align='top',center(M.icon('batch-refresh',px(compact and 20 or 23)),edge,bh),right},space(gap),
                t('Saved: '..p.saved..'   |   Failed: '..p.failed,bw,14,true,'center',pale),
                t('Pending: '..(p.pending+p.generating)..'   |   Skipped: '..p.skipped,bw,13,false,'center',pale),
                t('Meanings saved: '..p.meanings_saved..' / '..target,bw,13,false,'center',pale)}
            if p.cancelled>0 then add(progress,t('Cancelled: '..p.cancelled,bw,13,false,'center',pale)) end
            if p.mode=='running' or p.mode=='paused' or p.active then
                local name,slot=p.word,p.slot
                if not p.active then name,slot=p.next_word,p.next_slot end
                local word=name and slot and (name:sub(1,40)..' ('..slot..'/'..p.quantity..')')
                    or (p.mode=='paused' and 'Paused' or 'Preparing…')
                add(progress,t('Current word: '..word,bw,13,false,'center',pale))
            end
            add(content,box(progress,pale));add(content,space(gap))
            local terminal=p.mode=='completed' or p.mode=='stopped'
            local function pair(a,ac,ae,ai,z,zc,ze,zi)
                local half=math.floor((w-gap)/2)
                return H:new{align='center',box(tapRow(rowIcon(a,half-inset,14,ac,ae,ai),pad,true)),hspace(gap),box(tapRow(rowIcon(z,w-half-gap-inset,14,zc,ze,zi),pad,true))}
            end
            if not terminal then
                local running=p.mode=='running' or p.waitingAuto
                add(content,pair(running and 'Pause' or (p.mode=='ready' and 'Start' or 'Resume'),running and o.pause or o.start,not p.error and (running or not p.active),running and 'batch-pause' or 'batch-play','Stop',o.stop,true,'close'))
            end
            if p.mode=='stopped' and not p.active and p.cancelled>0 and not p.error then add(content,box(b('Resume remaining',bw,bh,15,o.start,true))) end
            if o.retryAll and o.viewFailed then
                local left=math.floor((bw-border)/2)
                add(content,box(tapRow(H:new{align='center',b('Retry failed ('..p.failed..')',left,bh,13,o.retryAll,true),line(border,bh),b('View failed cards',bw-left-border,bh,13,o.viewFailed,true)},pad,true)))
            end
            add(content,space(gap))
            local finished=terminal and not p.active
            local caption=finished and 'Done' or (p.mode=='running' and 'Continue in background' or 'Close')
            add(content,box(b(caption,bw,bh,14,finished and o.done or o.close,true)))
            if o.discard then add(content,b('Discard queue',w,bh,12,o.discard,true)) end
        else
            add(content,box(b(o.action,bw,bh,16,o.prepare,o.canPrepare,nil,pale),pale))
        end
        if o.note then add(content,t(o.note,w,12,false)) end
        return content,cells,estimateCell,summaryCell
    end
    -- Keep every action and counter on compact screens. Only the redundant,
    -- locked setup controls may be collapsed while an existing queue is visible.
    local compact=sh<px(410)
    local content,cells,estimate,summary=build(compact,true)
    local maxH=sh-2*px(12)
    if content:getSize().h>maxH then
        if content.free then content:free() end
        content,cells,estimate,summary=build(true,not o.progress)
    end
    local d=dialog(outer,content,o.dismiss or o.close,o.close,true)
    if d then d._fs_latency_batch=true end
    bindBatchQuantity(d,o,cells,estimate,summary)
    return d
end

function M.markSaved(d)
    local b=d._fs_ai_save
    if not b or not b.setText or not b.disable then return false end
    b:setText('Saved',b.width); b:disable()
    UI:setDirty(d,function() return 'ui',b.dimen or d._fs_ai_panel.dimen end)
    return true
end
-- Dedicated CEFR choice appearance. No shared menu styling is changed.
local function cefrChoice(r,w,h,key,requested)
    local fontSize=requested or menuSize()
    local bg=r.checked and (BB.COLOR_GRAY_E or BB.COLOR_LIGHT_GRAY or BB.COLOR_WHITE) or BB.COLOR_WHITE
    local inset=math.min(px(9),math.floor(w*.04))
    local badgeW=math.min(px(50),math.floor(w*.18))
    local badgeH=px(26)
    local barW=math.min(px(150),math.floor(w*.36))
    local barH=px(14)
    local checkW=math.min(px(24),math.floor(w*.12))
    local gap=math.max(px(8),math.floor(w*.24)-inset-badgeW)
    local spare=w-2*inset-badgeW-gap-barW-checkW
    local row=H:new{align='center',hspace(inset)}
    local n=({A1=1,A2=2,B1=3,B2=4,C1=5,C2=6})[r.label]
    if n then
        local bw=badgeW-2*px(1)
        -- Paint the rounded outline once. A tightly sized, transparent label
        -- cannot overwrite the corner coverage with a rectangular textbox.
        local label
        for sz=fontSize,7,-1 do
            label=TextWidget:new{text=r.label,face=getFace(key,sz),bold=false,italic=false,padding=0}
            local z=label:getSize()
            if (z.w<=bw and z.h<=badgeH-2*px(1)) or sz==7 then break end
            if label.free then label:free() end
        end
        local badge=frame(center(label,bw,badgeH-2*px(1)),px(1),0,bg,px(9))
        row[#row+1]=badge
        row[#row+1]=hspace(gap)
        row[#row+1]=M.icon('cefr-segments-'..n,barW,barH)
        row[#row+1]=hspace(spare)
    else
        row[#row+1]=center(M.icon('level-auto',px(23)),badgeW,h)
        row[#row+1]=hspace(gap)
        row[#row+1]=center(text(r.label,barW+spare,fontSize,false,'left',key,bg),barW+spare,h)
    end
    row[#row+1]=r.checked and center(M.icon('cefr-selected',px(21)),checkW,h) or hspace(checkW)
    row[#row+1]=hspace(inset)
    local panel=frame(center(row,w,h),0,0,bg,px(7))
    local input=Input:new{panel}
    input.ges_events={TapCEFRChoice={Gesture:new{ges='tap',range=function() return panel.dimen or input.dimen end}}}
    input.onTapCEFRChoice=function() r.labelCallback(); return true end
    return input
end
-- Compact language picker matching the individual AI Define selector.
-- Shared by individual (including reader), Batch and Auto language selectors.
local function returnToParent(o)
    local returned=false
    return function()
        local diag=package.loaded.flipside_diagnostics
        if type(diag)=="table" and diag.trace then pcall(diag.trace,"back",{blocked=returned}) end
        if returned then return end
        returned=true
        if o.close then o.close() elseif o.dismiss then o.dismiss() end
    end
end
-- Explicit scope: only the requested AI submenus and their equivalents.
local backTitles={
    ['Failure recovery']=true,['Definition length']=true,['CEFR level']=true,
    ['Definition language']=true,['Translation language']=true,['Definition type']=true,
    ['Example sentences']=true,['Batch scope']=true,['Advanced options (Tools)']=true,
    ['Auto AI — Advanced options']=true,['Auto AI — Failure recovery']=true,
    ['Definition settings']=true,['Generation management']=true,
}
local function hasBack(o)
    return type(o.close)=='function' and backTitles[o.title or 'Advanced options (Tools)']==true
end
local function languageChoices(o)
    local outer,w,sh=dims()
    local key=BatchTypography.name()
    local border=px(1)
    local rowH=px(38)
    local function b(label,width,cb,enabled,align,bold,size)
        return button(label,width,rowH,menuSize(),cb,enabled,align,nil,nil,nil,nil,key,{bold=bold})
    end
    local inset=px(5)
    local title=H:new{align='center',hspace(inset),center(text(o.title,w-inset,menuSize(),false,'left',key),w-inset,rowH)}
    local maxRows=sh<Screen:getWidth() and 4 or 6
    -- Reserve the header, pager, all rules and the outer frame.
    local available=sh-2*px(12)-(hasBack(o) and 3 or 2)*(rowH+border)-2*px(8)
    local rows=math.max(1,math.min(maxRows,math.floor(available/(rowH+border))))
    local pages=math.max(1,math.ceil(#o.options/rows))
    local page=math.max(1,math.min(o.page or 1,pages))
    local back=returnToParent(o)
    local content=V:new{align='center',title,line(w,border)}
    if hasBack(o) then
        content[#content+1]=b('‹  Back',w,back,true,'left',false)
        content[#content+1]=line(w,border)
    end
    local gutter=math.min(px(26),math.floor(w*.1))
    for i=(page-1)*rows+1,math.min(page*rows,#o.options) do
        local r=o.options[i]
        -- Equal gutters preserve centered labels and the selected tick.
        content[#content+1]=tapRow(H:new{align='center',hspace(gutter),b(r.label,w-2*gutter,r.labelCallback,true,'center',false),
            b(r.checked and '✓' or '',gutter,r.labelCallback,true,'center',false)},0,true)
        content[#content+1]=line(w,border)
    end
    if pages>1 then
        content[#content+1]=center(text(page..' / '..pages,w,menuSize(),false,'center',key),w,rowH)
    end
    local d=dialog(outer,content,o.dismiss or back,back)
    if pages>1 and type(o.go)=='function' then
        local panel=d._fs_ai_panel
        local navigating=false
        local function bounds()
            if panel.dimen and panel.dimen.w and panel.dimen.h then return panel.dimen end
            local size=panel:getSize()
            return Geom:new{x=math.floor((Screen:getWidth()-size.w)/2),
                y=math.floor((Screen:getHeight()-size.h)/2),w=size.w,h=size.h}
        end
        d.ges_events=d.ges_events or {}
        d.ges_events.SwipeLanguagePage={Gesture:new{ges='swipe',range=bounds}}
        d.onSwipeLanguagePage=function(self,_,ges)
            if navigating or (UI.isWidgetShown and not UI:isWidgetShown(self)) then return false end
            local direction=ges and ges.direction
            if direction~='west' and direction~='east' then return false end
            local r=bounds();local pos=ges.start_pos or ges.pos
            if not pos or not pos.x or not pos.y or pos.x<r.x or pos.y<r.y
                or pos.x>=r.x+r.w or pos.y>=r.y+r.h then return false end
            local delta=direction=='west' and 1 or -1
            navigating=true
            o.go((page-1+delta)%pages+1)
            return true
        end
    end
    return d
end
-- Review-card settings use the exact template interior, not screen size.
-- Keep every option accessible by paging when a normal-font list is too tall.
local function framedTools(o)
    local safe=o.frameSafe
    local sw,sh=Screen:getWidth(),Screen:getHeight()
    local bounds={safe}
    for _,r in ipairs(safe.alternatives or {}) do bounds[#bounds+1]=r end
    local key=BatchTypography.name()
    local count=#o.options
    if count==0 then return nil end
    local function build(rect,n,perpage,compact)
        local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
        local r,b=math.min(sw,math.floor(rect.x+rect.w)),math.min(sh,math.floor(rect.y+rect.h))
        rect={x=x,y=y,w=r-x,h=b-y}
        local w=rect.w-2*(px(2)+px(6))
        if w<px(85) or rect.h<px(40) then return end
        local border=px(1)
        local rowH=math.max(px(compact and 27 or 37),px(n+6))
        local back=returnToParent(o)
        local function labelHeight(label,width)
            local t=text(label,math.max(1,width-2*px(3)),n,false,'left',key)
            local h=t:getSize().h+2*px(3)
            if t.free then t:free() end
            return math.max(rowH,h)
        end
        local function btn(label,width,height,cb,align,ico,iw,ih)
            return button(label,width,height,n,cb,true,align,ico,iw,ih,nil,key)
        end
        local pages=math.ceil(count/perpage)
        local page=math.max(1,math.min(o.page or 1,pages))
        local title=o.title or 'Advanced options (Tools)'
        local titleIcon=not (o.cefrStyle or o.languageStyle or o.simpleStyle) and (o.titleIcon or 'wrench')
        local iconW=math.min(px(30),math.floor(w*.12))
        local iconSize=math.min(px(23),iconW)
        local titleWidth=w-(titleIcon and iconW or px(5))
        local header=H:new{align='center'}
        if titleIcon then header[#header+1]=center(M.icon(titleIcon,iconSize),iconW,rowH)
        else header[#header+1]=hspace(px(5)) end
        header[#header+1]=text(title,titleWidth,n,false,'left',key)
        local content=V:new{align='center',header,line(w,border)}
        if hasBack(o) then
            content[#content+1]=btn('‹  Back',w,rowH,back,'left')
            content[#content+1]=line(w,border)
        end
        for i=(page-1)*perpage+1,math.min(page*perpage,count) do
            local item=o.options[i]
            local h
            if o.cefrStyle then
                h=math.max(rowH,px(29))
                content[#content+1]=cefrChoice(item,w,h,key,n)
            elseif o.languageStyle or o.simpleStyle then
                local gutter=math.min(px(26),math.floor(w*.1))
                h=labelHeight(item.label,w-2*gutter)
                content[#content+1]=tapRow(H:new{align='center',hspace(gutter),
                    btn(item.label,w-2*gutter,h,item.labelCallback,'center'),
                    btn(item.checked and '✓' or '',gutter,h,item.labelCallback,'center')},0,true)
            else
                local switchW=math.min(px(55),math.floor(w*.19))
                local labelW=w-iconW-switchW
                h=labelHeight(item.label,labelW)
                local row=H:new{align='center',item.icon and center(M.icon(item.icon,iconSize),iconW,h) or hspace(iconW)}
                row[#row+1]=btn(item.label,labelW,h,item.labelCallback or item.toggle,'left')
                if item.choice then
                    row[#row+1]=btn('',switchW,h,item.labelCallback,'center',item.checked and 'check' or nil,math.min(px(20),switchW))
                elseif item.toggle then
                    row[#row+1]=btn(item.on and '●' or '○',switchW,h,item.toggle,'center',item.on and 'on' or 'off',math.min(px(44),switchW-px(4)),px(24))
                else
                    row[#row+1]=btn('›',switchW,h,item.labelCallback,'center','right',math.min(px(18),switchW))
                end
                content[#content+1]=tapRow(row,0,true)
            end
            if i<math.min(page*perpage,count) or pages>1 then content[#content+1]=line(w,border) end
        end
        if pages>1 then
            local indicator=page..' / '..pages
            local indicator_size=n
            if title=='Advanced options (Tools)' then
                local marks={}
                for i=1,pages do marks[i]=i==page and '●' or '○' end
                indicator=table.concat(marks,'  ')
                indicator_size=math.min(n,12)
            end
            content[#content+1]=center(text(indicator,w,indicator_size,false,'center',key),w,rowH)
        end
        local d=dialog(rect.w,content,o.dismiss or back,back,false,rect)
        if not d then return end
        d._fs_review_framed_settings=true
        d._fs_settings_page=page;d._fs_settings_pages=pages;d._fs_settings_perpage=perpage
        if pages>1 and type(o.go)=='function' then
            local panel=d._fs_ai_panel
            local z=panel:getSize()
            local function region() return panel.dimen or Geom:new{x=math.floor(rect.x+(rect.w-z.w)/2),y=math.floor(rect.y+(rect.h-z.h)/2),w=z.w,h=z.h} end
            local moving=false
            d.ges_events=d.ges_events or {}
            d.ges_events.SwipeLanguagePage={Gesture:new{ges='swipe',range=region}}
            d.onSwipeLanguagePage=function(self,_,ges)
                if moving then return false end
                local direction=ges and ges.direction
                if direction~='east' and direction~='west' then return false end
                local pos=ges.start_pos or ges.pos;local a=region()
                if not pos or pos.x<a.x or pos.y<a.y or pos.x>=a.x+a.w or pos.y>=a.y+a.h then return false end
                moving=true;o.go((page-1+(direction=='west' and 1 or -1))%pages+1);return true
            end
        end
        return d
    end
    -- Determine a stable rows-per-page using EVERY page, not just the first.
    -- This prevents a later page with longer labels overflowing the frame.
    local requested=o.page
    local maxRows=o.languageStyle and math.min(6,count) or count
    local function probe(rect,n,k,compact)
        local result
        local pages=math.ceil(count/k)
        for i=1,pages do
            o.page=i
            local candidate=build(rect,n,k,compact)
            if not candidate then if result and result.free then result:free() end; o.page=requested;return end
            if i==math.max(1,math.min(requested or 1,pages)) then result=candidate
            elseif candidate.free then candidate:free() end
        end
        o.page=requested;return result
    end
    for n=menuSize(),10,-1 do
        -- Preserve normal text; compact/paginate before reducing font.
        -- CEFR badges retain their original typography, so page if needed.
        for k=maxRows,1,-1 do
            if k==count or type(o.go)=='function' then
                for _,compact in ipairs({false,true}) do
                    for _,rect in ipairs(bounds) do
                        local result=probe(rect,n,k,compact)
                        if result then return result end
                    end
                end
            end
        end
    end
end
-- Informational settings page, rather than an overlapping native alert.
function M.settingsNotice(o)
    local key=BatchTypography.name()
    local rect=o.frameSafe
    local w=rect.w-2*(px(2)+px(6))
    if w<px(80) then return nil end
    local back=returnToParent(o)
    for n=menuSize(),10,-1 do
        local body=text(o.text,w-2*px(4),n,false,'left',key)
        local content=V:new{align='center',text(o.title,w,n,false,'left',key),line(w,px(1)),
            button('‹  Back',w,px(32),n,back,true,'left',nil,nil,nil,nil,key),line(w,px(1)),
            space(px(4)),body,space(px(4))}
        local d=dialog(rect.w,content,o.dismiss or back,back,false,rect)
        if d then d._fs_review_framed_settings=true;return d end
    end
end
function M.tools(o)
    if o.frameSafe then return framedTools(o) end
    if o.languageStyle then return languageChoices(o) end
    local outer,w,sh=dims(); local border=px(1); local gap=px(4)
    local key=BatchTypography.name()
    local function rowIcon(r)
        if o.batchStyle and r.icon=='book' then return nil end
        return r.icon
    end
    local iconW=math.min(px(36),math.floor(w*.12)); local switchW=math.min(px(55),math.floor(w*.19))
    local bh=px(37); local rowH=px(40)
    local titleIcon=o.titleIcon or 'wrench'
    if o.batchStyle and titleIcon=='book' then titleIcon=nil end
    local rowIconW=iconW
    if o.batchStyle then
        rowIconW=0
        for _,r in ipairs(o.options) do if rowIcon(r) then rowIconW=iconW;break end end
    end
    local titleW=w-iconW
    local header
    if o.cefrStyle or not titleIcon then
        -- CEFR title is text-only; all other tool headers retain their icons.
        local inset=px(4)
        header=H:new{align='center',hspace(inset),text(o.title or 'CEFR level',w-inset,menuSize(),false,'left',key)}
    else
        header=H:new{align='center',center(M.icon(titleIcon,px(23)),iconW,bh),text(o.title or 'Advanced options (Tools)',titleW,menuSize(),false,'left',key)}
    end
    -- Explicit Back returns one level; outside still dismisses the session.
    local back=returnToParent(o)
    local content=V:new{align='center',header,line(w,border)}
    if hasBack(o) then
        content[#content+1]=button('‹  Back',w,rowH,menuSize(),back,true,'left',nil,nil,nil,nil,key)
        content[#content+1]=line(w,border)
    end
    -- Never measure an
    -- unfinished VerticalGroup (its child offsets would be cached).
    local budget=sh-header:getSize().h-border-px(55)-(hasBack(o) and rowH+border or 0)
    local rows=math.max(1,math.min(#o.options,math.floor(budget/(rowH+border+gap))))
    if rows<#o.options then rows=math.max(1,math.floor((budget-bh-gap)/(rowH+border+gap))) end
    local pages=math.ceil(#o.options/rows); local page=math.max(1,math.min(o.page or 1,pages))
    for i=(page-1)*rows+1,math.min(page*rows,#o.options) do
        local r=o.options[i]
        if o.cefrStyle then
            content[#content+1]=cefrChoice(r,w,rowH,key)
        else
            local labelW=w-rowIconW-switchW
            local label=button(r.label,labelW,rowH,menuSize(),r.labelCallback or r.toggle,true,'left',nil,nil,nil,nil,key)
            local toggle
            if r.choice then
                -- Mutually exclusive choices use a tick, never independent toggles.
                toggle=button('',switchW,rowH,menuSize(),r.labelCallback,true,nil,r.checked and 'check' or nil,px(20),nil,nil,key)
            elseif r.toggle then
                toggle=button(r.on and '●' or '○',switchW,rowH,menuSize(),r.toggle,true,nil,r.on and 'on' or 'off',math.min(px(44),switchW-px(4)),px(24),nil,key)
            else
                toggle=button('›',switchW,rowH,20,r.labelCallback,true,nil,'right',px(18),nil,nil,key)
            end
            local row=H:new{align='center'}
            if rowIconW>0 then
                local ico=rowIcon(r)
                row[#row+1]=ico and center(M.icon(ico,px(23)),rowIconW,rowH) or hspace(rowIconW)
            end
            row[#row+1]=label;row[#row+1]=toggle
            content[#content+1]=tapRow(row,0,true)
        end
        if i<math.min(page*rows,#o.options) then content[#content+1]=line(w,border) end
        content[#content+1]=space(gap)
    end
    if pages>1 then
        local third=math.floor(w/3)
        content[#content+1]=H:new{align='center',button('‹',third,bh,22,function() o.go(page-1) end,page>1,nil,nil,nil,nil,nil,key),
            center(text(page..' / '..pages,third,menuSize(),false,'center',key),third,bh),button('›',w-2*third,bh,22,function() o.go(page+1) end,page<pages,nil,nil,nil,nil,nil,key)}
    end
    return dialog(outer,content,o.dismiss or back,back)
end
return M
