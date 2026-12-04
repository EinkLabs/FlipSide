-- Independent local AI configuration. Not part of FlipSide cloud sync.
local P = require('flipside_ai_providers')
local models = require('flipside_ai_models')
local C = {}
local Prefs = require('flipside_ai_preferences')
local LIMIT = 256 * 1024
local Native = require('flipside_ai_local_settings')
local NATIVE_FILE = 'flipside_ai_settings.lua'
local function path() return Native.path('flipside_ai_local.json') end
local function trim(s) return type(s)=='string' and s:match('^%s*(.-)%s*$') or '' end
function C.validModel(s)
    return type(s)=='string' and #s>0 and #s<=256 and s:match('^[%w][%w%._:/%-]*$') ~= nil
end
function C.validKey(s)
    return type(s)=='string' and #s<=8192 and not s:find('[%c%s]')
end
function C.models(id)
    local out={}; for _,v in ipairs(models[id] or {}) do if C.validModel(v) then out[#out+1]=v end end
    return out
end
local function default()
    local out={provider='openai', profiles={}, faster_models=true, definition_language='English', definition_source='api'}
    out.model_auto_update=true;out.model_update_days=7
    Prefs.normalize(out,{})
    return out
end
local function validBatch(field,value)
    if require('flipside_ai_batch_recovery').validPreference(field,value) then return true end
    if field=='batch_mode' then return value=='generate' or value=='add' end
    if field=='scope' then return value=='all' or value=='book' or value=='collection' end
    if field=='quantity' then return type(value)=='number' and value%1==0 and value>=1 and value<=5 end
    if field=='definition_language' then return require('flipside_ai_context').validLanguage(value) end
    return Prefs.valid(field,value)
end
local function batchOverrides(data)
    local out={}
    if type(data)=='table' then
        for field,value in pairs(data) do if validBatch(field,value) then out[field]=value end end
    end
    return out
end
function C.batch(cfg)
    local out={};for field,value in pairs(cfg) do out[field]=value end
    local b=batchOverrides(cfg.batch)
    for field,value in pairs(b) do if field~='scope' and field~='quantity' then out[field]=value end end
    return out,b.scope or 'all',Prefs.quantity(out.definition_type,b.quantity)
end
function C.updateBatch(cfg,field,value)
    if not validBatch(field,value) then return false,'invalid_setting' end
    local b=batchOverrides(cfg.batch)
    if field=='quantity' and Prefs.isMixed(b.definition_type or cfg.definition_type) then
        if value~=3 then return false,'mixed_quantity_locked' end;return true
    end
    b[field]=value;cfg.batch=b;return true
end
-- Auto preferences are frozen on first explicit edit/activation; legacy hidden
-- development toggles retain their former Batch defaults until configured.
function C.auto(cfg)
    if type(cfg.auto)~='table' then return C.batch(cfg) end
    local out={};for k,v in pairs(cfg) do out[k]=v end
    local a=batchOverrides(cfg.auto)
    for k,v in pairs(a) do if k~='scope' and k~='quantity' then out[k]=v end end
    return out,'all',Prefs.quantity(out.definition_type,a.quantity)
end
function C.initAuto(cfg)
    if type(cfg.auto)=='table' then return end
    local p,_,n=C.batch(cfg)
    local a={quantity=Prefs.isMixed(p.definition_type) and (batchOverrides(cfg.batch).quantity or 1) or n}
    for k,v in pairs(p) do if k~='scope' and k~='quantity' and k~='batch_mode' and validBatch(k,v) then a[k]=v end end
    a.batch_auto_recovery=p.batch_auto_recovery~=false
    a.batch_final_retry=p.batch_final_retry~=false
    a.batch_max_attempts=require('flipside_ai_batch_recovery').attemptLimit(p)
    -- Batch permission is not permission for unattended automatic spending.
    a.batch_model_fallback=false;a.batch_adaptive_recovery=false
    cfg.auto=a
end
function C.updateAuto(cfg,field,value)
    if field=='scope' or field=='batch_mode' or not validBatch(field,value) then return false,'invalid_setting' end
    C.initAuto(cfg)
    local p=C.auto(cfg)
    if field=='quantity' and Prefs.isMixed(p.definition_type) then
        if value~=3 then return false,'mixed_quantity_locked' end;return true
    end
    cfg.auto[field]=value;return true
end
local function normalize(data)
    if type(data)~='table' or not P.get(data.provider) or type(data.profiles)~='table' then return nil end
    local out=default(); out.provider=data.provider
    -- Default on for new or missing preferences; preserve explicit user choices.
    if type(data.faster_models)=='boolean' then out.faster_models=data.faster_models end
    if require('flipside_ai_context').validLanguage(data.definition_language) then out.definition_language=data.definition_language end
    if type(data.model_auto_update)=='boolean' then out.model_auto_update=data.model_auto_update end
    if data.model_update_days==1 or data.model_update_days==7 or data.model_update_days==30 then out.model_update_days=data.model_update_days end
    Prefs.normalize(out,data)
    -- Foreground recovery preferences are independent of Batch and Auto.
    if type(data.manual_quantity)=='number' and data.manual_quantity%1==0 and data.manual_quantity>=1 and data.manual_quantity<=5 then out.manual_quantity=data.manual_quantity end
    if type(data.manual_auto_recovery)=='boolean' then out.manual_auto_recovery=data.manual_auto_recovery end
    if type(data.manual_max_attempts)=='number' and data.manual_max_attempts%1==0 and data.manual_max_attempts>=1 and data.manual_max_attempts<=3 then out.manual_max_attempts=data.manual_max_attempts end
    local batch=batchOverrides(data.batch);if next(batch) then out.batch=batch end
    if type(data.auto)=='table' then out.auto=batchOverrides(data.auto);out.auto.scope=nil;out.auto.batch_mode=nil end
    if data.definition_source=='subscription' then out.definition_source='subscription' end
    for _,p in ipairs(P.list()) do
        local profile=data.profiles[p.id]
        if type(profile)=='table' then
            out.profiles[p.id]={model=C.validModel(profile.model) and profile.model or nil,
                key=C.validKey(profile.key) and profile.key or nil}
        end
    end
    return out
end
local function loadLegacy()
    local ok, value, err=pcall(function()
        local f, msg, errno=io.open(path(),'rb')
        if not f then if errno==2 then return nil,'not_saved' end; return nil,'settings_unavailable' end
        local raw=f:read(LIMIT+1); f:close()
        if not raw or #raw>LIMIT then return nil,'settings_invalid' end
        local d=require('json').decode
        local decoded=d(raw,type(d)=='table' and d.simple or nil)
        local cfg=normalize(decoded)
        if not cfg then return nil,'settings_invalid' end
        return cfg
    end)
    if not ok then return nil,'settings_invalid' end
    return value,err
end
-- Migrate a valid existing JSON record only when native storage has no record.
-- An unreadable native record is an error, never a reason to replace it with defaults.
function C.load()
    if Native.available() then
        local data,err=Native.read(NATIVE_FILE,'configuration')
        if data then
            local cfg=normalize(data)
            if cfg then return cfg end
            return nil,'settings_invalid'
        elseif err~='not_saved' then return nil,err end
    end
    local cfg,err=loadLegacy()
    if not cfg then if err=='not_saved' then return default() end;return nil,err end
    if Native.available() and Native.write(NATIVE_FILE,'configuration',cfg) then
        -- Native record is now authoritative. Do not leave stale API keys in JSON.
        os.remove(path())
    end
    return cfg
end
-- Notify the coordinator after a committed access change. In file-manager
-- settings the worker may not be loaded yet; require it only when Auto AI is
-- enabled and the normal card bridge is available.
-- No credentials or fingerprints leave this module; unrelated preferences do
-- not grant a retry. Auth menus call this after an explicit successful login
-- or a changed model on the active platform.
local function recoveryEnabled()
    return G_reader_settings and G_reader_settings:readSetting('flipside_auto_ai_enabled')==true
        and type(package.loaded.flipside_flashcards_menu_api)=='table'
end
local function recoveryWorker()
    local worker=package.loaded.flipside_ai_auto_worker
    if not worker and recoveryEnabled() then
        local ok,w=pcall(require,'flipside_ai_auto_worker');if ok then worker=w end
    end
    return worker
end
function C.notifyAutoAccessChanged(route)
    if route then
        local cfg=C.load()
        if not cfg or cfg.definition_source~='subscription' then return end
        local D=require('device')
        local active=D.isKindle and D:isKindle() and 'device' or 'siwc'
        if active~=route then return end
    end
    local worker=recoveryWorker()
    if type(worker)~='table' or not worker.accessChanged then return end
    local ok=pcall(worker.accessChanged)
    if not ok then pcall(function() require('flipside_ai_batch_diagnostics').trace('recovery_notification_exception') end) end
end
local function accessChanged(before,after)
    if not before then return true end
    if before.definition_source~=after.definition_source then return true end
    if after.definition_source=='subscription' then
        return before.faster_models~=after.faster_models
    end
    local F=require('flipside_ai_fast')
    local a,b=F.profile(C.profile(before)),F.profile(C.profile(after))
    return a.provider~=b.provider or a.key~=b.key or a.model~=b.model
end
-- Manual inference supplies a process-local proof only after parsing a valid
-- definition. Re-read persisted preferences; reject stale/other-route replies.
-- Proofs are never persisted, logged, or sent to the worker.
function C.notifyAutoManualSuccess(request,proof)
    if type(proof)~='function' or (not package.loaded.flipside_ai_auto_worker and not recoveryEnabled()) then return false end
    local current=C.load()
    if not current or accessChanged(request,current) or not proof() then return false end
    local worker=recoveryWorker()
    if type(worker)~='table' or type(worker.manualSucceeded)~='function' then return false end
    local ok,resumed=pcall(worker.manualSucceeded)
    if not ok then
        pcall(function() require('flipside_ai_batch_diagnostics').trace('recovery_notification_exception') end)
        return false
    end
    return resumed
end
function C.save(cfg)
    local normalized=normalize(cfg)
    if not normalized then return false,'settings_invalid' end
    local worker=package.loaded.flipside_ai_auto_worker
    local notify=(type(worker)=='table' and worker.accessChanged) or recoveryEnabled()
    local before=notify and C.load() or nil
    local ok, result=pcall(function()
        if Native.available() then
            local stored=Native.write(NATIVE_FILE,'configuration',normalized)
            if stored then os.remove(path()) end
            return stored
        end
        local dest=path(); local tmp=dest..'.tmp'
        local raw=require('json').encode(normalized)
        if type(raw)~='string' or #raw>LIMIT then return false end
        -- Best effort restrictive permissions; shared device storage may ignore chmod.
        local f=io.open(tmp,'wb'); if not f then return false end
        local ffi_ok,ffi=pcall(require,'ffi')
        if ffi_ok then pcall(function() ffi.cdef('int chmod(const char *path, unsigned int mode);'); ffi.C.chmod(tmp,384) end) end
        local written=f:write(raw); local closed=f:close()
        if not written or not closed then os.remove(tmp); return false end
        if not os.rename(tmp,dest) then os.remove(tmp); return false end
        return true
    end)
    if not ok or not result then return false,'settings_write_failed' end
    if notify then
        local compared,changed=pcall(accessChanged,before,normalized)
        if compared and changed then pcall(C.notifyAutoAccessChanged) end
    end
    return true
end
function C.profile(cfg,id)
    id=id or cfg.provider
    local p=cfg.profiles[id] or {}
    return {provider=id,model=p.model or C.models(id)[1],key=p.key or '',faster_models=cfg.faster_models==true}
end
-- Local preflight only: no API call, model discovery, login prompt or secret logging.
-- Match the existing manual generation route (including its default API model).
function C.autoReadiness(cfg)
    if cfg.definition_source=='subscription' then
        local D=require('device')
        if D.isKindle and D:isKindle() then
            return require('flipside_ai_device_menu').localReadiness()
        end
        return require('flipside_ai_siwc_menu').localReadiness()
    end
    if not P.get(cfg.provider) then return false,'waiting_setup' end
    local p=C.profile(cfg)
    if not C.validKey(p.key) or p.key=='' then return false,'waiting_setup' end
    if not C.validModel(require('flipside_ai_fast').profile(p).model) then return false,'waiting_model' end
    return true
end
function C.update(cfg,field,value)
    if field=='model_auto_update' then if type(value)~='boolean' then return false,'invalid_setting' end;cfg[field]=value;return true end
    if field=='model_update_days' then if value~=1 and value~=7 and value~=30 then return false,'invalid_setting' end;cfg[field]=value;return true end
    if field=='manual_quantity' then
        if type(value)~='number' or value%1~=0 or value<1 or value>5 then return false,'invalid_setting' end
        if Prefs.isMixed(cfg.definition_type) then
            if value~=3 then return false,'mixed_quantity_locked' end;return true
        end
        cfg[field]=value;return true
    end
    if field=='manual_auto_recovery' or field=='manual_max_attempts' then
        if field=='manual_auto_recovery' then
            if type(value)~='boolean' then return false,'invalid_setting' end
        elseif type(value)~='number' or value%1~=0 or value<1 or value>3 then return false,'invalid_setting' end
        cfg[field]=value;return true
    end
    if Prefs.get(field) then
        if not Prefs.valid(field,value) then return false,'invalid_setting' end
        cfg[field]=value; return true
    end
    if field=='definition_language' then
        if not require('flipside_ai_context').validLanguage(value) then return false,'invalid_setting' end
        cfg.definition_language=value; return true
    end
    if field=='definition_source' then
        if value~='api' and value~='subscription' then return false,'invalid_setting' end
        cfg.definition_source=value; return true
    end
    if field=='faster_models' then
        if type(value)~='boolean' then return false,'invalid_setting' end
        cfg.faster_models=value; return true
    end
    if field=='provider' then if not P.get(value) then return false,'invalid_provider' end; cfg.provider=value; return true end
    if field~='model' and field~='key' then return false,'invalid_setting' end
    value=trim(value)
    if field=='model' and not C.validModel(value) then return false,'invalid_model' end
    if field=='key' and not C.validKey(value) then return false,'invalid_key' end
    local p=cfg.profiles[cfg.provider] or {}; cfg.profiles[cfg.provider]=p
    p[field]=value~='' and value or nil
    return true
end
return C
