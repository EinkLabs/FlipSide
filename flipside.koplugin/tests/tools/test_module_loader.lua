-- Run in an isolated copy from the plugin root. Synthetic move does not touch installed data.
local fs = require('lfs')
local root = fs.currentdir() .. '/'
local oldpath = package.path
local searchers = package.searchers or package.loaders
local count = #searchers
local loader_path = root .. 'lib/core/flipside_loader.lua'
local L = assert(loadfile(loader_path))()
package.loaded['lib.core.flipside_loader'] = L
assert(L.install() == L and L.install() == L and #searchers == count+1)
assert(package.path == oldpath and L.root() == root)
assert(L.resource('assets/icons/floating-search.svg') == root .. 'assets/icons/floating-search.svg')
for _,p in ipairs({'../x','a/../b','/x','a\\b','C:/x'}) do assert(not pcall(L.resource,p)) end
-- Native module/preload and cached objects must retain their identities.
local marker = {}; package.preload.flipside_ai_languages = function() return marker end
assert(require('flipside_ai_languages') == marker)
package.preload.flipside_ai_languages = nil; package.loaded.flipside_ai_languages = nil
package.path = '/no-such-path/?.lua'
local langs = require('flipside_ai_languages')
assert(langs == require('flipside_ai_languages') and langs == package.loaded.flipside_ai_languages)
assert(langs == require('ai.settings.flipside_ai_languages'))
assert(langs == require('ai/settings/flipside_ai_languages'))
assert(require('lib.core.flipside_loader') == L)
assert(fs.chdir('/tmp'))
-- Stage 05: actual moved modules, not synthetic copies. Keep canonical identity.
local intensive = require('flipside_intensive')
assert(intensive == require('lib.review.flipside_intensive'))
assert(intensive == require('lib/review/flipside_intensive'))
assert(intensive == package.loaded.flipside_intensive)
local review = require('lib.review.flipside_review_mode')
assert(review == require('flipside_review_mode') and review == package.loaded.flipside_review_mode)
package.preload.logger = function() return {warn=function() end, info=function() end} end
local compat = require('flipside_compat')
assert(compat == require('lib.core.flipside_compat') and compat == package.loaded.flipside_compat)
package.preload.logger = nil
assert(require('flipside_ai_providers').get('openai'))
assert(io.open(L.resource('assets/icons/floating-search.svg'),'rb')):close()
-- Stage 10: load the actual moved modules with the original canonical keys.
local quick = require('flipside_quick_cefr')
assert(quick == require('ai.definitions.flipside_quick_cefr'))
local words = require('flipside_quick_cefr_words')
assert(words == require('ai/definitions/flipside_quick_cefr_words'))
assert(type(words.A1) == 'string' and #words.A1 > 0)
package.preload.logger = function() return {warn=function() end, info=function() end} end
package.preload.datastorage = function() return {} end
package.preload.util = function() return {} end
local diag = require('flipside_diagnostics')
assert(diag == require('lib.diagnostics.flipside_diagnostics'))
local trace = require('lib.diagnostics.flipside_sleep_trace')
assert(trace == require('flipside_sleep_trace'))
assert(diag == package.loaded.flipside_diagnostics and trace == package.loaded.flipside_sleep_trace)
package.preload.logger = nil
package.preload.datastorage = nil
package.preload.util = nil
assert(fs.chdir(root))
package.path = oldpath
-- Simulate a future move by installing an isolated loader from an altered registry.
-- Use a temporary directory, not actual production paths.
local tmp = os.tmpname(); os.remove(tmp); assert(fs.mkdir(tmp))
assert(fs.mkdir(tmp..'/lib')); assert(fs.mkdir(tmp..'/lib/core')); assert(fs.mkdir(tmp..'/ai')); assert(fs.mkdir(tmp..'/ai/context'))
local file = assert(io.open(loader_path,'rb')); local code=file:read('*a'); file:close()
local replaced
code, replaced = code:gsub('"ai/settings/flipside_ai_languages%.lua"','"ai/context/flipside_ai_languages.lua"',1)
assert(replaced == 1)
local function write(path,s) local f=assert(io.open(path,'wb')); assert(f:write(s)); f:close() end
write(tmp..'/lib/core/flipside_loader.lua',code)
write(tmp..'/ai/context/flipside_ai_languages.lua','_G.__fs_loader_count=(_G.__fs_loader_count or 0)+1; return {test=true}')
write(tmp..'/flipside_ai_languages.lua','error("stale flat module must not load")')
local moved = assert(loadfile(tmp..'/lib/core/flipside_loader.lua'))(); moved.install()
package.loaded.flipside_ai_languages=nil
package.loaded['ai.context.flipside_ai_languages']=nil
local alias=require('ai.context.flipside_ai_languages')
assert(alias.test and require('flipside_ai_languages')==alias and _G.__fs_loader_count==1)
assert(package.loaded.flipside_ai_languages==alias)
assert(require('ai/context/flipside_ai_languages')==alias and _G.__fs_loader_count==1)
-- A missing registered module fails rather than loading stale root copy.
package.loaded.flipside_ai_languages=nil
assert(os.remove(tmp..'/ai/context/flipside_ai_languages.lua'))
local ok,err=pcall(require,'flipside_ai_languages'); assert(not ok and tostring(err):find('cannot load flipside_ai_languages',1,true))
for _,p in ipairs({'lib/core/flipside_loader.lua','flipside_ai_languages.lua'}) do assert(os.remove(tmp..'/'..p)) end
for _,p in ipairs({'lib/core','lib','ai/context','ai'}) do assert(fs.rmdir(tmp..'/'..p)) end
assert(fs.rmdir(tmp))
print('PASS loader: idempotence, cache, preload, unrelated paths, CWD, move, alias, stale file, missing target, resource safety')
