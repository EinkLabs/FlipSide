-- Explicit reader-selection and dictionary actions. No global hooks or automatic AI requests.
local M={}
local function cardOf(row)
    return {word=row.word,book=row.book_title or '',prev=row.prev_context,next=row.next_context,highlight=row.highlight}
end
local function normalized(s)
    if type(s)~='string' then return nil end
    s=require('util').cleanupSelectedText(s)
    if type(s)~='string' then return nil end
    s=s:match('^%s*(.-)%s*$')
    if s=='' or #s>512 then return nil end
    return s
end
-- Never use insertOrUpdate for an existing card: that would change its SRS.
-- Check the exact context again at save, since another action could have added it.
function M.open(plugin,db,withContext,highlight,popup)
    local UI=require('ui/uimanager')
    local Info=require('flipside_ai_batch_typography').class(require('ui/widget/infomessage'))
    local function info(s) UI:show(Info:new{text=s,modal=true}) end
    local reader=plugin.ui
    local doc=reader and reader.document
    if not doc or (not highlight and not popup) then return false end
    local selected=normalized(popup and (popup.lookupword or popup.word)
        or (highlight and highlight.selected_text and highlight.selected_text.text))
    if not selected then return false end
    if popup then
        -- Retain evidence under the original query, not a fuzzy headword.
        pcall(function()
            require('flipside_dictionary_reference').rememberPopup(popup, popup.word)
        end)
    end
    local title=(reader.doc_props and reader.doc_props.display_title) or 'Dictionary lookup'
    local cap
    local sentence=package.loaded.flipside_full_sentence_shared
    if withContext and sentence then
        -- The dictionary can clear the original selection. Prefer its frozen
        -- snapshot, and use the lookup key just like the normal Add button.
        if popup then
            cap=popup._flipside_context_snapshot
            local pending=plugin._flipside_pending_context
            if not cap and highlight and sentence.snapshotMatches
                and sentence.snapshotMatches(pending,popup.word or selected,highlight) then
                cap=pending
            end
        end
        if not cap and highlight and sentence.captureAtLookup then
            local ok,result=pcall(sentence.captureAtLookup,highlight,popup and (popup.word or selected) or selected)
            if ok then cap=result end
        end
    end
    local form=cap and normalized(cap.selected)
    local entry={word=selected,book_title=title,prev_context=cap and cap.prev_context,
        next_context=cap and cap.next_context,highlight=form~=selected and form or nil}
    local existing=db:hasWord(selected)
    local card=cardOf(existing or entry)
    local api=assert(package.loaded.flipside_flashcards_menu_api)
    local X=require('flipside_ai_context')
    local Store=require('flipside_ai_context_store')
    local function capture(c) return X.capture(c,api.buildSentence(c),api.buildSurrounding(c)) end
    local context,err=capture(card)
    if not context then info(err); return false end
    local function alive() return reader.document==doc and not reader._closing and UI:isWidgetShown(reader) end
    local notice
    if existing then
        local new=capture(cardOf(entry))
        if new and X.key(new,'')~=X.key(context,'') then
            notice='This word is already in FlipSide. The existing card context will be used.'
        end
    end
    local function save(key,value,language,metadata,batch,metas)
        local row=db:hasWord(selected)
        if row then
            local current=capture(cardOf(row))
            if not current or X.key(current,language)~=key then
                return false,'The saved card context changed. Reopen AI Define before saving.'
            end
        elseif existing then return false,'The existing card was removed. Reopen AI Define before saving.' end
        local previous,e=Store.list(key)
        if not previous then return false,e end
        local wasSaved={}
        for _,v in ipairs(previous) do wasSaved[v]=true end
        local ok,index
        if batch then ok,index=Store.saveMany(key,value,language,metadata,metas) else ok,index=Store.save(key,value,language,metadata) end
        if not ok then return false,index end
        if not row then
            entry.time=os.time()
            pcall(db.insertOrUpdate,db,entry)
            local verified,after=pcall(db.hasWord,db,selected)
            local actual=verified and after and capture(cardOf(after))
            if not actual or X.key(actual,language)~=key then
                -- Only remove a newly written meaning when we know the card
                -- did not land with that key. Never delete a preexisting entry.
                if verified then
                    for _,v in ipairs(batch and value or {value}) do
                        if not wasSaved[v] then pcall(Store.change,key,v,nil,context,language) end
                    end
                end
                return false,'Could not confirm the new card was saved. Check FlipSide and retry.'
            end
        end
        -- Once this session has committed a card, never recreate it if
        -- it is removed before a subsequent Save.
        existing=true
        return true,index
    end
    -- Capture before native selection is cleared. Close the selection menu
    -- through its own lifecycle, then show the already-frozen draft editor.
    if popup then
        -- Close via the native dictionary lifecycle, not the highlight menu.
        if type(popup.onClose)~='function' then info('Could not close the dictionary.'); return false end
        popup:onClose()
    elseif highlight.onClose then highlight:onClose() end
    UI:nextTick(function()
        if not alive() then return end
        local ok,opened=pcall(function()
            return require('flipside_ai_context_popup').open(reader,card,api.buildSentence(card),api.buildSurrounding(card),
                function(o) return Info:new(o) end,nil,{alive=alive,save=save,saveMany=function(k,v,l,m,metas) return save(k,v,l,m,true,metas) end,notice=notice})
        end)
        if not ok then info('Could not open FlipSide AI Define.') end
    end)
    return true
end
local function isReadingPopup(plugin,p)
    local reader=plugin.ui
    if not p or not reader or p.ui~=reader or not reader.document or not reader.doc_settings
        or p.is_wiki or p._flipside_meaning_context=='card' then return false end
    if plugin.widget and plugin.widget.current_lookup_word then return false end
    local api=package.loaded.flipside_flashcards_menu_api
    if api and api.getActiveFlashcards and api.getActiveFlashcards(plugin) then return false end
    return normalized(p.lookupword or p.word)~=nil
end
-- Keep the normal configurable FlipSide button and the transient AI action.
-- KOReader appends transient rows separately; merge the runtime button specs
-- BEFORE ButtonTable builds widgets, without writing dict_button_config.
local AI_ID='flipside_reading_ai'
local MANUAL_ID='flipside'
function M.splitDictionaryRow(rows,buttonsWidth)
    if type(rows)~='table' then return rows end
    local manual,manualRow,ai
    for _,row in ipairs(rows) do
        for _,button in ipairs(row) do
            if button.id==MANUAL_ID and not manual then manual,manualRow=button,row end
            if button.id==AI_ID and not ai then ai=button end
        end
    end
    -- E.g. automatic addition enabled, manual button hidden by a preset,
    -- or an internal dictionary lookup. Keep the standalone AI label if
    -- the original manual action is not available.
    if not manual or not ai then return rows end
    for i=#rows,1,-1 do
        local row=rows[i]
        for j=#row,1,-1 do
            local id=row[j].id
            if id==AI_ID or (id==MANUAL_ID and row~=manualRow) then table.remove(row,j) end
        end
        if #row==0 then table.remove(rows,i) end
    end
    for i,row in ipairs(rows) do
        if row==manualRow then
            -- Respect any custom neighbours: leave them together in their
            -- existing order, but give the two FlipSide actions a full row.
            for j=#row,1,-1 do
                if row[j].id==MANUAL_ID then table.remove(row,j) end
            end
            ai.text='AI'
            ai.text_func=nil
            ai.width=nil -- ButtonTable assigns the remaining space.
            manual.width=type(buttonsWidth)=='number' and buttonsWidth>0
                and math.floor(buttonsWidth*0.70) or nil
            if #row==0 then rows[i]={manual,ai}
            else table.insert(rows,i,{manual,ai}) end
            break
        end
    end
    return rows
end
local function installSplitLayout()
    local ok,Quick=pcall(require,'ui/widget/dictquicklookup')
    if not ok or type(Quick.buildButtonLayout)~='function' then return false end
    if Quick._flipside_ai_split_layout then return true end
    local original=Quick.buildButtonLayout
    Quick.buildButtonLayout=function(p,...)
        local rows=original(p,...)
        local dict=p.ui and p.ui.dictionary
        if not p.is_wiki and dict and dict._flipside_ai_reading_registered then
            local okSize,Size=pcall(require,'ui/size')
            local width
            if okSize and type(p.width)=='number' then
                width=p.width-2*Size.border.window-2*Size.padding.default
            end
            return M.splitDictionaryRow(rows,width)
        end
        return rows
    end
    Quick._flipside_ai_split_layout=true
    return true
end
function M.registerDictionary(plugin,db,withContext)
    local dict=plugin.ui and plugin.ui.dictionary
    if not dict or type(dict.addToDictButtons)~='function' then return false end
    if dict._flipside_ai_reading_registered then return true end
    -- Register a transient action so existing custom layouts also expose AI.
    -- The runtime layout adapter merges it with the normal button when present.
    installSplitLayout()
    dict:addToDictButtons({id='flipside_reading_ai',text='Add to FlipSide (AI)',
        conditional=true,font_bold=false,row_group='flipside_reading_ai',
        show_func=function(p) return isReadingPopup(plugin,p) end,
        callback=function(p)
            if not isReadingPopup(plugin,p) then return end
            local ok,result=pcall(M.open,plugin,db,withContext(),p.highlight,p)
            if not ok then
                require('logger').warn('FlipSide dictionary AI open failed:',result)
                require('ui/uimanager'):show(require('ui/widget/infomessage'):new{text='Could not open FlipSide AI Define.'})
            end
        end})
    dict._flipside_ai_reading_registered=true
    return true
end
function M.register(plugin,db,withContext)
    local registered=M.registerDictionary(plugin,db,withContext)
    local h=plugin.ui and plugin.ui.highlight
    if not h or type(h.addToHighlightDialog)~='function' then return registered end
    h:addToHighlightDialog('90_flipside_ai_define',function(this,index)
        return {text='Add to FlipSide (AI)',
            show_in_highlight_dialog_func=function() return not index and normalized(this.selected_text and this.selected_text.text)~=nil end,
            enabled=not index and this.selected_text~=nil,
            callback=function()
                local ok,result=pcall(M.open,plugin,db,withContext(),this)
                if not ok then require('ui/uimanager'):show(require('ui/widget/infomessage'):new{text='Could not open FlipSide AI Define.'}) end
            end}
    end)
    return true
end
return M
