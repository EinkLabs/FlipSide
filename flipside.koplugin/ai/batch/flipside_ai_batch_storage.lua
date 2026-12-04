-- Stage 4: parent-only storage hooks. No UI or worker-side writes.
local M={}
local X=require('flipside_ai_context')
function M.hooks(deps)
    deps=deps or {}
    local api=deps.api or package.loaded.flipside_flashcards_menu_api
    local native=deps.native or require('flipside_saved_meanings')
    local store=deps.store or require('flipside_ai_context_store')
    if type(api)~='table' or type(api.readBatchCard)~='function' or type(native.hasMeaningForCard)~='function' then return nil,'storage_unavailable' end
    local function check(t)
        local card=api.readBatchCard(t.word)
        if not card then return nil,'card_deleted' end
        if card.word~=t.word or (deps.identity and not deps.identity(card,t)) then return nil,'context_changed' end
        local c=X.capture(card,api.buildSentence(card),api.buildSurrounding(card))
        if not c or X.key(c,'')~=t.context_key or card.created~=t.created then return nil,'context_changed' end
        if t.baseline then
            local present,rows
            if native.meaningPresenceSnapshot then
                present,rows=native.meaningPresenceSnapshot(card.word,card.highlight,true)(card.word,card.highlight)
            else
                present=native.hasMeaningForCard(card.word,card.highlight)
            end
            if not require('flipside_ai_batch_baseline').sameNative(t.baseline.native,rows or {}) or (present and not rows) then return nil,'existing_meaning' end
        elseif native.hasMeaningForCard(card.word,card.highlight) then return nil,'existing_meaning' end
        return true
    end
    local H={groupedGeneration=true}
    function H.prepare(t)
        local ok,e=check(t);if not ok then return nil,e end
        local s,why=store.batchInspect(t,deps.autoEvent);if not s then return nil,why end
        if s.receipt then return nil,'storage_error' end -- recovery must reconcile before a new claim
        return s.prior
    end
    function H.commit(t,text,meta)
        local ok,e=check(t);if not ok then return 'skipped',e end
        return store.batchCommit(t,text,meta,deps.autoEvent)
    end
    function H.reconcile(t)
        -- Read atomic receipt before deciding whether to requeue. If the
        -- card/definition was manually removed, skip rather than recreate it.
        local s,why=store.batchInspect(t,deps.autoEvent)
        if not s and why=='storage_error' then return nil,why end
        local ok,e=check(t)
        if not ok then return 'skipped',e end
        if not s then return 'skipped',why end
        if s.receipt then return 'saved' end
        return 'requeue','interrupted'
    end
    return H
end
-- No production activation until stage 5. Tests can inject transport/UI.
function M.attach(q,deps)
    if not q.header or not q.header.job_id then return nil,'legacy_queue_without_receipts' end
    local hooks,e=M.hooks(deps);if not hooks then return nil,e end
    if deps then for _,k in ipairs({'ui','transport','config','generate','autoNetworkRecovery','autoCurrentProvider'}) do hooks[k]=deps[k] end
        hooks.autoTraceSequence=deps.autoEvent and deps.autoEvent.sequence
    end
    return require('flipside_ai_batch_runner').attach(q,hooks)
end
return M
