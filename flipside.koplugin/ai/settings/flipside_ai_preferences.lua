-- Provider-independent local preferences, consumed by the dynamic prompt engine.
-- This module does not construct prompts, access credentials, or issue requests.
local M={}
M.fields={
    {field='definition_cefr',label='CEFR level',default='Auto',options={
        {value='Auto',label='Auto'}, {value='A1',label='A1'}, {value='A2',label='A2'},
        {value='B1',label='B1'}, {value='B2',label='B2'}, {value='C1',label='C1'}, {value='C2',label='C2'}}},
    {field='definition_type',label='Definition type',default='Contextual',options={
        {value='Dictionary',label='Quick'}, {value='General',label='General'},
        {value='Contextual',label='Contextual'}, {value='Mixed',label='Mixed'}}},
    {field='definition_length',label='Definition length',default='Standard',options={
        {value='Short',label='Short'}, {value='Standard',label='Standard'}, {value='Extended',label='Extended'}}},
    {field='definition_examples',label='Example sentences',default=0,options={
        {value=0,label='Off'}, {value=1,label='1'}, {value=2,label='2'}, {value=3,label='3'}}},
}
-- Migrate retired combinations to their former primary definition type.
local retired={Both='Contextual',['Contextual+Dictionary']='Contextual',['General+Dictionary']='General',['Both+Dictionary']='Contextual'}
local modes={
    Contextual={primary='Contextual',context=true,short='Context'},
    General={primary='General',context=true,short='General'},
    Dictionary={primary='Dictionary',context=true,short='Quick'},
    Mixed={primary='Mixed',context=true,short='Mixed'},
}
function M.mode(value) return modes[retired[value] or value] or modes.Contextual end
-- Mixed selects three independent prompt modes; never send it directly to a generator.
function M.isMixed(value) return value=='Mixed' end
function M.quantity(value,configured)
    if M.isMixed(value) then return 3 end
    return math.max(1,math.min(5,math.floor(tonumber(configured) or 1)))
end
function M.generationPlan(value,configured)
    if M.isMixed(value) then return {'Dictionary','General','Contextual'} end
    local slots={};for i=1,M.quantity(value,configured) do slots[i]=M.mode(value).primary end
    return slots
end
-- A Mixed job freezes the selected modes by slot. Never pass Mixed to a prompt.
function M.slotPreferences(p,slot)
    local out={};for k,v in pairs(p) do out[k]=v end
    if M.isMixed(p.definition_type) then
        out.definition_type=assert(M.generationPlan('Mixed')[slot],'invalid Mixed slot')
        out.manual_single_quick=out.definition_type=='Dictionary'
        out.manual_length_contract=true
    end
    return out
end
-- Advanced options share the same local configuration and never touch provider profiles.
M.advanced={}
for _,item in ipairs({
    {'part_of_speech','Part of speech',true}, {'synonyms','Synonyms',false},
    {'translation','Translation',false}, {'pronunciation','Pronunciation (IPA)',false},
    {'usage_notes','Usage notes',false}, {'collocations','Collocations',false},
    {'antonyms','Antonyms',false}, {'word_forms','Word forms',false},
}) do
    M.advanced[#M.advanced+1]={field='definition_'..item[1],label=item[2],default=item[3],
        options={{value=false,label='Off'},{value=true,label='On'}}}
end
local translation={field='definition_translation_language',label='Translation language',default='Portuguese (Brazilian)',options={}}
local Languages=require('flipside_ai_languages')
for _,id in ipairs(Languages.getAllIds()) do translation.options[#translation.options+1]={value=id,label=Languages.getDisplay(id)} end
function M.get(field)
    for _,spec in ipairs(M.fields) do if spec.field==field then return spec end end
    for _,spec in ipairs(M.advanced) do if spec.field==field then return spec end end
    if translation.field==field then return translation end
end
function M.valid(field,value)
    local spec=M.get(field)
    if not spec then return false end
    for _,option in ipairs(spec.options) do if value==option.value then return true end end
    return false
end
function M.display(field,value)
    local spec=M.get(field)
    if not spec then return nil end
    for _,option in ipairs(spec.options) do if value==option.value then return option.label end end
    return M.display(field,spec.default)
end
function M.normalize(out,data)
    local function normalize(spec)
        local value=data[spec.field]
        if spec.field=='definition_type' then value=retired[value] or value end
        if not M.valid(spec.field,value) then value=spec.default end
        out[spec.field]=value
    end
    for _,spec in ipairs(M.fields) do normalize(spec) end
    for _,spec in ipairs(M.advanced) do normalize(spec) end
    normalize(translation)
    return out
end
return M
