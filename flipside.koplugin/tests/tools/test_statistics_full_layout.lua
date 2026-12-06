-- Test the actual Statistics card builder and preflight with measured-widget doubles.
-- No native KOReader rendering or device claim. Each synthetic pixel metric is explicit.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb'))
local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local build=extract('local function accuracyNativeDashboard(', 'local function showExactSchedule(')
local period_helper=extract('    local function dashboardPeriods()', '    local function pageLabel()')
local layout=extract('        -- We build once at the configured UI size', '        if dialog then UIManager:close(dialog) end\n        dialog = popup.widget')
local sizes={border={window=2},padding={button=5,small=4,buttontable=5},margin={default=4},line={thin=1,medium=2},radius={window=5}}
local function widget(o,w,h)
    o.getSize=function() return {w=w,h=h} end
    o.free=function(self) self.freed=true; for _,c in ipairs(self) do if c.free then c:free() end end end
    return o
end
local function class(fn) return {new=function(_,o) return fn(o) end} end
local function run(sw,sh,font,groups,expect_pages,expect_wide,expect_density,dashboard,mode,trend)
    local screen={getWidth=function() return sw end,getHeight=function() return sh end,scaleBySize=function(_,n)return n end}
    local env=setmetatable({Size=sizes, Device={screen=screen},Geom=class(function(o)return o end),
        Blitbuffer={COLOR_GRAY=8,COLOR_LIGHT_GRAY=204,COLOR_DARK_GRAY=85,COLOR_WHITE=255,COLOR_BLACK=0,Color8=function(n)return n end},Font={getFace=function(_,_,n)return n end},
        VerticalGroup=class(function(o)
            local w,h=0,0; for _,c in ipairs(o) do local z=c:getSize(); w=math.max(w,z.w);h=h+z.h end
            -- real groups measure lazily, here measure when queried so insertions count.
            local r=widget(o,w,h); r.getSize=function(self) local w,h=0,0;for _,c in ipairs(self) do local z=c:getSize();w=math.max(w,z.w);h=h+z.h end;return {w=w,h=h} end; return r
        end),HorizontalGroup=class(function(o)local r=widget(o,0,0);r.getSize=function(self)local w,h=0,0;for _,c in ipairs(self) do local z=c:getSize();w=w+z.w;h=math.max(h,z.h) end;return {w=w,h=h} end;return r end),
        TextBoxWidget=class(function(o)
            assert(o.face==font or (dashboard and o.face>=font),'font shrunk')
            local lines=math.max(1,math.ceil(utf8.len(o.text)*o.face*.54*(o.bold and 1.06 or 1)/o.width))
            local h=math.max(math.ceil(o.face*1.07),math.floor(o.face*(1+(o.line_height or .3))+.5))*lines
            o.getAllLineCount=function()return lines end
            return widget(o,o.width,h)
        end),
        VerticalSpan=class(function(o)return widget(o,0,o.width)end),HorizontalSpan=class(function(o)return widget(o,o.width,0)end),
        LineWidget=class(function(o)return widget(o,o.dimen.w,o.dimen.h)end),
        ButtonTable=class(function(o)assert(o.buttons[1][1].font_size==font);return widget(o,o.width,o.buttons[1][1].height)end),
        studyTimeLabel=function(n) if not dashboard then return "1h 30m 38s" end; if n=="unavailable" then return "Unavailable" elseif n==0 then return "0m 00s" elseif n==629 then return "10m 29s" elseif n==6500 then return "1h 48m 20s" elseif n==7300 then return "2h 01m 40s" else return "1h 30m 38s" end end,
        openDashboardSchedule=function() end,openDashboardAnalysis=function() end,
        package={loaded={flipside_audit_style={name=function()return 'test'end,face=function(n)return n or font end}}},
        warn=function(...)error(table.concat({...},' '))end,minimalInfo=function(...)error('unexpected unavailable')end,
        pageDots=function()return trend and '○  ●' or '●  ○' end,modelLabel=function()return 'All models'end,
        selected_page=trend and 2 or 1, show_trends=trend==true,period_trends=trend==true,display_mode=mode or 'all',current_label=trend=='extended' and 'Last 90 + 365 days' or trend and 'Last 7 + 30 days' or 'Model: All models',activatePage=function()end,
        stats={today={total=23,correct=21,wrong=2},overall={total=222,correct=198,wrong=24}},
        unknown_stats={overall={total=1}},times={today=629,overall=5438},height=sh,
        normal_width=math.floor(math.min(sw,sh)*.80),schedule={saved_total=43,total=3,overdue=0,sections=groups},
        style={name=function()return 'test'end,face=function(n)return n or font end}}, {__index=_G})
    env.require=function(n)
        if n=='flipside_ai_batch_typography' then return {SIZE=font} end
        if n=='lib.core.flipside_loader' then return {resource=function(path) assert(path=='assets/icons/floating-calendar.svg'); local f=assert(io.open(path,'rb'));f:close();return path end} end
        if n=='lib.ui.flipside_icon_store' then return {path=function()return '/tmp/flipside-stat-layout-icon.svg'end}end
        if n=='ui/widget/iconwidget' then return class(function(o)return widget(o,o.width,o.height)end)end
        if n=='ui/widget/container/centercontainer' then return class(function(o)return widget(o,o.dimen.w,o.dimen.h)end)end
        if n=='ui/widget/container/framecontainer' then return class(function(o)local z=o[1]:getSize();return widget(o,z.w+2*(o.padding+o.bordersize),z.h+2*(o.padding+o.bordersize))end)end
        if n=='ui/widget/textwidget' then return class(function(o)o.transparent_glyph=true;return widget(o,math.ceil(utf8.len(o.text)*o.face*.54*(o.bold and 1.06 or 1)),math.ceil(o.face*1.2))end)end
        if n=='ui/widget/button' then return class(function(o)assert(o.text_font_size==font and (o.callback==env.openDashboardSchedule or o.callback==env.openDashboardAnalysis or o.callback==env.activatePage)); return widget(o,o.width,o.height) end)end
        if n=='flipside_popup_header' then return {new=function(_,w,help,n0)assert(help==nil and n0==font);return widget({},w,math.ceil(font*1.5))end}end
        if n=='ui/widget/container/scrollablecontainer' then error('Statistics must not construct a scrollbar') end
        error(n)
    end
    -- Candidate simulates native empty ButtonTable preflight and frame chrome.
    env.ButtonDialog=class(function(o)
        local h=o._added_widgets[1]:getSize().h+2*sizes.border.window+sizes.line.medium
        assert(h+2*sizes.padding.buttontable+2*sizes.margin.default<=sh,'unsafe native construction')
        o.movable={widget({},o.width,h)};return o
    end)
    local constructor=assert(load(build..period_helper..layout..'\nreturn popup,report,page_count,density,body_page','stats layout','t',env))
    if dashboard and mode=='meaning' then
        env.stats={today={total=19,correct=19,wrong=0},overall={total=208,correct=195,wrong=13}}
    elseif dashboard and mode=='contextual' then
        env.stats={today={total=4,correct=2,wrong=2},overall={total=13,correct=3,wrong=10}}
    elseif dashboard and mode=='sentence' then
        env.stats={today={total=0,correct=0,wrong=0},overall={total=0,correct=0,wrong=0}}
        env.times={today=0,overall=0}
    elseif dashboard and mode=='empty_today' then
        env.stats.today={total=0,correct=0,wrong=0}
        env.times.today=629 -- study time must not disappear when no answer was committed
    elseif dashboard and mode=='first_review' then
        env.stats={today={total=1,correct=0,wrong=1},overall={total=1,correct=0,wrong=1}}
    elseif dashboard and mode=='empty_unavailable' then
        env.stats={today={total=0,correct=0,wrong=0},overall={total=0,correct=0,wrong=0}}
        env.times={today=0}
    end
    env.stats.week={total=115,correct=107,wrong=8}
    env.stats.month={total=222,correct=198,wrong=24}
    env.times.week=5438;env.times.month=5438
    if trend==true and mode=="sentence" then
        env.stats.week={total=0,correct=0,wrong=0}; env.stats.month={total=0,correct=0,wrong=0}
        env.times.week=0;env.times.month=0
    end
    env.stats.quarter={total=250,correct=225,wrong=25}
    env.stats.year={total=300,correct=267,wrong=33}
    env.times.quarter=6500; env.times.year=7300
    env.unknown_stats.month={total=1}
    env.unknown_stats.quarter={total=2}; env.unknown_stats.year={total=3}
    if trend=='extended' and mode=='sentence' then
        env.stats.quarter={total=0,correct=0,wrong=0}; env.stats.year={total=0,correct=0,wrong=0}
        env.times.quarter=0;env.times.year=0
    end
    env.body_page=1
    local popup,report,count,density,index=constructor()
    assert((expect_pages==nil or (count>1)==expect_pages) and (expect_wide==nil or (report.width>env.normal_width)==expect_wide),
        string.format('unexpected fit %dx%d size %d width %d pages %d density %d',sw,sh,font,report.width,count,density))
    if expect_density then assert(density>=expect_density) end
    local texts={}; local bold_texts={}; local empty_icons=0; local heading_gaps=0; local accuracy_counts=0; local current_density=density; local function visit(w)
        if dashboard and w.background==204 and w[1] then
            assert((w[1][1] and w[1][1].transparent_glyph) or w[1].bgcolor==204, "gray heading must not paint white background")
        end
        if dashboard and w.text=="Today's schedule · 3 due ›" then assert(w.background==204 and w.callback==env.openDashboardSchedule) end
        if dashboard and w.text=='LEARNING ANALYSIS' then assert(w.background==204 and w.callback==env.openDashboardAnalysis and w.text_font_bold==false) end
        if dashboard and w.background==255 and w[1] then assert(w.color==85) end
        if dashboard and w.file=='assets/icons/floating-calendar.svg' then
            local scale=current_density==0 and 3.2 or current_density==1 and 2.8 or current_density==2 and 2.4 or 1.6
            assert(w.width==w.height and w.width==math.floor(font*scale), 'empty-state calendar size')
            empty_icons=empty_icons+1
        end
        if dashboard and (w.text=="✓" or w.text=="×") then
            assert(w.bold==false and w.face==(w.text=="✓" and math.max(1,math.floor(font*.65+.5)) or font),"symbol sizing")
        end
        if dashboard and w[2] and w[2].text=="Accuracy" then
            assert(w[1].bold and w[6],"counts must live inside Accuracy tile")
            local function has(node,needle)
                if node.text==needle then return true end
                for _,c in ipairs(node) do if has(c,needle) then return true end end
                return false
            end
            assert(has(w[6],"✓") and has(w[6],"×"),"counts and marks inside accuracy")
            accuracy_counts=accuracy_counts+1
        end
        if w.text then
            texts[w.text]=(texts[w.text] or 0)+1
            if w.bold then bold_texts[w.text]=(bold_texts[w.text] or 0)+1 end
            if w.getAllLineCount and w:getAllLineCount()>1 then
                assert(w.line_height==nil,'wrapped rows must retain safe native leading')
            end
        end
        for i,c in ipairs(w) do
            if dashboard and c.background==204 and c[1] and w[i+1] and w[i+2] then
                local spacer=w[i+1]:getSize()
                assert(spacer.w==0 and spacer.h>=math.ceil(font*(current_density==0 and .65 or current_density==1 and .32 or current_density==2 and .16 or .06)),
                    'gray heading too close to metric tiles')
                heading_gaps=heading_gaps+1
            end
            visit(c)
        end
    end
    for i=1,count do
        env.body_page=i
        local p,r,n,d,k=constructor()
        assert(n==count and k==i and not p.widget.cropping_widget)
        assert(p.height<=sh and p.controls==r.controls)
        assert(r.body:getSize().h<=r.body_limit)
        current_density=d
        visit(r.body)
    end
    if dashboard then
        assert(texts[trend==true and 'LAST 7 DAYS' or trend=='extended' and 'LAST 90 DAYS' or 'TODAY']==1 and texts[trend==true and 'LAST 30 DAYS' or trend=='extended' and 'LAST 365 DAYS' or 'ALL TIME']==1)
        if count==1 then assert(heading_gaps==2,'both gray heading gaps must be measured') end
        assert((texts["Today's schedule · 3 due ›"] or 0)==(trend and 0 or 1))
        assert((texts['LEARNING ANALYSIS'] or 0)==(trend and 1 or 0))
        assert(report.dots.text==(trend and '○  ●' or '●  ○'))
        assert(report.controls.callback==env.activatePage and report.controls.text==env.current_label)
        local expected={}
        local expected_bold={}
        local empty_count=0
        local function expect(label, bold)
            expected[label]=(expected[label] or 0)+1
            if bold then expected_bold[label]=(expected_bold[label] or 0)+1 end
        end
        for _,period in ipairs(trend==true and {{env.stats.week,env.times.week},{env.stats.month,env.times.month}} or trend=='extended' and {{env.stats.quarter,env.times.quarter},{env.stats.year,env.times.year}} or {{env.stats.today,env.times.today},{env.stats.overall,env.times.overall}}) do
            local stats,seconds=period[1],period[2]
            local duration=env.studyTimeLabel(seconds == nil and "unavailable" or seconds)
            if stats.total==0 then
                empty_count=empty_count+1
                expect('No reviews yet'); expect('Study time · '..duration)
            else
                expect('Reviews');expect('Accuracy');expect('Study time')
                expect(tostring(stats.total),true)
                expect(string.format('%.1f%%',100*stats.correct/stats.total),true)
                expect(tostring(stats.correct)); expect(tostring(stats.wrong)); expect('✓'); expect('×')
                assert(not texts[string.format('%d correct · %d wrong',stats.correct,stats.wrong)])
                expect(duration,true)
            end
        end
        for label,n in pairs(expected) do
            assert(texts[label]==n,'incorrect count for '..label)
            assert((bold_texts[label] or 0)==(expected_bold[label] or 0),'incorrect metric weight for '..label)
        end
        assert((texts['No reviews yet'] or 0)==empty_count and empty_icons==empty_count)
        assert((texts['Accuracy'] or 0)==2-empty_count and (texts['Reviews'] or 0)==2-empty_count)
        assert(not texts['—'] and (empty_count~=2 or not texts['0']),'empty state must not show placeholder metrics')
        assert(accuracy_counts==2-empty_count)
        assert(not texts['+1 unlabeled older reviews'], 'historical note must stay out of the dashboard')
        for _, child in ipairs(report.footer) do assert(child.background~=8,'dashboard footer separator') end
        assert(report.control_button==report.controls and report.controls.padding_v==0 and report.controls.padding_h==0)
        assert(report.controls:getSize().h<=math.ceil(font*1.2)+2*math.max(1,math.floor(font*.08)))
        if count==1 then
            local stack=report.body[1]
            if #stack==7 or #stack==9 then
                local g=stack[2]:getSize().h
                assert(stack[4]:getSize().h==g and stack[6]:getSize().h==g,'all gray gaps must match')
                assert(stack[3]:getSize().h==stack[7]:getSize().h,string.format('period tile heights differ %d %d %s',stack[3]:getSize().h,stack[7]:getSize().h,mode))
                assert(stack[1]:getSize().w==stack[5]:getSize().w,'heading widths differ')
                if #stack==9 then
                    assert(stack[8]:getSize().h==g and stack[9]:getSize().w==stack[1]:getSize().w,'schedule spacing/width')
                    assert(stack[9]:getSize().h==stack[1]:getSize().h,'action/heading height mismatch')
                    assert(stack[9].radius==stack[1].radius,'action/heading radius mismatch')
                end
            end
        end
        print(string.format('PASS dashboard %s %dx%d font %d: %d page(s), full duration, no scrollbar',env.display_mode,sw,sh,font,count))
        local stack=report.body[1]
        if count==1 and (#stack==7 or #stack==9) then
            return table.concat({report.width,stack[1]:getSize().w,stack[1]:getSize().h,stack[2]:getSize().h,stack[3]:getSize().h,stack[4]:getSize().h},':')
        end
        return
    end
    error('only dashboard pages should be reachable')
end
local groups={morning={title='MORNING',total=3,slots={{time='08:55',count=2},{time='09:15',count=1}}},afternoon={title='AFTERNOON',total=0,slots={}},night={title='NIGHT',total=0,slots={}}}
-- Exercise the actual event handler, not merely the layout data.
local handler=extract('        function dialog:onSwipePage(_, ges)', '        showAuditWidget(dialog)')
local function swipeTest(count)
    local e=setmetatable({dialog={},popup_closed=false,page_count=count,body_page=1,redraws=0,delta=0},{__index=_G})
    e.changePage=function(d)e.delta=e.delta+d end
    e.requestRedraw=function()e.redraws=e.redraws+1 end
    assert(load(handler,'swipe','t',e))()
    local function swipe(d)return e.dialog:onSwipePage(nil,{direction=d})end
    assert(swipe('west') and e.delta==1);assert(swipe('east') and e.delta==0)
    if count>1 then
        assert(swipe('north') and e.body_page==2 and e.redraws==1)
        assert(swipe('north') and e.body_page==2 and e.redraws==1)
        assert(swipe('south') and e.body_page==1 and e.redraws==2)
    else assert(not swipe('north') and e.redraws==0) end
    e.popup_closed=true;assert(not swipe('west') and not swipe('north'))
end
swipeTest(1);swipeTest(2)
print('PASS original horizontal navigation and bounded vertical pagination gestures')

for _,mode in ipairs({'all','meaning','contextual','sentence'}) do
    run(1072,1448,44,groups,false,nil,nil,true,mode)
    run(720,1280,22,groups,false,nil,nil,true,mode)
end
for _,mode in ipairs({'empty_today','first_review','empty_unavailable'}) do
    run(1072,1448,44,groups,false,nil,nil,true,mode)
    run(720,1280,22,groups,false,nil,nil,true,mode)
end
run(1072,1448,44,groups,false,nil,nil,true,'all',true)
run(720,1280,22,groups,false,nil,nil,true,'all',true)
run(1072,1448,44,groups,false,nil,nil,true,'all','extended')
run(720,1280,22,groups,false,nil,nil,true,'all','extended')
run(720,1280,22,groups,false,nil,nil,true,'sentence','extended')
run(1072,1448,44,groups,false,nil,nil,true,'sentence',true)
run(720,1280,22,groups,false,nil,nil,true,'sentence',true)
-- Real measured horizontal rows require vertical pages on these unusually short screens.
run(600,480,36,groups,true,nil,nil,true,'all')
run(600,400,36,groups,true,nil,nil,true,'all')
run(600,480,36,groups,true,nil,nil,true,'sentence')
run(600,400,36,groups,true,nil,nil,true,'sentence')
run(600,480,36,groups,true,nil,nil,true,'all',true)
run(600,400,36,groups,true,nil,nil,true,'all','extended')

-- Compare the actual measured positions, not just each period independently.
for _,size in ipairs({{709,1536,27},{1072,1448,44},{720,1280,22}}) do
    local w,h,n=table.unpack(size)
    local reference=assert(run(w,h,n,groups,false,nil,nil,true,'all'))
    for _,model in ipairs({'meaning','contextual','sentence','empty_today'}) do
        assert(run(w,h,n,groups,false,nil,nil,true,model)==reference,'gray bars shifted between models')
    end
    assert(run(w,h,n,groups,false,nil,nil,true,'all',true)==reference,'gray bars shifted between pages')
    assert(run(w,h,n,groups,false,nil,nil,true,'all','extended')==reference,'gray bars shifted for extended periods')
end
print('PASS matching dashboard geometry across models, empty states and both pages')

-- Explicitly requested removal of the four instructional overlays.
-- Exercise the real title-only header, not a mock that silently drops buttons.
local hf=assert(io.open('lib/ui/flipside_popup_header.lua','rb'))
local header_source=hf:read('*a');hf:close()
local function header_test(font,width,title)
    local button_calls=0
    local e=setmetatable({}, {__index=_G})
    e.require=function(n)
        if n=='ui/widget/button' then return class(function()button_calls=button_calls+1;error('unexpected info button')end) end
        if n=='ui/widget/textwidget' then return class(function(o)return widget(o,math.min(o.max_width or math.huge,math.ceil(#o.text*o.face*.54)),o.face+2)end)end
        if n=='ui/widget/horizontalspan' then return class(function(o)return widget(o,o.width,0)end)end
        if n=='ui/widget/horizontalgroup' then return class(function(o)local w,h=0,0;for _,c in ipairs(o)do local z=c:getSize();w=w+z.w;h=math.max(h,z.h)end;return widget(o,w,h)end)end
        if n=='ui/widget/container/framecontainer' then return class(function(o)local z=o[1]:getSize();return widget(o,z.w,z.h+o.padding_top+o.padding_bottom)end)end
        if n=='ui/font' then return {}end
        if n=='device' then return {screen={scaleBySize=function(_,v)return v end}}end
        if n=='flipside_ai_batch_typography' then return {SIZE=font,face=function(v)return v end}end
        error(n)
    end
    local header=assert(load(header_source,'real header','t',e))().new(title,width,nil,font)
    local row=header[1]
    assert(button_calls==0 and #row==3 and row[2].text==title)
    assert(header:getSize().w==width and math.abs(row[1].width-row[3].width)<=1)
end
for _,title in ipairs({'STATISTICS','REVIEW CALENDAR','CRAM MODE','ADVANCE TODAY'})do
    for _,font in ipairs({17,23,29})do header_test(font,280,title) end
end
local flash=assert(io.open('lib/cards/flipside_flashcards.lua','rb'));local fs=flash:read('*a');flash:close()
assert(not s:find('local function statsHelp()',1,true) and not s:find('local function calendarHelp()',1,true))
assert(not fs:find('local function showAdvanceHelp()',1,true) and not fs:find('Training correct/attempts: Intensive',1,true))
assert(s:find('"STATISTICS", row_width, nil, font_size',1,true) and s:find('"REVIEW CALENDAR", w, nil, 17',1,true))
assert(fs:find('"ADVANCE TODAY", header_w, nil, 18',1,true) and fs:find('new("CRAM MODE", header_width, nil,',1,true))
print('PASS four centered title-only headers; no help action or instructional overlay')

-- Execute the production style adapter with the actual shared typography
-- module. Change both settings while loaded; no fixed font or size survives.
local chosen='Andika-Regular.ttf'
local configured=17
local font_api={getFace=function(_,name,n)return {name=name,size=n}end}
local live=setmetatable({package={loaded={flipside_flashcard_typography={name=function()return chosen end}}},
    G_reader_settings={readSetting=function(_,key)assert(key=='flipside_ui_font_size');return configured end}}, {__index=_G})
live._G=live
local typography
live.require=function(n)
    if n=='ui/font' then return font_api end
    if n=='flipside_ai_batch_typography' then return typography end
    error(n)
end
typography=assert(loadfile('ai/batch/flipside_ai_batch_typography.lua','t',live))()
assert(load(extract('package.loaded["flipside_audit_style"] = {','local function minimalText('),'live typography','t',live))()
local live_style=live.package.loaded.flipside_audit_style
for _,pair in ipairs{{'Andika-Regular.ttf',17},{'Another-Selected-Family.ttf',25}} do
    chosen,configured=pair[1],pair[2]
    assert(live_style.name()==chosen)
    assert(live_style.face().name==chosen and live_style.face().size==configured)
    assert(live_style.face(configured+5).size==configured+5)
end
print('PASS Statistics uses live shared FlipSide family and UI size, preserves explicit metric sizing')
