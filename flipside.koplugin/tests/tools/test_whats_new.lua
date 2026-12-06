-- Run from the plugin root using texlua. Isolated settings and native-shaped UI doubles.
local M=dofile('lib/ui/flipside_whats_new.lua')
local disk={}
local function settings()
    local data={};for k,v in pairs(disk) do data[k]=v end
    return {readSetting=function(self,k) return data[k] end,
        saveSetting=function(self,k,v) data[k]=v end,
        delSetting=function(self,k) data[k]=nil end,
        flush=function(self) if self.fail then return false end;disk={};for k,v in pairs(data) do disk[k]=v end end}
end
local s=settings()
local initial=M.pending(s);assert(#initial==1 and initial[1].id==77 and initial[1].version=='2.1.0')
local text=M.body(initial)
local last=0
for _,heading in ipairs({'New features','Improvements','Interface','Performance & stability','Bug fixes','Compatibility'}) do
    local at=assert(text:find('\n\n'..heading..'\n',1,true));assert(at>last);last=at
end
for _,title in ipairs({'Word statistics','All-new Statistics','Longer review history','Card Status and word lists','Missing reviews and calendar dates','CRAM progress after sync','Bookshelf notification conflict'}) do
    assert(text:find(title,1,true),title)
end
for _,title in ipairs({'Stage','Statistics navigation crash','Full-screen button','Aligned update notes','Expandable update notes','TEST'}) do
    assert(not text:find(title,1,true),title)
end
assert(not text:find('Opening Learning Analysis',1,true))
local details={}
for _,group in ipairs(M.groups(initial)) do
    for _,item in ipairs(group.items) do
        details[#details+1]=item.text
        for _,step in ipairs(item.steps or {}) do details[#details+1]=step end
    end
end
local full_text=table.concat(details,'\n')
assert(full_text:find('When syncing review history',1,true))
assert(full_text:find('Tap Sync now on the first device',1,true))
assert(not full_text:find('run Sync All',1,true))
assert(full_text:find('Only modes with recorded answers',1,true))
assert(full_text:find('Testing on real devices is still needed',1,true))
print('PASS consolidated public notes, priority, no development-only fixes')
local future={{id=60,version='2.0.0',sections={features={'old feature'}}},
    {id=62,version='2.0.1',sections={fixes={'new fix'}}},
    {id=61,version='2.0.0',sections={features={'another feature'}}}}
assert(#M.pending(s,future)==3 and M.pending(s,future)[3].id==62)
local body=M.body(M.pending(s,future));assert(body:find('another feature',1,true)<body:find('new fix',1,true))
assert(M.acknowledge(s,60));s=settings();assert(#M.pending(s,future)==2 and M.pending(s,future)[1].id==61)
assert(M.acknowledge(s,62));assert(not M.pending(settings(),future))
assert(M.acknowledge(s,60));assert(not M.pending(settings(),future))
print('PASS persistence, skipped updates, same public version, rollback and monotonic acknowledgement')
for _,id in ipairs({62,64,76}) do
    assert(M.acknowledge(s,id));s=settings()
    local pending=M.pending(s);assert(#pending==1 and pending[1].id==77)
    assert(M.displayReleases(pending)==pending)
end
assert(M.acknowledge(s,77));assert(not M.pending(settings()))
local next_release={{id=77,version='2.0.0',sections={features={'old'}}},{id=78,version='2.0.0',sections={fixes={'next fix'}}}}
assert(#M.pending(settings(),next_release)==1 and M.pending(settings(),next_release)[1].id==78)
local preview={{id=78,version='2.0.0',preview_full_notes=true,sections={fixes={'preview fix'}}}}
assert(#M.displayReleases(preview,next_release)==2)
print('PASS new notice after old acknowledgement; future notices unread-only')
disk={};s=settings();s.fail=true;assert(not M.acknowledge(s,60));assert(M.pending(s) and M.pending(settings()));s.fail=false
print('PASS failed write leaves notice visible')
local owner,parent={},{}
owner._fs_floating_menu=parent
local stack={owner,parent}; local shown, ticks, reopen=0,{},0
local UI={}
function UI:isWidgetShown(w) for _,item in ipairs(stack) do if item==w then return true end end return false end
function UI:show(w) stack[#stack+1]=w;shown=shown+1 end
function UI:close(w) for i=#stack,1,-1 do if stack[i]==w then table.remove(stack,i);break end end;if w==parent then owner._fs_floating_menu=nil end end
function UI:nextTick(cb) ticks[#ticks+1]=cb end
function owner:showMenu() reopen=reopen+1;assert(not M.pending(s));assert(not self._fs_floating_menu);end
local Device={screen={getWidth=function() return 709 end,getHeight=function() return 1468 end,scaleBySize=function(_,n)return n end}}
package.loaded['ui/uimanager']=UI;package.loaded['device']=Device
local function outside(p,r)return p.x and p.y and r.x and r.y and r.w and r.h and (p.x<r.x or p.y<r.y or p.x>=r.x+r.w or p.y>=r.y+r.h) end
package.loaded.flipside_popup_dismiss={isTop=function(_,w) return stack[#stack]==w end,outside=outside,
    mark=function(w,cb)w.dismiss=cb end,dismiss=function(_,w,cb)cb();return true end}
local before=0
package.loaded.flipside_floating_review_menu={beforeChild=function(w) assert(w==owner);before=before+1 end}
package.loaded.flipside_ai_batch_typography={SIZE=20,face=function(n)return {size=n}end}
package.loaded['lib.core.flipside_loader']={root=function()return './'end}
package.loaded['ffi/blitbuffer']={Color8=function(n)return n end,COLOR_WHITE=255,COLOR_BLACK=0}
package.loaded.flipside_ai_smooth_frame={attach=function(w)return w end}
package.loaded['ui/geometry']={new=function(_,o)return o end}
package.loaded['ui/gesturerange']={new=function(_,o)return o end}
local freed=0
local function class(kind)
    return {new=function(_,o)
        o.kind=kind
        function o:getSize()
            if kind=='text' then
                local lines,capacity=0,math.max(1,math.floor(self.width/(self.face.size*.5)))
                for line in (self.text..'\n'):gmatch('(.-)\n') do
                    lines=lines+math.max(1,math.ceil(#line/capacity))
                end
                return {w=self.width,h=lines*math.ceil(self.face.size*1.3)}
            end
            if kind=='vs' then return {w=0,h=self.width} end
            if kind=='hs' then return {w=self.width,h=0} end
            if kind=='icon' then return {w=self.width,h=self.height} end
            if self.dimen and (kind=='center' or kind=='scroll' or kind=='line') then return self.dimen end
            if kind=='frame' then local z=self[1]:getSize();local d=2*((self.padding or 0)+(self.bordersize or 0));return {w=z.w+d,h=z.h+d} end
            if kind=='input' then return self[1]:getSize() end
            local w,h=0,0
            for _,c in ipairs(self) do local z=c:getSize();if kind=='h' then w=w+z.w;h=math.max(h,z.h) else w=math.max(w,z.w);h=h+z.h end end
            return {w=w,h=h}
        end
        function o:resetLayout() end
        function o:free() assert(not self.freed);self.freed=true;freed=freed+1;for _,c in ipairs(self)do c:free()end end
        function o:getScrolledOffset()return {x=0,y=self.off or 0}end
        function o:setScrolledOffset(p)self.off=p.y end
        function o:paintTo(_,x,y)
            local z=self:getSize();if kind~="center" then self.dimen={x=x,y=y,w=z.w,h=z.h} end
            if kind=='frame' then local d=(self.padding or 0)+(self.bordersize or 0);self[1]:paintTo(nil,x+d,y+d)
            elseif kind=='center' then local c=self[1];local t=c:getSize();c:paintTo(nil,x+math.floor((z.w-t.w)/2),y+math.floor((z.h-t.h)/2))
            elseif kind=='scroll' then self[1]:paintTo(nil,x,y-(self.off or 0))
            elseif kind=='v' or kind=='h' or kind=='input' then
                for _,c in ipairs(self) do local t=c:getSize();c:paintTo(nil,x+(kind=='v' and self.align=='center' and math.floor((z.w-t.w)/2) or 0),y);if kind=='h' then x=x+t.w else y=y+t.h end end
            end
        end
        return o
    end}
end
for path,kind in pairs({['container/inputcontainer']='input',['container/framecontainer']='frame',['container/centercontainer']='center',
    horizontalgroup='h',verticalgroup='v',horizontalspan='hs',verticalspan='vs',textboxwidget='text',iconwidget='icon',linewidget='line',
    ['container/scrollablecontainer']='scroll'}) do package.loaded['ui/widget/'..path]=class(kind) end
function UI:setDirty() end
local function paint(w)w:paintTo(nil,0,0)end
local function tap(w,x,y) return w:onTapNews(nil,{pos={x=x,y=y}}) end
local function tick() local cb=table.remove(ticks,1);assert(cb);cb() end
local function findText(w,txt)
    if w.text==txt then return w end
    for _,c in ipairs(w) do local a=findText(c,txt);if a then return a end end
end
local function tapText(w,txt)
    local a=assert(findText(w,txt),txt);local d=a.dimen;return tap(w,d.x+1,d.y+1)
end
local function findIcon(w,name)
    if w.file and w.file:find('/'..name..'.svg',1,true) then return w end
    for _,c in ipairs(w) do local a=findIcon(c,name);if a then return a end end
end
local function tapIcon(w,name)
    local d=assert(findIcon(w,name),name).dimen
    return tap(w,d.x+1,d.y+1)
end
local function groupTests()
    local groups=M.groups(initial);assert(#groups==6 and groups[1].title=='New features')
    for _,item in ipairs(groups[1].items)do assert(item.title and item.text and #item.steps>=3)end
    assert(groups[1].items[1].title=='Word statistics' and #groups[1].items[1].diagram>0)
    local state={closed={}};local a,b=groups[1].items[1].id,groups[1].items[2].id
    M.toggle(state,'features',a);assert(state.expanded==a)
    M.toggle(state,'features',b);assert(state.expanded==b)
    M.toggle(state,'features',b);assert(not state.expanded)
    M.toggle(state,'features',a);M.toggle(state,'features');assert(state.closed.features and not state.expanded)
    M.toggle(state,'features');assert(not state.closed.features)
end
groupTests()
assert(M.acknowledge(s,62));s=settings();assert(#M.pending(s)==1)
assert(M.open(owner,s));local viewer=stack[#stack];paint(viewer)
assert(viewer.modal and viewer.cropping_widget.show_parent==viewer and viewer._vocab_no_flash_surface)
local panel=viewer[1][1];local layout=panel[1];local viewport=viewer.cropping_widget
assert(panel:getSize().w==623 and panel:getSize().h==1145)
assert(not findText(viewer,'How to use'));assert(findText(viewer,'New features (5)'))
local footer=assert(findText(viewer,"Don't show again")).dimen
assert(tapText(viewer,'Word statistics'));tick();paint(viewer)
assert(viewer.cropping_widget~=viewport and viewport.freed and layout[6]==viewer.cropping_widget)
assert(findText(viewer,'How to use') and findText(viewer,'Quick guide'))
assert(findText(viewer,"Don't show again").dimen.y==footer.y)
local oldShell=viewer[1]
local original=viewer.cropping_widget
assert(tapIcon(viewer,'settings-menu-grow'));tick();paint(viewer)
assert(oldShell.freed and original.freed and viewer[1][1]:getSize().w==709 and viewer[1][1]:getSize().h==1468)
assert(findText(viewer,'How to use') and findText(viewer,'Quick guide') and M.pending(s))
assert(viewer.cropping_widget.show_parent==viewer and findText(viewer,"Don't show again").dimen.y>footer.y)
assert(tapIcon(viewer,'settings-menu-shrink'));tick();paint(viewer)
assert(viewer[1][1]:getSize().w==623 and viewer[1][1]:getSize().h==1145)
assert(findText(viewer,'How to use') and findText(viewer,"Don't show again").dimen.y==footer.y)
print('PASS full-screen toggle, exact geometry, retained expanded guide and acknowledgement')
local expanded=viewer.cropping_widget
assert(tapText(viewer,'Word statistics'));tick();paint(viewer)
assert(not findText(viewer,'How to use') and expanded.freed)
assert(tapText(viewer,'New features (5)'));tick();paint(viewer);assert(not findText(viewer,'Compare review modes'))
assert(tapText(viewer,'New features (5)'));tick();paint(viewer);assert(findText(viewer,'Compare review modes'))
assert(not M.open(owner,s));tap(viewer,0,0);assert(M.pending(s));assert(stack[#stack]==parent and reopen==0)
assert(M.open(owner,s));viewer=stack[#stack];paint(viewer)
local cover={};UI:show(cover);tapText(viewer,"Don't show again");assert(M.pending(s));UI:close(cover)
assert(tapIcon(viewer,'settings-menu-grow'));tick();paint(viewer)
tapText(viewer,"Don't show again");assert(not M.pending(settings()) and stack[#stack]==owner and #ticks==1)
tapText(viewer,"Don't show again");assert(#ticks==1);tick();assert(reopen==1 and not M.open(owner,s));assert(before==2 and freed>0)
print('PASS accordion, single expansion, category collapse, native-shaped scroll geometry, fixed footer, outside dismissal, covered guard, explicit acknowledgement and menu rebuild')
-- Ensure the new button is optional and shares the original footer row.
local function read(p) local f=assert(io.open(p));local v=f:read('*a');f:close();return v end
local menu=read('lib/ui/flipside_floating_review_menu.lua')
assert(menu:find('if spec.whats_new and free_w>0 then',1,true))
assert(menu:find('H:new{news,HS:new{width=math.max(0,free_w-news.frame:getSize().w)},exit}',1,true))
assert(menu:find('H:new{HS:new{width=free_w},exit}',1,true))
local cards=read('lib/cards/flipside_flashcards.lua')
assert(cards:find('whats_new=require("flipside_whats_new").pending(G_reader_settings)',1,true))
print('PASS optional same-row footer wiring (static)')
-- Stress the real builder with a long skipped-update list and varied screens.
local many={{id=100,version='2.1.0',sections={features={}}}}
for i=1,60 do many[1].sections.features[i]={title='Feature '..i,text='A short description.',steps={'Open the menu.','Tap the name.','Read the results.'},diagram={'Menu','Results'}} end
local screen=Device.screen
for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
    screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
    package.loaded.flipside_ai_batch_typography.SIZE=d[4]
    local acknowledged=0;local enabled=true
    local v=assert(M.makeViewer(many,function()acknowledged=acknowledged+1 end,function()return enabled end))
    paint(v)
    local sc=v.cropping_widget;local view=sc:getSize();local body=sc[1]:getSize()
    assert(body.h>view.h and body.w<=view.w-3*sc.scroll_bar_width)
    local original=assert(findText(v,"Don't show again")).dimen.y
    -- Off-screen items cannot be activated through the fixed footer.
    sc:setScrolledOffset({x=0,y=body.h-view.h});paint(v)
    local target=assert(findText(v,'Feature 60')).dimen
    assert(target.y>=sc.dimen.y and target.y<sc.dimen.y+sc.dimen.h)
    tapText(v,'Feature 60');tick();paint(v)
    assert(findText(v,'How to use') and v.cropping_widget.off>=0)
    assert(assert(findText(v,"Don't show again")).dimen.y==original)
    -- A pending rebuild cannot touch a closed or covered modal.
    local nextTarget=assert(findText(v,'Feature 60')).dimen
    if nextTarget.y>=v.cropping_widget.dimen.y and nextTarget.y<v.cropping_widget.dimen.y+v.cropping_widget.dimen.h then
        tapText(v,'Feature 60');enabled=false;tick();assert(findText(v,'How to use'));enabled=true
    end
    local compact_font=assert(findText(v,"Don't show again")).face.size
    tapIcon(v,'settings-menu-grow');tick();paint(v)
    assert(v[1][1]:getSize().w==d[1] and v[1][1]:getSize().h==d[2])
    assert(findText(v,'How to use') and findText(v,"Don't show again").face.size==compact_font)
    assert(v.cropping_widget:getSize().h>view.h)
    tapIcon(v,'settings-menu-shrink');tick();paint(v)
    assert(v.cropping_widget:getSize().h==view.h and findText(v,'How to use'))
    -- Stale scheduled fullscreen toggle must not rebuild a covered viewer.
    local shell=v[1];tapIcon(v,'settings-menu-grow');enabled=false;tick();enabled=true;assert(v[1]==shell)
    tapText(v,"Don't show again");assert(acknowledged==1)
end
print('PASS 60-item scroll, expanded tutorial, fixed footer, stale queued action and four screen/font configurations')

-- Test alignment and dynamic width when accordion content crosses the
-- native scrollbar threshold. Check actual body width, not shell width.
local short={{id=200,version='2.0.0',sections={features={{title='Short feature',text=string.rep('Read this longer explanation. ',400)}}}}}
for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
    screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
    package.loaded.flipside_ai_batch_typography.SIZE=d[4]
    local v=assert(M.makeViewer(short,function()end,function()return true end))
    local function aligned(overflow)
        paint(v)
        local sc=v.cropping_widget
        local view,body=sc:getSize(),sc[1]:getSize()
        assert(body.w==view.w-(overflow and 3*sc.scroll_bar_width or 0),'incorrect body width')
        assert((body.h>view.h)==overflow,'incorrect overflow state')
        local header=v[1][1][1][1].dimen
        assert(sc.dimen.x==header.x and view.w==header.w,'header/viewport misalignment')
        assert(sc[1][1].dimen.x==header.x and sc[1][1].dimen.w==body.w,'category misalignment')
        assert(sc[1][overflow and 4 or 3].dimen.w==body.w,'divider misalignment')
        if not overflow then assert((sc:getScrolledOffset().y or 0)==0) end
    end
    aligned(false)
    tapText(v,'Short feature');tick();aligned(true)
    tapIcon(v,'settings-menu-grow');tick();aligned(true)
    tapText(v,'Short feature');tick();aligned(false)
    tapIcon(v,'settings-menu-shrink');tick();aligned(false)
    tapText(v,'Short feature');tick();aligned(true)
    tapText(v,'Short feature');tick();aligned(false)
end
print('PASS dynamic full-width alignment, overflow gutter, accordion and fullscreen transitions in four screen configurations')

-- Exercise the actual editorial entries (not invented long placeholder text).
local dashboard_entry=initial[1].sections.improvements[1]
local periods_entry=initial[1].sections.features[4]
assert(dashboard_entry.title=='All-new Statistics' and periods_entry.title=='Longer review history')
local stats_source=read('lib/statistics/flipside_learning_audit.lua')
for _,label in ipairs({'All models','Today\'s schedule','LEARNING ANALYSIS','No reviews yet','Last 7 + 30 days','Last 90 + 365 days'}) do
    assert(stats_source:find(label,1,true),label)
end
assert(stats_source:find('selected_page == 1 and selected_mode or "all"',1,true))
assert(stats_source:find('selected_mode = REVIEW_MODE_ORDER[next_index]',1,true))
assert(stats_source:find('ges.direction == "north" or ges.direction == "south"',1,true))
assert(dashboard_entry.steps[2]:find('Keep tapping the model label',1,true))
assert(dashboard_entry.steps[3]:find('all cards, not just the selected mode',1,true))
assert(periods_entry.steps[3]:find('Tap the same label again',1,true))
for _,entry in ipairs({dashboard_entry,periods_entry}) do
    local notices={{id=77,version='2.0.0',sections={improvements={entry}}}}
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer(notices,function()end,function()return true end))
        paint(v);tapText(v,entry.title);tick();paint(v)
        for pass,full in ipairs({false,true,false}) do
            assert(findText(v,'How to use') and findText(v,'Quick guide'))
            local sc=v.cropping_widget
            local w=sc:getSize().w
            assert(sc[1]:getSize().w<=w)
            for _,label in ipairs(entry.diagram) do
                local item=assert(findText(v,label),label)
                assert(item:getSize().w<=w)
            end
            sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
            local last=assert(findText(v,entry.diagram[#entry.diagram])).dimen
            assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'last guide cut off')
            assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
            if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
            elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
        end
    end
end
print('PASS actual Statistics and longer-history guides, labels, multiline diagrams and compact/fullscreen fit in four screen/font configurations')

-- Verify the real metric rules underlying the new guide, using the same
-- production replay functions rather than a reimplementation of Mastery.
local word_entry=initial[1].sections.features[1]
local function fragment(a,b)
    local i=assert(stats_source:find(a,1,true));local j=assert(stats_source:find(b,i+1,true))
    return stats_source:sub(i,j-1)
end
local record,rate,classify=assert(load(fragment('local REQUIRED = 5','\nlocal GAP')..'\n'..fragment('local GAP = 20 * 60 * 60','\nlocal ') .. fragment('local function newRecord()', 'local state = {}')..'\nreturn newRecord,updateRecord,classify','word guide rules'))()
assert(stats_source:find('local GAP = 20 * 60 * 60',1,true))
local function date(day,hour) return os.time{year=2026,month=12,day=day,hour=hour,min=0,sec=0} end
local r=record()
assert(r.total==0 and r.last_review==nil and classify(r)=='untracked')
rate(r,date(3,10),false);assert(r.total==1 and r.correct==0 and r.wrong==1 and r.spaced_progress==0)
rate(r,date(4,10),true);rate(r,date(4,12),true);rate(r,date(5,10),true)
assert(r.total==4 and r.correct==3 and r.wrong==1 and r.correct/r.total==.75)
assert(r.success_streak==3 and r.spaced_progress==2 and r.last_review==date(5,10) and classify(r)=='learning')
assert(#r.recent==4 and r.recent[1]==false and r.recent[4]==true)
rate(r,date(5,11),false);assert(r.success_streak==0 and r.spaced_progress==0)
local s=record();rate(s,date(1,0),true);rate(s,date(1,21),true);assert(s.spaced_progress==1)
local t=record();rate(t,date(1,23),true);rate(t,date(2,1),true);assert(t.spaced_progress==1)
rate(t,date(2,19),true);assert(t.spaced_progress==2 and t.success_streak==3)
local q=record();for day=1,5 do rate(q,date(day,10),true) end
assert(q.spaced_progress==5 and classify(q)=='learning','Mastery 5/5 alone does not mean Learned')
for i=1,12 do rate(q,date(5,11),true) end
assert(#q.recent==10 and q.success_streak==17 and q.spaced_progress==5 and classify(q)=='mastered')
for _,label in ipairs({'Accuracy','Correct','Wrong','Reviews','Streak','Mastery','Last review','N/A','Never','0%'}) do assert(word_entry.text:find(label,1,true),label) end
for _,phrase in ipairs({'at least 20 hours apart','different days','oldest to newest','Undone or reset answers','Practice and immediate CRAM retries'}) do assert(word_entry.text:find(phrase,1,true),phrase) end
assert(word_entry.steps[2]:find('Tap only the word',1,true) and word_entry.steps[4]:find('Tap outside',1,true))
assert(word_entry.diagram[3]:find('75% Accuracy',1,true) and word_entry.diagram[3]:find('Streak 3  |  Mastery 2/5',1,true))
local meanings_source=read('lib/dictionary/flipside_meanings_popup.lua')
assert(meanings_source:find('pcall(bridge.showCompactWordDetails,word,dialog,review_model)',1,true))
-- Final saved-meaning guide: all three sources use the existing guarded
-- statistics bridge, and the reader-only meaning viewer is not extended.
assert(word_entry.text:find('AI, a dictionary, or ones you added yourself',1,true))
assert(word_entry.steps[1]=='Open a flashcard and show a saved meaning.')
assert(word_entry.steps[2]:find('not the meaning, number or gear',1,true))
for _,source in ipairs({'AI: petals','Dictionary: petals','Manual: petals'}) do
    assert(word_entry.diagram[1]:find(source,1,true),source)
end
assert(initial[1].sections.features[2].steps[2]:find('Show any saved meaning',1,true))
assert(initial[1].sections.features[3].steps[1]:find('on a flashcard',1,true))
assert(not full_text:find('saved AI meaning',1,true),'obsolete AI-only instruction')
assert(meanings_source:find('local wordTap=prompt_overlay and openWordStats or nil',1,true))
assert(meanings_source:find('has_ai_details and toggleDetails or nil,wordTap)',1,true))
assert(meanings_source:find('AICards.header({word=word,sections={}},inner_w,ai_size,aiFace,scale,gear,nil,wordTap)',1,true))
assert(meanings_source:find('AICards.tapHeadword(title,wordTap)',1,true))
print('PASS saved-meaning guide: all three sources, exact word target, shared callback and flashcard-only scope')
assert(stats_source:find('addPage(mode,true)',1,true))
assert(stats_source:find('e.undone == 0 and e.archived == 0 and e.hidden == 0',1,true))
assert(stats_source:find('or "N/A"',1,true) and stats_source:find('or _("Never")',1,true))
print('PASS Word statistics guide: exact production replay, sample values, gap/day rules, reset, ten-answer history and mode scope')
-- Actual guide must remain readable and fully scrollable in existing viewer.
for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
    screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
    package.loaded.flipside_ai_batch_typography.SIZE=d[4]
    local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={features={word_entry}}}},function()end,function()return true end))
    paint(v);tapText(v,word_entry.title);tick();paint(v)
    for pass,full in ipairs({false,true,false}) do
        local sc=v.cropping_widget
        assert(findText(v,'How to use') and findText(v,'Quick guide'))
        assert(sc[1]:getSize().w<=sc:getSize().w)
        for _,label in ipairs(word_entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
        sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
        local last=assert(findText(v,word_entry.diagram[#word_entry.diagram])).dimen
        assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'word guide cut off')
        assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
        if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
        elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
    end
end
print('PASS actual Word statistics guide in four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 4: execute the actual compact comparison grouping and
-- replay, with the same visible history used by the schematic example.
local compare_entry=initial[1].sections.features[2]
local group_fragment=fragment('local records={meaning=newRecord(),contextual=newRecord(),sentence=newRecord(),adaptive=newRecord(),unknown=newRecord()}','        -- Untagged history')
local grouping=assert(load(fragment('local function normalizeReviewMode(mode)','local function encodeReviewMode(mode)')..'\n'..
    fragment('local function syncIsVisible(e)','local function syncMark(')..'\n'..
    'local newRecord,updateRecord,classify=...;return function(events,mode,strategy)\n'..
    'local labels={meaning="Meaning Recall",contextual="Contextual Retrieval",sentence="Sentence Card",adaptive="Adaptive"};local word="example"\n'..
    group_fragment..'\nreturn records,pages,comparison end','comparison guide rules'))(record,rate,classify)
local events={}
local function event(mode,day,got,hidden,undone,archived,hour)
    events[#events+1]={review_mode=mode,review_time=date(day,hour or 10),got=got and 1 or 0,hidden=hidden or 0,undone=undone or 0,archived=archived or 0}
end
event('meaning',1,true);event('meaning',2,true)
event('contextual',1,false);event('contextual',2,true)
event('sentence',1,false);event('sentence',2,true);event('sentence',3,true);event('sentence',4,true)
event('adaptive_meaning',1,true);event('adaptive_contextual',2,false);event('adaptive_contextual',3,true)
event('unknown',3,true);event('adaptive_meaning',4,false,1);event('meaning',4,false,0,1);event('sentence',5,false,0,0,1)
local records,pages,comparison=grouping(events,'meaning','meaning')
assert(#pages==5 and #comparison==4 and pages[1].model_label=='Meaning Recall' and pages[5].comparison==comparison)
local expected={{'meaning',100,2,2,2},{'contextual',50,2,1,1},{'sentence',75,4,3,3},{'adaptive',67,3,1,1}}
for i,e in ipairs(expected) do
    local r=records[e[1]]
    assert(comparison[i].key==e[1] and comparison[i].record==r)
    assert(math.floor(r.correct/r.total*100+.5)==e[2] and r.total==e[3] and r.success_streak==e[4] and r.spaced_progress==e[5])
    assert(compare_entry.diagram[3]:find(e[2]..'%  |  Reviews · '..e[3],1,true))
    assert(compare_entry.diagram[3]:find('Streak · '..e[4]..'  |  Mastery '..e[5]..'/5',1,true))
end
assert(records.unknown.total==1)
local _,empty_pages,empty_comparison=grouping({events[1],events[12]},'adaptive','adaptive')
assert(#empty_pages==2 and empty_pages[1].record.total==0 and #empty_comparison==1 and not empty_pages[2].comparison)
local _,one_page,no_comparison=grouping({},'meaning','meaning')
assert(#one_page==1 and #no_comparison==0)
assert(stats_source:find('if strategy=="adaptive" or mode:match("^adaptive_") then mode="adaptive" end',1,true))
assert(cards:find('strategy == "adaptive" and ("adaptive_" .. answer_mode) or answer_mode',1,true))
assert(cards:find('if not makeContextCloze(card) then return end',1,true))
assert(cards:find('if streak >= 2 and since >= target then self.dual_phase = "cloze" end',1,true))
assert(stats_source:find('local columns=n==4 and 2 or n',1,true))
assert(stats_source:find('local next_index=(selected_index-1+delta)%#pages+1',1,true))
assert(stats_source:find('elseif ges.direction=="east" then advance(self,-1)',1,true))
assert(stats_source:find('if page.comparison then',1,true) and stats_source:find('if probe then',1,true))
for _,phrase in ipairs({'Only modes with recorded answers','enough room','five small blocks','Older answers','count toward Adaptive','Answers with no known mode'}) do assert(compare_entry.text:find(phrase,1,true),phrase) end
assert(compare_entry.steps[2]:find('no reviews yet',1,true) and compare_entry.steps[4]:find('swipe right',1,true))
print('PASS Review Comparison guide: actual four-mode replay, independent Adaptive, exclusions, exact sample values, zero/one-mode limits and circular navigation')
for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
    screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
    package.loaded.flipside_ai_batch_typography.SIZE=d[4]
    local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={features={compare_entry}}}},function()end,function()return true end))
    paint(v);assert(tapText(v,compare_entry.title));tick();paint(v)
    for pass,full in ipairs({false,true,false}) do
        local sc=v.cropping_widget
        assert(findText(v,'How to use') and findText(v,'Quick guide'))
        assert(sc[1]:getSize().w<=sc:getSize().w)
        for _,label in ipairs(compare_entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
        sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
        local last=assert(findText(v,compare_entry.diagram[#compare_entry.diagram])).dimen
        assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'comparison guide cut off')
        assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
        if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
        elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
    end
end
print('PASS actual Review Comparison guide in four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 5: use the production category replay already extracted above.
local status_entry=initial[1].sections.features[3]
local list_entry=initial[1].sections.improvements[2]
local function learned()
    local x=record(); for day=1,5 do rate(x,date(day,10),true) end
    assert(classify(x)=='learning' and x.spaced_progress==5)
    rate(x,date(5,11),true);rate(x,date(5,12),true)
    assert(classify(x)=='learning' and x.total==7)
    rate(x,date(5,13),true)
    assert(classify(x)=='mastered' and x.total==8)
    return x
end
local petals=record();rate(petals,date(3,10),false);rate(petals,date(4,10),true);rate(petals,date(4,12),true);rate(petals,date(5,10),true)
local solid=learned();local lost=learned();rate(lost,date(6,10),false);assert(classify(lost)=='mastered');rate(lost,date(7,10),false);assert(classify(lost)=='demoted')
local alternating=learned();for i,got in ipairs({false,true,false,true,false}) do rate(alternating,date(5+i,10),got) end
assert(classify(alternating)=='demoted','3 wrong of last 5 must demote even without consecutive misses')
for day=8,12 do rate(lost,date(day,10),true) end
assert(classify(lost)=='mastered','relearning must permit recovery')
-- Low cumulative accuracy does not permanently prevent recovery.
local difficult=record();for day=1,4 do rate(difficult,date(day,10),false) end
assert(classify(difficult)=='learning','Difficult needs at least five answers')
rate(difficult,date(5,10),true);assert(classify(difficult)=='problematic')
for day=6,15 do rate(difficult,date(day,10),true) end
assert(difficult.correct/difficult.total<.8 and classify(difficult)=='mastered','recent accuracy must qualify even if overall accuracy is low')
-- Build a never-mastered record with many same-day answers (not spaced).
local recent=record();for i=1,10 do rate(recent,date(1,10),true) end
for i,got in ipairs({false,true,false,true,false}) do rate(recent,date(1,10+i),got) end
assert(recent.wrong/recent.total<.6 and classify(recent)=='problematic','last-five branch is independent of overall wrong share')
local empty=record();assert(classify(empty)=='untracked')
local counts={};local demoted=learned();rate(demoted,date(6,10),false);rate(demoted,date(7,10),false)
for _,x in ipairs({solid,petals,demoted,recent,empty}) do local c=classify(x);counts[c]=(counts[c] or 0)+1 end
for _,c in ipairs({'mastered','learning','demoted','problematic','untracked'}) do assert(counts[c]==1,c) end
assert(petals.correct==3 and petals.total==4 and petals.success_streak==3 and petals.spaced_progress==2)
assert(list_entry.diagram[5]:find('petals  |  3/4',1,true) and list_entry.diagram[6]:find('75% Accuracy',1,true))
assert(list_entry.diagram[7]:find('bud  |  N/A',1,true))
assert(stats_source:find('category = classify(r)',1,true) and stats_source:find('category=classify(record)',1,true))
assert(stats_source:find('return a.word:lower() < b.word:lower()',1,true))
assert(stats_source:find('Only Learning Audit history changes. Words, review dates and Activity Stats stay unchanged.',1,true))
assert(stats_source:find('No words in this category.',1,true))
local menu_source=read('lib/ui/flipside_standard_menu.lua')
assert(menu_source:find('category==\'untracked\' and not has_reviews',1,true) and menu_source:find("has_reviews and value or 'N/A'",1,true))
assert(menu_source:find('Go to page (1 - ',1,true))
for _,phrase in ipairs({'at least 8 reviews','at least 20 hours apart','most recent 5 to 10 answers','2 wrong answers in a row','3 wrong answers in its last 5 reviews','60% wrong overall','The two statuses can be different'}) do assert(status_entry.text:find(phrase,1,true),phrase) end
print('PASS learning status guide: all five categories, minimums, demotion, recovery, recent-rate rule, correct sample values and overall/per-mode sources')
for _,entry in ipairs({status_entry,list_entry}) do
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={features={entry}}}},function()end,function()return true end))
        paint(v);assert(tapText(v,entry.title));tick();paint(v)
        for pass,full in ipairs({false,true,false}) do
            local sc=v.cropping_widget
            assert(findText(v,'How to use') and findText(v,'Quick guide'))
            assert(sc[1]:getSize().w<=sc:getSize().w)
            for _,label in ipairs(entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
            sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
            local last=assert(findText(v,entry.diagram[#entry.diagram])).dimen
            assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'category guide cut off')
            assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
            if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
            elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
        end
    end
end
print('PASS actual Learning status and Card Status guides, four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 6: validate the calendar states and schedule example with
-- production logic, not duplicate formulas. Fixed local dates, no real DB.
local cal_entry=initial[1].sections.improvements[4]
local cal_fix=initial[1].sections.fixes[2]
assert(cal_entry.title=='Clearer review calendar and schedule' and cal_fix.title=='Missing reviews and calendar dates')
local fixed_now=date(5,8)
local function stamp(d,h,m,s) return os.time{year=2026,month=12,day=d,hour=h,min=m or 0,sec=s or 0} end
local due={date(4,20),fixed_now,stamp(5,9,30),stamp(5,9,30,59),stamp(5,14,15),stamp(5,19,0),date(6,0)}
local env=setmetatable({DIR='synthetic',os=setmetatable({time=function(t) return t and os.time(t) or fixed_now end},{__index=os}),
    SQ3={open=function() return {rowexec=function(_,q) assert(q=='SELECT COUNT(*) FROM vocabulary;');return 43 end,close=function()end} end},
    sqlRows=function(_,q)
        local cutoff=assert(tonumber(q:match('due_time < (%d+)')));assert(cutoff==date(6,0))
        local rows={};for _,t in ipairs(due) do if t<cutoff then rows[#rows+1]=t end end
        return {due_time=rows}
    end},{__index=_G})
local schedule_read=assert(load(fragment('local function readTodaySchedule()', '-- Statistics pages:')..'\nreturn readTodaySchedule','schedule guide','t',env))()
local schedule=schedule_read()
assert(schedule.saved_total==43 and schedule.total==6 and schedule.overdue==2)
assert(schedule.sections.morning.total==2 and #schedule.sections.morning.slots==1 and schedule.sections.morning.slots[1].time=='09:30' and schedule.sections.morning.slots[1].count==2)
assert(schedule.sections.afternoon.total==1 and schedule.sections.afternoon.slots[1].time=='14:15')
assert(schedule.sections.night.total==1 and schedule.sections.night.slots[1].time=='19:00')
local shown
local schedule_ui=setmetatable({require=function(n) assert(n=='flipside_rounded_menu');return {new=function(o)return o end} end,showAuditWidget=function(o)shown=o end},{__index=_G})
local exact=assert(load(fragment('local function showExactSchedule(', '-- A compact, truly native KOReader pop-up')..'\nreturn showExactSchedule','schedule guide UI','t',schedule_ui))()
exact(schedule);assert(shown.schedule_grid==schedule and shown.schedule_has_details)
local labels={};for _,i in ipairs(shown.item_table) do labels[i.text]=true end
for _,label in ipairs({'43 saved cards','6 due today','DUE NOW / OVERDUE · 2','09:30    2 card(s)','14:15    1 card(s)','19:00    1 card(s)'}) do assert(labels[label],label) end
assert(cal_entry.diagram[4]:find('Due today 6',1,true) and cal_entry.diagram[5]:find('09:30    2 card(s)',1,true))
due={date(4,20),fixed_now};exact(schedule_read());assert(not shown.schedule_has_details and shown.schedule_grid.overdue==2)
due={date(6,0)};exact(schedule_read());assert(not shown.schedule_has_details and shown.schedule_grid.total==0)
local function key(t) return os.date('%Y-%m-%d',t) end
local cenv=setmetatable({dateKey=key,os=env.os,prepareForecasts=function()end},{__index=_G})
local state=assert(load(fragment('    local function dayState(', '    local function streakTotals(')..'\nreturn dayState','calendar guide states','t',cenv))()
local h={days={[key(date(1,0))]=true},checkpoints={[key(date(2,0))]={due=2},[key(date(3,0))]={late_zero=true,due=0}},sync_days={},additions={},forecast_missed={},forecast_rest={}}
assert(state(h,date(1,0))=='studied' and state(h,date(2,0))=='missed' and state(h,date(3,0))=='rest')
assert(state(h,date(4,0))=='unknown' and state(h,date(5,0))=='upcoming' and state(h,date(6,0))=='upcoming')
h.sync_days[key(date(2,0))]=true;assert(state(h,date(2,0))=='unknown')
assert(menu_source:find('Exact review times ›',1,true) and menu_source:find('REVIEW OVERVIEW',1,true) and menu_source:find('BY TIME OF DAY',1,true))
assert(read('lib/ui/flipside_floating_review_menu.lua'):find("tile('Review calendar'",1,true))
for _,label in ipairs({'Recorded reviews: %d','Estimated review records: %d','Unlinked review records: %d','No reliable record','Not finished yet','Tap a month to open it'}) do assert(stats_source:find(label,1,true),label) end
assert(read('lib/sync/flipside_calendar_cloud.lua'):find('Calendar recovery incomplete; no upload',1,true))
assert(cal_fix.text:find('Do not add these numbers',1,true) and cal_fix.diagram[1]:find('Recorded reviews: 3',1,true))
print('PASS calendar and schedule guides: production dates, six due cards, exact-minute grouping, no details when none due later, all day states and evidence labels')
for _,entry in ipairs({cal_entry,cal_fix}) do
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={features={entry}}}},function()end,function()return true end))
        paint(v);assert(tapText(v,entry.title));tick();paint(v)
        for pass,full in ipairs({false,true,false}) do
            local sc=v.cropping_widget
            assert(findText(v,'How to use') and findText(v,'Quick guide'))
            assert(sc[1]:getSize().w<=sc:getSize().w)
            for _,label in ipairs(entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
            sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
            local last=assert(findText(v,entry.diagram[#entry.diagram])).dimen
            assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'calendar guide cut off')
            assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
            if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
            elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
        end
    end
end
print('PASS actual calendar/schedule and history-recovery guides in four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 7: use actual menu wiring, clock merge, and coordinator.
local study_entry=initial[1].sections.improvements[3]
local counts_entry=initial[1].sections.fixes[3]
local cram_entry=initial[1].sections.fixes[5]
local safer_entry=initial[1].sections.fixes[6]
assert(study_entry.title=='Study time on both devices' and counts_entry.title=='Review counts after sync' and cram_entry.title=='CRAM progress after sync' and safer_entry.title=='Safer cloud sync')
local settings_src=read('lib/ui/flipside_settings_panel.lua')
local cards_src=read('lib/cards/flipside_flashcards.lua')
local engine_src=read('lib/core/flipside_engine.lua')
local float_src=read('lib/ui/flipside_floating_review_menu.lua')
assert(settings_src:find("{id='sync',title='Sync'",1,true) and settings_src:find("sync={'open_sync_settings'}",1,true))
assert(float_src:find("barButton('Setup'",1,true) and float_src:find("tile('Cloud sync'",1,true))
assert(cards_src:find('text = "Sync settings"',1,true) and cards_src:find('self:showSyncSettings(createChild, returnCategory)',1,true))
for _,label in ipairs({'{key = "cards", title = "Flashcards"}', '{key = "cram", title = "CRAM"}', '{key = "audit", title = "Statistics"}', '{key = "calendar", title = "Calendar"}', '{key = "dictionary", title = "Dictionary"}', '{key = "meanings", title = "Saved meanings"}', 'text = "Cloud folder"', 'text = "Sync now"', 'start(plugin, kind)', 'kind == "dictionary" or kind == "meanings"'}) do assert(cards_src:find(label,1,true),label) end
assert(engine_src:find('start(self, "all")',1,true))
assert(stats_source:find('assert(clock.sync(provider, server) == true, "Study clock sync incomplete")',1,true))
assert(stats_source:find('body:match(\'"error_summary"%s*:%s*"path/not_found\')',1,true))
assert(study_entry.steps[2]:find('Setup, Sync, Sync settings and Statistics',1,true))
assert(study_entry.steps[3]:find('Sync the first device again',1,true))
assert(safer_entry.text:find('Sync is not a backup',1,true))
assert(cram_entry.text:find('same card still exists',1,true))
local clock=assert(loadfile('lib/sync/flipside_study_clock_sync.lua'))()
local a={version=1,nodes={['fs-'..string.rep('a',32)]={totals={all=1200},days={}}}}
local b={version=1,nodes={['fs-'..string.rep('b',32)]={totals={all=600},days={}}}}
assert(clock.summarize(a,'all').overall==1200 and clock.summarize(b,'all').overall==600)
local joined=clock.merge(a,b)
for _=1,5 do joined=clock.merge(joined,a);joined=clock.merge(joined,b);assert(clock.summarize(joined,'all').overall==1800) end
assert(study_entry.diagram[3]:find('Device A: 20 min',1,true) and study_entry.diagram[4]:find('Device B: 30 min',1,true))
-- The production coordinator runs all stages after a component failure, and
-- reports actual success counts. No provider/network calls are made here.
local sync_src=read('lib/sync/flipside_sync.lua')
local q,shown,fail,ran,pending_timeouts={}, {}, nil, {}, {}
local ops={}
for _,k in ipairs({'cards','cram','audit','calendar','dictionary','meanings'}) do
    ops[k]=function(_,done)ran[#ran+1]=k;done(k~=fail,'synthetic') end
end
local U={nextTick=function(_,fn)q[#q+1]=fn end,scheduleIn=function(_,_,fn)pending_timeouts[fn]=true end,unschedule=function(_,fn)pending_timeouts[fn]=nil end,show=function(_,w)shown[#shown+1]=w end,isWidgetShown=function()return true end,close=function()end}
local messages={}
local env=setmetatable({M={running=false,blocked=false},operations=ops,stages={'cards','cram','audit','calendar','dictionary','meanings'},STAGE_TIMEOUT=300,UIManager=U,Device={screen_saver_mode=false},Diag={event=function()end,report=function()end},InfoMessage={new=function(_,w)return w end},package={loaded={}},require=function(n)assert(n=='flipside_popup_dismiss');return {top=function()end} end,message=function(t)messages[#messages+1]=t end},{__index=_G})
local offset=assert(sync_src:find('function M.start(plugin, requested)',1,true))
local coordinator=assert(load(sync_src:sub(offset),'sync guide coordinator','t',env))()
local function run(kind,bad)
    ran={};fail=bad;assert(coordinator.start({},kind))
    while #q>0 do table.remove(q,1)() end
    assert(not coordinator.running and not next(pending_timeouts))
    return messages[#messages]
end
assert(run('all')=='Cloud sync: 6/6 complete' and table.concat(ran,',')=='cards,cram,audit,calendar,dictionary,meanings')
assert(run('all','audit')=='Cloud sync: 5/6 complete\nFailed: Stats' and #ran==6)
assert(run('audit')=='Cloud sync: 1/1 complete' and #ran==1 and ran[1]=='audit')
assert(safer_entry.diagram[3]:find(messages[1],1,true) and safer_entry.diagram[4]:find(messages[2],1,true))
print('PASS sync guide: actual Setup/Sync menu, clock example, repeated merge, six-stage and single-stage result, partial failure and history safeguards')
for _,entry in ipairs({study_entry,counts_entry,cram_entry,safer_entry}) do
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={features={entry}}}},function()end,function()return true end))
        paint(v);assert(tapText(v,entry.title));tick();paint(v)
        for pass,full in ipairs({false,true,false}) do
            local sc=v.cropping_widget
            if entry.steps then assert(findText(v,'How to use')) end
            if entry.diagram then assert(findText(v,'Quick guide')) end
            assert(sc[1]:getSize().w<=sc:getSize().w)
            for _,label in ipairs(entry.diagram or {}) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
            sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
            local last=assert(findText(v,entry.diagram and entry.diagram[#entry.diagram] or entry.text)).dimen
            assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'sync guide cut off')
            assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
            if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
            elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
        end
    end
end
print('PASS four sync guides, four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 8: real confirmation guard and user-facing save messages.
local undo_entry=initial[1].sections.fixes[4]
assert(undo_entry.title=='Saving reviews and Undo')
local function card_fragment(a,b)
    local i=assert(cards_src:find(a,1,true));local j=assert(cards_src:find(b,i+1,true))
    return cards_src:sub(i,j-1)
end
for _,label in ipairs({'Could not verify this answer. The card remains pending.', 'Review save could not be verified; retry the same rating','Previous answer was saved; confirm the same rating to continue','Saved card changed while verifying the previous answer; reopen FlipSide','Card reviewed, but statistics were not verified.', 'Statistics correction is saved for ', 'retry when FlipSide opens again. See KOReader logs.', 'makeButton("Reviewed cards"', 'makeButton("Continue"', 'makeButton(_("Undo")'}) do
    assert(cards_src:find(label,1,true),label)
end
for _,label in ipairs({'Could not verify this answer. The card remains pending.', 'Card reviewed, but statistics were not verified.', 'same button (Got it or Forgot)', 'Do not answer the same review again', 'Undo practice'}) do assert(undo_entry.text:find(label,1,true),label) end
assert(undo_entry.steps[1]:find('swipe right',1,true) and undo_entry.steps[2]:find('Undo review',1,true))
local dialog,owner,undid
local uenv=setmetatable({Flashcards={},_=function(t)return t end,T=function(t,w)return (t:gsub('%%1',w)) end,
    UIManager={show=function(_,w)dialog=w end,isWidgetShown=function(_,w)return w==dialog or w==owner end},
    ConfirmBox={new=function(_,w)return w end}}, {__index=_G})
assert(load(card_fragment('function Flashcards:confirmUndo()', '-- Revert the most recent committed review'),'guide undo confirmation','t',uenv))()
local function setup_undo(practice,cursor)
    undid=0;dialog=nil
    owner=setmetatable({history={{idx=1},{idx=2}},cards={{word='older',done=true},{word='petals',done=true}},idx=cursor or 2,_inspection_cursor=cursor,practice=practice,
        undo=function(self)undid=undid+1;self.cards[2].done=nil end}, {__index=uenv.Flashcards})
end
setup_undo(false,1);assert(owner:confirmUndo());assert(not dialog and undid==0)
setup_undo(false,2);assert(owner:confirmUndo());assert(dialog.ok_text=='Undo review' and dialog.text:find('petals',1,true));dialog.cancel_callback();assert(undid==0)
assert(owner:confirmUndo());dialog.ok_callback();assert(undid==1 and owner._inspection_cursor==nil)
setup_undo(true,2);assert(owner:confirmUndo());assert(dialog.ok_text=='Undo practice' and dialog.text:find('Normal review dates stay unchanged.',1,true));dialog.ok_callback();assert(undid==1)
setup_undo(false,2);assert(owner:confirmUndo());owner.history[2]={idx=2};dialog.ok_callback();assert(undid==0)
assert(cards_src:find('local direction = ges.direction == "west" and 1 or -1',1,true))
assert(cards_src:find('return self:inspectPrevious()',1,true))
assert(cards_src:find('replayPendingUndoStatistics()',1,true))
print('PASS review saving and Undo guide: exact warnings, latest-only confirmation, cancellation, practice, stale target and swipe labels')
for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
    screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
    package.loaded.flipside_ai_batch_typography.SIZE=d[4]
    local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={fixes={undo_entry}}}},function()end,function()return true end))
    paint(v);assert(tapText(v,undo_entry.title));tick();paint(v)
    for pass,full in ipairs({false,true,false}) do
        local sc=v.cropping_widget
        assert(findText(v,'How to use') and findText(v,'Quick guide'))
        assert(sc[1]:getSize().w<=sc:getSize().w)
        for _,label in ipairs(undo_entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
        sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
        local last=assert(findText(v,undo_entry.diagram[#undo_entry.diagram])).dimen
        assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'Undo guide cut off')
        assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
        if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
        elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
    end
end
print('PASS saving and Undo guide in four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 9: the descriptions match the scoped production guards.
local opening_entry=initial[1].sections.performance[1]
local bookshelf_entry=initial[1].sections.fixes[7]
local compatibility_entry=initial[1].sections.compatibility[1]
assert(opening_entry.title=='Safer opening and screen updates')
assert(bookshelf_entry.title=='Bookshelf notification conflict')
assert(compatibility_entry.title=='Other KOReader plugins')
local barrier=card_fragment('function Flashcards:handleEvent(event)', '-- Preserve passive sleep observation')
for _,label in ipairs({'self._first_paint_pending','handler == "onGesture"','handler == "onKeyPress"','UIManager:setDirty(self, "ui", self.dimen)','UIManager:forceRePaint()','self._opening_painted_buffer ~= Screen.bb','UIManager:waitForVSync()','self._first_paint_pending = false'}) do assert(barrier:find(label,1,true),label) end
assert(barrier:find('UIManager:forceRePaint()',1,true)<barrier:find('self._first_paint_pending = false',1,true))
local cleanup=card_fragment('function Flash.closeOpeningWidget(widget)','function Flash.cleanupFailedOpening(list)')
assert(cleanup:find('widget.handleEvent = function',1,true) and cleanup:find('widget.skip_paint = true',1,true))
assert(cards_src:find('if w and not w.toast then return false end',1,true))
assert(cards_src:find('local owner = Flash.auto_pending or (flashShown() and Flash.current.menu_list)',1,true))
assert(cards_src:find('Flash.cleanupFailedOpening(widget)',1,true))
local dismiss=dofile('lib/ui/flipside_popup_dismiss.lua')
local native=function()end
local ui={_refresh=native,setDirty=function(_,w,mode)assert(w==nil and mode=='full');return true end}
assert(dismiss.installReviewRefreshPolicy(ui,{hasEinkScreen=function()return true end},function()return {} end)==false)
assert(ui._refresh==native and dismiss.manualReviewRefresh(ui))
assert(opening_entry.text:find('tries to close',1,true) and opening_entry.text:find('blocks input',1,true))
assert(bookshelf_entry.text:find('Testing on real devices is still needed',1,true))
assert(bookshelf_entry.text:find('instead of closing the other dialog',1,true))
assert(bookshelf_entry.steps[3]:find('stop tapping and restart KOReader',1,true))
assert(compatibility_entry.text:find('old global rule',1,true) and compatibility_entry.text:find('do not guarantee compatibility',1,true))
print('PASS opening notes: actual input barrier, duplicate guard, scoped rollback, toast/modal distinction and unchanged native refresh function')
for _,entry in ipairs({opening_entry,bookshelf_entry,compatibility_entry}) do
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={fixes={entry}}}},function()end,function()return true end))
        paint(v);assert(tapText(v,entry.title));tick();paint(v)
        for pass,full in ipairs({false,true,false}) do
            local sc=v.cropping_widget
            assert(sc[1]:getSize().w<=sc:getSize().w)
            if entry.steps then assert(findText(v,'How to use')) end
            if entry.diagram then assert(findText(v,'Quick guide')) end
            for _,label in ipairs(entry.diagram or {}) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
            sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
            local last=assert(findText(v,entry.diagram and entry.diagram[#entry.diagram] or entry.text)).dimen
            assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'opening guide cut off')
            assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
            if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
            elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
        end
    end
end
print('PASS three opening and compatibility notes, four screen/font configurations, compact/fullscreen and final scroll position')

-- Editorial step 10: visual improvements, not a claim of new native functionality.
do
    local visual,nav,pinned=table.unpack(initial[1].sections.interface)
    assert(visual.title=='Easier-to-read statistics' and nav.title=='Word statistics navigation' and pinned.title=='Fixed pop-up positions')
    local src=read('lib/statistics/flipside_learning_audit.lua')
    local standard=read('lib/ui/flipside_standard_menu.lua')
    local empty=fragment('    local function emptyContent(seconds)', '    -- A shared nominal row height')
    assert(empty:find('text("No reviews yet",inside)',1,true))
    assert(empty:find('studyTimeLabel(seconds == nil and "unavailable" or seconds)',1,true))
    local duration=assert(load(fragment('local function studyTimeLabel(seconds)', '-- Compact e-ink report')..'\nreturn studyTimeLabel'))()
    assert(visual.diagram[1]:find('Study time · '..duration(0),1,true))
    assert(src:find('local percent = total>0 and (tostring(math.floor(100*fraction+.5)).."%") or "N/A"',1,true))
    assert(standard:find("if item.audit_card.category=='untracked' and not has_reviews then",1,true))
    assert(standard:find('indicator=HS:new{width=bar_w}',1,true))
    assert(standard:find("aligned(has_reviews and value or 'N/A'",1,true))
    assert(src:find('local footer=Center:new{dimen=Geom:new{w=inner_w,h=footer_h}',1,true))
    assert(src:find('local next_index=(selected_index-1+delta)%#pages+1',1,true))
    assert(src:find('range=function() return movable.dimen end',1,true))
    assert(src:find('if ges.direction=="west" then advance(self,1)',1,true))
    assert(src:find('elseif ges.direction=="east" then advance(self,-1) end',1,true))
    assert(src:find('target={x=compact_rect.x,y=math.floor((compact_rect.center_y or screen.h/2)-h/2),w=compact_rect.w,h=h}',1,true))
    assert(src:find('require("flipside_frame_cover").pin(detail)',1,true))
    assert(src:find('attach(dialog, { preserve_card = true, pin_popup = true })',1,true))
    for _,field in ipairs({'_today_dialog','_intensive_dialog'}) do
        assert(cards_src:match('require%("flipside_frame_cover"%).pin%(dialog%)%s+self%.'..field..' = dialog%s+UIManager:show%(dialog%)'))
    end
    assert(pinned.text:find('does not lock the position of every KOReader window',1,true))
    assert(pinned.text:find('tapping outside closes only the details. The calendar stays open.',1,true))
    assert(cal_entry.steps[3]:find('return to the calendar',1,true))
    print('PASS interface notes: real empty state duration, N/A, circular pager, centered comparison and instance pin call sites')
    for _,entry in ipairs({visual,nav,pinned}) do
        for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
            screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
            package.loaded.flipside_ai_batch_typography.SIZE=d[4]
            local v=assert(M.makeViewer({{id=77,version='2.0.0',sections={interface={entry}}}},function()end,function()return true end))
            paint(v);assert(tapText(v,entry.title));tick();paint(v)
            for pass,full in ipairs({false,true,false}) do
                local sc=v.cropping_widget
                assert(sc[1]:getSize().w<=sc:getSize().w and findText(v,'Quick guide'))
                for _,label in ipairs(entry.diagram) do assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w) end
                sc:setScrolledOffset({x=0,y=math.max(0,sc[1]:getSize().h-sc:getSize().h)});paint(v)
                local last=assert(findText(v,entry.diagram[#entry.diagram])).dimen
                assert(last.y+last.h<=sc.dimen.y+sc.dimen.h,'interface guide cut off')
                assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
                if full then tapIcon(v,'settings-menu-shrink');tick();paint(v)
                elseif pass==1 then tapIcon(v,'settings-menu-grow');tick();paint(v) end
            end
        end
    end
    print('PASS three interface guides, four screen/font configurations, compact/fullscreen and final scroll position')
end

-- Editorial step 11: exercise the entire real notice, not only individual guides.
do
    local groups=M.groups(initial)
    local counts={5,4,3,1,7,1}
    local titles={};local total=0
    for i,g in ipairs(groups) do
        assert(#g.items==counts[i],g.title)
        for _,entry in ipairs(g.items) do
            assert(not titles[entry.title] and #entry.text>0,entry.title)
            titles[entry.title]=true;total=total+1
        end
    end
    assert(total==21 and #groups==6)
    -- The guide for each action stays in its own topic; keep the key distinctions.
    local visual=initial[1].sections.interface[1]
    assert(dashboard_entry.text:find('whole Statistics screen has a new design',1,true))
    assert(visual.text:find('No reviews yet',1,true))
    assert(not visual.text:find('larger numbers and more space between results',1,true))
    assert(word_entry.text:find('N/A means no reviews yet',1,true))
    assert(list_entry.text:find('N/A without a bar',1,true))
    assert(study_entry.text:find('may overlap',1,true))
    assert(safer_entry.text:find('Sync is not a backup',1,true))
    assert(compare_entry.text:find('count toward Adaptive',1,true))
    assert(bookshelf_entry.text:find('Testing on real devices is still needed',1,true))
    print('PASS consolidated editorial inventory, unique titles and cross-topic distinctions')
    for _,d in ipairs({{709,1468,1,20},{600,800,1,22},{1080,1920,2,17},{800,600,1,20}}) do
        screen.getWidth=function()return d[1]end;screen.getHeight=function()return d[2]end;screen.scaleBySize=function(_,n)return n*d[3]end
        package.loaded.flipside_ai_batch_typography.SIZE=d[4]
        local v=assert(M.makeViewer(initial,function()end,function()return true end))
        paint(v)
        local function reveal(label)
            local sc=v.cropping_widget
            local item=assert(findText(v,label),label)
            local y=item.dimen.y-sc.dimen.y+(sc:getScrolledOffset().y or 0)
            sc:setScrolledOffset({x=0,y=math.max(0,math.min(y,sc[1]:getSize().h-sc:getSize().h))})
            paint(v)
            item=assert(findText(v,label),label)
            assert(item.dimen.y>=sc.dimen.y and item.dimen.y<sc.dimen.y+sc.dimen.h,label..' unreachable')
            return item
        end
        for _,g in ipairs(groups) do
            for _,entry in ipairs(g.items) do
                reveal(entry.title);tapText(v,entry.title);tick();paint(v)
                for pass=1,2 do
                    local sc=v.cropping_widget
                    assert(sc[1]:getSize().w<=sc:getSize().w,entry.title)
                    assert(findText(v,entry.text),entry.title)
                    for _,label in ipairs(entry.diagram or {}) do
                        assert(assert(findText(v,label),label):getSize().w<=sc:getSize().w)
                    end
                    -- Last line of the expanded content is reachable within the scroll viewport.
                    local label=entry.diagram and entry.diagram[#entry.diagram] or (entry.steps and (#entry.steps..'. '..entry.steps[#entry.steps]) or entry.text)
                    local last=assert(findText(v,label),label)
                    local bottom=last.dimen.y+last.dimen.h-sc.dimen.y+(sc:getScrolledOffset().y or 0)
                    sc:setScrolledOffset({x=0,y=math.max(0,math.min(bottom-sc:getSize().h,sc[1]:getSize().h-sc:getSize().h))})
                    paint(v);last=assert(findText(v,label),label)
                    assert(last.dimen.y+last.dimen.h<=sc.dimen.y+sc.dimen.h,entry.title..' ending clipped')
                    assert(findText(v,"Don't show again").dimen.y>=sc.dimen.y+sc.dimen.h)
                    tapIcon(v,pass==1 and 'settings-menu-grow' or 'settings-menu-shrink');tick();paint(v)
                end
                reveal(entry.title);tapText(v,entry.title);tick();paint(v)
                assert(not findText(v,entry.text),entry.title..' did not collapse')
            end
        end
    end
    print('PASS all 21 real entries in one notice, compact/fullscreen, four screen/font configurations, final line and collapse')
end
