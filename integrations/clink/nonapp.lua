-- NoNapp experimental CMD interactive adapter. Requires Clink >= 1.2.
-- Register via 'clink installscripts <directory>' only for explicit testing.
-- Input text is NEVER changed and is NEVER sent to NoNapp.
local pid = os.getpid()
local exe = os.getenv("LOCALAPPDATA")
if exe then exe = exe .. "\\Programs\\NoNapp\\NoNapp.Cli.exe" end
local function notify(action)
    if not exe then return end
    -- cli path is an installation-owned path, not input from the command line.
    -- os.execute is synchronous and adds process startup overhead per command.
    local command = '"' .. exe .. '" shell-' .. action .. ' ' .. tostring(pid) .. ' >nul 2>nul'
    os.execute(command)
end
clink.onbeginedit(function() notify("end") end)
clink.onendedit(function(line)
    if line and line:match("%S") then notify("begin") end
end)
