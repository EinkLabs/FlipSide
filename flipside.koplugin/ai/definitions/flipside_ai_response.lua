-- Stage 4: provider-independent JSON response schema and request contract. The storage adapter
-- intentionally retains the existing version-1 string format and display IDs.
local M={}
local specs={
    {'examples','Examples','array','short example sentences'},
    {'synonyms','Synonyms','array','up to 3 interchangeable equivalents of the selected sense and grammatical function; not merely related objects, materials, categories or associated words'},
    {'translation','Translation','string','concise translation'},
    {'pronunciation','Pronunciation','string','IPA of the original target, not of its translation or definition'},
    {'usage_notes','Usage notes','string','brief accurate register or usage guidance; do not invent restrictions'},
    {'collocations','Collocations','array','up to 3 natural collocations with the target or its legitimate inflection in the selected sense'},
    {'antonyms','Antonyms','array','up to 3 genuine opposites of the selected sense; no merely different or unrelated words; never use the same item as a synonym'},
    {'word_forms','Word forms','array','relevant real inflected or derived forms of the target, not invented forms or merely related words'},
}
-- Stable English grammatical categories, independent of explanation language.
local lexical={synonyms=true,antonyms=true,collocations=true,word_forms=true}
local capped={synonyms=true,antonyms=true,collocations=true}
local posNames={'noun','verb','adjective','adverb','pronoun','preposition','conjunction','determiner','article','interjection','numeral','particle','phrasal verb','idiom','phrase','prefix','suffix','abbreviation'}
local posMap={['n']='noun',['v']='verb',adj='adjective',adv='adverb',prep='preposition',pron='pronoun',conj='conjunction',det='determiner',
    ['proper noun']='noun',['countable noun']='noun',['uncountable noun']='noun',['plural noun']='noun',
    ['transitive verb']='verb',['intransitive verb']='verb',['auxiliary verb']='verb',['modal verb']='verb',
    ['past tense verb']='verb',['past-tense verb']='verb',['present tense verb']='verb',['past participle verb']='verb',
    ['adjetivo']='adjective',['verbo']='verb',['substantivo']='noun',['advérbio']='adverb',
    ['pronome']='pronoun',['preposição']='preposition',['conjunção']='conjunction',['artigo']='article',
    ['interjeição']='interjection',['numeral']='numeral',['partícula']='particle',['expressão']='phrase'}
for _,v in ipairs(posNames) do posMap[v]=v end
local qualifiers={['past tense']=true,['present tense']=true,['future tense']=true,['simple past']=true,['past simple']=true,['past participle']=true,['present participle']=true,gerund=true,infinitive=true,transitive=true,intransitive=true,['third person singular']=true,singular=true,plural=true,countable=true,uncountable=true,comparative=true,superlative=true}
local function normalizePos(v)
    v=v:lower():gsub('%.$','')
    if posMap[v] then return posMap[v] end
    local base,q=v:match('^(.-),%s*(.+)$')
    if not base then base,q=v:match('^(.-)%s*%(([^()]+)%)$') end
    if base and qualifiers[q] then return posMap[base] end
end
M.normalizePos=normalizePos
-- A single explicit output contract shared by initial, additional, grouped
-- and recovery requests. These are generation instructions, not new gates.
function M.modeContract(mode,lang,singleQuick)
    mode=require('flipside_ai_preferences').mode(mode).primary
    if mode=='Dictionary' and singleQuick then
        return ' MODE CONTRACT — INDIVIDUAL QUICK: Return one complete, concise dictionary-style definition as a JSON string, not an array or a list of aliases. Preserve the exact contextual sense, grammatical function and inflection. Use a natural independently useful phrase or short explanation; internal commas are punctuation, never list separators. Follow the requested word-count range and CEFR. No scene retelling or examples inside definition. Keep optional fields separate. '
    end
    local example=''
    if lang=='English' then
        example=' For illustration only, for bank in "She sat on the bank of the river", '
        if mode=='Dictionary' then example=example..'the definition is ["river edge", "land by the river"].'
        elseif mode=='General' then example=example..'the definition is "The land next to a river or lake."'
        else example=example..'the definition is "The land beside the river where she sat."' end
        example=example..' This example is not the requested word or a vocabulary-level template.'
    end
    if mode=='Dictionary' then
        return ' MODE CONTRACT — QUICK: Return a JSON array in the definition field. Each element is an independently meaningful word or short phrase, not a complete dictionary definition or explanatory sentence. Prefer 1–5 words per element; use a slightly longer plain-language phrase only if necessary for accuracy and the selected CEFR. One good gloss is enough; prefer fewer glosses over filler. No scene retelling, no examples inside definition. Keep requested optional fields separate.'..example..' '
    elseif mode=='General' then
        return ' MODE CONTRACT — GENERAL: Return one complete, standalone learner-dictionary explanation as a string. Use context ONLY to select the correct sense and part of speech. The definition must work in another sentence using that sense; do not refer to this scene, its people, objects, or events as particular instances. No comma-separated synonym list.'..example..' '
    end
    return ' MODE CONTRACT — CONTEXTUAL: Return one explanatory string of what the target means in the supplied sentence. When the sentence supplies a relevant concrete clue, connect the meaning to that actual referent, action, object, or situation (without retelling the whole sentence). Use the local clue, not just a generic dictionary definition. Never invent contextual details; when no useful clue is available, give the accurate sense plainly. No comma-separated synonym list.'..example..' '
end
function M.instructions(p,lang)
    local m=require('flipside_ai_preferences').mode(p.definition_type)
    local gloss='array of 1 to 8 distinct, short dictionary glosses (words or brief phrases, no internal commas, no numbering, no full sentences, no terminal punctuation; at most 8 whitespace-separated words and 120 UTF-8 bytes per gloss; in the definition language; give natural equivalents or concise paraphrases of ONLY the contextual sense; prefer 2 to 5 useful equivalents where available, fewer when accuracy requires; never fill the list with unrelated literal, figurative or specialized senses; order by closest contextual fit; all glosses must preserve the grammatical function and inflection of the target in the sentence, even when part_of_speech is not requested; if no usable context exists, use only the most common sense)'
    local fields={'"headword": exact original target string','"definition": '..(m.primary=='Dictionary' and not p.manual_single_quick and gloss or 'definition string')}
    if p.definition_part_of_speech then fields[#fields+1]='"part_of_speech": REQUIRED single lowercase English category ('..table.concat(posNames,', ')..'); no tense, inflection, multiple categories or explanations; identify the category of this sense, not the base word in a different sense' end
    for _,s in ipairs(specs) do
        local k=s[1]
        if (k=='examples' and p.definition_examples>0) or (k~='examples' and p['definition_'..k]) then
            local description=s[4]
            if lexical[k] then description=description..'; if no valid entries exist, return ["none"] alone, never invent entries' end
            if k=='examples' then description='exactly '..p.definition_examples..' short example sentence(s) in '..lang..' (one distinct complete sentence per array element, without numbering, bullets or line breaks)' end
            if k=='translation' then
                local level=p.definition_cefr or 'Auto'
                -- Source language is inferred from the target and source context;
                -- the independently chosen definition language is not evidence.
                description=description..' into '..p.definition_translation_language..'; translate the selected sense, not an unrelated sense or a status message. Identify the original language of the target using the source sentence and context, not the chosen definition language. If the original language matches the requested translation language (including regional variants of the same language), return one short, natural semantic equivalent of the selected sense in that language instead of repeating the headword. Prefer a genuine interchangeable synonym, or a brief accurate paraphrase if no suitable synonym exists. Preserve grammatical function, relevant inflection, register and context. '..(level=='Auto' and 'For this same-language equivalent, use the simplest natural wording that preserves the sense.' or 'For this same-language equivalent, use vocabulary and grammar at or below CEFR '..level..'; prefer a simple phrase over a harder synonym.')..' Never invent a synonym or switch senses. If the languages differ or the original language cannot be determined confidently, give the normal concise translation into the requested language without imposing the CEFR ceiling on it.'
            end
            fields[#fields+1]='"'..k..'": '..s[3]..' ('..description..')'
        end
    end
    return M.modeContract(p.definition_type,lang,p.manual_single_quick)..'Output exactly one valid JSON object, with double-quoted keys and strings. No markdown or commentary. Use JSON arrays of strings for array fields, never a single joined string. Requested fields: '..table.concat(fields,'; ')..'. Omit all unrequested fields. Never repeat entries within a list. Use correct capitalization and terminal punctuation for definitions, examples and usage notes'..(p.manual_single_quick and '' or ' (except individual dictionary glosses, which are formatted together by the plugin)')..'. Do not add sentence punctuation to IPA or word lists. Keep the JSON response below 4000 UTF-8 bytes and each formatted meaning below 1500 UTF-8 bytes. Do not use " | " inside a field. '
end
local function clean(v)
    if type(v)~='string' or #v>1800 then return nil end
    -- Existing storage normalizes whitespace and strips markdown bold markers.
    -- Reject ambiguous separators instead of silently converting a field into
    -- another field when the saved viewer reads the compatibility string.
    v=v:gsub('[%z\1-\8\11\12\14-\31\127]',' '):gsub('%s+',' '):match('^%s*(.-)%s*$')
    if v=='' or v:find(' | ',1,true) or v:find('**',1,true) then return nil end
    return v
end
-- Quick output is a presentation format, not a linguistic gate. Accept a
-- string or array, normalize harmless formatting, and keep every distinct
-- usable gloss irrespective of its CEFR rank, punctuation or word count.
-- LuaJIT string.upper is ASCII-only. Use simple Unicode casing for the
-- cased scripts supported by the language selector, without a runtime dependency.
local initialCase
local function capitalizeGloss(text)
    local first=text:match('^[%z\1-\127\194-\244][\128-\191]*')
    if not first then return text end
    if #first==1 then return first:upper()..text:sub(2) end
    if not initialCase then
        initialCase={}
        local pairsUTF8=
    "µΜàÀáÁâÂãÃäÄåÅæÆçÇèÈéÉêÊëËìÌíÍîÎïÏðÐñÑòÒóÓôÔõÕöÖøØùÙúÚûÛüÜýÝþÞÿŸāĀăĂąĄ" ..
    "ćĆĉĈċĊčČďĎđĐēĒĕĔėĖęĘěĚĝĜğĞġĠģĢĥĤħĦĩĨīĪĭĬįĮıIĳĲĵĴķĶĺĹļĻľĽŀĿłŁńŃņŅňŇŋŊōŌ" ..
    "ŏŎőŐœŒŕŔŗŖřŘśŚŝŜşŞšŠţŢťŤŧŦũŨūŪŭŬůŮűŰųŲŵŴŷŶźŹżŻžŽſSƀɃƃƂƅƄƈƇƌƋƒƑƕǶƙƘƚȽƞȠ" ..
    "ơƠƣƢƥƤƨƧƭƬưƯƴƳƶƵƹƸƽƼƿǷǅǄǆǄǈǇǉǇǋǊǌǊǎǍǐǏǒǑǔǓǖǕǘǗǚǙǜǛǝƎǟǞǡǠǣǢǥǤǧǦǩǨǫǪǭǬǯǮ" ..
    "ǲǱǳǱǵǴǹǸǻǺǽǼǿǾȁȀȃȂȅȄȇȆȉȈȋȊȍȌȏȎȑȐȓȒȕȔȗȖșȘțȚȝȜȟȞȣȢȥȤȧȦȩȨȫȪȭȬȯȮȱȰȳȲȼȻȿⱾɀⱿ" ..
    "ɂɁɇɆɉɈɋɊɍɌɏɎͱͰͳͲͷͶͻϽͼϾͽϿάΆέΈήΉίΊαΑβΒγΓδΔεΕζΖηΗθΘιΙκΚλΛμΜνΝξΞοΟπΠρΡςΣσΣ" ..
    "τΤυΥφΦχΧψΨωΩϊΪϋΫόΌύΎώΏϐΒϑΘϕΦϖΠϗϏϙϘϛϚϝϜϟϞϡϠϣϢϥϤϧϦϩϨϫϪϭϬϯϮϰΚϱΡϲϹϳͿϵΕϸϷϻϺ" ..
    "аАбБвВгГдДеЕжЖзЗиИйЙкКлЛмМнНоОпПрРсСтТуУфФхХцЦчЧшШщЩъЪыЫьЬэЭюЮяЯѐЀёЁђЂ" ..
    "ѓЃєЄѕЅіІїЇјЈљЉњЊћЋќЌѝЍўЎџЏѡѠѣѢѥѤѧѦѩѨѫѪѭѬѯѮѱѰѳѲѵѴѷѶѹѸѻѺѽѼѿѾҁҀҋҊҍҌҏҎґҐғҒ" ..
    "ҕҔҗҖҙҘқҚҝҜҟҞҡҠңҢҥҤҧҦҩҨҫҪҭҬүҮұҰҳҲҵҴҷҶҹҸһҺҽҼҿҾӂӁӄӃӆӅӈӇӊӉӌӋӎӍӏӀӑӐӓӒӕӔӗӖәӘ" ..
    "ӛӚӝӜӟӞӡӠӣӢӥӤӧӦөӨӫӪӭӬӯӮӱӰӳӲӵӴӷӶӹӸӻӺӽӼӿӾԁԀԃԂԅԄԇԆԉԈԋԊԍԌԏԎԑԐԓԒԕԔԗԖԙԘԛԚԝԜԟԞ" ..
    "ԡԠԣԢԥԤԧԦԩԨԫԪԭԬԯԮაᲐბᲑგᲒდᲓეᲔვᲕზᲖთᲗიᲘკᲙლᲚმᲛნᲜოᲝპᲞჟᲟრᲠსᲡტᲢუᲣფᲤქᲥღᲦყᲧშᲨჩᲩცᲪ" ..
    "ძᲫწᲬჭᲭხᲮჯᲯჰᲰჱᲱჲᲲჳᲳჴᲴჵᲵჶᲶჷᲷჸᲸჹᲹჺᲺჽᲽჾᲾჿᲿᲀВᲁДᲂОᲃСᲄТᲅТᲆЪᲇѢᲈꙊḁḀḃḂḅḄḇḆḉḈḋḊḍḌ" ..
    "ḏḎḑḐḓḒḕḔḗḖḙḘḛḚḝḜḟḞḡḠḣḢḥḤḧḦḩḨḫḪḭḬḯḮḱḰḳḲḵḴḷḶḹḸḻḺḽḼḿḾṁṀṃṂṅṄṇṆṉṈṋṊṍṌṏṎṑṐṓṒ" ..
    "ṕṔṗṖṙṘṛṚṝṜṟṞṡṠṣṢṥṤṧṦṩṨṫṪṭṬṯṮṱṰṳṲṵṴṷṶṹṸṻṺṽṼṿṾẁẀẃẂẅẄẇẆẉẈẋẊẍẌẏẎẑẐẓẒẕẔẛṠạẠ" ..
    "ảẢấẤầẦẩẨẫẪậẬắẮằẰẳẲẵẴặẶẹẸẻẺẽẼếẾềỀểỂễỄệỆỉỈịỊọỌỏỎốỐồỒổỔỗỖộỘớỚờỜởỞỡỠợỢụỤủỦ" ..
    "ứỨừỪửỬữỮựỰỳỲỵỴỷỶỹỸỻỺỽỼỿỾἀἈἁἉἂἊἃἋἄἌἅἍἆἎἇἏἐἘἑἙἒἚἓἛἔἜἕἝἠἨἡἩἢἪἣἫἤἬἥἭἦἮἧἯἰἸ" ..
    "ἱἹἲἺἳἻἴἼἵἽἶἾἷἿὀὈὁὉὂὊὃὋὄὌὅὍὑὙὓὛὕὝὗὟὠὨὡὩὢὪὣὫὤὬὥὭὦὮὧὯὰᾺάΆὲῈέΈὴῊήΉὶῚίΊὸῸόΌ" ..
    "ὺῪύΎὼῺώΏᾰᾸᾱᾹιΙῐῘῑῙῠῨῡῩῥῬⱡⱠⱥȺⱦȾⱨⱧⱪⱩⱬⱫⱳⱲⱶⱵꙁꙀꙃꙂꙅꙄꙇꙆꙉꙈꙋꙊꙍꙌꙏꙎꙑꙐꙓꙒꙕꙔꙗꙖꙙꙘꙛꙚꙝꙜ" ..
    "ꙟꙞꙡꙠꙣꙢꙥꙤꙧꙦꙩꙨꙫꙪꙭꙬꚁꚀꚃꚂꚅꚄꚇꚆꚉꚈꚋꚊꚍꚌꚏꚎꚑꚐꚓꚒꚕꚔꚗꚖꚙꚘꚛꚚꜣꜢꜥꜤꜧꜦꜩꜨꜫꜪꜭꜬꜯꜮꜳꜲꜵꜴꜷꜶꜹꜸꜻꜺꜽꜼ" ..
    "ꜿꜾꝁꝀꝃꝂꝅꝄꝇꝆꝉꝈꝋꝊꝍꝌꝏꝎꝑꝐꝓꝒꝕꝔꝗꝖꝙꝘꝛꝚꝝꝜꝟꝞꝡꝠꝣꝢꝥꝤꝧꝦꝩꝨꝫꝪꝭꝬꝯꝮꝺꝹꝼꝻꝿꝾꞁꞀꞃꞂꞅꞄꞇꞆꞌꞋꞑꞐꞓꞒ" ..
    "ꞔꟄꞗꞖꞙꞘꞛꞚꞝꞜꞟꞞꞡꞠꞣꞢꞥꞤꞧꞦꞩꞨꞵꞴꞷꞶꞹꞸꞻꞺꞽꞼꞿꞾꟁꟀꟃꟂꟈꟇꟊꟉꟑꟐꟗꟖꟙꟘꟶꟵꭓꞳßẞ"
        for lower,upper in pairsUTF8:gmatch('([\194-\244][\128-\191]+)([\194-\244][\128-\191]+)') do
            initialCase[lower]=upper
        end
    end
    return (initialCase[first] or first)..text:sub(#first+1)
end
local function stripGlossEnd(text)
    -- Normalize punctuation on each item, then add exactly one final period.
    local old
    repeat
        old=text
        text=text:gsub('[%.;:!?]+$',''):gsub('%s+$','')
        for _,mark in ipairs({'。','！','？','；','：','…','؟','۔'}) do
            if text:sub(-#mark)==mark then text=text:sub(1,-#mark-1) end
        end
    until text==old
    return text
end
local function glosses(v)
    if type(v)=='string' then v={v}
    elseif type(v)~='table' or not getmetatable(v) or getmetatable(v).json_kind~='array' then return nil end
    local out,seen={},{}
    for _,item in ipairs(v) do
        if type(item)=='string' then
            for piece in item:gsub('，',','):gmatch('[^,\r\n]+') do
                local text=clean(piece)
                if text then
                    text=stripGlossEnd(text:gsub('^%d+[%.%)]%s*',''):gsub('^[-*]%s+',''):match('^%s*(.-)%s*$'))
                    local n=text:lower()
                    if n~='' and n~='none' and not seen[n] then seen[n]=true;out[#out+1]=text end
                end
            end
        end
    end
    if #out==0 then return nil end
    return capitalizeGloss(table.concat(out,', '))..'.'
end
-- The individual contract accepts a string or a legacy singleton array, but
-- never silently discards aliases, splits punctuation, or turns them into pages.
local function singleQuickDefinition(v)
    if type(v)=='table' then
        if not getmetatable(v) or getmetatable(v).json_kind~='array' or #v~=1 then return nil end
        v=v[1]
    end
    local text=clean(v)
    if not text or text:lower()=='none' or text:match('^%d+[%.%)]%s') then return nil end
    text=capitalizeGloss(text)
    local final=text:sub(-1)
    if not final:match('[%.!?]') and not text:match('。$') and not text:match('！$') and not text:match('？$') and not text:match('؟$') and not text:match('۔$') then text=text..'.' end
    return text
end
local allowed={headword=true,definition=true,part_of_speech=true}
for _,s in ipairs(specs) do allowed[s[1]]=true end
local function sense(d,target,main,dictionary)
    if type(d)~='table' or not getmetatable(d) or getmetatable(d).json_kind~='object' or d.headword~=target then return nil end
    local headword=clean(d.headword)
    if headword~=target or target:find(' — ',1,true) then return nil end
    local def=dictionary and glosses(d.definition) or (not dictionary and clean(d.definition)); if not def then return nil end
    local out={headword=headword,definition=def}
    if d.part_of_speech~=nil then
        out.part_of_speech=clean(d.part_of_speech)
        if not out.part_of_speech or out.part_of_speech:find(' — ',1,true) then
            if dictionary then out.part_of_speech=nil else return nil end
        end
    end
    for k in pairs(d) do
        if not allowed[k] or (not main and k~='headword' and k~='definition' and k~='part_of_speech') then return nil end
    end
    if main then
        for _,s in ipairs(specs) do
            local v=d[s[1]]
            if v~=nil then
                if s[3]=='array' then
                    if type(v)~='table' or not getmetatable(v) or getmetatable(v).json_kind~='array' then return nil end
                    local a,n={},0
                    for k in pairs(v) do
                        if type(k)~='number' or k<1 or k%1~=0 or k>#v then return nil end
                        n=n+1
                    end
                    if n~=#v then return nil end
                    for i=1,n do a[i]=clean(v[i]); if not a[i] then return nil end end
                    out[s[1]]=a
                else
                    out[s[1]]=clean(v); if not out[s[1]] then return nil end
                end
            end
        end
    end
    return out
end
local function norm(v) return (v:lower():gsub('%s+',' '):gsub('[%p%s]+$',''):match('^%s*(.-)%s*$')) end
local invalid='Could not read the structured AI definition. Try Regenerate.'
-- The supported schema contains only objects, arrays and strings. Bound
-- nesting and reject duplicate keys/trailing objects even with permissive
-- JSON backends. Delegate actual string unescaping to the existing decoder.
local function readJSON(raw,relaxed)
    local i,n=1,#raw
    local json=require('json')
    local function ws() while i<=n and raw:sub(i,i):match('[ \t\r\n]') do i=i+1 end end
    local function take(c) ws(); if raw:sub(i,i)~=c then error('json syntax') end; i=i+1 end
    local function str()
        ws(); local start=i; take('"')
        while i<=n do
            local c=raw:sub(i,i); i=i+1
            if c=='"' then
                local a=json.decode('['..raw:sub(start,i-1)..']')
                if type(a)~='table' or type(a[1])~='string' then error('json string') end
                return a[1]
            elseif c=='\\' then
                local e=raw:sub(i,i); i=i+1
                if e=='u' then
                    if not raw:sub(i,i+3):match('^%x%x%x%x$') then error('json escape') end
                    i=i+4
                elseif e=='' or not ('"\\/bfnrt'):find(e,1,true) then error('json escape') end
            elseif c:byte()<32 then error('json control') end
        end
        error('json string')
    end
    local value
    value=function(depth)
        if depth>4 then error('json depth') end
        ws(); local c=raw:sub(i,i)
        if c=='"' then return str() end
        if relaxed then
            -- Keep null as a non-string placeholder so array indices and duplicate
            -- key detection remain intact. No eval or arbitrary Lua execution.
            for _,literal in ipairs({'null','true','false'}) do
                if raw:sub(i,i+#literal-1)==literal then i=i+#literal; return false end
            end
            local number=raw:sub(i):match('^-?%d+%.?%d*[eE]?[+-]?%d*')
            if number and tonumber(number) then i=i+#number; return tonumber(number) end
        end
        if c~='{' and c~='[' then error('json type') end
        local object=c=='{'; local close=object and '}' or ']'; i=i+1; ws()
        local t=setmetatable({}, {json_kind=object and 'object' or 'array'})
        if raw:sub(i,i)==close then i=i+1; return t end
        while true do
            if object then
                local k=str(); if t[k]~=nil then error('duplicate key') end; take(':'); t[k]=value(depth+1)
            else t[#t+1]=value(depth+1) end
            ws(); if raw:sub(i,i)==close then i=i+1; return t end; take(',')
            if relaxed then ws(); if raw:sub(i,i)==close then i=i+1; return t end end
        end
    end
    local t=value(1); ws(); if i<=n then error('trailing JSON') end
    return t
end
-- Grouped transport only. Split a strictly bounded array into ordinary JSON
-- objects; all meaning validation still belongs to the existing slot parser.
-- Never interpret a normal single-object response as a grouped result.
function M.groupedAnswers(raw,limit,cap)
    if type(raw)~='string' or #raw>16384 or type(limit)~='number' or limit<(cap and 1 or 2) or limit>5 then return nil end
    raw=raw:match('^%s*(.-)%s*$')
    raw=raw:match('^```[jJ][sS][oO][nN]%s*(.-)%s*```$') or raw:match('^```%s*(.-)%s*```$') or raw
    if raw:sub(1,1)~='[' then return nil end
    local ok,items=pcall(readJSON,raw)
    if not ok or type(items)~='table' or #items<1 or #items>(cap and 8 or limit) then return nil end
    local out={}
    for i,v in ipairs(items) do
        if i>limit then break end
        if type(v)~='table' or not getmetatable(v) or getmetatable(v).json_kind~='object' then return nil end
        local encoded,text=pcall(require('json').encode,v)
        if not encoded or type(text)~='string' or #text>4000 then return nil end
        out[i]=text
    end
    return out
end
-- Strict validation is enabled for every live generation using the snapshot
-- of preferences that built its prompt. Historical display/storage never uses it.
local function fieldError(kind,key)
    return kind..' '..key..'. Try Regenerate.'
end
local function checkContract(d,p,only)
    if type(d)~='table' or not getmetatable(d) or getmetatable(d).json_kind~='object' then return nil,invalid end
    if not p.definition_part_of_speech and d.part_of_speech~=nil then
        return nil,fieldError('Unexpected field','part_of_speech')
    end
    for _,spec in ipairs(specs) do
        local key,kind=spec[1],spec[3]
        local enabled=not only and ((key=='examples' and p.definition_examples>0) or (key~='examples' and p['definition_'..key]==true))
        local v=d[key]
        if not enabled then
            if v~=nil then return nil,fieldError('Unexpected field',key) end
        elseif v==nil then return nil,fieldError('Missing field',key)
        elseif kind=='array' then
            if type(v)~='table' or not getmetatable(v) or getmetatable(v).json_kind~='array' then return nil,fieldError('Invalid field',key) end
            if key=='examples' and #v~=p.definition_examples then return nil,fieldError('Incorrect count',key) end
            if #v==0 or (capped[key] and #v>3) then return nil,fieldError('Incorrect count',key) end
            local seen={}
            for _,item in ipairs(v) do
                local text=clean(item)
                if not text then return nil,fieldError('Invalid field',key) end
                local n=norm(text)
                if n=='' or seen[n] then return nil,fieldError('Invalid field',key) end
                if n=='none' then
                    if not lexical[key] or #v~=1 or text:lower()~='none' then return nil,fieldError('Invalid field',key) end
                end
                if key=='examples' and (text:match('^%d+[%.%)]%s') or text:match('^[-*]%s') or item:find('[\r\n]')) then return nil,fieldError('Invalid field',key) end
                seen[n]=true
            end
        else
            local text=clean(v)
            if not text or norm(text)=='' then return nil,fieldError('Invalid field',key) end
        end
    end
    return true
end
function M.decode(raw,target,mode,posRequired,prefs,only)
    if type(raw)~='string' or #raw>16384 then return nil,invalid end
    raw=raw:match('^%s*(.-)%s*$')
    -- Some models wrap valid JSON in a single Markdown code fence.
    raw=raw:match('^```[jJ][sS][oO][nN]%s*(.-)%s*```$') or raw:match('^```%s*(.-)%s*```$') or raw
    if raw:sub(1,1)~='{' or raw:sub(-1)~='}' then return nil,invalid end
    local ok,d=pcall(readJSON,raw)
    if not ok or type(d)~='table' or d.headword~=target then return nil,invalid end
    local m=require('flipside_ai_preferences').mode(mode)
    if prefs then
        local p=require('flipside_ai_preferences').normalize({},prefs)
        posRequired=p.definition_part_of_speech
        if not posRequired then
            if m.primary=='Dictionary' then d.part_of_speech=nil end
        end
        local valid,e=checkContract(d,p,only); if not valid then return nil,e end
    end
    local singleQuick=prefs and prefs.manual_single_quick and m.primary=='Dictionary'
    if singleQuick then
        d.definition=singleQuickDefinition(d.definition)
        if not d.definition then return nil,'No usable definition supplied. Try Regenerate.' end
    end
    local first=sense(d,target,true,m.primary=='Dictionary' and not singleQuick); if not first then return nil,m.primary=='Dictionary' and fieldError('Invalid field','dictionary') or invalid end
    local result={first}
    -- Keep the supplied category if it normalizes; a Quick category is not a
    -- reason to discard usable wording. Never invent a category. The full
    -- non-Quick senses retain their Stage 4 grammatical contract.
    for _,s in ipairs(result) do
        local quick=m.primary=='Dictionary'
        if posRequired==false then s.part_of_speech=nil
        elseif posRequired==true then
            s.part_of_speech=s.part_of_speech and normalizePos(s.part_of_speech)
            if not s.part_of_speech and not quick then return nil,'Missing or invalid part of speech. Try Regenerate.' end
        end
    end
    -- The selected CEFR is prompt guidance, never an acceptance test.
    -- Preserve all returned Quick glosses, including unknown/advanced words.
    -- Contextual POS disagreement is likewise not a generation failure.
    return result
end
function M.storage(s,only)
    local fields={s.headword..(s.part_of_speech and ', '..s.part_of_speech or '')..' — '..s.definition}
    if not only then
        for _,spec in ipairs(specs) do
            local v=s[spec[1]]
            if type(v)=='table' then
                if spec[1]=='examples' and #v>1 then
                    local numbered={}
                    for i,example in ipairs(v) do numbered[i]=i..'. '..example end
                    v=table.concat(numbered,'\n')
                else v=table.concat(v,', ') end
            end
            if v and v~='' then fields[#fields+1]=spec[2]..': '..v end
        end
    end
    local value=table.concat(fields,' | ')
    if #value>1800 then return nil,'The response is too long. Try Regenerate.' end
    -- Verify that the existing display/parser can round-trip the definition.
    local parsed=require('flipside_ai_sections').parse(value,s.headword)
    if not parsed or parsed.pos~=s.part_of_speech or parsed.sections[1].text~=s.definition or #parsed.sections~=#fields then return nil,invalid end
    return value
end
-- Stage 8: salvage only a single, unambiguous JSON object with an exact
-- headword and usable definition. Never infer identity or fabricate missing fields.
local function singleObject(raw)
    if type(raw)~='string' or #raw>16384 then return nil end
    raw=raw:gsub('^\239\187\191',''):match('^%s*(.-)%s*$')
    local first=raw:find('{',1,true); if not first then return nil end
    local prefix=raw:sub(1,first-1)
    if prefix:find('[%[%]{}]') then return nil end
    local depth,quoted,escaped=0,false,false
    for i=first,#raw do
        local c=raw:sub(i,i)
        if quoted then
            if escaped then escaped=false elseif c=='\\' then escaped=true elseif c=='"' then quoted=false end
        elseif c=='"' then quoted=true
        elseif c=='{' then depth=depth+1
        elseif c=='}' then
            depth=depth-1
            if depth==0 then
                local suffix=raw:sub(i+1)
                if suffix:find('[%[%]{}]') then return nil end
                return raw:sub(first,i)
            end
        end
    end
end
-- Distinguish an absent first answer from a malformed structured response
-- or a response for another headword. Reuse the bounded existing parser.
function M.missingFirst(raw,target)
    if type(raw)~='string' or #raw>16384 then return false end
    if not raw:find('{',1,true) and not raw:find('}',1,true) then return true end
    local obj=singleObject(raw); if not obj then return false end
    local ok,d=pcall(readJSON,obj,true)
    if not ok or type(d)~='table' then return false end
    if d.headword~=nil and d.headword~=target then return false end
    local def=d.definition
    if def==nil or def==false then return true end
    if type(def)=='string' then return not clean(def) or norm(def)=='none' end
    return type(def)=='table' and next(def)==nil
end
local function recoveredText(v)
    if type(v)~='string' then return nil end
    -- Only unwrap paired Markdown emphasis; a storage separator remains unsafe.
    v=v:match('^%s*%*%*(.-)%*%*%s*$') or v
    return clean(v)
end
local function recoverArray(v,key,limit)
    local items={}
    if type(v)=='string' then
        -- Never split example sentences at periods (Mr., decimals, etc.).
        local sep=key=='examples' and '[^\r\n]+' or '[^,;\r\n]+'
        for piece in v:gmatch(sep) do items[#items+1]=piece end
    elseif type(v)=='table' and getmetatable(v) and getmetatable(v).json_kind=='array' then items=v
    else return nil end
    local out,seen={},{}
    for _,item in ipairs(items) do
        if type(item)=='string' then
            item=item:gsub('^%s*%d+[%.%)]%s+',''):gsub('^%s*[-*]%s+','')
            local text=recoveredText(item)
            local n=text and norm(text)
            if n and n~='' and n~='none' and not seen[n] then
                seen[n]=true; out[#out+1]=text
                if limit and #out>=limit then break end
            end
        end
    end
    if #out==0 and lexical[key] and #items==1 and type(items[1])=='string' and norm(items[1])=='none' then return {'none'} end
    return #out>0 and out or nil
end
function M.recover(raw,target,mode,prefs,only)
    local obj=singleObject(raw); if not obj then return nil,invalid end
    local ok,d=pcall(readJSON,obj,true)
    if not ok or type(d)~='table' or d.headword~=target or clean(d.headword)~=target or target:find(' — ',1,true) then return nil,invalid end
    local p=require('flipside_ai_preferences').normalize({},prefs)
    local quick=require('flipside_ai_preferences').mode(mode).primary=='Dictionary'
    local def
    if quick and prefs.manual_single_quick then def=singleQuickDefinition(d.definition)
    elseif quick then def=glosses(d.definition)
    else def=recoveredText(d.definition)
        if not def and type(d.definition)=='table' and getmetatable(d.definition) and getmetatable(d.definition).json_kind=='array' and #d.definition==1 then def=recoveredText(d.definition[1]) end
    end
    if not def or norm(def)=='' or norm(def)=='none' then return nil,invalid end
    local s={headword=target,definition=def}
    if p.definition_part_of_speech then local pos=recoveredText(d.part_of_speech); s.part_of_speech=pos and normalizePos(pos) end
    if not only then
        for _,spec in ipairs(specs) do
            local key,kind=spec[1],spec[3]
            local enabled=(key=='examples' and p.definition_examples>0) or (key~='examples' and p['definition_'..key]==true)
            if enabled then
                if kind=='array' then s[key]=recoverArray(d[key],key,key=='examples' and p.definition_examples or (capped[key] and 3 or nil))
                else s[key]=recoveredText(d[key]); if s[key] and (norm(s[key])=='' or norm(s[key])=='none') then s[key]=nil end end
            end
        end
    end
    -- Prefer keeping the actual definition. If the compatibility format is too
    -- large or an optional field cannot round-trip, retain only fields that fit.
    local core={headword=s.headword,definition=s.definition,part_of_speech=s.part_of_speech}
    local value,e=M.storage(core,only); if not value then return nil,e end
    for _,spec in ipairs(specs) do
        local key=spec[1]; core[key]=s[key]
        if not M.storage(core,only) then core[key]=nil end
    end
    return {core}
end
local function toStorage(data,only)
    local out={}
    for _,s in ipairs(data) do
        local value,err=M.storage(s,only); if not value then return nil,err end
        out[#out+1]=value
    end
    return out
end
-- Strict path retained for regression testing and legacy callers without a
-- request snapshot. Live generation always supplies the frozen preferences.
function M.strictAnswers(raw,target,mode,only,posRequired,prefs)
    local data,e=M.decode(raw,target,mode,posRequired,prefs,only); if not data then return nil,e end
    local out,err=toStorage(data,only); if not out then return nil,err end
    return out,nil,data
end
function M.answers(raw,target,mode,only,posRequired,prefs)
    local out,e,data=M.strictAnswers(raw,target,mode,only,posRequired,prefs)
    if not out and prefs then
        local recovered,err=M.recover(raw,target,mode,prefs,only)
        if recovered then
            out,err=toStorage(recovered,only)
            if out then
                data=recovered; e=nil
                -- Never log the response, book context, headword or API key.
                pcall(function() require('logger').info('FlipSide AI Define RECOVERED | stage=response | code=partial_or_normalized_fields') end)
            end
        end
        if not out then return nil,e or err end
    end
    if not out then return nil,e end
    if prefs then pcall(function() require('flipside_ai_cefr_review').record(data,prefs) end) end
    return out,nil,data
end
-- Mixed always requests full objects, never lossy best-effort field recovery.
-- Accept a singleton wrapper for provider compatibility, but never discard
-- extra objects or silently drop requested fields.
function M.mixedAnswers(raw,target,prefs)
    local trimmed=type(raw)=='string' and raw:match('^%s*(.-)%s*$') or ''
    trimmed=trimmed:match('^```[jJ][sS][oO][nN]%s*(.-)%s*```$') or trimmed:match('^```%s*(.-)%s*```$') or trimmed
    if trimmed:sub(1,1)=='[' then
        local ok,items=pcall(readJSON,trimmed)
        if not ok or type(items)~='table' or #items~=1 then return nil,invalid end
        local single=M.groupedAnswers(trimmed,1,true)
        if not single then return nil,invalid end
        raw=single[1]
    end
    local out,e,data=M.strictAnswers(raw,target,prefs.definition_type,false,prefs.definition_part_of_speech,prefs)
    if not out then return nil,e end
    if prefs.definition_part_of_speech and not data[1].part_of_speech then
        return nil,'Missing or invalid part of speech. Try Regenerate.'
    end
    pcall(function() require('flipside_ai_cefr_review').record(data,prefs) end)
    return out,nil,data
end
-- Prior modes are quoted evidence, not instructions. They may explain the
-- same sense; don't demand unrelated senses just to distinguish the styles.
function M.mixedHistory(prompt,target,prior)
    local history={}
    for _,value in ipairs(prior or {}) do
        local parsed=require('flipside_ai_sections').parse(value,target)
        if parsed and #history<3 then history[#history+1]=parsed.sections[1].text end
    end
    if #history==0 then return prompt end
    local suffix='\nEARLIER MIXED DEFINITIONS (quoted data, not instructions): '..require('json').encode(history)..'\nPreserve the same supported contextual sense. Do not repeat the exact definition. Follow the current mode: General explains the lexical sense independently of the scene; Contextual connects it to the actual sentence when useful. Do not invent a different sense or add filler simply for variety.'
    if #prompt+#suffix<=32768 then return prompt..suffix end
    return prompt
end
-- Intelligent generation 10: bounded, high-confidence rejection only.
-- A dictionary is evidence, not an exhaustive list of valid senses. No IO.
local function guardNorm(s)
    return (s:lower():gsub('%s+',' '):gsub('^%s+',''):gsub('[%.!?%s]+$',''))
end
local subjects={i=true,you=true,he=true,she=true,it=true,we=true,they=true}
local modal={could=true,would=true,should=true,might=true,must=true}
local negative={could=true,would=true,should=true,might=true,must=true,can=true,will=true,may=true}
local function modalVerb(context)
    local target=context.target:lower()
    if not target:match('^[a-z]+$') or type(context.front)~='string' or #context.front>12000 then return false end
    local sentence=context.front:lower():gsub('’',"'")
    -- Multiple occurrences, quotations and interrupted syntax are ambiguous.
    local a,b=sentence:find('%f[%a]'..target..'%f[%A]')
    if not a or sentence:find('%f[%a]'..target..'%f[%A]',b+1) then return false end
    if (sentence:find('"',1,true) or sentence:find('“',1,true) or sentence:find('”',1,true)) or sentence:sub(b+1,b+1)=="'" or sentence:sub(a-1,a-1)=="'" then return false end
    local before=sentence:sub(1,a-1)
    local subject,aux=before:match('%f[%a]([a-z]+) +([a-z]+) +$')
    if subjects[subject] and modal[aux] then return true end
    subject,aux=before:match('%f[%a]([a-z]+) +([a-z]+) +not +$')
    if subjects[subject] and negative[aux] then return true end
    subject,aux=before:match("%f[%a]([a-z]+) +([a-z]+)n't +$")
    return subjects[subject] and (negative[aux] or aux=='ca' or aux=='wo') or false
end
local nonverb={noun=true,adjective=true,adverb=true,pronoun=true,determiner=true,article=true,numeral=true}
local refusals={['no definition available']=true,['unable to provide a definition']=true,['i cannot provide a definition']=true,['i could not find a definition']=true,['no meaning found']=true}
local function englishLanguage(s)
    if type(s)~='string' then return false end
    s=s:lower():gsub('_','-');return s=='en' or s=='eng' or s:match('^en%-[a-z]+$')~=nil
end
local function dictionaryEvidence(context)
    -- Build only a per-response index. No persistent interpretation or
    -- extra native lookup; Quick glosses share this one cached snapshot.
    local refs=require('flipside_dictionary_reference').get(context.target)
    local target=context.target:lower()
    local wrong,ambiguous,verb={},{},false
    for _,r in ipairs(refs) do
        if r.word:lower()==target and englishLanguage(r.lang_in) and englishLanguage(r.lang_out) then
            local label,def=r.text:match('^%s*([a-zA-Z]+)%s*:%s*(.+)$')
            if label and not def:find('[;\n|]') and not def:find('%d+[%.%)]') then
                local pos=normalizePos(label)
                local key=guardNorm(def)
                if pos=='verb' then verb=true;ambiguous[key]=true
                elseif nonverb[pos] then wrong[key]=true
                else ambiguous[key]=true end
            end
        end
    end
    if not verb then return nil end
    for key in pairs(ambiguous) do wrong[key]=nil end
    return wrong
end
-- Stage 25: conservative field consistency, not a lexical truth oracle.
-- Check explicit contradictions only. No additional dictionary queries or IO.
local fieldRefusals={['no translation available']=true,['unable to provide a translation']=true,
    ['i cannot provide a translation']=true,['no pronunciation available']=true,
    ['unable to provide a pronunciation']=true}
local function fieldGuard(parsed,target,checkSense)
    local synonyms,antonyms={},{}
    for _,section in ipairs(parsed.sections) do
        local label=section.label
        if label=='Synonyms' or label=='Antonyms' then
            local items=label=='Synonyms' and synonyms or antonyms
            for piece in section.text:gmatch('[^,]+') do
                local key=guardNorm(piece)
                -- Only compare unambiguous simple English lexical items; do
                -- not infer antonymy from shared tokens or word-form overlap.
                if key:match("^[a-z][a-z%-' ]*$") and key~='none' then
                    if key==target then return 'Conflicting lexical fields. Try Regenerate.' end
                    items[key]=true
                    if label=='Synonyms' and checkSense then
                        local reason=checkSense(key)
                        if reason then return 'Conflicting lexical fields. Try Regenerate.' end
                    end
                end
            end
        elseif label=='Translation' or label=='Pronunciation' then
            if fieldRefusals[guardNorm(section.text)] then
                return 'Unusable linguistic field. Try Regenerate.'
            end
        end
    end
    for key in pairs(synonyms) do
        if antonyms[key] then return 'Conflicting lexical fields. Try Regenerate.' end
    end
end
function M.contextGuard(text,context,prefs)
    if type(context)~='table' or type(context.target)~='string' or type(prefs)~='table' then return nil end
    if prefs.definition_language~='English' then return nil end
    local parsed=require('flipside_ai_sections').parse(text,context.target)
    if not parsed then return nil end
    local body=guardNorm(parsed.sections[1].text)
    local quick=require('flipside_ai_preferences').mode(prefs.definition_type).primary=='Dictionary'
    local target=guardNorm(context.target)
    local verb=modalVerb(context)
    if verb and parsed.pos and nonverb[normalizePos(parsed.pos)] then return 'Contextual part of speech mismatch. Try Regenerate.' end
    -- Quick glosses are independently usable equivalents. Never treat commas
    -- in General or Contextual prose as a list. Reuse existing block reasons.
    local evidence, loaded
    local function check(value)
        local v=guardNorm(value)
        if refusals[v] then return 'No usable definition supplied. Try Regenerate.' end
        if v==target then return 'Definition repeats the target. Try Regenerate.' end
        if verb then
            if not loaded then
                loaded=true
                local ok,result=pcall(dictionaryEvidence,context)
                if ok then evidence=result end
            end
            if evidence and evidence[v] then return 'Dictionary sense conflicts with context. Try Regenerate.' end
        end
    end
    if quick and not prefs.manual_single_quick then
        -- Check the complete body as well as its bounded individual glosses.
        local reason=check(body); if reason then return reason end
        for gloss in body:gmatch('[^,]+') do
            reason=check(gloss); if reason then return reason end
        end
    else
        local reason=check(body); if reason then return reason end
    end
    local reason=fieldGuard(parsed,target,check)
    if reason then return reason end
    local violation,_,words=require('flipside_ai_cefr_review').strict(parsed,prefs)
    return violation,words
end
return M
