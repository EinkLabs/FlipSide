-- Card-only adapter for the existing saved-meanings popup. Dictionary records
-- retain their original sync and word keys; AI records retain exact contextual keys and their separate cloud snapshot.
local M={}
local Context=require('flipside_ai_context')
local AI=require('flipside_ai_context_store')
local function aiId(lang,text) return 'a:'..#lang..':'..lang..text end
function M.new(native,card,front,hidden)
    local c=Context.capture(card,front,hidden)
    local S={}
    for _,name in ipairs({'getPopupFont','getPopupFontSize','setPopupFont','setPopupFontSize','getCardBackground','setCardBackground'}) do S[name]=native[name] end
    function S.list(word)
        local rows={}
        for _,row in ipairs(native.list(word)) do
            local r={}; for k,v in pairs(row) do r[k]=v end
            r.id='d:'..row.id; r.native_id=row.id; rows[#rows+1]=r
        end
        local ai,read_error,order
        if c then ai,read_error,order=AI.forContext(c) end
        for _,r in ipairs(ai or {}) do
            rows[#rows+1]={id=aiId(r.language,r.text),text=r.text,dictionary='AI · '..r.language,ai_key=r.key,language=r.language,target=c.target}
        end
        if ai and #ai>0 and type(order)=='table' and #order>0 then
            local rank={}; for i,id in ipairs(order) do if type(id)=='string' then rank[id]=i end end
            for i,r in ipairs(rows) do r._order=rank[r.id] or (#order+i) end
            table.sort(rows,function(a,b) return a._order<b._order end)
        end
        return rows,read_error
    end
    function S.get(word)
        local rows,err=S.list(word)
        return rows[1],err
    end
    function S.countForWord(word) return #S.list(word) end
    function S.save(word,text,source)
        local ok,id,created=native.save(word,text,source)
        return ok,ok and 'd:'..id or id,created
    end
    local function find(word,id)
        for _,r in ipairs(S.list(word)) do if r.id==id then return r end end
    end
    function S.update(word,id,text)
        local r=find(word,id); if not r then return false,'Meaning was not found.' end
        if r.native_id then return native.update(word,r.native_id,text) end
        return AI.change(r.ai_key,r.text,text,c,r.language)
    end
    function S.delete(word,id)
        if not id then
            if c then local ok,e=AI.clearContext(c); if not ok then return false,e end end
            if native.get(word) then return native.delete(word) end
            return true
        end
        local r=find(word,id); if not r then return false,'Meaning was not found.' end
        if r.native_id then return native.delete(word,r.native_id) end
        return AI.change(r.ai_key,r.text,nil,c,r.language)
    end
    function S.move(word,id,delta)
        local rows=S.list(word); local pos; local ids={}; local anyAI=false
        for i,r in ipairs(rows) do ids[i]=r.id; if r.id==id then pos=i end; if r.ai_key then anyAI=true end end
        if not pos then return false end
        local other=pos+(delta<0 and -1 or 1)
        if other<1 or other>#rows then return false end
        if not anyAI then return native.move(word,rows[pos].native_id,delta) end
        ids[pos],ids[other]=ids[other],ids[pos]
        return AI.setOrder(c,ids)
    end
    S.aiId=aiId
    return S
end
return M
