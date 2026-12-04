-- Host-only test launcher; never called during KOReader startup.
local script = assert(arg[1], 'test path required')
require('lib.core.flipside_loader').install()
local chunk, err = loadfile(script)
if not chunk then io.stderr:write(tostring(err), '\n'); os.exit(1) end
local ok, failure = pcall(chunk)
if not ok then io.stderr:write(tostring(failure), '\n'); os.exit(1) end
