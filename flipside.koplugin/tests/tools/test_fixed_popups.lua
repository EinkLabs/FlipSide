-- Run with texlua from plugin root. Test the production instance pin helper.
package.loaded['ui/uimanager'] = {}
local m = dofile('lib/ui/flipside_frame_cover.lua')
local shared = {MovePositionTop = {}, MovePositionBottom = {}, Other = {}}
local button = function() return true end
local parent_events = {TapClose = {}, SwipePage = {}}
local function new()
    return {movable = {ges_events = {Pan = {}, Hold = {}, Swipe = {}},
        key_events = shared, is_movable_with_keys = true, _moved_offset_y = 17},
        ges_events = parent_events, anchor = button, onTapClose = button,
        paintTo = button}
end
for _, name in ipairs({'CRAM', 'Advance Today', 'Review Calendar detail'}) do
    local d = new()
    m.pin(d); m.pin(d)
    assert(d.movable.unmovable and not d.movable.is_movable_with_keys)
    assert(next(d.movable.ges_events) == nil)
    assert(not d.movable.key_events.MovePositionTop and not d.movable.key_events.MovePositionBottom)
    assert(d.movable.key_events.Other == shared.Other and shared.MovePositionTop and shared.MovePositionBottom)
    assert(d.ges_events == parent_events and d.anchor == button and d.onTapClose == button)
    assert(d.movable._moved_offset_y == 17 and d.paintTo == button)
    print('PASS instance pin: '..name)
end
local d = new(); m.attach(d, {preserve_card=true,pin_popup=true})
assert(d.movable.unmovable and next(d.movable.ges_events)==nil and d.covers_fullscreen==false)
assert(d.ges_events == parent_events and d.onTapClose == button)
local other = new(); m.attach(other,{preserve_card=true})
assert(not other.movable.unmovable and other.movable.ges_events.Pan)
m.pin({}); m.pin(nil)
local function read(path) local f=assert(io.open(path)); local s=f:read('*a'); f:close(); return s end
local cards=read('lib/cards/flipside_flashcards.lua')
for _,field in ipairs({'_today_dialog','_intensive_dialog'}) do
    assert(cards:match('require%("flipside_frame_cover"%).pin%(dialog%)%s+self%.'..field..' = dialog%s+UIManager:show%(dialog%)'))
end
local audit=read('lib/statistics/flipside_learning_audit.lua')
assert(audit:find('attach(dialog, { preserve_card = true, pin_popup = true })',1,true))
assert(audit:match('require%("flipside_frame_cover"%).pin%(detail%)%s+calendar.day_dialog=detail%s+showAuditWidget%(detail%)'))
print('PASS calendar covered path, non-target isolation and all four call sites')

-- Execute the real calendar day constructor against native-shaped close
-- ordering and the actual typography ownership adapter. Verify that no
-- outside tap can close the parent calendar or change its selected period.
local function fragment(a,b)
    local start=assert(audit:find(a,1,true));local stop=assert(audit:find(b,start+1,true));return audit:sub(start,stop-1)
end
local policy=dofile('lib/ui/flipside_popup_dismiss.lua')
local parent={modal=true,_fs_popup_owned=true,month=12,page='Month'}
local calendar={dialog=parent,date=123,view='Month'}
local stack={parent};local dirty={};local native_closes=0
local ui={}
function ui:isWidgetShown(w)for _,v in ipairs(stack)do if v==w then return true end end return false end
function ui:getTopmostVisibleWidget()return stack[#stack]end
function ui:setDirty(_,mode,rect)
    if type(mode)=='function' then mode,rect=mode() end
    dirty[#dirty+1]={mode=mode,rect=rect}
end
function ui:close(w)
    assert(stack[#stack]==w and w~=parent,'attempt to close calendar parent')
    native_closes=native_closes+1
    if w.onCloseWidget then w:onCloseWidget() end
    table.remove(stack)
end
local rect={x=100,y=200,w=300,h=150}
local native={new=function(_,o)
    o.modal=true;o.movable={dimen=rect,ges_events={},key_events={}};o.ges_events={TapClose={}}
    o.onClose=function(self)if self.tap_close_callback then self.tap_close_callback()end;ui:close(self);return true end
    o.onTapClose=function(self,_,ges)if policy.outside(ges.pos,rect)then return self:onClose()end;return true end
    o.onCloseWidget=function(self)ui:setDirty(nil,'flashui',self.movable.dimen)end
    return policy.native(o,ui)
end}
local style={}
local env=setmetatable({UIManager=ui,calendar=calendar,ButtonDialog=native,
    Device={screen={getWidth=function()return 709 end,getHeight=function()return 1536 end}},
    Size={border={window=2},padding={button=4,default=4},margin={default=4}},
    VerticalGroup={new=function(_,o)return o end},cText=function(t)return t end,cSpace=function()return ' ' end,
    dateKey=function(ts)return tostring(ts)end,dayState=function()return 'studied'end,
    showAuditWidget=function(w)stack[#stack+1]=w end,
    package={loaded={flipside_audit_style=style}},
    require=function(n)if n=='flipside_popup_dismiss'then return policy elseif n=='flipside_frame_cover'then return m end;error(n)end}, {__index=_G})
assert(load(fragment('package.loaded["flipside_audit_style"].closeDialogWithoutFlash = function(dialog)','local function minimalDialog('),'regional close','t',env))()
local show=assert(load(fragment('    local function showDetails(history, ts)','    local function movePeriod(direction)')..'\nreturn showDetails','calendar detail','t',env))()
local history={count={},estimated={},unresolved={},evidence={}}
for _,view in ipairs{'Week','Month'} do
    calendar.view=view
    for _,path in ipairs{'outside','Back','raw'} do
        local before=native_closes
        show(history,1733443200);local detail=calendar.day_dialog
        assert(detail and stack[2]==detail and detail.modal and detail.movable.unmovable)
        show(history,1733529600);assert(calendar.day_dialog==detail and #stack==2,'duplicate detail')
        detail:onTapClose(nil,{pos={x=120,y=220}});assert(calendar.day_dialog==detail and native_closes==before)
        if path=='outside'then detail:onTapClose(nil,{pos={x=0,y=0}})
        elseif path=='Back'then detail:onClose()
        else ui:close(detail)end
        assert(#stack==1 and stack[1]==parent and calendar.dialog==parent and not calendar.day_dialog)
        assert(calendar.view==view and calendar.date==123 and native_closes==before+1)
        assert(dirty[#dirty].mode=='ui' and dirty[#dirty].rect==rect,'day close must be regional UI')
        detail:onTapClose(nil,{pos={x=0,y=0}});assert(native_closes==before+1,'stale tap closed something')
    end
end
print('PASS 6 calendar day-only dismissal paths: Week/Month, outside/Back/raw, repeat, stale tap, regional repaint')
