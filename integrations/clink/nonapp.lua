-- NoNapp experimental, session-only CMD/Clink lifecycle hooks.
-- No command text, history, or arguments are sent to NoNapp.
-- Supports the official Clink onbeginedit/onendedit and os.getpid APIs.
-- The manual harness sets NONAPP_CLI_PATH to its feature-branch CLI.
-- The opt-in manager embeds an explicit installed CLI path in its managed
-- copy. Temporary manual harnesses continue to override via environment.
local embedded_cli = nil -- NONAPP_MANAGED_CLI_PATH
local cli = os.getenv("NONAPP_CLI_PATH") or embedded_cli
if not cli or cli == "" then
    local localappdata = os.getenv("LOCALAPPDATA")
    if localappdata then
        cli = localappdata .. "\\Programs\\NoNapp\\NoNapp.Cli.exe"
    end
end

local pid = os.getpid()
local tracing = os.getenv("NONAPP_CLINK_TRACE") == "1"
local active = false
local initialized = false

local function notify(action)
    if not cli or not pid or pid <= 0 then return false end
    -- The executable path is quoted. Commands are constant strings, with a
    -- numeric PID only; no user command text is interpolated or executed here.
    local command = '"' .. cli .. '" shell-' .. action .. ' ' .. tostring(pid) .. ' >nul 2>nul'
    local ok = os.execute(command)
    return ok == true or ok == 0
end

clink.onbeginedit(function()
    -- This callback runs once CMD returns to its next prompt after a command
    -- finishes (including failed commands and Ctrl+C recovery).
    if tracing and not initialized then
        print("[NoNapp test] Clink hook active; CMD PID " .. tostring(pid))
        initialized = true
    end
    if active then
        notify("end")
        active = false
    end
end)

clink.onendedit(function(line)
    -- Editing finished. Only accepted nonempty input protects the following
    -- CMD command; an idle shell or cancelled empty edit never holds SYSTEM.
    if line and line:match("%S") then
        active = notify("begin")
        if tracing and not active then
            print("[NoNapp test] WARNING: shell-begin was not acknowledged.")
        end
    end
end)
