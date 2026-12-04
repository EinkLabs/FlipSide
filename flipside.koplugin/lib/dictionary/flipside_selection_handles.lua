-- FlipSide private selection handles overlay. No global event or UI changes.
local Device=require('device')
local Screen=Device.screen
local Geom=require('ui/geometry')
local function scaled(n) return math.max(1,Screen:scaleBySize(n)) end
-- Both the initial native hold and the interactive overlay use identical markers.
local function handle_centers(a,b,radius,w,h)
    local function point(r,left)
        if not r then return end
        -- Anchor the square inner corner exactly at the highlight's lower
        -- start/end corner. Clip at paint time rather than detach the tip.
        local ax=left and r.x or r.x+r.w
        local ay=r.y+r.h
        return {x=ax+(left and -radius or radius),y=ay+radius,
            left=left,text_y=r.y+r.h/2}
    end
    return point(a,true),point(b,false)
end
local function painter(BB,radius,kindle)
    -- Android-style drops: a circle with its upper inner quadrant filled.
    -- The start points up/right and the finish up/left. One mirrored mask
    -- is shared by the live and released handles. Solid black on e-ink;
    -- antialias only the curved perimeter, without a white halo.
    local mask={}
    for yy=-radius,radius-1 do
        local row={}
        for xx=-radius,radius-1 do
            local coverage=0
            for sy=0,7 do
                local dy=yy+(sy+0.5)/8
                for sx=0,7 do
                    local dx=xx+(sx+0.5)/8
                    if (dx>=0 and dy<0) or dx*dx+dy*dy<=radius*radius then
                        coverage=coverage+1
                    end
                end
            end
            if coverage>0 then row[#row+1]={x=xx,coverage=coverage} end
        end
        mask[#mask+1]={y=yy,pixels=row}
    end
    local black=BB.COLOR_BLACK:getColor8().a
    local scratch
    local function circle_pixels(bb,c)
        local cx,cy=math.floor(c.x+0.5),math.floor(c.y+0.5)
        local bw,bh=bb:getWidth(),bb:getHeight()
        for _,row in ipairs(mask) do
            local py=cy+row.y
            if py>=0 and py<bh then
                for _,p in ipairs(row.pixels) do
                    local px=cx+(c.left and p.x or -p.x-1)
                    if px>=0 and px<bw then
                        if p.coverage==64 then
                            bb:paintRect(px,py,1,1,BB.COLOR_BLACK)
                        else
                            local bg=bb:getPixel(px,py):getColor8().a
                            local level=math.floor((black*p.coverage+bg*(64-p.coverage))/64+0.5)
                            bb:paintRect(px,py,1,1,BB.Color8(level))
                        end
                    end
                end
            end
        end
    end
    local function circle(bb,c)
        if not kindle or not BB.new then return circle_pixels(bb,c) end
        -- Compose each antialiased handle in a small private buffer. No
        -- per-pixel writes to the live Kindle framebuffer during composition.
        if not scratch then
            local ok,out=pcall(BB.new,2*radius+1,2*radius+1,bb:getType())
            if not ok or not out then return circle_pixels(bb,c) end
            scratch=out
        end
        local cx,cy=math.floor(c.x+0.5),math.floor(c.y+0.5)
        local x,y=math.max(0,cx-radius),math.max(0,cy-radius)
        local right,bottom=math.min(bb:getWidth(),cx+radius+1),math.min(bb:getHeight(),cy+radius+1)
        local ww,hh=right-x,bottom-y
        if ww<=0 or hh<=0 then return end
        scratch:blitFrom(bb,0,0,x,y,ww,hh)
        circle_pixels(scratch,{x=cx-x,y=cy-y,left=c.left})
        bb:blitFrom(scratch,x,y,0,0,ww,hh)
    end
    return circle,function()
        if scratch then pcall(scratch.free,scratch);scratch=nil end
    end
end
local M={}
function M.centers(a,b)
    return handle_centers(a,b,scaled(7),Screen:getWidth(),Screen:getHeight())
end
function M.radius() return scaled(7) end
function M.painter()
    local BB=require('ffi/blitbuffer')
    return painter(BB,scaled(7),type(Device.isKindle)=='function' and Device:isKindle())
end
-- Temporary selection handles; the existing Save button is the confirmation.
local function create_selection_handles(spec,initial_drag)
    local ok, UI = pcall(require, 'ui/uimanager')
    local okc, Container = pcall(require, 'ui/widget/container/inputcontainer')
    local okg, Gesture = pcall(require, 'ui/gesturerange')
    local okb, BB = pcall(require, 'ffi/blitbuffer')
    if not (ok and okc and okg and okb) or not Container.extend or not Screen.getWidth then return false end
    local w,h=Screen:getWidth(),Screen:getHeight()
    -- Only Kindle needs this physical-contact guard and regional repaint policy.
    local kindle=type(Device.isKindle)=='function' and Device:isKindle()
    local function refresh_region()
        if kindle and spec.refreshRegion then return spec.refreshRegion() end
    end
    -- Kindle: let the previous EPDC update finish before submitting another
    -- selection frame. Never change the global display configuration.
    local function wait_display()
        if kindle and Screen.refreshWaitForLast then pcall(Screen.refreshWaitForLast,Screen) end
    end
    local radius=scaled(7)
    local hit_radius=scaled(kindle and 16 or 22)
    local function centers()
        local a,b=spec.boxes()
        return handle_centers(a,b,radius,w,h)
    end
    -- Physical refresh tracks only changed highlight rectangles and both
    -- old/new handles. Viewport movement invalidates the whole definition.
    local previous
    local function union(a,b)
        if not a then return b end
        if not b then return a end
        local x,y=math.min(a.x,b.x),math.min(a.y,b.y)
        return Geom:new{x=x,y=y,w=math.max(a.x+a.w,b.x+b.w)-x,h=math.max(a.y+a.h,b.y+b.h)-y}
    end
    local function clipped(x,y,r,b)
        x,y=math.max(0,math.floor(x)),math.max(0,math.floor(y))
        r,b=math.min(w,math.ceil(r)),math.min(h,math.ceil(b))
        if r>x and b>y then return Geom:new{x=x,y=y,w=r-x,h=b-y} end
    end
    local function circle_region(c)
        if c then return clipped(c.x-radius-2,c.y-radius-2,c.x+radius+3,c.y+radius+3) end
    end
    local function snapshot()
        local a,b=centers()
        local view,rects= nil,{}
        if spec.refreshSnapshot then view,rects=spec.refreshSnapshot() end
        local keyed={}
        for _,r in ipairs(rects or {}) do
            local k=table.concat({r.x,r.y,r.w,r.h},':')
            keyed[k]=r
        end
        return {view=view,rects=keyed,a=circle_region(a),b=circle_region(b)}
    end
    local function same_rect(a,b)
        return a==b or (a and b and a.x==b.x and a.y==b.y and a.w==b.w and a.h==b.h)
    end
    local function paint_region(force)
        local now=snapshot()
        local old=previous
        previous=now
        local region
        if force or not old or not spec.refreshSnapshot or now.view~=old.view then
            region=refresh_region()
            if old then region=union(union(region,old.a),old.b) end
            return union(union(region,now.a),now.b)
        end
        for k,r in pairs(old.rects) do if not now.rects[k] then region=union(region,r) end end
        for k,r in pairs(now.rects) do if not old.rects[k] then region=union(region,r) end end
        if not same_rect(old.a,now.a) then region=union(union(region,old.a),now.a) end
        if not same_rect(old.b,now.b) then region=union(union(region,old.b),now.b) end
        return region
    end
    local function repaint()
        if kindle then
            local region=paint_region(false)
            if not region then return end
            -- ui does not increment KOReader's partial-to-flash counter.
            -- Repaint lower layers to erase old handles; physical area is bounded.
            wait_display()
            UI:setDirty(spec.refreshOwner and spec.refreshOwner(region) or 'all','ui',region)
        else UI:setDirty('all','ui') end
    end
    local initial_a,initial_b=centers()
    if not initial_a and not initial_b then return false end
    local Overlay=Container:extend{modal=true,covers_fullscreen=false}
    function Overlay:init()
        self.dimen=Geom:new{x=0,y=0,w=w,h=h}
        self.ges_events={}
        for name,gesture in pairs{HandleTouch='touch',HandleTap='tap',HandleHold='hold',HandlePan='pan',HandleHoldPan='hold_pan',HandlePanRelease='pan_release',HandleHoldRelease='hold_release',HandleSwipe='swipe'} do
            self.ges_events[name]={Gesture:new{ges=gesture,range=self.dimen}}
        end
        self.key_events={CloseHandles={{'Back'}}}
    end
    local circle,free_circle=painter(BB,radius,kindle)
    function Overlay:paintTo(bb)
        if not spec.valid() then return end
        if spec.paint then
            local ok,err=pcall(spec.paint,bb)
            if not ok and spec.error then spec.error(err) end
        end
        local a,b=centers()
        if not a and not b then return end
        if a then circle(bb,a) end;if b then circle(bb,b) end
    end
    -- Recover tiny movements ONLY on a contact that started on a handle.
    -- Other touch sequences retain their native threshold and behavior.
    function Overlay:detachContact()
        if self.restore_contact then self.restore_contact();self.restore_contact=nil end
    end
    -- Three-state contact check: true = the same live finger, false =
    -- released/replaced/multitouch, nil = driver does not expose its state.
    -- A missing contact API must not be confused with a released finger.
    local function live_contact()
        local detector=Device.input and Device.input.gesture_detector
        local contacts=detector and detector.active_contacts
        if type(contacts)~='table' then return nil,nil end
        local c,count=nil,0
        for _,v in pairs(contacts) do
            if v.down and v.current_tev and v.current_tev.id~=-1 then c=v;count=count+1 end
        end
        return c,count
    end
    function Overlay:kindleContactAlive()
        if not kindle then return true end
        if self.kindle_released then return false end
        local c,count=live_contact()
        if count==nil then return nil end
        if count~=1 then return false end
        if c.buddy_contact and c.buddy_contact.down then return false end
        local id=c.current_tev.id
        if self.kindle_contact then
            return c==self.kindle_contact and id==self.kindle_contact_id
        end
        -- The touch event can arrive before the detector exposes its Contact.
        -- Bind on the first verified pan/edge check, never switch fingers later.
        self.kindle_contact,self.kindle_contact_id=c,id
        return true
    end
    function Overlay:attachContact(g)
        self:detachContact()
        if not self.side then return end
        local detector=Device.input and Device.input.gesture_detector
        local contacts=detector and detector.active_contacts
        if type(contacts)~='table' then return end
        local c,count=nil,0
        for _,v in pairs(contacts) do
            if v.down and v.current_tev and v.current_tev.id~=-1 then c=v;count=count+1 end
        end
        if kindle and count==1 and not self.kindle_contact then
            self.kindle_contact,self.kindle_contact_id=c,c.current_tev.id
        end
        if count~=1 or c.buddy_contact or not c.initial_tev or not c.state
            or (c.state~=c.tapState and c.state~=c.holdState) or not detector.PAN_THRESHOLD then return end
        local original=c.state
        local kind=original==c.holdState and 'hold_pan' or 'pan'
        local x,y=c.current_tev.x,c.current_tev.y
        local wrapped
        local function restore() if c.state==wrapped then c.state=original end end
        wrapped=function(contact,...)
            local t=contact.current_tev
            if self.finished or not self.side or not t or t.id==-1 or contact.buddy_contact or not contact.down then
                -- The raw contact may end before the modal receives its release gesture.
                if kindle then self.kindle_released=true;self:stopScroll() end
                restore();return original(contact,...)
            end
            local moved=t.x~=x or t.y~=y;x,y=t.x,t.y
            local dx,dy=t.x-contact.initial_tev.x,t.y-contact.initial_tev.y
            if moved and math.abs(dx)<detector.PAN_THRESHOLD and math.abs(dy)<detector.PAN_THRESHOLD then
                if kindle and type(contact.handlePan)=='function' then
                    local event=contact:handlePan()
                    if event and event.ges=='pan' then event.ges=kind end
                    return event
                end
                local direction=math.abs(dx)>=math.abs(dy) and (dx<0 and 'west' or 'east') or (dy<0 and 'north' or 'south')
                return {ges=kind,pos=Geom:new{x=t.x,y=t.y,w=0,h=0},time=t.timev,
                    direction=direction,distance=math.sqrt(dx*dx+dy*dy),relative={x=dx,y=dy}}
            end
            return original(contact,...)
        end
        c.state=wrapped;self.restore_contact=restore
    end
    function Overlay:stopScroll()
        self.edge_dir=nil;self.edge_pos=nil;self.edge_raw=nil;self.edge_entry_y=nil
        if self.edge_action then UI:unschedule(self.edge_action);self.edge_action=nil end
    end
    function Overlay:edgeDirection(pos,raw)
        local dir=spec.edge(pos,raw,self.side)
        -- After scrolling, the newly exposed last row can be clipped or
        -- shorter than its predecessor. Do not lose an armed edge just
        -- because its text geometry changed under the stationary finger.
        -- Moving back into the text by more than this small band still stops.
        if kindle and dir==0 and raw and self.edge_dir and self.edge_entry_y then
            if (raw.y-self.edge_entry_y)*self.edge_dir>=-scaled(8) then return self.edge_dir end
        end
        return dir
    end
    function Overlay:armScroll(pos,raw)
        if not spec.edge or not spec.scroll or not UI.scheduleIn or not UI.unschedule then return end
        if kindle then
            local alive=self:kindleContactAlive()
            if alive==false then self:stopScroll();return end
            -- Only drivers without contact introspection need a fallback
            -- budget. Verified live contact can scroll to the actual end.
            -- The native release gesture still cancels the fallback timer.
            if raw and (raw.x~=self.kindle_raw_x or raw.y~=self.kindle_raw_y) then
                self.kindle_raw_x,self.kindle_raw_y=raw.x,raw.y
                self.kindle_budget=12
            end
            if alive==nil and (self.kindle_budget or 0)<=0 then self:stopScroll();return end
        end
        local ok_edge,dir=pcall(self.edgeDirection,self,pos,raw)
        if not ok_edge then self:stopScroll();if spec.error then spec.error(dir) end;return end
        if dir==0 then self:stopScroll();return end
        if self.edge_dir~=dir then self:stopScroll() end
        self.edge_dir=dir;self.edge_pos=pos;self.edge_raw=raw
        if not self.edge_entry_y and raw then self.edge_entry_y=raw.y end
        if self.edge_action then return end
        local function tick()
            if self.edge_action~=tick then return end
            if self.finished or not self.side or not spec.valid() or not self.edge_pos then self:stopScroll();return end
            if kindle then
                local alive=self:kindleContactAlive()
                if alive==false then
                    self:stopScroll();self:releaseDrag(nil);return
                end
                if self.pending_drag then UI:scheduleIn(0.15,tick);return end
                if alive==nil then
                    if (self.kindle_budget or 0)<=0 then self:stopScroll();return end
                    self.kindle_budget=self.kindle_budget-1
                end
            end
            local ok,changed=pcall(spec.scroll,self.side,self.edge_dir,self.edge_pos,self.edge_raw)
            if not ok or not changed then
                if not ok and spec.error then spec.error(changed) end
                self:stopScroll();return
            end
            if kindle then self.kindle_scrolled=true end
            repaint()
            -- Recheck the native contact before every subsequent step.
            UI:scheduleIn(kindle and 0.32 or 0.25,tick)
        end
        self.edge_action=tick
        UI:scheduleIn(kindle and 0.34 or 0.18,tick)
    end
    function Overlay:cancelDragFrame()
        self.pending_drag=nil
        if self.drag_frame then UI:unschedule(self.drag_frame);self.drag_frame=nil end
    end
    function Overlay:finish(action)
        if self.finished then return true end
        self.finished=true
        self:cancelDragFrame()
        self:stopScroll()
        self:detachContact()
        local region=kindle and paint_region(true)
        wait_display()
        local flip_action=action=='flipside' and spec.valid()
        local keep=action=='save' or action=='lookup'
        if spec.release then
            local ok,err=pcall(spec.release,keep)
            if not ok and spec.error then spec.error(err) end
        end
        if (not action or action=='flipside') and spec.valid() then spec.cancel() end
        if kindle then UI:close(self,'ui',region) else UI:close(self) end
        if flip_action and spec.flipside then
            spec.flipside()
        elseif action and spec.valid() then
            if action=='save' then spec.save()
            elseif action=='lookup' then spec.confirm() end
        end
        return true
    end
    function Overlay:onCloseHandles() return self:finish(false) end
    function Overlay:onCloseWidget()
        free_circle()
        self:cancelDragFrame()
        self:stopScroll()
        self:detachContact()
        if not self.finished then
            self.finished=true
            if spec.release then
                local ok,err=pcall(spec.release,false)
                if not ok and spec.error then spec.error(err) end
            end
            if spec.valid() then spec.cancel() end
        end
    end
    function Overlay:choose(p)
        if not p then return end
        local a,b=centers();if not a and not b then return end
        local function dist(c) return c and ((c.x-p.x)^2+(c.y-p.y)^2) or math.huge end
        local da,db=dist(a),dist(b)
        if math.min(da,db)>hit_radius^2 then return end
        local c=da<=db and a or b
        self.side=da<=db and 'start' or 'finish'
        self.browse_start=nil;self.browse_last=nil
        local target=spec.dragPoint and spec.dragPoint(self.side)
        self.dx=p.x-(target and target.x or c.x)
        self.dy=p.y-(target and target.y or c.text_y)
        self.touch_x,self.touch_y=p.x,p.y
    end
    function Overlay:onHandleTouch(_,g)
        if kindle and self.side and self.pending_drag then self:flushDrag(true) end
        self:cancelDragFrame();self:stopScroll();if kindle then self:detachContact() end;self.side=nil; self.moved=false
        if kindle then
            self.kindle_released=nil;self.kindle_contact=nil;self.kindle_contact_id=nil;self.kindle_budget=0;self.kindle_scrolled=nil
            self.kindle_raw_x,self.kindle_raw_y=nil,nil
        end
        self.last_drag_x,self.last_drag_y=nil,nil
        self.browse_last=nil
        self.browse_start=kindle and spec.canBrowseAt and spec.canBrowseAt(g.pos) and {x=g.pos.x,y=g.pos.y} or nil
        if spec.actionAt and spec.actionAt(g.pos) then return true end
        self:choose(g.pos);self:attachContact(g);return true
    end
    function Overlay:onHandleHold(_,g)
        if not self.side then self:choose(g.pos) end
        if not self.side and spec.lookupAt and spec.lookupAt(g.pos) then return self:finish('lookup') end
        self:attachContact(g);return true
    end
    -- Only Kindle needs to coalesce physical updates. Every raw coordinate
    -- is accepted, but at most one pending frame is painted. The newest
    -- coordinate replaces the older one; release always commits the last one.
    function Overlay:applyDrag(p,final)
        if not self.side or not spec.valid() then return false end
        local pos={x=p.x-self.dx,y=p.y-self.dy}
        local adjust_pos=pos
        if kindle and not final and self.kindle_scrolled and self.edge_dir and spec.dragPoint then
            local ok,dir=pcall(self.edgeDirection,self,pos,p)
            if ok and dir==self.edge_dir then
                -- A tiny motion while still at the edge should change the
                -- character within the revealed row, not jump back a row.
                local ok_point,point=pcall(spec.dragPoint,self.side)
                if ok_point and point then adjust_pos={x=pos.x,y=point.y} end
            end
        end
        local ok,changed=pcall(spec.adjust,self.side,adjust_pos)
        if ok and changed then repaint() end
        if not ok and spec.error then spec.error(changed) end
        if not final then self:armScroll(pos,{x=p.x,y=p.y}) end
        return ok and changed
    end
    function Overlay:flushDrag(final)
        local p=self.pending_drag
        self:cancelDragFrame()
        if p then return self:applyDrag(p,final) end
    end
    function Overlay:drag(g)
        if not g or not g.pos then return true end
        if not self.side then
            if self.browse_start then self.browse_last={x=g.pos.x,y=g.pos.y} end
            return true
        end
        self.browse_start=nil;self.browse_last=nil
        local p=g.pos
        if p.x==self.touch_x and p.y==self.touch_y and not self.moved then return true end
        if not spec.valid() then return self:finish(false) end
        -- Duplicate samples are not movement. After automatic scrolling they
        -- must not re-map the endpoint to an earlier row or starve the timer.
        if kindle and self.moved and p.x==self.last_drag_x and p.y==self.last_drag_y then return true end
        self.moved=true
        self.last_drag_x,self.last_drag_y=p.x,p.y
        if not kindle or not UI.scheduleIn or not UI.unschedule then
            self:applyDrag(p,false);return true
        end
        -- An old edge timer must not scroll when the new finger position
        -- has already left the edge, even if its frame has not been painted.
        if self.edge_dir and spec.edge then
            local ok,dir=pcall(self.edgeDirection,self,{x=p.x-self.dx,y=p.y-self.dy},p)
            if not ok or dir~=self.edge_dir then self:stopScroll() end
        end
        self.pending_drag={x=p.x,y=p.y}
        if not self.drag_frame then
            local function frame()
                if self.drag_frame~=frame then return end
                self.drag_frame=nil
                if self.finished or not self.side or not spec.valid() then self.pending_drag=nil;return end
                -- If lift was seen before the UI release event, commit once without arming scroll.
                if self:kindleContactAlive()==false and self.kindle_contact then
                    self.kindle_released=true
                    self:stopScroll();self:flushDrag(true);return
                end
                self:flushDrag(false)
            end
            self.drag_frame=frame
            UI:scheduleIn(0.09,frame)
        end
        return true
    end
    function Overlay:onHandlePan(_,g) return self:drag(g) end
    function Overlay:onHandleHoldPan(_,g) return self:drag(g) end
    function Overlay:releaseDrag(g)
        local p=g and (g.end_pos or g._end_pos or (not kindle or not self.kindle_scrolled) and g.pos)
        -- A release at the original touch point after a pan is stale on some input paths.
        if kindle and self.kindle_scrolled and not self.pending_drag then p=nil end
        if kindle and self.moved and p and p.x==self.touch_x and p.y==self.touch_y
                and (self.last_drag_x~=p.x or self.last_drag_y~=p.y) then p=nil end
        -- Repeated release coordinates are not a new movement. Do not
        -- remap the last point after the timer has revealed more lines.
        if kindle then
            local had_side=self.side~=nil
            self.kindle_released=true
            self:stopScroll()
            if had_side and p and (p.x~=self.last_drag_x or p.y~=self.last_drag_y)
                and (self.moved or p.x~=self.touch_x or p.y~=self.touch_y) then
                self.pending_drag={x=p.x,y=p.y}
            end
            self:flushDrag(true)
            -- flushDrag already enqueues the changed final frame; no extra refresh.
        elseif p and (p.x~=self.last_drag_x or p.y~=self.last_drag_y) then self:drag({pos=p}) end
        self:stopScroll();self.side=nil;self:detachContact();return true
    end
    function Overlay:onHandlePanRelease(_,g)
        if not self.side and self.browse_start and self.browse_last and spec.browse and spec.valid() then
            local dx=self.browse_last.x-self.browse_start.x
            local dy=self.browse_last.y-self.browse_start.y
            self.browse_start=nil;self.browse_last=nil
            if math.abs(dy)>=scaled(16) and math.abs(dy)>math.abs(dx) then
                local ok,changed=pcall(spec.browse,dy<0 and 1 or -1)
                if ok and changed then repaint() elseif not ok and spec.error then spec.error(changed) end
                return true
            end
        end
        return self:releaseDrag(g)
    end
    function Overlay:onHandleHoldRelease(_,g) return self:releaseDrag(g) end
    function Overlay:onHandleSwipe(_,g)
        if not self.side and self.browse_start and spec.browse and spec.valid() then
            self.browse_start=nil
            local dir=g.direction=='north' and 1 or g.direction=='south' and -1
            if dir then
                local ok,changed=pcall(spec.browse,dir)
                if ok and changed then repaint() elseif not ok and spec.error then spec.error(changed) end
                return true
            end
        end
        if self.side and (g.end_pos or g._end_pos) then return self:releaseDrag(g) end
        if kindle and self.side then return self:releaseDrag(nil) end
        self:stopScroll();self.side=nil;self:detachContact();return true
    end
    function Overlay:onHandleTap(_,g)
        local p=g.pos
        local action=spec.actionAt and spec.actionAt(p)
        if action=='save' or action=='flipside' then return self:finish(action) end
        if self.side then
            if kindle then return self:releaseDrag(g) end
            self:drag(g);self:stopScroll();self.side=nil;self:detachContact();return true
        end
        -- An ordinary tap dismisses the handles AND the selection, not confirms it.
        return self:finish(false)
    end
    local overlay=Overlay:new{_fs_dictionary_selection_parent=spec.dictionary_parent}
    if kindle then
        if spec.onOpen then spec.onOpen() end
        local region=paint_region(true)
        wait_display()
        UI:setDirty(spec.refreshOwner and spec.refreshOwner(region) or 'all','ui',region)
        UI:show(overlay)
    else
        UI:show(overlay,'ui')
        if spec.onOpen then spec.onOpen() end
    end
    if initial_drag then
        local raw,pos=initial_drag.raw,initial_drag.pos
        overlay.side=initial_drag.side
        overlay.dx=raw.x-pos.x;overlay.dy=raw.y-pos.y
        overlay.touch_x,overlay.touch_y=raw.x,raw.y
        overlay.last_drag_x,overlay.last_drag_y=raw.x,raw.y
        overlay.moved=true
        overlay:attachContact({pos=raw})
        overlay:armScroll(pos,raw)
    end
    return true
end

return setmetatable(M,{__call=function(_,...) return create_selection_handles(...) end})
