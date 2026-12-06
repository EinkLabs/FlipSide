-- Exercise the actual calendar-only functions with deterministic widget metrics.
-- Physical KOReader rendering is not simulated by these widget doubles.
local f=assert(io.open('lib/statistics/flipside_learning_audit.lua','rb'))
local source=f:read('*a'); f:close()
local function extract(a,b)
    local i=assert(source:find(a,1,true)); local j=assert(source:find(b,i+1,true)); return source:sub(i,j-1)
end
local allocated,freed=0,0
local Text={new=function(_,o)
    allocated=allocated+1
    return {getSize=function() return {w=math.ceil(utf8.len(o.text)*o.face*.56),h=math.ceil(o.face*1.1)} end,
        free=function() freed=freed+1 end}
end}
local size={border={window=1,button=1},padding={default=4,small=2}}
local env=setmetatable({require=function(n) assert(n=='ui/widget/textwidget'); return Text end,
    cFace=function(n) return n end, Size=size,
    VerticalGroup={new=function(_,o) return o end},
    cText=function(t,w,n) return {text=t,width=w,size=n} end,
    cBox=function(g,p) return g end,
    cButton=function(t,w,cb,o) return {text=t,width=w,callback=cb,opts=o} end,
    cRow=function(g) return g end,cGap=function()return 2 end,
    Device={screen={scaleBySize=function(_,n)return n end}},Blitbuffer={COLOR_LIGHT_GRAY=42}}, {__index=_G})
local api=assert(load(extract('    local function cFitSize(', '    local render\n')..[[
return {fit=cFitSize,stat=cStat,cell=cCell,legend=cLegend,heading=cPeriodHeading}
]],'calendar typography','t',env))()
local s=api.stat('Current streak','23',150); assert(s[1].size==23 and s[2].size==15)
assert(api.stat('Longest streak','1000',110)[1].size<=23)
local callback=function()end
for _,compact in ipairs({true,false}) do
    for _,state in ipairs({'studied','missed','rest','upcoming'}) do
        local c=api.cell(state,'31',48,callback,compact)
        assert(c.opts.size==(compact and 14 or 16))
        assert(c.opts.height==(compact and 29 or 31) and c.width==48 and c.callback==callback)
        assert(c.opts.background==(state=='studied' and 42 or nil))
        local mark=({studied='✓',missed='×',rest='—'})[state]
        assert(c.text=='31'..(mark and '\n'..mark or ''))
    end
end
assert(api.cell('studied','31',27,callback,true).opts.size==12)
assert(api.legend(400).size==14 and api.legend(300).size==12)
assert(api.heading(300,'December 2026',callback,callback)[2].size==18)
assert(api.fit('Mon',30,13,11)==13 and api.fit('Mon',19,13,11)==11)
assert(api.fit('1',40,16,14,16)==14)
assert(allocated==freed)
assert(source:find('cText(label,widths[i],cFitSize(label,widths[i],13,11)',1,true))
assert(source:find('end,{size=font_size,height=height,',1,true))
print('PASS calendar typography: enlarged labels/numerals, width and height fallback, marks/callbacks/geometry retained, probes freed')
