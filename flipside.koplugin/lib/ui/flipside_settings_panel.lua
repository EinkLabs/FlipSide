-- Settings (Aa) landing page and compact category panels. Native button input with local e-ink drawing.
local M={}
-- Independent palette preference. No typography, geometry or refresh changes.
local WHITE_MENUS_SETTING='flipside_white_menus'
function M.whiteMenus()
    local cfg=rawget(_G,'G_reader_settings')
    return cfg and type(cfg.readSetting)=='function' and cfg:readSetting(WHITE_MENUS_SETTING)==true or false
end
function M.setWhiteMenus(enabled)
    local cfg=rawget(_G,'G_reader_settings')
    if not cfg then return false end
    cfg:saveSetting(WHITE_MENUS_SETTING,enabled==true);cfg:flush()
    return true
end
-- Independent review/Setup menu size: 5 is the untouched original geometry.
local MENU_SIZE_SETTING='flipside_main_menu_size'
local function clampMenuSize(value)
    return math.max(1,math.min(5,math.floor(tonumber(value) or 5)))
end
function M.menuSize()
    local cfg=rawget(_G,'G_reader_settings')
    return clampMenuSize(cfg and cfg:readSetting(MENU_SIZE_SETTING))
end
function M.setMenuSize(value)
    local cfg=rawget(_G,'G_reader_settings')
    if not cfg then return false end
    cfg:saveSetting(MENU_SIZE_SETTING,clampMenuSize(value));cfg:flush()
    return true
end
-- Compact panels inherit the main menu's width steps, with a stronger
-- vertical reduction. Never enlarge a panel or rewrite the UI font setting.
function M.menuFactors(level)
    local step=5-clampMenuSize(level or M.menuSize())
    return 1-.04*step,1-.07*step
end
function M.compactMetrics(m,level)
    local sx,sy=M.menuFactors(level)
    if sx==1 then return m end
    local function shrink(n,f,minimum)
        return math.min(n,math.max(minimum,math.floor(n*f)))
    end
    local w=shrink(m.w,sx,1)
    local pad=shrink(m.pad,sy,1)
    local gap=shrink(m.gap,sy,1)
    local row=shrink(m.row,sy,20)
    local head=shrink(m.head,sy,20)
    return {w=w,inside=w-2*(pad+m.b),b=m.b,pad=pad,gap=gap,
        head=head,row=row,r=math.max(m.b,math.min(m.r,math.floor(row/4)))}
end
M.categories={
    {id='appearance',title='Appearance',subtitle='Fonts, layout & colors',icon='appearance'},
    {id='meanings',title='Meanings & AI',subtitle='Meaning popup, saved meanings & AI',icon='floating-ai'},
    {id='library',title='Library management',subtitle='Import from Vocabulary Builder',icon='settings-library'},
    {id='sync',title='Sync',subtitle='Cloud synchronization settings',icon='settings-sync'},
}
local groups={appearance={'sentence_choose_font','ui_delta','ui_reset','menu_size_delta','white_menus','white_cards'},
    meanings={'toggle_meaning_popup','open_saved_meanings','open_ai_settings'},
    library={'import_official_vocabulary'},
    sync={'open_sync_settings'}}
function M.items(category,items)
    local result={}
    for _,key in ipairs(assert(groups[category],'unknown Settings category')) do
        for _,item in ipairs(items) do if item[key] then result[#result+1]=item end end
    end
    return result
end
function M.title(id)
    for _,c in ipairs(M.categories) do if c.id==id then return c.title end end
end
function M.metrics(sw,sh,bounds,scale,count,category)
    local w=math.max(1,math.floor(math.min(sw*.94,bounds.w)))
    local b=math.max(1,scale(1));local pad=math.max(3,math.min(scale(9),math.floor(w*.025)))
    local gap=math.max(2,math.min(scale(9),math.floor(w*.018)))
    local inside=w-2*(pad+b)
    local head=math.max(20,math.min(scale(36),math.floor(bounds.h*.075)))
    count=count or #M.categories
    if category then head=math.max(20,math.min(scale(58),math.floor(bounds.h*.20))) end
    local row=math.max(20,math.min(math.floor(inside*(category and .135 or .205)),math.floor((bounds.h-2*(pad+b)-head-(count+1)*gap-b)/count)))
    return {w=w,inside=inside,b=b,pad=pad,gap=gap,head=head,row=row,r=math.max(b,math.min(scale(9),math.floor(row/4)))}
end
local function open(owner,select,category,items,onSelect,onBack)
    local Device=require('device');local Screen=Device.screen
    local UI=require('ui/uimanager');local BB=require('ffi/blitbuffer');local Font=require('ui/font')
    local Input=require('ui/widget/container/inputcontainer');local Button=require('ui/widget/button')
    local Text=require('ui/widget/textwidget');local Icon=require('ui/widget/iconwidget')
    local Frame=require('ui/widget/container/framecontainer');local Center=require('ui/widget/container/centercontainer')
    local V=require('ui/widget/verticalgroup')
    local VS=require('ui/widget/verticalspan');local Line=require('ui/widget/linewidget')
    local Geom=require('ui/geometry');local Gesture=require('ui/gesturerange')
    local Smooth=require('flipside_ai_smooth_frame');local Typography=require('flipside_ai_batch_typography');local key=Typography.name()
    local nominal=Typography.SIZE or 17
    local root=require("lib.core.flipside_loader").root()
    local function px(n) return math.max(1,Screen:scaleBySize(n)) end
    local size=Screen:getSize();local safe=require('flipside_mainmenu_style').menuSafeBounds(size)
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    local fit=kindle and require('flipside_review_popup_position').centeredBounds(size,safe) or safe
    local m=M.metrics(size.w,size.h,fit,px,category and #items or nil,category)
    -- The two extra Appearance rows must fit even on a shallow screen.
    -- Compress only this panel's spacing when the original chrome overflows.
    if category=='appearance' and #items>5 then
        local function panelHeight(z)
            return 2*(z.pad+z.b)+z.head+(#items+1)*z.gap+z.b+#items*z.row
        end
        local density=1
        while panelHeight(m)>fit.h and density>.15 do
            density=density*.75
            m=M.metrics(size.w,size.h,fit,function(n) return math.max(1,math.floor(px(n)*density+.5)) end,#items,category)
        end
    end
    if kindle then
        -- Rows were capped by a fixed chrome height even if the screen had
        -- room. Reserve the measured line height before capping the font.
        local probe=Text:new{text='Ag',face=Typography.face and Typography.face(nominal) or Font:getFace(key,nominal),bold=false,italic=false}
        local lh=probe:getSize().h;probe:free()
        local count=category and #items or #M.categories
        count=math.max(1,count)
        local budget=fit.h-2*(m.pad+m.b)-(count+1)*m.gap-m.b
        local wantedHead=math.max(m.head,category and math.ceil(lh/.44)+px(4) or lh+2*px(5))
        local wantedRow=math.max(m.row,category and 2*lh+2*px(6) or math.ceil(lh/.49)+2*px(5))
        -- Preserve the original proportions when space is sufficient;
        -- never let larger typography expand beyond the usable screen.
        local extra=math.max(0,budget-m.head-count*m.row)
        local grow=math.min(extra,math.max(0,wantedHead-m.head))
        m.head=m.head+grow;extra=extra-grow
        m.row=m.row+math.min(math.max(0,wantedRow-m.row),math.floor(extra/count))
        m.r=math.max(m.b,math.min(px(9),math.floor(m.row/4)))
    end
    local level=M.menuSize()
    m=M.compactMetrics(m,level)
    if level<5 then
        local nativePx=px
        local _,sy=M.menuFactors(level)
        px=function(n) return math.max(1,math.floor(nativePx(n)*sy+.5)) end
    end
    local WHITE,BLACK,EDGE,BAND=BB.COLOR_WHITE,BB.COLOR_BLACK,BB.Color8(120),BB.Color8(232)
    local dialog,panel,closing
    local Popup=require('flipside_popup_dismiss')
    local function isTop() return Popup.isTop(UI,dialog) end
    local function alive() return UI:isWidgetShown(owner) and not owner._closing and not owner._sleep_paused and not Device.screen_saver_mode end
    local function close(id,outside)
        if closing then return end
        closing=true;UI:close(dialog)
        if id then UI:nextTick(function() if alive() then select(id) end end)
        elseif not outside and category and onBack then UI:nextTick(function() if alive() then onBack() end end) end
    end
    local function face(n)
        local ok,f=pcall(Font.getFace,Font,key,n);return ok and f or Font:getFace('cfont',n)
    end
    local function fitted(str,w,h,n,bold,color,singleLine)
        for sz=n,7,-1 do
            local t=Text:new{text=str,face=face(sz),bold=false,italic=false,fgcolor=color,max_width=sz==7 and math.max(1,w) or nil}
            local z=t:getSize()
            if (z.w<=w and z.h<=h) or sz==7 then return t end
            t:free()
            if not singleLine and kindle and w>0 and h>0 and sz>7 then
                local Box=require('ui/widget/textboxwidget')
                local wrapped=Box:new{text=str,width=w,face=face(sz),bold=false,italic=false,
                    fgcolor=color,bgcolor=WHITE,alignment='left',justified=false,line_height=.10}
                local measured=wrapped:getSize()
                if measured.w<=w and measured.h<=h then return wrapped end
                wrapped:free()
            end
        end
    end
    local function textpaint(t,bb,x,y,w,h,center)
        local z=t:getSize();t:paintTo(bb,x+(center and math.max(0,math.floor((w-z.w)/2)) or 0),y+math.max(0,math.floor((h-z.h)/2)))
    end
    local buttons={}
    local function button(w,h,title,cb,category)
        local b=Button:new{text=title,width=w,height=h,padding_h=0,padding_v=0,bordersize=0,radius=0,
            text_font_face=key,text_font_size=nominal,text_font_bold=false,avoid_text_truncation=false,callback=cb,_vocab_no_feedback=true}
        buttons[#buttons+1]=b
        local f=b.frame;local z=f:getSize();w,h=z.w,z.h
        local band=category and math.floor(w*.21) or 0
        local lean=math.max(2,math.floor(h*.26));local inset=math.max(3,px(5))
        local lx=band+inset;local lw=category and math.max(1,w-lx-3*inset-px(9)) or w-2*inset
        local titleh=category and math.floor((h-2*inset)*.51) or h-2*inset
        local subh=category and h-titleh-2*inset or 0
        local label=fitted(title,lw,titleh,nominal,true,BLACK)
        local sub=category and fitted(category.subtitle,lw,math.max(1,subh),nominal,false,BB.Color8(80))
        local icon,aa,chevron
        if category then
            local d=math.max(1,math.min(math.floor(h*.56),math.floor((band-lean/2)*.72)))
            if category.icon=='appearance' then aa=fitted('Aa',math.max(1,band-lean-2*m.b-2),math.max(1,h-2*m.b),28,true,BLACK,true)
            else icon=Icon:new{file=root..'assets/icons/'..category.icon..'.svg',width=d,height=d,alpha=true} end
            chevron=fitted('›',px(18),math.max(1,h-2*m.b),26,true,BLACK,true)
        end
        local native,native_free=f.paintTo,f.free
        f.paintTo=function(self,bb,x,y)
            native(self,bb,x,y)
            Smooth.paint(bb,x,y,w,h,m.b,m.r,WHITE,EDGE)
            if category then
                local bandColor=M.whiteMenus() and WHITE or BAND
                for yy=m.b,h-m.b-1 do
                    local cy=math.min(yy,h-1-yy);local corner=0
                    if cy<m.r then corner=math.ceil(m.r-math.sqrt(math.max(0,m.r*m.r-(m.r-cy)^2))) end
                    local start=m.b+corner;local last=math.floor(band-lean*yy/math.max(1,h-1))
                    if last>start then bb:paintRect(x+start,y+yy,last-start,1,bandColor) end
                end
                local cx=math.floor((band-lean/2)/2)
                if icon then local s=icon:getSize();icon:paintTo(bb,x+cx-math.floor(s.w/2),y+math.floor((h-s.h)/2)) end
                if aa then local s=aa:getSize();textpaint(aa,bb,x+cx-math.floor(s.w/2),y,s.w,h,true) end
                textpaint(label,bb,x+lx,y+inset,lw,titleh,false)
                textpaint(sub,bb,x+lx,y+inset+titleh,lw,subh,false)
                local cz=chevron:getSize();textpaint(chevron,bb,x+w-math.max(inset,m.r+m.b)-cz.w,y+m.b,cz.w,h-2*m.b,true)
            else textpaint(label,bb,x+inset,y,w-2*inset,h,true) end
        end
        if native_free then f.free=function(self,...)
            for _,v in ipairs({label,sub or false,icon or false,aa or false,chevron or false}) do if v then v:free() end end
            return native_free(self,...)
        end end
        b.onTapSelectButton=function() if not closing and alive() and isTop() then cb() end;return true end
        return b
    end
    local function categoryRow(item,index)
        local iconmap={white_menus='settings-menu-background',white_cards='settings-card-background',sentence_choose_font='aa',ui_reset='settings-reset',toggle_meaning_popup='floating-recall',open_saved_meanings='settings-bookmark',open_ai_settings='settings-chip',import_official_vocabulary='settings-import',open_sync_settings='settings-gear'}
        local delta=item.ui_delta or item.menu_size_delta
        local iconname=delta and (delta<0 and 'settings-minus' or 'settings-plus')
        if item.menu_size_delta then
            iconname=item.menu_size_delta<0 and 'settings-menu-shrink' or 'settings-menu-grow'
        end
        for k,v in pairs(iconmap) do if item[k] then iconname=v;break end end
        local b=Button:new{text=item.text,width=m.inside,height=m.row,padding_h=0,padding_v=0,bordersize=0,radius=0,text_font_face=key,text_font_size=nominal,text_font_bold=false,avoid_text_truncation=false,_vocab_no_feedback=true}
        buttons[#buttons+1]=b
        local f=b.frame;local z=f:getSize();local w,h=z.w,z.h
        local inset=math.max(3,math.min(px(6),math.floor(h*.12)))
        local band=math.floor(w*.16);local lean=math.max(2,math.floor(h*.26));local cx=math.floor((band-lean/2)/2)
        local d=math.max(1,math.min(math.floor(h*.58),math.floor((band-lean/2)*.72)))
        local icon=iconname and iconname~='aa' and Icon:new{file=root..'assets/icons/'..iconname..'.svg',width=d,height=d,alpha=true}
        local aa=iconname=='aa' and fitted('Aa',math.max(1,band-lean-2*m.b-2),math.max(1,h-2*m.b),22,true,BLACK,true)
        -- Keep the arrow entirely inside the straight interior, away from the rounded outline.
        local arrow=fitted('›',px(18),math.max(1,h-2*m.b),23,true,BLACK,true)
        local ax=w-math.max(inset,m.r+m.b)-arrow:getSize().w;local lx=band+inset;local tw=math.max(1,ax-lx-inset)
        local label,value,vw,stacked
        function b:refreshItem(it)
            if label then label:free() end;if value then value:free() end
            value=nil;vw=0;stacked=false
            local val=it.mandatory and tostring(it.mandatory)
            if val then
                value=fitted(val,math.max(1,math.floor(tw*.36)),h-2*inset,nominal,false,BB.Color8(65));vw=value:getSize().w+inset
                -- If both labels cannot fit side by side at normal size, give
                -- them separate lines rather than squeezing the title.
                local probe=Text:new{text=it.text,face=face(nominal),bold=false,italic=false}
                stacked=probe:getSize().w+vw>tw and h>=2*probe:getSize().h+2
                probe:free()
                if stacked then value:free();value=fitted(val,tw,math.floor((h-2)/2),nominal,false,BB.Color8(65));vw=0 end
            end
            label=fitted(it.text,math.max(1,tw-vw),stacked and math.floor((h-2)/2) or h-2*inset,nominal,true,BLACK)
        end
        b:refreshItem(item)
        local native,native_free=f.paintTo,f.free
        f.paintTo=function(self,bb,x,y)
            native(self,bb,x,y);Smooth.paint(bb,x,y,w,h,m.b,m.r,WHITE,EDGE)
            local bandColor=M.whiteMenus() and WHITE or BAND
            for yy=m.b,h-m.b-1 do
                local cy=math.min(yy,h-1-yy);local corner=0
                if cy<m.r then corner=math.ceil(m.r-math.sqrt(math.max(0,m.r*m.r-(m.r-cy)^2))) end
                local start=m.b+corner;local last=math.floor(band-lean*yy/math.max(1,h-1))
                if last>start then bb:paintRect(x+start,y+yy,last-start,1,bandColor) end
            end
            if icon then local zz=icon:getSize();icon:paintTo(bb,x+cx-math.floor(zz.w/2),y+math.floor((h-zz.h)/2)) end
            if aa then textpaint(aa,bb,x+cx-math.floor(aa:getSize().w/2),y,aa:getSize().w,h,true) end
            if stacked then
                textpaint(label,bb,x+lx,y,tw,math.floor(h/2),false)
                textpaint(value,bb,x+lx,y+math.floor(h/2),tw,math.ceil(h/2),false)
            else
                textpaint(label,bb,x+lx,y,tw-vw,h,false)
                if value then textpaint(value,bb,x+ax-inset-value:getSize().w,y,value:getSize().w,h,false) end
            end
            textpaint(arrow,bb,x+ax,y+m.b,arrow:getSize().w,h-2*m.b,true)
        end
        f.free=function(self,...)
            for _,v in ipairs({label or false,value or false,icon or false,aa or false,arrow}) do if v then v:free() end end
            label,value,icon,aa=nil,nil,nil,nil
            return native_free and native_free(self,...) or nil
        end
        b.onTapSelectButton=function()
            if not closing and alive() and isTop() and not dialog._fs_selecting and not dialog._fs_child_pending then
                dialog._fs_selecting=true
                local ok,err=pcall(onSelect,dialog,dialog.item_table[index]);dialog._fs_selecting=nil
                if not ok then error(err,0) end
                if UI:isWidgetShown(dialog) then UI:setDirty(isTop() and dialog or 'all','ui') end
            end
            return true
        end
        return b
    end
    local content=V:new{align='center'}
    local cdata
    if category then for _,c in ipairs(M.categories) do if c.id==category then cdata=c;break end end end
    if cdata then
        local H=require('ui/widget/horizontalgroup');local HS=require('ui/widget/horizontalspan')
        local iw=math.floor(m.inside*.18);local gap=math.max(2,px(6));local tw=m.inside-iw-gap*2-m.b
        local title=fitted(cdata.title,tw,math.floor(m.head*.56),nominal,true,BLACK)
        local sub=fitted(cdata.subtitle,tw,math.floor(m.head*.44),nominal,false,BB.Color8(65))
        local d=math.max(1,math.min(math.floor(m.head*.74),math.floor(iw*.75)))
        local ic=cdata.icon=='appearance' and fitted('Aa',iw,m.head,28,true,BLACK,true) or Icon:new{file=root..'assets/icons/'..cdata.icon..'.svg',width=d,height=d,alpha=true}
        content[#content+1]=H:new{align='center',Center:new{dimen=Geom:new{w=iw,h=m.head},ic},HS:new{width=gap},Line:new{dimen=Geom:new{w=m.b,h=m.head},background=EDGE},HS:new{width=gap},Center:new{dimen=Geom:new{w=tw,h=m.head},V:new{align='left',title,sub}}}
    else
        local title=fitted('Setup',m.inside,m.head,nominal,true,BLACK)
        content[#content+1]=Center:new{dimen=Geom:new{w=m.inside,h=m.head},title}
    end
    content[#content+1]=VS:new{width=m.gap}
    content[#content+1]=Line:new{dimen=Geom:new{w=m.inside,h=m.b},background=EDGE}
    if category then
        for i,it in ipairs(items) do
            content[#content+1]=VS:new{width=m.gap}
            content[#content+1]=categoryRow(it,i)
        end
    else
        for _,c in ipairs(M.categories) do
            local id=c.id
            content[#content+1]=VS:new{width=m.gap}
            content[#content+1]=button(m.inside,m.row,c.title,function()close(id)end,c)
        end
    end
    panel=Smooth.attach(Frame:new{content,padding=m.pad,margin=0,bordersize=m.b,radius=m.r+px(3),background=WHITE,color=EDGE})
    local z=panel:getSize();local top=math.max(safe.y,math.min(math.floor((size.h-z.h)/2),safe.y+math.max(0,safe.h-z.h)))
    local rect=Geom:new{x=math.floor((size.w-z.w)/2),y=top,w=z.w,h=z.h}
    dialog=Input:new{modal=true,_vocab_no_flash_surface=true,V:new{align='center',VS:new{width=top},Center:new{dimen=Geom:new{w=size.w,h=z.h},panel},VS:new{width=math.max(0,size.h-top-z.h)}}}
    dialog.ges_events={TapOutsideSettings={Gesture:new{ges='tap',range=Geom:new{x=0,y=0,w=size.w,h=size.h}}}}
    dialog.onTapOutsideSettings=function(_,_,ges)
        local p=ges and ges.pos;local r=panel.dimen or rect
        if not isTop() then return true end
        if p and (p.x<r.x or p.x>=r.x+r.w or p.y<r.y or p.y>=r.y+r.h) then return require("flipside_popup_dismiss").dismiss(UI,dialog,function() close(nil,true) end) end
        return false
    end
    if Device.hasKeys and Device:hasKeys() then dialog.key_events={CloseSettings={{Device.input.group.Back}}};dialog.onCloseSettings=function()if isTop() then close() end;return true end end
    dialog.onShow=function(self) UI:setDirty(self,'ui') end
    dialog.onCloseWidget=function() closing=true;if owner._fs_settings_category==dialog then owner._fs_settings_category=nil end;UI:setDirty(nil,'ui') end
    for _,b in ipairs(buttons) do b.show_parent=dialog end
    require("flipside_popup_dismiss").mark(dialog,function() close(nil,true) end)
    dialog._fs_settings_panel=panel;dialog._fs_settings_buttons=buttons
    if category then
        dialog.title=M.title(category);dialog.item_table=items;dialog.page=1
        dialog.onMenuSelect=onSelect
        function dialog:updateItems()
            if closing then return end
            for i,b in ipairs(buttons) do b:refreshItem(self.item_table[i]) end
            -- The label widgets changed; refresh-only would display stale pixels.
            -- A covered panel is repainted by its existing return path.
            if alive() and UI:isWidgetShown(self) and isTop() then
                UI:setDirty(self,'ui',panel.dimen or rect)
            end
        end
        owner._fs_settings_category=dialog
    end
    -- A native child closes normally; only the private retained panel's
    -- paint is suppressed. The same rule also protects the landing page.
    local paint=dialog.paintTo
    if paint then
        dialog._fs_retained_panel=true
        dialog.paintTo=function(self,...)
            if not isTop() then self._fs_hidden_for_child=true;return end
            local hidden=self._fs_hidden_for_child;self._fs_hidden_for_child=nil
            local result=paint(self,...)
            if hidden then UI:setDirty(nil,'ui',panel.dimen or rect) end
            return result
        end
    end
    UI:show(dialog)
    return category and dialog or true
end
function M.open(owner,select) return open(owner,select) end
function M.openCategory(owner,category,items,onSelect,onBack) return open(owner,nil,category,items,onSelect,onBack) end
return M
