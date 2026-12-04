-- FlipSide-only default list popup. Custom tile panels, review cards, calendar,
-- statistics and native KOReader dialogs are not restyled globally.
local M = {}
function M.metrics(sw, sh, scale, count, hasBack, lineHeight)
    local px = function(n) return math.max(1, scale(n)) end
    local border, rule = px(2), px(1)
    local width = math.floor(sw * .92)
    local pad = math.max(3, math.min(px(8), math.floor(width*.035)))
    local maxh = math.floor(sh*.86)
    local head = math.min(px(43), math.floor(maxh*.18))
    local row = math.min(px(43), math.floor(maxh*.20))
    if lineHeight then
        local inset=math.max(2,math.min(px(7),math.floor((width-2*(pad+border))*.035)))
        local wanted=lineHeight+2*inset
        head=math.min(math.floor(maxh*.22),math.max(head,wanted))
        row=math.min(math.floor(maxh*.23),math.max(row,wanted))
    end
    local pager = math.min(math.max(px(35),lineHeight or 0), row)
    local budget = maxh - 2*(border+pad) - head - rule - (hasBack and row+rule or 0)
    local n = math.max(1, math.min(8, math.floor((budget+rule)/(row+rule))))
    if count > n then n = math.max(1,math.min(8,math.floor((budget-pager)/(row+rule)))) end
    return {w=width-2*(pad+border),pad=pad,border=border,rule=rule,head=head,row=row,pager=pager,
        rows=n,pages=math.max(1,math.ceil(count/n)),maxh=maxh}
end
function M.new(opts)
    local Device=require('device'); local Screen=Device.screen
    local UI=require('ui/uimanager'); local BB=require('ffi/blitbuffer'); local Font=require('ui/font')
    local Input=require('ui/widget/container/inputcontainer'); local Button=require('ui/widget/button')
    local Text=require('ui/widget/textwidget'); local Box=require('ui/widget/textboxwidget')
    local Frame=require('ui/widget/container/framecontainer'); local Center=require('ui/widget/container/centercontainer')
    local V=require('ui/widget/verticalgroup'); local H=require('ui/widget/horizontalgroup')
    local Line=require('ui/widget/linewidget'); local Geom=require('ui/geometry'); local Gesture=require('ui/gesturerange')
    local Smooth=require('flipside_ai_smooth_frame')
    local Typography=require('flipside_ai_batch_typography')
    local key=Typography.name()
    local nominal=Typography.SIZE or 17
    local WHITE,BLACK,GRAY=BB.COLOR_WHITE,BB.COLOR_BLACK,BB.COLOR_DARK_GRAY
    local Popup=require("flipside_popup_dismiss")
    local d=Input:new{modal=true, _vocab_no_flash_surface=true, _fs_standard_menu=true, _fs_retained_panel=true}
    d.title=opts.title or ''; d.item_table=opts.item_table or {}; d.page=opts.page or 1
    d.onMenuSelect=opts.onMenuSelect or function() return true end
    d.onMenuHold=opts.onMenuHold
    -- Only the Aa settings factory opts into the dedicated Back row.
    -- Other menus retain their original items, layout and pagination.
    local aaBack=opts.aa_back == true
    local palette=opts.setup_menu_size and require('flipside_settings_panel')
    local sx,sy=1,1
    if palette then sx,sy=palette.menuFactors() end
    local circularSwipe=opts.circular_swipe_pager == true
    local panel, rect, closed, selecting, pagerRect, pagerThird, pagePending
    local backAction
    local function nativePx(n) return math.max(1,Screen:scaleBySize(n)) end
    local function px(n)
        if sy==1 then return nativePx(n) end
        return math.max(1,math.floor(nativePx(n)*sy+.5))
    end
    local function face(n)
        local ok,f=pcall(Font.getFace,Font,key,n); return ok and f or Font:getFace('cfont',n)
    end
    local function top() return Popup.isTop(UI,d) end
    local function txt(s,w,h,n,bold,color,align)
        s=tostring(s or ''); w=math.max(1,w); h=math.max(1,h)
        local t=Text:new{text=s,face=face(n),bold=false,italic=false,fgcolor=color}
        local z=t:getSize()
        if z.w<=w and z.h<=h then return t end
        t:free()
        for k=n,10,-1 do
            local b=Box:new{text=s,width=w,face=face(k),bold=false,italic=false,fgcolor=color,
                bgcolor=WHITE,alignment=align or 'left',justified=false,line_height=.10}
            if b:getSize().h<=h then return b end
            b:free()
        end
        return Text:new{text=s,face=face(10),bold=false,italic=false,fgcolor=color,max_width=w}
    end
    local function rule(w,h) return Line:new{dimen=Geom:new{w=w,h=h},background=GRAY} end
    local function cell(label,value,w,h,action,hold,enabled,align,n)
        local b=Button:new{text=tostring(label or ''),width=w,height=h,padding_h=0,padding_v=0,
            bordersize=0,radius=0,text_font_face=key,text_font_size=n or nominal,text_font_bold=false,
            callback=action,hold_callback=hold,enabled=enabled~=false,show_parent=d,_vocab_no_feedback=true}
        local f=b.frame; local z=f:getSize(); w,h=z.w,z.h
        local inset=math.max(2,math.min(px(7),math.floor(w*.035)))
        local avail=math.max(1,w-2*inset);local vw=0; local right
        if value~=nil and tostring(value)~='' then
            local v=Text:new{text=tostring(value),face=face(nominal),bold=false}
            vw=math.min(math.floor(avail*.46),v:getSize().w+inset);v:free()
            right=txt(value,vw-inset,h-2*inset,nominal,false,BLACK,'right')
        end
        local left=txt(label,avail-vw,h-2*inset,n or nominal,false,enabled==false and GRAY or BLACK,align)
        local function draw(t,bb,x,y,ww,hh,a)
            local s=t:getSize(); local offset=a=='right' and math.max(0,ww-s.w) or (a=='center' and math.max(0,math.floor((ww-s.w)/2)) or 0)
            t:paintTo(bb,x+offset,y+math.max(0,math.floor((hh-s.h)/2)))
        end
        local native,nativeFree=f.paintTo,f.free
        f.paintTo=function(self,bb,x,y)
            native(self,bb,x,y);bb:paintRect(x,y,w,h,WHITE)
            if left then draw(left,bb,x+inset,y,avail-vw,h,align) end
            if right then draw(right,bb,x+inset+avail-vw+inset,y,vw-inset,h,'right') end
        end
        f.free=function(self,...)
            if left then left:free();left=nil end
            if right then right:free();right=nil end
            if nativeFree then return nativeFree(self,...) end
        end
        b.onTapSelectButton=function() if b.enabled~=false and action then action() end;return true end
        return b
    end
    local function run(item,hold,ges)
        if closed or selecting or not top() then return true end
        if item.select_enabled==false or item.enabled==false or (type(item.select_enabled_func)=='function' and not item.select_enabled_func()) then return true end
        local cb=hold and d.onMenuHold or d.onMenuSelect
        if not cb then return true end
        selecting=true
        local ok,result=pcall(cb,d,item,ges)
        selecting=false
        if not ok then error(result,0) end
        return result
    end
    -- Request a repaint of the widgets, not just a framebuffer refresh.
    local function repaint() UI:setDirty('all','ui') end
    local function pageTarget(page,pages,delta)
        if circularSwipe then return (page-1+delta)%pages+1 end
        return math.max(1,math.min(pages,page+delta))
    end
    local function requestPage(delta)
        if closed or pagePending or not top() then return true end
        local target=pageTarget(d.page,d.pages,delta)
        if target==d.page then return true end
        pagePending=true
        UI:nextTick(function()
            pagePending=false
            if not closed and UI:isWidgetShown(d) and top() then d:changePage(delta) end
        end)
        return true
    end
    function d:updateItems()
        if closed then return end
        key=Typography.name();nominal=Typography.SIZE or 17
        local s=Screen:getSize()
        local entries,existing={},nil
        if aaBack then
            for _,item in ipairs(self.item_table) do
                if item.text=='Back' or item.text=='‹  Back' or item.text=='‹ Back' then existing=existing or item
                else entries[#entries+1]=item end
            end
        else
            entries=self.item_table
        end
        local hasBack=aaBack
        local probe=Text:new{text='Ag',face=face(nominal),bold=false,italic=false}
        local lineHeight=probe:getSize().h;probe:free()
        local m=M.metrics(s.w,s.h,nativePx,#entries,hasBack,lineHeight)
        if sx<1 then
            local function shrink(n,f,minimum)
                return math.min(n,math.max(minimum,math.floor(n*f)))
            end
            local total=m.w+2*(m.pad+m.border)
            m.pad=shrink(m.pad,sy,1)
            m.w=math.max(1,math.floor(total*sx)-2*(m.pad+m.border))
            m.head=shrink(m.head,sy,20)
            m.row=shrink(m.row,sy,20)
            m.pager=shrink(m.pager,sy,20)
        end
        self.page=math.max(1,math.min(tonumber(self.page) or 1,m.pages));self.pages=m.pages;self.page_num=m.pages;self.perpage=m.rows
        local content=V:new{align='center'}
        local title=txt(self.title,m.w-px(5),m.head,nominal,false,BLACK)
        -- Keep the same left-aligned heading and simple rules as Definition type.
        local HS=require('ui/widget/horizontalspan');local tw=math.min(title:getSize().w,m.w-px(5))
        content[#content+1]=H:new{align='center',HS:new{width=px(5)},
            Center:new{dimen=Geom:new{w=tw,h=m.head},title},HS:new{width=math.max(0,m.w-tw-px(5))}}
        content[#content+1]=rule(m.w,m.rule)
        self._fs_back_button=nil
        backAction=nil
        if hasBack then
            local function back()
                local diag=package.loaded.flipside_diagnostics
                if type(diag)=="table" and diag.trace then pcall(diag.trace,"back") end
                if closed or selecting or not top() then return true end
                if existing then return run(existing,false) end
                self:onClose()
                if opts.on_back then opts.on_back() end
                return true
            end
            backAction=back
            self._fs_back_button=cell('‹  Back',nil,m.w,m.row,back,nil,true,'left')
            content[#content+1]=self._fs_back_button
            content[#content+1]=rule(m.w,m.rule)
        end
        self._fs_rows={}; self._fs_pager_buttons=nil; pagerRect=nil; pagerThird=nil
        local first=(self.page-1)*m.rows+1;local last=math.min(#entries,first+m.rows-1)
        for i=first,last do
            local item=entries[i];local label=type(item.text_func)=='function' and item.text_func() or item.text or ''
            if type(item.checked_func)=='function' then
                label=(item.checked_func() and '☑  ' or '☐  ')..label
            end
            local value=type(item.mandatory_func)=='function' and item.mandatory_func() or item.mandatory
            local b=cell(label,value,m.w,m.row,function() return run(item,false) end,
                self.onMenuHold and function() return run(item,true) end or nil,
                item.select_enabled~=false and item.enabled~=false)
            self._fs_rows[#self._fs_rows+1]=b;content[#content+1]=b
            if i<last then content[#content+1]=rule(m.w,m.rule) end
        end
        if m.pages>1 then
            content[#content+1]=rule(m.w,m.rule)
            if circularSwipe then
                content[#content+1]=Center:new{dimen=Geom:new{w=m.w,h=m.pager},
                    txt(self.page..' / '..m.pages,m.w,m.pager,nominal,false,GRAY,'center')}
            else
            local third=math.floor(m.w/3)
            local previous=cell('‹',nil,third,m.pager,function() requestPage(-1) end,nil,self.page>1,'center',nominal)
            local nextpage=cell('›',nil,m.w-2*third,m.pager,function() requestPage(1) end,nil,self.page<m.pages,'center',nominal)
            self._fs_pager_buttons={previous,nextpage}
            content[#content+1]=H:new{align='center',previous,
                cell(self.page..' / '..m.pages,nil,third,m.pager,nil,nil,false,'center',nominal),nextpage}
            pagerThird=third
            end
        end
        panel=Smooth.attach(Frame:new{content,padding=m.pad,margin=0,bordersize=m.border,radius=px(8),background=WHITE,color=BLACK})
        local z=panel:getSize();rect=Geom:new{x=math.floor((s.w-z.w)/2),y=math.floor((s.h-z.h)/2),w=z.w,h=z.h}
        if pagerThird then
            pagerRect=Geom:new{x=rect.x+m.border+m.pad,y=rect.y+rect.h-m.border-m.pad-m.pager,w=m.w,h=m.pager}
        end
        local old=self[1]; self[1]=Center:new{dimen=Geom:new{w=s.w,h=s.h},panel};self._fs_panel=panel
        if old and old.free then old:free() end
        if UI:isWidgetShown(self) then repaint() end
    end
    function d:changePage(delta)
        if closed or not top() then return true end
        local p=pageTarget(self.page,self.pages,delta); if p~=self.page then self.page=p;self:updateItems() end
        return true
    end
    function d:onClose() if not closed then UI:close(self) end;return true end
    function d:onCloseWidget() closed=true; repaint() end
    function d:onShow() repaint() end
    local s=Screen:getSize(); local area=Geom:new{x=0,y=0,w=s.w,h=s.h}
    d.ges_events={TapStandardOutside={Gesture:new{ges='tap',range=area}},SwipeStandard={Gesture:new{ges='swipe',range=area}}}
    d.onTapStandardOutside=function(self,_,ges)
        if not top() then return true end
        local p=ges and ges.pos; local r=panel.dimen or rect
        -- Some KOReader builds route the footer tap to the container rather
        -- than its nested Button. Use the same deferred, guarded action.
        if p and pagerRect and p.x>=pagerRect.x and p.x<pagerRect.x+pagerRect.w
                and p.y>=pagerRect.y and p.y<pagerRect.y+pagerRect.h then
            local x=p.x-pagerRect.x
            if x<pagerThird then return requestPage(-1) end
            if x>=2*pagerThird then return requestPage(1) end
            return true
        end
        if p and (p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h) then return require("flipside_popup_dismiss").dismiss(UI,self,function() self:onClose() end) end
        return false
    end
    d.onSwipeStandard=function(self,_,ges)
        local dir=ges and ges.direction
        if circularSwipe then
            if dir~='west' and dir~='east' then return true end
            local p=ges.start_pos or ges.pos;local r=panel.dimen or rect
            if not p or not p.x or not p.y or p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h then return true end
            return requestPage(dir=='west' and 1 or -1)
        end
        if dir=='west' or dir=='north' then return requestPage(1) end
        if dir=='east' or dir=='south' then return requestPage(-1) end
        return true
    end
    if Device.hasKeys and Device:hasKeys() then
        d.key_events={CloseStandard={{Device.input.group.Back}}}
        d.onCloseStandard=function(self)
            -- Hardware/system Back follows the current visible Back row, not
            -- raw disposal. Covered or stale menus must never close a level.
            -- Outside dismissal and programmatic onClose remain separate.
            if closed or selecting or not top() or not UI:isWidgetShown(self) then return true end
            if backAction then backAction() else self:onClose() end
            return true
        end
    end
    -- Retain navigation state but never draw this list over a child menu.
    local nativePaint=d.paintTo
    if nativePaint then d.paintTo=function(self,...)
        if not top() then self._fs_hidden_for_child=true;return end
        local hidden=self._fs_hidden_for_child;self._fs_hidden_for_child=nil
        local result=nativePaint(self,...)
        if hidden then repaint() end
        return result
    end end
    d:updateItems()
    return d
end
return M
