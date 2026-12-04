-- Manual-only contextual AI action. Does not alter dictionary or review gestures.
local M={}
local C=require('flipside_ai_config')
local A=require('flipside_ai_define')
local Context=require('flipside_ai_context')
local Store=require('flipside_ai_context_store')
local Prefs=require('flipside_ai_preferences')
local Languages=require('flipside_ai_languages')
local Sections=require('flipside_ai_sections')
local Failure=require('flipside_ai_generation_log')
local Meta=require('flipside_ai_generation_metadata')
local Response=require('flipside_ai_response')
local Recovery=require('flipside_ai_batch_recovery')
local logOK,logger=pcall(require,'logger')
local function renderWarning(stage)
    if logOK and logger and logger.warn then logger.warn('FlipSide AI Define: '..stage..' failed') end
end
function M.generate(cfg,prompt,done,alive,inline)
    local manual=inline and inline.manual_access_proof and not inline.background
    if cfg.definition_source=='subscription' then
        local D=require('device')
        local kindle=D.isKindle and D:isKindle() and true or false
        local function result(r,proof)
            if manual and type(proof)=='function' then
                done(r,function()
                    local now=require('device')
                    local current=now.isKindle and now:isKindle() and true or false
                    return current==kindle and proof()
                end)
            else done(r) end
        end
        if kindle then
            -- Fast tier only when listed in this device session's fresh catalogue.
            return require('flipside_ai_device_menu').generate(prompt,result,alive,inline,cfg.faster_models,cfg.model_update_days)
        end
        return require('flipside_ai_siwc_menu').generate(prompt,cfg.faster_models,result,alive,inline)
    end
    local p=C.profile(cfg); local model=require('flipside_ai_fast').profile(p).model
    return A.generate(p,prompt,function(r)
        r.model=model
        if manual and r.ok then done(r,function() return true end) else done(r) end
    end,inline)
end
function M.open(owner,card,front,hidden,newInfo,extra,reading)
    local Only=require('flipside_ai_definition_only')
    local onlyMode=extra~=nil
    local UI=require('ui/uimanager'); local Dialog=require('ui/widget/buttondialog'); local D=require('device')
    local function ownerAlive()
        if reading then return reading.alive() end
        return UI:isWidgetShown(owner) and not owner._closing and owner.state=='card' and owner.cards[owner.idx]==card
    end
    local function info(s) if ownerAlive() then
        local w=newInfo({text=s}); w.modal=true; UI:show(w)
    end end
    if not ownerAlive() then return false end
    local cfg,e=C.load(); if not cfg then info(A.message(e)); return false end
    local c,reason=Context.capture(card,front,hidden); if not c then info(reason); return false end
    local lang=extra and extra.language or cfg.definition_language or 'English'; local key=Context.key(c,lang)
    local meanings,storeError=Store.list(key)
    if storeError then info(storeError); return false end
    -- A generation dialog is a draft editor, not a second saved viewer.
    local definition=nil
    local drafts,position={},0
    local previewIndex=1
    local draftLang,draftKey=nil,nil
    local saved={}
    local readingCommitted=false
    for _,text in ipairs(meanings) do saved[text]=true end
    local dialog,child,closed,pending,ticket=nil,nil,false,false,0
    local status,started=nil,nil
    local progress
    local pausedWork,transportWidget,setup
    local function individual() return not reading and not extra and not onlyMode end
    local owned_overlay
    local function promptOverlay(w)
        if reading then return end
        if w then
            -- Prompt visibility is independent of the optional frame geometry.
            if not owner.card_rect then return end
            owned_overlay=w
            owner._flipside_meaning_prompt_overlay=w
            local native=w.onCloseWidget
            w.onCloseWidget=function(widget,...)
                if native then native(widget,...) end
                if owner._flipside_meaning_prompt_overlay==widget then
                    owner._flipside_meaning_prompt_overlay=nil
                    if ownerAlive() and owner.card_rect then UI:setDirty('all','ui',owner.card_rect) end
                end
            end
        elseif owner._flipside_meaning_prompt_overlay==owned_overlay then
            owner._flipside_meaning_prompt_overlay=nil
        else return end
        if ownerAlive() and owner.card_rect then UI:setDirty('all','ui',owner.card_rect) end
    end
    local function cancel()
        local w=transportWidget or dialog
        local cb=w and w.dismiss_callback
        if pending and type(cb)=='function' then cb() end
        if pending and progress and progress.paused then
            ticket=ticket+1;pending=false;pausedWork=nil;transportWidget=nil
        end
    end
    local function sessionAlive() return not closed and ownerAlive() end
    local function alive() return sessionAlive() and dialog and UI:isWidgetShown(dialog) end
    local function configuring()
        return not onlyMode and sessionAlive() and (not pending or (individual() and progress and progress.paused)) and (alive() or (child and UI:isWidgetShown(child)))
    end
    -- A selection is local to this open setup until a lifecycle boundary.
    -- Never start a timer or read/write the configuration on rapid taps.
    local pendingQuantity
    local function flushQuantity(silent)
        if pendingQuantity==nil then return true end
        local fresh,e=C.load()
        local ok,reason
        if fresh then
            local unchanged=fresh.manual_quantity==pendingQuantity
            ok,reason=C.update(fresh,'manual_quantity',pendingQuantity)
            if ok and not unchanged then ok,reason=C.save(fresh) end
        else reason=e end
        if ok then cfg=fresh;pendingQuantity=nil;return true end
        -- Keep the visible choice available for retry, and never start a
        -- generation using the old persisted quantity without telling the user.
        if not silent then info(A.message(reason)) end
        return false,reason
    end
    local function hideMain()
        local old=dialog; dialog=nil
        if old and UI:isWidgetShown(old) then UI:close(old) end
    end
    local function hideChild()
        local old=child; child=nil
        if old and UI:isWidgetShown(old) then UI:close(old) end
    end
    local function close(returnId,discardNavigation)
        if closed then return end
        local stored,err=flushQuantity(true)
        closed=true; ticket=ticket+1
        cancel()
        hideChild(); hideMain()
        promptOverlay(nil)
        if not stored then info(A.message(err)) end
        if not discardNavigation and extra and extra.onReturn and ownerAlive() then
            UI:nextTick(function() if ownerAlive() then extra.onReturn(returnId or extra.id) end end)
        end
    end
    local render,generate
    local function stopIndividual()
        if not pending or not individual() then return end
        local w=transportWidget or dialog
        local cb=w and w.dismiss_callback
        -- Invalidate before cancellation: a synchronous or late response cannot
        -- publish to the current card, nor to another card after navigation.
        ticket=ticket+1;pending=false;pausedWork=nil;transportWidget=nil
        status=nil;setup=true
        if type(cb)=='function' then pcall(cb) end
        if sessionAlive() then render() end
    end
    local function pauseIndividual()
        if not pending or not individual() or not alive() or child then return end
        progress.paused=not progress.paused
        local resume=not progress.paused and pausedWork or nil
        if resume then pausedWork=nil end
        if render() and resume then UI:nextTick(resume) end
    end
    local modes={}
    local function switchMode()
        if extra or pending or child or not alive() then return end
        if not flushQuantity() then return end
        modes[onlyMode]={drafts=drafts,position=position,definition=definition,draftLang=draftLang,draftKey=draftKey,saved=saved}
        onlyMode=not onlyMode
        setup=nil;status=nil;previewIndex=1
        local m=modes[onlyMode] or {drafts={},position=0,saved={}}
        drafts,position,definition,draftLang,draftKey,saved=m.drafts,m.position,m.definition,m.draftLang,m.draftKey,m.saved
        render()
    end
    local function regional(w)
        w.onCloseWidget=function(self)
            if self.movable and self.movable.dimen then UI:setDirty(nil,function() return 'ui',self.movable.dimen end)
            else UI:setDirty(nil,'ui') end
        end
        return w
    end
    -- A native ButtonDialog is nonmodal by default and is inserted below a
    -- modal AI view. Explicitly replace the visible view, never stack them.
    local Dismiss=require("flipside_popup_dismiss")
    local function outside() close(nil,true) end
    local function settingsSafe()
        if reading then return nil end
        return require('flipside_review_popup_position').settingsBounds(D.screen,owner.card_rect,
            owner._flipside_meaning_safe,owner._fs_review_controls_rect)
    end
    local function showChild(w)
        if not reading and not settingsSafe() then
            if w.free then w:free() end
            return
        end
        hideChild(); hideMain()
        w.modal=true
        -- Only this review-card AI editor's own settings keep its footer.
        if not reading then w._fs_review_ai_settings_owner=owner end
        if not reading and owner._flipside_meaning_safe and w._fs_review_framed_settings then w._fs_review_framed_settings_owner=owner end
        child=w; Dismiss.mark(w,outside); UI:show(w); promptOverlay(w)
    end
    local function openChild(title,rows,goBack)
        if not configuring() then return end
        -- Match Meaning options: use the same saved font family, menu size
        -- bounds and explicit bold heading. Keep native ButtonDialog events.
        local Font=require('ui/font'); local Size=require('ui/size')
        local Text=require('ui/widget/textboxwidget')
        local typography=require('flipside_ai_batch_typography')
        local key,size=typography.name(),typography.SIZE or 17
        local valid,face=pcall(Font.getFace,Font,key,size)
        local headingSize=math.min(25,size)
        local headOK,headFace=pcall(Font.getFace,Font,key,headingSize)
        if not valid or not face or not headOK or not headFace then
            key='cfont'; headFace=Font:getFace(key,headingSize)
        end
        local w
        table.insert(rows,1,{{text="‹  Back",align="left",callback=function()
            if child==w and not closed and sessionAlive() then goBack() end
        end}})
        for _,row in ipairs(rows) do
            for _,button in ipairs(row) do
                button.font_face=key; button.font_size=size
                button.font_bold=false
            end
        end
        local width=math.floor(math.min(D.screen:getWidth(),D.screen:getHeight())*.9)
        local headingWidth=math.max(1,width-2*Size.border.window-2*Size.padding.button
            -2*(Size.padding.default+Size.margin.default))
        local heading=Text:new{text=title,width=headingWidth,face=headFace,bold=false,italic=false,alignment='left',not_focusable=true}
        w=regional(Dialog:new{width=width,_added_widgets={heading},info_face=headFace,buttons=rows,
            modal=true,dismissable=true,use_info_style=true,_vocab_no_flash_surface=true})
        local shell=w.movable and w.movable[1]
        if shell and shell[1] and shell.radius then require('flipside_ai_smooth_frame').attach(shell) end
        -- Native ButtonDialog registers its full-screen TapClose only when
        -- dismissable is true. Hardware Back returns to the parent;
        -- outside tap dismisses the entire AI session.
        w.onClose=function(self)
            if child==self and not closed and sessionAlive() then goBack() end
            return true
        end
        w.onTapClose=function(self,_,ges)
            local p=ges and ges.pos
            local r=self.movable and self.movable.dimen
            if child==self and not closed and p and r and r.w and r.h
                and (p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h) then
                Dismiss.dismiss(UI,self,outside)
            end
            -- Consume taps that reach the modal dialog, including dismissal.
            -- Native child buttons handle their own taps before this handler.
            return true
        end
        showChild(w)
    end
    local function update(field,value)
        if not configuring() or not flushQuantity() then return false end
        local fresh,e=C.load(); if not fresh then info(A.message(e)); return false end
        local unchanged=field=='manual_quantity' and fresh[field]==value
        local ok,reason=C.update(fresh,field,value)
        if ok and not unchanged then ok,reason=C.save(fresh) end
        if not ok then info(A.message(reason)); return false end
        cfg=fresh
        status=nil
        if field=='definition_type' then
            -- Do not present an old mode's wording under the newly selected
            -- mode. Keep every draft reachable through the existing arrows.
            local selected
            for i=#drafts,1,-1 do
                local v=drafts[i]
                if v.mode==cfg.definition_type and v.lang==cfg.definition_language and v.cefr==cfg.definition_cefr then selected=i;break end
            end
            position=selected or 0;previewIndex=1
            local v=drafts[position]
            definition=v and v.text or nil; draftLang=v and v.lang or nil; draftKey=v and v.key or nil; saved=v and v.saved or {}
        end
        return true
    end
    local function languageSpec()
        local spec={field='definition_language',label='Definition language',options={}}
        for _,id in ipairs(Languages.getAllIds()) do spec.options[#spec.options+1]={value=id,label=Languages.getDisplay(id)} end
        return spec
    end
    local viewOK,View=pcall(require,'flipside_ai_define_view')
    if not viewOK then renderWarning('layout load'); info('Could not load the AI Define layout.'); return false end
    local function choose(spec,back,page)
        if not configuring() or not flushQuantity() then return end
        local language=spec.field=='definition_language' or spec.field=='definition_translation_language'
        if language or spec.field=='definition_type' or spec.field=='definition_cefr' then
            local cefr=spec.field=='definition_cefr'
            local icons=cefr and {Auto='level-auto',A1='level-1',A2='level-2',B1='level-3',B2='level-4',C1='level-5',C2='level-6'}
                or {Dictionary='quick',General='book',Contextual='example',Mixed='synonyms'}
            local options={}
            local ok,view
            local function current() return not language or (child==view and configuring()) end
            local function goBack() if not current() then return end; if back then back() else render() end end
            for _,o in ipairs(spec.options) do
                local value=o.value
                options[#options+1]={label=o.label,icon=icons[value],choice=true,checked=cfg[spec.field]==value,
                    labelCallback=function() if current() and update(spec.field,value) then goBack() end end}
            end
            ok,view=pcall(View.tools,{title=spec.label,titleIcon=not cefr and 'book' or nil,cefrStyle=cefr,languageStyle=language,options=options,page=page,frameSafe=settingsSafe(),
                go=function(n) if current() then choose(spec,back,n) end end,close=goBack,dismiss=outside})
            if not ok or not view then renderWarning(language and 'language layout' or cefr and 'CEFR level layout' or 'definition type layout'); info('Could not open '..spec.label..'.'); return end
            showChild(view)
            return
        end
        if not reading then
            if not settingsSafe() then return end
            local options={}
            local function goBack() if back then back() else render() end end
            for _,item in ipairs(spec.options) do
                local value=item.value
                options[#options+1]={label=item.label,choice=true,checked=cfg[spec.field]==value,
                    labelCallback=function() if update(spec.field,value) then goBack() end end}
            end
            local ok,view=pcall(View.tools,{title=spec.label,simpleStyle=true,options=options,page=page,
                frameSafe=settingsSafe(),go=function(n) choose(spec,back,n) end,close=goBack,dismiss=outside})
            if not ok or not view then renderWarning('framed settings layout');return end
            showChild(view);return
        end
        -- Small pages fit even the narrow Kindle and landscape screens.
        local landscape=D.screen:getHeight()<D.screen:getWidth()
        local n=landscape and 4 or 6
        local pages=math.max(1,math.ceil(#spec.options/n)); page=math.max(1,math.min(page or 1,pages))
        local function goBack() if back then back() else render() end end
        local rows={}
        for i=(page-1)*n+1,math.min(page*n,#spec.options) do
            local o=spec.options[i]
            local button={text=(cfg[spec.field]==o.value and '✓ ' or '')..o.label,callback=function()
                if not update(spec.field,o.value) then return end
                if back then back() else render() end
            end}
            rows[#rows+1]={button}
        end
        if pages>1 then rows[#rows+1]={{text='‹',enabled=page>1,callback=function() choose(spec,back,page-1) end},
            {text=page..' / '..pages,enabled=false},{text='›',enabled=page<pages,callback=function() choose(spec,back,page+1) end}} end
        openChild(spec.label,rows,goBack)
    end
    local tools,definitionMenu,generationMenu,recoveryMenu
    local function submenu(title,rows,back,page,go,icon)
        if not configuring() then return end
        local ok,view=pcall(View.tools,{title=title,titleIcon=icon,options=rows,page=page,frameSafe=settingsSafe(),
            close=back,dismiss=outside,go=go})
        if not ok or not view then renderWarning('advanced layout'); info('Could not open '..title..'.'); return end
        showChild(view)
    end
    local function deleteToday()
        if not configuring() then return end
        -- Use the same eligibility, snapshot and backup protections as Batch.
        local function safe()
            local q,e=require('flipside_ai_batch_service').load()
            if q then return false,'Finish or discard the current batch first. Saved meanings will be kept until you confirm deletion.' end
            if e~='no_queue' then return false,'Queue unavailable. Deletion blocked.' end
            if require('flipside_ai_transport').isBusy() then return false,'Wait until the current AI request finishes.' end
            return true
        end
        local ok,why=safe();if not ok then info(why);return end
        local preview,e=Store.previewDeleteToday();if not preview then info(e);return end
        if preview.count==0 then info('No eligible AI meanings generated today.');return end
        local parent=child;local answered=false
        local function finish(accepted)
            if answered then return end;answered=true
            if not accepted or child~=parent or not configuring() then return end
            UI:nextTick(function()
                if child~=parent or not configuring() then return end
                local valid,reason=safe();if not valid then info(reason);return end
                local called,result,err=pcall(Store.deleteToday,preview)
                if not called or not result then info(called and err or 'Could not delete AI meanings.');return end
                -- Close the draft session so deleted saved entries cannot be
                -- presented as still saved or reinserted from stale drafts.
                close(nil,true)
                if not reading and ownerAlive() then
                    if type(owner._render)=='function' then pcall(owner._render,owner) end
                    if type(owner._refresh)=='function' then pcall(owner._refresh,owner) end
                end
                info('Deleted '..result.count..' AI meanings across '..result.cards..' cards. Backup saved:\n'..result.backup)
            end)
        end
        local confirmation={
            text='Delete '..preview.count..' AI meanings generated on '..preview.day..' across '..preview.cards..' cards?\n\nOlder, manually edited, dictionary and unverified meanings will be kept. Automatic jobs for affected cards will not regenerate deleted meanings. A backup will be created first.',
            ok_text='Delete',flush_events_on_show=true,ok_callback=function() finish(true) end,cancel_callback=function() finish(false) end}
        local w
        if not reading then
            local safe=settingsSafe()
            if not safe then return end
            w=require('flipside_dialog_design').fitReviewConfirm(confirmation,safe)
            if not w then return end
            if owner._flipside_meaning_safe then w._fs_review_framed_settings_owner=owner end
            local shell=w.movable and w.movable[1]
            if shell and shell[1] and shell.radius then require('flipside_ai_smooth_frame').attach(shell,nil,nil,nil,true) end
            -- Suppress only the covered settings panel while the confirmation
            -- is shown. Restore its exact painter on native close.
            if parent and parent.paintTo then
                local original=rawget(parent,'paintTo')
                local closeNative=w.onCloseWidget
                parent.paintTo=function() end
                w.onCloseWidget=function(self,...)
                    parent.paintTo=original
                    if closeNative then closeNative(self,...) end
                    if ownerAlive() then UI:setDirty('all','ui',owner.card_rect) end
                end
            end
        else w=require('flipside_ai_batch_typography').native(require('ui/widget/confirmbox'),confirmation) end
        if not reading then w._fs_review_ai_settings_owner=owner end
        UI:show(w)
    end
    definitionMenu=function(page,toolsPage)
        local function redraw() definitionMenu(page,toolsPage) end
        submenu('Definition settings',{
            {label='Definition length',icon='align-left',labelCallback=function() choose(Prefs.get('definition_length'),redraw) end},
        },function() tools(toolsPage) end,page,function(n) definitionMenu(n,toolsPage) end,'sliders')
    end
    generationMenu=function(page,toolsPage)
        local function redraw() generationMenu(page,toolsPage) end
        submenu('Generation management',{
            {label='Failure recovery',icon='shield-check',labelCallback=function() recoveryMenu(1,redraw) end},
            {label="Delete today's AI meanings",icon='trash',labelCallback=deleteToday},
        },function() tools(toolsPage) end,page,function(n) generationMenu(n,toolsPage) end,'batch-gear')
    end
    recoveryMenu=function(page,back)
        local function redraw() recoveryMenu(page,back) end
        local function attempts(n)
            local rows={}
            for i=1,3 do local value=i;rows[#rows+1]={label=tostring(value),icon='book',choice=true,checked=(cfg.manual_max_attempts or 3)==value,
                labelCallback=function() if update('manual_max_attempts',value) then redraw() end end} end
            submenu('Failure recovery',rows,redraw,n,attempts,'shield-check')
        end
        submenu('Failure recovery',{
            {label='Automatic recovery',icon='book',on=cfg.manual_auto_recovery~=false,toggle=function() if update('manual_auto_recovery',cfg.manual_auto_recovery==false) then redraw() end end},
            {label='Maximum attempts: '..(cfg.manual_max_attempts or 3),icon='book',labelCallback=function() attempts(1) end},
            {label='Recovery limits',icon='info',labelCallback=function()
                local message='Manual generation only: up to 3 attempts per missing meaning in individual multi-meaning generation. Single-meaning generation retains its existing limit. No automatic model or provider change. Batch and Auto settings are unchanged.'
                if settingsSafe() then
                    local view=View.settingsNotice({title='Recovery limits',text=message,frameSafe=settingsSafe(),close=redraw,dismiss=outside})
                    if view then showChild(view) end
                else info(message) end
            end},
        },back,page,function(n) recoveryMenu(n,back) end,'shield-check')
    end
    tools=function(page)
        if not configuring() or not flushQuantity() then return end
        local labels={'Part of speech (e.g., noun, verb)','Synonyms','Translation (e.g., Português)',
            'Pronunciation (IPA)','Usage notes (formality, etc.)','Collocations (e.g., garden hose)',
            'Antonyms','Word forms (e.g., gleam, gleaming)'}
        local icons={'part','synonyms','translation','ipa','info','link','antonyms','forms'}
        local rows={}
        local function again() tools(page) end
        for i,spec in ipairs(Prefs.advanced) do
            local field=spec.field
            local row={label=labels[i],icon=icons[i],on=cfg[field],toggle=function()
                if update(field,not cfg[field]) then again() end
            end}
            if field=='definition_translation' then
                row.label='Translation ('..Languages.getDisplay(cfg.definition_translation_language)..')'
                row.labelCallback=function() choose(Prefs.get('definition_translation_language'),again) end
            end
            rows[#rows+1]=row
        end
        rows[#rows+1]={label='Definition settings',icon='sliders',labelCallback=function() definitionMenu(1,page) end}
        rows[#rows+1]={label='Generation management',icon='batch-gear',labelCallback=function() generationMenu(1,page) end}
        local ok,view=pcall(View.tools,{options=rows,page=page,go=tools,frameSafe=settingsSafe(),
            close=function() render() end,
            dismiss=outside})
        if not ok or not view then renderWarning('advanced layout'); info('Could not open Advanced options.'); return end
        showChild(view)
    end
    local function visibleQuickDuplicate(answer,prior,lang)
        return Only.individualQuickDuplicate(answer,c.target,prior,lang,c)
    end
    -- Narrow English fragment check, not a general grammar classifier. Never
    -- guess a missing noun or append words. Complete short glosses remain valid.
    local function incompleteQuick(answer,lang)
        return Only.incompleteQuick(answer,c.target,lang)
    end
    local function shortLanguage(id)
        local map={English='EN',French='FR',German='DE',Spanish='ES',Italian='IT',Portuguese='PT',
            ['Portuguese (Brazilian)']='PT-BR',['Chinese (Simplified)']='ZH-S',['Chinese (Traditional)']='ZH-T',
            Japanese='JA',Korean='KO',Arabic='AR',Russian='RU',Hindi='HI'}
        return map[id] or id:sub(1,3):upper()
    end
    generate=function()
        if pending or child or not alive() or not flushQuantity() then return end
        started=os.time()
        local function failed(stage,r,reason)
            pending=false; status='failed';pausedWork=nil;transportWidget=nil
            if individual() then setup=true end
            Failure.record(stage,r,reason,cfg,onlyMode,started)
            if alive() then render() end
        end
        local fresh,e=C.load(); if not fresh then failed('configuration',{error=e}); return end
        cfg=fresh
        local mixed=Prefs.isMixed(cfg.definition_type)
        if mixed and (onlyMode or reading or extra) then
            info('Use Generate in the individual card editor for Mixed definitions.');return
        end
        -- Freeze the running request's settings; the Tools menu can be opened
        -- while paused, but any change applies only to subsequent jobs.
        local requestConfig={};for k,v in pairs(fresh) do requestConfig[k]=v end
        local cfg=requestConfig
        local requestLang=extra and lang or cfg.definition_language or 'English'
        local requestKey=Context.key(c,requestLang)
        local requestPrefs=Prefs.normalize({},cfg)
        requestPrefs.definition_language=requestLang
        requestPrefs.manual_length_contract=true
        local mixedPrefs=mixed and requestPrefs or nil
        if mixed then requestPrefs=Prefs.slotPreferences(requestPrefs,1) end
        local quantity=not onlyMode and Prefs.quantity(cfg.definition_type,cfg.manual_quantity) or 1
        local individualRun=individual()
        -- Include Add meaning inside this card editor; do not change reader or external saved-viewer requests.
        requestPrefs.manual_single_quick=not reading and not extra and Prefs.mode(requestPrefs.definition_type).primary=='Dictionary'
        local requestMode=mixed and 'Mixed' or requestPrefs.definition_type
        local requestPOS=requestPrefs.definition_part_of_speech==true
        local list,readError=Store.list(requestKey)
        if readError or not list then failed('storage',{error='saved_definitions_unavailable'}); return end
        local requestSaved={}; for _,v in ipairs(list) do requestSaved[v]=true end
        -- Only rephrase a draft generated under the same language and mode.
        -- Legacy saved entries have no mode metadata; do not guess their origin.
        local currentDraft=drafts[position]
        local old
        if currentDraft and currentDraft.lang==requestLang and currentDraft.mode==requestMode and currentDraft.cefr==requestPrefs.definition_cefr then
            old=currentDraft.text
        end
        local seen={}
        local quickHistory,quickSeen={},{}
        local mode=Prefs.mode(requestMode)
        if not onlyMode and old then
            for _,v in ipairs(drafts) do
                if v.key==requestKey and v.lang==requestLang and v.cefr==requestPrefs.definition_cefr then
                    local prior=Prefs.mode(v.mode)
                    local quick=prior.primary==mode.primary and v.text
                    if quick and not quickSeen[quick] then
                        quickSeen[quick]=true; quickHistory[#quickHistory+1]=quick
                    end
                end
            end
        end
        local ok,prompt,msg
        if onlyMode then
            for _,v in ipairs(list) do seen[#seen+1]=v end
            for _,v in ipairs(drafts) do if v.key==requestKey then seen[#seen+1]=v.text end end
            local other=modes[false]
            for _,v in ipairs(other and other.drafts or {}) do if v.key==requestKey then seen[#seen+1]=v.text end end
            ok,prompt,msg=pcall(Only.prompt,c,requestLang,requestPrefs,seen)
        else ok,prompt,msg=pcall(Context.prompt,c,requestLang,old,requestPrefs,quickHistory) end
        if not ok or not prompt then failed('prompt',{error=ok and 'invalid_prompt' or 'prompt_exception'},ok and msg or nil); return end
        local lengthContract=Context.manualLengthInstruction(requestPrefs)
        local function withLength(request)
            local contract=mixed and Context.manualLengthInstruction(requestPrefs) or lengthContract
            if individualRun then
                contract=contract..'\nINDIVIDUAL QUANTITY: This request belongs to a generation of '..quantity..' meaning(s) for one card. Each validated meaning object counts once. Never return extra meaning objects beyond the requested number; do not invent unsupported meanings.'
            end
            if mixed then contract=contract..'\nMIXED: Return exactly one complete meaning object for the current mode only. Keep the same contextual sense; use this mode’s distinct style, not a list of synonyms.' end
            if requestPrefs.manual_single_quick then
                contract=contract..' QUICK PREVIEW CONTRACT: One complete definition string per meaning object. The entire definition is displayed, checked and saved. Never provide a list of equivalents, incomplete modifiers, or fragmentary explanations. VISIBLE GLOSS DIVERSITY: Compare complete definitions against earlier accepted meanings. Each must add a useful distinction, not a synonym swap, word reordering or generic category. If no supported additional aspect exists, return fewer objects. Never invent meanings. Before emitting JSON, silently compare each complete definition against all accepted definitions and other candidates: check action, participants, polarity, degree, condition, and actual new lexical information. Reordering words, swapping intensity adverbs, adding a source sentence object, or retelling an event does not create a new meaning. Define what the word itself means, not just what the character did. Reject vague placeholders and replace them with precise learner-friendly definitions. Each noun explanation must name the kind of thing and a distinguishing property or function; each verb explanation must capture the characteristic action, relation or attitude, not merely the object from the sentence. For adjectives and adverbs state the specific quality or manner. Do not combine all available details into the first definition: keep each short and independently meaningful.'
            end
            if #request+#contract<=32768 then return request..contract end
            local fallback=mixed and Context.manualLengthInstruction(requestPrefs) or lengthContract
            if #request+#fallback<=32768 then return request..fallback end
            return request -- preserve source/schema at the existing size limit
        end
        local requestMeta=Meta.capture(requestPrefs,cfg,onlyMode and 'add' or (old and 'regenerate' or 'generate'))
        progress={target=quantity,ready=0,retrying=false}
        pausedWork=nil;transportWidget=nil;setup=nil
        pending=true; status='pending'; ticket=ticket+1; local current=ticket
        if not render() then failed('layout',{error='layout_failed'}); return end
        -- Foreground requests retain their own draft/Save lifecycle. Use the
        -- same bounded content recovery as the worker, never its model fallback.
        local retries,attempt=0,0
        local launch
        local best
        local function publish(answers,r,proof,advisory,groupMetas)
            -- The configured quantity is a hard upper bound on published and
            -- saved records, not on comma-separated Quick aliases.
            if individualRun then
                while #answers>quantity do table.remove(answers) end
                if groupMetas then while #groupMetas>#answers do table.remove(groupMetas) end end
            end
            local generation=Meta.complete(requestMeta,r)
            if advisory then generation.cefr_advisory=true end
            pending=false; status='success';pausedWork=nil;transportWidget=nil;setup=nil
            local batch=not onlyMode and #answers>1 and answers or nil
            if onlyMode then
                for _,answer in ipairs(answers) do
                    if Only.savedEquivalent(answer,c.target,list) then requestSaved[answer]=true end
                end
            end
            local found
            local function sameBatch(a,b)
                if not a or not b then return a==b end
                if #a~=#b then return false end
                for i,v in ipairs(a) do if v~=b[i] then return false end end
                return true
            end
            -- Reuse matching drafts without changing saved meanings.
            for j,answer in ipairs(answers) do
                local entryMeta=groupMetas and groupMetas[j] or generation
                local index
                for i,v in ipairs(drafts) do
                    if not individualRun and v.text==answer and v.key==requestKey and v.mode==requestMode
                        and v.cefr==requestPrefs.definition_cefr and Meta.same(v.generation,entryMeta) and sameBatch(batch,v.batch) then index=i; break end
                end
                if index then drafts[index].saved=requestSaved; drafts[index].groupMetas=groupMetas; drafts[index].requested=quantity end
                if not index then
                    drafts[#drafts+1]={text=answer,lang=requestLang,key=requestKey,saved=requestSaved,mode=requestMode,batch=batch,cefr=requestPrefs.definition_cefr,generation=entryMeta,groupMetas=groupMetas,requested=quantity,runId=individualRun and current or nil,runIndex=j,runCount=#answers,manualSingleQuick=not mixed and requestPrefs.manual_single_quick,mixed=mixed}
                    index=#drafts
                end
                if j==1 then found=index end
            end
            position=found; previewIndex=1; local v=drafts[position]
            definition=v.text; draftLang=v.lang; draftKey=v.key; saved=v.saved
            render()
            -- A valid manual draft demonstrates access, even before Save.
            -- Recovery is best effort and must never alter this UI's result.
            if C.notifyAutoManualSuccess then pcall(C.notifyAutoManualSuccess,cfg,proof) end
        end
        local function blocked(d,cefrWords)
            local lengthOnly=d.category=='manual_length'
            if not (lengthOnly or Recovery.isLinguisticBlock(d) or Recovery.isFirstBlock(d)) then return false end
            local limits={batch_auto_recovery=cfg.manual_auto_recovery~=false,batch_max_attempts=cfg.manual_max_attempts or 3}
            local retryAllowed=lengthOnly and limits.batch_auto_recovery and retries<limits.batch_max_attempts-1 or (not lengthOnly and Recovery.planBlockRetry(d,retries,limits,onlyMode and 'add' or 'generate'))
            if retryAllowed and retries<2 then
                retries=retries+1
                local retry=Recovery.dictionaryPrompt(Recovery.retryPrompt(prompt,d,c,requestPrefs,onlyMode and seen or list,retries,cefrWords),d,c,requestPrefs)
                if lengthOnly then
                    local hint='\nLENGTH RECOVERY: The previous usable definition missed the requested length. Rewrite within the selected range, without adding filler, inventing details, or changing sense, level or fields.'
                    if #retry+#hint+#lengthContract<=32768 then retry=retry..hint end
                end
                -- Leave the completed transport coroutine before launching
                -- another request; allow cancellation in the intervening tick.
                local w=dialog
                local function abandon()
                    if current~=ticket or not pending then return end
                    ticket=ticket+1; pending=false; status=nil
                    if alive() then render() end
                end
                w.dismiss_callback=abandon
                local function resumeRetry()
                    if current~=ticket or not pending or not sessionAlive() then return end
                    if individual() and progress.paused then pausedWork=resumeRetry;return end
                    if alive() then
                        progress.retrying=true
                        if render() then launch(retry) else failed('layout',{error='layout_failed'}) end
                    end
                end
                UI:nextTick(resumeRetry)
            else
                if best then
                    publish(best.answers,best.result,best.proof,best.cefrScore>0)
                else
                    pending=false; status=nil
                    if individualRun then setup=true end
                    if alive() then render(); info('No new valid definition. Try Generate again.') end
                end
            end
            return true
        end
        -- The full editor may request several draft meanings in one response.
        local collected,held,extras,metas={},{},{},{}
        local groupOnly,groupLimit=false,quantity
        -- Unlike the transport callback id, this budget belongs to the next
        -- missing meaning, not to the entire card. Reset only on real progress.
        local groupStalls=0
        local lastGroupResult,lastGroupProof
        local function groupPrompt(base,n,add)
            if n<=1 then return base end
            local more='\nMULTIPLE MEANINGS OUTPUT OVERRIDE: Return one JSON array of up to '..n..' distinct meaning objects for this target. '..(requestPrefs.manual_single_quick and 'Aim to return all requested objects when supported; use one different precise lexical feature per object. Do not merge the features into one long definition. ' or '')
                ..(add and 'Every object uses the definition-only schema. ' or 'First object uses all requested fields; all later objects use ONLY headword, '..(requestPOS and 'part_of_speech and definition' or 'definition')..'. ')
                ..'Preserve language, CEFR, mode and length. Do not invent meanings or repeat information. Return compact JSON, each object under 4000 bytes, array under 16000 bytes.'..Context.diversityPlan(requestMode,n,add,requestPrefs.manual_single_quick)
            if #base+#more+#lengthContract<=32768 then return base..more end
            return base
        end
        local function groupDone(r,proof)
            lastGroupResult,lastGroupProof=r,proof
            local beforeCount=#collected
            local raw=Response.groupedAnswers(r.text,groupLimit,individualRun) or {r.text}
            local diagnostic,words
            local function priorList()
                local prior={};for _,v in ipairs(list) do prior[#prior+1]=v end
                for _,v in ipairs(collected) do prior[#prior+1]=v end
                return prior
            end
            local function acceptable(answer,add)
                local prior=priorList();local equivalent=Only.savedEquivalent(answer,c.target,prior)
                if individualRun and mode.primary=='Dictionary' then
                    if visibleQuickDuplicate(answer,collected,requestLang) then return false end
                    if add and visibleQuickDuplicate(answer,list,requestLang) then return false end
                end
                return not (add and equivalent) and (equivalent or not Only.redundantMeaning(answer,c.target,prior,requestLang,requestPrefs.manual_single_quick and 'General' or requestMode))
            end
            local function candidate(item,add)
                if #collected>=quantity then return end
                local answer,e
                if add then answer,e=Only.generated(item,c.target,nil,requestPOS,requestPrefs)
                else local a; a,e=Context.answers(item,c.target,requestMode,requestPOS,requestPrefs);answer=a and a[1] end
                if not answer then diagnostic=Recovery.classify({error='invalid_definition'},'response',e);return end
                if requestPrefs.manual_single_quick and (incompleteQuick(answer,requestLang) or (requestPrefs.manual_single_quick and Only.individualQuickGeneric(answer,c.target,requestLang))) then
                    diagnostic=Recovery.classify({error='invalid_definition'},'response','No usable definition supplied. Try Regenerate.')
                    return
                end
                local reason,cefrWords=Response.contextGuard(answer,c,requestPrefs)
                local d=reason and Recovery.classify({error='invalid_definition'},'response',reason)
                if d and (d.category~='cefr' or type(cefrWords)~='table' or #cefrWords==0) then diagnostic=d;words=cefrWords;return end
                if not acceptable(answer,add) then diagnostic=Recovery.classify({error='duplicate_meaning'},'response');return end
                local meta=Meta.complete(add and Meta.capture(requestPrefs,cfg,'add') or requestMeta,r)
                local distance=Context.manualLengthDistance(answer,c.target,requestPrefs)
                if requestPrefs.manual_single_quick and distance>0 then
                    diagnostic={category='manual_length'};return -- never hold an overlong Quick draft
                end
                if d or distance>0 then
                    if d then diagnostic=d;words=cefrWords
                    elseif not diagnostic then diagnostic={category='manual_length'} end
                    if d then meta.cefr_advisory=true end
                    held[#held+1]={answer=answer,meta=meta,add=add,advisory=d~=nil,score=(d and #cefrWords or 0)*1000+distance}
                else collected[#collected+1]=answer;metas[#metas+1]=meta end
            end
            if not groupOnly then
                candidate(raw[1],false)
                for i=2,#raw do if #extras<8 then extras[#extras+1]=raw[i] end end
            else for _,item in ipairs(raw) do candidate(item,true) end end
            local function useExtras()
                if #collected>0 then for _,item in ipairs(extras) do candidate(item,true) end;extras={} end
            end
            useExtras()
            local limit=math.max(1,math.min(3,tonumber(cfg.manual_max_attempts) or 3))
            if #collected>beforeCount then groupStalls=0 else groupStalls=groupStalls+1 end
            local disabled=cfg.manual_auto_recovery==false
            local quickBudget=requestPrefs.manual_single_quick and individualRun and quantity*limit or nil
            local hardExhausted=quickBudget and attempt>=quickBudget
            local exhausted=hardExhausted or individualRun and groupStalls>=limit or not individualRun and attempt>=limit
            if #collected>=quantity or disabled or exhausted then
                local advisory=false
                local function appendHeld(add)
                    table.sort(held,function(a,b)return a.score<b.score end)
                    for _,v in ipairs(held) do
                        if v.add==add and #collected<quantity and acceptable(v.answer,add) then
                            collected[#collected+1]=v.answer;metas[#metas+1]=v.meta;advisory=advisory or v.advisory;if not add then break end
                        end
                    end
                end
                local beforeFallback=#collected
                if #collected==0 then appendHeld(false) end
                if #collected>0 then useExtras();appendHeld(true) end
                -- Length and CEFR-only fallbacks have passed context and
                -- duplicate checks. If one fills a missing slot, continue
                -- recovering the remaining slots instead of ending the card. Quick may
                -- also try another direction after a stalled slot, within its fixed total budget.
                if individualRun and not disabled and not hardExhausted and #collected<quantity and (#collected>beforeFallback or quickBudget) then
                    groupStalls=0
                else
                    if #collected>0 then publish(collected,r,proof,advisory,metas)
                    else pending=false;status=nil;if individualRun then setup=true end;if alive() then render();info('No new valid definition. Try Generate again.') end end
                    return
                end
            end
            local prior=priorList()
            groupOnly=#collected>0
            -- Keep the efficient initial grouped call. Recover each missing
            -- meaning independently, with the same definition-only schema as Batch.
            groupLimit=individualRun and groupOnly and 1 or quantity-#collected
            local base=groupOnly and Only.prompt(c,requestLang,requestPrefs,prior) or prompt
            if not base then if #collected>0 then publish(collected,r,proof,false,metas) else failed('prompt',{error='invalid_prompt'}) end;return end
            if diagnostic then
                base=Recovery.dictionaryPrompt(Recovery.retryPrompt(base,diagnostic,c,requestPrefs,prior,requestPrefs.manual_single_quick and attempt or individualRun and groupStalls or attempt,words),diagnostic,c,requestPrefs)
                if diagnostic.category=='manual_length' then
                    local hint='\nLENGTH RECOVERY: Match the selected length without padding, changing the sense or inventing meanings.'
                    if #base+#hint+#lengthContract<=32768 then base=base..hint end
                end
            end
            base=groupPrompt(base,groupLimit,groupOnly)
            dialog.dismiss_callback=function()
                if current~=ticket or not pending then return end
                ticket=ticket+1;pending=false;status=nil;if alive() then render() end
            end
            local function resumeRetry()
                if current~=ticket or not pending or not sessionAlive() then return end
                if individual() and progress.paused then pausedWork=resumeRetry;return end
                if alive() then
                    progress.ready=#collected; progress.retrying=true
                    if render() then launch(base) else failed('layout',{error='layout_failed'}) end
                end
            end
            UI:nextTick(resumeRetry)
        end

        -- Independent requests, fixed mode per slot. A retry never advances a
        -- slot or discards accepted drafts. A terminal failure reports the real count.
        local mixedSlot,mixedAttempts,mixedBest=1,0,nil
        local function mixedFinish(r,proof)
            if #collected>0 then publish(collected,r,proof,false,metas)
            else pending=false;status=nil;setup=true;if alive() then render();info('No new valid definition. Try Generate again.') end end
        end
        local function mixedNext(r,proof,answer,meta,diagnostic,words)
            if answer then
                collected[#collected+1]=answer;metas[#metas+1]=meta
                mixedSlot=mixedSlot+1;mixedAttempts=0;mixedBest=nil
            end
            if mixedSlot>3 then mixedFinish(r,proof);return end
            requestPrefs=Prefs.slotPreferences(mixedPrefs,mixedSlot)
            local base=Context.prompt(c,requestLang,nil,requestPrefs)
            if not base then mixedFinish(r,proof);return end
            base=Response.mixedHistory(base,c.target,collected)
            if diagnostic then
                base=Recovery.dictionaryPrompt(Recovery.retryPrompt(base,diagnostic,c,requestPrefs,collected,mixedAttempts,words),diagnostic,c,requestPrefs)
                if diagnostic.category=='manual_length' then base=base..'\nLENGTH RECOVERY: Use a shorter complete definition, without cutting words.' end
            end
            progress.ready=#collected;progress.retrying=not not diagnostic
            UI:nextTick(function()
                if current~=ticket or not pending or not sessionAlive() then return end
                if alive() then
                    if render() then launch(base) else failed('layout',{error='layout_failed'}) end
                end
            end)
        end
        local function mixedDone(r,proof)
            mixedAttempts=mixedAttempts+1
            lastGroupResult,lastGroupProof=r,proof
            local answers,e=Response.mixedAnswers(r.text,c.target,requestPrefs)
            local answer=answers and #answers==1 and answers[1] or nil
            local diagnostic,words,meta
            if not answer then diagnostic=Recovery.classify({error='invalid_definition'},'response',e)
            elseif Only.savedEquivalent(answer,c.target,collected) or Only.savedEquivalent(answer,c.target,list) then
                diagnostic=Recovery.classify({error='duplicate_meaning'},'response')
            elseif requestPrefs.manual_single_quick and (incompleteQuick(answer,requestLang) or Only.individualQuickGeneric(answer,c.target,requestLang)) then
                diagnostic=Recovery.classify({error='invalid_definition'},'response','No usable definition supplied. Try Regenerate.')
            else
                local reason;reason,words=Response.contextGuard(answer,c,requestPrefs)
                meta=Meta.complete(Meta.capture(requestPrefs,cfg,'generate'),r)
                if reason then diagnostic=Recovery.classify({error='invalid_definition'},'response',reason) end
                if requestPrefs.manual_single_quick and Context.manualLengthDistance(answer,c.target,requestPrefs)>0 then
                    diagnostic={category='manual_length'};words=nil
                end
                if not diagnostic then mixedNext(r,proof,answer,meta);return end
                if diagnostic.category=='cefr' and type(words)=='table' and #words>0 then
                    meta.cefr_advisory=true
                    if not mixedBest or #words<mixedBest.score then mixedBest={answer=answer,meta=meta,score=#words} end
                end
            end
            local limit=cfg.manual_auto_recovery==false and 1 or math.max(1,math.min(3,tonumber(cfg.manual_max_attempts) or 3))
            if mixedAttempts<limit then mixedNext(r,proof,nil,nil,diagnostic,words)
            elseif mixedBest then mixedNext(r,proof,mixedBest.answer,mixedBest.meta)
            else mixedFinish(r,proof) end
        end
        local function done(r,proof)
            if current~=ticket or not pending then return end
            if type(r)~='table' or not r.ok then
                if type(r)=='table' and r.error=='cancelled' then pending=false; status=nil; if alive() then render() end; return end
                if quantity>1 and #collected>0 and alive() then
                    Failure.record('request',type(r)=='table' and r or {error='invalid_response'},nil,cfg,onlyMode,started)
                    publish(collected,lastGroupResult,lastGroupProof,false,metas);return
                end
                failed('request',type(r)=='table' and r or {error='invalid_response'}); return
            end
            if not alive() then pending=false; return end
            if mixed then
                local ok=pcall(mixedDone,r,proof)
                if not ok and pending then mixedFinish(r,proof) end
                return
            end
            if quantity>1 then
                local ok=pcall(groupDone,r,proof)
                if not ok and pending then
                    if #collected>0 then publish(collected,r,proof,false,metas) else failed('response',{error='response_exception'}) end
                end
                return
            end
            local parsed,answers,answerError=pcall(function()
                if onlyMode then
                    local answer,e=Only.generated(r.text,c.target,seen,requestPOS,requestPrefs)
                    return answer and {answer} or nil,e
                end
                -- Some providers wrap even one requested object in an array.
                -- Accept at most one; extra objects never enter this session.
                local raw=individualRun and Response.groupedAnswers(r.text,1,true)
                return Context.answers(raw and raw[1] or r.text,c.target,requestMode,requestPOS,requestPrefs)
            end)
            if not parsed or not answers then
                if parsed then
                    local d=Recovery.classify({error='invalid_definition'},'response',answerError)
                    if not onlyMode and #list==0 then
                        Recovery.protectFirst(d,{slot=1,action='generate',context=c},true,r.text)
                    end
                    if blocked(d) then return end
                end
                failed('response',{error=parsed and 'invalid_definition' or 'response_exception'},parsed and answerError or nil); return
            end
            -- Check every candidate before publishing it as a usable draft.
            -- Exact already-saved answers remain idempotent in the full editor.
            local previous={}
            for _,v in ipairs(list) do previous[#previous+1]=v end
            for _,v in ipairs(onlyMode and seen or quickHistory) do previous[#previous+1]=v end
            local violations,words,unique={}, {}, {}
            for _,answer in ipairs(answers) do
                if requestPrefs.manual_single_quick and (incompleteQuick(answer,requestLang) or (requestPrefs.manual_single_quick and Only.individualQuickGeneric(answer,c.target,requestLang))) then
                    local d=Recovery.classify({error='invalid_definition'},'response','No usable definition supplied. Try Regenerate.')
                    if blocked(d) then return end
                    failed('response',{error='invalid_definition'},'No usable definition supplied. Try Regenerate.');return
                end
                local reason,cefrWords=Response.contextGuard(answer,c,requestPrefs)
                if reason then
                    local d=Recovery.classify({error='invalid_definition'},'response',reason)
                    if d.category~='cefr' or type(cefrWords)~='table' or #cefrWords==0 then
                        if blocked(d,cefrWords) then return end
                        if requestPrefs.manual_single_quick then failed('response',{error='invalid_definition'},reason);return end
                    else
                        violations[#violations+1]=d
                        for _,w in ipairs(cefrWords) do if not unique[w] then unique[w]=true;words[#words+1]=w end end
                    end
                end
                local equivalent=Only.savedEquivalent(answer,c.target,previous)
                -- Do not let CEFR fallback bypass semantic or contextual checks.
                if (requestPrefs.manual_single_quick and visibleQuickDuplicate(answer,quickHistory,requestLang)) or (not equivalent and (requestPrefs.manual_single_quick and visibleQuickDuplicate(answer,previous,requestLang) or Only.redundantMeaning(answer,c.target,previous,requestLang,requestPrefs.manual_single_quick and 'General' or requestMode))) then
                    if blocked(Recovery.classify({error='duplicate_meaning'},'response')) then return end
                end
                previous[#previous+1]=answer
            end
            local distance=0
            for _,answer in ipairs(answers) do distance=distance+Context.manualLengthDistance(answer,c.target,requestPrefs) end
            if requestPrefs.manual_single_quick and distance>0 then
                blocked({category='manual_length'});return -- no long fallback
            end
            if #violations>0 or distance>0 then
                -- Keep context-checked candidates; prioritize CEFR, then length.
                -- A presentation mismatch must not turn into a generation failure.
                if not best or #words<best.cefrScore or (#words==best.cefrScore and distance<best.lengthScore) then
                    best={answers=answers,result={model=r.model},proof=proof,cefrScore=#words,lengthScore=distance}
                end
                if blocked(violations[1] or {category='manual_length'},words) then return end
            end
            publish(answers,r,proof,false)
        end
        launch=function(request)
            if current~=ticket or not pending or not sessionAlive() then return end
            if individual() and progress.paused then
                pausedWork=function() launch(request) end;return
            end
            if not alive() then return end
            attempt=attempt+1; local id=attempt; local consumed=false
            local function receive(r,proof)
                if consumed or id~=attempt or current~=ticket or not pending then return end
                consumed=true;transportWidget=nil
                local function deliver()
                    if id==attempt and current==ticket and pending and sessionAlive() then
                        if individual() and progress.paused then pausedWork=deliver;return end
                        done(r,proof)
                    end
                end
                deliver()
            end
            local function requestAlive()
                return current==ticket and pending and sessionAlive() and
                    (alive() or (individual() and progress.paused and child and UI:isWidgetShown(child)))
            end
            transportWidget=dialog
            local transportConfig=cfg
            if mixed then transportConfig={};for k,v in pairs(cfg) do transportConfig[k]=v end;transportConfig.definition_type=requestPrefs.definition_type end
            local called,accepted,err=pcall(M.generate,transportConfig,withLength(request),receive,requestAlive,{widget=dialog,manual_access_proof=true,grouped_meanings=not mixed and quantity>1 and groupLimit or nil})
            if (not called or not accepted) and not consumed and id==attempt and pending and current==ticket then failed('start',{error=called and err or 'start_exception'}) end
        end
        launch(not mixed and quantity>1 and groupPrompt(prompt,quantity,false) or prompt)
    end
    local function previewMeaning(v)
        local parsed=v and Sections.parse(v.text,c.target)
        local primary=parsed and parsed.sections[1].text or (v and v.text) or ''
        return primary
    end
    local function navigate(delta,page)
        if not alive() or pending or child then return end
        local n=position+delta; if n<1 or n>#drafts then return end
        status=nil; position=n; previewIndex=page or 1; local v=drafts[n]
        definition=v.text; draftLang=v.lang; draftKey=v.key; saved=v.saved
        render()
    end
    local function quickDraftMismatch()
        local v=drafts[position]; if not v then return false end
        local m=Prefs.mode(v.mode)
        return (m.primary=='Dictionary') and v.cefr~=nil and v.cefr~=cfg.definition_cefr
    end
    local function isSaved()
        local v=drafts[position]
        if v and v.batch then
            for _,text in ipairs(v.batch) do if not saved[text] then return false end end
            return true
        end
        return definition and saved[definition]
    end
    -- Keep callbacks outside render: LuaJIT limits each prototype to 60 upvalues.
    local function chooseQuantity(n)
        if not configuring() or Prefs.isMixed(cfg.definition_type) then return end
        if type(n)~='number' or n%1~=0 or n<1 or n>5 then return end
        local canPatch=not status and dialog and dialog._fs_ai_update_quantity
        if individual() and canPatch then
            if (pendingQuantity or Prefs.quantity(cfg.definition_type,cfg.manual_quantity))==n then return end
            local patched,done=pcall(canPatch,n)
            if patched and done then pendingQuantity=n;return end
        end
        -- Preserve legacy behavior when the view is not the individual
        -- setup selector or an exceptional layout/status needs rebuilding.
        if not update('manual_quantity',n) then return end
        render()
    end
    local function bindQuantityLifecycle()
        if individual() and dialog._fs_ai_update_quantity then
            local nativeClose,nativeSuspend,nativeResume,nativeFlush=dialog.onCloseWidget,dialog.onSuspend,dialog.onResume,dialog.onFlushSettings
            dialog.onCloseWidget=function(w,...)
                local stored,err=true,nil
                if dialog==w and not closed then stored,err=flushQuantity(true) end
                if nativeClose then nativeClose(w,...) end
                if not stored and not D.screen_saver_mode then info(A.message(err)) end
            end
            dialog.onSuspend=function(w,...)
                if dialog==w then
                    local stored,err=flushQuantity(true)
                    if not stored then w._fs_qty_save_error=err end
                end
                if nativeSuspend then return nativeSuspend(w,...) end
            end
            dialog.onResume=function(w,...)
                if nativeResume then nativeResume(w,...) end
                if w._fs_qty_save_error and alive() then
                    local err=w._fs_qty_save_error;w._fs_qty_save_error=nil;info(A.message(err))
                end
            end
            dialog.onFlushSettings=function(w,...)
                if dialog==w then flushQuantity(true) end
                if nativeFlush then return nativeFlush(w,...) end
            end
        end
    end
    local function save()
        if pending or child or not alive() or not definition or isSaved() or quickDraftMismatch() then return end
        if onlyMode then
            local list,e=Store.list(draftKey)
            if not list or e then info(e or 'Could not read saved definitions.'); return end
            local checked,reason=Only.answer(definition,c.target,list)
            if not checked then info(reason); return end
            local equivalent=Only.savedEquivalent(checked,c.target,list)
            local generated=drafts[position] and drafts[position].generation
            if not equivalent and generated and ((drafts[position].manualSingleQuick and visibleQuickDuplicate(checked,list,draftLang)) or Only.redundantMeaning(checked,c.target,list,draftLang,drafts[position].manualSingleQuick and 'General' or generated.definition_type)) then
                info('No new valid definition. Try Generate again.'); return
            end
            if equivalent then
                saved[definition]=true
                if extra then close('a:'..#draftLang..':'..draftLang..equivalent); return end
                render(); return
            end
        end
        local batch=drafts[position] and drafts[position].batch
        if not onlyMode then
            local list,e=Store.list(draftKey)
            if not list or e then info(e or 'Could not read saved definitions.'); return end
            local g=drafts[position] and drafts[position].generation
            local currentGroup={}
            for i,value in ipairs(batch or {definition}) do
                if not drafts[position].mixed and individual() and g and Prefs.mode(g.definition_type).primary=='Dictionary'
                    and (visibleQuickDuplicate(value,currentGroup,draftLang)
                        or (i>1 and not Only.savedEquivalent(value,c.target,list) and visibleQuickDuplicate(value,list,draftLang))) then
                    info('No new valid definition. Try Generate again.'); return
                end
                currentGroup[#currentGroup+1]=value
                if not drafts[position].mixed and g and not Only.savedEquivalent(value,c.target,list)
                    and Only.redundantMeaning(value,c.target,list,draftLang,(drafts[position].manualSingleQuick and 'General' or g.definition_type)) then
                    info('No new valid definition. Try Generate again.'); return
                end
            end
        end
        local writer,value
        if batch then writer=reading and reading.saveMany or (not reading and Store.saveMany); value=batch
        else writer=reading and reading.save or Store.save; value=definition end
        local ok,written,index=pcall(writer,draftKey,value,draftLang,drafts[position].generation,batch and drafts[position].groupMetas or nil)
        if not ok or not written then info(ok and index or 'Could not save AI definition.'); return end
        for _,text in ipairs(batch or {definition}) do
            for _,v in ipairs(drafts) do if v.key==draftKey then v.saved[text]=true end end
            saved[text]=true
            for _,m in pairs(modes) do
                for _,v in ipairs(m.drafts) do if v.key==draftKey then v.saved[text]=true end end
            end
        end
        -- First reader Save creates/locates the card; keep this session open
        -- and reveal the existing definition-only action for subsequent senses.
        if reading and not readingCommitted then
            readingCommitted=true
            render()
            return
        end
        if extra then close('a:'..#draftLang..':'..draftLang..definition); return end
        local ok,updated=pcall(View.markSaved,dialog)
        if not ok or not updated then render() end
    end
    render=function()
        if closed or not ownerAlive() or not flushQuantity() then return false end
        local quick={
            {text=shortLanguage(cfg.definition_language),callback=function() choose(languageSpec()) end},
            {text=cfg.definition_cefr,callback=function() choose(Prefs.get('definition_cefr')) end,
                hold_callback=function() choose(Prefs.get('definition_length')) end},
            {text=Prefs.mode(cfg.definition_type).short,callback=function() choose(Prefs.get('definition_type')) end},
            {text=cfg.definition_examples==0 and 'No Ex.' or tostring(cfg.definition_examples)..' Ex.',callback=function() choose(Prefs.get('definition_examples')) end},
        }
        local pos,body=Context.display(definition,c.target)
        local structured=Sections.parse(definition,c.target)
        if not definition then
            body=cfg.definition_type=='General' and 'Generate a general definition? The saved context is used to select the sense when you tap Generate.'
                or not Prefs.mode(cfg.definition_type).context and 'Generate a definition? Only the word is sent to the selected AI service when you tap Generate.'
                or 'Generate a definition? The selected AI service receives the saved sentence and context only when you tap Generate.'
        end
        if onlyMode and not definition then
            body='Generate another definition only. Existing details stay saved. The AI receives the word, previous definitions'..(not Prefs.mode(cfg.definition_type).context and '.' or ' and saved context.')
        end
        if reading and reading.notice and not definition then body=body..'\n\n'..reading.notice end
        if not onlyMode and draftLang and draftLang~=cfg.definition_language then
            body=body..'\n\nDraft: '..Languages.getDisplay(draftLang)
            if structured then structured.sections[#structured.sections+1]={label='Draft',text=Languages.getDisplay(draftLang)} end
        end
        local activeDraft=drafts[position]
        if activeDraft and activeDraft.mode~=cfg.definition_type then
            local note='Draft type: '..Prefs.display('definition_type',activeDraft.mode)..'. Generate for the selected type.'
            body=body..'\n\n'..note
            if structured then structured.sections[#structured.sections+1]={label='Draft',text=note} end
        end
        local provenance=drafts[position] and drafts[position].generation
        if provenance and provenance.cefr_advisory then
            local note='CEFR target '..provenance.definition_cefr..': vocabulary above requested level. Best available draft.'
            body=body..'\n\n'..note
            if structured then structured.sections[#structured.sections+1]={label='Draft',text=note} end
        end
        local lengthPrefs=provenance
        if provenance and activeDraft and activeDraft.manualSingleQuick then
            lengthPrefs={};for k,v in pairs(provenance) do lengthPrefs[k]=v end
            lengthPrefs.manual_single_quick=true
        end
        if lengthPrefs and Context.manualLengthDistance(definition,c.target,lengthPrefs)>0 then
            local note='Length target '..provenance.definition_length..': best available draft.'
            body=body..'\n\n'..note
            if structured and not individual() then structured.sections[#structured.sections+1]={label='Draft',text=note} end
        end
        if quickDraftMismatch() then
            local note='Draft CEFR: '..drafts[position].cefr..'. Generate at the selected level before saving.'
            body=body..'\n\n'..note
            if structured then structured.sections[#structured.sections+1]={label='Draft',text=note:gsub('^Draft ','')} end
        end
        -- Render only the current group; the existing arrows still navigate drafts.
        local resultList
        if not pending and activeDraft and activeDraft.requested and activeDraft.requested>1 then
            resultList={}
            for i,value in ipairs(activeDraft.batch or {activeDraft.text}) do
                local part,meaning=Context.display(value,c.target)
                local sections=Sections.parse(value,c.target)
                local full=sections and Sections.plain(sections,true) or ((part and part..'\n' or '')..meaning)
                resultList[i]={text=full,selected=value==definition}
            end
        end
        -- When the result is a grouped generation, arrows stay within that
        -- result instead of stepping into an unrelated previous generation.
        local prevIndex,nextIndex
        local groupPosition,groupCount
        if individual() and activeDraft and activeDraft.runId then
            -- Build the visible group from actual drafts, not the requested
            -- quantity or example count. Wrap only within this generation.
            local indices={}
            for n,v in ipairs(drafts) do
                if v.runId==activeDraft.runId then indices[#indices+1]=n end
            end
            table.sort(indices,function(a,b) return drafts[a].runIndex<drafts[b].runIndex end)
            groupCount=#indices
            for i,n in ipairs(indices) do if n==position then groupPosition=i;break end end
            if groupPosition and groupCount>1 then
                prevIndex=indices[(groupPosition-2)%groupCount+1]
                nextIndex=indices[groupPosition%groupCount+1]
            end
        else
            prevIndex=position>1 and position-1 or nil
            nextIndex=position<#drafts and position+1 or nil
        end
        local previewDefinition,exampleCount,meaningPosition,meaningCount,previousPreview,nextPreview,resultShortfall
        if individual() and activeDraft and not pending and not setup then
            previewDefinition=previewMeaning(activeDraft)
            exampleCount=0
            for _,section in ipairs(structured and structured.sections or {}) do
                if section.label=='Examples' or section.label=='Example' then
                    for example in section.text:gmatch('[^\r\n]+') do
                        example=example:gsub('^%s*%d+[%.%)]%s*',''):match('^%s*(.-)%s*$')
                        if example~='' then exampleCount=exampleCount+1 end
                    end
                end
            end
            meaningPosition=groupPosition or 1
            meaningCount=groupCount or 1
            if activeDraft.requested and meaningCount<activeDraft.requested then
                resultShortfall=tostring(meaningCount)..' / '..activeDraft.requested..' meanings ready'
            end
            if prevIndex then previousPreview=function() navigate(prevIndex-position) end end
            if nextIndex then nextPreview=function() navigate(nextIndex-position) end end
        end
        local function movePreview(callback)
            if callback and alive() and not pending and not child then callback() end
        end
        local function openTools()
            if pending and individual() and not progress.paused then pauseIndividual() end
            tools(1)
        end
        local function openSetup()
            if not pending and alive() then setup=true;render() end
        end
        if not reading and not settingsSafe() then return false end
        local ok,nextDialog=pcall(View.main,{individual=individual(),setup=setup,pause=pauseIndividual,stop=stopIndividual,openSetup=openSetup,frameSafe=settingsSafe(),word=c.target,pos=pos,body=body,structured=structured,previewDefinition=previewDefinition,exampleCount=exampleCount,meaningPosition=meaningPosition,meaningCount=meaningCount,resultShortfall=resultShortfall,quick=quick,definitionOnly=onlyMode,hasDraft=definition~=nil,
            pending=pending,progress=pending and progress or nil,resultList=resultList,resultTarget=resultList and activeDraft.requested or nil,status=status,cancel=cancel,saved=isSaved(),saveDisabled=quickDraftMismatch(),canPrev=(previewDefinition~=nil and previousPreview~=nil) or (previewDefinition==nil and prevIndex~=nil),canNext=(previewDefinition~=nil and nextPreview~=nil) or (previewDefinition==nil and nextIndex~=nil),
            prev=function() if previewDefinition~=nil then movePreview(previousPreview) elseif prevIndex then navigate(prevIndex-position) end end,next=function() if previewDefinition~=nil then movePreview(nextPreview) elseif nextIndex then navigate(nextIndex-position) end end,tools=openTools,
            quantity=not onlyMode and Prefs.quantity(cfg.definition_type,cfg.manual_quantity) or nil,quantityLocked=Prefs.isMixed(cfg.definition_type),
            quantitySummary=activeDraft and activeDraft.requested and activeDraft.requested>1 and activeDraft.requested==Prefs.quantity(cfg.definition_type,cfg.manual_quantity) and ('Meanings per card · '..tostring(activeDraft.batch and #activeDraft.batch or 1)..'/'..activeDraft.requested..' ready') or nil,
            chooseQuantity=chooseQuantity,
            generate=generate,save=save,addMeaning=not extra and (not reading or readingCommitted) and switchMode or nil,close=function() close() end,dismiss=outside})
        if not ok or not nextDialog then renderWarning('main layout'); info('Could not render AI Define.'); return false end
        hideChild(); hideMain()
        dialog=nextDialog
        bindQuantityLifecycle()
        dialog._fs_review_primary_meaning=not reading
        Dismiss.mark(dialog,outside); UI:show(dialog); promptOverlay(dialog)
        return true
    end
    return render()
end
return M
