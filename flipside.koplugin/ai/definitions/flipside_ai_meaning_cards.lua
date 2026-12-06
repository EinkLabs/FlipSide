-- Saved AI meanings only. Native widgets, no database writes or global UI overrides.
local M={}
local Pages=require('flipside_ai_meaning_pages')
local Sections=require('flipside_ai_sections')
local V=require('ui/widget/verticalgroup')
local H=require('ui/widget/horizontalgroup')
local T=require('ui/widget/textboxwidget')
local TW=require('ui/widget/textwidget')
local VS=require('ui/widget/verticalspan')
local HS=require('ui/widget/horizontalspan')
local Frame=require('ui/widget/container/framecontainer')
local Input=require('ui/widget/container/inputcontainer')
local Gesture=require('ui/gesturerange')
local Icon=require('ui/widget/iconwidget')
local Center=require('ui/widget/container/centercontainer')
local Line=require('ui/widget/linewidget')
local Geom=require('ui/geometry')
local BB=require('ffi/blitbuffer')
local Smooth=require('flipside_ai_smooth_frame')
local root=require("lib.core.flipside_loader").root()
local function text(s,w,n,face,bold,color,align,bg,italic)
    return T:new{text=s,width=math.max(1,w),face=face(n,italic),bold=bold==true,fgcolor=color or BB.COLOR_BLACK,bgcolor=bg or BB.COLOR_WHITE,alignment=align or 'left',justified=false}
end
local function gap(n) return VS:new{width=n} end
local function hgap(n) return HS:new{width=n} end
local function line(w,h) return Line:new{dimen=Geom:new{w=w,h=h},background=BB.COLOR_BLACK} end
local function frame(widget,pad,border,radius,bg)
    local f=Frame:new{widget,padding=pad,bordersize=border,radius=radius,margin=0,background=bg or BB.COLOR_WHITE,color=BB.COLOR_BLACK}
    return radius>0 and Smooth.attach(f) or f
end
local function tap(widget,cb)
    if not cb then return widget end
    local input=Input:new{widget}
    input.ges_events={}
    input.ges_events.TapAIMeaningCard={Gesture:new{ges='tap',range=function() return widget.dimen or input.dimen end}}
    input.onTapAIMeaningCard=function() cb();return true end
    return input
end
local function icon(id,w)
    return Icon:new{file=root..'assets/icons/ai-'..id..'.svg',width=w,height=w,alpha=true}
end
local icons={Examples='example',Example='example',Synonyms='synonyms',Antonyms='antonyms',['Usage notes']='book',Collocations='link',['Word forms']='wordforms',Pronunciation='ipa'}
-- Detail badges always have an opaque white interior. Use lossless monochrome
-- rasters of the original SVG artwork, avoiding transparent SVG compositing
-- at small sizes. Other icons (translation and disclosure) stay unchanged.
local function detailIcon(id,w)
    return Icon:new{file=root..'assets/icons/ai-'..id..'-detail.png',width=w,height=w,alpha=false}
end
-- Presentation-only punctuation for recognizable prose, not IPA, translations or word lists.
function M.sentence(s)
    if not s:match('^[A-Za-z]') then return s end
    s=s:gsub('^(%l)(%l)',function(a,b)return a:upper()..b end)
    if not s:match('[%.!?]$') and not s:match('[%.!?]["\')%]]$') and not s:match('…$') and not s:match('。$') and not s:match('！$') and not s:match('？$') then s=s..'.' end
    return s
end
function M.data(row,word)
    local d=Sections.parse(row.text,row.target or word)
    return d or {word=row.target or word,sections={{text=row.text}},unstructured=true}
end
--- Collect only real content that can be shown on the white detail face.
function M.details(list,index,word)
    local order={Example=1,Examples=1,Synonyms=2,Antonyms=3,['Usage notes']=4,Collocations=5,['Word forms']=6,Pronunciation=7}
    local function collect(row)
        local d=M.data(row,word)
        local details={}
        local firstIPA=true
        for j=2,#d.sections do
            local s=d.sections[j]
            if s.label=='Pronunciation' and firstIPA then firstIPA=false
            elseif s.label~='Translation' and s.label~='General' and s.text:match('%S') then
                local prose=s.label=='Example' or s.label=='Examples' or s.label=='Usage notes'
                details[#details+1]={kind='detail',label=s.label,text=prose and M.sentence(s.text) or s.text,rank=order[s.label] or 8,seq=j}
            end
        end
        return details
    end
    local selected=list[index]
    local details=collect(selected)
    -- Definition-only additions have no extra fields. Reuse the first
    -- available full entry for the exact same AI context/language key.
    -- Never borrow a different language, sense context or native entry.
    -- The selected definition and its own details always take precedence.
    if #details==0 and selected.ai_key then
        for i,row in ipairs(list) do
            if i~=index and row.ai_key==selected.ai_key and row.language==selected.language then
                details=collect(row)
                if #details>0 then break end
            end
        end
    end
    table.sort(details,function(a,b) return a.rank==b.rank and a.seq<b.seq or a.rank<b.rank end)
    return details
end
function M.blocks(list,first,last,index,expanded,word)
    local out={}
    local headerPos=M.data(list[index],word).pos
    for i=first,last do
        local d=M.data(list[i],word)
        out[#out+1]={kind='card',index=i,number=i-first+1,pos=d.pos~=headerPos and d.pos or nil,primary=true,text=d.unstructured and d.sections[1].text or M.sentence(d.sections[1].text)}
        for j=2,#d.sections do
            local s=d.sections[j]
            if s.label=='Translation' or s.label=='General' then
                out[#out+1]={kind='card',index=i,number=i-first+1,label=s.label,text=s.label=='General' and M.sentence(s.text) or s.text}
            end
        end
    end
    if expanded then
        for _,s in ipairs(M.details(list,index,word)) do out[#out+1]=s end
    end
    return out
end
-- Only one saved meaning is shown at a time. Keep its original number
-- within the AI run, with shared details only when its own are absent.
function M.singleBlocks(list,first,index,expanded,word)
    local blocks=M.blocks(list,index,index,index,expanded,word)
    -- Translation is shown only on the first saved AI meaning of this card.
    -- Keep the underlying sections intact for editing, sync and reordering.
    local show_translation=true
    for i=1,index-1 do
        if list[i].ai_key then show_translation=false; break end
    end
    local visible={}
    for _,block in ipairs(blocks) do
        if block.kind=='card' then block.number=index-first+1 end
        if show_translation or block.label~='Translation' then
            visible[#visible+1]=block
        end
    end
    return visible
end
-- The definition uses the exact configured size. Keep the existing shared
-- header proportions independent of the definition's size.
local function headerScale(preferred)
    return math.max(12,math.min(22,math.floor(preferred*.72+.5)))
end
local function pill(value,maxw,n,face,px,bg)
    local edge=px(1)
    local vp=px(4)
    local label=TW:new{text=value,face=face(n),bold=false,padding=0}
    local z=label:getSize()
    -- Leave clearance at the curved ends as well as above/below the glyphs.
    -- Scale padding from measured font height, not from a fixed text width.
    local hp=math.max(px(8),vp,math.ceil(z.h*.34))
    local radius=math.floor((z.h+2*(vp+edge))/2)
    if z.w+2*(hp+edge)>maxw then
        if label.free then label:free() end
        hp=math.max(vp,math.min(hp,math.floor((maxw-2*edge-1)/2)))
        label=text(value,math.max(1,maxw-2*(hp+edge)),n,face,false,nil,'center',bg)
    end
    local inner=H:new{align='center',hgap(hp-vp),label,hgap(hp-vp)}
    return frame(inner,vp,edge,radius,bg)
end
-- The centered manual title retains its original TextWidget, font and
-- measured dimensions. Only the painted title rectangle receives taps.
function M.tapHeadword(widget,callback)
    if not callback then return widget end
    return tap(frame(widget,0,0,0,BB.COLOR_WHITE),callback)
end
function M.header(data,w,size,face,px,gear,toggle,wordTap)
    local word_hit,word_hit_width
    local function wordTarget(widget)
        if not wordTap then return widget end
        word_hit=frame(widget,0,0,0,BB.COLOR_WHITE)
        return word_hit
    end
    local function headerTap(widget)
        if not toggle and not wordTap then return widget end
        -- Native frame supplies painted bounds to the existing local tap handler.
        -- Keep the gear outside the hit target.
        local input=tap(frame(widget,0,0,0,BB.COLOR_WHITE),toggle or wordTap)
        if wordTap then
            -- Use the painted headword bounds, not the header's full width.
            -- POS, IPA, trailing space and gear retain their original actions.
            function input:onTapAIMeaningCard(_,ges)
                local p=ges and ges.pos
                local r=word_hit and word_hit.dimen
                if p and r and p.x>=r.x and p.x<r.x+math.min(r.w,word_hit_width or r.w) and p.y>=r.y and p.y<r.y+r.h then
                    wordTap();return true
                end
                if toggle then toggle();return true end
                return false
            end
        end
        input._fs_meaning_header_tap=true
        return input
    end
    size=headerScale(size)
    local avail=w-gear:getSize().w-px(6)
    local ipa
    for _,s in ipairs(data.sections) do if s.label=='Pronunciation' then ipa=s.text;break end end
    local n=math.max(11,math.floor(size*.86))
    local titleSize=math.min(32,math.floor(size*1.65+.5))
    local wordWidget=TW:new{text=data.word,face=face(titleSize),bold=false,padding=0}
    local posWidget=data.pos and pill(data.pos,math.max(px(40),math.floor(avail*.38)),n,face,px,BB.COLOR_WHITE)
    local ipaWidget=ipa and TW:new{text=ipa,face=face(n+1),padding=0}
    local spacing=px(10)
    local needed=wordWidget:getSize().w+(posWidget and posWidget:getSize().w+spacing or 0)+(ipaWidget and ipaWidget:getSize().w+spacing or 0)
    if needed<=avail then
        local row=H:new{align='center',wordTarget(wordWidget)}
        if posWidget then row[#row+1]=hgap(spacing);row[#row+1]=posWidget end
        if ipaWidget then row[#row+1]=hgap(spacing);row[#row+1]=ipaWidget end
        row[#row+1]=hgap(avail-needed+px(6))
        if toggle or wordTap then return H:new{align='center',headerTap(row),gear} end
        row[#row+1]=gear
        return row
    end
    for _,v in pairs({wordWidget,posWidget,ipaWidget}) do if v.free then v:free() end end
    local title=text(data.word,avail,titleSize,face,false)
    local left=V:new{align='left',wordTarget(title)}
    if wordTap then
        -- If only the POS/IPA caused wrapping, the word itself still fits.
        -- Keep its hit area tight while reserving the original header width.
        local tight=TW:new{text=data.word,face=face(titleSize),bold=false,padding=0}
        if tight:getSize().w<=avail then word_hit_width=tight:getSize().w end
        if tight.free then tight:free() end
    end
    if data.pos or ipa then
        local row=H:new{align='center'}
        if data.pos then
            local pw=ipa and math.floor(avail*.46) or avail
            local pos=pill(data.pos,pw,n,face,px,BB.COLOR_WHITE)
            row[#row+1]=pos
            if ipa then row[#row+1]=hgap(px(5));row[#row+1]=text(ipa,avail-pos:getSize().w-px(5),n+1,face,false) end
        else row[#row+1]=text(ipa,avail,n+1,face,false) end
        left[#left+1]=gap(px(2));left[#left+1]=row
    end
    return H:new{align='top',headerTap(left),hgap(px(6)),gear}
end
function M.build(page,w,size,face,px,selected,first,expanded,choose,toggle,flush,navigation,card_background)
    local group=V:new{align='left'}
    local fitting_front=navigation and navigation.fit_front
    local small=math.max(fitting_front and 6 or 10,math.floor(size*.80+.5))
    local detail=math.max(fitting_front and 6 or 11,math.floor(size*.87+.5))
    local translation_size=math.max(1,math.floor(size*.75+.5))
    local translation_color=BB.Color8(64) -- #404040: readable on e-ink gray panels
    local pad,border=px(5),px(1)
    local i=1
    local hasInlineArrow=false
    local function makeDots(width,bg,nav)
        if not nav or nav.count<=1 then return nil end
        local limit=math.min(9,nav.count)
        while limit>0 do
            local start=math.max(1,math.min(nav.position-math.floor(limit/2),nav.count-limit+1))
            local marks={}
            for j=start,start+limit-1 do marks[#marks+1]=j==nav.position and '●' or '○' end
            local dots=TW:new{text=table.concat(marks,'  '),face=face(12),padding=0,bgcolor=bg}
            if dots:getSize().w<=width then return dots end
            if dots.free then dots:free() end
            limit=limit-1
        end
    end
    local function disclosure(width,bg)
        local arrowW=px(16)
        local h=math.max(px(22),arrowW)
        local edge=math.min(px(42),math.floor(width/3))
        local middle=width-2*edge
        -- Expanded mode separates meaning dots (inside gray) from detail-page dots.
        local nav=expanded and navigation and navigation.meanings and navigation.details or navigation
        if navigation and navigation.gesture_only then
            -- Flashcard faces are switched by vertical swipe. Keep only the
            -- centered pager; no hidden arrow hit target or empty arrow row.
            local dots=makeDots(width,bg,nav)
            if not dots then return gap(0) end
            return Center:new{dimen=Geom:new{w=width,h=math.max(h,dots:getSize().h)},dots}
        end
        local dots=makeDots(middle,bg,nav)
        if dots then h=math.max(h,dots:getSize().h) end
        local target=Center:new{dimen=Geom:new{w=edge,h=h},icon(expanded and 'up' or 'down',arrowW)}
        local control=tap(frame(target,0,0,0,bg),toggle)
        return H:new{align='center',hgap(edge),
            dots and Center:new{dimen=Geom:new{w=middle,h=h},dots} or hgap(middle),control}
    end
    while i<=#page and page[i].kind=='card' do
        local b=page[i];local idx=b.index;local active=idx==selected
        local cardBg=card_background or BB.COLOR_GRAY_E or BB.COLOR_LIGHT_GRAY
        local numberW=math.min(px(33),math.floor(w*.09));local numberGap=px(9);local offset=numberW+numberGap
        local contentW=w-2*(pad+border)-offset
        local num=frame(text(tostring(b.number),numberW-2*border-2*px(2),detail,face,false,BB.COLOR_WHITE,'center',BB.COLOR_BLACK),px(2),border,px(5),BB.COLOR_BLACK)
        local start=i
        while i<=#page and page[i].kind=='card' and page[i].index==idx do i=i+1 end
        local function makeInfo(width)
            local info=V:new{align='left'}
            for j=start,i-1 do
                local s=page[j]
                if s.pos then
                    info[#info+1]=pill(s.pos,width,small,face,px,cardBg)
                    info[#info+1]=gap(px(2))
                end
                if s.label=='Translation' then
                    info[#info+1]=H:new{align='center',icon('translation',px(15)),hgap(px(5)),line(border,px(15)),hgap(px(5)),text(s.text,width-px(15)-2*px(5)-border,translation_size,face,false,translation_color,nil,cardBg,true)}
                elseif s.label then info[#info+1]=text(s.label..': '..s.text,width,detail,face,false,nil,nil,cardBg)
                else info[#info+1]=text(s.text,width,size,face,false,nil,nil,cardBg) end
                if j<i-1 then info[#info+1]=gap(px(2)) end
            end
            return info
        end
        local info=makeInfo(contentW)
        local main=H:new{align='top',num,hgap(numberGap),info}
        local inside=main
        -- The last visible card owns the chevron, independently of which
        -- meaning supplies the details. Keep selection and disclosure as
        -- sibling tap targets so tapping the arrow never changes selection.
        local inlineArrow=not expanded and (i>#page or page[i].kind~='card')
        local selectCard=choose and function() choose(idx) end
        if inlineArrow then
            local cardWidth=w-2*(pad+border)
            inside=V:new{align='center',active and main or tap(main,selectCard)}
            -- Keep the meaning dots away from the definition/translation.
            if navigation and navigation.count>1 then inside[#inside+1]=gap(px(6)) end
            inside[#inside+1]=disclosure(cardWidth,cardBg)
            hasInlineArrow=true
        end
        if expanded and active and navigation and navigation.meanings then
            local cardWidth=w-2*(pad+border)
            local dots=makeDots(cardWidth,cardBg,navigation.meanings)
            if dots then
                inside=V:new{align='center',main,gap(px(6)),
                    Center:new{dimen=Geom:new{w=cardWidth,h=dots:getSize().h},dots}}
            end
        end
        local card
        if flush and active and not expanded then
            -- One selected card: the popup owns the only outside contour.
            -- Retain the old inner geometry without a second black outline.
            card=Frame:new{inside,padding=pad+border,bordersize=0,radius=0,margin=0}
            -- The shell already paints gray through the lower corners.
            -- Do not repaint a square over its antialiased contour.
        else
            card=frame(inside,pad,border,px(8),cardBg)
        end
        if expanded and active then group.ai_meaning_frame=card end
        -- No outer tap target around the inline arrow. Other cards retain
        -- their independent selection callbacks.
        group[#group+1]=(inlineArrow or (active and not expanded)) and card or tap(card,selectCard)
        if i<=#page and page[i].kind=='card' then group[#group+1]=gap(px(5)) end
    end
    -- Record the prefix without measuring the still-mutable VerticalGroup.
    local cards_end=#group
    if i<=#page and i>1 then
        group[#group+1]=gap(px(4));group[#group+1]=line(w,border);group[#group+1]=gap(px(3))
    end
    -- Measure the longest displayed label using the configured font. Keep
    -- a useful value column, reducing label size only if a whole label cannot
    -- fit in that bounded column. All labels on this page share a width.
    local iconW,iconPad=px(14),px(2)
    local iw,lg=iconW+2*(iconPad+border),px(5)
    local labelLimit=math.max(1,math.floor((w-iw-3*lg-border)*.43))
    local labelSize=detail
    local lw=math.min(labelLimit,math.floor(w*.205))
    if i<=#page then
        local function measured(n)
            local widest=0
            for j=i,#page do
                local label=page[j].label
                if label then
                    label=label=='Examples' and 'Example' or label
                    local probe=TW:new{text=label,face=face(n),bold=false,padding=0}
                    widest=math.max(widest,probe:getSize().w)
                    if probe.free then probe:free() end
                end
            end
            return widest+px(2)
        end
        local wanted=measured(labelSize)
        while wanted>labelLimit and labelSize>10 do
            labelSize=labelSize-1;wanted=measured(labelSize)
        end
        lw=math.max(lw,math.min(labelLimit,wanted))
    end
    while i<=#page do
        local s=page[i]
        if s.label then
            local remaining=w-iw-lw-3*lg-border
            local label=s.label=='Examples' and 'Example' or s.label
            local labelWidget=text(label,lw,labelSize,face,false)
            local val=text(s.text,remaining,detail,face,false)
            local symbol=frame(detailIcon(icons[s.label] or 'info',iconW),iconPad,border,px(5),BB.COLOR_WHITE)
            local sepH=math.max(labelWidget:getSize().h,val:getSize().h,symbol:getSize().h)
            group[#group+1]=H:new{align='center',symbol,hgap(lg),labelWidget,hgap(lg),line(border,sepH),hgap(lg),val}
        else group[#group+1]=text(s.text,w,detail,face,false) end
        if i<#page then
            group[#group+1]=gap(px(1));group[#group+1]=H:new{hgap(px(21)),line(w-px(21),border)};group[#group+1]=gap(px(1))
        end
        i=i+1
    end
    -- Expanded: collapse control follows the last detail, with no redundant
    -- horizontal line next to the outer popup border. A page without any
    -- card still gets a reachable fallback arrow.
    if expanded or not hasInlineArrow then
        local cards_only=cards_end>0 and cards_end==#group
        -- This control is outside the rounded definition frame. Its surface
        -- must remain white, even on a page containing only definition text.
        local footer=disclosure(w,BB.COLOR_WHITE)
        -- Measure children, not the still-mutable group (native caches offsets).
        if expanded and navigation and navigation.body_height then
            local used=footer:getSize().h
            for _,child in ipairs(group) do used=used+child:getSize().h end
            local extra=navigation.body_height-used
            if extra>0 then group[#group+1]=gap(extra) end
        end
        group[#group+1]=footer
        if cards_only then cards_end=#group end
    end
    -- Height of the gray region; details remain on the white surface.
    group.ai_cards_height=0
    for j=1,cards_end do group.ai_cards_height=group.ai_cards_height+group[j]:getSize().h end
    return group
end
function M.flushCard(page,selected,expanded)
    if expanded or #page==0 then return false end
    for _,b in ipairs(page) do
        if b.kind~='card' or b.index~=selected then return false end
    end
    return true
end
function M.paginate(blocks,w,size,face,px,max_h,selected,first,expanded,navigation)
    return Pages.adaptive(blocks,w,size,face,px,max_h,nil,selected,function(page)
        return M.build(page,w,size,face,px,selected,first,expanded,nil,nil,nil,navigation)
    end)
end
-- Keep the selected definition (including translation and its dots) on every
-- detail page. Only the detail blocks are split; measure the complete composite
-- with its footer on each trial. Return nil when the fixed prefix cannot fit
-- alongside even a single detail glyph: caller retains lossless overflow.
function M.paginateDetails(blocks,w,size,face,px,max_h,selected,first,navigation)
    local prefix,details={},{}
    for _,block in ipairs(blocks) do
        local target=block.kind=='card' and prefix or details
        target[#target+1]=block
    end
    local function compose(part)
        local page={}
        for _,block in ipairs(prefix) do page[#page+1]=block end
        for _,block in ipairs(part) do page[#page+1]=block end
        return page
    end
    local parts=Pages.adaptive(details,w,size,face,px,max_h,nil,selected,function(part)
        return M.build(compose(part),w,size,face,px,selected,first,true,nil,nil,nil,navigation)
    end)
    if not parts or #parts==0 then return nil end
    local pages,height={},0
    for i,part in ipairs(parts) do
        local page=compose(part)
        local widget=M.build(page,w,size,face,px,selected,first,true,nil,nil,nil,navigation)
        height=math.max(height,widget:getSize().h)
        if widget.free then widget:free() end
        pages[i]=page
    end
    return pages,height
end
return M
