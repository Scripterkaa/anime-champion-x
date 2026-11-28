-- ACX Loader (Volt)
-- Reads the script from the Volt workspace folder and runs it:
--   %LOCALAPPDATA%\Volt\workspace\ACX\autofarm.lua
-- Edit the script there (or run sync_to_volt.bat) - no need to paste it into Volt again.

local FILE = "ACX/autofarm.lua"

local function fail(msg)
    warn("[ACX loader] " .. msg)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "ACX loader", Text = msg, Duration = 8 })
    end)
end

if not (readfile and isfile) then
    fail("executor has no readfile/isfile")
    return
end
if not isfile(FILE) then
    fail("not found: workspace/" .. FILE .. " (run sync_to_volt.bat)")
    return
end

local fn, err = loadstring(readfile(FILE), "=" .. FILE)
if not fn then
    fail("compile error: " .. tostring(err))
    return
end

local ok, runErr = pcall(fn)
if not ok then fail("runtime error: " .. tostring(runErr)) end
