-- Development-only syntax gate. Called by validate_structure.py; never loads the plugin.
local errors = 0
for i = 1, #arg do
    local chunk, err = loadfile(arg[i])
    if not chunk then
        io.stderr:write(arg[i] .. ': ' .. tostring(err) .. '\n')
        errors = errors + 1
    end
end
print('Lua syntax: ' .. (#arg - errors) .. '/' .. #arg)
if errors ~= 0 then os.exit(1) end
