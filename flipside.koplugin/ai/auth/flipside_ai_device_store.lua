-- Prefer verifiably private OAuth storage. An independent KOReader-native
-- local settings file is an explicitly consented fallback, never synced.
local M={}
local Native=require('flipside_ai_local_settings')
local NATIVE_FILE='flipside_ai_codex_session.lua'
local fallbackAllowed=false
local storageMode
function M.allowSettingsFallback() fallbackAllowed=true end
function M.storageLocation() return storageMode end
local function nativeRecord()
    return Native.read(NATIVE_FILE,'session')
end
local function validModel(model)
    if type(model)=='string' and #model<=128 and model:match('^[%w][%w%._%-]*$') then return model end
end

local function protected(fn,...)
    local ok,a,b=pcall(fn,...); if ok then return a,b end; return nil,'private_storage_unavailable'
end
local function setup()
    local D=require('device'); local base
    if D.isAndroid and D:isAndroid() then
        local dir=require('android').dir
        if type(dir)=='string' then
            local app=dir:match('^(/data/user/%d+/[%w._%-]+)/') or dir:match('^(/data/data/[%w._%-]+)/')
                or dir:match('^(/data/user/%d+/[%w._%-]+)$') or dir:match('^(/data/data/[%w._%-]+)$')
            if app then base=app..'/files' end
        end
    elseif D.isKindle and D:isKindle() then base='/var/local' end
    if not base then return nil end
    local lfs=require('libs/libkoreader-lfs'); local ffi=require('ffi')
    pcall(ffi.cdef,'int chmod(const char *path, unsigned int mode);')
    pcall(ffi.cdef,'unsigned int geteuid(void);')
    local uid=tonumber(ffi.C.geteuid())
    local dir=base..'/flipside-ai-private'
    local a=lfs.symlinkattributes(dir)
    if not a then
        if not lfs.mkdir(dir) then return nil end
        if ffi.C.chmod(dir,448)~=0 then return nil end
        a=lfs.symlinkattributes(dir)
    end
    if not a or a.mode~='directory' or a.uid~=uid then return nil end
    -- An interrupted first creation can leave our own directory at the umask
    -- default. Tighten it in place, never follow a symlink or change ownership.
    if a.permissions~='rwx------' then
        if ffi.C.chmod(dir,448)~=0 then return nil end
        a=lfs.symlinkattributes(dir)
        if not a or a.mode~='directory' or a.uid~=uid or a.permissions~='rwx------' then return nil end
    end
    return dir..'/codex-device-session.json',lfs,ffi,uid
end
local function safeFile(lfs,path,uid)
    local a=lfs.symlinkattributes(path)
    return a and a.mode=='file' and a.uid==uid and a.permissions=='rw-------' and (not a.nlink or a.nlink==1)
end
local function read()
    local path,lfs,_,uid=setup(); if not path then return nil,'private_storage_unavailable' end
    if not lfs.symlinkattributes(path) then return nil,'not_saved' end
    if not safeFile(lfs,path,uid) then return nil,'private_storage_unavailable' end
    local f=io.open(path,'rb'); if not f then return nil,'private_storage_unavailable' end
    local s=f:read(131073); f:close(); if not s or #s>131072 then return nil,'invalid_saved_session' end
    local json=require('json'); local d=json.decode; local v=d(s,type(d)=='table' and d.simple or nil)
    if type(v)~='table' or v.version~=1 or not require('flipside_ai_device_auth').validStored(v.account) then return nil,'invalid_saved_session' end
    local model=v.model; if type(model)~='string' or #model>128 or not model:match('^[%w][%w%._%-]*$') then model=nil end
    return v.account,model
end
function M.load()
    local record,err=nativeRecord()
    if record then
        if record.version~=1 then return nil,'invalid_saved_session' end
        if record.disconnected==true then return nil,'not_saved' end
        if not require('flipside_ai_device_auth').validStored(record.account) then return nil,'invalid_saved_session' end
        storageMode='settings'; return record.account,validModel(record.model)
    elseif err~='not_saved' and err~='native_unavailable' then
        return nil,'private_storage_unavailable'
    end
    local account,model=protected(read)
    if account then storageMode='private' end
    return account,model
end
local function save(account,model)
    if not require('flipside_ai_device_auth').validStored(account) then return nil,'invalid_saved_session' end
    local path,lfs,ffi,uid=setup(); if not path then return nil,'private_storage_unavailable' end
    if lfs.symlinkattributes(path) and not safeFile(lfs,path,uid) then return nil,'private_storage_unavailable' end
    local tmp=path..'.tmp'; if lfs.symlinkattributes(tmp) then if not safeFile(lfs,tmp,uid) or not os.remove(tmp) then return nil,'private_storage_unavailable' end end
    local raw=require('json').encode({version=1,account=account,model=model})
    if type(raw)~='string' or #raw>131072 then return nil,'invalid_saved_session' end
    local f=io.open(tmp,'wb'); if not f then return nil,'private_storage_unavailable' end
    if ffi.C.chmod(tmp,384)~=0 or not safeFile(lfs,tmp,uid) then f:close(); os.remove(tmp); return nil,'private_storage_unavailable' end
    local w=f:write(raw); local c=f:close()
    if not w or not c or not os.rename(tmp,path) then os.remove(tmp); return nil,'private_storage_unavailable' end
    return true
end
function M.save(account,model)
    if not require('flipside_ai_device_auth').validStored(account) then return nil,'invalid_saved_session' end
    local record,err=nativeRecord()
    -- Once chosen, the native file is authoritative. Never fall back to an
    -- older private token after a renewal or explicit disconnect.
    if not record and (err=='not_saved' or err=='native_unavailable') then
        local ok,reason=protected(save,account,model)
        if not ok and reason=='private_storage_unavailable' then
            ok,reason=protected(save,account,model)
        end
        if ok then storageMode='private';return true end
        if not fallbackAllowed then return nil,reason end
    elseif not fallbackAllowed and not (record and record.version==1 and not record.disconnected
        and require('flipside_ai_device_auth').validStored(record.account)) then
        return nil,'private_storage_unavailable'
    end
    if Native.write(NATIVE_FILE,'session',{version=1,account=account,model=validModel(model)}) then
        storageMode='settings'; return true
    end
    return nil,'private_storage_unavailable'
end
function M.clear()
    local record,err=nativeRecord()
    local nativeOK=true
    if record or (err~='not_saved' and err~='native_unavailable') then
        nativeOK=Native.write(NATIVE_FILE,'session',{version=1,disconnected=true})==true
    end
    storageMode=nil;fallbackAllowed=false
    local privateOK,reason=protected(function()
        local path,lfs,_,uid=setup(); if not path then return nil,'private_storage_unavailable' end
        for _,p in ipairs({path,path..'.tmp'}) do
            if lfs.symlinkattributes(p) and (not safeFile(lfs,p,uid) or not os.remove(p)) then return nil,'private_storage_unavailable' end
        end
        return true
    end)
    if nativeOK and (privateOK or record) then return true end
    return nil,reason or 'private_storage_unavailable'
end
return M
