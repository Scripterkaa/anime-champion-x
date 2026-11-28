--[[
    Anime Champion X - Recon (game-agnostic)
    Executor: Volt

    What it does
      1. Dumps the game layout: remotes, ReplicatedStorage tree, enemy candidates,
         ClickDetectors / ProximityPrompts, leaderstats, executor capabilities.
      2. Spy window (SPY_SECONDS): logs every FireServer / InvokeServer the game sends
         and every object that spawns in workspace (drops, enemies) while you play.
         -> During the window: attack enemies, pick up drops, use skills normally.

    Output
      - File : <Volt workspace>/ACX/recon_<time>.txt   (%LOCALAPPDATA%\Volt\workspace\ACX)
      - Also copied to clipboard (if the executor supports setclipboard)
]]

local SPY_SECONDS = 25

local Players          = game:GetService("Players")
local ReplicatedStorage= game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local StarterGui       = game:GetService("StarterGui")
local LP               = Players.LocalPlayer

local genv = (getgenv and getgenv()) or _G
local out = {}
local function w(s) out[#out + 1] = s end
local function say(s) print("[ACX recon] " .. s) end
local function notify(title, text)
    pcall(function()
        StarterGui:SetCore("SendNotification", { Title = title, Text = text, Duration = 6 })
    end)
end

local function fullName(inst)
    local ok, n = pcall(function() return inst:GetFullName() end)
    if ok then return n end
    return tostring(inst)
end

local function trunc(s, n)
    if #s > n then return string.sub(s, 1, n) .. "..." end
    return s
end

local function ser(v, depth, seen)
    depth = depth or 0
    local t = typeof(v)
    if v == nil then return "nil" end
    if t == "Instance" then
        return "<" .. v.ClassName .. ">" .. fullName(v)
    elseif t == "string" then
        return string.format("%q", trunc(v, 120))
    elseif t == "Vector3" then
        return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
    elseif t == "CFrame" then
        local p = v.Position
        return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
    elseif t == "EnumItem" then
        return tostring(v)
    elseif t == "table" then
        if depth >= 4 then return "{...}" end
        seen = seen or {}
        if seen[v] then return "{cycle}" end
        seen[v] = true
        local parts, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 20 then parts[#parts + 1] = "..."; break end
            parts[#parts + 1] = "[" .. ser(k, depth + 1, seen) .. "]=" .. ser(val, depth + 1, seen)
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    elseif t == "number" or t == "boolean" then
        return tostring(v)
    end
    return t .. "(" .. tostring(v) .. ")"
end

local function isPlayerChar(m)
    return m:IsA("Model") and Players:GetPlayerFromCharacter(m) ~= nil
end

local function inAnyCharacter(inst)
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character and inst:IsDescendantOf(p.Character) then return true end
    end
    return false
end

---------------------------------------------------------------- header
w("==== ACX RECON ====")
w("Time      : " .. os.date("%Y-%m-%d %H:%M:%S"))
w("PlaceId   : " .. tostring(game.PlaceId) .. "   GameId: " .. tostring(game.GameId))
local okInfo, info = pcall(function()
    return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId)
end)
if okInfo and info then w("Game name : " .. tostring(info.Name)) end
if identifyexecutor then
    local ok, a, b = pcall(identifyexecutor)
    if ok then w("Executor  : " .. tostring(a) .. " " .. tostring(b or "")) end
end

local caps = {}
local capNames = { "hookmetamethod", "getnamecallmethod", "checkcaller", "newcclosure", "hookfunction",
    "fireclickdetector", "fireproximityprompt", "firetouchinterest", "getgc", "getconnections",
    "writefile", "readfile", "makefolder", "setclipboard", "gethui" }
for _, n in ipairs(capNames) do
    caps[#caps + 1] = n .. "=" .. ((genv[n] ~= nil or getfenv()[n] ~= nil) and "Y" or "n")
end
w("Caps      : " .. table.concat(caps, " "))
w("")

---------------------------------------------------------------- remotes
w("==== REMOTES (ReplicatedStorage / Workspace / LocalPlayer) ====")
local remoteCount = 0
local function scanRemotes(root)
    for _, d in ipairs(root:GetDescendants()) do
        if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("UnreliableRemoteEvent") then
            remoteCount = remoteCount + 1
            if remoteCount <= 400 then
                w(string.format("  %-22s %s", d.ClassName, fullName(d)))
            end
        end
    end
end
scanRemotes(ReplicatedStorage)
scanRemotes(workspace)
scanRemotes(LP)
if remoteCount > 400 then w("  ... " .. (remoteCount - 400) .. " more") end
w("  total: " .. remoteCount)
w("")

---------------------------------------------------------------- ReplicatedStorage tree
w("==== ReplicatedStorage TREE (depth 3) ====")
local function tree(inst, depth, maxDepth, indent)
    local kids = inst:GetChildren()
    local shown = 0
    for _, c in ipairs(kids) do
        shown = shown + 1
        if shown > 40 then
            w(indent .. "... " .. (#kids - 40) .. " more")
            break
        end
        w(indent .. c.Name .. "  [" .. c.ClassName .. "]" .. ((#c:GetChildren() > 0) and ("  (" .. #c:GetChildren() .. ")") or ""))
        if depth < maxDepth then tree(c, depth + 1, maxDepth, indent .. "  ") end
    end
end
tree(ReplicatedStorage, 1, 3, "  ")
w("")

---------------------------------------------------------------- workspace top level
w("==== WORKSPACE TOP LEVEL ====")
for _, c in ipairs(workspace:GetChildren()) do
    w(string.format("  %-30s [%s] children=%d", c.Name, c.ClassName, #c:GetChildren()))
end
w("")

---------------------------------------------------------------- enemy candidates
w("==== ENEMY CANDIDATES (models with Humanoid or Health attribute, not players) ====")
local groups, groupOrder, firstEnemy = {}, {}, nil
for _, d in ipairs(workspace:GetDescendants()) do
    local m
    if d:IsA("Humanoid") then
        m = d.Parent
    elseif d:IsA("Model") and (type(d:GetAttribute("Health")) == "number" or type(d:GetAttribute("HP")) == "number") then
        m = d
    end
    if m and m:IsA("Model") and not isPlayerChar(m) and not inAnyCharacter(m) then
        local key = m.Parent and fullName(m.Parent) or "nil"
        local g = groups[key]
        if not g then
            g = { count = 0, names = {}, nameOrder = {} }
            groups[key] = g
            groupOrder[#groupOrder + 1] = key
        end
        g.count = g.count + 1
        if not g.names[m.Name] then
            g.names[m.Name] = true
            g.nameOrder[#g.nameOrder + 1] = m.Name
        end
        if not firstEnemy then firstEnemy = m end
    end
end
for _, key in ipairs(groupOrder) do
    local g = groups[key]
    local sample = {}
    for i = 1, math.min(6, #g.nameOrder) do sample[i] = g.nameOrder[i] end
    w(string.format("  %s  x%d  e.g. %s", key, g.count, table.concat(sample, ", ")))
end
if #groupOrder == 0 then w("  (none found - enemies may spawn later, see SPAWNED section)") end

if firstEnemy then
    w("")
    w("  -- sample enemy structure: " .. fullName(firstEnemy))
    local attrs = {}
    for k, v in pairs(firstEnemy:GetAttributes()) do attrs[#attrs + 1] = k .. "=" .. ser(v) end
    w("  attributes: " .. (#attrs > 0 and table.concat(attrs, ", ") or "(none)"))
    for _, c in ipairs(firstEnemy:GetChildren()) do
        local line = "    " .. c.Name .. " [" .. c.ClassName .. "]"
        if c:IsA("ValueBase") then line = line .. " = " .. ser(c.Value) end
        w(line)
        for _, cc in ipairs(c:GetChildren()) do
            if cc:IsA("ValueBase") or cc:IsA("ClickDetector") or cc:IsA("ProximityPrompt") or cc:IsA("BillboardGui") then
                local l2 = "      " .. cc.Name .. " [" .. cc.ClassName .. "]"
                if cc:IsA("ValueBase") then l2 = l2 .. " = " .. ser(cc.Value) end
                w(l2)
            end
        end
    end
end
w("")

---------------------------------------------------------------- owned by me (pets / champions)
w("==== OBJECTS NAMED AFTER ME (likely my pets/champions - must be excluded) ====")
local mine = 0
for _, d in ipairs(workspace:GetDescendants()) do
    if (d:IsA("Folder") or d:IsA("Model")) and (d.Name == LP.Name or d.Name == tostring(LP.UserId)) and d ~= LP.Character then
        mine = mine + 1
        if mine <= 20 then w("  " .. fullName(d) .. " [" .. d.ClassName .. "] children=" .. #d:GetChildren()) end
    end
end
if mine == 0 then w("  (none)") end
w("")

---------------------------------------------------------------- detectors / prompts
w("==== ClickDetector / ProximityPrompt (grouped by grandparent) ====")
local dgroups, dorder = {}, {}
for _, d in ipairs(workspace:GetDescendants()) do
    if d:IsA("ClickDetector") or d:IsA("ProximityPrompt") then
        local gp = d.Parent and d.Parent.Parent
        local key = d.ClassName .. " in " .. (gp and fullName(gp) or "?")
        if not dgroups[key] then
            dgroups[key] = { count = 0, sample = d }
            dorder[#dorder + 1] = key
        end
        dgroups[key].count = dgroups[key].count + 1
    end
end
for i, key in ipairs(dorder) do
    if i > 40 then w("  ... more"); break end
    local g = dgroups[key]
    local extra = ""
    if g.sample:IsA("ProximityPrompt") then extra = "  action=" .. ser(g.sample.ActionText) end
    w(string.format("  %s  x%d  e.g. %s%s", key, g.count, fullName(g.sample), extra))
end
if #dorder == 0 then w("  (none)") end
w("")

---------------------------------------------------------------- player
w("==== PLAYER ====")
local ls = LP:FindFirstChild("leaderstats")
if ls then
    for _, v in ipairs(ls:GetChildren()) do
        if v:IsA("ValueBase") then w("  leaderstats." .. v.Name .. " = " .. ser(v.Value)) end
    end
end
local pattrs = {}
for k, v in pairs(LP:GetAttributes()) do pattrs[#pattrs + 1] = k .. "=" .. ser(v) end
w("  player attributes: " .. (#pattrs > 0 and trunc(table.concat(pattrs, ", "), 800) or "(none)"))
local bp = LP:FindFirstChildOfClass("Backpack")
if bp then
    local tools = {}
    for _, t in ipairs(bp:GetChildren()) do tools[#tools + 1] = t.Name end
    w("  backpack: " .. (#tools > 0 and table.concat(tools, ", ") or "(empty)"))
end
local pg = LP:FindFirstChildOfClass("PlayerGui")
if pg then
    local guis = {}
    for _, g in ipairs(pg:GetChildren()) do
        if g:IsA("ScreenGui") then guis[#guis + 1] = g.Name end
    end
    w("  ScreenGuis: " .. trunc(table.concat(guis, ", "), 1000))
end
w("")

---------------------------------------------------------------- spy window
local hasHook = (hookmetamethod ~= nil) and (getnamecallmethod ~= nil)
local calls, clicks, spawned, spawnOrder = {}, {}, {}, {}
local conns = {}

local function ensureHook()
    if genv.ACX_HOOKED then return true end
    if not hasHook then return false end
    local wrap = newcclosure or function(f) return f end
    local isOurs = checkcaller or function() return false end
    local old
    old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
        local m = getnamecallmethod()
        local cb = genv.ACX_ONCALL
        if cb and (m == "FireServer" or m == "InvokeServer") and not isOurs() then
            pcall(cb, self, m, ...)
        end
        return old(self, ...)
    end))
    genv.ACX_HOOKED = true
    return true
end

local function cloneArgs(v, d)
    if type(v) ~= "table" or d > 4 then return v end
    local c = {}
    for k, x in pairs(v) do c[k] = cloneArgs(x, d + 1) end
    return c
end

if ensureHook() then
    genv.ACX_ONCALL = function(remote, method, ...)
        if typeof(remote) ~= "Instance" then return end
        if #calls >= 3000 then return end
        calls[#calls + 1] = { remote = remote, method = method, args = cloneArgs(table.pack(...), 0), t = os.clock() }
    end
else
    w("!! hookmetamethod not available - remote spy skipped")
end

conns[#conns + 1] = UserInputService.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        clicks[#clicks + 1] = os.clock()
    end
end)

conns[#conns + 1] = workspace.DescendantAdded:Connect(function(d)
    if not (d:IsA("BasePart") or d:IsA("Model")) then return end
    if inAnyCharacter(d) then return end
    local parent = d.Parent
    if parent and (parent:IsA("Model") and parent ~= workspace) and not parent:IsA("Folder") then
        -- skip parts inside a freshly spawned model, the model itself is logged
        if spawned[parent.ClassName .. " " .. parent.Name] then return end
    end
    local key = d.ClassName .. " " .. d.Name
    local s = spawned[key]
    if not s then
        s = { count = 0, where = parent and fullName(parent) or "?" }
        spawned[key] = s
        spawnOrder[#spawnOrder + 1] = key
    end
    s.count = s.count + 1
end)

notify("ACX Recon", "Spy " .. SPY_SECONDS .. "s: attack enemies + collect drops now!")
say("Spy started for " .. SPY_SECONDS .. "s - attack enemies and collect drops now")
local t0 = os.clock()
while os.clock() - t0 < SPY_SECONDS do
    task.wait(1)
end
genv.ACX_ONCALL = nil
for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end

---------------------------------------------------------------- spy results
w("==== REMOTE CALLS DURING SPY (" .. SPY_SECONDS .. "s, " .. #clicks .. " mouse clicks) ====")
local rg, rorder = {}, {}
for _, c in ipairs(calls) do
    local key = c.method .. "  " .. fullName(c.remote)
    local g = rg[key]
    if not g then
        g = { count = 0, afterClick = 0, sigs = {}, sigOrder = {} }
        rg[key] = g
        rorder[#rorder + 1] = key
    end
    g.count = g.count + 1
    for _, k in ipairs(clicks) do
        if c.t >= k and c.t - k < 0.35 then
            g.afterClick = g.afterClick + 1
            break
        end
    end
    local parts = {}
    for i = 1, c.args.n do parts[i] = ser(c.args[i]) end
    local sig = trunc(table.concat(parts, ", "), 400)
    if not g.sigs[sig] and #g.sigOrder < 3 then
        g.sigs[sig] = true
        g.sigOrder[#g.sigOrder + 1] = sig
    end
end
table.sort(rorder, function(a, b) return rg[a].count > rg[b].count end)
for _, key in ipairs(rorder) do
    local g = rg[key]
    w(string.format("  x%-4d afterClick=%-4d %s", g.count, g.afterClick, key))
    for _, sig in ipairs(g.sigOrder) do w("        args: " .. sig) end
end
if #rorder == 0 then w("  (no remote calls captured)") end
w("")

w("==== SPAWNED IN WORKSPACE DURING SPY (drops / respawned enemies) ====")
table.sort(spawnOrder, function(a, b) return spawned[a].count > spawned[b].count end)
for i, key in ipairs(spawnOrder) do
    if i > 50 then w("  ... more"); break end
    w(string.format("  x%-4d %-40s in %s", spawned[key].count, key, spawned[key].where))
end
if #spawnOrder == 0 then w("  (nothing)") end

---------------------------------------------------------------- write
local text = table.concat(out, "\n")
local fname = "ACX/recon_" .. os.time() .. ".txt"
local saved = false
if writefile then
    saved = pcall(function()
        if makefolder and not (isfolder and isfolder("ACX")) then makefolder("ACX") end
        writefile(fname, text)
    end)
end
local copied = false
if setclipboard then copied = pcall(setclipboard, text) end

say("Done. " .. remoteCount .. " remotes, " .. #calls .. " calls captured")
if saved then say("Saved to workspace/" .. fname) end
if copied then say("Copied to clipboard") end
notify("ACX Recon", "Done" .. (saved and (" - saved " .. fname) or "") .. (copied and " + clipboard" or ""))
if not saved and not copied then print(text) end
