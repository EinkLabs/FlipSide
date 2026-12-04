-- FlipSide-only outside dismissal. No KOReader class or UIManager patch.
local M={}
-- Review-only refresh policy at the queue boundary: native widgets can
-- enqueue flashing modes in deferred callbacks, after show/close returns.
-- Keep native paint, geometry, dithering and merging; do not change global
-- refresh settings, driver waveforms, or any requests outside active review.
local refresh_policies=setmetatable({}, {__mode='k'})
local flash_modes={full=true,flashui=true,flashpartial=true,partial=true,
    ['[partial]']=true}
local unpack_values=table.unpack or unpack
local function pack_values(...) return {n=select('#',...),...} end
function M.installReviewRefreshPolicy(ui,device,getOwner)
    if refresh_policies[ui] then return true end
    if type(ui._refresh)~='function' or type(device.hasEinkScreen)~='function'
            or not device:hasEinkScreen() then return false end
    local native=ui._refresh
    local policy={manual=false,inside=false}
    refresh_policies[ui]=policy
    ui._refresh=function(self,mode,...)
        -- The native queue recursively merges overlapping updates. Do not
        -- downgrade an already queued explicit manual full refresh on merge.
        if policy.inside then return native(self,mode,...) end
        local owner=getOwner()
        if flash_modes[mode] and not policy.manual and owner and not owner._closing
                and not owner._sleep_paused and not device.screen_saver_mode
                and not self._entered_poweroff_stage and self:isWidgetShown(owner) then
            mode='ui'
        end
        policy.inside=true
        local result=pack_values(pcall(native,self,mode,...))
        policy.inside=false
        if not result[1] then error(result[2],0) end
        return unpack_values(result,2,result.n)
    end
    return true
end
function M.manualReviewRefresh(ui)
    local policy=refresh_policies[ui]
    if not policy then return ui:setDirty(nil,'full') end
    local prior=policy.manual
    policy.manual=true
    local result=pack_values(pcall(ui.setDirty,ui,nil,'full'))
    policy.manual=prior
    if not result[1] then error(result[2],0) end
    return unpack_values(result,2,result.n)
end
-- One stack rule for FlipSide's retained panels. Ignore only non-interactive
-- paint-only backing widgets, invisible windows and toasts. A native modal
-- remains a barrier even if skip_paint is set: never dispatch through it.
local function visible(w)
    return type(w)=='table' and not w.invisible and not w.toast
        and (not w.skip_paint or w.modal)
end
function M.top(ui)
    local stack=ui._window_stack
    if type(stack)=='table' then
        for i=#stack,1,-1 do
            local w=stack[i] and stack[i].widget
            if visible(w) then return w end
        end
        if #stack>0 then return nil end
    end
    if ui.getTopmostVisibleWidget then return ui:getTopmostVisibleWidget() end
end
function M.isTop(ui,w)
    if type(ui._window_stack)~='table' and not ui.getTopmostVisibleWidget then
        return true -- older adapters without stack introspection
    end
    return M.top(ui)==w
end
-- The sync status is a modal input barrier, not a navigation child.
-- Only the exact floating menu immediately below its own progress window
-- may remain painted; another dialog above it restores ordinary concealment.
function M.retainedPanelVisible(ui, menu)
    local top=M.top(ui)
    if top==menu then return true end
    if not menu._fs_floating_owner or not top or not top.modal
            or top._fs_sync_progress_parent~=menu then return false end
    local stack=ui._window_stack
    if type(stack)~='table' then return false end
    local found=false
    for i=#stack,1,-1 do
        local w=stack[i].widget
        if visible(w) then
            if found then return w==menu end
            if w~=top then return false end
            found=true
        end
    end
    return false
end
-- Review-only rendering policy. The actual stack, not a list of menu names,
-- covers direct, nested, native and asynchronously opened panels. Only the
-- individual saved-definition viewer/editor retains the ornamental frame.
-- A toast or invisible paint-only widget is not a review menu.
-- Return the visible foreground only when the active review is beneath it.
-- Both policies use exactly the same stack and close-exclusion semantics.
local function reviewForeground(ui,owner,exclude)
    if not owner or owner.state ~= 'card' or owner._closing then return nil end
    local stack=ui._window_stack
    if type(stack)~='table' then return nil end
    local foreground
    for i=#stack,1,-1 do
        local w=stack[i] and stack[i].widget
        if w==owner then return foreground end
        if w~=exclude and not foreground and visible(w) then foreground=w end
    end
end
-- A selection handle overlay is modal for input, but not a separate menu.
-- Validate the exact owning dictionary and its position in the live stack.
local function dictionaryParent(ui,owner,foreground,exclude)
    local parent=foreground._fs_dictionary_selection_parent or foreground._fs_dictionary_results_parent
    local kind=foreground._fs_dictionary_selection_parent and 'selection' or 'results'
    local saw_foreground=false
    for i=#(ui._window_stack or {}),1,-1 do
        local w=ui._window_stack[i].widget
        if w==foreground then saw_foreground=true
        elseif w==owner then return
        elseif saw_foreground and w~=exclude and visible(w) then
            -- Native StarDict may insert its lookup progress InfoMessage
            -- while a selected word is being queried. Match only the exact
            -- object registered by this dictionary, not arbitrary InfoMessages.
            if not parent then
                if w._fs_native_results_opening and w.menu_opened and w.menu_opened[foreground] then
                    parent=w;kind='results'
                else
                    local dict=w.ui and w.ui.dictionary
                    if not dict or dict.lookup_progress_msg~=foreground then return end
                    parent=w;kind='lookup'
                end
            end
            if w==parent and w._fs_dictionary_frame_owner==owner
                    and w._flipside_meaning_context=='card' and not w.is_wiki then
                return w,kind
            end
            return
        end
    end
end
local meaningOptionsFooter
function M.reviewVisibility(ui, owner, exclude)
    local foreground=reviewForeground(ui,owner,exclude)
    if not foreground then return 'normal' end
    if foreground._fs_review_delete_card_owner==owner then return 'prompt' end
    if foreground._fs_review_primary_meaning then return 'prompt' end
    if foreground._fs_review_framed_settings_owner==owner then return 'prompt' end
    local parent=dictionaryParent(ui,owner,foreground,exclude)
    if parent and not parent._fs_dictionary_frame_fit_failed then return 'prompt' end
    -- The native dictionary uses the same measured card interior as saved
    -- meanings. Ordinary reading dictionaries and child menus are excluded.
    if foreground._flipside_meaning_context=='card' and not foreground.is_wiki
            and not foreground._fs_dictionary_frame_fit_failed then return 'prompt' end
    local settingsShield=foreground._fs_review_meaning_options_shield
    if foreground._fs_review_meaning_options_fit and settingsShield
            and settingsShield.show_card_behind
            and meaningOptionsFooter(ui,owner,foreground,exclude) then return 'prompt' end
    if foreground._fs_review_meaning_shield and foreground.show_card_behind then
        return 'prompt'
    end
    return 'hidden'
end
-- A compact meaning settings list is owned by its exact live session shield.
-- The shield also spans the close/nextTick/reopen transition between lists.
-- Never grant the exception by title or through unrelated child modals.
meaningOptionsFooter=function(ui,owner,foreground,exclude)
    if foreground._fs_review_meaning_shield and foreground._fs_review_meaning_options_footer then
        return true
    end
    local shield=foreground._fs_review_meaning_options_shield
    if not shield or not shield._fs_review_meaning_shield
            or not shield._fs_review_meaning_options_footer then return false end
    local saw_foreground=false
    for i=#(ui._window_stack or {}),1,-1 do
        local w=ui._window_stack[i].widget
        if w==foreground then saw_foreground=true
        elseif w==owner then return false
        elseif saw_foreground and w~=exclude and visible(w) then
            return w==shield
        end
    end
    return false
end
-- Footer visibility is independent of center visibility. Dictionary viewers,
-- their exact result selectors and owned compact meaning settings preserve
-- the footer, including the exact owned Delete ALL confirmation. Other
-- child modals remain barriers.
-- Suppress identifiable external plugin upgrade announcements only while the
-- review owner is live. Do not intercept ordinary notifications, system
-- warnings, authentication dialogs, or FlipSide's own model updates.
function M.externalUpdateNotice(ui,owner,widget)
    if not owner or owner._closing or type(widget)~='table' or widget==owner
            or not ui:isWidgetShown(owner) then return false end
    local title=type(widget.title)=='string' and widget.title:lower() or ''
    local text=type(widget.text)=='string' and widget.text:lower() or ''
    if title:find('flipside',1,true) or text:match('^flipside[%s:]') then return false end
    -- Explicit signature of KOAssistant's release-notes window (including
    -- when another plugin wraps UIManager.show or uses a deferred callback).
    if title=='koassistant update available' then return true end
    local external=false
    if debug and debug.getinfo then
        for level=2,14 do
            local info=debug.getinfo(level,'S')
            if not info then break end
            local source=(info.source or ''):gsub('\\','/'):lower()
            local plugin=source:match('/([^/]+)%.koplugin/') or source:match('^@([^/]+)%.koplugin/')
            if plugin and plugin~='flipside' then external=true;break end
        end
    end
    -- Never infer an update from the content of a dictionary or arbitrary
    -- notification. Require explicit upgrade language and external origin,
    -- or a title that explicitly identifies a plugin update.
    local announcement=title:match('update available%s*!?$')
        or title:match('updates available%s*!?$')
        or title:match('^new version available%s*!?$')
        or title:match('^plugin updates?%s+available%s*!?$')
    if announcement and (external or title:match('^plugin updates?%s+available%s*!?$')) then return true end
    if external and (text:match('^new version available[!%s]')
            or text:match('^update available[!%s]')
            or text:match('^plugin updates? available[!%s]')) then return true end
    return false
end

-- Empty/finished decks have a different footer (Choose collection, Reload,
-- Close, etc.). The retained main menu must hide it even after a collection
-- or Practice change rebuilds the deck, and while a child covers the menu.
-- Scope to the exact floating owner in the live stack, not a stale flag.
function M.mainReviewMenuOpen(ui, owner, exclude)
    if not owner or owner._closing then return false end
    local found=false
    for i=#(ui._window_stack or {}),1,-1 do
        local w=ui._window_stack[i].widget
        if w==owner then return found end
        if w~=exclude and visible(w) and w._fs_floating_owner==owner then
            found=true
        end
    end
    return false
end

function M.reviewControlsHidden(ui, owner, exclude)
    if owner and owner.state~="card" and M.mainReviewMenuOpen(ui,owner,exclude) then return true end
    if not owner or owner._inspection_cursor then return false end
    local foreground=reviewForeground(ui,owner,exclude)
    if not foreground then return false end
    if foreground._fs_review_delete_card_owner==owner then return false end
    if foreground._fs_review_ai_settings_owner==owner then return false end
    local parent=dictionaryParent(ui,owner,foreground,exclude)
    if parent or meaningOptionsFooter(ui,owner,foreground,exclude) then return false end
    if foreground._fs_review_primary_meaning
        or (foreground._fs_review_meaning_shield and foreground.show_card_behind)
        or (foreground._flipside_meaning_context=='card' and not foreground.is_wiki) then
        return false
    end
    return true
end
-- Visible does not mean that a modal may pass taps to the card below it.
-- Keep the previous input barrier separate from the new paint exception.
function M.reviewControlsBlocked(ui,owner)
    if not owner or owner._closing or owner._sleep_paused then return true end
    if owner.state~="card" and M.mainReviewMenuOpen(ui,owner) then return true end
    if owner._inspection_cursor then return false end
    return reviewForeground(ui,owner)~=nil
end
local function controlsDirty(ui,owner)
    if owner and not owner._closing and not owner._sleep_paused and owner._fs_review_controls_rect then
        ui:setDirty('all','ui',owner._fs_review_controls_rect)
    end
end
local function reviewDirty(ui,owner)
    if owner and not owner._closing and not owner._sleep_paused and owner.card_rect then
        -- Normal background repaint, limited to the review center, never a
        -- white overlay, full waveform or forced repaint of other widgets.
        ui:setDirty('all','ui',owner.card_rect)
    end
end
-- The existing show bridge calls this after native insertion. Watch only
-- windows actually above the active review. CloseWidget may run before
-- removal from the stack; exclude that exact instance for the comparison.
function M.afterReviewShow(ui,owner,w,before,getOwner)
    if not owner or owner._closing or owner._sleep_paused or not visible(w) then return end
    local above=false
    for i=#(ui._window_stack or {}),1,-1 do
        local v=ui._window_stack[i].widget
        if v==w then above=true end
        if v==owner then break end
    end
    if not above or owner==w then return end
    local found=false
    for _,entry in ipairs(ui._window_stack or {}) do if entry.widget==owner then found=true;break end end
    if not found then return end
    w._fs_review_owner=owner
    if not w._fs_review_close_watch then
        w._fs_review_close_watch=true
        local native=w.onCloseWidget
        w.onCloseWidget=function(widget,...)
            local active=widget._fs_review_owner
            widget._fs_review_owner=nil
            local previous=M.reviewVisibility(ui,active)
            local previous_controls=M.reviewControlsHidden(ui,active)
            local result
            if native then result=native(widget,...) end
            if active and active==getOwner() then
                local next_mode=M.reviewVisibility(ui,active,widget)
                -- Some adapters remove the window before delivering close;
                -- compare against the last actual paint as well as the stack.
                if previous~=next_mode or active._fs_review_paint_mode~=next_mode then
                    reviewDirty(ui,active)
                end
                local next_controls=M.reviewControlsHidden(ui,active,widget)
                if previous_controls~=next_controls or (active._fs_review_controls_hidden~=nil
                        and active._fs_review_controls_hidden~=next_controls) then
                    controlsDirty(ui,active)
                end
            end
            return result
        end
    end
    local next_mode=M.reviewVisibility(ui,owner)
    -- The shield may change its policy before show; the logical stack then
    -- already agrees with the new window although old pixels are still visible.
    local painted=owner._fs_review_paint_mode
    if before~=next_mode or (painted~=nil and painted~=next_mode) then
        reviewDirty(ui,owner)
    end
    if owner._fs_review_controls_hidden~=M.reviewControlsHidden(ui,owner) then
        controlsDirty(ui,owner)
    end
end

-- Native UIManager inserts ordinary windows below modal windows, regardless
-- of creation order. Promote only dialogs shown by the three private AI UI
-- modules while a retained FlipSide parent (or its promoted child) is active.
-- Match the loader's exact source paths, not titles, widget class names or
-- credentials. The optional trace wrapper is the only extra caller we skip.
-- Do not inspect unrelated windows, modify native classes or reorder the stack.
local function settingsCaller()
    local loader=package.loaded['lib.core.flipside_loader']
    if not loader or not loader.resource or not debug or not debug.getinfo then return false end
    local function source(path) return '@'..loader.resource(path) end
    local trace=source('lib/diagnostics/flipside_diagnostics.lua')
    for level=4,8 do -- settingsCaller -> beforeShow -> existing show bridge -> caller
        local info=debug.getinfo(level,'S')
        if not info then return false end
        local s=info.source
        if s==source('ai/settings/flipside_ai_settings.lua')
            or s==source('ai/auth/flipside_ai_device_menu.lua')
            or s==source('ai/auth/flipside_ai_siwc_menu.lua') then return true end
        if s~=trace then return false end -- unknown/external caller: native behavior
    end
    return false
end
-- Only track instances explicitly owned by the private retained hierarchy.
-- Weak keys avoid retaining closed menus or their credentials via closures.
local parents=setmetatable({},{__mode='k'})
local closing=setmetatable({},{__mode='k'})
local watched=setmetatable({},{__mode='k'})
local function shown(ui,w)
    if ui.isWidgetShown then return ui:isWidgetShown(w) end
    for _,entry in ipairs(ui._window_stack or {}) do
        if entry.widget==w then return true end
    end
    return false
end
local function descendant(w,parent)
    local seen={}
    while w and not seen[w] do
        seen[w]=true;w=parents[w]
        if w==parent then return true end
    end
    return false
end
local function watchClose(ui,w)
    if watched[w] then return end
    watched[w]=true
    local original=w.onCloseWidget
    w.onCloseWidget=function(self,...)
        -- KOReader delivers CloseWidget before removing the window. Mark it
        -- now, then close only its own descendants, top first. Never invoke
        -- OK/Cancel callbacks ourselves; native auth visibility checks own
        -- cancellation, socket/process cleanup and credential handling.
        closing[self]=true
        local stack=ui._window_stack
        local children={}
        if type(stack)=='table' then
            for i=#stack,1,-1 do
                local child=stack[i].widget
                if child~=self and descendant(child,self) then
                    children[#children+1]=child
                end
            end
        end
        for _,child in ipairs(children) do
            if not closing[child] and shown(ui,child) then ui:close(child) end
        end
        parents[self]=nil
        if original then return original(self,...) end
    end
end
function M.beforeShow(ui,child)
    if not visible(child) or child.skip_paint then return false end
    -- Native show permits duplicate stack entries. Only suppress a duplicate
    -- of a tracked child; all other calls retain native behavior.
    if parents[child] and shown(ui,child) then return false,true end
    if watched[child] and not shown(ui,child) then
        closing[child]=nil;parents[child]=nil
    end
    -- Explicit instance ownership for device-login windows avoids relying on
    -- debug stack depth when UIManager.show is wrapped by another plugin.
    local explicit=child._fs_explicit_owner
    local parent=explicit or M.top(ui)
    if explicit and not shown(ui,explicit) then return false,true end
    if not parent or parent==child or not parent.modal
        or not (parent._fs_retained_panel or parent._fs_priority_child) then return false end
    local retained=child._fs_retained_panel
    if not retained and not explicit and not settingsCaller() then return false end
    -- A synchronous close hook must not resurrect a child of a closing menu.
    if closing[parent] then return false,true end
    if type(ui._window_stack)=='table' then
        parents[child]=parent;closing[child]=nil
        watchClose(ui,parent);watchClose(ui,child)
    end
    if retained then return false end -- retain the original modal policy
    -- Instance property only; native callbacks, dismissable, input, credentials
    -- and refresh modes are not modified. A previously modal dialog is also
    -- tagged so its own QR/info child can inherit the same priority.
    local changed=not child.modal
    child.modal=true
    child._fs_priority_child=true
    return changed
end
-- Called after native show, before the next UI paint. Native small dialogs
-- may only invalidate their own rectangle. Retained parents suppress paint
-- while covered, so explicitly repaint the underlying canvas once to erase
-- the old parent's pixels outside that rectangle. Do not close, re-show, or
-- change the input handlers of the child (including login/QR dialogs).
function M.afterShow(ui,child)
    if not visible(child) then return false end
    local stack=ui._window_stack
    if type(stack)~='table' then return false end
    if parents[child] and not shown(ui,child) then parents[child]=nil;return false end
    local found,dirty=false,false
    for i=#stack,1,-1 do
        local w=stack[i] and stack[i].widget
        if visible(w) then
            if not found then
                if w~=child then return false end
                found=true
            elseif w._fs_retained_panel and not w._fs_hidden_for_child
                    and not M.retainedPanelVisible(ui,w) then
                w._fs_hidden_for_child=true
                dirty=true
            end
        end
    end
    if dirty then ui:setDirty('all','ui') end
    return dirty
end
function M.outside(p,r)
    return p and r and p.x and p.y and r.x and r.y and r.w and r.h
        and (p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h)
end
function M.mark(w,finish)
    w._fs_popup_owned=true
    if finish then w._fs_outside_finish=finish end
    return w
end
local function owned(w)
    return w and (w._fs_popup_owned or w._fs_standard_menu or w._fs_floating_owner)
end
function M.dismiss(ui,w,finish)
    local d=package.loaded.flipside_diagnostics
    if type(d)=="table" and d.trace then pcall(d.trace,"outside") end
    if w._fs_outside_closing or (ui.isWidgetShown and not ui:isWidgetShown(w)) then return true end
    local chain={w}
    local stack=ui._window_stack
    if type(stack)=='table' then
        local found=false
        for i=#stack,1,-1 do
            local v=stack[i].widget
            if v==w then found=true
            elseif found and v and not v.invisible and not v.toast then
                if not owned(v) then break end
                chain[#chain+1]=v
            end
        end
    end
    -- Mark the entire chain before closing: close hooks must not recreate parents.
    for _,v in ipairs(chain) do v._fs_outside_closing=true end
    for i,v in ipairs(chain) do
        if not ui.isWidgetShown or ui:isWidgetShown(v) then
            local f=(i==1 and finish) or v._fs_outside_finish
            if f then f() else ui:close(v) end
        end
    end
    return true
end
-- Only explicitly constructed FlipSide native ButtonDialogs. Native taps
-- inside, Back and button callbacks are unchanged. Confirmation/input
-- widgets retain native consent and keyboard semantics.
function M.native(w,ui)
    if not w or w._fs_outside_native or type(w.onTapClose)~='function'
        or not w.movable or not w.ges_events or not w.ges_events.TapClose then return w end
    M.mark(w)
    w._fs_outside_native=true
    local tap=w.onTapClose
    w._fs_outside_finish=function() if w.onClose then w:onClose() else ui:close(w) end end
    w.onTapClose=function(self,arg,ges,...)
        if M.outside(ges and ges.pos,self.movable and self.movable.dimen) then
            return M.dismiss(ui,self)
        end
        return tap(self,arg,ges,...)
    end
    return w
end
return M
