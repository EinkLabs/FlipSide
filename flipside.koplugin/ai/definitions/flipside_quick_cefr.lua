-- Quick CEFR prompt guidance and optional offline reference helpers. Never a generation gate.
local M={}
local levels={'A1','A2','B1','B2','C1','C2'}
local rank={}; for i,v in ipairs(levels) do rank[v]=i end
local policy={
 A1='Use only basic everyday words and a short simple phrase; one simple connector at most. Prefer basic verbs with common particles and simple descriptions. Avoid rare synonyms, idioms, technical language and complex clauses.',
 A2='Use frequent everyday vocabulary, simple phrasal verbs and short, direct paraphrases. Avoid less common motion verbs, idioms and elaborate clauses.',
 B1='Use familiar general vocabulary and straightforward phrasing. Avoid B2/C1/C2 vocabulary and specialist terms. A simple reason or contrast is acceptable if necessary.',
 B2='Use natural precise general vocabulary, including familiar idiomatic phrases where they clarify the sense. Avoid C1/C2 rare or literary synonyms.',
 C1='Use precise and natural equivalents, including nuanced or register-sensitive words when useful. Avoid C2-only rare words; simpler equivalents remain valid.',
 C2='Use precise, idiomatic and register-appropriate equivalents, with subtle distinctions when justified. Do not force rare words or complexity merely to appear advanced.',
}
function M.instructions(level,lang)
 if not rank[level] then return 'Quick glosses are definitions, not optional lexical lists: choose the simplest natural contextual equivalents. Accuracy and clarity outrank novelty or filling the list. ' end
 return 'QUICK CEFR CEILING '..level..': each individual Quick gloss must be understandable at or below '..level..' in '..lang..'. '..policy[level]..
 ' Check EVERY word, inflected form, phrasal verb, idiom and grammatical construction in every gloss independently. This is a strict upper limit, not a target minimum. If a synonym is above the selected level, replace it with a short paraphrase using easier words. Never use the target itself as its own explanation. Quick glosses are definitions, not the optional lexical lists. The CEFR ceiling, contextual sense and grammatical function take priority over variety and number of glosses, including Regenerate, previous wording and existing meanings. Return fewer glosses if necessary. Include at least one independently accurate plain-language fallback first, using ordinary words comfortably below the ceiling. Use different wording only if it is equally accurate; a single valid gloss is sufficient. Each candidate must make sense alone; never rely on another candidate to complete it. '..'Self-check the difficulty before returning the answer; prefer a simple accurate paraphrase over a rare synonym. '
end
local lex
local function vocabulary()
 if lex then return lex end
 local words=require('flipside_quick_cefr_words'); local t={}
 for i,v in ipairs(levels) do for w in words[v]:gmatch('%S+') do if not t[w] then t[w]=i end end end
 -- Small explicit supplementary estimates, NOT entries from the source profiles.
 for k,v in pairs({i=1,sway=4,unsteady=4,unsteadily=4,wobble=4,wobbly=4,reel=5,lurch=5,solemn=5,somber=5,sombre=5,weighty=5,teeter=6}) do if not t[k] then t[k]=v end end
 lex=t; return t
end
-- A bounded real vocabulary bank, not an invented example for the target.
-- A1/A2 benefit most; no need to send thousands of advanced words.
function M.vocabularyHint(level,lang,budget)
 if lang~='English' or (level~='A1' and level~='A2') then return '' end
 local words=require('flipside_quick_cefr_words')
 local a1=words.A1:gsub('%s+',' '):match('^%s*(.-)%s*$')
 local a2=words.A2:gsub('%s+',' '):match('^%s*(.-)%s*$')
 local prefix='\nLocal approved base-word reference for Quick only (ordinary inflected forms are also checked; select only words that preserve the exact sense): '
 local full=prefix..a1..(level=='A2' and (' '..a2) or '')
 if #full<=budget then return full end
 if #prefix+#a1<=budget then return prefix..a1 end
 return ''
end
-- Common irregular inflections, with the level of the base form (not a new synonym).
local irregular={am='be',is='be',are='be',was='be',were='be',been='be',being='be',got='get',gotten='get',went='go',gone='go',came='come',became='become',ran='run',stood='stand',fell='fall',fallen='fall',rose='rise',risen='rise',lost='lose',held='hold',kept='keep',felt='feel',made='make',took='take',taken='take',gave='give',given='give',saw='see',seen='see',heard='hear',said='say',told='tell',thought='think',bought='buy',brought='bring',caught='catch',taught='teach',found='find',left='leave',met='meet',sat='sit',slept='sleep',woke='wake',woken='wake',broke='break',broken='break',drank='drink',drunk='drink',ate='eat',eaten='eat',wrote='write',written='write',drove='drive',driven='drive',flew='fly',flown='fly',grew='grow',grown='grow',drew='draw',drawn='draw',threw='throw',thrown='throw',chose='choose',chosen='choose',spoke='speak',spoken='speak',wore='wear',worn='wear',swam='swim',swum='swim',sang='sing',sung='sing',shook='shake',shaken='shake',won='win',built='build',sent='send',spent='spend',paid='pay',led='lead',fed='feed',fought='fight',hurt='hurt',cut='cut',put='put',set='set',hit='hit',let='let',read='read',feet='foot',teeth='tooth',men='man',women='woman',children='child',mice='mouse',geese='goose',people='people',better='good',best='good',worse='bad',worst='bad',less='little',least='little'}
-- Reuse the same curated irregular map in the strict individual validator.
function M.irregularBase(word) return irregular[word] end
local contractions={ ["can't"]='can not',["cannot"]='can not',["couldn't"]='could not',["don't"]='do not',["doesn't"]='does not',["didn't"]='did not',["isn't"]='is not',["aren't"]='are not',["wasn't"]='was not',["weren't"]='were not',["won't"]='will not',["wouldn't"]='would not',["shouldn't"]='should not',["haven't"]='have not',["hasn't"]='has not',["hadn't"]='had not',["i'm"]='i am' }
local function wordRank(w,leadingVerb)
 local t=vocabulary(); local exact=t[w]
 -- The minimum profile rank is a headword rank across POS. Handle frequent
 -- ambiguous irregular verb forms at the start of a verbal gloss explicitly.
 if leadingVerb and (w=='rose' or w=='saw' or w=='left' or w=='fell' or w=='stood') then return t[irregular[w]] or exact end
 if exact then return exact end
 if irregular[w] then return t[irregular[w]] end
 local stems={}
 local function add(s) if #s>=2 then stems[#stems+1]=s end end
 local function regular(s) add(s);add(s..'e');if s:match('([^aeiou])%1$') then add(s:sub(1,-2)) end end
 if w:match('ies$') then add(w:sub(1,-4)..'y') end
 if w:match('ied$') then add(w:sub(1,-4)..'y') end
 if w:match('ing$') then regular(w:sub(1,-4)) end
 if w:match('ed$') then regular(w:sub(1,-3)) end
 if w:match('es$') then add(w:sub(1,-3));add(w:sub(1,-2)) end
 if w:match('s$') then add(w:sub(1,-2)) end
 -- No arbitrary prefix stripping or adverb-to-adjective downgrade.
 local highest
 for _,s in ipairs(stems) do local n=t[s];if n and (not highest or n>highest) then highest=n end end
 return highest
end
function M.wordLevel(w) local n=wordRank(w:lower(),false); return n and levels[n] end
local grammar={and_=true,or_=true,but_=true,because=true,if_=true,when=true,while_=true,although=true,unless=true,whereas=true,which=true,who=true,whom=true,whose=true}
function M.check(gloss,level,lang,pos,target)
 local ceiling=rank[level];if not ceiling then return true end
 if lang~='English' then return true end -- only English has a local lexical profile
 local s=gloss:lower():gsub('’',"'"):gsub('‑','-'):gsub('–','-')
 if s:find("[^a-z0-9%s'%-]") then return nil,'unknown' end
 local n,links=0,0
 for token in s:gmatch("[a-z]+['a-z]*") do
  local expanded=contractions[token] or token
  if token:match("'s$") then expanded=token:sub(1,-3) end
  for w in expanded:gmatch('%S+') do
   n=n+1
   if grammar[w] or grammar[w..'_'] then links=links+1 end
   local r=wordRank(w,n==1 and (pos=='verb' or pos=='phrasal verb' or not pos))
   if not r then return nil,'unknown' end
   if r>ceiling then return nil,'above' end
  end
 end
 if n==0 then return nil,'unknown' end
 if ceiling==1 and links>1 then return nil,'grammar' end
 if ceiling==2 and links>2 then return nil,'grammar' end
 if target and s:match('^%s*(.-)%s*$')==target:lower() then return nil,'self' end
 return true
end
return M
