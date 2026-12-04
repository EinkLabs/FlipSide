-- Bounded parent-side breadcrumbs. Never log prompts, credentials or raw exceptions.
local M={}
local allowed={}
for stage in ('start_pressed queue_create_begin queue_create_ok queue_create_failed queue_create_exception runner_start_begin runner_start_ok runner_start_failed runner_start_exception progress_view_begin progress_view_ok progress_view_failed claim_begin claim_ok claim_failed prepare_begin prepare_ok generate_begin generate_returned generate_failed fork_begin fork_ok fork_failed poll_begin worker_finished runner_exception callback_exception callback_notification_exception recovery_notification_exception finish_exception finish_discard_begin finish_discard_failed finish_discard_ok finish_render_ok finish_confirm_show finish_confirm_accept finish_confirm_cancel finish_confirm_closed finish_scan_begin finish_scan_failed'):gmatch('%S+') do allowed[stage]=true end
function M.trace(stage)
    if not allowed[stage] then return end
    pcall(function()
        local line='FlipSide Batch AI Define | '..stage
        local ok,l=pcall(require,'logger');if ok and l.info then pcall(l.info,line) end
        local path=require('datastorage'):getSettingsDir()..'/flipside_ai_crash.log'
        local old=io.open(path,'rb');if old then local n=old:seek('end');old:close();if n and n>=131072 then os.rename(path,path..'.1') end end
        local f=io.open(path,'ab');if f then f:write(os.date('%Y-%m-%d %H:%M:%S')..' '..line..'\n');f:close() end
    end)
end
return M
