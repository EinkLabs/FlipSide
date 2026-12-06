-- Host-only: real review stack policy and actual paint functions from the
-- flashcards module, with minimal UI/widget doubles (no device framebuffer).
local policy = dofile('lib/ui/flipside_popup_dismiss.lua')
local f=assert(io.open('lib/cards/flipside_flashcards.lua','rb'))
local source=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(source:find(a,1,true)); local j=assert(source:find(b,i+1,true))
    return source:sub(i,j-1)
end
local ui={_window_stack={},dirty=0}
function ui:isWidgetShown(w)
    for _,e in ipairs(self._window_stack) do if e.widget==w then return true end end
    return false
end
function ui:setDirty() self.dirty=self.dirty+1 end
local function stack(...)
    ui._window_stack={}
    for _,w in ipairs({...}) do table.insert(ui._window_stack,{widget=w}) end
end
local env=setmetatable({Flash={},UIManager=ui,Device={screen_saver_mode=false},
    require=function(n) assert(n=='flipside_popup_dismiss'); return policy end}, {__index=_G})
assert(load(extract('function Flash.reviewPaintMode(owner)','-- Keep the footer'), 'production center paint','t',env))()
local child=extract('        for _, child in ipairs(content) do\n            if type(child.paintTo)', '\n    end\n\n    -- Reuse the decorator')
local wrap=assert(load('return function(self,center,content,progress_widget)\n'..child..'\nend','production child paint','t',env))()
local owner={state='card',_inspection_cursor=2,history={{},{}} ,card_rect={}}
local dialog={modal=true};owner._undo_dialog=dialog
local unrelated={modal=true}
local function paint(expected, keep, label, prompt, frame)
    local actual={label=0,prompt=0,frame=0}
    local progress={paintTo=function()actual.label=actual.label+1 end}
    local word={paintTo=function()actual.prompt=actual.prompt+1 end}
    local center={_fs_meaning_keep_counter=keep}
    wrap(owner,center,{progress,word},progress)
    env.Flash.paintReviewCenter(owner,center,{},0,0,100,100,function()
        actual.frame=actual.frame+1; progress:paintTo();word:paintTo()
    end)
    assert(owner._fs_review_paint_mode==expected, owner._fs_review_paint_mode)
    assert(actual.label==label and actual.prompt==prompt and actual.frame==frame)
    return center
end
stack(owner);paint('normal',false,1,1,1)
stack(owner,dialog)
for _,keep in ipairs({false,true}) do
    local center=paint('undo_counter',keep,1,0,1)
    assert(not center._fs_review_hide_counter) -- also used by the three framed decorators
end
assert(not policy.reviewControlsHidden(ui,owner)) -- Undo/Continue unchanged
stack(owner,dialog,unrelated);paint('hidden',true,0,0,0)
stack(owner,unrelated);paint('hidden',true,0,0,0)
local primary={_fs_review_primary_meaning=true};stack(owner,primary)
paint('prompt',false,0,0,1);paint('prompt',true,1,0,1)
-- Stale dialog, non-inspection Undo and completion screen are not exceptions.
stack(owner,dialog);owner._undo_dialog={};paint('hidden',true,0,0,0)
owner._undo_dialog=dialog;owner._inspection_cursor=nil;paint('hidden',true,0,0,0)
owner.state='finished';paint('normal',false,1,1,1)
owner.state='card';owner._inspection_cursor=2
-- Native show/close dirty policy keeps the repaint scoped to card center.
stack(owner);paint('normal',false,1,1,1);ui.dirty=0
local before=policy.reviewVisibility(ui,owner)
stack(owner,dialog);policy.afterReviewShow(ui,owner,dialog,before,function()return owner end)
assert(ui.dirty==1);paint('undo_counter',false,1,0,1)
assert(policy.reviewVisibility(ui,owner,dialog)=='normal')
-- Cancel clears the reference before native close (existing callback).
owner._undo_dialog=nil;dialog:onCloseWidget();assert(ui.dirty==2)
stack(owner);paint('normal',false,1,1,1)
-- Original confirmation uses the exact dialog pointer before showing it.
local confirm=extract('function Flashcards:confirmUndo()','-- Revert the most recent committed review')
assert(confirm:find('self._undo_dialog = dialog\n    UIManager:show(dialog)',1,true))
print('PASS inspection counter on exact Undo, framed counter flag, prompt concealment, unrelated modal isolation, cancel/repaint, and existing dialog ownership')
