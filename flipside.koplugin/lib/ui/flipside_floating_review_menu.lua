-- Approved monochrome floating review panel. All actions are injected by the
-- existing Flashcards / MenuDialog owners; this module owns presentation only.
local BB=require('ffi/blitbuffer')
local Device=require('device')
local Screen=Device.screen
local Button=require('ui/widget/button')
local Text=require('ui/widget/textwidget')
local Icon=require('ui/widget/iconwidget')
local Font=require('ui/font')
local H=require('ui/widget/horizontalgroup')
local V=require('ui/widget/verticalgroup')
local HS=require('ui/widget/horizontalspan')
local VS=require('ui/widget/verticalspan')
local Center=require('ui/widget/container/centercontainer')
local Left=require('ui/widget/container/leftcontainer')
local Frame=require('ui/widget/container/framecontainer')
local Geom=require('ui/geometry')
local UI=require('ui/uimanager')
local Smooth=require('flipside_ai_smooth_frame')
local TapBounds=require('lib.ui.flipside_tap_bounds')
local Typography=require('flipside_ai_batch_typography')
local M={}
local MenuPalette=require('flipside_settings_panel')
local root=require("lib.core.flipside_loader").root()
local WHITE,BLACK=BB.COLOR_WHITE,BB.COLOR_BLACK
local LIGHT,BAND,SELECT,EDGE=BB.Color8(238),BB.Color8(232),BB.Color8(128),BB.Color8(120)
local function px(n) return math.max(1,Screen:scaleBySize(n)) end
local function metrics(size,safe,fit_height,scalePx,compact)
    local px=scalePx or px
    local w=math.max(1,math.floor(math.min(size.w*.94,safe.w)))
    local border=px(1)
    local pad=math.max(compact and 1 or 2,math.min(px(9),math.floor(w*.025)))
    local inside=w-2*(pad+border)
    local gap=math.max(compact and 1 or 2,math.min(px(12),math.floor(inside*.018)))
    local major=gap*2
    local ideal=math.floor(inside*.185)
    -- Compact footer: reserve its height only when the panel is space-limited.
    local footer=math.max(px(24),compact and 5 or 22)
    local footer_gap=math.max(1,math.min(px(2),gap))
    local footer_pad=math.min(pad,px(3))
    -- Keep the previous tile sizing budget: only the footer is compressed.
    local fixed=2*(pad+border)+4*gap+2*major+math.max(px(27),24)+math.max(2,math.min(px(4),gap))
    local tile=math.max(compact and 5 or 32,math.min(ideal,math.floor((safe.h-fixed)/6.28)))
    if fit_height then
        -- Include all seven content gaps, the native bar border and the
        -- Exit footer. Reserve both full frame pads (conservative).
        local overhead=2*pad+4*border+5*gap+major+footer+footer_gap
        while tile>32 and 4*tile+3*math.max(24,math.floor(tile*.76))+overhead>fit_height do
            tile=tile-1
        end
    end
    local row=math.max(compact and 5 or 24,math.floor(tile*.76))
    local tools=tile
    return {w=w,inside=inside,border=border,pad=pad,gap=gap,major=major,row=row,tile=tile,tools=tools,
        footer=footer,footer_gap=footer_gap,footer_pad=footer_pad,
        radius=math.max(border,math.min(px(10),math.floor(row/5)))}
end
M.metrics=metrics
-- The native TouchMenu uses smallinfofont without a size override. Read
-- the live face (including UI-font patches and DPI scaling) each time the
-- floating menu is constructed; never use the book or card font size.
local function systemFont()
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    -- The same explicit family/point size as Setup, not a native role that
    -- may be overridden by Kindle UI-font patches.
    if kindle and Typography.SIZE then return Typography.name(),Typography.SIZE end
    -- Use the FlipSide interface preference, not the KOReader native size.
    -- The measured geometry below caps it separately for each display.
    local requested=tonumber(Typography.SIZE)
    if requested and requested>0 then return 'smallinfofont',requested end
    local ok,f=pcall(Font.getFace,Font,'smallinfofont')
    if ok and f then
        local n=tonumber(f.orig_size) or tonumber(Font.sizemap and Font.sizemap.smallinfofont)
        if n and n>0 then return 'smallinfofont',n end
    end
    -- Compatibility only for old/incomplete font implementations.
    return Typography.name(),Typography.SIZE or 17
end
local function face(key,n)
    local ok,f=pcall(Font.getFace,Font,key,n)
    return ok and f or Font:getFace('cfont',n)
end
local function makeLabel(lines,w,h,key,preferred,padding)
    -- Wrap at the chosen native font size instead of shrinking individual
    -- labels. Split exceptionally wide words at UTF-8 character boundaries.
    local widgets,hh={},0
    local f=face(key,preferred)
    w=math.max(1,w)
    local function widget(text)
        return Text:new{text=text,face=f,bold=false,italic=false,padding=padding}
    end
    local function fits(text)
        local t=widget(text);local ok=t:getSize().w<=w;t:free();return ok
    end
    local function emit(text)
        local t=widget(text)
        hh=hh+t:getSize().h;widgets[#widgets+1]=t
    end
    for _,line in ipairs(lines) do
        if fits(line) then emit(line)
        else
            local cur=''
            for word in line:gmatch('%S+') do
                local trial=cur=='' and word or cur..' '..word
                if fits(trial) then cur=trial
                else
                    if cur~='' then emit(cur);cur='' end
                    if fits(word) then cur=word
                    else
                        for ch in word:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
                            if cur~='' and not fits(cur..ch) then emit(cur);cur='' end
                            cur=cur..ch
                        end
                    end
                end
            end
            if cur~='' then emit(cur) end
        end
    end
    return widgets,hh,preferred
end
local function labelHeight(lines,w,key,n,padding)
    local widgets,h=makeLabel(lines,w,math.huge,key,n,padding)
    for _,t in ipairs(widgets) do t:free() end
    return h
end
local function paintLabel(widgets,hh,bb,x,y,w,h,color,left)
    local dy=math.floor((h-hh)/2)
    for _,t in ipairs(widgets) do
        local z=t:getSize();t.fgcolor=color
        t:paintTo(bb,x+(left and 0 or math.max(0,math.floor((w-z.w)/2))),y+dy)
        dy=dy+z.h
    end
end
local function round(widget,padding,bg,border,radius,padding_bottom)
    return Smooth.attach(Frame:new{widget,padding=padding,padding_bottom=padding_bottom,margin=0,
        background=bg,bordersize=border,color=EDGE,radius=radius})
end
-- Only our private buttons have this paint method. Native Button retains the
-- gesture hitbox and keyboard focus; no global theme / Button patch.
local function control(menu,key,m,opts)
    local w,h=opts.w,opts.h
    local b=Button:new{text=opts.text or table.concat(opts.lines,' '),width=w,height=h,
        padding_h=0,padding_v=0,bordersize=0,radius=0,
        text_font_face=key,text_font_size=opts.font or (Typography.SIZE or 17),text_font_bold=false,avoid_text_truncation=false,
        callback=opts.callback,hold_callback=opts.hold,enabled=opts.enabled~=false,
        show_parent=menu,_vocab_no_feedback=true}
    local f=b.frame
    local sz=f:getSize();w,h=sz.w,sz.h
    local inset=opts.inset or math.max(3,math.min(px(5),math.floor(w*.04)))
    local band=opts.icon and not opts.plain_icon and (opts.band_width or math.floor(w*.34)) or 0
    local lean=opts.lean or math.max(2,math.floor(w*.075))
    local labelX=opts.plain_icon and (inset+opts.icon_size+opts.icon_gap) or (band>0 and band+inset or inset)
    local labelW=math.max(1,w-labelX-inset)
    local currentLines=opts.lines or {opts.text}
    local preferred=opts.font or (Typography.SIZE or 17)
    local labels,lh=makeLabel(currentLines,labelW,h-2*inset,key,preferred,opts.label_padding)
    -- Update only the label owned by this private button. Keep geometry,
    -- icon, native tap target and the surrounding panel intact.
    function b:updateFloatingLabel(lines,newKey,newPreferred)
        if not labels then return end
        lines=lines or currentLines
        newKey=newKey or key
        newPreferred=newPreferred or preferred
        local text=table.concat(lines,' ')
        if self.text==text and newKey==key and newPreferred==preferred then return end
        local fresh,height=makeLabel(lines,labelW,h-2*inset,newKey,newPreferred,opts.label_padding)
        for _,t in ipairs(labels) do t:free() end
        labels,lh=fresh,height
        currentLines,key,preferred=lines,newKey,newPreferred
        self.text=text
        self.text_font_face=key
        self.text_font_size=preferred
    end
    local icon
    if opts.icon then
        local d=opts.icon_size or math.max(10,math.min(math.floor(h*.55),math.floor(band*.72)))
        local path=opts.icon=='info' and 'ai-info.svg' or ('floating-'..opts.icon..'.svg')
        icon=Icon:new{file=root..'assets/icons/'..path,width=d,height=d,alpha=true}
    end
    local native=f.paintTo
    local native_free=f.free
    f.paintTo=function(self,bb,x,y)
        native(self,bb,x,y) -- preserve native label/frame geometry and focus
        local selected=opts.selected and opts.selected()
        local whiteMenus=MenuPalette.whiteMenus()
        local bg=selected and SELECT or (opts.decorative_bar and whiteMenus and WHITE or opts.background or WHITE)
        local r=opts.radius or m.radius
        local stroke=opts.outline and m.border or 0
        Smooth.paint(bb,x,y,w,h,stroke,r,bg,EDGE)
        local labelPaintX,labelPaintW,labelLeft=labelX,labelW,opts.left
        if icon and opts.plain_icon then
            local z=icon:getSize()
            -- Right-align the measured icon + label as a single unit, not
            -- the label inside the remainder of an oversized hit target.
            local tw=0
            for _,t in ipairs(labels) do tw=math.max(tw,t:getSize().w) end
            local ix=opts.left and inset or math.max(inset,w-inset-z.w-opts.icon_gap-tw)
            icon:paintTo(bb,x+ix,y+math.floor((h-z.h)/2))
            labelPaintX,labelPaintW,labelLeft=ix+z.w+opts.icon_gap,tw,true
        elseif icon then
            -- Light gray diagonal icon strip, clipped inside the rounded
            -- border. No full-screen buffers or animation are allocated.
            for yy=stroke,h-stroke-1 do
                local corner=0
                local cy=math.min(yy,h-1-yy)
                if cy<r then corner=math.ceil(r-math.sqrt(math.max(0,r*r-(r-cy)^2))) end
                local start=math.max(stroke+corner,stroke)
                local edge=band-lean*yy/math.max(1,h-1)
                local endx=math.floor(edge)
                if endx>start then bb:paintRect(x+start,y+yy,endx-start,1,whiteMenus and WHITE or BAND) end
                if edge>endx and endx>=start then
                    bb:paintRect(x+endx,y+yy,1,1,whiteMenus and WHITE or BB.Color8(math.floor(255-(255-232)*(edge-endx)+.5)))
                end
            end
            local z=icon:getSize();icon:paintTo(bb,x+math.floor((band-math.floor(lean/2)-z.w)/2),y+math.floor((h-z.h)/2))
        end
        local color=not b.enabled and BB.COLOR_DARK_GRAY or (selected and WHITE or BLACK)
        paintLabel(labels,lh,bb,x+labelPaintX,y,labelPaintW,h,color,labelLeft)
        if self.invert then bb:invertRect(x+1,y+1,math.max(1,w-2),math.max(1,h-2)) end
    end
    if native_free then
        f.free=function(self,...)
            if labels then for _,t in ipairs(labels) do t:free() end;labels=nil end
            if icon then icon:free();icon=nil end
            return native_free(self,...)
        end
    end
    -- Do not invert a native button while a different modal is being opened.
    -- Same scoped tap handler used by the prior e-ink utility toolbar.
    b.onTapSelectButton=function(self)
        local diag=package.loaded.flipside_diagnostics
        if type(diag)=="table" and diag.trace then pcall(diag.trace,"menu_tap",{enabled=self.enabled~=false,code=opts.icon or opts.trace_code}) end
        if menu._fs_menu_is_top and not menu._fs_menu_is_top() then return true end
        if (self.enabled or self.allow_tap_when_disabled) and self.callback then self.callback() end
        if self.readonly~=true then return true end
    end
    return b
end
-- Retain the navigation parent, not its pixels. Only this private window
-- is affected: child dialogs keep their native close and input handlers.
local function topPanel()
    return require('flipside_popup_dismiss').top(UI)
end
local function panelVisible(menu)
    return require('flipside_popup_dismiss').retainedPanelVisible(UI,menu)
end
function M.attachVisibility(menu)
    local paint=menu.paintTo
    if type(paint)~='function' or menu._fs_visibility_attached then return end
    menu._fs_visibility_attached=true
    menu._fs_retained_panel=true
    menu.paintTo=function(self,...)
        if not panelVisible(self) then
            self._fs_hidden_for_child=true
            return -- do not paint the menu OR its card-cover backdrop
        end
        local was_hidden=self._fs_hidden_for_child
        self._fs_hidden_for_child=nil
        local result=paint(self,...)
        if was_hidden then
            -- Native close invalidates underlying widgets, but its refresh
            -- region may only include the small child. Refresh the whole
            -- returned panel in UI mode (no forced e-ink flash).
            UI:setDirty(nil,'ui',self._fs_panel_refresh_rect)
        end
        return result
    end
end
-- Cold Batch discovery, deferred statistics and cloud completion may open
-- after the original button callback. Explicitly invalidate the old menu
-- before the child is shown; no polling or UIManager monkeypatch is needed.
function M.beforeChild(owner)
    local menu=topPanel()
    if menu and menu._fs_visibility_attached and (not owner or menu._fs_floating_owner==owner) then
        menu._fs_hidden_for_child=true
        UI:setDirty('all','ui',menu._fs_panel_refresh_rect)
    end
end
function M.build(menu,size,safe,spec,fit_height,font_limit,density,retry)
    -- Use the same physical drawable-screen center on every device.
    -- The review area is asymmetric; its full height is not the height
    -- available for a centered panel. Never trade centering for extra room.
    -- If an exceptional safe area excludes the screen center, use its
    -- height as the size budget but still center on the screen.
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    if kindle and spec.owner then
        -- The modal hides the review center and footer; their old card-only
        -- rectangle is not the usable space for this menu. Keep the top
        -- toolbar clear, equal margins, and the original horizontal bounds.
        local margin=math.max(math.ceil(safe.y),math.ceil(size.h*.05))
        if size.h-2*margin>safe.h then
            safe={x=safe.x,y=margin,w=safe.w,h=size.h-2*margin}
        end
    end
    local first=math.max(0,math.ceil(safe.y))
    local last=math.min(size.h,math.floor(safe.y+safe.h))
    local centered_h=math.min(size.h-2*first,2*last-size.h)
    local can_center=centered_h>=1
    if not can_center then centered_h=math.max(1,last-first) end
    fit_height=math.min(fit_height or centered_h,centered_h)
    local left=math.max(0,math.ceil(safe.x or 0))
    local right=math.min(size.w,math.floor((safe.x or 0)+safe.w))
    local centered_w=math.min(size.w-2*left,2*right-size.w)
    if centered_w<1 then centered_w=math.max(1,right-left) end
    -- Level 5 is precisely the original sizing path. Smaller levels reduce
    -- width gently and compress height more strongly toward a square panel.
    local level=MenuPalette.menuSize()
    if level<5 then
        local step=5-level
        local originalWidth=math.floor(math.min(size.w*.94,centered_w))
        centered_w=math.max(1,math.floor(originalWidth*(1-.04*step)))
        fit_height=math.min(fit_height,math.max(1,math.floor(centered_w*(1.20-.05*step))))
    end
    local layoutSafe={w=centered_w,h=centered_h}
    retry=retry or 0
    local focus_start=#menu.layout
    -- Tiny landscape safe rectangles need compact chrome as well as text.
    -- Normal portrait geometry retains the approved gaps and icon strips.
    local nativePx=px
    -- Measure density against BOTH dimensions, including unusually high DPI.
    -- Normal devices retain the existing design; narrow and shallow viewports
    -- scale the chrome before touching the shared native font.
    local compact=centered_h<nativePx(200) or centered_w<nativePx(240) or (density and density<1)
    local chromeScale=math.min(1,density or 1,
        centered_h<nativePx(200) and centered_h/nativePx(400) or 1,
        centered_w<nativePx(240) and centered_w/nativePx(320) or 1)
    compact=not not compact
    local function px(n) return math.max(1,math.floor(nativePx(n)*chromeScale+.5)) end
    local m=metrics(size,layoutSafe,fit_height,px,compact);local key,nominal=systemFont()
    local inside,gap=m.inside,m.gap
    local tilew=math.floor((inside-gap)/2)
    local tilew2=inside-gap-tilew
    local toolsw=inside-2*gap
    local firstw=math.floor((toolsw-math.floor(toolsw*.305))/2)
    local thirdw=firstw
    local secondw=toolsw-firstw-thirdw
    local minTool=math.min(firstw,secondw,thirdw)
    local minGrid=math.min(tilew,tilew2)
    local toolInset=math.max(compact and 1 or 2,math.min(px(5),math.floor(secondw*.04)))
    local gridInset=math.max(compact and 1 or 3,math.min(px(5),math.floor(minGrid*.04)))
    local lean=math.max(compact and 1 or 2,math.min(math.floor(tilew*.075),math.floor(minTool*.12)))
    -- Keep the decorative icon bands proportional instead of consuming them
    -- to fit the longest label. All labels can wrap at the native size.
    local band=math.max(1,math.floor(minTool*(compact and .27 or .34)))
    local gridBand=math.max(1,math.floor(minGrid*(compact and .27 or .34)))
    local quickLabels={{{'Search'},firstw},{{'Cram'},secondw},{{'Advance','today'},thirdw}}
    local gridLabels={{{'Meaning','Recall'},tilew},{{'Contextual','Retrieval'},tilew},
        {{'Adaptive Dual','Retrieval'},tilew},{{'Sentence','Card'},tilew},{{'Recall','mode'},tilew},
        {{'Reading','calendar'},tilew},{{'AI Define'},tilew},{{'Statistics'},tilew2},
        {{'Cloud sync'},tilew2},{{'Technical /','circuit'},tilew2},
        {{'Classic /','black header'},tilew2},{{'Angular /','compact'},tilew2},
        {{'Default'},tilew2},{{'Card','style'},tilew2}}
    if spec.recall_label then gridLabels[#gridLabels+1]={spec.recall_label(),tilew} end
    if spec.style_label then gridLabels[#gridLabels+1]={spec.style_label(),tilew2} end
    local barpad=math.max(1,math.floor(m.radius/3))
    local barw=inside-2*(m.border+barpad)
    local sep=m.border
    local a=math.floor((barw-2*sep)*.54);local b=math.floor((barw-2*sep)*.18)
    local c=barw-2*sep-a-b
    local bars={{{spec.collection},a},{{'Setup'},b},{{spec.practice},c},
        {{'First review'},c},{{'Added yesterday (999)  ▾'},a},{{'Never Reviewed (999)  ▾'},a},{{'Selected book (999)  ▾'},a}}
    -- Reserve the exact shared chrome before distributing the remaining
    -- height. The budget includes both outer pads (even with compact Exit).
    local overhead=2*m.pad+4*m.border+5*gap+m.major+m.footer_gap
    local baseTile,baseRow,baseFooter=m.tile,m.row,m.footer
    local minInset=compact and 1 or 3
    local labelPadding=(compact or kindle) and 0 or nil
    local function measure(lines,w,n,padding,allowLongWords)
        if w<1 then return math.huge end
        padding=padding or labelPadding
        local f=face(key,n)
        for _,line in ipairs(lines) do
            for word in line:gmatch('%S+') do
                local t=Text:new{text=word,face=f,bold=false,italic=false,padding=padding}
                local fits=t:getSize().w<=w;t:free()
                if not fits and not allowLongWords then return math.huge end
            end
        end
        return labelHeight(lines,w,key,n,padding)
    end
    local function requiredTile(labels,strip,inset,n)
        local h=0
        for _,part in ipairs(labels) do
            h=math.max(h,measure(part[1],part[2]-strip-2*inset,n)+2*inset)
        end
        return h
    end
    local function geometry(n)
        local tile=math.max(compact and 5 or 18,requiredTile(quickLabels,band,toolInset,n),requiredTile(gridLabels,gridBand,gridInset,n))
        local row=compact and 5 or 18
        for i,part in ipairs(bars) do
            local inset=math.max(minInset,math.min(px(5),math.floor(part[2]*.04)))
            row=math.max(row,measure(part[1],part[2]-2*inset,n,nil,i==1)+2*(inset+barpad))
        end
        -- Use the maximum toggle inset for widths, but the actual inset
        -- for height (which depends on the shared row height).
        local sw=math.floor(inside*.42)
        for _=1,12 do
            if row==math.huge then break end
            local inset=math.max(compact and 1 or 2,math.min(px(5),math.floor(row*.10)))
            local segment=math.floor((sw-2*(inset+m.border)-gap)/2)
            local segmentInset=math.max(minInset,math.min(px(5),math.floor(segment*.04)))
            local labelw=inside-(2*segment+gap+2*(inset+m.border))-5*inset
            local needed=math.max(measure({'Auto add new words'},labelw,n),measure({'Save context'},labelw,n),
                measure({'off'},segment-2*segmentInset,n)+2*(segmentInset+inset+m.border),
                measure({'on'},segment-2*segmentInset,n)+2*(segmentInset+inset+m.border))
            if needed<=row then break end
            row=needed
        end
        local footer=math.max(baseFooter,measure({spec.exit_label or 'Exit'},math.max(1,inside-px(21)-math.max(2,px(3))-2*px(1)),n,0)+2*px(1))
        return tile,row,footer
    end
    -- Choose the largest single point size at or below the FlipSide UI preference.
    -- Never increase the chosen size later for individual labels.
    local cap=math.max(1,math.floor(math.min(nominal,font_limit or nominal)))
    local tile,row,footer
    for n=cap,1,-1 do
        local t,r,f=geometry(n)
        if 4*t+3*r+f+overhead<=fit_height then
            nominal,tile,row,footer=n,t,r,f;break
        end
    end
    -- On Kindle use a little less decorative spacing before sacrificing
    -- typography. This is a single bounded retry; the same eight rows,
    -- icons, callbacks and final measured screen limits remain in force.
    if kindle and not compact and retry==0 and nominal<cap then
        return M.build(menu,size,safe,spec,fit_height,font_limit,.80,retry+1)
    end
    if not tile and chromeScale>.20 and retry<8 then
        return M.build(menu,size,safe,spec,fit_height,font_limit,chromeScale*.55,retry+1)
    end
    if not tile and retry<9 and (centered_h<size.h or centered_w<size.w) then
        -- A tiny review-safe rectangle cannot hold the entire menu. It is
        -- already modal and the review controls are hidden: use the physical
        -- screen as a last resort rather than clipping or adding a scrollbar.
        return M.build(menu,size,{x=0,y=0,w=size.w,h=size.h},spec,nil,font_limit,.15,retry+1)
    end
    if not tile then
        -- Physically tiny viewports may not fit even one-point text plus
        -- the fixed chrome. Retain all controls, never create a scroll bar.
        nominal=1;tile,row,footer=geometry(nominal)
        if tile==math.huge then tile=baseTile end
        if row==math.huge then row=baseRow end
        if footer==math.huge then footer=baseFooter end
    end
    -- Recover the approved proportions wherever the measured budget allows.
    local spare=math.max(0,fit_height-overhead-footer-4*tile-3*row)
    local grow=math.min(math.max(0,baseRow-row),math.floor(spare/7))
    row=row+grow;spare=spare-3*grow
    grow=math.min(math.max(0,baseTile-tile),math.floor(spare/4))
    tile=tile+grow;spare=spare-4*grow
    row=row+math.min(math.max(0,baseRow-row),math.floor(spare/3))
    m.tile,m.row,m.footer=tile,row,footer
    menu._fs_interface_font_size=nominal
    m.radius=math.min(m.radius,math.max(m.border,math.floor(math.min(row,tile)/5)))
    -- Retain the parent for navigation; attachVisibility suppresses its
    -- painting while any real child is above it.
    local function isTop()
        return spec.alive() and UI:isWidgetShown(menu)
            and topPanel()==menu
    end
    menu._fs_menu_is_top=isTop
    local function action(cb)
        return function()
            if menu._fs_menu_transition or menu._fs_cycle_pending or not isTop() then return end
            menu._fs_menu_transition=true
            UI:nextTick(function()
                if not isTop() then menu._fs_menu_transition=nil;return end
                local ok,err=pcall(cb)
                menu._fs_menu_transition=nil
                if not ok then
                    if spec.on_error then spec.on_error(err) else error(err,0) end
                end
                if UI:isWidgetShown(menu) and spec.alive() then
                    if isTop() then UI:setDirty(menu,'ui',menu._fs_panel_refresh_rect)
                    elseif not panelVisible(menu) then
                        menu._fs_hidden_for_child=true
                        UI:setDirty('all','ui',menu._fs_panel_refresh_rect)
                    end
                end
            end)
        end
    end
    local function addFocus(buttons) menu.layout[#menu.layout+1]=buttons end
    local toggleFonts={}
    local function toggleRow(label,get,set)
        local inset=math.max(compact and 1 or 2,math.min(px(5),math.floor(row*.10)))
        local sw=math.floor(inside*.42)
        local segment=math.floor((sw-2*(inset+m.border)-gap)/2)
        local bh=row-2*(inset+m.border)
        local function switch(on)
            return control(menu,key,m,{text=on and 'on' or 'off',w=segment,h=bh,
                font=nominal,label_padding=labelPadding,inset=math.max(minInset,math.min(px(5),math.floor(segment*.04))),selected=function() return get()==on end,
                callback=function() if isTop() then set(on);UI:setDirty(menu,'ui',menu._fs_panel_refresh_rect) end end,radius=math.min(m.radius,math.floor(bh/3))})
        end
        local off,on=switch(false),switch(true)
        addFocus({off,on})
        local switches=round(TapBounds.bind(H:new{off,HS:new{width=gap},on},{off,on},inset,true),inset,WHITE,m.border,m.radius)
        local labelw=inside-switches:getSize().w-3*inset
        local words,hh=makeLabel({label},labelw-2*inset,row,key,nominal,labelPadding)
        local labelWidget=V:new{align='left'}
        for _,v in ipairs(words) do table.insert(labelWidget,v) end
        toggleFonts[#toggleFonts+1]=function(newKey)
            local fresh=makeLabel({label},labelw-2*inset,row,newKey,nominal,labelPadding)
            for i=#labelWidget,1,-1 do labelWidget[i]:free();table.remove(labelWidget,i) end
            for _,v in ipairs(fresh) do table.insert(labelWidget,v) end
            if labelWidget.resetLayout then labelWidget:resetLayout() else labelWidget._size=nil end
        end
        local labelcenter=Left:new{dimen=Geom:new{w=labelw,h=row},labelWidget}
        local hgroup=H:new{HS:new{width=inset},labelcenter,HS:new{width=inset},switches,HS:new{width=inset}}
        local rowFrame=round(hgroup,0,LIGHT,0,m.radius)
        local rowPaint=rowFrame.paintTo
        rowFrame.paintTo=function(self,...)
            self.background=MenuPalette.whiteMenus() and WHITE or LIGHT
            return rowPaint(self,...)
        end
        return rowFrame
    end
    local first=toggleRow('Auto add new words',spec.auto_add,spec.set_auto_add)
    local second=toggleRow('Save context',spec.save_context,spec.set_save_context)
    local function barButton(text,w,cb,hold,trace_code)
        return control(menu,key,m,{text=text,trace_code=trace_code,w=w,h=math.max(compact and 1 or 18,row-2*barpad),font=nominal,label_padding=labelPadding,inset=math.max(minInset,math.min(px(5),math.floor(w*.04))),callback=action(cb),hold=hold and action(hold),background=LIGHT,decorative_bar=true,radius=0})
    end
    local col=barButton(spec.collection,a,spec.collection_action,nil,"collection")
    local aa=barButton('Setup',b,spec.appearance,spec.more,"appearance")
    local practice=barButton(spec.practice,c,spec.practice_action,nil,"practice")
    addFocus({col,aa,practice})
    local Line=require('ui/widget/linewidget')
    local function divider() return Line:new{dimen=Geom:new{w=sep,h=math.floor(row*.66)},background=EDGE} end
    local bar=round(TapBounds.bind(H:new{col,divider(),aa,divider(),practice},{col,aa,practice},barpad,true),barpad,LIGHT,m.border,m.radius)
    -- The panel can remain underneath Setup; resolve the preference at paint
    -- time so returning from Appearance does not require a layout rebuild.
    local barPaint=bar.paintTo
    bar.paintTo=function(self,...)
        self.background=MenuPalette.whiteMenus() and WHITE or LIGHT
        return barPaint(self,...)
    end
    local toolh=m.tile
    local iconSize=math.max(1,math.min(math.floor(toolh*.55),math.floor(band*.72),band-lean-2*m.border))
    local gridIconSize=math.max(1,math.min(math.floor(toolh*.55),math.floor(gridBand*.72),gridBand-lean-2*m.border))
    local toolFont=nominal
    local function tool(lines,ico,w,cb)
        return control(menu,key,m,{lines=lines,icon=ico,w=w,h=toolh,
            font=toolFont,label_padding=labelPadding,inset=toolInset,band_width=band,lean=lean,icon_size=iconSize,
            callback=action(cb),background=WHITE,outline=true,left=true})
    end
    local search=tool({'Search'},'search',firstw,spec.search)
    local cram=tool({'Cram'},'cram',secondw,spec.cram)
    local advance=tool({'Advance','today'},'advance',thirdw,spec.advance)
    addFocus({search,cram,advance})
    local toolsbar=H:new{search,HS:new{width=gap},cram,HS:new{width=gap},advance}
    local function tile(text,lines,ico,w,cb,enabled,label)
        if label then lines=label();text=table.concat(lines,' ') end
        local button
        local callback=action(cb)
        if label then
            -- Cycling a display option is not navigation. Keep this panel open
            -- so the newly selected label is immediately visible. Read back
            -- the real state after the original action, including failures.
            callback=function()
                if menu._fs_menu_transition or menu._fs_cycle_pending or not isTop() then return end
                menu._fs_cycle_pending=true
                UI:nextTick(function()
                    menu._fs_cycle_pending=nil
                    if menu._fs_menu_transition or not isTop() then return end
                    cb()
                    if UI:isWidgetShown(menu) and spec.alive() then
                        button:updateFloatingLabel(label())
                        UI:setDirty(menu,'ui',menu._fs_panel_refresh_rect)
                    end
                end)
            end
        end
        button=control(menu,key,m,{text=text,lines=lines,icon=ico,w=w,h=m.tile,
            outline=true,font=toolFont,label_padding=labelPadding,inset=gridInset,band_width=gridBand,lean=lean,icon_size=gridIconSize,
            callback=callback,enabled=enabled,left=true})
        return button
    end
    local function pair(left,right)
        addFocus({left,right});return H:new{left,HS:new{width=gap},right}
    end
    local r1=pair(tile('Recall mode',{'Recall','mode'},'recall',tilew,spec.recall,spec.recall_enabled,spec.recall_label),
        tile('Statistics',{'Statistics'},'stats',tilew2,spec.statistics))
    local r2=pair(tile('Review calendar',{'Review','calendar'},'calendar',tilew,spec.calendar),
        tile('Cloud sync',{'Cloud sync'},'cloud',tilew2,spec.sync))
    local r3=pair(tile('AI Define',{'AI Define'},'ai',tilew,spec.batch),
        tile('Card style',{'Card','style'},'style',tilew2,spec.style,nil,spec.style_label))
    local content=V:new{align='center',first,VS:new{width=gap},second,VS:new{width=m.major},bar,VS:new{width=gap},toolsbar,
        VS:new{width=gap},r1,VS:new{width=gap},r2,VS:new{width=gap},r3}
    -- A low-emphasis, right-aligned exit action with a native button hitbox.
    -- No border, diagonal strip, divider, extra shadow or new gesture.
    local exit_inset=math.max(1,px(1))
    local exit_size=math.max(1,math.min(px(21),m.footer-2*exit_inset,math.floor(inside*.22)))
    local exit_gap=math.max(2,px(3))
    local exit_text=Text:new{text=spec.exit_label or 'Exit',face=face(key,nominal),bold=false,italic=false,padding=0}
    local exit_text_w=exit_text:getSize().w;exit_text:free()
    local exit_w=math.min(inside,math.max(px(80),exit_size+exit_gap+2*exit_inset+exit_text_w))
    local exit=control(menu,key,m,{text=spec.exit_label or 'Exit',w=exit_w,h=m.footer,
        font=nominal,label_padding=0,icon='exit',plain_icon=true,icon_size=exit_size,icon_gap=exit_gap,
        inset=exit_inset,background=WHITE,radius=0,callback=action(spec.exit),left=false})
    content[#content+1]=VS:new{width=m.footer_gap}
    local free_w=math.max(0,inside-exit.frame:getSize().w)
    if spec.whats_new and free_w>0 then
        local label="What's new"
        local news_font=nominal
        local news_size=math.max(1,math.min(exit_size,math.floor(free_w*.14)))
        local function measureNews(n)
            local t=Text:new{text=label,face=face(key,n),bold=false,italic=false,padding=0}
            local z=t:getSize();local w,h=z.w,z.h;t:free();return w,h
        end
        local tw,th=measureNews(news_font)
        while news_font>1 and (tw+news_size+exit_gap+2*exit_inset>free_w or th>m.footer-2*exit_inset) do
            news_font=news_font-1;tw,th=measureNews(news_font)
        end
        local news_w=math.min(free_w,tw+news_size+exit_gap+2*exit_inset)
        local news=control(menu,key,m,{text=label,w=news_w,h=m.footer,font=news_font,
            label_padding=0,icon='info',plain_icon=true,icon_size=news_size,icon_gap=exit_gap,
            inset=exit_inset,background=WHITE,radius=0,callback=action(spec.whats_new),left=true})
        addFocus({news,exit})
        content[#content+1]=H:new{news,HS:new{width=math.max(0,free_w-news.frame:getSize().w)},exit}
    else
        addFocus({exit})
        content[#content+1]=H:new{HS:new{width=free_w},exit}
    end
    local panel=round(content,m.pad,WHITE,m.border,m.radius+px(3),m.footer_pad)
    local measured=panel:getSize()
    if (measured.h>centered_h or measured.w>centered_w) and retry<12 and (nominal>1 or chromeScale>.15) then
        -- Account for native widget sizing differences using the measured
        -- complete frame, rather than switching to a scrolling viewport.
        local overflow=math.max(0,measured.h-centered_h)
        panel:free()
        for i=#menu.layout,focus_start+1,-1 do menu.layout[i]=nil end
        if measured.w>centered_w or nominal<=1 then
            return M.build(menu,size,safe,spec,fit_height,nominal,chromeScale*.6,retry+1)
        end
        return M.build(menu,size,safe,spec,math.max(1,fit_height-overflow-2),math.max(1,nominal-1),density,retry+1)
    end
    menu._fs_menu_metrics=m
    local revision=spec.revision and spec.revision()
    local nativePaint=panel.paintTo
    panel.paintTo=function(self,...)
        if spec.revision and spec.snapshot and spec.alive() then
            local now=spec.revision()
            if now~=revision then
                local fresh=spec.snapshot()
                revision=now
                -- Legacy font implementations can still follow their own font choice.
                -- Native UI typography is read again when the menu is reopened.
                local newKey=systemFont()
                if newKey~=key then
                    local newToolFont=nominal
                    for i,buttons in ipairs(menu.layout) do
                        for _,button in ipairs(buttons) do
                            button:updateFloatingLabel(nil,newKey,i>=4 and i<=7 and newToolFont or nil)
                        end
                    end
                    for _,apply in ipairs(toggleFonts) do apply(newKey) end
                    key=newKey
                end
                col:updateFloatingLabel({fresh.collection})
                practice:updateFloatingLabel({fresh.practice})
                local recall=menu.layout[5][1]
                recall.enabled=fresh.recall_enabled
                if fresh.recall_label then recall:updateFloatingLabel(fresh.recall_label()) end
                if fresh.style_label then menu.layout[7][2]:updateFloatingLabel(fresh.style_label()) end
            end
        end
        return nativePaint(self,...)
    end
    local visible,crop=panel,nil
    -- No scrolling viewport: all menu controls stay visible together.
    -- Full-screen root with an absolute paint origin. The UI manager or a
    -- retained parent may pass a nonzero origin; it must never move this
    -- private top-level popup. Center the actual visible frame/viewport,
    -- not a nominal height, the card rectangle or the review controls.
    local out=Center:new{dimen=Geom:new{x=0,y=0,w=size.w,h=size.h},visible}
    function out:paintTo(bb, x, y)
        local z=visible:getSize()
        self.dimen.x,self.dimen.y=0,0
        local target_x,target_y=math.floor((size.w-z.w)/2),math.floor((size.h-z.h)/2)
        visible:paintTo(bb,target_x,target_y)
        -- The layout root is fullscreen, but only the visible panel paints.
        -- Snapshot its exact rectangle; the review visibility bridge separately
        -- invalidates card/footer regions when their paint policy changes.
        -- A missing rectangle before the first paint keeps the native fallback.
        menu._fs_panel_refresh_rect=Geom:new{x=target_x,y=target_y,w=z.w,h=z.h}
        -- Opt-in evidence from the *painted* native widget, not just a
        -- predicted layout. One entry per instance/geometry change. Never
        -- change placement or refresh policy based on the diagnostic.
        local diag=package.loaded.flipside_diagnostics
        if diag and diag.traceEnabled and diag.traceEnabled() and diag.trace then
            pcall(function()
                local d=visible.dimen
                local sw,sh=Screen:getWidth(),Screen:getHeight()
                local measured=d and type(d.x)=='number' and type(d.y)=='number'
                    and type(d.w)=='number' and type(d.h)=='number'
                local fields={screen_w=sw,screen_h=sh,layout_w=size.w,layout_h=size.h,
                    target_x=target_x,target_y=target_y,measured=not not measured,
                    cropped=crop~=nil}
                if measured then
                    fields.x,fields.y,fields.w,fields.h=d.x,d.y,d.w,d.h
                    fields.top_gap,fields.bottom_gap=d.y,sh-d.y-d.h
                    fields.left_gap,fields.right_gap=d.x,sw-d.x-d.w
                    fields.ok=math.abs(fields.top_gap-fields.bottom_gap)<=1
                        and math.abs(fields.left_gap-fields.right_gap)<=1
                end
                local signature=table.concat({sw,sh,size.w,size.h,target_x,target_y,
                    fields.x or '-',fields.y or '-',fields.w or '-',fields.h or '-'},':')
                if self._fs_last_center_trace~=signature then
                    if diag.trace('main_menu_geometry',fields) then
                        self._fs_last_center_trace=signature
                    end
                end
            end)
        end
    end
    return out,visible,crop
end
return M
