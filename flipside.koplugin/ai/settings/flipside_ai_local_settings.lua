-- KOReader-native local persistence. No provider requests, logging or sync.
local M={}
local function backend()
    local ok,S=pcall(require,'luasettings')
    if ok and type(S)=='table' and type(S.open)=='function' then return S end
end
function M.available() return backend()~=nil end
function M.path(name)
    local D=require('datastorage'); local dir=D:getSettingsDir()
    -- DataStorage may expose ./settings on Kindle. Anchor it to the data root,
    -- not a plugin directory or a later worker's current working directory.
    if dir:sub(1,1)~='/' and D.getFullDataDir and D.getDataDir then
        local base,full=D:getDataDir(),D:getFullDataDir()
        if type(base)=='string' and type(full)=='string' and full:sub(1,1)=='/'
            and dir:sub(1,#base+1)==base..'/' then
            dir=full..dir:sub(#base+1)
        end
    end
    return dir..'/'..name
end
local function exists(path)
    local f,_,errno=io.open(path,'rb')
    if f then f:close();return true end
    if errno==2 then return false end
    -- KOReader's lfs distinguishes missing files on platforms whose io.open
    -- doesn't return errno. Never treat an unreadable existing file as absent.
    local ok,lfs=pcall(require,'libs/libkoreader-lfs')
    if ok and lfs.symlinkattributes then
        local a,_,code=lfs.symlinkattributes(path)
        if a then return true end
        if code==2 then return false end
    end
    return nil
end
function M.read(name,key)
    local S=backend(); if not S then return nil,'native_unavailable' end
    local ok,value,err=pcall(function()
        local path=M.path(name)
        local a,b=exists(path),exists(path..'.old')
        if a==false and b==false then return nil,'not_saved' end
        if a==nil and b~=true or b==nil and a~=true then return nil,'settings_unavailable' end
        local settings=S:open(path)
        local v=settings:readSetting(key)
        if type(v)~='table' then return nil,'settings_invalid' end
        return v
    end)
    if not ok then return nil,'settings_unavailable' end
    return value,err
end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~='table' then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
function M.write(name,key,value)
    local S=backend();if not S then return false,'native_unavailable' end
    local ok,result=pcall(function()
        local path=M.path(name)
        local settings=S:open(path)
        settings:saveSetting(key,value)
        settings:flush()
        -- LuaSettings:flush() alone is not a success proof. Reopen from disk.
        local verified=M.read(name,key)
        if not equal(verified,value) then return false end
        -- A previous copy can contain replaced or explicitly deleted secrets.
        -- Keep it until the new record has been verified, then remove it.
        -- Best effort on FAT/shared storage, as with the existing API JSON.
        os.remove(path..'.old')
        return true
    end)
    if not ok or not result then return false,'settings_write_failed' end
    return true
end
return M
