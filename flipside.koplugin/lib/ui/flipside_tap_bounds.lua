-- Private FlipSide controls: expand native TAP ranges without changing paint,
-- layout, callbacks, hold ranges, focus, or global KOReader widget classes.
local M={}
local Geom=require('ui/geometry')

-- Host is a completed row (pad >= 0) or a single-control frame (pad < 0,
-- excluding its border). Explicit button list: no discovery of other actions.
-- Physical button positions are read after painting, including RTL layouts.
function M.bind(host,buttons,pad,fill_edges)
    if not host or type(host.paintTo)~='function' or #buttons==0 then return host end
    pad=pad or 0
    local paint=host.paintTo
    local ranges={}
    for i=1,#buttons do ranges[i]=Geom:new{x=0,y=0,w=0,h=0} end
    host.paintTo=function(self,bb,x,y)
        local result=paint(self,bb,x,y)
        local size=self:getSize()
        local left,right=x-pad,x+size.w+pad
        local top,bottom=y-pad,y+size.h+pad
        local first,last,lo,hi
        -- Only trust complete, currently painted native button geometry.
        -- No expansion into another row, modal or a separator between actions.
        for i,b in ipairs(buttons) do
            local d=b.dimen
            if not d or type(d.x)~='number' or type(d.y)~='number'
                or not d.w or not d.h or d.w<=0 or d.h<=0
                or d.x<left or d.x+d.w>right or d.y<top or d.y+d.h>bottom then
                -- The host may have been moved or clipped. Never leave an
                -- expanded rectangle at its previous on-screen location.
                for j,button in ipairs(buttons) do
                    local taps=button.ges_events and button.ges_events.TapSelectButton
                    for _,range in ipairs(taps or {}) do
                        if range.ges=='tap' and range.range==ranges[j] then
                            range.range=button.dimen or Geom:new{x=0,y=0,w=0,h=0}
                        end
                    end
                end
                return result
            end
            if not lo or d.x<lo then first,lo=i,d.x end
            if not hi or d.x+d.w>hi then last,hi=i,d.x+d.w end
        end
        for i,b in ipairs(buttons) do
            local d=b.dimen
            local l=fill_edges and i==first and left or d.x
            local r=fill_edges and i==last and right or d.x+d.w
            local rect=ranges[i]
            rect.x,rect.y,rect.w,rect.h=l,top,r-l,bottom-top
            local taps=b.ges_events and b.ges_events.TapSelectButton
            if taps then
                for _,range in ipairs(taps) do
                    if range.ges=='tap' then range.range=rect end
                end
            end
        end
        return result
    end
    return host
end
return M
