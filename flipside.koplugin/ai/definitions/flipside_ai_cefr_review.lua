-- Stage 5: advisory learner-language assessment, never an acceptance gate.
-- The attributed Quick lexical profile is reused; no network or new data store.
local M={}
local ranks={A1=1,A2=2,B1=3,B2=4,C1=5,C2=6}
local guidance={
 A1='Prefer basic high-frequency everyday words in the requested language and simple subject-verb-object or be clauses. Break explanations into short ideas; use a basic phrase instead of a difficult synonym. Avoid passive constructions, idioms and nested clauses.',
 A2='Prefer everyday verbs and simple phrasal verbs, straightforward descriptions, and one simple time, reason or contrast clause if needed. Avoid literary synonyms and uncommon adverbs.',
 B1='Use ordinary general vocabulary, transparent phrasal verbs and straightforward connected clauses. A familiar relative or reason clause is fine; paraphrase unfamiliar terminology.',
 B2='Use accurate wider general vocabulary, natural collocations and moderately complex syntax where useful. Explain distinctions without introducing advanced literary or specialist terms unnecessarily.',
 C1='Use precise, flexible vocabulary and idiomatic expressions suited to the register, with nuance and natural complex syntax where useful. Do not force difficult alternatives.',
 C2='Use exact, idiomatic language that preserves fine shades of meaning and register. Simple wording remains acceptable when it is the most accurate and natural choice.',
 Auto='Use the simplest natural language that preserves meaning; no fixed difficulty ceiling.',
}
function M.instructions(level,mode)
 local s='Learner-language self-check: '..(guidance[level] or guidance.Auto)..' '
 if mode=='Dictionary' then
  s=s..'For each Quick equivalent (one array element), match the target sense and inflection, not the surrounding event; prefer short understandable paraphrases to harder synonyms. One good equivalent is better than several difficult ones. '
 elseif mode=='General' then
  s=s..'Use the saved sentence to identify the sense and grammatical function, then explain that sense in general dictionary wording independent of the specific event. Without usable context, use the most common sense. Never substitute an unrelated common sense. '
 else
  s=s..'Explain the contextual sense of the target itself, not a retelling of the entire event. '
 end
 return s..'Apply the same learner-language ceiling to each requested example and usage note. In examples keep the actual target word even if advanced; make the surrounding wording easy enough. For English synonyms, antonyms and collocations choose genuine entries at or below the ceiling; return no entries rather than invent a relation. Do not change the requested translation language, IPA or genuine target word forms to enforce a level. Before output, check the explanation and examples for uncommon vocabulary and unnecessarily complex grammar; simplify without changing meaning. Accuracy and naturalness outrank variety. '
end
local contractions={ ["can't"]='can not',["cannot"]='can not',["couldn't"]='could not',["don't"]='do not',["doesn't"]='does not',["didn't"]='did not',["isn't"]='is not',["aren't"]='are not',["wasn't"]='was not',["weren't"]='were not',["won't"]='will not',["wouldn't"]='would not',["shouldn't"]='should not',["haven't"]='have not',["hasn't"]='has not',["hadn't"]='had not',["i'm"]='i am',["it's"]='it is',["he's"]='he is',["she's"]='she is',["they're"]='they are',["we're"]='we are',["you're"]='you are',["i've"]='i have',["i'll"]='i will' }
local complex={although=true,whereas=true,whom=true,whose=true,notwithstanding=true,nevertheless=true,unless=true}
local links={['and']=true,['or']=true,['but']=true,because=true,['if']=true,when=true,['while']=true,which=true,who=true,although=true,whereas=true,unless=true,whose=true,whom=true}
local function tokens(s)
 local out={}
 for w in s:lower():gsub('’',"'"):gmatch("[a-z]+['a-z]*") do out[#out+1]=w end
 return out
end
local function inspect(text,level,target,exempt)
 local v=require('flipside_quick_cefr')
 local ts=tokens(text); local tt=exempt and tokens(target or '') or {}; local i=1
 local count,above,unknown,connectors,hard,excluded=0,0,0,0,0,0
 while i<=#ts do
  local match=#tt>0 and i+#tt-1<=#ts
  if match then for j=1,#tt do if ts[i+j-1]~=tt[j] then match=false;break end end end
  if match then excluded=excluded+#tt;i=i+#tt
  else
   local t=ts[i]; local expanded=contractions[t] or t:gsub("'s$",'')
   for w in expanded:gmatch('%S+') do
    count=count+1
    local r=ranks[v.wordLevel(w)]; if not r then unknown=unknown+1 elseif r>level then above=above+1 end
    if links[w] then connectors=connectors+1 end
    if complex[w] then hard=hard+1 end
   end
   i=i+1
  end
 end
 -- Heuristic only, not a syntactic parser. Each example/gloss assessed independently.
 local grammar=(level==1 and (connectors>1 or hard>0)) or (level==2 and (connectors>2 or hard>0)) or false
 return {words=count,above=above,unknown=unknown,grammar=grammar,excluded=excluded}
end
function M.assess(senses,prefs)
 local p=require('flipside_ai_preferences').normalize({},prefs or {})
 local level=ranks[p.definition_cefr]
 -- Language preference is deliberately not inferred from the text.
 if not level or not prefs or prefs.definition_language~='English' then return nil end
 local mode=require('flipside_ai_preferences').mode(p.definition_type).primary
 local result={level=p.definition_cefr,mode=mode,units=0,words=0,above=0,unknown=0,grammar=0,excluded=0,fields={}}
 local function check(field,text,target,exempt)
  if type(text)~='string' or text=='' then return end
  local a=inspect(text,level,target,exempt)
  local f=result.fields[field] or {units=0,words=0,above=0,unknown=0,grammar=0,excluded=0};result.fields[field]=f
  for _,dest in ipairs({f,result}) do
   dest.units=dest.units+1
   for _,k in ipairs({'words','above','unknown','excluded'}) do dest[k]=dest[k]+a[k] end
   if a.grammar then dest.grammar=dest.grammar+1 end
  end
 end
 for _,s in ipairs(senses) do
  if mode=='Dictionary' then for gloss in s.definition:gmatch('[^,]+') do check('definition',gloss,s.headword,false) end
  else check('definition',s.definition,s.headword,false) end
  for _,e in ipairs(s.examples or {}) do check('examples',e,s.headword,true) end
  check('usage_notes',s.usage_notes,s.headword,true)
 end
 return result
end
-- Stage 29: exact published headwords first; conservative inflection candidates.
local irregular={am='be',is='be',are='be',was='be',were='be',been='be',being='be',went='go',gone='go',came='come',ran='run',wrote='write',written='write',took='take',taken='take',gave='give',given='give',wore='wear',worn='wear',children='child',men='man',women='woman',feet='foot',teeth='tooth',mice='mouse'}
local function stems(w,individualQuick)
 -- Use the existing larger curated inflection map only for individual Quick.
 -- Exact published surface forms still take precedence in strict().
 local base=irregular[w]
 if individualQuick then base=require('flipside_quick_cefr').irregularBase(w) or base end
 if base then return {base} end
 local out,seen={},{}
 local function add(x) if #x>=(individualQuick and 2 or 3) and x~=w and not seen[x] then seen[x]=true;out[#out+1]=x end end
 local function regular(x) add(x);add(x..'e');if x:match('([^aeiou])%1$') then add(x:sub(1,-2)) end end
 if w:match('ies$') then add(w:sub(1,-4)..'y') end
 if w:match('ied$') then add(w:sub(1,-4)..'y') end
 if w:match('ing$') then regular(w:sub(1,-4)) end
 if w:match('ed$') then regular(w:sub(1,-3)) end
 if w:match('[sxz]es$') or w:match('[cs]hes$') then add(w:sub(1,-3)) end
 if w:match('s$') and not w:match('ss$') then add(w:sub(1,-2)) end
 return out
end
local checkedFields={General=true,Examples=true,Example=true,['Usage notes']=true,Synonyms=true,Antonyms=true,Collocations=true}
-- The response schema requires a lone 'none' for an empty lexical list.
-- This is a structural marker, not learner vocabulary.
local emptyLexicalFields={Synonyms=true,Antonyms=true,Collocations=true}
local function emptyLexicalSection(section)
 return emptyLexicalFields[section.label] and section.text:match('^%s*(.-)%s*$'):lower()=='none'
end
-- Stage 27: published headword ceiling at the live acceptance boundary.
function M.strict(parsed,prefs)
 local ceiling=ranks[prefs.definition_cefr]
 local individualQuick=prefs.manual_single_quick==true and require('flipside_ai_preferences').mode(prefs.definition_type).primary=='Dictionary'
 if not ceiling or ceiling==6 or prefs.definition_language~='English' then return nil end
 local target=tokens(parsed.word or '')
 local words,seen={},{}
 for _,section in ipairs(parsed.sections) do
  if (not section.label or checkedFields[section.label]) and not emptyLexicalSection(section) then
   local ts=tokens(section.text);local i=1
   while i<=#ts do
    local match=#target>0 and i+#target-1<=#ts
    if match then for j=1,#target do if ts[i+j-1]~=target[j] then match=false;break end end end
    if match then i=i+#target else
     local expanded=contractions[ts[i]] or ts[i]:gsub("'s$",'')
     for w in expanded:gmatch('%S+') do
      if #w<=128 and w:match('^[a-z]+$') and not seen[w] then seen[w]=true;words[#words+1]=w end
     end
     i=i+1
    end
   end
  end
 end
 -- Deduplicate surface forms and plausible stems in the same bounded query.
 local query,queued,candidates={},{},{}
 local function add(w) if not queued[w] then queued[w]=true;query[#query+1]=w end end
 for _,w in ipairs(words) do add(w);candidates[w]=stems(w,individualQuick);for _,base in ipairs(candidates[w]) do add(base) end end
 local all={}
 for start=1,#query,512 do
  local chunk={};for i=start,math.min(start+511,#query) do chunk[#chunk+1]=query[i] end
  local ok,levels,status=pcall(function() return require('flipside_cefr_lexicon').lookupMany(chunk) end)
  if not ok or not levels or status~='ok' then
   return nil,'unavailable'
  end
  for w,l in pairs(levels) do all[w]=l end
 end
 local above,unknown,unclassified={},0,{}
 for _,w in ipairs(words) do
  local r=ranks[all[w]]
  -- The shipped ASCII headword profile omits the pronoun I. It is basic
  -- A1 vocabulary, not an unknown learner word.
  if individualQuick and w=='i' then r=1 end
  if not r then
   local inferred,conflict,base
   for _,s in ipairs(candidates[w]) do
    local n=ranks[all[s]]
    if n then
     if inferred and inferred~=n then conflict=true end
     if base==nil then base=s elseif base~=s then base=false end
     inferred=individualQuick and math.max(inferred or n,n) or n
    end
   end
   -- A known plausible stem at a higher level must not be downgraded.
   -- Legacy modes retain their previous ambiguous-stem behavior.
   if individualQuick or not conflict then r=inferred end
   if #target==1 and base==target[1] then r=0 end
  end
  if not r then unknown=unknown+1;unclassified[#unclassified+1]=w elseif r>ceiling then above[#above+1]=w end
 end
 local function note(status,count)
  if not individualQuick then return end
  local ok,logger=pcall(require,'logger')
  if ok and logger and logger.warn then pcall(logger.warn,'FlipSide Quick CEFR | level='..prefs.definition_cefr..' | reason='..status..' | count='..count) end
 end
 if #above>0 then note('above',#above);return 'Definition vocabulary exceeds selected CEFR level. Try Regenerate.', 'above',above end
 if individualQuick and #unclassified>0 then note('unknown',#unclassified) end
 -- Like General/Contextual, an unclassified word or heuristic syntax signal
 -- is not proof of a CEFR violation. Keep the learner-language prompt.
 return nil,unknown>0 and 'unknown' or 'within_profile'
end
-- Only fixed identifiers and aggregate counts; no book text, words, credentials,
-- prompt, response or file writes. Missing logger/reference must not break generation.
function M.record(senses,prefs)
 local ok,r=pcall(M.assess,senses,prefs)
 if not ok or not r then return end
 local have,logger=pcall(require,'logger')
 if have and logger and logger.info then
  pcall(logger.info,string.format('FlipSide AI CEFR advisory | level=%s | mode=%s | units=%d | words=%d | above=%d | unknown=%d | grammar_flags=%d | target_exempt=%d',r.level,r.mode,r.units,r.words,r.above,r.unknown,r.grammar,r.excluded))
 end
 return r
end
return M
