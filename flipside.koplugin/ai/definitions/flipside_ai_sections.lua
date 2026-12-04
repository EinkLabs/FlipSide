-- Presentation only: parse the existing string format without rewriting storage.
local M={}
local labels={General=true,Examples=true,Example=true,Synonyms=true,Translation=true,
    Pronunciation=true,['Usage notes']=true,Collocations=true,Antonyms=true,['Word forms']=true}
local function trim(s) return (s:match('^%s*(.-)%s*$')) end
function M.parse(value,target)
    if type(value)~='string' then return nil end
    local head,body=value:match('^(.-)%s+—%s+(.+)$')
    if not head then return nil end
    local word,pos=head:match('^(.-),%s*(.+)$')
    word=word or head
    if word~=target then return nil end
    local out={word=word,pos=pos,sections={}}
    -- Only split at recognized field names; literal pipes in a definition stay intact.
    local current={text=''}; out.sections[1]=current
    local start=1
    while true do
        local a,b=body:find(' | ',start,true)
        local part=body:sub(start,a and a-1 or #body)
        local label,content=part:match('^([^:]+):%s*(.*)$')
        if start>1 and label and labels[label] and content~='' then
            current={label=label,text=content}; out.sections[#out.sections+1]=current
        else
            current.text=current.text..(start>1 and ' | ' or '')..part
        end
        if not a then break end
        start=b+1
    end
    for _,s in ipairs(out.sections) do s.text=trim(s.text) end
    if out.sections[1].text=='' then return nil end
    return out
end
-- AI Define preview only: do not mutate the parsed fields or stored answer.
function M.preview(data,fallback)
    if data and data.sections and data.sections[1] then
        local notice
        for _,section in ipairs(data.sections) do
            if section.label=='Draft' then notice='Draft: '..section.text end
        end
        return data.sections[1].text,notice
    end
    -- Some providers do not follow the headword format. Preserve literal
    -- pipes while hiding known appended fields from this preview only.
    local value=type(fallback)=='string' and fallback or ''
    local cutoff=#value+1
    local notice
    for _,sep in ipairs({' | ','\n\n'}) do
        local start=1
        while true do
            local a,b=value:find(sep,start,true)
            if not a then break end
            local label=value:sub(b+1):match('^([^:\n|]+):')
            if label and (labels[label] or label=='Draft') then
                cutoff=math.min(cutoff,a)
                if label=='Draft' then notice=trim(value:sub(b+1)) end
            end
            start=b+1
        end
    end
    return trim(value:sub(1,cutoff-1)),notice
end
function M.plain(data,includePos)
    local out={}
    if includePos and data.pos then out[#out+1]=data.pos end
    for _,s in ipairs(data.sections) do
        out[#out+1]=(s.label and s.label..'\n' or '')..s.text
    end
    return table.concat(out,'\n\n')
end
-- Use the caller's existing typeface and size. For long entries the caller
-- falls back to a native scrolling text widget with the same section breaks.
function M.widget(data,w,size,getFace,scale,includePos,bgcolor)
    local V=require('ui/widget/verticalgroup')
    local T=require('ui/widget/textboxwidget')
    local S=require('ui/widget/verticalspan')
    local group=V:new{align='left'}
    local function add(text,n,bold,align)
        group[#group+1]=T:new{text=text,width=w,face=getFace(n),bold=bold,
            alignment=align or 'left',justified=false,bgcolor=bgcolor}
    end
    local function gap(n) group[#group+1]=S:new{width=math.max(1,scale(n))} end
    local small=math.max(12,math.floor(size*.80))
    if includePos and data.pos then add(data.pos,small,false,'center'); gap(8) end
    for i,s in ipairs(data.sections) do
        if i>1 then gap(9) end
        if s.label then add(s.label,small,true); gap(2) end
        add(s.text,s.label and math.max(12,math.floor(size*.90)) or size,false)
    end
    return group
end
return M
