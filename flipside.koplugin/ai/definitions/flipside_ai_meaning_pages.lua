-- AI saved-meaning presentation only. Measured pages, never a scroll widget.
local M={}
local groups={
    {Translation=true,Pronunciation=true},
    {Example=true,Examples=true,Collocations=true,['Usage notes']=true},
    {Synonyms=true,Antonyms=true,['Word forms']=true,General=true},
}
local function ordered(data)
    local out={{text=data.sections[1].text,primary=true,pos=data.pos,group=1}}
    for k,g in ipairs(groups) do
        for _,s in ipairs(data.sections) do
            if g[s.label] then out[#out+1]={label=s.label,text=s.text,group=k} end
        end
    end
    for i=2,#data.sections do
        local s=data.sections[i]; local found=false
        for _,g in ipairs(groups) do if g[s.label] then found=true end end
        if not found then out[#out+1]={label=s.label,text=s.text,group=3} end
    end
    return out
end
local function dispose(w) if w.free then w:free() end end
function M.build(page,w,size,face,scale,select,selected)
    local V=require('ui/widget/verticalgroup')
    local T=require('ui/widget/textboxwidget')
    local S=require('ui/widget/verticalspan')
    local group=V:new{align='left'}
    local small=math.max(12,math.floor(size*.78))
    local detail=math.max(12,math.floor(size*.88))
    local function add(text,n,bold,align)
        group[#group+1]=T:new{text=text,width=w,face=face(n),bold=bold,
            alignment=align or 'left',justified=false}
    end
    local function gap(n) group[#group+1]=S:new{width=math.max(1,scale(n))} end
    for i,s in ipairs(page) do
        if i>1 then gap(7) end
        if s.number then
            local heading=tostring(s.number)..'.'..(s.pos and '  '..s.pos or '')
            if select then
                local idx=s.index
                local B=require('ui/widget/button')
                group[#group+1]=B:new{text=heading..(idx==selected and '  ✓' or '')..'  ›',width=w,
                    text_font_face='smallinfofont',text_font_size=small,text_font_bold=true,
                    bordersize=0,padding_h=0,padding_v=scale(3),align='left',callback=function() select(idx) end}
            else add(heading,small,true,'left') end
            gap(3)
        elseif s.pos then add(s.pos,small,false,'center'); gap(3) end
        if s.label then add(s.label,small,true); gap(2) end
        add(s.text,s.primary and size or detail,false,s.primary and not s.number and 'center' or 'left')
    end
    return group
end
local function copyWith(s,t,continued)
    return {text=t,primary=s.primary,label=s.label,pos=not continued and s.pos or nil,group=s.group,number=s.number,index=s.index,kind=s.kind}
end
-- Split only at UTF-8 character boundaries. Prefer a nearby whitespace break;
-- no characters are dropped, even for exceptionally long single tokens.
local function ends(s)
    local a={}
    for i=1,#s do
        local b=s:byte(i+1)
        if not b or b<128 or b>=192 then a[#a+1]=i end
    end
    return a
end
local function paginate(blocks,w,size,face,scale,max_h,select,selected,group_breaks,builder)
    local pages,page={},{}
    local function fits(p)
        local widget=builder and builder(p) or M.build(p,w,size,face,scale,select,selected)
        local h=widget:getSize().h; dispose(widget)
        return h<=max_h
    end
    local function flush() if #page>0 then pages[#pages+1]=page; page={} end end
    for _,s in ipairs(blocks) do
        if group_breaks and #page>0 and page[1].group~=s.group then flush() end
        local remaining=s.text
        local continued=false
        while #remaining>0 do
            local block=copyWith(s,remaining,continued)
            page[#page+1]=block
            if fits(page) then break end
            page[#page]=nil
            if #page>0 then
                flush()
            else
                local boundaries=ends(remaining)
                local lo,hi,best=1,#boundaries,0
                while lo<=hi do
                    local mid=math.floor((lo+hi)/2)
                    if fits({copyWith(s,remaining:sub(1,boundaries[mid]),continued)}) then
                        best=mid; lo=mid+1
                    else hi=mid-1 end
                end
                -- Caller retries with a smaller font if even one glyph and
                -- its label do not fit. Never silently truncate the content.
                if best==0 then return nil end
                local cut=boundaries[best]
                local near=remaining:sub(1,cut):match('^.*()%s')
                if near and near>=cut*.65 then cut=near end
                page[1]=copyWith(s,remaining:sub(1,cut),continued)
                flush(); remaining=remaining:sub(cut+1); continued=true
            end
        end
    end
    flush()
    return pages
end
function M.paginate(data,w,size,face,scale,max_h)
    return paginate(ordered(data),w,size,face,scale,max_h,nil,nil,true)
end
-- Only AI rows are grouped; manual and dictionary entries retain their original order.
function M.run(list,index)
    if not list[index] or not list[index].ai_key then return index,index end
    local first,last=index,index
    while first>1 and list[first-1].ai_key do first=first-1 end
    while last<#list and list[last+1].ai_key do last=last+1 end
    return first,last
end
function M.blocks(list,first,last,index,tab,parse,word)
    local out={}
    local function data(i)
        local row=list[i]
        return parse(row.text,row.target or word) or {sections={{text=row.text}}}
    end
    if tab=='details' then
        local d=data(index)
        for i=2,#d.sections do
            local s=d.sections[i]
            if s.label~='Translation' and s.label~='General' then out[#out+1]={label=s.label,text=s.text} end
        end
        if #out==0 then out[1]={text='No additional details saved.'} end
    else
        for i=first,last do
            local d=data(i)
            out[#out+1]={number=i-first+1,index=i,pos=d.pos,text=d.sections[1].text,primary=true}
            for j=2,#d.sections do
                local s=d.sections[j]
                if s.label=='Translation' or s.label=='General' then
                    out[#out+1]={label=s.label=='General' and 'General meaning' or s.label,text=s.text,index=i}
                end
            end
        end
    end
    return out
end
function M.adaptive(blocks,w,size,face,scale,max_h,select,selected,builder)
    return paginate(blocks,w,size,face,scale,max_h,select,selected,false,builder)
end
return M
