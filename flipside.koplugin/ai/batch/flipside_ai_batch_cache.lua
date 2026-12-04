-- One bounded, process-local discovery plan. Never written to disk.
-- All in-process vocabulary/meaning mutations invalidate this cache. File
-- identities and the SQLite header also detect replacements and outside edits.
local M={}
local epoch=0
local cached
function M.invalidate() epoch=epoch+1;cached=nil end
function M.drop() cached=nil end
local function fileStamp(lfs,path,kind)
    local f,_,errno=io.open(path,'rb')
    if not f then if kind~='db' and errno==2 then return 'missing' end;return nil end
    local ok,result=pcall(function()
        local a=lfs.attributes(path)
        if type(a)~='table' or a.mode~='file' or type(a.size)~='number' then return nil end
        if kind=='journal' then return a.size==0 and 'empty' or nil end
        if type(a.ino)~='number' or a.ino<=0 or type(a.dev)~='number' or type(a.modification)~='number' or type(a.change)~='number' then return nil end
        local header=''
        if kind=='db' then
            header=f:read(100)
            if not header or #header~=100 or header:sub(1,16)~='SQLite format 3\0' then return nil end
        end
        return table.concat({a.dev,a.ino,a.size,a.modification,a.change},':')..':'..header
    end)
    f:close()
    return ok and result or nil
end
local function framed(v) v=tostring(v or '');return #v..':'..v end
function M.revision(opts)
    local ok,token=pcall(function()
        local lfs=require('libs/libkoreader-lfs')
        local dir=require('datastorage'):getSettingsDir()
        local db=dir..'/flipside/vocabulary_builder.sqlite3'
        -- No claim of freshness while a nonempty journal or WAL exists.
        local parts={fileStamp(lfs,db,'db'),fileStamp(lfs,db..'-wal','journal'),fileStamp(lfs,db..'-journal','journal'),
            fileStamp(lfs,dir..'/flipside/saved_dictionary_meanings.lua','meaning'),
            fileStamp(lfs,dir..'/flipside_ai_context_meanings.json','meaning')}
        local out={framed(epoch),framed(dir),framed(opts.scope),framed(opts.mode)}
        local filter=opts.filter or {}
        if opts.scope=='book' then out[#out+1]=framed(opts.book)
        elseif opts.scope=='collection' then
            out[#out+1]=framed(filter.kind);out[#out+1]=framed(filter.book)
            if filter.kind=='today' or filter.kind=='yesterday' then out[#out+1]=framed(os.date('%Y-%m-%d')) end
        end
        for i=1,5 do if not parts[i] then return nil end;out[#out+1]=framed(parts[i]) end
        return table.concat(out)
    end)
    return ok and token or nil
end
function M.get(token,source)
    if token and cached and cached.token==token and cached.source==source then return cached.plan end
    cached=nil
end
function M.put(token,source,plan)
    cached=nil
    if not token or type(plan)~='table' or type(plan.tasks)~='table' or #plan.tasks>512 or plan.mode=='add' then return end
    -- Cap retained context text and entry count independently of catalog size.
    local bytes=0
    for _,t in ipairs(plan.tasks) do
        bytes=bytes+#(t.word or '')+#(t.context_key or '')
        for _,v in pairs(t.context or {}) do if type(v)=='string' then bytes=bytes+#v end end
        if bytes>512*1024 then return end
    end
    cached={token=token,source=source,plan=plan}
end
return M
