-- FlipSide-only default list popup. Custom tile panels, review cards, calendar,
-- statistics and native KOReader dialogs are not restyled globally.
local M = {}
function M.metrics(sw, sh, scale, count, hasBack, lineHeight, fixed)
    local px = function(n) return math.max(1, scale(n)) end
    local border, rule = px(2), px(1)
    local width = fixed and math.min(sw, math.floor(fixed.w)) or math.floor(sw * .92)
    local pad = math.max(3, math.min(px(8), math.floor(width*.035)))
    local maxh = fixed and math.min(sh, math.floor(fixed.h)) or math.floor(sh*.86)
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
    local progressList=opts.category_progress == true
    local circularSwipe=opts.circular_swipe_pager == true or progressList
    -- The direct flashcard shortcut opens the same grid, even without a
    -- Statistics parent. The Statistics shortcut still supplies its exact rect.
    if (opts.schedule_grid or opts.learning_grid) and not opts.fixed_rect then
        local screen=Screen:getSize()
        local w=math.floor(math.min(screen.w,screen.h)*.80)
        local h=math.min(math.floor(screen.h*.86),math.floor(w*1.25))
        opts.fixed_rect={w=w,h=h,y=math.floor((screen.h-h)/2)}
    end
    local panel, rect, closed, selecting, pagerRect, pagerThird, pagePending
    local backAction
    local categoryHits, progressPager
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
    local requestPage, openPageJump
    -- Statistics-only schedule overview. Build every group completely before
    -- measuring it (native VerticalGroup caches offsets on first getSize()).
    local function scheduleGrid(m, data, has_details, learning_items)
        local VS=require('ui/widget/verticalspan')
        local HS=require('ui/widget/horizontalspan')
        -- Match the compact Statistics header-to-tile gap (about 1.6% of
        -- the inner width). Do not grow these gaps to fill the fixed panel.
        local column_gap=math.max(2,math.floor(m.w*.007))
        local section_gap=math.max(2,math.min(math.floor(m.w*.016+.5),math.floor(m.maxh*.028)))
        local radius=math.max(px(5),math.floor(m.w*.022))
        local b=math.max(1,px(1))
        local pad=math.max(2,math.floor(m.w*.009))
        local total=m.maxh-2*(m.pad+m.border)
        local footer=has_details and m.pager+section_gap or 0
        local rows, title_text, headings
        if learning_items then
            if #learning_items ~= 5 then return end
            title_text='CARD STATUS'
            headings={'LEARNING PROGRESS','REVIEW STATUS'}
            rows={{},{}}
            for i,item in ipairs(learning_items) do
                local label, second = item.text, nil
                if item.category=='demoted' and label=='Needs relearning' then
                    label,second='Needs','relearning'
                end
                local r=i<=2 and 1 or 2
                rows[r][#rows[r]+1]={item.mandatory,label,second,item}
            end
        else
            title_text="TODAY'S REVIEW TIMES"
            headings={'REVIEW OVERVIEW','BY TIME OF DAY'}
            rows={
                {{data.saved_total,'Saved cards'},{data.total,'Due today'},{data.overdue,'Due now /','overdue'}},
                {{data.sections.morning.total,'Morning','cards'},{data.sections.afternoon.total,'Afternoon','cards'},
                    {data.sections.night.total,'Night','cards'}},
            }
        end
        local widths, narrowest={},m.w
        for r,metrics in ipairs(rows) do
            widths[r]={}
            local used=0
            for i=1,#metrics do
                local edge=math.floor((m.w-(#metrics-1)*column_gap)*i/#metrics)
                widths[r][i],used=edge-used,edge
                narrowest=math.min(narrowest,widths[r][i])
            end
        end
        -- Preserve compact tile proportions on both dashboards.
        local tile_target=math.floor(narrowest*.94+.5)
        local header_target=math.min(math.floor(m.w*.108+.5),math.floor(total*.12))
        local text_gap=math.max(2,math.floor(tile_target*.025))
        -- Native TextWidget normally adds vertical padding on EACH line.
        -- For these tightly grouped labels opt out; native glyph metrics
        -- (including ascenders/descenders) are still measured without clipping.
        -- Prefer larger text, but retain actual measured glyph fitting for
        -- narrow screens, large counts and the configured FlipSide family.
        local preferred=nominal
        -- A long label must not shrink the header or the numeric values.
        -- Measure each typographic role separately, using actual glyph widths.
        local function widthCap(items, requested, bold)
            for size=requested,7,-1 do
                local fits=true
                for _,item in ipairs(items) do
                    local probe=Text:new{text=tostring(item[1]),face=face(size),bold=bold==true,
                        fgcolor=BLACK,padding=0}
                    local w=probe:getSize().w
                    probe:free()
                    if w>item[2] then fits=false;break end
                end
                if fits then return size end
            end
            return 7
        end
        local values,labels,secondary={},{},{}
        for r,metrics in ipairs(rows) do
            for i,v in ipairs(metrics) do
                local w=widths[r][i]-2*(pad+b)
                values[#values+1]={v[1],w}
                labels[#labels+1]={v[2],w}
                if v[3] then
                    local target=v[3]=='cards' and secondary or labels
                    target[#target+1]={v[3],w}
                end
            end
        end
        local number_cap=widthCap(values,preferred+math.max(1,math.floor(preferred*.30)),true)
        local label_cap=widthCap(labels,preferred,false)
        local secondary_cap=widthCap(secondary,preferred,false)
        local header_cap=widthCap({{title_text,m.w},
            {headings[1],m.w-2*pad},{headings[2],m.w-2*pad}},preferred,false)
        for n=preferred,8,-1 do
            local owned,valid={},true
            local function glyph(str,w,size,bold)
                local t=Text:new{text=tostring(str),face=face(size),bold=bold==true,fgcolor=BLACK,padding=0}
                owned[#owned+1]=t
                if t:getSize().w>w then valid=false end
                return t
            end
            local header_size=math.min(n,header_cap)
            local title=glyph(title_text,m.w,header_size,false)
            local headers={glyph(headings[1],m.w-2*pad,header_size,false),
                glyph(headings[2],m.w-2*pad,header_size,false)}
            local head=title:getSize().h+2*pad
            local hh=math.max(header_target,math.max(headers[1]:getSize().h,headers[2]:getSize().h)+2*pad)
            local gap=section_gap
            local rowh=math.min(tile_target,math.floor((total-footer-head-2*hh-4*gap)/2))
            local tiles={}
            local value_h,label_h=0,0
            for r,metrics in ipairs(rows) do
                tiles[r]={}
                for i,v in ipairs(metrics) do
                    local w=widths[r][i]-2*(pad+b)
                    local number=glyph(v[1],w,math.min(number_cap,n+math.max(1,math.floor(n*.30))),true)
                    local label_size=math.min(n,label_cap)
                    local second_size=v[3]=='cards' and math.min(secondary_cap,math.max(7,math.floor(label_size*.87+.5))) or label_size
                    local first=glyph(v[2],w,label_size,false)
                    local second=v[3] and glyph(v[3],w,second_size,false) or nil
                    local labels=first:getSize().h+(second and second:getSize().h or 0)
                    value_h=math.max(value_h,number:getSize().h)
                    label_h=math.max(label_h,labels)
                    tiles[r][i]={number,first,second}
                end
            end
            local inside_h=rowh-2*(pad+b)
            if valid and inside_h>=value_h+label_h+text_gap then
                -- Compact title and footer: the parent height is a ceiling,
                -- not a reason to insert empty space above/below the cards.
                local function center(widget,w,h)
                    return Center:new{dimen=Geom:new{w=w,h=h},widget}
                end
                local function band(g)
                    return Frame:new{center(g,m.w-2*pad,hh-2*pad),padding=pad,margin=0,
                        bordersize=0,radius=radius,background=BB.COLOR_LIGHT_GRAY}
                end
                local function tileRow(t,r)
                    local row=H:new{align='center'}
                    for i,v in ipairs(t) do
                        if i>1 then row[#row+1]=HS:new{width=column_gap} end
                        local w=widths[r][i]-2*(pad+b)
                        local labels=V:new{align='center',v[2]}
                        if v[3] then labels[#labels+1]=v[3] end
                        -- Keep numbers and labels on common baselines across tiles.
                        local stack=V:new{align='center',center(v[1],w,value_h),VS:new{width=text_gap},
                            center(labels,w,label_h)}
                        row[#row+1]=Frame:new{center(stack,w,inside_h),padding=pad,margin=0,
                            bordersize=b,radius=radius,color=GRAY,background=WHITE}
                    end
                    return row
                end
                local content=V:new{align='center',center(title,m.w,head),VS:new{width=gap},band(headers[1]),
                    VS:new{width=gap},tileRow(tiles[1],1),VS:new{width=gap},band(headers[2]),
                    VS:new{width=gap},tileRow(tiles[2],2)}
                if has_details then
                    content[#content+1]=VS:new{width=section_gap}
                    content[#content+1]=cell('Exact review times ›',nil,m.w,m.pager,
                        function() requestPage(1) end,nil,true,'center',n)
                end
                if learning_items then
                    -- Hit regions are relative to the completed inner grid, not
                    -- stale screen coordinates. Entire category tile is tappable.
                    local hits={}
                    local y=0
                    for j,child in ipairs(content) do
                        if j==5 or j==9 then
                            local r=j==5 and 1 or 2
                            local x=0
                            for i,v in ipairs(rows[r]) do
                                hits[#hits+1]={x=x,y=y,w=widths[r][i],h=rowh,item=v[4]}
                                x=x+widths[r][i]+column_gap
                            end
                        end
                        y=y+child:getSize().h
                    end
                    return content,hits
                end
                return content
            end
            for _,widget in ipairs(owned) do widget:free() end
        end
        -- Only impossible physical envelopes use the complete list fallback.
    end
    -- Learning category only: an outlined row, real review ratio and compact
    -- monochrome bar. Keep the existing item callbacks and page state.
    local function progressMetrics(m, count)
        local gap=math.max(2,math.floor(m.w*.012))
        local inset=math.max(2,math.floor(m.w*.018))
        local probe=Text:new{text='Ag',face=face(nominal),padding=0}
        local lh=probe:getSize().h;probe:free()
        local head=math.max(lh+2*inset,math.floor(m.w*.085))
        local band=math.max(lh+2*inset,math.floor(m.w*.105))
        local columns=math.max(lh,px(20))
        local row=math.max(lh+2*inset+2,math.floor(m.w*.10))
        local pager=math.max(lh+2*inset,px(32))
        -- Reserve the numeric footer even for a single page.
        local available=m.maxh-2*(m.pad+m.border)-head-band-columns-4*gap-pager
        local rows=math.max(1,math.min(8,math.floor((available+gap)/(row+gap))))
        return {gap=gap,inset=inset,head=head,band=band,columns=columns,row=row,pager=pager,
            rows=rows,pages=math.max(1,math.ceil(count/rows))}
    end
    local function progressBody(m, pm, entries, page)
        local VS=require('ui/widget/verticalspan');local HS=require('ui/widget/horizontalspan')
        local gap,inset=pm.gap,pm.inset
        local border=math.max(1,px(1));local radius=math.max(px(4),math.floor(m.w*.015))
        local function center(widget,w,h)
            return Center:new{dimen=Geom:new{w=w,h=h},widget}
        end
        local function glyph(str,w,h,size,bold,color)
            for n=size,7,-1 do
                local t=Text:new{text=tostring(str or ''),face=face(n),bold=bold==true,fgcolor=color or BLACK,padding=0}
                local z=t:getSize()
                if z.w<=w and z.h<=h then return t end
                t:free()
            end
            return Text:new{text=tostring(str or ''),face=face(7),bold=bold==true,
                fgcolor=color or BLACK,padding=0,max_width=w}
        end
        local function aligned(str,w,h,size,bold,color,right)
            local t=glyph(str,w,h,size,bold,color)
            local tw=math.min(w,t:getSize().w)
            local spacer=HS:new{width=math.max(0,w-tw)}
            local c=center(t,tw,h)
            return right and H:new{align='center',spacer,c} or H:new{align='center',c,spacer}
        end
        local name,count=d.title:match('^(.-)%s*·%s*(%d+)$')
        name=name or d.title;count=count or tostring(#entries)
        local title=center(glyph(name:upper(),m.w,pm.head,nominal,false),m.w,pm.head)
        local band=Frame:new{center(glyph(count..(tonumber(count)==1 and ' card' or ' cards'),m.w,pm.band,nominal,false),m.w,pm.band),
            padding=0,margin=0,bordersize=0,radius=radius,background=BB.COLOR_LIGHT_GRAY}
        local inner=m.w-2*(inset+border)
        local ratio_w=math.floor(inner*.20);local bar_w=math.floor(inner*.18)
        local word_w=inner-ratio_w-bar_w-2*gap
        local column_label=math.max(7,math.floor(nominal*.76))
        local columns=H:new{align='center',HS:new{width=inset+border},
            aligned('WORD',word_w,pm.columns,column_label,false,GRAY),
            HS:new{width=gap},aligned('ACCURACY',bar_w+gap+ratio_w,pm.columns,column_label,false,GRAY,true),
            HS:new{width=inset+border}}
        local body=V:new{align='center',title,VS:new{width=gap},band,VS:new{width=gap},columns,VS:new{width=gap}}
        local hits={};local y=pm.head+pm.band+pm.columns+3*gap
        local first=(page-1)*pm.rows+1;local last=math.min(#entries,first+pm.rows-1)
        for i=first,last do
            local item=entries[i];local label=item.text or ''
            if type(item.checked_func)=='function' then label=(item.checked_func() and '☑  ' or '☐  ')..label end
            local value=item.mandatory and tostring(item.mandatory) or nil
            local a,b
            if value then a,b=value:match('^(%d+)/(%d+)$') end
            local has_reviews=tonumber(b) and tonumber(b)>0
            local ratio=has_reviews and math.max(0,math.min(1,tonumber(a)/tonumber(b))) or 0
            local h=pm.row-2*border;local bar_h=math.max(2,math.floor(h*.10))
            local row
            if item.audit_card then
                local indicator
                if item.audit_card.category=='untracked' and not has_reviews then
                    -- No accuracy exists yet. Retain the column width without
                    -- drawing a gray bar that could be mistaken for zero success.
                    indicator=HS:new{width=bar_w}
                else
                    local filled=math.floor(bar_w*ratio+.5)
                    local bar=H:new{align='center'}
                    if filled>0 then bar[#bar+1]=Line:new{dimen=Geom:new{w=filled,h=bar_h},background=GRAY} end
                    if filled<bar_w then bar[#bar+1]=Line:new{dimen=Geom:new{w=bar_w-filled,h=bar_h},background=BB.COLOR_LIGHT_GRAY} end
                    indicator=center(bar,bar_w,h)
                end
                row=H:new{align='center',HS:new{width=inset},aligned(label,word_w,h,nominal,false,BLACK),
                    HS:new{width=gap},indicator,HS:new{width=gap},
                    aligned(has_reviews and value or 'N/A',ratio_w,h,nominal,true,BLACK,true),HS:new{width=inset}}
            else
                row=center(glyph(label,inner,h,nominal,false,item.select_enabled==false and GRAY or BLACK),m.w-2*border,h)
            end
            if i>first then body[#body+1]=VS:new{width=gap};y=y+gap end
            body[#body+1]=Frame:new{row,padding=0,margin=0,bordersize=border,radius=radius,color=GRAY,background=WHITE}
            hits[#hits+1]={x=0,y=y,w=m.w,h=pm.row,item=item};y=y+pm.row
        end
        -- Keep the panel stable while swiping onto a shorter final page.
        if pm.pages>1 then
            local missing=pm.rows-(last-first+1)
            if missing>0 then
                local spare=missing*(pm.row+gap)
                body[#body+1]=VS:new{width=spare};y=y+spare
            end
        end
        body[#body+1]=VS:new{width=gap};y=y+gap
        local footer=H:new{align='center'}
        local arrows=math.floor(m.w*.145)
        local middle=m.w-4*arrows
        local function grouped(n)
            local str=tostring(n):reverse():gsub('(%d%d%d)','%1,'):reverse()
            return (str:gsub('^,',''))
        end
        local labels={'«','‹',grouped(page)..' / '..grouped(pm.pages),'›','»'}
        local x=0;local regions={}
        for i,label in ipairs(labels) do
            local w=i==3 and middle or arrows
            local enabled=i==3 or (i<3 and page>1) or (i>3 and page<pm.pages)
            local t=center(glyph(label,w-2*inset,pm.pager,nominal,true,enabled and BLACK or GRAY),w,pm.pager)
            if i==3 then
                t=Frame:new{t,padding=0,margin=0,bordersize=0,radius=radius,background=BB.COLOR_LIGHT_GRAY}
            end
            footer[#footer+1]=t
            regions[#regions+1]={x=x,y=y,w=w,h=pm.pager,action=i,enabled=enabled}
            x=x+w
        end
        body[#body+1]=footer
        return body,hits,regions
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
    -- Only category lists opened from the exact Card Status dashboard share
    -- the same concealed canvas. On e-ink, invalidate the union of their
    -- measured panels, not the full screen (including when one is shorter).
    local categoryParent=progressList and opts.category_parent or nil
    local regionalCategory=categoryParent and Device.hasEinkScreen and Device:hasEinkScreen()
    local function unionRect(a,b)
        if not a then return b end
        if not b then return a end
        local x,y=math.min(a.x,b.x),math.min(a.y,b.y)
        local r,bottom=math.max(a.x+a.w,b.x+b.w),math.max(a.y+a.h,b.y+b.h)
        return Geom:new{x=x,y=y,w=r-x,h=bottom-y}
    end
    local function categoryRegion()
        if not regionalCategory or not rect or not UI:isWidgetShown(categoryParent)
                or not categoryParent._fs_panel_rect then return nil end
        return unionRect(rect,categoryParent._fs_panel_rect)
    end
    if regionalCategory then
        d._fs_category_parent=categoryParent
        d._fs_category_region=categoryRegion
    end
    local function repaint(region)
        UI:setDirty('all','ui',region or categoryRegion())
    end
    local function pageTarget(page,pages,delta)
        if circularSwipe then return (page-1+delta)%pages+1 end
        return math.max(1,math.min(pages,page+delta))
    end
    requestPage=function(delta)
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
    -- Use the native numeric keyboard. The retained list stays on the stack;
    -- Cancel/Back close just the input and a valid page is applied after close.
    openPageJump=function()
        if closed or selecting or pagePending or not top() then return true end
        pagePending=true
        UI:nextTick(function()
            pagePending=false
            if closed or not UI:isWidgetShown(d) or not top() then return end
            local InputDialog=Typography.class(require('ui/widget/inputdialog'))
            local dialog
            local function submit()
                if closed or not UI:isWidgetShown(d) or not UI:isWidgetShown(dialog) then return end
                local raw=tostring(dialog:getInputText() or ''):match('^%s*(.-)%s*$')
                local target=raw:match('^%d+$') and tonumber(raw)
                if not target or target<1 or target>d.pages then
                    local Info=Typography.class(require('ui/widget/infomessage'))
                    local msg=Info:new{text='Enter a page from 1 to '..d.pages..'.',timeout=3}
                    UI:show(msg)
                    return
                end
                UI:close(dialog)
                UI:nextTick(function()
                    if not closed and UI:isWidgetShown(d) and top() and target<=d.pages then
                        requestPage(target-d.page)
                    end
                end)
            end
            dialog=InputDialog:new{
                title='Go to page (1 - '..d.pages..')',
                input='', input_type='number',
                buttons={{{text='Cancel',id='close',callback=function() UI:close(dialog) end},
                    {text='Go',is_enter_default=true,callback=submit}}},
            }
            dialog._fs_explicit_owner=d
            dialog.modal=true
            UI:show(dialog)
            if dialog.onShowKeyboard then dialog:onShowKeyboard() end
        end)
        return true
    end
    function d:updateItems()
        if closed then return end
        local previous_rect=rect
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
        local envelope=opts.fixed_rect
        if progressList then
            envelope={w=math.min(s.w,opts.category_width or math.floor(s.w*.80)),h=math.floor(s.h*.86)}
        end
        local m=M.metrics(s.w,s.h,nativePx,#entries,hasBack,lineHeight,envelope)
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
        local fixed=opts.fixed_rect
        local grid, grid_offset
        categoryHits=nil;progressPager=nil
        if fixed and opts.schedule_grid and not hasBack then
            grid=scheduleGrid(m,opts.schedule_grid,opts.schedule_has_details)
        elseif fixed and opts.learning_grid and not hasBack then
            grid,categoryHits=scheduleGrid(m,nil,false,entries)
        end
        grid_offset=grid and 1 or 0
        if grid then
            -- Keep the same width and vertical center as Statistics, but use
            -- the measured natural height on every schedule page. Recompute
            -- detail pagination within this envelope. Do not mutate the
            -- parent's rectangle or measure an unfinished VerticalGroup.
            local compact_h=2*(m.pad+m.border)
            for _,child in ipairs(grid) do compact_h=compact_h+child:getSize().h end
            local parent_y=fixed.y or (s.h-fixed.h)/2
            fixed={w=fixed.w,h=compact_h,y=math.floor(parent_y+(fixed.h-compact_h)/2)}
            m=M.metrics(s.w,s.h,nativePx,#entries,hasBack,lineHeight,fixed)
            m.pages=opts.schedule_has_details and m.pages+1 or 1
        end
        local pm
        if progressList then
            pm=progressMetrics(m,#entries);m.rows=pm.rows;m.pages=pm.pages
        end
        self.page=math.max(1,math.min(tonumber(self.page) or 1,m.pages));self.pages=m.pages;self.page_num=m.pages;self.perpage=m.rows
        -- Only Statistics shortcuts opt into the exact parent envelope. Keep
        -- row pagination, and fill spare height on every page without resizing.
        local grid_page=grid and self.page==1
        if grid and not grid_page then grid:free() end
        local list_page=self.page-grid_offset
        if fixed and not grid_page then
            local room=m.maxh-2*(m.border+m.pad)-m.head-m.rule
                -(hasBack and m.row+m.rule or 0)
            local visible=math.max(1,math.min(m.rows,#entries-(list_page-1)*m.rows))
            if m.pages>1 then room=room-m.pager-m.rule end
            if not hasBack then
                m.row=math.max(1,math.floor((room-(visible-1)*m.rule)/visible))
            end
        end
        local content
        if progressList then
            content,categoryHits,progressPager=progressBody(m,pm,entries,self.page)
            self._fs_back_button=nil;backAction=nil
            self._fs_rows={};self._fs_pager_buttons=nil;pagerRect=nil;pagerThird=nil
        elseif grid_page then
            content=grid
            self._fs_back_button=nil;backAction=nil
            self._fs_rows={};self._fs_pager_buttons=nil;pagerRect=nil;pagerThird=nil
        else
        content=V:new{align='center'}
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
        local first=(list_page-1)*m.rows+1;local last=math.min(#entries,first+m.rows-1)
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
        end -- legacy list body
        if fixed then
            -- Native VerticalGroup caches both its size and child offsets on
            -- first getSize(). Measure the children, not the group, until its
            -- structure is complete; otherwise paintTo can use a missing offset.
            local used=0
            for _,child in ipairs(content) do used=used+child:getSize().h end
            local spare=m.maxh-2*(m.pad+m.border)-used
            if spare>0 then
                table.insert(content, not grid_page and m.pages>1 and #content-1 or #content+1,
                    require('ui/widget/verticalspan'):new{width=spare})
            end
        end
        panel=Smooth.attach(Frame:new{content,padding=m.pad,margin=0,bordersize=m.border,radius=px(8),background=WHITE,color=BLACK})
        local z=panel:getSize()
        local y=fixed and math.max(0,math.min(math.floor(fixed.y or (s.h-z.h)/2),s.h-z.h)) or math.floor((s.h-z.h)/2)
        rect=Geom:new{x=math.floor((s.w-z.w)/2),y=y,w=z.w,h=z.h}
        if pagerThird then
            pagerRect=Geom:new{x=rect.x+m.border+m.pad,y=rect.y+rect.h-m.border-m.pad-m.pager,w=m.w,h=m.pager}
        end
        local old=self[1]
        local positioned=panel
        if fixed then
            local VS=require('ui/widget/verticalspan')
            positioned=V:new{align='center',VS:new{width=y},panel,VS:new{width=math.max(0,s.h-y-z.h)}}
        end
        self[1]=Center:new{dimen=Geom:new{w=s.w,h=s.h},positioned};self._fs_panel=panel
        self._fs_panel_rect=rect
        self._fs_category_hits=categoryHits
        self._fs_progress_pager=progressPager
        if progressPager then
            for _,hit in ipairs(progressPager) do
                hit.x=hit.x+m.border+m.pad
                hit.y=hit.y+m.border+m.pad
            end
        end
        if categoryHits then
            for _,hit in ipairs(categoryHits) do
                hit.x=hit.x+m.border+m.pad
                hit.y=hit.y+m.border+m.pad
            end
        end
        if old and old.free then old:free() end
        if UI:isWidgetShown(self) then
            local region=categoryRegion()
            repaint(region and unionRect(region,previous_rect))
        end
    end
    function d:changePage(delta)
        if closed or not top() then return true end
        local p=pageTarget(self.page,self.pages,delta); if p~=self.page then self.page=p;self:updateItems() end
        return true
    end
    function d:onClose()
        if not closed then
            self._fs_explicit_menu_close=true
            local region=categoryRegion()
            if region then UI:close(self,'ui',region) else UI:close(self) end
        end
        return true
    end
    function d:onCloseWidget()
        if closed then return end
        closed=true
        local region=categoryRegion()
        -- Native CloseWidget runs before stack removal. The dashboard's
        -- next paint must not enqueue a second, fullscreen refresh.
        if region then categoryParent._fs_category_return_region=region end
        repaint(region)
        -- An explicit user dismissal returns to Statistics; stack teardown
        -- must never resurrect a screen after a larger navigation action.
        if self._fs_explicit_menu_close and opts.on_close then opts.on_close() end
    end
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
        if p and (p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h) then
            if opts.on_close or progressList then return self:onClose() end
            return require("flipside_popup_dismiss").dismiss(UI,self,function() self:onClose() end)
        end
        if p and progressPager then
            local x,y=p.x-r.x,p.y-r.y
            for _,hit in ipairs(progressPager) do
                if x>=hit.x and x<hit.x+hit.w and y>=hit.y and y<hit.y+hit.h then
                    if not hit.enabled then return true end
                    if hit.action==3 then return openPageJump() end
                    local delta=({[1]=1-self.page,[2]=-1,[4]=1,[5]=self.pages-self.page})[hit.action]
                    return requestPage(delta)
                end
            end
        end
        if p and categoryHits then
            local x,y=p.x-r.x,p.y-r.y
            for _,hit in ipairs(categoryHits) do
                if x>=hit.x and x<hit.x+hit.w and y>=hit.y and y<hit.y+hit.h then
                    return run(hit.item,false,ges)
                end
            end
        end
        return false
    end
    if progressList and d.onMenuHold then
        d.ges_events.HoldProgressRow={Gesture:new{ges='hold',range=area}}
        d.onHoldProgressRow=function(self,_,ges)
            if not top() or not ges or not ges.pos then return true end
            local r=panel.dimen or rect
            local x,y=ges.pos.x-r.x,ges.pos.y-r.y
            for _,hit in ipairs(categoryHits or {}) do
                if x>=hit.x and x<hit.x+hit.w and y>=hit.y and y<hit.y+hit.h then
                    return run(hit.item,true,ges)
                end
            end
            return false
        end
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
        local return_region=self._fs_category_return_region;self._fs_category_return_region=nil
        local result=nativePaint(self,...)
        -- The exact category close has already invalidated both panels.
        -- Avoid a second request from the retained dashboard paint hook.
        if hidden and not return_region then repaint() end
        return result
    end end
    d:updateItems()
    return d
end
return M
