-- FlipSide menu typography. One upright family and one nominal point size.
-- Content fonts and KOReader-wide settings are independent. Native widget
-- substitution is synchronous, exception-safe and never installed globally.
local M={BOLD=false, ITALIC=false, MIN_SIZE=12, MAX_SIZE=28}
local SETTING='flipside_ui_font_size'
function M.defaultSize()
    local ok,d=pcall(require,'device')
    return ok and d and type(d.isKindle)=='function' and d:isKindle() and 22 or 17
end
function M.configuredSize()
    local cfg=rawget(_G,'G_reader_settings')
    local n=cfg and type(cfg.readSetting)=='function' and tonumber(cfg:readSetting(SETTING))
    if n and n>=M.MIN_SIZE and n<=M.MAX_SIZE then return math.floor(n) end
end
function M.size()
    return M.configuredSize() or M.defaultSize()
end
function M.setSize(n)
    local cfg=rawget(_G,'G_reader_settings')
    if not cfg then return false end
    n=tonumber(n); if not n then return false end
    n=math.max(M.MIN_SIZE,math.min(M.MAX_SIZE,math.floor(n)))
    cfg:saveSetting(SETTING,n);cfg:flush();return true
end
function M.resetSize() return M.setSize(M.defaultSize()) end
-- Existing menu consumers read SIZE dynamically; explicit content sizes
-- passed to face() are deliberately not scaled.
setmetatable(M,{__index=function(_,k) if k=='SIZE' then return M.size() end end})
function M.name()
    local bridge=package.loaded.flipside_flashcard_typography
    if bridge and type(bridge.name)=='function' then
        local ok,name=pcall(bridge.name)
        if ok and type(name)=='string' and name~='' then return name end
    end
    return 'cfont'
end
function M.face(size,key)
    local Font=require('ui/font')
    local n=size or M.SIZE
    local ok,face=pcall(Font.getFace,Font,key or M.name(),n)
    if ok and face then return face end
    return Font:getFace('cfont',n)
end
-- Include native title, pager, bold and italic roles, but never symbol fonts.
local roles={cfont=true,smallinfofont=true,infont=true,smalltfont=true,
    x_smalltfont=true,x_smallinfofont=true,xx_smallinfofont=true,tfont=true,
    infofont=true,largeinfofont=true,ffont=true,smallffont=true,pgfont=true,
    smallinfofontbold=true,infofontbold=true,cfontbold=true,tfontbold=true,
    cfontitalic=true,infofontitalic=true,smallinfofontitalic=true,
    ['NotoSans-Italic.ttf']=true,['NotoSans-BoldItalic.ttf']=true}
-- Normalize the explicit button options as well as implicit font roles.
-- Do not traverse arbitrary widget objects or edit caller-owned tables.
local function copy(t)
    local out={}; for k,v in pairs(t) do out[k]=v end; return out
end
local function menuOptions(options,key)
    local o=copy(options or {})
    if o.text_font_face or o.text_font_size or o.text_font_bold~=nil then
        o.text_font_face=key; o.text_font_size=M.SIZE; o.text_font_bold=false
    end
    if type(o.buttons)=='table' then
        o.buttons=copy(o.buttons)
        for i,row in ipairs(o.buttons) do
            if type(row)=='table' then
                local r=copy(row);o.buttons[i]=r
                for j,button in ipairs(row) do
                    if type(button)=='table' and button.text~=nil and not button.icon then
                        local b=copy(button);r[j]=b
                        b.font_face=key;b.font_size=M.SIZE;b.font_bold=false;b.italic=false
                    end
                end
            end
        end
    end
    return o
end
local function popup(class,w)
    if class==package.loaded['ui/widget/confirmbox'] and w.icon=='notice-question' then
        w=require('flipside_dialog_design').withoutQuestion(w)
    end
    if (class==package.loaded['ui/widget/confirmbox'] or class==package.loaded['ui/widget/infomessage']
            or class==package.loaded['ui/widget/buttondialog']) and w.movable
            and package.loaded['ui/widget/container/framecontainer'] then
        require('flipside_ai_smooth_frame').attachPopupTree(w)
    end
    if class==package.loaded["ui/widget/buttondialog"] then
        local ok,ui=pcall(require,"ui/uimanager")
        if ok then return require("flipside_popup_dismiss").native(w,ui) end
    end
    return w
end
function M.native(class,options)
    local key=M.name()
    options=menuOptions(options,key)
    -- Some background-only test harnesses and early startup paths have no UI font.
    local available,Font=pcall(require,'ui/font')
    if not available or type(Font.getFace)~='function' then return popup(class,class:new(options)) end
    local original=Font.getFace
    Font.getFace=function(self,name,size,index)
        if roles[name] then
            local ok,face=pcall(original,self,key,M.SIZE,index)
            if ok and face then return face end
            return original(self,'cfont',M.SIZE,index)
        end
        return original(self,name,size,index)
    end
    local ok,result=pcall(class.new,class,options)
    Font.getFace=original
    if not ok then error(result,0) end
    return popup(class,result)
end
-- Local constructor adapter; the underlying KOReader class is untouched.
function M.class(class)
    return setmetatable({new=function(_,opts) return M.native(class,opts) end},{__index=class})
end
return M
