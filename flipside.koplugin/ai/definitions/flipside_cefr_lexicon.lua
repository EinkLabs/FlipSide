-- Offline English headword reference. Stage 26: no generation acceptance changes.
-- Index offsets into the existing attributed CEFR-J/Octanove word list.
-- Generated for the exact packaged bytes; see docs/history/ai/foundation/QUICK-CEFR.md.
local M = {}
local levels = {'A1','A2','B1','B2','C1','C2'}
local size = 69241
local max_batch = 512
local index = {
    a={263,292,6416,728,15234,1305,32174,1356,52281,533,60717,758},
    b={556,546,7145,457,16540,747,33531,877,52815,276,61476,272},
    c={1103,523,7603,952,17288,1675,34409,2115,53092,978,61749,878},
    d={1627,258,8556,493,18964,1169,36525,1303,54071,585,62628,498},
    e={1886,233,9050,477,20134,975,37829,1127,54657,464,63127,534},
    f={2120,363,9528,434,21110,669,38957,672,55122,354,63662,254},
    g={2484,229,9963,230,21780,522,39630,453,55477,206,63917,106},
    h={2714,313,10194,247,22303,518,40084,482,55684,187,64024,317},
    i={3028,139,10442,327,22822,871,40567,1401,55872,681,64342,851},
    j={3168,47,10770,38,23694,96,41969,48,56554,35,65194,14},
    k={3216,66,10809,46,23791,44,42018,74,56590,13,65209,25},
    l={3283,212,10856,260,23836,464,42093,495,56604,138,65235,150},
    m={3496,288,11117,328,24301,734,42589,899,56743,302,65386,565},
    n={3785,145,11446,145,25036,438,43489,393,57046,140,65952,101},
    o={3931,117,11592,141,25475,452,43883,604,57187,157,66054,119},
    p={4049,386,11734,785,25928,1371,44488,1789,57345,793,66174,904},
    q={4436,30,12520,43,27300,52,46278,90,58139,30,67079,24},
    r={4467,204,12564,465,27353,1040,46369,1179,58170,576,67104,570},
    s={4672,798,13030,1225,28394,1827,47549,2030,58747,968,67675,625},
    t={5471,465,14256,392,30222,830,49580,1025,59716,342,68301,302},
    u={5937,59,14649,225,31053,435,50606,843,60059,318,68604,327},
    v={5997,56,14875,70,31489,247,51450,260,60378,208,68932,193},
    w={6054,282,14946,261,31737,416,51711,427,60587,114,69126,90},
    x={0,0,0,0,0,0,0,0,0,0,0,0},
    y={6337,64,15208,10,32154,9,52139,37,0,0,0,0},
    z={6402,3,15219,4,0,0,52177,14,60702,4,69217,17},
}

-- The source stays on disk: each query reads only the requested initial-letter
-- slices, with a single open handle per batch. No full vocabulary table or
-- persistent handles/cache; no lookups during startup. Not a sense-level rating.
local function normalize(word)
    if type(word) ~= 'string' or #word > 128 then return nil end
    word=word:lower()
    if not word:match('^[a-z]+$') then return nil end
    return word
end

function M.metadata()
    return {language='English', count=8215, counts={A1=1001,A2=1167,B1=2031,B2=2285,C1=890,C2=841},
        max_batch=max_batch, source_bytes=size, max_slice_bytes=7473,
        method='minimum published level across parts of speech; lowercase ASCII single headwords'}
end

function M.lookupMany(words)
    if type(words)~='table' or #words>max_batch then return nil,'invalid_input' end
    local groups, out, seen = {}, {}, {}
    for _,raw in ipairs(words) do
        local word=normalize(raw)
        if not word then return nil,'invalid_input' end
        if not seen[word] then
            seen[word]=true
            local first=word:sub(1,1)
            groups[first]=groups[first] or {}
            groups[first][#groups[first]+1]=word
        end
    end
    if not next(groups) then return out,'ok' end
    local loader=require('lib.core.flipside_loader')
    local file=io.open(loader.resource('ai/definitions/flipside_quick_cefr_words.lua'),'rb')
    if not file then return nil,'unavailable' end
    local ok,err=pcall(function()
        if file:seek('end')~=size then error('size') end
        for first, group in pairs(groups) do
            local spans=index[first]
            for i=1,6 do
                local offset,length=spans[i*2-1],spans[i*2]
                if length>0 then
                    -- Check both surrounding delimiters to catch a stale index.
                    if file:seek('set',offset-1)~=offset-1 then error('seek') end
                    local slice=file:read(length+2)
                    if not slice or #slice~=length+2 or not slice:sub(1,1):match('%s') or not slice:sub(-1):match('%s') then error('slice') end
                    local data=slice:sub(2,-2)
                    if data:find('[^a-z ]') then error('slice') end
                    for w in data:gmatch('%S+') do
                        if w:sub(1,1)~=first then error('slice') end
                        if seen[w] and not out[w] then out[w]=levels[i] end
                    end
                end
            end
        end
    end)
    file:close()
    if not ok then return nil,'unavailable' end
    return out,'ok'
end

function M.lookup(word)
    local w=normalize(word)
    if not w then return nil,'invalid_input' end
    local out,status=M.lookupMany({w})
    if not out then return nil,status end
    if out[w] then return out[w],'known' end
    return nil,'unknown'
end
return M
