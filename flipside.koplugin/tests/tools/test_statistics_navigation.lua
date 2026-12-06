-- Exercise exact production pager/actions with an isolated native-stack double.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb'))
local s=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(s:find(a,1,true)); local j=assert(s:find(b,i+1,true)); return s:sub(i,j-1)
end
local src=extract('    local function displayedMode()', '    local function updatePagerOnly()')
    ..extract('        local function changePage(delta)', '        -- We build once')
local env=setmetatable({}, {__index=_G})
local dialog={name='statistics'}
local dashboard={name='dashboard'}
local return_nav; local resumes=0
local queued,stack={}, {dialog}
local function resume() resumes=resumes+1; stack[#stack+1]=dialog end
local redraws,labels,opened=0,0,0
local function shown(w) for _,v in ipairs(stack) do if w==v then return true end end return false end
local ui={nextTick=function(_,cb) queued[#queued+1]=cb end,
    isWidgetShown=function(_,w) return shown(w) end,
    getTopmostVisibleWidget=function() return stack[#stack] end,
    close=function(_,w) for i,v in ipairs(stack) do if w==v then table.remove(stack,i); return end end end}
env.UIManager=ui
env.safeUI=function(_,cb) cb() end
env.minimalInfo=function() error('unexpected unavailable') end
env.package={loaded={flipside_learning_audit_bridge={showLearningAnalysis=function(navigation)
    return_nav=navigation
    assert(not shown(dialog),'Statistics still underneath Learning Analysis')
    opened=opened+1; stack[#stack+1]=dashboard
end}}}
env.updatePagerOnly=function() labels=labels+1 end
env.requestRedraw=function() redraws=redraws+1 end
env.openDialog=resume
env.readTodaySchedule=function() return {} end
env.showExactSchedule=function() opened=opened+1 end
local ctor=assert(load([[local selected_mode='sentence'; local selected_page=1
local show_trends=false; local popup_closed=false; local dialog=initial_dialog
local period_trends=true; local body_page=1
local pages={'Model','Periods'}
local function modelLabel(mode) return mode end
local from_flashcards=true; local REVIEW_MODE_ORDER={'all','meaning','contextual','sentence'}
]]..src..[[
return {change=changePage,activate=activatePage, analysis=openDashboardAnalysis, mode=displayedMode, label=pageLabel, dots=pageDots,
    body=function() return body_page end, periods=dashboardPeriods,
    state=function() return selected_page,selected_mode,show_trends,popup_closed,dialog end}
]],'statistics','t',env))
env.initial_dialog=dialog
local function tick() local work=queued; queued={}; for _,cb in ipairs(work) do cb() end end
local p=ctor()
assert(p.mode()=='sentence' and p.dots()=='●  ○')
p.change(1); assert(p.mode()=='all' and select(3,p.state())==true and redraws==1)
assert(p.label()=='Last 7 + 30 days' and p.dots()=='○  ●')
assert(p.periods()[1][2]=='week' and p.periods()[2][2]=='month')
p.activate(); assert(p.label()=='Last 90 + 365 days' and select(3,p.state())==false and p.body()==1 and redraws==2)
assert(p.periods()[1][2]=='quarter' and p.periods()[2][2]=='year')
p.activate(); assert(p.label()=='Last 7 + 30 days' and select(3,p.state())==true and redraws==3)
p.activate(); assert(p.label()=='Last 90 + 365 days')
p.change(1); assert(p.mode()=='sentence' and p.dots()=='●  ○' and select(3,p.state())==false)
p.change(-1); assert(p.label()=='Last 90 + 365 days' and p.dots()=='○  ●')
p.change(-1); assert(p.mode()=='sentence'); p.change(1)
p.analysis(); p.analysis(); tick(); assert(opened==1 and select(4,p.state())==true and not shown(dialog) and shown(dashboard))
p.change(1); assert(select(1,p.state())==2)
ui:close(dashboard); return_nav.on_close();return_nav.on_close();tick();assert(resumes==1 and not select(4,p.state()) and p.label()=='Last 90 + 365 days' and shown(dialog))
print('PASS two Statistics pages: model isolation, period retention, wrap, action once, parent closed before dashboard')
stack={dialog}; queued={}; opened=0; p=ctor(); p.change(-1); p.analysis(); ui:close(dialog); tick(); assert(opened==0)
stack={dialog}; queued={}; p=ctor(); p.change(-1); p.analysis(); p.change(1); tick(); assert(opened==0)
stack={dialog,dashboard}; queued={}; p=ctor(); p.change(-1); p.analysis(); tick(); assert(opened==0)
stack={dialog}; queued={}; p=ctor(); p.analysis(); tick(); assert(opened==0)
print('PASS stale Analysis actions: dismiss, swipe away, cover or wrong page')
assert(not s:find('local function accuracyStackedCards(',1,true),'legacy third page removed')
-- Confirm report data, time, and unknown-model notes all use the same scoped filter.
assert(s:find('local stats = summary_snapshot[display_mode]',1,true))
assert(s:find('time_snapshots[display_mode] = readStudyTime(display_mode)',1,true))
assert(s:find('display_mode == "all" and unknown_stats.overall.total or 0',1,true))
-- First-page dashboard shortcut: only one native transition, fresh full list,
-- no previous popup behind it, no action after dismiss or change of section.
local dashboard_src=extract('        local function submenuNavigation(previous)', '        -- We build once')
local function shortcutTest(scenario)
    local previous={name='statistics',movable={{getSize=function()return {w=560,h=700}end,dimen={y=450}}}}; stack={previous};queued={};opened=0
    local nav,returns= nil,0
    local e=setmetatable({dialog=previous,selected_page=1,popup_closed=false,UIManager=ui,
        safeUI=function(_,cb)cb()end,readTodaySchedule=function()return {total=3,saved_total=43}end,
        openDialog=function()returns=returns+1 end,
        showExactSchedule=function(data,detail,navigation)
            nav=navigation;assert(nav.fixed_rect.w==560 and nav.fixed_rect.h==700 and nav.fixed_rect.y==450)
            assert(detail and data.total==3 and data.saved_total==43 and not shown(previous))
            opened=opened+1
        end},{__index=_G})
    local invoke=assert(load(dashboard_src..'\nreturn openDashboardSchedule','shortcut','t',e))()
    invoke();invoke()
    if scenario=='dismiss' then ui:close(previous)
    elseif scenario=='swipe' then e.selected_page=2
    elseif scenario=='replace' then e.dialog={} end
    tick()
    assert(opened==(scenario=='ok' and 1 or 0))
    if nav then nav.on_close();nav.on_close();tick();assert(returns==1 and not e.popup_closed) end
end
for _,scenario in ipairs({'ok','dismiss','swipe','replace'}) do shortcutTest(scenario) end
local exact=extract('local function showExactSchedule(', '-- A compact, truly native KOReader')
local displayed
local schedule={saved_total=43,total=3,overdue=1,sections={
    morning={title='MORNING',total=2,slots={{time='08:55',count=1},{time='09:15',count=1}}},
    afternoon={title='AFTERNOON',total=0,slots={}},night={title='NIGHT',total=0,slots={}}}}
local details_env=setmetatable({require=function(n) assert(n=='flipside_rounded_menu');return {new=function(o)return o end}end,
    showAuditWidget=function(o)displayed=o end},{__index=_G})
local exact_fn=assert(load(exact..'\nreturn showExactSchedule','schedule','t',details_env))()
local nav={fixed_rect={w=560,h=700,y=450},on_close=function()end}
exact_fn(schedule,true,nav)
assert(displayed.fixed_rect==nav.fixed_rect and displayed.on_close==nav.on_close)
assert(displayed.schedule_grid==schedule and displayed.schedule_has_details)
local items={};for _,item in ipairs(displayed.item_table) do items[item.text]=true end
for _,label in ipairs({'43 saved cards','3 due today','DUE NOW / OVERDUE · 1','MORNING · 2 cards','08:55    1 card(s)','09:15    1 card(s)','AFTERNOON · 0 cards','NIGHT · 0 cards'}) do assert(items[label],label) end
exact_fn(schedule,false);assert(displayed.item_table[1].text=='43 saved cards' and displayed.schedule_grid==schedule and not displayed.fixed_rect)
print('PASS dashboard schedule shortcut: complete detail, single transition, stale action guards, full review times preserved through first-page shortcut')

-- Exercise the real anchor block across shorter pages/empty states and safe bands.
local anchor=extract('        local position = require("flipside_review_popup_position")','        navigator_row = popup.controls')
local e=setmetatable({height=1000,selected_page=1,Geom={new=function(_,v)return v end},
    package={loaded={flipside_flashcards_menu_api={getMenuSafeBounds=function()return {y=100,h=800} end}}},
    require=function(n) assert(n=='flipside_review_popup_position');return {centerNative=function()return false end}end}, {__index=_G})
local last
local function place(h,page)
    e.popup={height=h};e.selected_page=page;e.natural_top=math.floor((e.height-h)/2);e.pinned_top=e.natural_top
    e.dialog={movable={setMovedOffset=function(_,v)last=v.y end}}
    assert(load(anchor,'anchor','t',e))()
    return e.natural_top+last
end
assert(place(600,1)==200)
assert(place(500,2)==200)
assert(place(600,1)==200)
assert(place(750,1)==150) -- clamp to existing safe band, not clipped
assert(place(600,1)==200) -- recover the original anchor
print('PASS dashboard top anchor, safe-band clamping and return to original position')

-- Exercise actual standard list builder with deterministic native geometry.
local function class(measure)
    return {new=function(_,o)
        o.getSize=function(self)return measure(self)end
        o.free=function()end;o.paintTo=function()end
        return o
    end}
end
-- Match KOReader VerticalGroup's lazy cached size AND offsets. A child
-- inserted after measuring must not be painted with a stale offset array.
local function group(vertical)
    local G=class(function(o)
        if not o._size then
            local w,h=0,0; o._offsets={}
            for i,c in ipairs(o) do
                local z=c:getSize();o._offsets[i]={x=w,y=h}
                if vertical then w=math.max(w,z.w);h=h+z.h else w=w+z.w;h=math.max(h,z.h) end
            end
            o._size={w=w,h=h}
        end
        return o._size
    end)
    local new=G.new
    function G:new(o)
        o=new(self,o)
        function o:resetLayout() self._size=nil;self._offsets={} end
        function o:paintTo(bb,x,y)
            self:getSize()
            for i,c in ipairs(self) do
                local off=assert(self._offsets[i],'stale native layout offsets')
                c:paintTo(bb,x+off.x,y+off.y)
            end
        end
        return o
    end
    return G
end
local screen={w=709,h=1536,scale=1}
function screen:getSize()return {w=self.w,h=self.h}end
function screen:scaleBySize(n)return math.floor(n*self.scale+.5)end
local glyph_scale=1;local font=17;local visible;local closes=0
local menu_ui={isWidgetShown=function(_,w)return w==visible end,getTopmostVisibleWidget=function()return visible end,
    setDirty=function()end,nextTick=function(_,cb)cb()end,close=function(_,w)assert(w==visible);visible=nil;w:onCloseWidget()end}
local text=class(function(o)return {w=math.ceil(#o.text*o.face*.5),h=math.ceil(o.face*1.2)+2*(o.padding==nil and math.ceil(5*screen.scale) or o.padding)}end)
local box=class(function(o)return {w=o.width,h=math.ceil(#o.text*o.face*.5/o.width)*math.ceil(o.face*1.2)}end)
local frame=class(function(o)local z=o[1]:getSize();return {w=z.w+2*(o.padding+o.bordersize),h=z.h+2*(o.padding+o.bordersize)}end)
local button={new=function(_,o)
    o.getSize=function()return {w=o.width,h=o.height}end;o.frame={getSize=o.getSize,paintTo=function()end,free=function()end}
    o.free=function()end;o.paintTo=function()end;return o
end}
local requires={device={screen=screen,hasKeys=function()return false end},['ui/uimanager']=menu_ui,
    ['ffi/blitbuffer']={COLOR_WHITE=255,COLOR_BLACK=0,COLOR_DARK_GRAY=85,COLOR_LIGHT_GRAY=204},['ui/font']={getFace=function(_,_,n)return n*glyph_scale end},
    ['ui/widget/container/inputcontainer']=class(function(o)return o[1]:getSize()end),['ui/widget/button']=button,
    ['ui/widget/textwidget']=text,['ui/widget/textboxwidget']=box,['ui/widget/container/framecontainer']=frame,
    ['ui/widget/container/centercontainer']=class(function(o)return o.dimen end),['ui/widget/verticalgroup']=group(true),
    ['ui/widget/horizontalgroup']=group(false),['ui/widget/linewidget']=class(function(o)return o.dimen end),
    ['ui/geometry']={new=function(_,o)
        function o:contains(pos) return pos.x>=self.x and pos.y>=self.y and pos.x<self.x+self.w and pos.y<self.y+self.h end
        return o
    end},['ui/gesturerange']={new=function(_,o)
        -- Native KOReader GestureRange:match requires the Geom method.
        function o:match(gs)
            if gs.ges~=self.ges then return false end
            local range=type(self.range)=='function' and self.range() or self.range
            return not self.range or (range and range:contains(gs.pos))
        end
        return o
    end},
    ['ui/widget/horizontalspan']=class(function(o)return {w=o.width,h=0}end),['ui/widget/verticalspan']=class(function(o)return {w=0,h=o.width}end),
    flipside_ai_smooth_frame={attach=function(o)return o end},flipside_ai_batch_typography={name=function()return 'test'end,SIZE=font},
    flipside_popup_dismiss={isTop=function(_,w)return w==visible end,dismiss=function(_,_,finish)finish();return true end}}
local menu=assert(loadfile('lib/ui/flipside_standard_menu.lua','t',setmetatable({require=function(n)return assert(requires[n],n)end},{__index=_G})))()
for _,spec in ipairs{{709,1536,1.5,560,700,450,27},{600,800,1,480,480,120,21},{600,400,1,480,330,30,30}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[7]
    for _,count in ipairs{6,7,45} do
        local items={};for i=1,count do items[i]={text='Review slot '..i,mandatory=tostring(i)}end
        local fixed={w=spec[4],h=spec[5],y=spec[6]}
        local d=menu.new{title='Learning analysis',item_table=items,fixed_rect=fixed,on_close=function()closes=closes+1 end}
        visible=d
        for page=1,d.pages do
            -- Actually paint the inner group, not merely measure the fake frame.
            d._fs_panel[1]:paintTo({paintRect=function()end},0,0)
            local z=d._fs_panel:getSize();assert(z.w==fixed.w and z.h==fixed.h,'fixed size mismatch')
            assert(d[1][1][1]:getSize().h==fixed.y,'fixed top mismatch')
            if page<d.pages then d:changePage(1)end
        end
        local before=closes;d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(closes==before+1 and not visible)
        d:onCloseWidget();assert(closes==before+1)
    end
end
local ordinary=menu.new{title='Other menu',item_table={{text='A'}}};assert(ordinary._fs_panel:getSize().w==math.floor(screen.w*.92))
local forced=menu.new{title='Learning analysis',item_table={{text='A'}},fixed_rect={w=480,h=330,y=30},on_close=function()error('programmatic close reopened parent')end}
visible=forced;menu_ui:close(forced)
print('PASS exact parent envelope, position, long-list pagination, explicit close once and non-target menu isolation (widget doubles)')

-- Minimal Review Grid: actual production builder, six live metrics, fixed
-- envelope, cached native geometry, and optional exact-time detail pages.
local function collect(o, out)
    if o.text then out[o.text]=o end
    for _,child in ipairs(o) do collect(child,out) end
end
local function paint_tree(o)
    o:paintTo({paintRect=function()end},0,0)
    for _,child in ipairs(o) do paint_tree(child) end
end
for _,spec in ipairs{{709,1536,1.5,560,700,450,27,1},{600,800,1,480,480,120,21,1},{600,400,1,480,330,30,30,1},{709,1536,1.5,560,700,450,17,2},{709,1536,1.5,560,700,450,28,2.5},{1080,1920,2,854,1068,426,28,3},{600,800,1,480,480,120,22,1.6}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[7];glyph_scale=spec[8]
    for _,has_details in ipairs{false,true} do
        local data={saved_total=4321,total=321,overdue=123,sections={morning={total=45},afternoon={total=67},night={total=86}}}
        local items={{text='4321 saved cards'},{text='321 due today'},{text='DUE NOW / OVERDUE · 123'},
            {text='MORNING · 45 cards'},{text='AFTERNOON · 67 cards'},{text='NIGHT · 86 cards'}}
        if has_details then for i=1,24 do items[#items+1]={text=string.format('14:%02d    1 card(s)',i)} end end
        local fixed={w=spec[4],h=spec[5],y=spec[6]}
        local d=menu.new{title="Today's review times",item_table=items,fixed_rect=fixed,
            schedule_grid=data,schedule_has_details=has_details,on_close=function()closes=closes+1 end}
        visible=d
        local texts={};collect(d._fs_panel,texts)
        for _,label in ipairs{"TODAY'S REVIEW TIMES",'REVIEW OVERVIEW','BY TIME OF DAY','Saved cards','Due today','Due now /','overdue','Morning','Afternoon','Night','cards'} do assert(texts[label],label..' spec '..table.concat(spec,',')..' details '..tostring(has_details)) end
        for _,n in ipairs{'4321','321','123','45','67','86'} do assert(texts[n] and texts[n].bold,n) end
        local body=d._fs_panel[1];assert(body[3].background==204 and body[7].background==204)
        assert(body[5]:getSize().w==body[9]:getSize().w and #body[5]==5 and #body[9]==5)
        assert(body[5]:getSize().h==body[9]:getSize().h)
        -- Physical regression: previous tiles stretched vertically and the
        -- point-sized spacer was nearly invisible on high-DPI screens.
        local tile=body[5][1]:getSize()
        assert(tile.h<=math.ceil(tile.w*.95), 'stretched tile')
        assert(body[4]:getSize().h>=2 and body[4]:getSize().h<=math.max(2,math.ceil(body[5]:getSize().w*.017)), 'header gap too large or collapsed')
        assert(body[6]:getSize().h==body[4]:getSize().h and body[8]:getSize().h==body[4]:getSize().h)
        assert(texts['4321'].face>=texts['Saved cards'].face*1.2, 'numeric hierarchy too weak')
        assert(body[1]:getSize().h-texts["TODAY'S REVIEW TIMES"]:getSize().h<=2*math.max(2,math.floor(body[5]:getSize().w*.009)), 'oversized title whitespace')
        assert(body[#body]:getSize().h>0)
        if not has_details then assert(body[#body]==body[9], 'empty footer spacer') end
        assert(texts['cards'].face<texts['Morning'].face, 'secondary label not smaller')
        assert(texts['Due now /'].padding==0 and texts['overdue'].padding==0, 'native padding between labels')
        for _,row_index in ipairs{5,9} do
            for _,column_index in ipairs{1,3,5} do
                local card=body[row_index][column_index]
                local inner=card[1];local stack=inner[1]
                assert(stack:getSize().h<=inner:getSize().h,'text stack overflow')
                assert(stack[2]:getSize().h<=math.max(2,math.ceil(tile.h*.06)), 'internal gap too large')
            end
        end
        assert((d.pages>1)==has_details)
        local details={}
        local compact=d._fs_panel:getSize().h
        assert(compact<=fixed.h)
        for page=1,d.pages do
            paint_tree(d._fs_panel)
            local z=d._fs_panel:getSize();assert(z.w==fixed.w and z.h==compact,'grid envelope mismatch')
            assert(d[1][1][1]:getSize().h==math.floor(fixed.y+(fixed.h-compact)/2))
            if page>1 then for _,r in ipairs(d._fs_rows) do details[r.text]=true end end
            if page<d.pages then
                if page==1 then assert(texts['Exact review times ›']);texts['Exact review times ›'].onTapSelectButton() else d:changePage(1) end
                assert(d.page==page+1)
            end
        end
        if has_details then
            for _,item in ipairs(items) do assert(details[item.text],item.text) end
            d:changePage(1-d.page);assert(d.page==1)
        end
        local before=closes;d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(closes==before+1 and not visible)
        d:onCloseWidget();assert(closes==before+1)
    end
end
print('PASS Minimal Review Grid: six metrics, bold values, gray headers, fixed envelope, exact-time pages and close return')

-- Direct shortcut must use the same grid rather than the legacy list.
screen.w,screen.h,screen.scale=709,1536,1.5;glyph_scale=2;requires.flipside_ai_batch_typography.SIZE=28
local direct=menu.new{title="Today's review times",item_table={{text='43 saved cards'}},
    schedule_grid={saved_total=43,total=3,overdue=3,sections={morning={total=0},afternoon={total=0},night={total=0}}}}
local texts={};collect(direct._fs_panel,texts);assert(texts['REVIEW OVERVIEW'] and texts['BY TIME OF DAY'])
assert(direct.pages==1);paint_tree(direct._fs_panel)
print('PASS direct shortcut uses same measured 3x2 grid')
-- Connect actual showExactSchedule to actual menu factory (not only options).
details_env.require=function(n) assert(n=='flipside_rounded_menu');return menu end
exact_fn(schedule,true,nav)
visible=displayed
local actual={};collect(displayed._fs_panel,actual)
assert(actual['REVIEW OVERVIEW'] and actual['BY TIME OF DAY'] and actual['43'])
assert(displayed._fs_panel:getSize().w==560 and displayed._fs_panel:getSize().h<=700)
paint_tree(displayed._fs_panel)
assert(displayed.pages>1)
exact_fn(schedule,false)
actual={};collect(displayed._fs_panel,actual)
assert(actual['REVIEW OVERVIEW'] and actual['BY TIME OF DAY'])
print('PASS production schedule function connected to measured menu factory, both entry points')

screen.w,screen.h,screen.scale=709,1536,1.5;glyph_scale=1.5;requires.flipside_ai_batch_typography.SIZE=17
local large=menu.new{title="Today's review times",item_table={{text='43 saved cards'}},fixed_rect={w=560,h=700,y=450},
    schedule_grid={saved_total=43,total=3,overdue=3,sections={morning={total=0},afternoon={total=0},night={total=0}}}}
local enlarged={};collect(large._fs_panel,enlarged)
assert(enlarged['Saved cards'].face>=17*glyph_scale,'labels below configured size on ordinary phone')
assert(enlarged["TODAY'S REVIEW TIMES"].face==17*glyph_scale,'title differs from Statistics')
assert(enlarged['43'].face==(17+math.floor(17*.30))*glyph_scale,'number differs from Statistics')
assert(enlarged['Saved cards'].face==17*glyph_scale and enlarged['REVIEW OVERVIEW'].face==17*glyph_scale)
assert(large._fs_panel[1][4]:getSize().h<=9,'header still distant from tiles')
assert(large._fs_panel:getSize().h<620 and large._fs_panel:getSize().w==560)
paint_tree(large._fs_panel)
print('PASS matching Statistics font sizes, compact title and footer at reference envelope')

-- Learning categories use the same compact measured grid, preserving the
-- actual dashboard callback and counts after refresh, without redundant links.
local dashboard_source=extract('showDashboard = function(plugin, DB, navigation)', '-- Hooking is intentionally limited')
local cards={{word='one',category='learning'},{word='two',category='learning'},
    {word='three',category='mastered'},{word='four',category='demoted'},
    {word='five',category='problematic'},{word='six',category='untracked'}}
local order={'mastered','learning','demoted','problematic','untracked'}
local names={mastered='Learned',learning='Learning',demoted='Needs relearning',problematic='Difficult',untracked='Not reviewed'}
local opened_categories,refresh_cb,shown_dashboard={},nil,nil
local de=setmetatable({categories=names,CATEGORY_ORDER=order,orderLabel=function(k)return names[k]end,
    readAllCards=function()return cards end,_=function(t)return t end,
    safeUI=function(_,cb)cb()end,showAuditWidget=function(d)shown_dashboard=d;visible=d end,
    showCategory=function(_,_,kind,bucket,d,refresh)
        assert(d==shown_dashboard and #bucket>0);opened_categories[#opened_categories+1]=kind;refresh_cb=refresh
    end},{__index=_G})
-- Use the actual rounded-menu adapter AND actual minimalMenu function.
-- The old stub injected learning_grid itself, hiding a missing option in
-- production. Never bypass that adapter in this regression.
local rounded=assert(loadfile('lib/ui/flipside_rounded_menu.lua','t',setmetatable({
    require=function(n)assert(n=='flipside_standard_menu');return menu end},{__index=_G})))()
de.require=function(n)assert(n=='flipside_rounded_menu');return rounded end
de.minimalMenu=assert(load(extract('local function minimalMenu(', 'local showDashboard')..
    '\nreturn minimalMenu','production minimalMenu','t',de))()
local show=assert(load(dashboard_source..'\nreturn showDashboard','learning dashboard','t',de))()
for _,spec in ipairs{{709,1536,1.5,560,700,450,17,1.5},{600,800,1,480,480,120,21,1},
    {600,400,1,480,330,30,30,1},{709,1536,1.5,560,700,450,28,2.5},{1080,1920,2,854,1068,426,28,3}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[7];glyph_scale=spec[8]
    local fixed={w=spec[4],h=spec[5],y=spec[6]}
    local returned=0
    show({}, {}, {fixed_rect=fixed,on_close=function()returned=returned+1 end})
    local d=shown_dashboard;local t={};collect(d._fs_panel,t)
    assert(t['CARD STATUS'] and t['LEARNING PROGRESS'] and t['REVIEW STATUS'])
    for _,label in ipairs{'Learned','Learning','Needs','relearning','Difficult','Not reviewed'} do assert(t[label],label) end
    for _,label in ipairs{'Learning analysis','Review accuracy','Review calendar'} do assert(not t[label],label) end
    assert(t['2'] and t['2'].bold and t['1'].bold)
    assert(#d._fs_category_hits==5 and d.pages==1)
    local body=d._fs_panel[1];assert(#body[5]==3 and #body[9]==5)
    assert(body[3].background==204 and body[7].background==204)
    assert(body[5]:getSize().w==body[9]:getSize().w)
    local z=d._fs_panel:getSize();assert(z.w==fixed.w and z.h<=fixed.h)
    local x=math.floor((screen.w-z.w)/2);local y=math.floor(fixed.y+(fixed.h-z.h)/2)
    local function tap(h) return d:onTapStandardOutside(nil,{pos={x=x+h.x+math.floor(h.w/2),y=y+h.y+math.floor(h.h/2)}}) end
    for i,h in ipairs(d._fs_category_hits) do tap(h);assert(opened_categories[#opened_categories]==order[i]) end
    paint_tree(d._fs_panel)
    cards[#cards+1]={word='seven',category='learning'};refresh_cb()
    local refreshed={};collect(d._fs_panel,refreshed);assert(refreshed['3'] and refreshed['3'].bold)
    assert(d.item_table[2].mandatory=='3' and d._fs_category_hits[2].item==d.item_table[2]);tap(d._fs_category_hits[2]);assert(opened_categories[#opened_categories]=='learning')
    cards[#cards]=nil;refresh_cb()
    d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(returned==1 and not visible)
end
show({}, {}, nil);assert(shown_dashboard._fs_category_hits and #shown_dashboard._fs_category_hits==5)
print('PASS production learning dashboard: compact five-category grid, all category taps, refreshed counts, no redundant links, and return to Statistics')

-- Actual category builder -> minimalMenu -> rounded adapter -> standard menu.
-- Keep the dashboard on the stack and assert that explicit dismissal closes
-- only the category, not the generic multi-level outside-dismiss chain.
local category_source=extract('local function showCategory(', 'local function showRules()')
local real_category=assert(load(category_source..'\nreturn showCategory','category progress','t',de))()
local stack={};local function push(w) stack[#stack+1]=w;visible=w end
menu_ui.isWidgetShown=function(_,w) for _,v in ipairs(stack) do if v==w then return true end end return false end
menu_ui.close=function(_,w)
    assert(w==stack[#stack]);table.remove(stack);visible=stack[#stack];w:onCloseWidget()
end
requires.flipside_popup_dismiss.dismiss=function()error('category closed parent chain')end
de.UIManager=menu_ui;de.showAuditWidget=push;de.detailText=function()return {}end
local detail_word
-- Word actions still reach their original detail callback.
de.wordDetailsDialog=function(card)detail_word=card.word;return {}end
local function setup_category(kind,count,db)
    local parent={_fs_panel={getSize=function()return {w=560,h=550}end}}
    stack={};push(parent)
    local bucket={}
    for i=1,count do bucket[i]={word=string.format('word%04d',i),category=kind,record={correct=i==1 and 5 or 0,total=i==1 and 6 or 0}} end
    de.readAllCards=function()return bucket end
    real_category({}, db or {},kind,bucket,parent,function()end)
    return parent,visible,bucket
end
local function taprow(d,i,hold)
    local z=d._fs_panel:getSize();local h=d._fs_category_hits[i]
    local pos={x=math.floor((screen.w-z.w)/2)+h.x+math.floor(h.w/2),y=math.floor((screen.h-z.h)/2)+h.y+math.floor(h.h/2)}
    if hold then return d:onHoldProgressRow(nil,{pos=pos}) end
    return d:onTapStandardOutside(nil,{pos=pos})
end
for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{600,400,1,25,1},{1080,1920,2,28,3}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
    for _,kind in ipairs(order) do
        local parent,d=setup_category(kind,42)
        local t={};collect(d._fs_panel,t)
        assert(t[names[kind]:upper()] and t['42 cards'] and t.WORD and t.ACCURACY)
        assert(t['5/6'] and t['5/6'].bold and t['N/A'] and t['N/A'].bold and not t['—'], 'missing accuracy must be N/A')
        assert(d.pages>1 and d.perpage<=8 and #d._fs_category_hits==d.perpage)
        assert(#d._fs_progress_pager==5 and t['1 / '..d.pages])
        for _,r in ipairs(d._fs_progress_pager) do
            assert(r.x>=0 and r.x+r.w<=d._fs_panel:getSize().w)
            assert(r.y>=0 and r.y+r.h<=d._fs_panel:getSize().h)
        end
        local body=d._fs_panel[1];local row=body[7];local bar=row[1][4][1]
        local filled,rest=bar[1]:getSize().w,bar[2]:getSize().w
        assert(math.abs(filled/(filled+rest)-5/6)<.025,'incorrect review bar')
        local empty_row=body[9][1]
        local empty_bar=empty_row[4]
        assert(empty_row:getSize().w==row[1]:getSize().w,'missing accuracy changed row width')
        if kind=='untracked' then
            assert(empty_bar.width==row[1][4]:getSize().w and not empty_bar[1], 'unreviewed row still draws a bar')
        else
            assert(empty_bar[1][1].background==requires['ffi/blitbuffer'].COLOR_LIGHT_GRAY, 'other categories changed')
        end
        local oldh=d._fs_panel:getSize().h;assert(oldh<=screen.h and d._fs_panel:getSize().w==560)
        paint_tree(d._fs_panel)
        taprow(d,1);assert(detail_word=='word0001')
        if kind=='demoted' or kind=='problematic' then
            taprow(d,1,true);assert(d.item_table[1].checked_func() and d.item_table[#d.item_table].action=='delete_selected')
            taprow(d,1,true);assert(not d.item_table[1].checked_func())
        end
        d:changePage(-1);assert(d.page==d.pages and d._fs_panel:getSize().h==oldh)
        d:changePage(1);assert(d.page==1)
        local hit={x=math.floor(screen.w/2),y=math.floor(screen.h/2)}
        d:onSwipeStandard(nil,{direction='west',pos=hit});assert(d.page==2)
        d:onSwipeStandard(nil,{direction='east',pos=hit});assert(d.page==1)
        d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(visible==parent and #stack==1)
    end
end
screen.w,screen.h,screen.scale=709,1536,1.5;requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
-- Realistic empty-history list and reviewed zero-success row are distinct.
do
    local parent,d,bucket=setup_category('untracked',12)
    bucket[1].record={correct=0,total=0}
    de.active_category_refresh()
    for page=1,d.pages do
        local labels={};collect(d._fs_panel,labels)
        assert(labels['N/A'] and not labels['—'] and not labels['0/1'])
        for i=1,#d._fs_category_hits do
            local row=d._fs_panel[1][7+2*(i-1)][1]
            assert(row[4].width and not row[4][1], 'unreviewed bar visible')
        end
        if page<d.pages then d:changePage(1) end
    end
    d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(visible==parent)
    parent,d,bucket=setup_category('learning',1)
    bucket[1].record={correct=0,total=1}
    de.active_category_refresh()
    local labels={};collect(d._fs_panel,labels)
    assert(labels['0/1'] and not labels['N/A'])
    local bar=d._fs_panel[1][7][1][4][1]
    assert(#bar==1 and bar[1].background==requires['ffi/blitbuffer'].COLOR_LIGHT_GRAY)
    d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(visible==parent)
end
print('PASS Not reviewed: N/A, no bar on either page, reviewed zero-success bar retained')
-- Exercise real footer hit regions, native input callback contract and
-- thousands of pages; no test shortcut directly invokes page jump.
local function tapfooter(d,i)
    local z=d._fs_panel:getSize();local h=d._fs_progress_pager[i]
    local pos={x=math.floor((screen.w-z.w)/2)+h.x+math.floor(h.w/2),
        y=math.floor((screen.h-z.h)/2)+h.y+math.floor(h.h/2)}
    return d:onTapStandardOutside(nil,{pos=pos})
end
local input_class={new=function(_,o)
    o.getInputText=function(self)return self.input end
    o.onShowKeyboard=function(self)self.keyboard=true end
    o.onCloseWidget=function()end
    return o
end}
requires['ui/widget/inputdialog']=input_class
requires['ui/widget/infomessage']={new=function(_,o)o.onCloseWidget=function()end;return o end}
requires.flipside_ai_batch_typography.class=function(c)return c end
menu_ui.show=function(_,w)push(w)end
local parent,d,bucket=setup_category('learning',10000)
assert(d.pages==1250)
local t={};collect(d._fs_panel,t)
assert(t['1 / 1,250'] and t['«'] and t['‹'] and t['›'] and t['»'])
for str in pairs(t) do assert(not str:find('●',1,true) and not str:find('○',1,true)) end
local oldh=d._fs_panel:getSize().h
local hits=d._fs_progress_pager
assert(#hits==5 and hits[1].y==hits[5].y and hits[3].w>hits[1].w)
assert(not hits[1].enabled and not hits[2].enabled)
tapfooter(d,1);tapfooter(d,2);assert(d.page==1)
tapfooter(d,5);assert(d.page==1250 and d._fs_panel:getSize().h==oldh)
tapfooter(d,4);assert(d.page==1250)
tapfooter(d,2);assert(d.page==1249)
tapfooter(d,1);assert(d.page==1)
tapfooter(d,4);assert(d.page==2)
tapfooter(d,3);local input=visible
assert(input~=d and input._fs_explicit_owner==d and input.input_type=='number' and input.keyboard)
local go=input.buttons[1][2].callback
for _,invalid in ipairs({'','0','1251','1.5','1e2','-2'}) do
    input.input=invalid;go();assert(visible.text=='Enter a page from 1 to 1250.' and d.page==2)
    menu_ui:close(visible);assert(visible==input)
end
input.input='128';go();assert(visible==d and d.page==128)
t={};collect(d._fs_panel,t);assert(t['128 / 1,250'] and t['word1017'])
assert(d._fs_panel:getSize().h==oldh)
paint_tree(d._fs_panel)
tapfooter(d,3);input=visible;input.buttons[1][1].callback();assert(visible==d and d.page==128)
-- Circular swipe remains independent of arrow boundary semantics.
tapfooter(d,5);local hit={x=math.floor(screen.w/2),y=math.floor(screen.h/2)}
d:onSwipeStandard(nil,{direction='west',pos=hit});assert(d.page==1)
d:onSwipeStandard(nil,{direction='east',pos=hit});assert(d.page==1250)
-- Data refresh preserves the current page if possible, clamps it otherwise.
for i=#bucket,2,-1 do bucket[i]=nil end
de.active_category_refresh();assert(d.page==1 and d.pages==1 and #d._fs_category_hits==1)
local refreshed={};collect(d._fs_panel,refreshed);assert(refreshed['1 card'] and refreshed['1 / 1'])
tapfooter(d,3);input=visible;input.input='1';input.buttons[1][2].callback();assert(visible==d and d.page==1)
d:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(visible==parent)
print('PASS production category lists: five statuses, review bars, 1,250-page numeric footer, four arrow targets, valid/invalid jump, cancel, circular swipes, hold selection, refresh and parent-only close')

-- Regression for the physical video: a normal ButtonDialog was inserted
-- UNDER the retained modal category/dashboard. Exercise real category tap,
-- real minimalDialog and actual private popup ownership policy, with a
-- native-stack double that inserts nonmodal windows below modal ones.
local policy=dofile('lib/ui/flipside_popup_dismiss.lua')
local function refresh_stack()
    menu_ui._window_stack={}
    for _,w in ipairs(stack) do menu_ui._window_stack[#menu_ui._window_stack+1]={widget=w} end
    visible=stack[#stack]
end
menu_ui.show=function(self,w)
    refresh_stack()
    local _,skip=policy.beforeShow(self,w)
    if skip then return end
    local at=#stack+1
    if not w.modal then
        while at>1 and stack[at-1].modal do at=at-1 end
    end
    table.insert(stack,at,w);refresh_stack();policy.afterShow(self,w)
end
menu_ui.close=function(self,w)
    assert(w==stack[#stack],'attempt to close a covered menu')
    if w.onCloseWidget then w:onCloseWidget() end
    table.remove(stack);refresh_stack()
end
requires.flipside_popup_dismiss.isTop=policy.isTop
-- Reproduce the physical Card Status video with the real menu adapter,
-- native-shaped Show/CloseWidget ordering and retained parent repaint. The
-- old all-screen UI requests must fail this test even though the mode is ui.
do
    local orig_show,orig_close,orig_dirty,orig_audit=menu_ui.show,menu_ui.close,menu_ui.setDirty,de.showAuditWidget
    local orig_keys,orig_input=requires.device.hasKeys,requires.device.input
    local eink=true
    requires.device.hasEinkScreen=function()return eink end
    requires.device.hasKeys=function()return true end
    requires.device.input={group={Back='Back'}}
    local requests={}
    menu_ui.setDirty=function(_,widget,mode,region)
        requests[#requests+1]={widget=widget,mode=mode,region=region}
    end
    menu_ui.show=function(self,w)
        refresh_stack()
        local _,skip=policy.beforeShow(self,w);assert(not skip)
        stack[#stack+1]=w;refresh_stack()
        if w.onShow then w:onShow() end
        policy.afterShow(self,w)
    end
    menu_ui.close=function(self,w,mode,region)
        assert(w==stack[#stack])
        if mode then self:setDirty(nil,mode,region) end
        if w.onCloseWidget then w:onCloseWidget() end
        table.remove(stack);refresh_stack()
        -- KOReader next paints the uncovered retained parent, which used
        -- to enqueue another full-screen UI refresh during this paint.
        if visible and visible.paintTo then visible:paintTo({},0,0) end
    end
    de.showAuditWidget=function(w) menu_ui:show(w) end
    local function contains(a,b)
        return a.x<=b.x and a.y<=b.y and a.x+a.w>=b.x+b.w and a.y+a.h>=b.y+b.h
    end
    local function regional(parent,list,where)
        assert(#requests>0,where..': no requested refresh')
        for _,r in ipairs(requests) do
            assert(r.mode=='ui' and r.region,where..': fullscreen or flashing refresh')
            assert(contains(r.region,parent._fs_panel_rect) and contains(r.region,list._fs_panel_rect),where..': uncovered pixels')
            assert(r.region.w<screen.w or r.region.h<screen.h,where..': unnecessary whole-screen update')
        end
        requests={}
    end
    local count=0
    for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{600,400,1,25,1},{1080,1920,2,28,3}} do
        screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
        for _,kind in ipairs(order) do
            for _,n in ipairs{1,42} do
                for _,close_path in ipairs{'outside','back','raw'} do
                    stack={};refresh_stack()
                    local parent=menu.new{title='CARD STATUS',learning_grid=true,item_table=(function()
                        local items={};for _,k in ipairs(order) do items[#items+1]={text=names[k],mandatory='1',category=k} end;return items
                    end)()}
                    menu_ui:show(parent);requests={}
                    local bucket={};for i=1,n do bucket[i]={word='word'..i,category=kind,record={total=1,correct=1}} end
                    real_category({}, {},kind,bucket,parent,function()end)
                    local list=visible
                    regional(parent,list,'open '..kind)
                    assert(list._fs_category_parent==parent and #stack==2 and parent._fs_hidden_for_child)
                    if close_path=='outside' then list:onTapStandardOutside(nil,{pos={x=0,y=0}})
                    elseif close_path=='back' then list:onCloseStandard()
                    else menu_ui:close(list) end
                    assert(visible==parent and #stack==1 and not parent._fs_hidden_for_child and not parent._fs_category_return_region)
                    regional(parent,list,'close '..kind..' '..close_path)
                    count=count+1
                end
            end
        end
    end
    -- The three categories reported on the Kindle are often empty. Run
    -- the actual dashboard callback with zero counts, not a synthetic list.
    -- Native InfoMessage queues measured refresh functions and cancels its
    -- timeout from CloseWidget, before native stack removal.
    local old_category,old_cards,old_info,old_device,old_geom = de.showCategory,de.readAllCards,de.InfoMessage,de.Device,de.Geom
    de.showCategory=real_category
    de.Device=requires.device
    de.Geom=requires['ui/geometry']
    de.readAllCards=function() return {} end
    local timers={}
    de.InfoMessage={new=function(_,o)
        o.modal=true; o.movable={}; o.close_count=0
        function o:paintTo()
            local w,h=math.floor(screen.w*.90),math.floor(screen.h*.12)
            self.movable.dimen={x=math.floor((screen.w-w)/2),y=math.floor((screen.h-h)/2),w=w,h=h}
        end
        function o:onShow()
            menu_ui:setDirty(self,function() return 'ui',self.movable.dimen end)
            self._timeout_func=function() self._timeout_func=nil;menu_ui:close(self) end
            timers[self._timeout_func]=true
        end
        function o:onCloseWidget()
            self.close_count=self.close_count+1
            if self._timeout_func then timers[self._timeout_func]=nil;self._timeout_func=nil end
            if not self.no_refresh_on_close then
                menu_ui:setDirty(nil,function()return 'ui',self.movable.dimen end)
            end
        end
        function o:onTapClose() menu_ui:close(self);return true end
        o.onAnyKeyPressed=o.onTapClose
        return o
    end}
    local function drain()
        for _,r in ipairs(requests) do
            if type(r.mode)=='function' then r.mode,r.region=r.mode() end
        end
    end
    local empty_count=0
    for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{600,400,1,25,1},{1080,1920,2,28,3}} do
        screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
        for i,kind in ipairs(order) do
            for _,path in ipairs{'tap','key','timeout','raw'} do
                stack={};refresh_stack();requests={}
                show({}, {}, nil)
                local parent=visible;assert(parent and parent.item_table[i].mandatory=='0')
                parent:paintTo({},0,0);requests={}
                local hit=parent._fs_category_hits[i];local pr=parent._fs_panel_rect
                parent:onTapStandardOutside(nil,{pos={x=pr.x+hit.x+math.floor(hit.w/2),y=pr.y+hit.y+math.floor(hit.h/2)}})
                local notice=visible
                assert(notice~=parent and notice.text=='No words in this category.' and notice.timeout==3)
                assert(notice._fs_category_parent==parent,'empty category bypassed regional ownership')
                assert(#stack==2 and parent._fs_hidden_for_child)
                parent:paintTo({},0,0);notice:paintTo();drain()
                local nr=notice.movable.dimen
                assert(#requests>0)
                local parent_covered,notice_covered=false,false
                for _,r in ipairs(requests) do
                    assert(r.mode=='ui' and r.region,'empty open '..kind..': fullscreen or flashing refresh')
                    assert(r.region.w<screen.w or r.region.h<screen.h)
                    parent_covered=parent_covered or contains(r.region,pr)
                    notice_covered=notice_covered or contains(r.region,nr)
                end
                assert(parent_covered and notice_covered);requests={}
                local timeout=notice._timeout_func;assert(timers[timeout])
                if path=='tap' then notice:onTapClose()
                elseif path=='key' then notice:onAnyKeyPressed()
                elseif path=='timeout' then timers[timeout]=nil;timeout()
                else menu_ui:close(notice) end
                drain()
                assert(visible==parent and #stack==1 and not parent._fs_hidden_for_child and not parent._fs_category_return_region)
                assert(notice.close_count==1 and not notice._timeout_func and not timers[timeout])
                assert(#requests>0)
                for _,r in ipairs(requests) do
                    assert(r.mode=='ui' and r.region,'empty close '..kind..' '..path..': fullscreen or flashing refresh')
                    assert(contains(r.region,pr) and contains(r.region,nr),'empty close left stale pixels')
                    assert(r.region.w<screen.w or r.region.h<screen.h)
                end
                assert(parent.item_table[i].mandatory=='0')
                empty_count=empty_count+1
            end
        end
    end
    assert(not next(timers),'native notice timeout leak')
    -- The no-owner/Android cases keep the existing native notice behavior.
    eink=false;stack={};refresh_stack();show({}, {}, nil)
    local empty_parent=visible
    real_category({}, {}, 'mastered', {}, empty_parent, function()end)
    local lcd_notice=visible;assert(not lcd_notice._fs_category_parent and not lcd_notice.no_refresh_on_close)
    lcd_notice:paintTo();lcd_notice:onTapClose();assert(visible==empty_parent)
    eink=true;requests={}
    local other_notice=de.InfoMessage:new{text='Other information',timeout=3}
    menu_ui:show(other_notice);other_notice:paintTo();other_notice:onTapClose()
    assert(not other_notice._fs_category_parent and not other_notice.no_refresh_on_close and visible==empty_parent)
    assert(not next(timers))
    de.showCategory,de.readAllCards,de.InfoMessage,de.Device,de.Geom=old_category,old_cards,old_info,old_device,old_geom
    print('PASS '..empty_count..' empty-category notice transitions, actual dashboard taps, native timeout/tap/key/raw close; LCD and unrelated notices unchanged')
    -- No policy change for LCD or unrelated retained children.
    eink=false;stack={};refresh_stack()
    local parent=menu.new{title='CARD STATUS',learning_grid=true,item_table={}}
    menu_ui:show(parent);requests={}
    local list=menu.new{title='Learning',category_progress=true,category_parent=parent,item_table={{text='word'}}}
    menu_ui:show(list);assert(not list._fs_category_region and not requests[#requests].region)
    menu_ui:close(list);assert(visible==parent)
    eink=true;requests={}
    local other=menu.new{title='Unrelated',item_table={{text='Item'}}}
    menu_ui:show(other);assert(not other._fs_category_region and not requests[#requests].region)
    menu_ui:close(other)
    requires.device.hasEinkScreen=nil;requires.device.hasKeys=orig_keys;requires.device.input=orig_input
    menu_ui.show,menu_ui.close,menu_ui.setDirty,de.showAuditWidget=orig_show,orig_close,orig_dirty,orig_audit
    print('PASS '..count..' regional e-ink category transitions, all five categories, short/long lists, outside/Back/raw close; LCD and other panels unchanged')
end
local native_button_dialog={new=function(_,o)
    -- Model the actual typography adapter's outside handler: without the
    -- scoped override, an outside tap closes the full owned menu chain.
    local body=o._added_widgets and o._added_widgets[1]
    local z=body and body.getSize and body:getSize() or {w=100,h=100}
    o.movable={{getSize=function()return {w=o.width or z.w,h=z.h+20}end},
        dimen={x=math.floor((screen.w-(o.width or z.w))/2),y=math.floor((screen.h-z.h-20)/2),w=o.width or z.w,h=z.h+20}}
    o.ges_events={TapClose={}}
    o.onCloseWidget=function()end
    o.onTapClose=function(self)if self.dismissable then menu_ui:close(self)end end
    return policy.native(o,menu_ui)
end}
local prior_require=de.require
-- Model native Button:init: explicit background sets the border to the
-- same color; height describes the label container, not the outer frame.
-- The old widget double hid both defects in the physical screenshot.
local native_detail_button={new=function(_,o)
    local stroke=o.bordersize or 0
    local h=o.height+2*((o.padding_v or 0)+(o.margin or 0)+stroke)
    o.frame={color=o.background or 0,background=o.background or 255,
        bordersize=stroke, getSize=function()return {w=o.width,h=h}end}
    o.getSize=function()return o.frame:getSize()end
    o.free=function()end;o.paintTo=function()end
    return o
end}
de.require=function(n)
    if n=='ui/widget/button' then return native_detail_button end
    if n=='flipside_popup_dismiss' then return policy end
    if requires[n] then return requires[n] end
    return prior_require(n)
end
de.package={loaded={flipside_audit_style={name=function()return 'test'end,
    face=function(n)return (n or 17)*glyph_scale end,
    closeDialogWithoutFlash=function(d)d.onCloseWidget=function()end end}}}
de.ButtonDialog=native_button_dialog
de.Device={screen=screen}
de.Size={border={window=2},padding={button=4},line={medium=2,thin=1},radius={window=5}}
de.Blitbuffer=requires['ffi/blitbuffer'];de.Blitbuffer.Color8=function(n)return n end
for field,module in pairs{Geom='ui/geometry',TextBoxWidget='ui/widget/textboxwidget',
    VerticalGroup='ui/widget/verticalgroup',HorizontalGroup='ui/widget/horizontalgroup',
    VerticalSpan='ui/widget/verticalspan',HorizontalSpan='ui/widget/horizontalspan',LineWidget='ui/widget/linewidget'} do
    de[field]=requires[module]
end
de.showAuditWidget=function(w)menu_ui:show(w)end
de.minimalDialog=assert(load(extract('local function minimalDialog(', 'local function minimalInfo(')..'\nreturn minimalDialog','real minimalDialog','t',de))()
de.minimalText=function(t)return {text=t}end
de.REQUIRED=5
de.warn=function(...) error(table.concat({...},' ').." screen "..screen.w.."x"..screen.h.." glyph "..glyph_scale) end
-- Native font line heights include ascenders/descenders/leading. Model a
-- tall-line font while emitting compact glyph bounds through the same
-- colorblitFrom call as TextWidget. Keep other widget doubles unchanged.
local original_text_new=text.new
local gauge_line_scale=1.9
function text:new(o)
    o=original_text_new(self,o)
    if o.text=='Accuracy' or o.text:match('^%d+%%$') or o.text=='N/A' then
        local old_size=o.getSize
        function o:getSize()
            local z=old_size(self)
            z.h=math.ceil(self.face*gauge_line_scale)
            return z
        end
        function o:paintTo(bb,x,y)
            if bb.colorblitFrom then
                local z=self:getSize()
                local ink_h=math.ceil(self.face*.79)
                local ink_w=math.max(1,z.w-2)
                bb:colorblitFrom(nil,x+1,y+math.floor((z.h-ink_h)*.69),0,0,ink_w,ink_h,0)
            end
        end
    elseif o.text=='Correct' or o.text=='Wrong' or o.text=='Reviews' or o.text=='Streak' or o.text=='Mastery' or o.text:match('^Last review · ') or o.text=='Meaning Recall' or o.text=='Contextual Retrieval'
        or o.text=='Sentence Card' or o.text=='Adaptive' or o.text=='All models' or o.text=='LEARNING' or o.text=='Learning' or o.text=='Learned' or o.text=='Difficult'
        or o.text=='Needs relearning' or o.text=='Not reviewed'
        or o.text=='Review Comparison' or o.text:match('^Reviews · ') or o.text:match('^Streak · ') or o.text:match('^Mastery %d') then
        -- Native text ink is shorter than the widget's line box. Exercise
        -- measured ink for the compact descriptive roles as well as the ring.
        function o:paintTo(bb,x,y)
            if bb.colorblitFrom then
                local z=self:getSize()
                local ink_h=math.ceil(self.face*.79)
                bb:colorblitFrom(nil,x+1,y+math.floor((z.h-ink_h)*.69),0,0,math.max(1,z.w-2),ink_h,0)
            end
        end
    end
    return o
end
local detail_functions=assert(load(extract('local function detailText(', 'local function readAllCards(')..'\nreturn detailText,wordDetailsDialog','real detail dashboard','t',de))
de.detailText,de.wordDetailsDialog=detail_functions()
local accuracy_owner
-- Exercise the existing action from the real new widget tree.
de.showAccuracyStats=function(word,_,owner)
    assert(word==visible._fs_word and owner==visible,'word accuracy must be owned by its details')
    accuracy_owner=owner
    de.minimalDialog('Accuracy',{}, {},false,owner)
end
local function findRing(w)
    if w._fs_accuracy_fraction~=nil then return w end
    for _,child in ipairs(w) do local ring=findRing(child);if ring then return ring end end
end
local function assertDashboard(detail,card)
    local body=assert(detail._added_widgets[1]);local texts={};collect(body,texts)
    for _,label in ipairs{card.word,names[card.category]:upper(),'Accuracy','Correct','Wrong','Total reviews',
        'LEARNING PROGRESS','Streak','Mastery','Review accuracy','Reset reviews','Delete word…'} do assert(texts[label],label) end
    assert(texts[card.word].bold and not texts.Close)
    assert(texts['Review accuracy'].background==204 and texts['Reset reviews'].bordersize>0 and texts['Delete word…'].bordersize>0)
    for _,label in ipairs{'Reset reviews','Delete word…'} do
        local b=texts[label]
        assert(b.frame.background==255 and b.frame.color~=b.frame.background,'native white-on-white action border: '..label)
    end
    local ring=assert(findRing(body),'missing circular accuracy gauge')
    -- Model real TextWidget glyph blits, whose ink is shorter than the full
    -- font line box. Capture the actual positions used by the gauge painter.
    local d=ring:getSize().w
    local inner=d/2-.7-math.max(2,math.floor(d*.085+.5))
    local safe=inner-math.max(3,math.ceil(d*.04))
    local labels=ring[1]
    local boxes={}
    local probe={paintRect=function()end,getWidth=function()return d end,getHeight=function()return d end,
        colorblitFrom=function(_,_,x,y,_,_,w,h)
            boxes[#boxes+1]={x=x,y=y,w=w,h=h}
        end}
    ring:paintTo(probe,0,0)
    assert(#boxes==2,'missing actual gauge glyphs')
    for _,q in ipairs(boxes) do
        local x=math.max(math.abs(q.x-d/2),math.abs(q.x+q.w-d/2))+1
        local y=math.max(math.abs(q.y-d/2),math.abs(q.y+q.h-d/2))+1
        assert(x*x+y*y<=safe*safe+1e-6,'accuracy ink enters circular safety margin')
    end
    local ink_gap=boxes[2].y-boxes[1].y-boxes[1].h
    assert(ink_gap==math.max(2,math.floor(d*.13+.5)), 'gauge inter-line gap differs from reference')
    assert(not labels[2].bold,'Accuracy caption must match regular-weight reference')
    assert(labels[1]._fs_font_size>labels[2]._fs_font_size,'percentage hierarchy lost')
    assert(labels[2]._fs_font_size>=math.max(5,math.floor(labels[1]._fs_font_size*.50)), 'Accuracy caption unnecessarily tiny')
    -- Reference proportions at the normal portrait/default font setting.
    -- The body must reserve symmetric side margins, and the action must
    -- not grow beyond the gray headers due to native button padding.
    if screen.w==709 and screen.h==1536 and card.record.total==6 and card.category=='learning' then
        local grid=body[1]
        local bw=grid:getSize().w
        local outer=detail.width
        local band,summary,progress,tiles=grid[4],grid[6],grid[8],grid[10]
        local accuracy=assert(texts['Review accuracy'])
        assert(body:getSize().w==outer-2*(de.Size.border.window+de.Size.padding.button),'body not centered in native title group')
        assert((outer-bw)/outer>=.055 and (outer-bw)/outer<=.085,'reference side margins')
        assert(band:getSize().h/bw>=.08 and band:getSize().h/bw<=.11,'oversized status band')
        assert(math.abs(band:getSize().h-progress:getSize().h)<=1,'mismatched header heights')
        assert(math.abs(accuracy:getSize().h-band:getSize().h)<=2,'oversized Review accuracy action')
        assert(tiles:getSize().h/bw>=.17 and tiles:getSize().h/bw<=.20,'stretched mastery tiles')
        assert(labels[2]._fs_font_size>=17,'Accuracy caption below readable reference size')
        assert(ring:getSize().w/bw>=.29 and ring:getSize().w/bw<=.32,'oversized accuracy ring')
        assert(summary[1]:getSize().w>=bw*.05 and summary[5]:getSize().w>=bw*.05,'summary not inset')
        assert(body:getSize().h/outer<1.38,'word dashboard too tall for reference')
        for _,label in ipairs{'LEARNING','Correct','Wrong','Total reviews','LEARNING PROGRESS','Streak','Mastery'} do
            assert(texts[label]._fs_font_size>=19,'word dashboard font still small: '..label)
        end
        assert(texts['Review accuracy'].text_font_size>=19 and texts['Reset reviews'].text_font_size>=19,'action font still small '..texts['Review accuracy'].text_font_size..' '..texts['Reset reviews'].text_font_size)
    end
    local total=card.record.total
    assert(math.abs(ring._fs_accuracy_fraction-(total>0 and card.record.correct/total or 0))<1e-9)
    local dark,light=0,0
    local bb={paintRect=function(_,x,y,w,h,c)
        assert(w>0 and h==1 and x>=0 and y>=0 and x+w<=ring:getSize().w and y<ring:getSize().h)
        if c==51 then dark=dark+w elseif c==221 then light=light+w end
    end}
    ring:paintTo(bb,0,0);local olddark,oldlight=dark,light;ring:paintTo(bb,0,0)
    assert(dark==2*olddark and light==2*oldlight,'cached ring paint changed')
    assert(total==0 and dark==0 and light>0 or total>0 and dark>0)
    if total==6 then
        assert(texts['83%'].bold and texts['4/5'].bold and texts['×'] and texts['✓'])
        assert(light>0 and dark>light)
    end
    if total==0 then assert(texts['N/A'] and texts['No recent answers'] and not texts['0%'] and not texts['—']) end
    assert(body:getSize().h<=screen.h and body:getSize().w<=detail.width)
    paint_tree(body)
    return texts
end
for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{600,400,1,25,1},{1080,1920,2,28,3}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
    for _,kind in ipairs(order) do
        local parent,list,bucket=setup_category(kind,42)
        parent.modal=true;parent._fs_retained_panel=true
        refresh_stack()
        local first=bucket[1];first.record.wrong=1;first.record.recent={false,true,true,true,true,true};first.record.success_streak=5;first.record.spaced_progress=4
        local expected=list._fs_category_hits[1].item.audit_card
        taprow(list,1)
        local detail=visible
        assert(detail~=list and detail~=parent and detail._fs_word==expected.word,'word details inserted under modal list')
        assert(detail.modal and detail._fs_explicit_owner==list and detail._fs_priority_child)
        assert(#stack==3 and stack[1]==parent and stack[2]==list and stack[3]==detail)
        local texts=assertDashboard(detail,expected)
        assert(parent._fs_hidden_for_child and list._fs_hidden_for_child,'retained ancestor must be concealed')
        taprow(list,1);assert(visible==detail and #stack==3)
        texts['Review accuracy'].callback()
        assert(accuracy_owner==detail and visible.title=='Accuracy' and #stack==4)
        menu_ui:close(visible);assert(visible==detail)
        detail:onTapClose(nil,{pos={x=0,y=0}});assert(visible==list and list.page==1 and #stack==2)
        list:changePage(1);local current=list.page
        expected=list._fs_category_hits[1].item.audit_card
        taprow(list,1);detail=visible;assert(detail._fs_word==expected.word)
        assertDashboard(detail,expected)
        detail:onTapClose(nil,{pos={x=0,y=0}});assert(visible==list and list.page==current and #stack==2)
        list:onTapStandardOutside(nil,{pos={x=0,y=0}});assert(visible==parent and #stack==1)
    end
end
print('PASS actual word dashboard: all five categories, 4 screen/font sizes, accuracy ring, action and single-level outside dismissal, retained page')

-- Action callbacks are the original category closures, not mock dashboard
-- actions. Exercise non-destructive routes without ever confirming a write.
screen.w,screen.h,screen.scale=709,1536,1.5
requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
de.startDay=function(ago)return 1796428800-ago*86400 end
de.ConfirmBox={new=function(_,o)o.modal=true;return o end}
-- Exercise the existing production fitReviewConfirm builder (not a stub
-- returning an arbitrary fitting rectangle). Only native widgets are doubled.
function screen:getWidth()return self.w end
function screen:getHeight()return self.h end
requires.device.isTouchDevice=function()return true end
requires.device.isKindle=function()return false end
de.Size.padding.default=8;de.Size.margin={default=4}
requires['ui/size']=de.Size
requires['gettext']=function(t)return t end
requires.flipside_ai_batch_typography.face=function(n)return n*glyph_scale end
local native_confirm={}
function native_confirm:extend(o)
    function o:new(opts)
        opts.cancel_callback=opts.cancel_callback or function()end
        opts.ges_events={};opts.key_events={};setmetatable(opts,{__index=self})
        opts:init();return opts
    end
    function o:onTapClose(_,ges)
        if self.dismissable and policy.outside(ges.pos,self._fs_delete_fit) then
            self.cancel_callback();menu_ui:close(self)
        end
    end
    return o
end
requires['ui/widget/confirmbox']=native_confirm
requires['ui/widget/buttontable']=class(function(o)return {w=o.width,h=math.ceil(30*glyph_scale)}end)
requires['ui/widget/scrolltextwidget']=class(function(o)return {w=o.width,h=o.height}end)
local move=class(function(o)return o[1]:getSize()end)
local move_new=move.new
function move:new(o)
    o=move_new(self,o)
    function o:setMovedOffset(offset) self.offset=offset end
    return o
end
requires['ui/widget/container/movablecontainer']=move
local design_env=setmetatable({M={},require=function(n)return assert(requires[n],n)end,
    widgets=function()return de.Blitbuffer,screen,requires['ui/widget/container/framecontainer'],
        requires['ui/widget/container/centercontainer'],de.Geom,de.HorizontalGroup,de.VerticalGroup,de.VerticalSpan end,
    px=function(scr,n)return math.max(1,scr:scaleBySize(n))end,
    copy=function(t)local o={};for k,v in pairs(t)do o[k]=v end;return o end},{__index=_G})
local df=assert(io.open('lib/ui/flipside_dialog_design.lua','rb'));local ds=df:read('*a');df:close()
local at=assert(ds:find('function M.fitReviewConfirm(',1,true))
requires.flipside_dialog_design=assert(load(ds:sub(at),'production confirmation fit','t',design_env))()
local pending={}
menu_ui.nextTick=function(_,cb)pending[#pending+1]=cb end
local function run_pending()local work=pending;pending={};for _,cb in ipairs(work)do cb()end end

local parent,list,bucket=setup_category('learning',42)
parent.modal=true;parent._fs_retained_panel=true;refresh_stack()
list:changePage(1);local page=list.page
local card=list._fs_category_hits[1].item.audit_card
card.record={total=10,correct=10,wrong=0,success_streak=10,spaced_progress=5,
    recent={true,true,true,true,true,true,true,true,true,true},last_review=1796428800}
taprow(list,1);local detail=visible;local texts=assertDashboard(detail,card)
assert(texts['100%'].bold and texts['5/5'].bold)
local ring=findRing(detail._added_widgets[1]);local pixels={};local n=ring:getSize().w
ring:paintTo({paintRect=function(_,x,y,w,_,c)for xx=x,x+w-1 do pixels[y*n+xx]=c end end},0,0)
local mid=math.floor(n/2);local inset=math.floor(n*.05)
for _,pos in ipairs{{mid,inset},{mid,n-1-inset},{inset,mid},{n-1-inset,mid}} do
    assert(pixels[pos[2]*n+pos[1]]==51,'100% ring is not continuous')
end
texts['Reset reviews'].callback();assert(visible~=detail and #stack==4)
assert(visible.title:find('Reset reviews',1,true))
menu_ui:close(visible);assert(visible==detail)
texts['Delete word…'].callback();local confirmation=visible
assert(#stack==4 and confirmation~=detail and confirmation.ok_callback and confirmation._fs_explicit_owner==detail)
assert(stack[3]==detail and not detail._fs_hidden_for_child and confirmation.text:find(card.word,1,true))
assert(confirmation.text == string.format("Delete '%s' from FlipSide?", card.word), "incorrect delete confirmation branding")
local function confirmationButtons(c)
    local content=c.movable[1][1];return content[3].buttons[1]
end
local function assert_fit(c,d)
    local r=assert(c._fs_delete_fit);local p=d.movable.dimen
    assert(r.x>=p.x and r.y>=p.y and r.x+r.w<=p.x+p.w and r.y+r.h<=p.y+p.h,'confirmation escapes details')
    local z=c.movable:getSize();assert(z.w==r.w and z.h==r.h)
    assert(math.abs(r.x+r.w/2-p.x-p.w/2)<=1 and math.abs(r.y+r.h/2-p.y-p.h/2)<=1,'confirmation not centered on details')
end
assert_fit(confirmation,detail)
texts['Delete word…'].callback();assert(visible==confirmation and #stack==4)
confirmationButtons(confirmation)[1].callback();run_pending()
assert(visible==detail and list.page==page and #stack==3)
texts['Delete word…'].callback();confirmation=visible;assert_fit(confirmation,detail)
confirmation:onTapClose(nil,{pos={x=0,y=0}});run_pending();assert(visible==detail and list.page==page)
menu_ui:close(detail);assert(visible==list and list.page==page)
-- Real delete action against a disposable in-memory DB double. Native OK
-- calls the callback before closing; the parent may close only afterwards.
local removed={};local db={remove=function(_,item)removed[#removed+1]=item.word;return true end}
for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{600,400,1,25,1},{1080,1920,2,28,3}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
    local parent,list=setup_category('learning',42,db);parent.modal=true;parent._fs_retained_panel=true;refresh_stack()
    list:changePage(1);local page=list.page;local card=list._fs_category_hits[1].item.audit_card
    taprow(list,1);local detail=visible;local t=assertDashboard(detail,card)
    local before=#removed
    t['Delete word…'].callback();local c=visible;assert_fit(c,detail)
    confirmationButtons(c)[1].callback();run_pending();assert(#removed==before and visible==detail)
    t['Delete word…'].callback();c=visible;assert_fit(c,detail)
    confirmationButtons(c)[2].callback();assert(visible==detail and #removed==before)
    run_pending();assert(visible==list and list.page==page and #removed==before+1 and removed[#removed]==card.word)
end
screen.w,screen.h,screen.scale=709,1536,1.5;requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
print('PASS enlarged dashboard fonts; fitted native confirmation, duplicate guard, Cancel, outside, confirmed deletion and retained page')
local parent,list=setup_category('demoted',42);parent.modal=true;parent._fs_retained_panel=true;refresh_stack()
local card=list._fs_category_hits[1].item.audit_card;taprow(list,1)
local texts={};collect(visible._added_widgets[1],texts);assert(texts.Select)
texts.Select.callback();assert(visible==list and list.item_table[1].checked_func())
taprow(list,1);local texts={};collect(visible._added_widgets[1],texts);assert(texts.Deselect)
texts.Deselect.callback();assert(visible==list and not list.item_table[1].checked_func())
print('PASS 100% and ten-result history; reset menu, delete confirmation without writes, select/deselect routes')

-- Compact flashcard details: execute the production bridge and renderer,
-- then assert independent reference dimensions and scoped actions.
local function testCompactWordDetails()
local native_new=native_button_dialog.new
function native_button_dialog:new(o)
    o=native_new(self,o)
    function o.movable:setMovedOffset(offset) self.offset=offset end
    return o
end
de.state={}
de.GAP=20*3600
de.newRecord,de.updateRecord,de.classify=assert(load(extract('local function newRecord()', 'local state = {}')..'\nreturn newRecord,updateRecord,classify','real record replay','t',de))()
de.normalizeReviewMode=assert(load(extract('local function normalizeReviewMode(', 'local function encodeReviewMode(')..'\nreturn normalizeReviewMode','real mode normalization','t',de))()
de.syncIsVisible=assert(load(extract('local function syncIsVisible(', '-- Local resets/word deletion')..'\nreturn syncIsVisible','real visibility filter','t',de))()
local events={}
local reads=0
de.syncCollect=function(word,strict)assert(word=='sniggered' and strict);reads=reads+1;return events end
de.auditBridge={}
assert(load(extract('auditBridge.showCompactWordDetails = function', '-- Public read-only bridge for CRAM'), 'compact bridge','t',de))()
local openCompact=de.auditBridge.showCompactWordDetails
local sample={false,true,true,true,true,true}
local mode_labels={meaning='Meaning Recall',contextual='Contextual Retrieval',sentence='Sentence Card'}
local function loadEvents(mode,results)
    events={}
    local function add(m,got,i,hidden,undone,archived)
        events[#events+1]={review_mode=m,got=got and 1 or 0,review_time=1796428800+i*86400,hidden=hidden or 0,undone=undone or 0,archived=archived or 0}
    end
    for i,got in ipairs(results) do add(mode,got,i) end
    for m in pairs(mode_labels) do if m~=mode then add(m,false,1) end end
    add('unknown',false,1);add(mode,false,20,1);add(mode,false,21,0,1);add(mode,false,22,0,0,1)
end
for _,spec in ipairs{{727,1536,1.5,17,1.5,640,302},{709,1536,1.5,17,1.5,612,334},{600,800,1,21,1,480,270},{1080,1920,2,28,3,900,490},{600,400,1,25,1,480,218},{600,800,1,17,1,480,180},{600,800,1,17,1,480,120}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
    local parent_rect={x=math.floor((spec[1]-spec[6])/2)+3,y=math.floor((spec[2]-spec[7])/2)-7,w=spec[6],h=spec[7]}
    local expected_sizes={[727]={630,343},[709]={614,334},[600]={520,283},[1080]={935,509}}
    local size=expected_sizes[spec[1]]
    local rect={x=math.floor((spec[1]-size[1])/2),y=math.floor((spec[2]-size[2]-math.floor(size[1]*44/614+.5))/2),w=size[1],h=size[2]+math.floor(size[1]*44/614+.5)}
    rect.y=math.max(math.floor(math.min(spec[1],spec[2])*.02+.5),math.min(rect.y,spec[2]-math.floor(math.min(spec[1],spec[2])*.02+.5)-rect.h))
    local paints=0
    local function parentPaint() paints=paints+1 end
    local owner={modal=true,paintTo=parentPaint,movable={{getSize=function()return {w=parent_rect.w,h=parent_rect.h}end},dimen=parent_rect}}
    local shared_mode_size
    for mode,model_label in pairs(mode_labels) do
    local header_widths={}
    for case,results in ipairs{sample,{false,true,true,true},{true,true},{true,true,true,true,true,true,true,true,true,true},{},{false,false,false,false,false},{true,true,true,true,true,true,true,true,true,true,false,false}} do
        loadEvents(mode,results)
        local correct=0;for _,got in ipairs(results) do if got then correct=correct+1 end end
        local total=#results
        local aggregate={total=123,correct=0,wrong=123,recent={false}}
        de.state.sniggered=aggregate
        stack={owner};refresh_stack()
        local child=assert(openCompact('sniggered',owner,mode),'compact layout failed '..spec[6]..'x'..spec[7]);assert(visible==child and #stack==2)
        local z=child.movable[1]:getSize();assert(z.w==rect.w and z.h==rect.h)
        assert(child.movable.offset.x==rect.x-math.floor((screen.w-rect.w)/2) and child.movable.offset.y==rect.y-math.floor((screen.h-rect.h)/2))
        local before=paints;owner:paintTo();assert(paints==before,'meaning card paints behind fixed overlay')
        assert(child._fs_review_primary_meaning and child.modal)
        local texts={};local body=child._added_widgets[1];collect(body,texts)
        assert(texts[model_label] and texts[model_label].bold,'wrong model header')
        local mode_size=assert(texts[model_label]._fs_font_size)
        if texts.Learning then
            shared_mode_size=shared_mode_size or mode_size
            assert(mode_size==shared_mode_size,'review mode font varies between ordinary Learning labels')
        end
        local status_label
        for _,name in ipairs{'Learning','Learned','Difficult','Not reviewed','Needs relearning'} do
            if texts[name] then assert(not status_label,'multiple status labels');status_label=texts[name] end
        end
        assert(status_label,'missing sentence-case status')
        local expected_status=({'Learning','Learning','Learning','Learned','Not reviewed','Difficult','Needs relearning'})[case]
        assert(status_label.text==expected_status,'wrong status for real history: '..status_label.text)
        local header=body[1];local hz=header:getSize();local row=header[1][1]
        assert(row:getSize().w<=hz.w,'header row exceeds gray band')
        assert(child._fs_model_hit.w==header._fs_model_width,'stale header hit width')
        assert(not texts.LEARNING,'uppercase compact status regression')
        local pad=math.max(1,math.floor(hz.w*.009+.5))
        assert(row[5]:getSize().w==row[5][1]:getSize().w+2*pad,'status column does not follow measured text')
        header_widths[expected_status]=header._fs_model_width
        if spec[1]==709 and expected_status=='Needs relearning' then
            assert(header_widths.Learning>header._fs_model_width,'long status did not move divider')
        end
        if child._fs_compact_text_fallback then
            error('unexpected text fallback at standard size')
            local content={};for label in pairs(texts) do content[#content+1]=label end;content=table.concat(content,'\n')
            for _,label in ipairs{'Accuracy','correct','wrong','reviews','Streak','Mastery','Last review'} do assert(content:find(label,1,true),label) end
            assert(content:find(string.format('%d correct · %d wrong · %d reviews',correct,total-correct,total),1,true))
        else
            for _,label in ipairs{'Accuracy','Correct','Wrong','Reviews','Streak','Mastery'} do assert(texts[label],label) end
            local ring=assert(findRing(body));local d=ring:getSize().w
            local expected_accuracy=total>0 and (tostring(math.floor(100*correct/total+.5))..'%') or 'N/A'
            assert(texts[expected_accuracy], 'wrong accuracy label: '..expected_accuracy)
            if total==0 then assert(not texts['0%'] and not texts['—'], 'empty history mislabeled')
            else assert(not texts['N/A'], 'reviewed word mislabeled') end
            assert(math.abs(ring._fs_accuracy_fraction-(total>0 and correct/total or 0))<1e-9,'incorrect mode-scoped accuracy')
            local inner=d/2-.7-math.max(2,math.floor(d*.085+.5))
            local safe=inner-math.max(3,math.ceil(d*.04))
            local boxes={}
            ring:paintTo({paintRect=function()end,getWidth=function()return d end,getHeight=function()return d end,
                colorblitFrom=function(_,_,x,y,_,_,w,h) boxes[#boxes+1]={x=x,y=y,w=w,h=h} end},0,0)
            assert(#boxes==2)
            if spec[1]==709 and total==4 then
                local status_label=texts.Learning
                assert(status_label and texts[model_label]._fs_font_size>=25 and status_label._fs_font_size>=25,
                    'compact header too small: '..model_label..' '..tostring(texts[model_label]._fs_font_size)..'/'..tostring(status_label and status_label._fs_font_size))
                local pixels={}
                local bb={paintRect=function(_,x,y,w,h,c)
                    assert(x>=0 and y>=0 and x+w<=d and y+h<=d,'ring paint outside envelope')
                    for xx=x,x+w-1 do pixels[y*d+xx]=c end
                end,getWidth=function()return d end,getHeight=function()return d end,colorblitFrom=function()end}
                ring:paintTo(bb,0,0)
                local outer=d/2-.7; local middle=(outer+inner)/2;local cap=(outer-inner)/2
                local start_blend,end_blend=0,0
                -- Independent subpixel reference, using atan2 rather than
                -- the production half-plane sector test. Test both rounded
                -- cap edges on the user's exact 75% accuracy case.
                for y=0,d-1 do for x=0,d-1 do
                    local dx,dy=x+.5-d/2,y+.5-d/2
                    local at_start=math.abs(math.sqrt(dx*dx+(dy+middle)^2)-cap)<1.5
                        and dy<0 and math.abs(dx)<cap+2
                    local at_end=math.abs(math.sqrt((dx+middle)^2+dy*dy)-cap)<1.5
                        and dx<0 and math.abs(dy)<cap+2
                    if at_start or at_end then
                        local sum=0
                        for sy=0,7 do for sx=0,7 do
                            local px,py=dx+(sx+.5)/8-.5,dy+(sy+.5)/8-.5
                            local r2=px*px+py*py
                            local a=math.atan(px,-py);if a<0 then a=a+2*math.pi end
                            local active=a<=1.5*math.pi or px*px+(py+middle)^2<=cap*cap
                                or (px+middle)^2+py*py<=cap*cap
                            sum=sum+((r2>outer*outer or r2<inner*inner) and 255 or (active and 51 or 221))
                        end end
                        local expected=math.floor(sum/64/17+.5)*17
                        local actual=pixels[y*d+x] or 255
                        assert(actual==expected,'unsmoothed rounded cap at '..x..','..y..': '..actual..' vs '..expected)
                        if expected>51 and expected<221 and math.sqrt(dx*dx+dy*dy)>inner+1
                            and math.sqrt(dx*dx+dy*dy)<outer-1 then
                            if at_start then start_blend=start_blend+1 end
                            if at_end then end_blend=end_blend+1 end
                        end
                    end
                end end
                assert(start_blend>0 and end_blend>0,'both caps need intermediate gray pixels')
                local previous=pixels;pixels={};ring:paintTo(bb,0,0)
                for k,v in pairs(previous) do assert(pixels[k]==v,'cached ring differs') end
                for k,v in pairs(pixels) do assert(previous[k]==v,'cached ring added pixel') end
            end
            for _,q in ipairs(boxes) do
                local x=math.max(math.abs(q.x-d/2),math.abs(q.x+q.w-d/2))+1
                local y=math.max(math.abs(q.y-d/2),math.abs(q.y+q.h-d/2))+1
                assert(x*x+y*y<=safe*safe+1e-6,'compact ring overlaps text')
            end
            assert(boxes[2].y-boxes[1].y-boxes[1].h==math.max(2,math.floor(d*.13+.5)))
            if spec[1]~=727 then
                assert(d>=math.floor(body:getSize().w*.30),'ring not enlarged to reference')
                -- Baseline measured with Stage 4.5.43's original renderer.
                local baseline=({[709]=12,[600]=15,[1080]=9})[spec[1]]
                for _,label in ipairs{'Correct','Streak','Accuracy'} do
                    assert(texts[label]._fs_font_size>=math.ceil(baseline*1.3), 'compact font growth: '..label)
                end
            end
            -- Screenshot regression: 640 x 302 card, two recent correct
            -- answers. Stage 4.5.44 renders these six labels at size 15.
            -- Require >=40% growth for the captions/date and >=20% for
            -- Accuracy, without changing the circle or the parent shell.
            if spec[1]==727 and #results==2 then
                for _,label in ipairs{'Correct','Wrong','Reviews','Streak','Mastery'} do
                    assert(texts[label]._fs_font_size>=21,'compact caption still too small: '..label)
                end
                local date_label
                for label,item in pairs(texts) do if label:match('^Last review · ') then date_label=item end end
                assert(date_label and date_label._fs_font_size>=21,'date still too small')
                assert(texts.Accuracy._fs_font_size>=18 and d>=166,'ring caption growth or size regression')
                assert(ring[1][1]._fs_font_size>=20,'percentage shrank on larger standard envelope')
            end
            -- Actual compact caption painter must keep its ink within the
            -- measured wrapper, including the two-pixel raster allowance.
            local measured_labels=0
            local function checkInk(w)
                local t=w[1]
                if #w==1 and t and t.text and (t.text=='Correct' or t.text=='Wrong' or t.text=='Reviews'
                    or t.text=='Streak' or t.text=='Mastery' or t.text:match('^Last review · ')) then
                    local z=w:getSize();local n=0
                    w:paintTo({getWidth=function()return z.w end,getHeight=function()return z.h end,
                        colorblitFrom=function(_,_,x,y,_,_,gw,gh)
                            n=n+1;assert(x>=1 and y>=1 and x+gw<=z.w-1 and y+gh<=z.h-1,'caption ink outside fitted cell: '..t.text)
                        end},0,0)
                    assert(n>0,'compact caption not painted: '..t.text)
                    measured_labels=measured_labels+1
                    return
                end
                for _,c in ipairs(w) do checkInk(c) end
            end
            checkInk(body);assert(measured_labels==6,'missing compact caption wrappers')
            assert(texts[tostring(correct)] and texts[tostring(total-correct)] and texts[tostring(total)])
        end
        assert(not texts.sniggered and not texts['Review accuracy'] and not texts['Reset reviews'] and not texts['Delete word…'] and not texts.Close)
        assert(de.state.sniggered==aggregate and aggregate.total==123,'aggregate mutated')
        assert(child.movable.dimen.w==rect.w and child.movable.dimen.h==rect.h)
        assert(owner._fs_priority_child==nil,'changed original parent priority')
        assert(not openCompact('sniggered',owner,mode),'covered owner must not reopen')
        child:onTapClose(nil,{pos={x=rect.x+1,y=rect.y+1}});assert(visible==child)
        child:onTapClose(nil,{pos={x=0,y=0}});assert(visible==owner and #stack==1)
        assert(owner.paintTo==parentPaint,'original parent painter not restored')
        owner:paintTo();assert(paints==before+1)
    end
    end
    -- Off/unidentified is explicitly aggregated, never labeled as a known model.
    stack={owner};refresh_stack();local child=assert(openCompact('sniggered',owner,'unknown'))
    local texts={};collect(child._added_widgets[1],texts);assert(texts.Unclassified)
    child:onTapClose(nil,{pos={x=0,y=0}});assert(visible==owner)
end
-- Same screen, fixed standard panel across deliberately different source
-- dimensions/positions (including a parent larger than the standard).
screen.w,screen.h,screen.scale=709,1536,1.5;requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
local fixed
for _,r in ipairs{{x=10,y=400,w=690,h=700},{x=170,y=700,w=350,h=120},{x=45,y=635,w=614,h=334},{x=60,y=810,w=590,h=200}} do
    local paint=function()end
    local owner=setmetatable({modal=true,movable={{getSize=function()return {w=r.w,h=r.h}end},dimen=r}},{__index={paintTo=paint}})
    stack={owner};refresh_stack();loadEvents('meaning',{true,true,true})
    local child=assert(openCompact('sniggered',owner,'meaning'))
    local q=child._fs_compact_rect
    assert(q.w==614 and q.h==378 and q.x==47 and q.y==579,'reference envelope changed with parent')
    if fixed then assert(q.w==fixed.w and q.h==fixed.h and q.x==fixed.x and q.y==fixed.y) end
    fixed=q
    assert(owner.paintTo~=paint)
    menu_ui:close(child);assert(owner.paintTo==paint and rawget(owner,'paintTo')==nil)
end
-- The only geometric exception: physical space before the fixed footer.
de.package.loaded.flipside_flashcards_menu_api={getMenuSafeBounds=function()return {x=0,y=100,w=709,h=260}end}
local small_owner={modal=true,movable={{getSize=function()return {w=600,h=150}end},dimen={x=40,y=150,w=600,h=150}}}
stack={small_owner};refresh_stack()
local small=assert(openCompact('sniggered',small_owner,'meaning'));local sr=small._fs_compact_rect
assert(sr.y>=114 and sr.y+sr.h<=346 and sr.w<614 and math.abs(sr.h-sr.w*378/614)<=1)
menu_ui:close(small);de.package.loaded.flipside_flashcards_menu_api=nil
-- New descriptor must retain the same metrics and envelope while showing
-- the real strategy; direct string callers retain their original behavior.
for _,case in ipairs{
    {{strategy='adaptive',mode='meaning'},'Adaptive',.75},
    {{strategy='adaptive',mode='contextual'},'Adaptive',.75},
    {{strategy='sentence',mode='sentence'},'Sentence Card',.75},
    {{strategy='contextual',mode='meaning'},'Meaning Recall',.75},
    {{strategy='off',mode='unknown'},'Original / unknown',.6},
} do
    local descriptor,label,fraction=case[1],case[2],case[3]
    loadEvents(descriptor.strategy=="adaptive" and "adaptive_"..descriptor.mode or descriptor.mode,{false,true,true,true})
    if descriptor.mode=='unknown' then
        local r=de.newRecord();de.updateRecord(r,1796428800,false);de.updateRecord(r,1796515200,true);de.state.sniggered=r
    end
    local owner={modal=true,movable={{getSize=function()return {w=480,h=120}end},dimen={x=40,y=150,w=480,h=120}}}
    stack={owner};refresh_stack()
    local child=assert(openCompact('sniggered',owner,descriptor));local texts={};local body=child._added_widgets[1];collect(body,texts)
    assert(texts[label] and texts[label].bold,'wrong live strategy header: '..label)
    assert(math.abs(assert(findRing(body))._fs_accuracy_fraction-fraction)<1e-9,'wrong presentation statistics')
    assert(child._fs_compact_rect.w==614 and child._fs_compact_rect.h==378)
    menu_ui:close(child)
end
-- One open modal, one historical snapshot, exact per-mode figures.
local function cycleTest(active,history,expected,comparison,reference_grid)
    local signatures={}
    local dirty_regions={}
    local old_dirty=menu_ui.setDirty
    menu_ui.setDirty=function(_,_,_,region) if type(region)=='table' then dirty_regions[#dirty_regions+1]=region end end
    local reference_fonts=screen.w==709 and screen.h==1536 and glyph_scale==1.5 and comparison and #comparison==2
    local individual_metric,individual_title
    events={}
    local aggregate={total=987,correct=432,wrong=555,recent={false}}
    de.state.sniggered=aggregate
    local stamp=1796428800
    for _,entry in ipairs(history) do
        for i,got in ipairs(entry[2]) do
            events[#events+1]={review_mode=entry[1],got=got and 1 or 0,review_time=stamp+(i+(entry[1]=="adaptive_contextual" and 1 or 0))*86400,
                hidden=entry[3] or 0,undone=entry[4] or 0,archived=entry[5] or 0}
        end
    end
    local paint=function()end
    local owner={modal=true,paintTo=paint,movable={{getSize=function()return {w=480,h=120}end},dimen={x=40,y=150,w=480,h=120}}}
    stack={owner};refresh_stack()
    local before=reads
    local child=assert(openCompact('sniggered',owner,active))
    local shell=child.movable[1];local rect=child._fs_compact_rect
    local function tap(x,y) child:onTapClose(nil,{pos={x=x,y=y}}) end
    local function swipe(direction, outside)
        local r=child._fs_compact_rect
        local range=child.ges_events.SwipeWordStatistics[1]
        assert(range.range()==child.movable.dimen,'swipe zone did not follow native geometry')
        local pos=outside and {x=0,y=0} or {x=r.x+math.floor(r.w/2),y=r.y+math.floor(r.h/2)}
        local event={ges='swipe',direction=direction,start_pos=pos,pos=pos}
        local matches=range:match(event)
        assert(matches==not outside,'native gesture dispatch incorrectly matched')
        if matches then assert(child:onSwipeWordStatistics(nil,event)) end
    end
    local count=#expected+(comparison and 1 or 0)
    local function dots(index)
        local host=shell[1]
        assert(host._fs_word_pager_count==count and host._fs_word_pager_index==index,'incorrect pagination dots')
        local z=host:getSize();local body_center,footer=host[1],host[2]
        local content=body_center[1]:getSize();local label=footer[1]
        local marks={};for i=1,count do marks[i]=i==index and '●' or '○' end
        assert(label.text==table.concat(marks,'  '),'wrong native pager glyphs or spacing')
        assert(label._fs_word_dot_font==12 or footer:getSize().h<label:getSize().h+12,'unexpected dot font reduction')
        assert(body_center:getSize().h+footer:getSize().h==z.h,'footer not separately allocated')
        assert(body_center:getSize().h>=content.h and footer:getSize().h>=label:getSize().h+2,'footer overlaps body')
        assert(math.floor((body_center:getSize().h-content.h)/2)+math.floor((footer:getSize().h-label:getSize().h)/2)>=6,'insufficient last review clearance')
    end
    dots(1)
    local initial=child._added_widgets[1]
    swipe('north');swipe('west',true);assert(child._added_widgets[1]==initial,'invalid swipe advanced pager')
    swipe('east');dots(count)
    if comparison then assert(child._added_widgets[1]._fs_review_comparison,'backward wrap did not reach comparison') end
    swipe('west');dots(1)
    if count>1 then
        swipe('west');dots(2);swipe('east');dots(1)
        for i=2,count do swipe('west');dots(i) end
        swipe('west');dots(1)
        for i=count,1,-1 do swipe('east');dots(i) end
    end
    local shared_mode_size
    local function check(page)
        local body=child._added_widgets[1];local texts={};collect(body,texts)
        assert(texts[page[1]],'wrong cycle header '..page[1])
        if reference_fonts then
            individual_metric=texts.Reviews._fs_font_size
            assert(individual_metric>=26,'individual reference font shrank')
            if page[1]=='Meaning Recall' or page[1]=='Contextual Retrieval' then individual_title=texts[page[1]]._fs_font_size end
        end
        if page[1]=='Meaning Recall' or page[1]=='Contextual Retrieval' or page[1]=='Sentence Card' then
            local mode_size=assert(texts[page[1]]._fs_font_size)
            shared_mode_size=shared_mode_size or mode_size
            assert(mode_size==shared_mode_size,'review mode font varies during selector cycle')
        end
        assert(math.abs(assert(findRing(body))._fs_accuracy_fraction-page[2])<1e-9,'wrong cycle accuracy')
        -- Summary column values are distinct widget rows, not global text matches.
        local counts=body[3][4]
        for j=1,3 do
            local row=counts[2*j-1][1]
            assert(row[3].text==tostring(page[j+2]),'wrong count in cycle '..page[1])
        end
        assert(texts['Last review · '..(page[3]+page[4]>0 and os.date('%d/%m/%Y',stamp+(page[3]+page[4])*86400) or 'Never')])
        assert(child==visible and #stack==2 and child.movable[1]==shell and owner.paintTo~=paint)
        assert(shell[1][1][1]==body,'rendered body and dialog handle diverged')
        assert(shell:getSize().w==rect.w and shell:getSize().h==rect.h)
        assert(child._fs_compact_rect==rect and child.movable.dimen.y==rect.y and child.movable.dimen.h==rect.h)
        assert(de.state.sniggered==aggregate and aggregate.total==987 and reads==before+1)
        return body
    end
    for _,page in ipairs(expected) do
        local body=check(page)
        local hit=child._fs_model_hit
        tap(hit.x+hit.w+4,hit.y+math.floor(hit.h/2)) -- status: no action
        tap(hit.x+5,hit.y+hit.h+12) -- metrics: no action
        assert(child._added_widgets[1]==body)
        tap(hit.x+math.floor(hit.w/2),hit.y+math.floor(hit.h/2))
    end
    if comparison then
        local body=child._added_widgets[1];local texts={};collect(body,texts)
        assert(body._fs_review_comparison and texts['Review Comparison'] and texts['Review Comparison'].bold,'missing comparison after last mode')
        assert(not findRing(body) and not texts.Learning and not texts.LEARNING,'individual statistics leaked into comparison')
        if #comparison==4 then
            assert(body._fs_comparison_grid and #body==5,'missing 2x2 grid')
            local function locate(w,field)
                if w[field]~=nil then return w end
                for _,child in ipairs(w) do local found=locate(child,field);if found then return found end end
            end
            for j,entry in ipairs(comparison) do
                local row=body[j<=2 and 3 or 5][1]
                assert(#row==3,'not two columns')
                local tile=row[j%2==1 and 1 or 3]
                local c={};collect(tile,c)
                local key,label,pct,total,streak,mastery=table.unpack(entry)
                assert(tile._fs_comparison_mode==key and c[label], 'wrong grid mode')
                assert(c[tostring(pct)..'%'] and c['Reviews · '..total] and c['Streak · '..streak] and c['Mastery '..mastery..'/5'], 'wrong grid metrics')
                assert(math.abs(assert(locate(tile,'_fs_comparison_fraction'))._fs_comparison_fraction-pct/100)<.006)
                assert(assert(locate(tile,'_fs_comparison_mastery'))._fs_comparison_mastery==mastery)
                local function fit(w)
                    if w.dimen and w[1] and w[1].getSize then
                        local z=w:getSize();local childz=w[1]:getSize()
                        if not w[1]._fs_font_size then assert(childz.w<=z.w and childz.h<=z.h,'grid child clipped') end
                    end
                    for _,ch in ipairs(w) do fit(ch) end
                end
                fit(tile)
                local panel=tile[3]
                local sig={w=tile:getSize().w,h=tile:getSize().h,panel_h=panel:getSize().h,
                    name=c[label]._fs_font_size,pct=c[tostring(pct)..'%']._fs_font_size,metric=c['Reviews · '..total]._fs_font_size,
                    bar=locate(tile,'_fs_comparison_fraction'):getSize().w,blocks=locate(tile,'_fs_comparison_mastery'):getSize().w}
                signatures[key]=sig
                if reference_grid and screen.h>screen.w and reference_grid[key] then
                    for k,v in pairs(reference_grid[key]) do assert(sig[k]==v,'four-mode differs from two-mode reference: '..key..' '..k..' '..tostring(sig[k])..' vs '..tostring(v)) end
                end
            end
            local current=child._fs_compact_rect
            assert(current.w==rect.w and current.h>rect.h,'grid did not grow')
            assert(current.y==math.floor((screen.h-current.h)/2),'grid not centered')
            assert(child.movable.dimen.h==current.h and child.movable.dimen.y==current.y and child.movable.offset.y==0,'native geometry stale')
            assert(current.y>=0 and current.y+current.h<=screen.h,'grid outside display')
            assert(dirty_regions[#dirty_regions].y<=current.y and dirty_regions[#dirty_regions].y+dirty_regions[#dirty_regions].h>=current.y+current.h,'missing expanded redraw')
            -- Tap a point in the new row above the old panel: must not close or advance.
            tap(current.x+20,current.y+current.h-10)
            assert(child._added_widgets[1]==body and visible==child,'enlarged area treated as outside')
        else
        local cols=body[3][1]
        assert(#cols==#comparison*2-1,'unexpected comparison columns')
        assert(body[1][1][1][2]:getSize().h<=body[1]:getSize().h,'oversized comparison title')
        local common_size,common_pct,common_metric
        for j,entry in ipairs(comparison) do
            local col=cols[j*2-1];local c={};collect(col,c)
            local key,label,pct,total,streak,mastery=table.unpack(entry)
            assert(col._fs_comparison_mode==key and c[label], 'wrong comparison order or label')
            if reference_fonts then
                assert(c['Reviews · '..total]._fs_font_size==individual_metric,'comparison metrics differ from reference')
                assert(texts['Review Comparison']._fs_font_size==individual_title,'comparison title differs from reference')
            end
            assert(c[tostring(pct)..'%'] and c[tostring(pct)..'%'].bold,'wrong comparison percentage')
            assert(c['Reviews · '..total] and c['Streak · '..streak] and c['Mastery '..mastery..'/5'],'wrong comparison review metrics')
            local size=assert(c[label]._fs_font_size);common_size=common_size or size
            assert(size==common_size,'comparison column label sizes differ')
            local metrics=col[3][1][1]
            -- Measure actual stacked children instead of merely checking
            -- containment in oversized slots: the previous release passed
            -- containment while crowding the printed rows on Android.
            local ih=metrics:getSize().h
            local roles,ys={},{}
            local y=0
            for _,w in ipairs(metrics) do
                local role=w._fs_comparison_role
                if role then roles[role]=w;ys[role]=y end
                y=y+w:getSize().h
            end
            local bar,blocks=assert(roles.bar,'missing reference layout roles'),assert(roles.blocks)
            local anchors={percent=.06,bar=.26,reviews=.319,divider=.485,streak=.501,mastery=.662,blocks=.835}
            local previous_end=0
            for _,role in ipairs{'percent','bar','reviews','divider','streak','mastery','blocks'} do
                local w=assert(roles[role]);local z=w:getSize()
                assert(math.abs(ys[role]-anchors[role]*ih)<=1,'incorrect reference anchor '..role)
                assert(ys[role]>=previous_end,'overlapping comparison rows')
                previous_end=ys[role]+z.h
            end
            assert(math.abs(bar:getSize().h-.055*ih)<=1 and math.abs(blocks:getSize().h-.085*ih)<=1,'incorrect bar thickness')
            assert(blocks:getSize().w<=math.ceil(.73*ih),'mastery blocks stretched by wide columns')
            assert(ih-previous_end>=math.floor(.07*ih),'insufficient bottom margin')
            for _,role in ipairs{'percent','reviews','streak','mastery'} do
                local w=roles[role];local ink=w[1]:getSize()
                local cap=role=='percent' and .14 or .15
                assert(ink.h<=math.ceil(cap*ih),'oversized comparison ink: '..role)
                local leaf=w[1][1] or w[1]
                if role=='percent' then common_pct=common_pct or leaf._fs_font_size;assert(leaf._fs_font_size==common_pct)
                else common_metric=common_metric or leaf._fs_font_size;assert(leaf._fs_font_size==common_metric,'metric fonts differ') end
            end
            assert(col[1][1]:getSize().h<=col[1]:getSize().h,'oversized mode label')
            assert(math.abs(bar._fs_comparison_fraction-pct/100)<.006 and blocks._fs_comparison_mastery==mastery)
            for _,widget in ipairs{bar,blocks} do
                local z=widget:getSize();local filled=0
                widget:paintTo({paintRect=function(_,x,y,w,h,color)
                    assert(x>=0 and y>=0 and x+w<=z.w and y+h<=z.h and w>0 and h>0,'comparison paint overflow')
                    if color==51 then filled=filled+w*h end
                end},0,0)
                assert((filled>0)==(widget==bar and pct>0 or widget==blocks and mastery>0),'wrong painted progress')
            end
            -- The body uses fixed centers; verify the actual child dimensions
            -- too, rather than allowing them to conceal overlong text.
            local function contained(w)
                if w.dimen and w[1] and w[1].getSize then
                    local childz=w[1]:getSize();local z=w:getSize()
                    if w[1]._fs_font_size and (childz.w>z.w or childz.h>z.h) then
                        local seen=false
                        w:paintTo({colorblitFrom=function(_,_,x,y,_,_,gw,gh)
                            seen=true;assert(x>=0 and y>=0 and x+gw<=z.w and y+gh<=z.h,'comparison ink clips')
                        end},0,0)
                        assert(seen,'unmeasured overflowing comparison text')
                    else
                        assert(childz.w<=z.w and childz.h<=z.h,'comparison center clips child: '..tostring(w[1].text))
                    end
                end
                for _,child in ipairs(w) do contained(child) end
            end
            contained(col)
            signatures[key]={w=col:getSize().w,h=col:getSize().h,panel_h=col[3]:getSize().h,
                name=c[label]._fs_font_size,pct=c[tostring(pct)..'%']._fs_font_size,metric=c['Reviews · '..total]._fs_font_size,
                bar=bar:getSize().w,blocks=blocks:getSize().w}
        end
        end
        assert(child==visible and #stack==2 and child.movable[1]==shell and owner.paintTo~=paint)
        local current=child._fs_compact_rect
        assert(shell[1][1][1]==body and shell:getSize().w==current.w and shell:getSize().h==current.h)
        if #comparison~=4 then assert(current==rect) end
        assert(reads==before+1 and de.state.sniggered==aggregate and aggregate.total==987)
        local hit=child._fs_model_hit
        tap(hit.x+5,hit.y+hit.h+12);assert(child._added_widgets[1]==body,'comparison body tap advanced selector')
        tap(hit.x+hit.w-2,hit.y+math.floor(hit.h/2)) -- full comparison header advances
    end
    check(expected[1]) -- wraps; one page is a no-op
    if comparison and #comparison==4 then
        -- Enter the enlarged page again, then dismiss it directly rather
        -- than going through the smaller page first.
        for _=1,#expected do
            local h=child._fs_model_hit;tap(h.x+5,h.y+5)
        end
        local expanded=child._fs_compact_rect
        assert(child._added_widgets[1]._fs_comparison_grid and expanded.h>rect.h)
        tap(0,0)
        assert(visible==owner and owner.paintTo==paint,'enlarged dismissal failed to restore owner')
        local d=dirty_regions[#dirty_regions]
        assert(d.y<=expanded.y and d.y+d.h>=expanded.y+expanded.h,'close left grid area dirty')
        assert(reads==before+1,'expanded cycle reloaded history')
        menu_ui.setDirty=old_dirty
        return signatures
    end
    local hit=child._fs_model_hit
    local cover={modal=true};stack[#stack+1]=cover;refresh_stack()
    local previous=child._added_widgets[1]
    tap(hit.x+5,hit.y+5);swipe('west');assert(child._added_widgets[1]==previous and visible==cover)
    menu_ui:close(cover);tap(0,0);assert(visible==owner and owner.paintTo==paint)
    tap(hit.x+5,hit.y+5);swipe('east');assert(visible==owner and child._added_widgets[1]==previous)
    menu_ui.setDirty=old_dirty
    return signatures
end
cycleTest({strategy='contextual',mode='contextual'},
    {{'contextual',{false,true}},{'meaning',{true,true,true}},{'sentence',{true,false,false,false}},
     {'unknown',{true}},{'contextual',{false},1},{'meaning',{false},0,1},{'sentence',{true},0,0,1}},
    {{'Contextual Retrieval',.5,1,1,2},{'Meaning Recall',1,3,0,3},{'Sentence Card',.25,1,3,4}},
    {{'meaning','Meaning Recall',100,3,3,3},{'contextual','Contextual Retrieval',50,2,1,1},{'sentence','Sentence Card',25,4,0,0}})
cycleTest({strategy='adaptive',mode='meaning'},{{'contextual',{true}},{'sentence',{false},1}},
    {{'Adaptive',0,0,0,0},{'Contextual Retrieval',1,1,0,1}})
cycleTest('sentence',{{'sentence',{true,true}},{'meaning',{false},0,1}},{{'Sentence Card',1,2,0,2}})
cycleTest({strategy='off',mode='unknown'},{{'unknown',{false,true}},{'meaning',{true}}},
    {{'Original / unknown',.5,1,1,2},{'Meaning Recall',1,1,0,1}})
for _,spec in ipairs{{709,1536,1.5,17,1.5},{600,800,1,21,1},{1080,1920,2,28,3},{600,400,1,25,1},{600,800,1,17,1}} do
    screen.w,screen.h,screen.scale=spec[1],spec[2],spec[3];requires.flipside_ai_batch_typography.SIZE=spec[4];glyph_scale=spec[5]
    cycleTest('contextual',{{'contextual',{false,true}},{'meaning',{true,true}},{'sentence',{false,true,true,true}}},
        {{'Contextual Retrieval',.5,1,1,2},{'Meaning Recall',1,2,0,2},{'Sentence Card',.75,3,1,4}},
        {{'meaning','Meaning Recall',100,2,2,2},{'contextual','Contextual Retrieval',50,2,1,1},{'sentence','Sentence Card',75,4,3,3}})
    local reference_grid=cycleTest('contextual',{{'meaning',{true,true}},{'contextual',{false,true}}},
        {{'Contextual Retrieval',.5,1,1,2},{'Meaning Recall',1,2,0,2}},
        {{'meaning','Meaning Recall',100,2,2,2},{'contextual','Contextual Retrieval',50,2,1,1}})
    cycleTest({strategy='adaptive',mode='contextual'},
        {{'meaning',{true,true}},{'contextual',{false,true}},{'sentence',{false,true,true,true}},
         {'adaptive_meaning',{true}},{'adaptive_contextual',{false,true}}, {'adaptive_meaning',{false},1}},
        {{'Adaptive',2/3,2,1,3},{'Meaning Recall',1,2,0,2},{'Contextual Retrieval',.5,1,1,2},{'Sentence Card',.75,3,1,4}},
        {{'meaning','Meaning Recall',100,2,2,2},{'contextual','Contextual Retrieval',50,2,1,1},{'sentence','Sentence Card',75,4,3,3},{'adaptive','Adaptive',67,3,1,1}},reference_grid)
    cycleTest({strategy='adaptive',mode='sentence'},{{'contextual',{false,false}},{'meaning',{true,true}},{'unknown',{true}},{'sentence',{true},1}},
        {{'Adaptive',0,0,0,0},{'Meaning Recall',1,2,0,2},{'Contextual Retrieval',0,0,2,2}},
        {{'meaning','Meaning Recall',100,2,2,2},{'contextual','Contextual Retrieval',0,2,0,0}})
end
-- Step 3: the production compact modal must always refresh a measured region,
-- restore the exact parent, and consume stale Back/taps without closing others.
do
    screen.w,screen.h,screen.scale=709,1536,1.5;requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
    loadEvents('meaning',{true,true})
    local previous_dirty=menu_ui.setDirty
    local requests={}
    menu_ui.setDirty=function(_,widget,mode,region)
        if type(mode)=='function' then mode,region=mode() end
        if mode then
            assert(mode=='ui' and region and region.w>0 and region.h>0,'compact non-regional refresh')
            assert(region.x>=0 and region.y>=0 and region.x+region.w<=screen.w and region.y+region.h<=screen.h,'compact refresh outside display')
            requests[#requests+1]=region
        end
    end
    local paint=function()end
    local parent={modal=true,paintTo=paint,movable={dimen={x=40,y=400,w=500,h=230}}}
    local function contains(r,t) return r.x<=t.x and r.y<=t.y and r.x+r.w>=t.x+t.w and r.y+r.h>=t.y+t.h end
    for _,way in ipairs{'outside','back','raw'} do
        stack={parent};refresh_stack();requests={}
        local child=assert(openCompact('sniggered',parent,'meaning'))
        local region=assert(requests[#requests]);assert(contains(region,parent.movable.dimen) and contains(region,child._fs_compact_rect))
        local cover={modal=true};stack[#stack+1]=cover;refresh_stack()
        child:onClose();child:onTapClose(nil,{pos={x=0,y=0}})
        assert(visible==cover and #stack==3,'stale compact close affected covering dialog')
        menu_ui:close(cover)
        local rect=child._fs_compact_rect
        child:onSwipeWordStatistics(nil,{direction='east',pos={x=rect.x+10,y=rect.y+10}})
        rect=child._fs_compact_rect
        requests={}
        if way=='outside' then child:onTapClose(nil,{pos={x=0,y=0}})
        elseif way=='back' then child:onClose() else menu_ui:close(child) end
        assert(visible==parent and parent.paintTo==paint and #stack==1)
        assert(#requests==1 and contains(requests[1],parent.movable.dimen) and contains(requests[1],rect),'redundant or incomplete close repaint')
        child:onClose();child:onTapClose(nil,{pos={x=0,y=0}});assert(#requests==1 and visible==parent)
    end
    local original=parent.movable.dimen
    local old_warn=de.warn;local warned=0
    de.warn=function(message) assert(message=="Compact word details cannot fit standard screen envelope");warned=warned+1 end
    for _,bad in ipairs{{},{x=0,y=0,w=0,h=20},{x=-600,y=0,w=20,h=20},{x=screen.w,y=20,w=50,h=30}} do
        parent.movable.dimen=bad;requests={}
        assert(openCompact('sniggered',parent,'meaning')==nil and #requests==0 and visible==parent and parent.paintTo==paint,'unmeasured parent accepted')
    end
    assert(warned==4);de.warn=old_warn
    parent.movable.dimen=original;menu_ui.setDirty=previous_dirty
    print('PASS scoped compact modal: regional open/close, outside/Back/raw, stale covered close, invalid geometry, original paint restoration')
end
screen.w,screen.h,screen.scale=709,1536,1.5;requires.flipside_ai_batch_typography.SIZE=17;glyph_scale=1.5
print('PASS comparison: two and three columns plus expanded centered four-mode 2x2 grid matching two-mode tile sizes/fonts, 0/25/50/75/100%, real review/streak/mastery, scoped layout, full header, one snapshot, wrap and excluded modes')
print('PASS live mode selector: tap and bidirectional swipe, circular wrap, native pager glyphs, no unused modes, no reload/write, unchanged modal, coverage guard')
print('PASS live descriptor headers and presentation-specific accuracy without resizing')
print('PASS compact word bridge: fixed screen envelope independent of parent, larger ring, four actual model scopes, hidden/undone/archive exclusion, 0/83/100%, no word or action, unchanged aggregate, safe footer and restored parent paint')

end
testCompactWordDetails()

-- Real AI header builder: test the live hit range, not a synthetic full-header
-- click. Preserve the original layout, including the wrapped POS/IPA branch.
local af=assert(io.open('ai/definitions/flipside_ai_meaning_cards.lua','rb'));local as=af:read('*a');af:close()
local function ax(a,b)local i=assert(as:find(a,1,true));local j=assert(as:find(b,i+1,true));return as:sub(i,j-1)end
local env_header=setmetatable({M={},V=de.VerticalGroup,H=de.HorizontalGroup,T=de.TextBoxWidget,TW=text,
    VS=de.VerticalSpan,HS=de.HorizontalSpan,Frame=requires['ui/widget/container/framecontainer'],
    Input=requires['ui/widget/container/inputcontainer'],Gesture=requires['ui/gesturerange'],
    BB=de.Blitbuffer,Smooth=requires.flipside_ai_smooth_frame},{__index=_G})
local header=assert(load(ax('local function text(', 'local function icon(')..ax('local function headerScale(', 'function M.build(')..'return M.header','AI word hit geometry','t',env_header))()
local function measurePaint(w,x,y)
    local z=w:getSize();w.dimen=requires['ui/geometry']:new{x=x,y=y,w=z.w,h=z.h}
    if #w==0 then return end
    if w._offsets then
        for i,c in ipairs(w) do
            local p=w._offsets[i];measurePaint(c,x+p.x,y+p.y)
        end
    else
        local pad=(w.padding or 0)+(w.bordersize or 0)
        for _,c in ipairs(w) do measurePaint(c,x+pad,y+pad) end
    end
end
local function findText(w,label)
    if w.text==label then return w end
    for _,c in ipairs(w) do local a=findText(c,label);if a then return a end end
end
local data={word='sniggered',pos='verb',sections={{label='Pronunciation',text='/snɪgəd/'}}}
glyph_scale=1
for _,width in ipairs{600,235} do
    local words,toggles,gears=0,0,0
    local gear=class(function()return {w=35,h=25}end):new{callback=function()gears=gears+1 end}
    local function px(n)return n end
    local old=header(data,width,21,function(n)return n end,px,gear,function()end)
    local h=header(data,width,21,function(n)return n end,px,gear,function()toggles=toggles+1 end,function()words=words+1 end)
    assert(old:getSize().w==h:getSize().w and old:getSize().h==h:getSize().h,'header changed dimensions')
    measurePaint(h,100,200)
    local hit=h[1];assert(hit._fs_meaning_header_tap)
    local word=assert(findText(h,'sniggered')).dimen
    local pos=assert(findText(h,'verb')).dimen
    local ipa=assert(findText(h,'/snɪgəd/')).dimen
    local function touch(r)return hit:onTapAIMeaningCard(nil,{pos={x=r.x+1,y=r.y+1}})end
    assert(touch(word) and words==1 and toggles==0)
    assert(touch(pos) and touch(ipa) and words==1 and toggles==2)
    local r=hit.ges_events.TapAIMeaningCard[1].range()
    assert(gear.dimen.x>=r.x+r.w,'gear overlaps header tap area')
    gear.callback();assert(gears==1 and words==1 and toggles==2)
    local h2=header(data,width,21,function(n)return n end,px,gear,nil,function()words=words+1 end)
    measurePaint(h2,100,200);hit=h2[1]
    assert(not touch(assert(findText(h2,'verb')).dimen) and words==1)
    assert(touch(assert(findText(h2,'sniggered')).dimen) and words==2)
end
print('PASS actual AI headword tap: word only, POS and IPA preserve disclosure, gear separate, wrapped header and no-disclosure case')

-- Verify the actual Flashcards adapter passes a live presentation provider,
-- rather than guessing the global preference (Adaptive can change per card).
local ff=assert(io.open('lib/cards/flipside_flashcards.lua','rb'));local fs=ff:read('*a');ff:close()
local start=assert(fs:find('function Flashcards:showCardMeanings(',1,true))
local stop=assert(fs:find('\nend\n',start,true))+4
local current={word='sniggered'};local provider
local flash_env=setmetatable({Flashcards={},UIManager={isWidgetShown=function()return true end},
    require=function(name)
        assert(name=='flipside_meanings_popup')
        return {open=function(_,word,_,_,_,_,_,_,_,_,getMode)
            assert(word==current.word and type(getMode)=='function');provider=getMode;return true
        end}
    end},{__index=_G})
assert(load(fs:sub(start,stop),'actual Flashcards adapter','t',flash_env))()
-- Run the actual preference and phase resolver, including per-word overrides.
flash_env.DUAL_STRATEGIES={off=true,adaptive=true,meaning=true,contextual=true,sentence=true}
flash_env.makeContextCloze=function(card)return card.context end
local history={meaning_streak=0,meaning_since_context=0}
flash_env.dualEntryFor=function()return history end
flash_env.adaptiveMeaningTarget=function()return 2 end
for _,name in ipairs{'_strategyForCard','_prepareDualCard','_resetDualCard'} do
    local a=assert(fs:find('function Flashcards:'..name..'(',1,true))
    local b=assert(fs:find('\nend\n',a,true))+4
    assert(load(fs:sub(a,b),'actual '..name,'t',flash_env))()
end
local other={word='other',context=true}
current.context=true
local owner=setmetatable({state='card',cards={current,other},idx=1,dual_strategy='adaptive',card_modes={},sentence_card_modes={}}, {__index=flash_env.Flashcards})
assert(owner:showCardMeanings(current,{get=function()return true end}))
local function check(strategy,mode)
    local result=assert(provider());assert(result.strategy==strategy and result.mode==mode)
end
local function prepare(card)owner:_resetDualCard();owner:_prepareDualCard(card or current) end
assert(provider()==nil,'unprepared card must not acquire invented label')
prepare();check('adaptive','meaning')
history.meaning_streak=2;history.meaning_since_context=2
prepare();check('adaptive','contextual');owner.dual_phase='revealed';check('adaptive','contextual')
for strategy,mode in pairs{meaning='meaning',contextual='contextual',sentence='sentence'} do
    owner.card_modes[current.word]=strategy;prepare();check(strategy,mode)
end
owner.card_modes[current.word]='contextual';current.context=false;prepare();check('contextual','meaning')
current.context=true;owner.dual_strategy='sentence';prepare();check('sentence','sentence')
owner.sentence_card_modes[current.word]='meaning';prepare();check('meaning','meaning')
owner.dual_strategy='off';owner.card_modes={};prepare();check('off','unknown')
owner.idx=2;prepare(other);assert(provider()==nil,'stale viewer must not show another card mode')
owner.idx=1;assert(provider()==nil,'stale phase must not be reused')
local mf=assert(io.open('lib/dictionary/flipside_meanings_popup.lua','rb'));local ms=mf:read('*a');mf:close()
assert(ms:find('local review_model=review_model_provider and review_model_provider()',1,true))
assert(ms:find('if not review_model then return end',1,true))
assert(ms:find('pcall(bridge.showCompactWordDetails,word,dialog,review_model)',1,true))
assert(ms:find('dialog._fs_word_statistics_frame=framed_safe',1,true))
assert(ms:find('onStepCard,interior_provider,prompt_overlay,review_model_provider)',1,true))
print('PASS actual flashcard adapter: live per-word overrides, Adaptive phase, missing context, Off, stale card guard and viewer propagation')

-- Stage 4.5.93: exercise the actual common render callback and all three
-- production header construction paths, not a second statistics renderer.
do
    local function mx(a,b)
        local i=assert(ms:find(a,1,true),a)
        local j=assert(ms:find(b,i+1,true),b)
        return ms:sub(i,j-1)
    end
    local shared=mx('        local dialog, toggleCardDetails','        local gear=Button:new{')
    local builders={
        ai=mx('            ai_header=AICards.header(AICards.data(row,word)', '            local available=ai_safe')..'return ai_header',
        dictionary=mx('            ai_header=AICards.header({word=word,sections={}}','            local badge_face=')..'return ai_header',
        manual=mx('        local header=ai_header','        -- The AI disclosure row')..'return header',
    }
    local cards=env_header.M
    cards.data=function()return {word='ANYONE',sections={}} end
    local function build(source,reader,width)
        local parent,child={},{}
        local state={popup=parent}
        local model={strategy='adaptive',mode='contextual'}
        local top,shown,opens,gear_calls=parent,true,0,0
        local actual_word='anyone'
        local gear=class(function()return {w=35,h=25}end):new{callback=function()gear_calls=gear_calls+1 end}
        local bridge={showCompactWordDetails=function(word,owner,mode)
            assert(word==actual_word and owner==parent and mode==model,'wrong stored word, owner or live model')
            opens=opens+1;top=child;return child
        end}
        local e=setmetatable({state=state,word=actual_word,AICards=cards,row={},
            ai_data=source=='ai' and {} or nil,dictionary_number=source=='dictionary' and 1 or nil,
            gear=gear,text_w=width,inner_w=width,ai_size=21,scale=function(n)return n end,
            aiFace=function(n)return n end,face=function(_,n)return n end,
            store={getPopupFontSize=function()return 21 end},TextWidget=text,
            HorizontalGroup=de.HorizontalGroup,HorizontalSpan=de.HorizontalSpan,
            prompt_overlay=not reader and function()end or nil,
            review_model_provider=not reader and function()return model end or nil,
            UIManager={isWidgetShown=function(_,w)return shown and w==parent end},
            require=function(n)assert(n=='flipside_popup_dismiss');return {isTop=function(_,w)return top==w end}end,
            package={loaded={flipside_learning_audit_bridge=bridge}},
        },{__index=_G})
        local h=assert(load(shared..'dialog=state.popup\n'..builders[source],source..' real header','t',e))()
        measurePaint(h,100,200)
        local function dispatch(p,kind)
            local function visit(w)
                local ranges=w.ges_events and w.ges_events.TapAIMeaningCard
                if ranges then
                    for _,r in ipairs(ranges) do
                        if r:match{ges=kind or 'tap',pos=p} and w:onTapAIMeaningCard(nil,{pos=p}) then return true end
                    end
                end
                for _,c in ipairs(w) do if visit(c) then return true end end
                return false
            end
            return visit(h)
        end
        local r=assert(findText(h,source=='ai' and 'ANYONE' or actual_word)).dimen
        local pos={x=r.x+1,y=r.y+1}
        local function count()return opens end
        if reader then
            assert(not dispatch(pos) and opens==0 and state.word_stats==nil,'reader acquired review action')
        else
            assert(not dispatch({x=r.x+r.w+1,y=r.y+1}) and opens==0,'whitespace opened statistics')
            assert(not dispatch({x=gear.dimen.x+1,y=gear.dimen.y+1}) and opens==0,'gear opened statistics')
            gear.callback();assert(gear_calls==1)
            assert(not dispatch(pos,'swipe') and opens==0,'swipe opened statistics')
            assert(dispatch(pos) and opens==1 and state.word_stats==child,source..' headword failed')
            dispatch(pos);assert(opens==1,'duplicate child')
            top=parent;state.word_stats=nil;state.closed=true;dispatch(pos);assert(opens==1);state.closed=false
            state.dialog={};dispatch(pos);assert(opens==1);state.dialog=nil
            state.popup={};dispatch(pos);assert(opens==1);state.popup=parent
            shown=false;dispatch(pos);assert(opens==1);shown=true
            model=nil;dispatch(pos);assert(opens==1)
            model={strategy='sentence',mode='sentence'};dispatch(pos);assert(opens==2 and state.word_stats==child,'live model not used')
        end
        return h:getSize(),r,count()
    end
    for _,source in ipairs{'ai','dictionary','manual'} do
        for _,width in ipairs{235,600} do
            local z,r=build(source,false,width)
            local old,original=build(source,true,width)
            assert(z.w==old.w and z.h==old.h,'header size changed: '..source)
            assert(r.x==original.x and r.y==original.y and r.w==original.w and r.h==original.h,'headword moved: '..source)
        end
    end
    print('PASS shared saved-meaning callback: three actual headers, two widths, unchanged word/layout geometry, reader isolation, word-only taps and live owner/model guards')
end

-- Exercise real meaning viewer guard callbacks, not just header geometry.
do
    local function mx(a,b)
        local i=assert(ms:find(a,1,true),a);local j=assert(ms:find(b,i+1,true),b);return ms:sub(i,j-1)
    end
    local shared=mx('        local dialog, toggleCardDetails','        if framed_safe and frame_alternatives and ai_data then')
    local gestures=mx('        dialog.ges_events.SwipeMeaning=','        state.popup=dialog')
    for _,source in ipairs{'ai','dictionary','manual'} do
        local parent={ges_events={},movable={dimen={x=40,y=200,w=500,h=250}}}
        local state={popup=parent}
        local shown={[parent]=true};local top=parent
        local opened,options_calls,navigated,finished,back_calls,tap_calls=0,0,0,0,0,0
        parent.onClose=function()back_calls=back_calls+1;return true end
        parent.onTapClose=function()tap_calls=tap_calls+1;return true end
        local bridge,api={},nil
        local ui={isWidgetShown=function(_,w)return shown[w] end,setDirty=function()end}
        function ui:close(w) if shown[w] then if w.onCloseWidget then w:onCloseWidget() end;shown[w]=nil;top=parent end end
        local function blocked()
            api.word();api.gear.callback();parent:onSwipeMeaning(nil,{direction='west',pos={x=60,y=230}})
            parent:onClose();parent:onTapClose(nil,{pos={x=0,y=0}})
            assert(options_calls==0 and navigated==0 and finished==0 and back_calls==0 and tap_calls==0,'input leaked to retained '..source)
        end
        bridge.showCompactWordDetails=function()
            opened=opened+1
            blocked() -- reentrant events BEFORE the child reaches the stack
            local child={};shown[child]=true;top=child
            return child
        end
        local e=setmetatable({state=state,word='anyone',prompt_overlay=function()end,
            review_model_provider=function()return {strategy='meaning',mode='meaning'}end,
            Button={new=function(_,o)return o end},Screen=screen,UIManager=ui,
            GestureRange=requires['ui/gesturerange'],Geom=requires['ui/geometry'],sw=screen.w,sh=screen.h,
            body={},options=function()options_calls=options_calls+1 end,
            navigate=function()navigated=navigated+1 end,finish=function()finished=finished+1 end,
            package={loaded={flipside_learning_audit_bridge=bridge}},
            require=function(n)assert(n=='flipside_popup_dismiss');return {isTop=function(_,w)return w==top end,
                outside=policy.outside,mark=policy.mark,dismiss=function(_,_,f)f();return true end} end,
        },{__index=_G})
        api=assert(load(shared..'dialog=state.popup\n'..gestures..'return {word=wordTap,gear=gear}',source..' retained gestures','t',e))()
        api.word();local child=assert(state.word_stats);assert(opened==1)
        blocked();assert(opened==1)
        ui:close(child);assert(state.word_stats==nil,'closed child retained')
        api.gear.callback();parent:onSwipeMeaning(nil,{direction='west',pos={x=60,y=230}})
        parent:onClose();parent:onTapClose(nil,{pos={x=60,y=230}})
        assert(options_calls==1 and navigated==1 and back_calls==1 and tap_calls==1)
        options_calls,navigated,back_calls,tap_calls=0,0,0,0
        api.word();assert(opened==2 and state.word_stats~=child,'cannot reopen after close')
        ui:close(state.word_stats)
        bridge.showCompactWordDetails=function()error('synthetic failure')end
        assert(not pcall(api.word));assert(not state.word_stats_opening,'failed open left input blocked')
        api.gear.callback();assert(options_calls==1)
    end
    print('PASS retained meaning guards: all three sources, reentrant opening, child tap/swipe/gear/Back isolation, native close, reopen and failure release')
end

-- Production dashboard must not contain the temporary physical-test fixtures.
assert(not dashboard_source:find("cardStatusExamples",1,true))
assert(not dashboard_source:find("CARD STATUS · TEST",1,true))
print("PASS production Card Status: no temporary fixture injection")

-- Step 4: join actual template decorators, actual headword construction and
-- callbacks, and the production compact statistics bridge in one host fixture.
-- Fonts, native layout/paint and EPDC remain doubles, not hardware tests.
;(function()
    local function mx(a,b)
        local i=assert(ms:find(a,1,true),a);local j=assert(ms:find(b,i+1,true),b);return ms:sub(i,j-1)
    end
    local shared=mx('        local dialog, toggleCardDetails','        local gear=Button:new{')
    local builders={
        ai=mx('            ai_header=AICards.header(AICards.data(row,word)', '            local available=ai_safe')..'return ai_header',
        dictionary=mx('            ai_header=AICards.header({word=word,sections={}}','            local badge_face=')..'return ai_header',
        manual=mx('        local header=ai_header','        -- The AI disclosure row')..'return header',
    }
    local styles={}
    for _,name in ipairs{'circuit','classic','angular'} do
        styles[name]=assert(loadfile('lib/cards/flipside_card_style_'..name..'.lua','t',setmetatable({require=function(n)
            if n=='lib.cards.flipside_card_buttons' then return {} end
            return assert(requires[n],n)
        end},{__index=_G})))()
    end
    local function contains(r,t)
        return r.x<=t.x and r.y<=t.y and r.x+r.w>=t.x+t.w and r.y+r.h>=t.y+t.h
    end
    local function dispatch(w,p,kind)
        local ranges=w.ges_events and w.ges_events.TapAIMeaningCard
        if ranges then for _,r in ipairs(ranges) do
            if r:match{ges=kind or 'tap',pos=p} and w:onTapAIMeaningCard(nil,{pos=p}) then return true end
        end end
        for _,c in ipairs(w) do if dispatch(c,p,kind) then return true end end
        return false
    end
    local previous_dirty,previous_collect=menu_ui.setDirty,de.syncCollect
    local previous_w,previous_h,previous_scale,previous_glyph=screen.w,screen.h,screen.scale,glyph_scale
    local previous_font=requires.flipside_ai_batch_typography.SIZE
    local previous_data=env_header.M.data
    local previous_api=de.package.loaded.flipside_flashcards_menu_api
    local previous_getw,previous_geth=screen.getWidth,screen.getHeight
    function screen:getWidth()return self.w end
    function screen:getHeight()return self.h end
    local actual_bridge=assert(de.auditBridge.showCompactWordDetails)
    local count,expanded_count=0,0
    -- Routine run covers every template/source/mode/history combination,
    -- rotating display and font profiles. Opt in to the full Cartesian run.
    local exhaustive=os.getenv("FLIPSIDE_EXHAUSTIVE_MEANINGS")=="1"
    local modes={
        {'meaning','meaning','Meaning Recall','meaning'},
        {'contextual','contextual','Contextual Retrieval','contextual'},
        {'sentence','sentence','Sentence Card','sentence'},
        {'adaptive','meaning','Adaptive','adaptive_meaning'},
        {'adaptive','contextual','Adaptive','adaptive_contextual'},
        {'off','unknown','Original / unknown','unknown'},
    }
    local profiles={{709,1536,1.5,1.5},{1080,1920,2,2},{800,600,1,1}}
    for pi,p in ipairs(profiles) do
      screen.w,screen.h,screen.scale,glyph_scale=p[1],p[2],p[3],p[4]
      local top,bottom=math.floor(screen.h*.12),math.floor(screen.h*.88)
      de.package.loaded.flipside_flashcards_menu_api={getMenuSafeBounds=function()return {y=top,h=bottom-top}end}
      local signatures={}
      for si,name in ipairs{'default','circuit','classic','angular'} do
        local center={paintTo=function()end}
        local center_h=bottom-top
        local progress=text:new{text='1 / 5',face=17*glyph_scale,padding=0}
        if styles[name] then
            styles[name].decorateCenter(center,screen.w,center_h,screen:scaleBySize(25),math.floor(center_h*.4),progress,true)
            assert(center._flipside_meaning_safe,'template did not create safe envelope: '..name)
        end
        local safe=center._flipside_meaning_safe
        if safe then safe={x=safe.x,y=safe.y+top,w=safe.w,h=safe.h}
        else safe={x=math.floor(screen.w*.05),y=top,w=math.floor(screen.w*.90),h=center_h} end
        assert(contains({x=0,y=top,w=screen.w,h=center_h},safe))
        for fi,size in ipairs{16,21,30} do
          requires.flipside_ai_batch_typography.SIZE=size
          for ti,source in ipairs{'ai','dictionary','manual'} do
            for mi,m in ipairs(modes) do
              for hi,scenario in ipairs{'empty','wrong','mixed'} do
                if exhaustive or (pi==(si+ti+mi+hi)%3+1 and fi==(2*si+ti+mi+2*hi)%3+1) then
                local context=table.concat({p[1],p[2],name,size,source,m[1],m[2],scenario},'/')
                local function verify(ok,msg)assert(ok,context..': '..msg)end
                local model={strategy=m[1],mode=m[2]}
                local word='sniggered'
                local events={}
                local function add(mode,got,i,hidden)
                    events[#events+1]={review_mode=mode,got=got and 1 or 0,review_time=1796428800+i*86400,hidden=hidden or 0,undone=0,archived=0}
                end
                if scenario=='wrong' then add(m[4],false,1)
                elseif scenario=='mixed' then
                    for _,mode in ipairs{'meaning','contextual','sentence','adaptive_meaning'} do
                        if m[1]=='adaptive' and mode=='adaptive_meaning' then mode=m[4] end
                        add(mode,false,1);add(mode,true,2);add(mode,true,3);add(mode,true,4)
                    end
                    if m[1]=='off' then add('unknown',false,1);add('unknown',true,2);add('unknown',true,3);add('unknown',true,4) end
                end
                add(m[4],true,9,1) -- hidden review must never count
                local reads,opens,gear_calls=0,0,0
                de.syncCollect=function(w,strict)verify(w==word and strict,'wrong history request');reads=reads+1;return events end
                local width=math.min(safe.w,screen:scaleBySize(650))
                local height=math.min(safe.h,screen:scaleBySize(scenario=='mixed' and 300 or 130))
                local rect={x=safe.x+math.floor((safe.w-width)/2),y=safe.y+math.floor((safe.h-height)/2),w=width,h=height}
                local paint=function()end
                local parent={modal=true,paintTo=paint,movable={dimen=rect},
                    _fs_word_statistics_frame=name~="default" and safe or nil}
                local state={popup=parent}
                local requests={}
                menu_ui.setDirty=function(_,_,mode,r)
                    if type(mode)=='function' then mode,r=mode() end
                    if mode then verify(mode=='ui' and r and r.w>0 and r.h>0,'non-regional refresh');verify(contains({x=0,y=0,w=screen.w,h=screen.h},r),'refresh exceeds screen');requests[#requests+1]=r end
                end
                stack={parent};refresh_stack()
                local gear=class(function()return {w=screen:scaleBySize(35),h=screen:scaleBySize(25)}end):new{callback=function()gear_calls=gear_calls+1 end}
                local cards=env_header.M
                cards.data=function()return {word=word,sections={}} end
                local fontFace=function(n)return n*glyph_scale end
                local inner_w=width-2*screen:scaleBySize(14)
                local bridge={showCompactWordDetails=function(w,o,mode)
                    verify(w==word and o==parent and mode==model,'wrong callback arguments');opens=opens+1
                    return actual_bridge(w,o,mode)
                end}
                local e=setmetatable({state=state,word=word,AICards=cards,row={},ai_data=source=='ai' and {} or nil,
                    dictionary_number=source=='dictionary' and 1 or nil,gear=gear,inner_w=inner_w,text_w=inner_w-screen:scaleBySize(12),
                    ai_size=size,scale=function(n)return screen:scaleBySize(n) end,aiFace=fontFace,face=function(_,n)return fontFace(n)end,
                    store={getPopupFontSize=function()return size end},TextWidget=text,HorizontalGroup=de.HorizontalGroup,HorizontalSpan=de.HorizontalSpan,
                    prompt_overlay=function()end,review_model_provider=function()return model end,UIManager=menu_ui,
                    require=function(n)assert(n=='flipside_popup_dismiss');return policy end,package={loaded={flipside_learning_audit_bridge=bridge}},
                },{__index=_G})
                local header_widget=assert(load(shared..'dialog=state.popup\n'..builders[source],context,'t',e))()
                measurePaint(header_widget,rect.x+screen:scaleBySize(10),rect.y+screen:scaleBySize(8))
                local wr=assert(findText(header_widget,word)).dimen
                verify(contains(rect,wr) and contains(rect,gear.dimen),'header hit targets exceed meaning envelope')
                local pos={x=wr.x+1,y=wr.y+1}
                verify(not dispatch(header_widget,pos,'swipe') and opens==0,'swipe opened graph')
                verify(not dispatch(header_widget,{x=gear.dimen.x+1,y=gear.dimen.y+1}) and opens==0,'gear opened graph')
                gear.callback();verify(gear_calls==1,'gear callback lost')
                verify(dispatch(header_widget,pos) and opens==1 and reads==1,'headword did not open real graph')
                local child=state.word_stats;verify(child and visible==child and #stack==2,'graph missing')
                local body=child._added_widgets[1];local labels={};collect(body,labels)
                verify(labels[m[3]]~=nil,'wrong model label')
                local fraction=assert(findRing(body))._fs_accuracy_fraction
                verify(math.abs(fraction-(scenario=='mixed' and .75 or 0))<1e-9,'wrong accuracy')
                verify(labels[scenario=='mixed' and '75%' or scenario=='wrong' and '0%' or 'N/A']~=nil,'wrong empty/result display')
                verify(parent.paintTo~=paint,'meaning painter not concealed')
                local cr=child._fs_compact_rect
                local key=table.concat({name,size,m[3],scenario},'/')
                local sig=table.concat({cr.x,cr.y,cr.w,cr.h},'/')
                verify(not signatures[key] or signatures[key]==sig,'graph dimensions depend on meaning source');signatures[key]=sig
                local function checkGeometry(r)
                    local envelope=name~="default" and safe or {x=0,y=0,w=screen.w,h=screen.h}
                    verify(contains(envelope,r),'statistics outside safe envelope')
                    verify(math.abs(r.x+r.w/2-(envelope.x+envelope.w/2))<=.5,'statistics not horizontally centered')
                    verify(math.abs(r.y+r.h/2-(envelope.y+envelope.h/2))<=.5,'statistics not vertically centered')
                    verify(child.movable.dimen.x==r.x and child.movable.dimen.y==r.y and child.movable[1]:getSize().h==r.h,'native shell geometry stale')
                end
                checkGeometry(cr)
                dispatch(header_widget,pos);verify(opens==1 and reads==1,'duplicate graph')
                if scenario=='mixed' then
                    child:onSwipeWordStatistics(nil,{direction='east',pos={x=cr.x+5,y=cr.y+5}})
                    verify(child._added_widgets[1]._fs_comparison_grid,'wrap did not reach four-mode comparison')
                    cr=child._fs_compact_rect;checkGeometry(cr);expanded_count=expanded_count+1
                    verify(reads==1,'comparison reread history')
                end
                requests={}
                child:onTapClose(nil,{pos={x=0,y=0}})
                verify(visible==parent and #stack==1 and parent.paintTo==paint and state.word_stats==nil,'parent not restored')
                verify(#requests==1 and contains(requests[1],rect) and contains(requests[1],cr),'close refresh missing window region')
                count=count+1
                end
              end
            end
          end
        end
      end
    end
    screen.w,screen.h,screen.scale,glyph_scale=previous_w,previous_h,previous_scale,previous_glyph
    screen.getWidth,screen.getHeight=previous_getw,previous_geth
    requires.flipside_ai_batch_typography.SIZE=previous_font
    env_header.M.data=previous_data;de.package.loaded.flipside_flashcards_menu_api=previous_api
    menu_ui.setDirty,de.syncCollect=previous_dirty,previous_collect
    assert(count==(exhaustive and 1944 or 216) and expanded_count==(exhaustive and 648 or 72))
    print('PASS saved-meaning compatibility matrix: '..count..' combined host cases, '..expanded_count..' four-mode comparison wraps; 3 actual frame decorators plus Default envelope, 3 measured source headers, 3 display profiles, 3 fonts, 6 mode descriptors, 3 histories; frame-contained centered graph, regional close and retained parent')
end)()
