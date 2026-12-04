-- FlipSide: multiple saved meanings per word, organized by dictionary.
-- Storage is separate from review and position locks. V1 data are read in place.
-- Cloud sync uses V2 records and imports legacy V1 snapshots on first sync.
local M = {}
local DataStorage = require('datastorage')
local LuaSettings = require('luasettings')
local UIManager = require('ui/uimanager')
local InfoMessage = require('flipside_ai_batch_typography').class(require('ui/widget/infomessage'))
local TextViewer = require('ui/widget/textviewer')
local InputDialog = require('flipside_ai_batch_typography').class(require('ui/widget/inputdialog'))
local ConfirmBox = require('flipside_ai_batch_typography').class(require('ui/widget/confirmbox'))
local logger = require('logger')
local util = require('util')
local PATH = DataStorage:getSettingsDir() .. '/flipside/saved_dictionary_meanings.lua'
local SNAPSHOT = DataStorage:getSettingsDir() .. '/flipside/saved_dictionary_meanings_v3.tsv'
local PREVIOUS_SNAPSHOT = DataStorage:getSettingsDir() .. '/flipside/saved_dictionary_meanings_v2.tsv'
local LEGACY_SNAPSHOT = DataStorage:getSettingsDir() .. '/flipside/saved_dictionary_meanings_v1.tsv'
local HEADER = 'FLIPSIDE_SAVED_MEANINGS_V3'
local PREVIOUS_HEADER = 'FLIPSIDE_SAVED_MEANINGS_V2'
local LEGACY_HEADER = 'FLIPSIDE_SAVED_MEANINGS_V1'
local MAX_TEXT = 10000
local MAX_SNAPSHOT = 16 * 1024 * 1024
local store
local pending_word, pending_selected_form, pending_outside, pending_owner
local arm_generation=0
local syncing = false

local function cleanWord(word)
    return tostring(word or ''):gsub('^%s+', ''):gsub('%s+$', ''):lower()
end
local function cleanText(text)
    text=tostring(text or ''):gsub('\r\n','\n'):gsub('\r','\n')
    text=text:gsub('^%s+',''):gsub('%s+$','')
    if #text>MAX_TEXT then return nil,'Meaning is too long.' end
    if text=='' then return nil,'Select a meaning first.' end
    return text
end
local function cleanDictionary(name)
    name=tostring(name or ''):gsub('^%s+',''):gsub('%s+$','')
    if name=='' then return 'Unknown dictionary' end
    return name:sub(1,512)
end
local function alert(text)
    UIManager:show(InfoMessage:new{text=tostring(text),timeout=4})
end
local function readStore()
    if store then return store end
    local cfg=LuaSettings:open(PATH)
    local entries=cfg:readSetting('entries')
    if entries == nil then entries={}
    elseif type(entries)~='table' then error('Invalid saved dictionary meanings store.') end
    store={cfg=cfg,entries=entries}
    return store
end
local function persist()
    local batchCache=package.loaded.flipside_ai_batch_cache;if batchCache then batchCache.invalidate() end
    local st=readStore()
    st.cfg:saveSetting('entries',st.entries)
    st.cfg:flush()
end
local function recordDeletion(word,id,row)
    if type(word)~='string' or word=='' or #word>2048 or type(id)~='string'
            or id=='' or #id>128 or type(row)~='table' then return nil end
    local deleted=row.deleted==true or row.deleted==1
    if not deleted and (type(row.text)~='string' or row.text==''
            or #row.text>MAX_TEXT) then return nil end
    return deleted
end
local function validRecord(word,id,row)
    local deleted=recordDeletion(word,id,row)
    if deleted==nil then return nil end
    return {word=word,id=id,text=deleted and '' or row.text,
        dictionary=cleanDictionary(row.dictionary),
        updated_at=tonumber(row.updated_at) or 0,deleted=deleted,
        rank=tonumber(row.rank),rank_updated_at=tonumber(row.rank_updated_at) or 0}
end
-- Old versions stored one meaning directly at entries[word]. Convert it into
-- one stable legacy record, including a deletion tombstone, on first access.
local function bucketFor(word,create)
    local st=readStore()
    local value=st.entries[word]
    if type(value)=='table' and type(value.meanings)=='table' then return value.meanings end
    if type(value)=='table' then
        local legacy=validRecord(word,'legacy',value)
        local meanings=legacy and {legacy={text=legacy.text,
            dictionary=legacy.dictionary,updated_at=legacy.updated_at,
            deleted=legacy.deleted,rank=legacy.rank,
            rank_updated_at=legacy.rank_updated_at}} or {}
        st.entries[word]={meanings=meanings}
        return meanings
    end
    if create then
        local meanings={}
        st.entries[word]={meanings=meanings}
        return meanings
    end
    return nil
end
local function active(word)
    local key=cleanWord(word)
    local b=bucketFor(key,false)
    local result={}
    if b then for id,row in pairs(b) do
        local item=validRecord(key,id,row)
        if item and not item.deleted then result[#result+1]=item end
    end end
    table.sort(result,function(a,b)
        -- Prefer the user's exact per-meaning order, not dictionary priority.
        -- Older V1/V2 saves without a rank retain their former alphabetical order
        -- until the first explicit move.
        if a.rank and b.rank and a.rank~=b.rank then return a.rank<b.rank end
        if a.rank and not b.rank then return true end
        if b.rank and not a.rank then return false end
        local x,y=a.dictionary:lower(),b.dictionary:lower()
        if x~=y then return x<y end
        if a.updated_at~=b.updated_at then return a.updated_at<b.updated_at end
        return a.id<b.id
    end)
    return result
end
function M.list(word) return active(word) end
function M.get(word) return active(word)[1] end
-- Counts need neither normalized display records nor their priority order.
-- Preserve the same validity rules and legacy conversion as active().
local function activeCount(word, first_only)
    local key=cleanWord(word)
    local bucket=bucketFor(key,false)
    local n=0
    if bucket then
        for id,row in pairs(bucket) do
            if recordDeletion(key,id,row)==false then
                if first_only then return 1 end
                n=n+1
            end
        end
    end
    return n
end
function M.countForWord(word) return activeCount(word) end
function M.count()
    local n=0
    for word in pairs(readStore().entries) do
        n=n+activeCount(word,true)
    end
    return n
end
-- One live traversal for the two counters displayed together in Setup.
-- No cached totals to invalidate after local writes or cloud reconciliation.
function M.counts()
    local meanings,words=0,0
    for word in pairs(readStore().entries) do
        local n=activeCount(word)
        meanings=meanings+n
        if n>0 then words=words+1 end
    end
    return meanings,words
end
function M.countMeanings()
    local meanings=M.counts()
    return meanings
end
local function nextTimestamp()
    local maxstamp=os.time()
    for word in pairs(readStore().entries) do
        local bucket=bucketFor(word,false)
        if bucket then for _,row in pairs(bucket) do
            if type(row)=='table' then
                maxstamp=math.max(maxstamp,tonumber(row.updated_at) or 0)
            end
        end end
    end
    return maxstamp+1
end
-- Stable hash makes saving the same selected text from the same dictionary
-- idempotent, even on two different devices. Different sources remain separate.
local function meaningId(dictionary,text)
    local input=dictionary:lower()..'\0'..text
    local a,b,c,d=1,0,5381,0
    for i=1,#input do
        local byte=input:byte(i)
        a=(a+byte)%65521
        b=(b+a)%65521
        c=(c*33+byte)%4294967296
        d=(d+byte*(i%97+1))%4294967296
    end
    return string.format('m%08x%08x%08x',b*65536+a,c,d)
end
function M.save(word,text,dictionary)
    local key=cleanWord(word)
    if key=='' then return false,'Missing card word.' end
    local selected,err=cleanText(text)
    if not selected then return false,err end
    local source=cleanDictionary(dictionary)
    local b=bucketFor(key,true)
    for id,row in pairs(b) do
        if type(row)=='table' and row.deleted~=true and row.text==selected
                and cleanDictionary(row.dictionary)==source then
            return true,id,false
        end
    end
    local id=meaningId(source,selected)
    -- A (rare) checksum collision must never overwrite another definition.
    if b[id] and (b[id].text~=selected or cleanDictionary(b[id].dictionary)~=source) then
        id=id..'_'..tostring(nextTimestamp())
    end
    local maxrank=0
    for _,row in pairs(b) do
        if type(row)=='table' and row.deleted~=true then
            maxrank=math.max(maxrank,tonumber(row.rank) or 0)
        end
    end
    local stamp=nextTimestamp()
    b[id]={text=selected,dictionary=source,updated_at=stamp,deleted=false,
        rank=maxrank>0 and maxrank+1 or nil,rank_updated_at=maxrank>0 and stamp or 0}
    persist()
    return true,id,true
end
-- Link only word forms obtained from the SAME dictionary lookup or the
-- actual highlighted form persisted on a card. No stemming or fuzzy match:
-- inflection guesses could show another word's unrelated definition.
-- Copy individual records (not a shared mutable alias), so the existing V3
-- cloud snapshot format transports the recovered meanings unchanged.
-- Never erase the original, overwrite a target entry, or revive a tombstone.
function M.copyFromSelectedForm(card_word, selected_form)
    if type(card_word)~='string' or type(selected_form)~='string' then return false end
    local target,source=cleanWord(card_word),cleanWord(selected_form)
    if target=='' or source=='' or target==source
            or #target>2048 or #source>2048 then return false end
    -- Only real selected words, not an accidental sentence used as highlight.
    if source:find('[\r\n]') or source:find('%s') and not target:find('%s') then
        return false
    end
    local source_rows=active(source)
    if #source_rows==0 then return false end
    local destination=bucketFor(target,true)
    local old_count=#active(target)
    local maxrank=0
    for _,item in ipairs(active(target)) do
        maxrank=math.max(maxrank,tonumber(item.rank) or 0)
    end
    local modified=false
    for _,item in ipairs(source_rows) do
        -- Legacy ids were always 'legacy', so they cannot be reused as a key
        -- when the target already has a different legacy definition.
        local id=item.id=='legacy' and meaningId(item.dictionary,item.text) or item.id
        local existing=destination[id]
        -- V1 stored deletion tombstones under the opaque 'legacy' id.
        -- Their old text is unavailable: never infer that a deleted legacy
        -- record may safely be recreated by a background recovery.
        if type(destination.legacy)=='table' and destination.legacy.deleted==true then
            existing=true
        end
        local duplicate=false
        for _,row in pairs(destination) do
            if type(row)=='table' and row.deleted~=true
                    and row.text==item.text
                    and cleanDictionary(row.dictionary)==item.dictionary then
                duplicate=true
                break
            end
        end
        -- Deletion tombstones take precedence over automatic recovery.
        -- A true hash collision is skipped instead of overwriting anything.
        if not duplicate and not existing then
            local rank=item.rank
            if old_count>0 and maxrank>0 then
                maxrank=maxrank+1
                rank=maxrank
            elseif rank then
                maxrank=math.max(maxrank,rank)
            end
            destination[id]={text=item.text,dictionary=item.dictionary,
                updated_at=item.updated_at,deleted=false,
                rank=rank,rank_updated_at=item.rank_updated_at}
            modified=true
        end
    end
    if modified then persist() end
    return modified
end

-- Read-only eligibility check: mirror selected-form recovery without
-- migrating legacy buckets, creating aliases, or flushing settings.
-- Take a compact snapshot; later writes cannot change this scan's result.
function M.meaningPresenceSnapshot(onlyWord,onlySelected,details)
    local index={}
    local entries=readStore().entries
    if onlyWord~=nil then
        local a,b=cleanWord(onlyWord),cleanWord(onlySelected)
        entries={[a]=entries[a],[b]=entries[b]}
    end
    for word,bucket in pairs(entries) do
        if type(word)=='string' and type(bucket)=='table' then
            local records=type(bucket.meanings)=='table' and bucket.meanings or {legacy=bucket}
            local item={active={},occupied={},legacy_deleted=false}
            for id,row in pairs(records) do
                item.occupied[id]=true
                if id=='legacy' and type(row)=='table' and row.deleted==true then item.legacy_deleted=true end
                local r=validRecord(word,id,row)
                if r and not r.deleted then
                    item.active[#item.active+1]={id=r.id,dictionary=r.dictionary,text=r.text}
                end
            end
            index[word]=item
        end
    end
    return function(word,selected)
        local target=cleanWord(word)
        local dest=index[target]
        local function texts(rows)
            if not details then return true end
            local out={};for _,r in ipairs(rows) do out[#out+1]=r.text end;table.sort(out);return true,out
        end
        if dest and #dest.active>0 then return texts(dest.active) end
        if type(selected)~='string' then return false end
        local source=cleanWord(selected)
        if target=='' or source=='' or target==source or #target>2048 or #source>2048
                or source:find('[\r\n]') or source:find('%s') and not target:find('%s') then return false end
        local from=index[source]
        if not from or (dest and dest.legacy_deleted) then return false end
        local matches={}
        for _,r in ipairs(from.active) do
            local id=r.id=='legacy' and meaningId(r.dictionary,r.text) or r.id
            if not dest or not dest.occupied[id] then
                if not details then return true end;matches[#matches+1]=r
            end
        end
        if #matches>0 then return texts(matches) end
        return false
    end
end

function M.hasMeaningForCard(word,selected)
    return M.meaningPresenceSnapshot(word,selected)(word,selected)
end

function M.update(word,id,text)
    local key=cleanWord(word)
    local b=bucketFor(key,false)
    local old=b and validRecord(key,id,b[id])
    if not old or old.deleted then return false,'Meaning was not found.' end
    local clean,err=cleanText(text)
    if not clean then return false,err end
    b[id]={text=clean,dictionary=old.dictionary,updated_at=nextTimestamp(),deleted=false,
        rank=old.rank,rank_updated_at=old.rank_updated_at}
    persist()
    return true
end
function M.delete(word,id)
    local key=cleanWord(word)
    if key=='' then return false end
    local b=bucketFor(key,true)
    local stamp=nextTimestamp()
    if id then
        local row=b[id]
        if not row then return false end
        b[id]={text='',dictionary=cleanDictionary(row.dictionary),
            updated_at=stamp,deleted=true,rank=row.rank,rank_updated_at=row.rank_updated_at}
    else
        -- Delete all without losing per-record tombstones (cloud-safe).
        local any=false
        for recordid,row in pairs(b) do
            if type(row)=='table' and row.deleted~=true then
                stamp=stamp+1
                b[recordid]={text='',dictionary=cleanDictionary(row.dictionary),
                    updated_at=stamp,deleted=true,rank=row.rank,rank_updated_at=row.rank_updated_at}
                any=true
            end
        end
        if not any then return false end
    end
    persist()
    return true
end
-- Deleting a card also deletes its word-keyed meanings. Recover existing
-- inflected-form records into the target before tombstoning, so a re-added
-- card cannot automatically copy those same meanings back. Never delete the
-- independent source word's meanings; that may be another valid card.
function M.deleteForCard(word,selected_form)
    if cleanWord(word)=='' then return false,'Missing card word.' end
    M.copyFromSelectedForm(word,selected_form)
    if not M.get(word) then return true end
    return M.delete(word)
end
-- Assign explicit rank only when the reader orders individual meanings.
-- This is deliberately independent of source dictionary; the popup never
-- reveals source names unless requested in edit metadata.
function M.move(word,id,delta)
    local key=cleanWord(word)
    local rows=active(key)
    local pos
    for i,row in ipairs(rows) do if row.id==id then pos=i;break end end
    if not pos then return false end
    local other=pos+(delta<0 and -1 or 1)
    if other<1 or other>#rows then return false end
    rows[pos],rows[other]=rows[other],rows[pos]
    local b=bucketFor(key,false)
    local stamp=nextTimestamp()
    for i,row in ipairs(rows) do
        b[row.id].rank=i
        b[row.id].rank_updated_at=stamp
    end
    persist()
    return true
end
function M.getPopupFont()
    return readStore().cfg:readSetting('popup_font_id') or 'default'
end
function M.setPopupFont(id)
    local st=readStore()
    st.cfg:saveSetting('popup_font_id',id or 'default')
    st.cfg:flush()
end
function M.getPopupFontSize()
    return tonumber(readStore().cfg:readSetting('popup_font_size')) or 21
end
function M.setPopupFontSize(size)
    local n=tonumber(size)
    if not n or n<14 or n>32 then return false end
    local st=readStore()
    st.cfg:saveSetting('popup_font_size',n)
    st.cfg:flush()
    return true
end

-- Local visual preference only.
function M.getCardBackground()
    return readStore().cfg:readSetting('card_background') == 'white' and 'white' or 'gray'
end
function M.setCardBackground(value)
    if value ~= 'white' and value ~= 'gray' then return false end
    local cfg=readStore().cfg
    cfg:saveSetting('card_background',value)
    cfg:flush()
    return true
end

function M.arm(word, selected_form, on_outside, owner)
    pending_owner=owner
    pending_outside=on_outside
    pending_word=cleanWord(word)
    pending_selected_form=cleanWord(selected_form)
    arm_generation=arm_generation+1
    local token=arm_generation
    UIManager:scheduleIn(40,function()
        if token==arm_generation then pending_word=nil; pending_selected_form=nil; pending_outside=nil; pending_owner=nil end
    end)
end
function M.disarm() pending_word=nil;pending_selected_form=nil;pending_outside=nil;pending_owner=nil;arm_generation=arm_generation+1 end

local function edit(word,original,after,id,dictionary)
    local dialog
    dialog=InputDialog:new{
        inputtext_class=require('flipside_meaning_editor'),
        title=(id and 'Edit meaning: ' or 'Add meaning: ')..tostring(word),
        input=original or '', input_hint='Dictionary definition',
        -- Use the same native full-screen multiline editor for the Aa menu
        -- and reading entry points as for the popup gear menu.
        fullscreen=true, condensed=true, allow_newline=true,
        add_nav_bar=true, cursor_at_end=false,
        buttons={{
            {text='Cancel',id='close',callback=function() UIManager:close(dialog) end},
            {text='Save',is_enter_default=true,callback=function()
                local value=dialog:getInputText()
                local ok,err
                if id then ok,err=M.update(word,id,value)
                else ok,err=M.save(word,value,dictionary or 'Manual') end
                if not ok then alert(err);return end
                UIManager:close(dialog)
                alert('Meaning saved.')
                if after then UIManager:nextTick(after) end
            end},
        }},
    }
    UIManager:show(dialog)
    if dialog.onShowKeyboard then dialog:onShowKeyboard() end
end
M.edit=edit

-- Compact, meaning-first visual popup. UI and navigation are isolated in
-- their own module so the dictionary hooks remain unchanged.
function M.showPopup(word,openDictionary,frameProvider)
    if not M.get(word) then return false end
    return require('flipside_meanings_popup').open(M,word,openDictionary,nil,frameProvider)
end

-- Dictionary popups opened from FlipSide cards and books share the same
-- selection controls. The reading popup checkbox is book-only.
-- KOReader's HoldReleaseText ends in lookupDictionaryOrWikipedia(). Intercept
-- that method *on the individual popup*, not the global DictQuickLookup class.
-- Capture first, let the user inspect the selection, then save explicitly.
local BUTTON_ID='flipside_save_selected_meaning'
local MODE_BUTTON_ID='flipside_select_only_toggle'
local LOCK_ROW='dictionary_position_lock_v4'
local READING_POPUP_ID='flipside_reading_popup_toggle'

-- Store this UI preference locally. It must not change the contents of saved
-- definitions. ON captures text instead of starting a nested lookup.
function M.isSelectionOnly()
    return readStore().cfg:readSetting('dictionary_select_only') ~= false
end
function M.setSelectionOnly(enabled)
    local st=readStore()
    st.cfg:saveSetting('dictionary_select_only',enabled == true)
    st.cfg:flush()
end

-- Reading-only preference: keep disabled unless the reader explicitly opts in.
-- A saved meaning remains available in FlipSide regardless of this preference.
function M.isReadingPopupEnabled()
    return readStore().cfg:readSetting('reading_meaning_popup') == true
end
function M.setReadingPopupEnabled(enabled)
    local st=readStore()
    st.cfg:saveSetting('reading_meaning_popup',enabled == true)
    st.cfg:flush()
end

local function isReader(p)
    -- doc_settings distinguishes an open book from file-manager dictionary
    -- lookups; require a native ReaderDictionary for this book.
    return p and p.ui and p.ui.doc_settings and p.ui.dictionary
        and not p.is_wiki
end

local function notify(text)
    local ok,Notification=pcall(require,'ui/widget/notification')
    if ok and Notification then
        UIManager:show(Notification:new{text=text})
    else
        logger.info('FlipSide saved meanings: '..tostring(text))
    end
end

local function modeLabel()
    return M.isSelectionOnly() and 'ON' or 'OFF'
end
local function updateModeButton(p)
    local t=p and p.button_table
    if not t then return end
    local b=(t.getButtonById and t:getButtonById(MODE_BUTTON_ID)) or
            (t.button_by_id and t.button_by_id[MODE_BUTTON_ID])
    if not b then return end
    b:setText(modeLabel(),b.width)
    if b.refresh then pcall(b.refresh,b) end
    if UIManager.setDirty then
        UIManager:setDirty(p,function() return 'ui',t.dimen end)
    end
end

local function readingPopupLabel()
    return (M.isReadingPopupEnabled() and '☑ Popup' or '☐ Popup')
end
local function updateReadingPopupButton(p)
    local t=p and p.button_table
    if not t then return end
    local b=(t.getButtonById and t:getButtonById(READING_POPUP_ID)) or
        (t.button_by_id and t.button_by_id[READING_POPUP_ID])
    if not b then return end
    b:setText(readingPopupLabel(),b.width)
    if b.refresh then pcall(b.refresh,b) end
    if UIManager.setDirty then
        UIManager:setDirty(p,function() return 'ui',t.dimen end)
    end
end

-- Cancel a completed definition selection on the next ordinary tap while
-- selection-only is ON. Clear both the temporary Save candidate and KOReader's
-- native visual highlight. Do not affect swipes, hold selection, stored meanings,
-- or any off-mode interaction. The native clear method works for plain/HTML text.
local function clearPendingDefinitionSelection(p)
    if not p or not p._flipside_meaning_word or not M.isSelectionOnly() then return end
    local _,content
    if type(p._getScrollAndContentWidgets)=='function' then
        _,content=p:_getScrollAndContentWidgets()
    end
    local rectangles=content and content.highlight_rects
    local highlighted=type(rectangles)=='table' and #rectangles>0
    if not p._flipside_selected_meaning and not highlighted then return end
    p._flipside_selected_meaning=nil
    p._flipside_selected_dict=nil
    if type(p.clearDictionaryHighlight)=='function' then
        p:clearDictionaryHighlight()
    elseif content and type(content.scheduleClearHighlightAndRedraw)=='function' then
        content:scheduleClearHighlightAndRedraw()
    end
end

-- In selection-only mode, the *contents* of the dictionary are read-only
-- for taps. KOReader independently handles taps in ScrollTextWidget,
-- ScrollHtmlWidget, HtmlBoxWidget (links), and DictQuickLookup (next result).
-- Cover all three, on the individual popup only. No swipe/hold handlers are
-- replaced, so dragging to navigate and hold-pan-release selection remain native.
-- Never modify dictionary-wide tap preferences or the user's settings.
local function shieldDefinitionTaps(p)
    if not p or not p._flipside_meaning_word then return end
    local scroll, content
    if type(p._getScrollAndContentWidgets)=='function' then
        scroll,content=p:_getScrollAndContentWidgets()
    end
    if not scroll then
        scroll=p.is_html and p.shw_widget or p.stw_widget
    end
    if not content and scroll then
        content=scroll.htmlbox_widget or scroll.text_widget
    end
    -- Dictionary-only adaptation of Book Character Selection & Offset v2.2.
    if content and (p._flipside_meaning_context=='card' or p._flipside_meaning_context=='reading')
            and not p.is_wiki and not p.is_wiki_fullpage then
        local kind=p.is_html and 'html' or 'text'
        local ok,err=pcall(function()
            require('flipside_dictionary_char_selection').attach(content,kind)
            require('flipside_dictionary_touch_offset').attach(content,kind)
        end)
        if not ok then logger.warn('FlipSide dictionary selection:',err) end
    end
    if scroll and not scroll._flipside_tap_scroll_shield then
        local original=scroll.onTapScrollText
        if type(original)=='function' then
            scroll.onTapScrollText=function(widget,...)
                if M.isSelectionOnly() and p._flipside_meaning_word then
                    clearPendingDefinitionSelection(p)
                    return true
                end
                return original(widget,...)
            end
            scroll._flipside_tap_scroll_shield=true
        end
    end
    if content and not content._flipside_html_link_shield then
        local original=content.onTapText
        if type(original)=='function' then
            content.onTapText=function(widget,...)
                if M.isSelectionOnly() and p._flipside_meaning_word then
                    clearPendingDefinitionSelection(p)
                    return true  -- links cannot open or change the definition
                end
                return original(widget,...)
            end
            content._flipside_html_link_shield=true
        end
    end
end

local function traceDictionary(phase, popup, ges)
    local diag = package.loaded.flipside_diagnostics
    if type(diag) == "table" and type(diag.dictionaryTrace) == "function" then
        pcall(diag.dictionaryTrace, phase, popup, ges)
    end
end
local function shieldPopupTaps(p)
    if not p or not p._flipside_meaning_word then return end
    if not p._flipside_tap_fallback_shield then
        local originalTap=p.onTap
        if type(originalTap)=='function' then
            p.onTap=function(widget,arg,ges_ev,...)
                if M.isSelectionOnly() and widget._flipside_meaning_word then
                    -- Preserve KOReader's native outside-tap close for both
                    -- reading and FlipSide-card dictionaries. Inside taps stay
                    -- blocked in ON mode; hold selection and swipes are native.
                    if ges_ev and ges_ev.pos and widget.dict_frame
                            and widget.dict_frame.dimen
                            and ges_ev.pos:notIntersectWith(widget.dict_frame.dimen) then
                        return originalTap(widget,arg,ges_ev,...)
                    end
                    traceDictionary("dict_tap_shield", widget, ges_ev)
                    clearPendingDefinitionSelection(widget)
                    return true -- block taps inside the dictionary window
                end
                traceDictionary("dict_tap_pass", widget, ges_ev)
                return originalTap(widget,arg,ges_ev,...)
            end
        end
        -- The native dictionary can replace a text scroll widget when moving
        -- between plain-text and HTML results. Shield newly created widgets.
        local originalUpdate=p.update
        if type(originalUpdate)=='function' then
            p.update=function(widget,...)
                local result=originalUpdate(widget,...)
                shieldDefinitionTaps(widget)
                return result
            end
        end
        p._flipside_tap_fallback_shield=true
    end
    shieldDefinitionTaps(p)
end

local function applySelectionMode(p)
    if not p or not p._flipside_meaning_word then return end
    local original=p._flipside_native_lookup
    if not original then
        original=p.lookupDictionaryOrWikipedia
        if type(original)~='function' then
            logger.warn('FlipSide meaning: no dictionary text selection handler')
            return
        end
        p._flipside_native_lookup=original
    end
    if M.isSelectionOnly() then
        -- There is NO save during selection. A hold/drag/release only stores a
        -- candidate; KOReader's nested dictionary search is not invoked.
        if not p._flipside_select_handler then
            p._flipside_select_handler=function(widget,text,...)
                local selected=cleanText(text)
                if selected then
                    widget._flipside_selected_meaning=selected
                    widget._flipside_selected_dict=tostring(widget.dictionary or '')
                    notify('Meaning selected. Tap Save.')
                end
                -- Even empty selection must not fall through to a lookup.
                return true
            end
        end
        p.lookupDictionaryOrWikipedia=p._flipside_select_handler
    else
        -- Restore standard KOReader selection/lookup, on this popup only.
        p.lookupDictionaryOrWikipedia=original
    end
end

local function saveSelected(p)
    if not p or not p._flipside_meaning_word then return true end
    local selected=p._flipside_selected_meaning
    if not selected then
        notify('Select a definition first, then tap Save.')
        return true
    end
    local selected_word=p._flipside_meaning_word
    local source=p._flipside_selected_dict or p.dictionary
    local ok,err=M.save(selected_word,selected,source)
    if not ok then notify(err);return true end
    -- During book reading, KOReader may select "gasped" while the card is
    -- stored as the dictionary headword "gasp". Save to both *explicitly*
    -- linked forms. Keep the original reading-form record for existing data.
    local link_failed=false
    if p._flipside_meaning_context=='reading'
            and type(p.lookupword)=='string'
            and cleanWord(p.lookupword)~=cleanWord(selected_word) then
        local safe,linked,linkerr=pcall(M.save,p.lookupword,selected,source)
        if not safe or not linked then
            logger.warn('FlipSide meaning: card-form save failed:',safe and linkerr or linked)
            link_failed=true
        end
    end
    p._flipside_selected_meaning=nil
    p._flipside_selected_dict=nil
    if link_failed then
        notify('Meaning saved for selected word. Card link failed.')
    else
        notify('Meaning saved. '..tostring(M.countForWord(p._flipside_meaning_word))..' total.')
    end
    return true
end

-- The selection handles now confirm directly via the existing Save button.
-- Reuse exactly the same text validation and persistence as normal Save.
function M.saveSelectionFromHandles(p,text)
    local selected,err=cleanText(text)
    if not selected then notify(err);return true end
    p._flipside_selected_meaning=selected
    p._flipside_selected_dict=tostring(p.dictionary or '')
    return saveSelected(p)
end

local function attachPopup(p)
    if not p or p.is_wiki then return false end
    if not p._flipside_meaning_word then
        local actual=cleanWord(p.word or p.lookupword)
        if pending_word then
            -- A FlipSide card explicitly armed this lookup.
            -- Card lookups may return their inflected displayed form while
            -- the card's stored headword is the other dictionary popup field.
            local lookup=cleanWord(p.lookupword)
            local matches_selected=pending_selected_form and pending_selected_form~=''
                and (actual==pending_selected_form or lookup==pending_selected_form)
            if actual~='' and actual~=pending_word and lookup~=pending_word
                    and not matches_selected then return false end
            p._flipside_meaning_word=pending_word
            p._flipside_meaning_context='card'
            p._fs_dictionary_outside=pending_outside;pending_outside=nil
            pending_word=nil
            pending_selected_form=nil
            pending_owner=nil
            arm_generation=arm_generation+1
        elseif (p._fs_dictionary_frame_owner or isReader(p)) and actual~='' then
            -- Ordinary book reading, including dictionary lookups before the
            -- word has been added to vocabulary. Avoid changing FM lookups.
            p._flipside_meaning_word=actual
            p._flipside_meaning_context=p._fs_dictionary_frame_owner and 'card' or 'reading'
            -- Nested dictionary windows inherit the original context, so a
            -- card lookup does not suddenly gain reading-only preferences.
            local ok,Dict=pcall(require,'ui/widget/dictquicklookup')
            local windows=ok and Dict.window_list or nil
            if type(windows)=='table' then
                for i=#windows,1,-1 do
                    local parent=windows[i]
                    if parent~=p and parent._flipside_meaning_context and not p._fs_dictionary_frame_owner then
                        p._flipside_meaning_context=parent._flipside_meaning_context
                        p._fs_dictionary_outside=parent._fs_dictionary_outside
                        break
                    end
                end
            end
        else
            return false
        end
    end
    applySelectionMode(p)
    shieldPopupTaps(p)
    if p._flipside_meaning_context=='card' and not p._fs_dictionary_dismiss_installed and type(p.onTap)=='function' then
        local Dismiss=require('flipside_popup_dismiss')
        local native=p.onTap
        p._fs_dictionary_dismiss_installed=true
        Dismiss.mark(p,function()
            if p._fs_dictionary_outside then p._fs_dictionary_outside() end
            if p.onClose then p:onClose() else UIManager:close(p) end
        end)
        p.onTap=function(self,arg,ges,...)
            if Dismiss.outside(ges and ges.pos,self.dict_frame and self.dict_frame.dimen) then
                return Dismiss.dismiss(UIManager,self)
            end
            return native(self,arg,ges,...)
        end
    end
    return true
end

-- The reading popup check is intentionally absent from FlipSide card lookups.
local function attachReadingPopup(p)
    return attachPopup(p) and p._flipside_meaning_context=='reading'
end

-- Route ordinary reading lookups to a saved meaning if opted in. This hook
-- runs *before* the expensive dictionary search, and only for top-level book
-- word lookups. Explicit Dictionary in the popup bypasses the hook once.
local function installReadingLookupRouter(dict)
    if dict._flipside_reading_meaning_router then return end
    local original=dict.onLookupWord
    if type(original)~='function' then return end
    local bypass=false
    local unpack_args=unpack or table.unpack
    dict.onLookupWord=function(reader, word, ...)
        local count=select('#',...)
        local args={...}
        -- No interception in flashcard lookups, file manager, nested lookup
        -- windows, or when the preference is disabled.
        if bypass or pending_word or not M.isReadingPopupEnabled()
                or not reader.ui or not reader.ui.doc_settings then
            return original(reader,word,unpack_args(args,1,count))
        end
        local ok,Dict=pcall(require,'ui/widget/dictquicklookup')
        if ok and Dict and type(Dict.window_list)=='table'
                and #Dict.window_list>0 then
            return original(reader,word,unpack_args(args,1,count))
        end
        local key=cleanWord(word)
        local saved=M.get(key)
        if not saved then
            return original(reader,word,unpack_args(args,1,count))
        end
        local opened=M.showPopup(key,function()
            bypass=true
            local success,err=pcall(original,reader,word,unpack_args(args,1,count))
            bypass=false
            if not success then logger.warn('FlipSide reading dictionary:',err) end
        end)
        if opened then return true end
        return original(reader,word,unpack_args(args,1,count))
    end
    dict._flipside_reading_meaning_router=true
end

function M.registerDictionaryButton(dict)
    if not dict or type(dict.addToDictButtons)~='function' then return false end
    installReadingLookupRouter(dict)
    if dict._flipside_save_meaning_button_registered then return true end
    local specs={
        {
            id=BUTTON_ID,
            conditional=true,
            row_group=LOCK_ROW,
            text='Save',
            show_func=attachPopup,
            callback=saveSelected,
            hold_callback=function(p)
                if p._flipside_meaning_word then
                    M.showPopup(p._flipside_meaning_word)
                end
            end,
        },
        {
            id=MODE_BUTTON_ID,
            conditional=true,
            row_group=LOCK_ROW,
            text_func=modeLabel,
            show_func=attachPopup,
            callback=function(p)
                M.setSelectionOnly(not M.isSelectionOnly())
                applySelectionMode(p)
                shieldPopupTaps(p)
                updateModeButton(p)
            end,
        },
        {
            id=READING_POPUP_ID,
            conditional=true,
            row_group=LOCK_ROW,
            text_func=readingPopupLabel,
            show_func=attachReadingPopup,
            callback=function(p)
                M.setReadingPopupEnabled(not M.isReadingPopupEnabled())
                updateReadingPopupButton(p)
            end,
        },
    }
    for _,spec in ipairs(specs) do
        local ok,err=pcall(dict.addToDictButtons,dict,spec)
        if not ok then
            logger.warn('FlipSide saved meaning: button registration failed:',err)
            return false
        end
    end
    dict._flipside_save_meaning_button_registered=true
    return true
end

-- Cloud snapshots include every saved meaning and individual tombstones.
-- V2 uses a new filename. It can import the old V1 remote file once; both
-- devices must run the updated plugin to exchange multiple meanings.
local function encode(s)
    return (tostring(s or ''):gsub('([^%w%-%._~])',function(c)
        return string.format('%%%02X',c:byte())
    end))
end
local function decode(s)
    if s:gsub('%%[%x][%x]',''):find('%%',1,true) then
        error('Invalid saved meaning encoding')
    end
    return (s:gsub('%%(%x%x)',function(c) return string.char(tonumber(c,16)) end))
end
local function rowLine(r)
    return table.concat({encode(r.word),encode(r.id),encode(r.text),
        encode(r.dictionary),tostring(r.updated_at),r.deleted and '1' or '0',
        r.rank and tostring(r.rank) or '',tostring(r.rank_updated_at or 0)},'\t')
end
local function prefer(a,b)
    if not a then return b end
    local winner
    if b.updated_at~=a.updated_at then
        winner=b.updated_at>a.updated_at and b or a
    elseif b.deleted~=a.deleted then
        winner=b.deleted and b or a
    else
        -- Same content timestamp: deterministic tie breaker.
        local ta=(a.text or '')..'\0'..(a.dictionary or '')
        local tb=(b.text or '')..'\0'..(b.dictionary or '')
        winner=tb>ta and b or a
    end
    -- A change to priority must not undo a newer meaning edit (or vice versa).
    local pa=tonumber(a.rank_updated_at) or 0
    local pb=tonumber(b.rank_updated_at) or 0
    local priority=(pb>pa and b) or (pa>pb and a)
        or ((tonumber(b.rank) or 0) > (tonumber(a.rank) or 0) and b or a)
    winner.rank=priority.rank
    winner.rank_updated_at=priority.rank_updated_at
    return winner
end
local function mapKey(word,id) return word..'\0'..id end
local function localMap()
    local map={}
    for word in pairs(readStore().entries) do
        local b=bucketFor(word,false)
        if b then for id,row in pairs(b) do
            local item=validRecord(word,id,row)
            if item then
                local key=mapKey(word,id)
                map[key]=prefer(map[key],item)
            end
        end end
    end
    return map
end
local function saveMap(map)
    local st=readStore()
    for _,row in pairs(map) do
        local b=bucketFor(row.word,true)
        b[row.id]={text=row.text,dictionary=row.dictionary,
            updated_at=row.updated_at,deleted=row.deleted,
            rank=row.rank,rank_updated_at=row.rank_updated_at}
    end
    persist()
end
local function merge(a,b)
    local result={}
    for key,row in pairs(a) do result[key]=row end
    for key,row in pairs(b) do result[key]=prefer(result[key],row) end
    return result
end
local function writeSnapshot(map)
    local temp=SNAPSHOT..'.writing'
    local f=assert(io.open(temp,'wb'))
    local ok,err=pcall(function()
        assert(f:write(HEADER,'\n'))
        local keys={}
        for key in pairs(map) do keys[#keys+1]=key end
        table.sort(keys)
        for _,key in ipairs(keys) do assert(f:write(rowLine(map[key]),'\n')) end
        assert(f:flush())
    end)
    f:close()
    if not ok then os.remove(temp);error(err) end
    local renamed,reason=os.rename(temp,SNAPSHOT)
    if not renamed then os.remove(temp);error(reason or 'Unable to save meaning snapshot') end
end
local function readSnapshot(path)
    local f=assert(io.open(path,'rb'))
    local data=f:read(MAX_SNAPSHOT+1) or ''
    f:close()
    if #data>MAX_SNAPSHOT then error('Cloud saved meanings snapshot is too large') end
    local header=data:match('^([^\r\n]*)')
    if header~=HEADER and header~=PREVIOUS_HEADER and header~=LEGACY_HEADER then
        error('Invalid FlipSide saved meanings snapshot')
    end
    local map={}
    local linecount=0
    for line in data:gmatch('[^\r\n]+') do
        if line~=header then
            linecount=linecount+1
            if linecount>200000 then error('Too many saved meanings') end
            local cols={}
            for cell in (line..'\t'):gmatch('(.-)\t') do cols[#cols+1]=cell end
            local legacy=header==LEGACY_HEADER
            local previous=header==PREVIOUS_HEADER
            if #cols~=(legacy and 5 or previous and 6 or 8) then
                error('Invalid meaning record columns')
            end
            local word=cleanWord(decode(cols[1]))
            local id=legacy and 'legacy' or decode(cols[2])
            local stamp=tonumber(cols[legacy and 4 or 5])
            local flag=cols[legacy and 5 or 6]
            local savedText=decode(cols[legacy and 2 or 3])
            local dictionary=decode(cols[legacy and 3 or 4])
            if word=='' or #word>2048 or id=='' or #id>128 or not stamp
                    or stamp<0 or (flag~='0' and flag~='1') or
                    #savedText>MAX_TEXT or #dictionary>512 then
                error('Invalid saved meaning record')
            end
            local rank=(not legacy and not previous and cols[7]~='')
                and tonumber(cols[7]) or nil
            local rankstamp=(not legacy and not previous) and tonumber(cols[8]) or 0
            if rank and (rank<1 or rank>200000) then error('Invalid meaning rank') end
            if not rankstamp or rankstamp<0 then error('Invalid rank timestamp') end
            local row=validRecord(word,id,{text=savedText,dictionary=dictionary,
                updated_at=stamp,deleted=flag=='1',rank=rank,
                rank_updated_at=rankstamp})
            if not row then error('Invalid saved meaning data') end
            local key=mapKey(word,id)
            map[key]=prefer(map[key],row)
        end
    end
    return map
end
local function getCloud(ui)
    if ui and ui.cloudstorage and type(ui.cloudstorage.providers)=='table' then
        return ui.cloudstorage
    end
    local ok,loader=pcall(require,'pluginloader')
    if ok and loader and loader.getPluginInstance then
        local found,cloud=pcall(loader.getPluginInstance,loader,'cloudstorage')
        if found and cloud and type(cloud.providers)=='table' then return cloud end
    end
end
function M.getFolder()
    return require('flipside_dictionary_locks').getFolder()
end
function M.syncNow(plugin,done)
    local function fail(err)
        if done then done(false,tostring(err)) else alert(tostring(err)) end
        return true
    end
    if syncing then return fail('Saved meanings sync already in progress') end
    local folder=M.getFolder()
    if type(folder)~='table' or not folder.type or not folder.url then
        return fail('Configure Dictionary cloud folder in Aa > Sync settings first')
    end
    local cloud=getCloud(plugin and plugin.ui)
    local provider=cloud and cloud.providers[folder.type]
    if not provider or type(provider.run)~='function' or
            type(provider.downloadFile)~='function' or type(provider.uploadFile)~='function' then
        return fail('KOReader Cloud Storage provider unavailable')
    end
    local remote=folder.url:gsub('/+$','')..'/'..SNAPSHOT:match('[^/]+$')
    local previousRemote=folder.url:gsub('/+$','')..'/'..PREVIOUS_SNAPSHOT:match('[^/]+$')
    local legacyRemote=folder.url:gsub('/+$','')..'/'..LEGACY_SNAPSHOT:match('[^/]+$')
    syncing=true
    provider.base=util.tableDeepCopy(folder)
    local runok,runerr=pcall(provider.run,function()
        require("lib.sync.flipside_sync_utils").runTransfer(provider,function(provider)
            local ok,result=pcall(function()
                local function finishMeanings(map)
                    local count=0
                    for _,row in pairs(map) do if not row.deleted then count=count+1 end end
                    local aiOK,aiCount=require('flipside_ai_context_store').syncTransfer(provider,folder)
                    if not aiOK then error('AI meanings: '..tostring(aiCount)) end
                    return tostring(count)..' meanings + '..tostring(aiCount)..' AI meanings synced'
                end
                for attempt=1,4 do
                    local target=SNAPSHOT..'.incoming'
                    os.remove(target)
                    local code,etag=provider.downloadFile(remote,target)
                    local incoming={}
                    if code==200 then
                        incoming=readSnapshot(target)
                    elseif code==404 or (folder.type=='ftp' and code==550) then
                        -- First V3 sync: import V2, or V1 if V2 was absent.
                        local previousFile=PREVIOUS_SNAPSHOT..'.incoming'
                        os.remove(previousFile)
                        local previousCode=provider.downloadFile(previousRemote,previousFile)
                        if previousCode==200 then
                            incoming=readSnapshot(previousFile)
                        elseif previousCode==404 or (folder.type=='ftp' and previousCode==550) then
                            local legacyFile=LEGACY_SNAPSHOT..'.incoming'
                            os.remove(legacyFile)
                            local oldCode=provider.downloadFile(legacyRemote,legacyFile)
                            if oldCode==200 then incoming=readSnapshot(legacyFile)
                            elseif oldCode~=404 and not (folder.type=='ftp' and oldCode==550) then
                                os.remove(legacyFile)
                                error('Legacy meanings download HTTP '..tostring(oldCode))
                            end
                            os.remove(legacyFile)
                        else
                            os.remove(previousFile)
                            error('V2 meanings download HTTP '..tostring(previousCode))
                        end
                        os.remove(previousFile)
                    elseif code==409 and folder.type=='dropbox' then
                        local f=io.open(target,'rb')
                        local body=f and f:read(8192) or ''
                        if f then f:close() end
                        if not body:match('"error_summary"%s*:%s*"path/not_found') then
                            error('Dropbox error 409; upload canceled')
                        end
                    else
                        error('Saved meanings download HTTP '..tostring(code)..'; upload canceled')
                    end
                    os.remove(target)
                    local localRows=localMap()
                    -- A current-format snapshot that already matches needs no
                    -- rewrite, upload or local settings flush. Still sync AI.
                    if code==200 and require('lib.sync.flipside_sync_utils').sameData(localRows,incoming) then
                        return finishMeanings(localRows)
                    end
                    local merged=merge(localRows,incoming)
                    writeSnapshot(merged)
                    local uploaded=provider.uploadFile(folder.url,SNAPSHOT,etag,true)
                    if type(uploaded)=='number' and uploaded>=200 and uploaded<300 then
                        saveMap(merge(localMap(),merged))
                        return finishMeanings(merged)
                    end
                    if uploaded~=412 then
                        error('Saved meanings upload HTTP '..tostring(uploaded))
                    end
                end
                error('Saved meanings changed during sync; try again')
            end)
            syncing=false
            os.remove(SNAPSHOT..'.incoming')
            os.remove(LEGACY_SNAPSHOT..'.incoming')
            os.remove(PREVIOUS_SNAPSHOT..'.incoming')
            if done then done(ok,tostring(result))
            else alert(ok and 'Saved meanings synchronized.' or tostring(result)) end
        end,function(err) syncing=false; fail(err) end)
    end)
    if not runok then syncing=false;return fail(runerr) end
    return true
end

-- The same screen-space safe rectangle used by the individual saved/AI
-- meanings. Resolve ownership before native init: buildButtonLayout attaches
-- the card context only AFTER KOReader has already chosen the title width.
local function reviewOwner(p)
    if p.is_wiki then return end
    local function live(owner)
        return owner and owner.state=='card' and not owner._closing
            and not owner._sleep_paused and UIManager:isWidgetShown(owner)
    end
    if pending_word and live(pending_owner) then
        local actual,lookup=cleanWord(p.word or p.lookupword),cleanWord(p.lookupword)
        if actual=='' or actual==pending_word or lookup==pending_word
                or (pending_selected_form and pending_selected_form~=''
                    and (actual==pending_selected_form or lookup==pending_selected_form)) then
            return pending_owner
        end
    end
    -- Nested lookup / native temporary-large replacement of a card viewer.
    local top=require('flipside_popup_dismiss').top(UIManager)
    local dictionary=p.ui and p.ui.dictionary
    if dictionary and top and dictionary.lookup_progress_msg==top then
        -- Native lookup constructs its result before removing the progress
        -- message. Inspect only the nearest visible window below that exact
        -- message, so normal reading and unrelated dialogs cannot inherit.
        local found=false
        for i=#(UIManager._window_stack or {}),1,-1 do
            local w=UIManager._window_stack[i].widget
            if w==top then found=true
            elseif found and w and not w.invisible and not w.toast and (not w.skip_paint or w.modal) then
                top=w;break
            end
        end
    end
    if top and top._flipside_meaning_context=='card' and not top.is_wiki
            and live(top._fs_dictionary_frame_owner) then
        p._fs_dictionary_outside=top._fs_dictionary_outside
        return top._fs_dictionary_frame_owner
    end
end

local function safeInterior(owner)
    local rect=owner._flipside_meaning_safe
    if not rect then return end -- default / plain styles retain native geometry
    local screen=require('device').screen
    local x,y=math.max(0,math.ceil(rect.x)),math.max(0,math.ceil(rect.y))
    local r,b=math.min(screen:getWidth(),math.floor(rect.x+rect.w)),
        math.min(screen:getHeight(),math.floor(rect.y+rect.h))
    if r>x and b>y then return {x=x,y=y,w=r-x,h=b-y} end
end

-- Native init uses self.width (but overwrites it in large-window mode),
-- then calls _instantiateScrollWidget after measuring the title, word and
-- footer, before creating the enclosing frame. Adapt just this instance at
-- these two boundaries; never change the screen or reader preferences.
local function initCardDictionary(p,native,...)
    local owner=reviewOwner(p)
    if not owner then return native(p,...) end
    p._fs_dictionary_frame_owner=owner
    local safe=safeInterior(owner)
    if not safe then
        if owner._flipside_meaning_frame then p._fs_dictionary_frame_fit_failed=true end
        return native(p,...)
    end
    local instantiate=p._instantiateScrollWidget
    local mt=getmetatable(p)
    if type(instantiate)~='function' or type(mt)~='table' then
        p._fs_dictionary_frame_fit_failed=true
        return native(p,...)
    end
    -- A temporary instance metatable clamps *only* the width assignment.
    -- Copy native metamethods, forward all other reads/writes unchanged,
    -- and restore both the class identity and method even on native errors.
    local prior=rawget(p,'_instantiateScrollWidget')
    local width=safe.w
    local proxy={}
    for k,v in pairs(mt) do proxy[k]=v end
    proxy.__index=function(t,k)
        if k=='width' then return width end
        local index=mt.__index
        if type(index)=='function' then return index(t,k) end
        if type(index)=='table' then return index[k] end
    end
    proxy.__newindex=function(t,k,v)
        if k=='width' then width=type(v)=='number' and math.min(v,safe.w) or safe.w;return end
        local newindex=mt.__newindex
        if type(newindex)=='function' then return newindex(t,k,v) end
        if type(newindex)=='table' then newindex[k]=v else rawset(t,k,v) end
    end
    rawset(p,'width',nil)
    setmetatable(p,proxy)
    local fitted=false
    rawset(p,'_instantiateScrollWidget',function(self,...)
        if not fitted and self.region and self.height and self.definition_height
                and self.definition_line_height and self.definition_line_height>0 then
            local line=self.definition_line_height
            local overhead=self.height-self.definition_height
            local max_lines=math.floor((safe.h-overhead)/line)
            if overhead>=0 and max_lines>=1 then
                local lines=math.max(1,math.floor(self.definition_height/line))
                self.definition_height=math.min(lines,max_lines)*line
                self.height=overhead+self.definition_height
                self.region.x,self.region.y=safe.x,safe.y
                self.region.w,self.region.h=safe.w,safe.h
                self.align='center'
                fitted=true
            end
        end
        return instantiate(self,...)
    end)
    local result={pcall(native,p,...)}
    setmetatable(p,mt)
    rawset(p,'width',width)
    rawset(p,'_instantiateScrollWidget',prior)
    if not result[1] then error(result[2],0) end
    local size=p.dict_frame and p.dict_frame:getSize()
    if fitted and size and size.w<=safe.w and size.h<=safe.h then
        p._fs_dictionary_frame_safe=safe
        -- Keep pre-paint geometry queries consistent with the actual native
        -- WidgetContainer center alignment (including a nonzero x origin).
        if type(p.getInitialVisibleArea)=='function' then
            p.getInitialVisibleArea=function(self)
                local area=self.dict_frame:getSize()
                return require('ui/geometry'):new{
                    x=safe.x+math.floor((safe.w-area.w)/2),
                    y=safe.y+math.floor((safe.h-area.h)/2),w=area.w,h=area.h}
            end
        end
        -- KOReader forwards drag/swipe methods explicitly even when the
        -- movable widget has no gesture registrations. Keep only its own
        -- movement disabled; native definition selection/scroll still runs.
        local movable=p.movable
        if movable then
            movable.unmovable=true
            movable.is_movable_with_keys=false
            movable.ges_events={}
            for _,name in ipairs({'onMovableSwipe','onMovableTouch','onMovableHold',
                'onMovableHoldPan','onMovableHoldRelease','onMovablePan','onMovablePanRelease'}) do
                movable[name]=function() return false end
            end
            if movable.setMovedOffset then movable:setMovedOffset({x=0,y=0}) end
        end
    else
        -- Do not paint an ornamental frame underneath an unverified layout.
        -- A very small landscape area or an incompatible native version can
        -- still show its ordinary dictionary without clipping definitions.
        p._fs_dictionary_frame_fit_failed=true
        logger.warn('FlipSide native dictionary cannot fit measured card interior')
    end
    return (table.unpack or unpack)(result,2)
end

-- Both Default and fitted cards use the native dictionary frame. The review
-- center is painted on a white root, with the prompt concealed. Use the
-- known clean background only inside that area: a partial repaint can leave
-- the previous antialiased outline in the framebuffer, and blending against
-- it again darkens the edge. Do not assume white over footer or other windows.
local function protectCardDictionary(p)
    local owner=p._fs_dictionary_frame_owner
    if p.is_wiki or p._flipside_meaning_context~='card' then return end
    local frame=p.dict_frame
    if not frame or type(frame.paintTo)~='function' then return end
    local function parentAt(x,y)
        if not owner then return end
        local rect=p._fs_dictionary_frame_safe
        if not rect and (not owner._flipside_meaning_frame or p._fs_dictionary_frame_fit_failed) then
            rect=owner.card_rect
        end
        if not rect or x<rect.x or y<rect.y or x>=rect.x+rect.w or y>=rect.y+rect.h then return end
        -- Nested lookups may have another dictionary under their corners.
        for _,entry in ipairs(UIManager._window_stack or {}) do
            local w=entry.widget
            if w==p then break end
            if w and w~=owner and w._fs_dictionary_frame_owner==owner and not w.is_wiki then
                return
            end
        end
        return 255
    end
    local screen=require('device').screen
    local radius=screen.scaleBySize and screen:scaleBySize(12) or 12
    require('flipside_ai_smooth_frame').protectNativeOutline(frame,parentAt,radius,function(mode,r,b,z)
        if frame._fs_dictionary_outline_logged then return end
        frame._fs_dictionary_outline_logged=true
        logger.info('FlipSide dictionary outline painted',mode,r,b,z.w,z.h)
    end)
    -- Reattach if a native dictionary update or another plugin rebuilds the
    -- frame between init/show and the actual paint. Instance-local only.
    if not p._fs_dictionary_paint_guard and type(p.paintTo)=='function' then
        local paint=p.paintTo
        p._fs_dictionary_paint_guard=true
        p.paintTo=function(self,...)
            protectCardDictionary(self)
            return paint(self,...)
        end
    end
end

-- FlipSide-only results selector. Use the same screen-space interior as the
-- definition viewer; keep the native two-column result actions and selection.
-- All pages have equal row counts/heights, including the last partial page.
local function showCardResults(p)
    local owner=p._fs_dictionary_frame_owner
    if p.is_wiki or p._flipside_meaning_context~='card' or not owner
            or owner._closing or owner._sleep_paused or not UIManager:isWidgetShown(owner)
            or not UIManager:isWidgetShown(p) then return false end
    -- Plain/default cards must use KOReader's own result menu, not the
    -- card rectangle as a substitute for a fitted dictionary.
    local interior=p._fs_dictionary_frame_safe
    if not owner._flipside_meaning_frame or not interior or p._fs_dictionary_frame_fit_failed
            or not p.dict_frame or type(p.results)~='table' or #p.results==0 then return false end
    local dims=p.dict_frame:getSize()
    if not dims or dims.w<=0 or dims.h<=0 then return false end
    -- Match the actual dictionary shell, not the maximum available interior.
    local painted=p.dict_frame.dimen
    local x=painted and painted.x or interior.x+math.floor((interior.w-dims.w)/2)
    local y=painted and painted.y or interior.y+math.floor((interior.h-dims.h)/2)
    local safe={x=x,y=y,w=dims.w,h=dims.h}
    if x<interior.x or y<interior.y or x+dims.w>interior.x+interior.w
            or y+dims.h>interior.y+interior.h then return false end
    local Screen=require('device').screen
    local ButtonDialog=require('ui/widget/buttondialog')
    local Geom=require('ui/geometry')
    local GestureRange=require('ui/gesturerange')
    local Size=require('ui/size')
    local width=math.floor(safe.w)
    local height=math.floor(safe.h)
    if width<Screen:scaleBySize(140) or height<Screen:scaleBySize(70) then return false end
    local row_h=Screen:scaleBySize(42)
    local dot_h=Screen:scaleBySize(30)
    local sep=Size.line.medium or 1
    local per=math.min(#p.results,math.max(1,math.floor((height-dot_h-2*Size.border.window-3*sep)/(row_h+sep))))
    local page,dialog=1,nil
    local row_extra,dot_extra=0,0
    -- safeInterior returns numeric coordinates, not a native Geom. The
    -- refresh queue invokes openIntersectWith/combine on its regions.
    -- Give each request its own Geom so the measured layout stays immutable.
    local function dirtyResults()
        UIManager:setDirty('all','ui',Geom:new{x=safe.x,y=safe.y,w=safe.w,h=safe.h})
    end
    local function count() return math.ceil(#p.results/per) end
    local function alive()
        return not owner._closing and not owner._sleep_paused and UIManager:isWidgetShown(p)
    end
    local function close()
        if not dialog then return end
        if p.menu_opened then p.menu_opened[dialog]=nil end
        if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
    end
    local function choose(index)
        if not alive() then close();return end
        close();p:changeDictionary(index)
    end
    local function turn(n)
        if not alive() or not UIManager:isWidgetShown(dialog) or n<1 or n>count() or n==page then return true end
        page=n
        dialog.buttons=dialog._fs_result_rows()
        -- ButtonDialog:init otherwise retains the old focus layout.
        dialog.layout=nil
        dialog:reinit()
        dialog._fs_pin_results()
        dirtyResults()
        return true
    end
    local function rows()
        local buttons={}
        for i=1,per do
            local idx=(page-1)*per+i
            local result=p.results[idx]
            if result then
                local bold=idx==p.dict_index
                buttons[#buttons+1]={
                    {text=result.word,lang=result.ifo_lang and result.ifo_lang.lang_in,
                        font_size=18,font_bold=bold,align='left',height=row_h+row_extra,
                        callback=function() choose(idx) end,
                        hold_callback=function()
                            -- Match native result-word hold: close this selector,
                            -- then look up the selected word in the same card.
                            if not alive() then close();return end
                            close();p.ui:handleEvent(require('ui/event'):new('LookupWord',result.word))
                        end},
                    {text=result.dict,lang=result.ifo_lang and result.ifo_lang.lang_out,
                        font_size=18,font_bold=bold,height=row_h+row_extra,callback=function() choose(idx) end},
                }
            else
                buttons[#buttons+1]={{text='',enabled=false,height=row_h+row_extra},{text='',enabled=false,height=row_h+row_extra}}
            end
        end
        local dots={}
        local total=count()
        local visible=math.max(1,math.min(9,math.floor(width/Screen:scaleBySize(36))))
        local first=math.max(1,math.min(page-math.floor(visible/2),total-visible+1))
        for n=first,math.min(total,first+visible-1) do
            local target=n
            dots[#dots+1]={text=n==page and '●' or '○',font_size=14,height=dot_h+dot_extra,
                callback=function() return turn(target) end}
        end
        buttons[#buttons+1]=dots
        return buttons
    end
    local function make()
        page=math.max(1,math.min(count(),math.ceil((p.dict_index or 1)/per)))
        return ButtonDialog:new{width=width,buttons=rows(),modal=true,
            _vocab_no_flash_surface=true, _fs_dictionary_results_parent=p,
            tap_close_callback=function() if p.menu_opened then p.menu_opened[dialog]=nil end end}
    end
    -- Measure the actual native frame, including all row separators and
    -- padding, rather than relying on the initial estimate.
    while per>=1 do
        row_extra,dot_extra=0,0
        dialog=make()
        local actual=dialog.movable and dialog.movable[1] and dialog.movable[1]:getSize()
        if actual and actual.w==width and actual.h<=height and not dialog.cropping_widget then
            local spare=height-actual.h
            if spare>0 then
                -- Native Button heights describe the label, not its outer
                -- padding. Measure first, then distribute the exact remainder.
                row_extra=math.floor(spare/(per+1))
                dot_extra=spare-per*row_extra
                dialog:free()
                dialog=make()
                actual=dialog.movable and dialog.movable[1] and dialog.movable[1]:getSize()
            end
            if actual and actual.w==width and actual.h==height and not dialog.cropping_widget then break end
        end
        if dialog.free then dialog:free() end
        dialog=nil;per=per-1
    end
    if not dialog then return false end
    local function pin()
        local movable=dialog.movable
        movable.unmovable=true;movable.is_movable_with_keys=false;movable.ges_events={}
        if movable.key_events then movable.key_events.MovePositionTop=nil;movable.key_events.MovePositionBottom=nil end
        -- Reinit replaces the native results frame on every page turn.
        if type(movable[1].paintTo)=='function' then
            require('flipside_ai_smooth_frame').protectNativeOutline(movable[1])
        end
        local dims=movable[1]:getSize()
        local x=math.floor(safe.x+(safe.w-dims.w)/2)-math.floor((Screen:getWidth()-dims.w)/2)
        local y=math.floor(safe.y+(safe.h-dims.h)/2)-math.floor((Screen:getHeight()-dims.h)/2)
        movable:setMovedOffset(Geom:new{x=x,y=y})
    end
    dialog._fs_result_rows=rows;dialog._fs_pin_results=pin
    dialog.ges_events=dialog.ges_events or {}
    dialog.ges_events.SwipeResults={GestureRange:new{ges='swipe',range=function()return dialog.movable.dimen end}}
    dialog.onSwipeResults=function(_,_,ges)
        local dir=ges and ges.direction
        if dir=='west' or dir=='north' then return turn(page+1) end
        if dir=='east' or dir=='south' then return turn(page-1) end
        return true
    end
    dialog.onShow=function(self) UIManager:setDirty(self,function()return 'ui',self.movable.dimen end) end
    dialog.onCloseWidget=function(self)
        if p.menu_opened then p.menu_opened[self]=nil end
        dirtyResults()
    end
    pin()
    p.menu_opened=p.menu_opened or {};p.menu_opened[dialog]=true
    UIManager:show(dialog)
    return true
end

-- Compact footer only for dictionaries opened from FlipSide cards. Keep
-- the native title bar (including its close icon), content and gestures.
-- Filter the final runtime rows, not the global registry or saved layout.
local CARD_FOOTER_IDS={LOCK_ROW, BUTTON_ID, MODE_BUTTON_ID}
local function compactCardDictionaryRows(rows)
    local allowed={}
    for _,id in ipairs(CARD_FOOTER_IDS) do allowed[id]=true end
    local found={}
    for _,row in ipairs(rows) do
        if type(row)=='table' then
            for _,button in ipairs(row) do
                if type(button)=='table' and allowed[button.id] and not found[button.id] then
                    found[button.id]=button
                end
            end
        end
    end
    local footer={}
    for _,id in ipairs(CARD_FOOTER_IDS) do
        if found[id] then
            -- Copy the native spec so callback/hold/enable state is retained,
            -- without changing shared widths or other popup instances.
            local button={}
            for key,value in pairs(found[id]) do button[key]=value end
            button.width=nil
            footer[#footer+1]=button
        end
    end
    -- Defensive compatibility: if the native API failed to supply our
    -- controls, keep the original layout instead of an empty ButtonTable.
    if #footer==0 then return rows end
    return {footer}
end

do
    local ok,DictQuickLookup=pcall(require,'ui/widget/dictquicklookup')
    if ok and DictQuickLookup and not DictQuickLookup._flipside_selection_tap_shields_v1 then
        DictQuickLookup._flipside_selection_tap_shields_v1=true
        local nativeInit=DictQuickLookup.init
        if type(nativeInit)=='function' then
            DictQuickLookup.init=function(p,...)
                local result={initCardDictionary(p,nativeInit,...)}
                protectCardDictionary(p)
                return (table.unpack or unpack)(result)
            end
        end
        local nativeResults=DictQuickLookup.onShowResultsMenu
        if type(nativeResults)=='function' then
            DictQuickLookup.onShowResultsMenu=function(p,...)
                if showCardResults(p) then return true end
                local owner=p._fs_dictionary_frame_owner
                if p.is_wiki or p._flipside_meaning_context~='card' or not owner
                        or owner._closing or not UIManager:isWidgetShown(owner)
                        or not UIManager:isWidgetShown(p) then return nativeResults(p,...) end
                -- Keep the default template's native selector untouched. Only
                -- identify the exact newly opened native menu for review paint.
                local existing={}
                for menu in pairs(p.menu_opened or {}) do existing[menu]=true end
                p._fs_native_results_opening=true
                local ok,result=pcall(nativeResults,p,...)
                p._fs_native_results_opening=nil
                if not ok then error(result,0) end
                for menu in pairs(p.menu_opened or {}) do
                    if not existing[menu] and UIManager:isWidgetShown(menu) then
                        menu._fs_dictionary_results_parent=p
                    end
                end
                return result
            end
        end
        local nativeBuild=DictQuickLookup.buildButtonLayout
        if type(nativeBuild)=='function' then
            DictQuickLookup.buildButtonLayout=function(p,...)
                local rows=nativeBuild(p,...)
                -- The registered Save/ON show_func attaches the explicit card
                -- context while nativeBuild assembles its conditional rows.
                -- Do not infer it from an open book or from global UI state.
                if not p.is_wiki and p._flipside_meaning_context=='card'
                        and type(rows)=='table' then
                    return compactCardDictionaryRows(rows)
                end
                return rows
            end
        end
        -- onShow is called after the scroll widgets have been initialized.
        -- Other plugins may have already wrapped onShow; preserve their chain.
        local nativeShow=DictQuickLookup.onShow
        DictQuickLookup.onShow=function(p,...)
            protectCardDictionary(p)
            local result
            if nativeShow then result=nativeShow(p,...) end
            if p._flipside_meaning_word and not p.is_wiki then
                shieldPopupTaps(p)
            end
            return result
        end
    end
end

return M
