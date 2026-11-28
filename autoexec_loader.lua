-- ACX autoexec loader (installed into Volt\autoexec by install_autoexec.bat)
-- Starts ACX Auto Farm automatically, but only inside Anime Champions X (needed for Auto Raid:
-- the raid runs on another server, so the script has to load again there by itself).
-- Uses workspace/ACX/autofarm.lua when it exists (dev machine, kept fresh by sync_to_volt.bat),
-- otherwise downloads the latest version from GitHub (any other machine).
-- Remove: install_autoexec.bat remove   (or delete %LOCALAPPDATA%\Volt\autoexec\ACX_AutoFarm.luau)
local URL = "https://raw.githubusercontent.com/Scripterkaa/anime-champion-x/main/autofarm.lua"

task.spawn(function()
    if not game:IsLoaded() then game.Loaded:Wait() end
    if game.GameId ~= 10778033190 then return end
    local genv = (getgenv and getgenv()) or _G
    genv.ACX_AUTOEXEC = true
    task.wait(2)
    local src, name
    if isfile and readfile and isfile("ACX/autofarm.lua") then
        src, name = readfile("ACX/autofarm.lua"), "=ACX/autofarm.lua"
    else
        local ok, body = pcall(function() return game:HttpGet(URL) end)
        if not ok or type(body) ~= "string" or #body < 1000 then
            warn("[ACX autoexec] download failed: " .. tostring(body))
            return
        end
        src, name = body, "=ACX autofarm (GitHub)"
    end
    local fn, err = loadstring(src, name)
    if not fn then
        warn("[ACX autoexec] compile error: " .. tostring(err))
        return
    end
    local ok, runErr = pcall(fn)
    if not ok then warn("[ACX autoexec] runtime error: " .. tostring(runErr)) end
end)
