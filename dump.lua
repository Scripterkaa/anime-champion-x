--[[
    ACX Dump - static dump of the game for analysis
    Executor: Volt

    Output folder: <Volt workspace>/ACX/dump/<PlaceId>_<date>_<time>/
      00_info.txt               place, executor caps, CollectionService tags, enemy candidates
      01_remotes.txt            every Remote/Bindable (incl. nil-parented) with full path
      10_ReplicatedStorage.txt  full tree (parts/meshes/effects summarized as counts)
      11_ReplicatedFirst.txt
      12_Workspace.txt
      13_Player.txt             LocalPlayer: PlayerScripts, Backpack, leaderstats, attributes, PlayerGui (shallow)
      14_StarterPlayer.txt
      20_modules.txt            what each loaded ModuleScript returns (keys, functions, values)
      src/*.lua                 decompiled sources of interesting scripts (if executor has decompile)

    Nothing is fired / changed in the game. Modules the game has not loaded yet are NOT required
    unless CFG.REQUIRE_UNLOADED = true.
]]

local CFG = {
    MAX_DEPTH         = 12,
    SAME_COLLAPSE     = 3,      -- siblings with same Name+Class: show the first, count the rest
    CLASS_COLLAPSE    = 25,     -- more distinct-named siblings of one class than this: show 3, list names
    PLAYERGUI_DEPTH   = 3,
    REQUIRE_UNLOADED  = false,
    MODULE_DEPTH      = 2,
    MODULE_MAX_KEYS   = 80,
    DECOMPILE         = "keywords", -- "keywords" | "all" | "off"
    DECOMPILE_MAX     = 150,
    DECOMPILE_TIMEOUT = 15,
    KEYWORDS = { "network", "remote", "combat", "attack", "enemy", "enemies", "mob", "monster", "boss",
        "damage", "hit", "click", "farm", "pet", "champion", "unit", "data", "controller", "service",
        "handler", "manager", "client", "skill", "ability", "weapon", "tool", "reward", "drop", "quest",
        "world", "zone", "area", "spawn", "target", "fight", "battle", "wave", "config", "settings" },
    DECOMPILE_SKIP = { "playermodule", "rbxcharactersounds", "chatscript", "bubblechat", "chatmain",
        "_index" },
}

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ReplicatedFirst   = game:GetService("ReplicatedFirst")
local StarterPlayer     = game:GetService("StarterPlayer")
local CollectionService = game:GetService("CollectionService")
local StarterGui        = game:GetService("StarterGui")
local LP                = Players.LocalPlayer

local genv = (getgenv and getgenv()) or _G
local function has(name)
    local ok, v = pcall(function() return genv[name] or getfenv()[name] end)
    return ok and v ~= nil
end

local function log(s) print("[ACX dump] " .. s) end
local function notify(text)
    pcall(function() StarterGui:SetCore("SendNotification", { Title = "ACX Dump", Text = text, Duration = 6 }) end)
end

---------------------------------------------------------------- output folder
if not (writefile and makefolder) then
    notify("executor has no writefile/makefolder")
    error("[ACX dump] executor has no writefile/makefolder")
end
local DIR = "ACX/dump/" .. tostring(game.PlaceId) .. "_" .. os.date("%Y%m%d_%H%M%S")
for _, d in ipairs({ "ACX", "ACX/dump", DIR, DIR .. "/src" }) do
    pcall(function()
        if not (isfolder and isfolder(d)) then makefolder(d) end
    end)
end

local function save(name, lines)
    local ok, err = pcall(writefile, DIR .. "/" .. name, table.concat(lines, "\n"))
    if ok then
        log("wrote " .. name .. " (" .. #lines .. " lines)")
    else
        log("FAILED " .. name .. ": " .. tostring(err))
    end
end

---------------------------------------------------------------- formatting helpers
local function trunc(s, n)
    s = tostring(s)
    if #s > n then return string.sub(s, 1, n) .. "..." end
    return s
end

local function fullName(inst)
    local ok, n = pcall(function() return inst:GetFullName() end)
    if ok then return n end
    return tostring(inst)
end

local function ser(v)
    local t = typeof(v)
    if v == nil then return "nil" end
    if t == "string" then return string.format("%q", trunc(v, 100)) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "Vector3" then return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) end
    if t == "Vector2" then return string.format("V2(%.1f,%.1f)", v.X, v.Y) end
    if t == "CFrame" then
        local p = v.Position
        return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
    end
    if t == "Color3" then return string.format("RGB(%d,%d,%d)", v.R * 255, v.G * 255, v.B * 255) end
    if t == "Instance" then return "<" .. v.ClassName .. ">" .. fullName(v) end
    if t == "EnumItem" then return tostring(v) end
    if t == "table" then return "table" end
    return t .. "(" .. trunc(tostring(v), 60) .. ")"
end

local function attrsStr(inst)
    local ok, a = pcall(function() return inst:GetAttributes() end)
    if not ok or next(a) == nil then return "" end
    local keys = {}
    for k in pairs(a) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. ser(a[k]) end
    return "  @{" .. trunc(table.concat(parts, ", "), 400) .. "}"
end

local function isNoise(inst)
    return inst:IsA("BasePart") or inst:IsA("DataModelMesh") or inst:IsA("FaceInstance")
        or inst:IsA("Attachment") or inst:IsA("JointInstance") or inst:IsA("WeldConstraint")
        or inst:IsA("Constraint") or inst:IsA("SurfaceAppearance") or inst:IsA("ParticleEmitter")
        or inst:IsA("Beam") or inst:IsA("Trail") or inst:IsA("Light") or inst:IsA("Sound")
        or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") or inst:IsA("Highlight")
        or inst:IsA("Clothing") or inst:IsA("BodyColors") or inst:IsA("ShirtGraphic")
        or inst:IsA("UIComponent") or inst:IsA("Accessory") or inst:IsA("Animation")
        or inst:IsA("SoundEffect") or inst:IsA("WrapLayer") or inst:IsA("WrapTarget")
end

local function interestingChild(c)
    return c:IsA("ClickDetector") or c:IsA("ProximityPrompt") or c:IsA("TouchTransmitter")
        or c:IsA("ValueBase") or c:IsA("LuaSourceContainer") or c:IsA("RemoteEvent")
        or c:IsA("RemoteFunction") or c:IsA("BindableEvent") or c:IsA("BindableFunction")
end

-- noise objects are still shown when they carry something useful
local function isBoring(c)
    if not isNoise(c) then return false end
    local ok, a = pcall(function() return c:GetAttributes() end)
    if ok and next(a) ~= nil then return false end
    for _, cc in ipairs(c:GetChildren()) do
        if interestingChild(cc) then return false end
    end
    return true
end

local function extras(inst)
    local s = ""
    if inst:IsA("ValueBase") then
        local ok, v = pcall(function() return inst.Value end)
        if ok then s = s .. " = " .. ser(v) end
    end
    if inst:IsA("Humanoid") then
        s = s .. string.format(" hp=%s/%s ws=%s", tostring(inst.Health), tostring(inst.MaxHealth), tostring(inst.WalkSpeed))
    end
    if inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") or inst:IsA("UnreliableRemoteEvent") then
        s = s .. "  <REMOTE>"
    end
    if inst:IsA("ProximityPrompt") then
        s = s .. " action=" .. ser(inst.ActionText) .. " object=" .. ser(inst.ObjectText) .. " hold=" .. tostring(inst.HoldDuration)
    end
    if inst:IsA("ClickDetector") then
        s = s .. " range=" .. tostring(inst.MaxActivationDistance)
    end
    if inst:IsA("BasePart") then
        s = s .. " " .. ser(inst.Position)
    end
    if inst:IsA("Model") and inst ~= workspace then
        local ok, cf = pcall(inst.GetPivot, inst)
        if ok then s = s .. " " .. ser(cf.Position) end
    end
    if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
        local ok, t = pcall(function() return inst.Text end)
        if ok and t ~= "" then s = s .. " text=" .. ser(t) end
    end
    if inst:IsA("LuaSourceContainer") then
        local ok, en = pcall(function() return inst.Enabled end)
        if ok and en == false then s = s .. " (disabled)" end
    end
    return s .. attrsStr(inst)
end

---------------------------------------------------------------- tree dump
local visited = 0
local function tick()
    visited = visited + 1
    if visited % 1500 == 0 then task.wait() end
end

local dumpInst -- forward

local function dumpChildren(inst, depth, indent, lines, opt)
    local kids = inst:GetChildren()
    if #kids == 0 then return end
    if depth >= (opt.maxDepth or CFG.MAX_DEPTH) then
        lines[#lines + 1] = indent .. "  ... (" .. #kids .. " children, max depth)"
        return
    end
    local groups, orderList, boring = {}, {}, 0
    for _, c in ipairs(kids) do
        tick()
        if isBoring(c) then
            boring = boring + 1
        else
            local key = c.ClassName .. "|" .. c.Name
            local g = groups[key]
            if not g then
                g = { n = 0, first = c }
                groups[key] = g
                orderList[#orderList + 1] = g
            end
            g.n = g.n + 1
        end
    end
    local classCount = {}
    for _, g in ipairs(orderList) do
        local cls = g.first.ClassName
        classCount[cls] = (classCount[cls] or 0) + 1
    end
    local printedOfClass, restNames, restOrder = {}, {}, {}
    for _, g in ipairs(orderList) do
        local cls = g.first.ClassName
        local manyOfClass = classCount[cls] > CFG.CLASS_COLLAPSE
        if manyOfClass and (printedOfClass[cls] or 0) >= 3 then
            if not restNames[cls] then
                restNames[cls] = {}
                restOrder[#restOrder + 1] = cls
            end
            local nm = g.first.Name
            if g.n > 1 then nm = nm .. " x" .. g.n end
            table.insert(restNames[cls], nm)
        else
            printedOfClass[cls] = (printedOfClass[cls] or 0) + 1
            dumpInst(g.first, depth + 1, indent .. "  ", lines, opt)
            if g.n > 1 then
                lines[#lines + 1] = indent .. "  ^ x" .. g.n .. " siblings with this same name/class"
            end
        end
    end
    for _, cls in ipairs(restOrder) do
        local list = restNames[cls]
        lines[#lines + 1] = indent .. "  ... " .. #list .. " more " .. cls .. ": " .. trunc(table.concat(list, ", "), 4000)
    end
    if boring > 0 then
        lines[#lines + 1] = indent .. "  (+" .. boring .. " parts/meshes/effects)"
    end
end

dumpInst = function(inst, depth, indent, lines, opt)
    tick()
    if #lines > 250000 then return end
    if inst:IsA("Model") and inst ~= LP.Character and Players:GetPlayerFromCharacter(inst) then
        lines[#lines + 1] = indent .. inst.Name .. " [Model] <player character>"
        return
    end
    if inst:IsA("Terrain") then
        lines[#lines + 1] = indent .. inst.Name .. " [Terrain]"
        return
    end
    lines[#lines + 1] = indent .. inst.Name .. " [" .. inst.ClassName .. "]" .. extras(inst)
    dumpChildren(inst, depth, indent, lines, opt)
end

local function dumpRoot(title, root, file, opt)
    opt = opt or {}
    local lines = { "==== " .. title .. " : " .. fullName(root) .. " ====", "" }
    local ok, err = pcall(dumpInst, root, 0, "", lines, opt)
    if not ok then lines[#lines + 1] = "!! error: " .. tostring(err) end
    save(file, lines)
end

---------------------------------------------------------------- 00 info
notify("Dumping... game may freeze for a few seconds")
log("Output: workspace/" .. DIR)

do
    local L = {}
    L[#L + 1] = "==== ACX DUMP INFO ===="
    L[#L + 1] = "Time      : " .. os.date("%Y-%m-%d %H:%M:%S")
    L[#L + 1] = "PlaceId   : " .. tostring(game.PlaceId) .. "   GameId: " .. tostring(game.GameId) .. "   PlaceVersion: " .. tostring(game.PlaceVersion)
    local okI, info = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId) end)
    if okI and info then L[#L + 1] = "Game name : " .. tostring(info.Name) end
    if identifyexecutor then
        local ok, a, b = pcall(identifyexecutor)
        if ok then L[#L + 1] = "Executor  : " .. tostring(a) .. " " .. tostring(b or "") end
    end
    local caps = {}
    for _, n in ipairs({ "decompile", "getscriptbytecode", "getloadedmodules", "getnilinstances", "getgc",
        "getsenv", "getconnections", "hookmetamethod", "getnamecallmethod", "hookfunction", "checkcaller",
        "newcclosure", "fireclickdetector", "fireproximityprompt", "firetouchinterest", "getrawmetatable",
        "setclipboard", "gethui" }) do
        caps[#caps + 1] = n .. "=" .. (has(n) and "Y" or "n")
    end
    L[#L + 1] = "Caps      : " .. table.concat(caps, " ")
    L[#L + 1] = ""

    L[#L + 1] = "==== CollectionService TAGS ===="
    local okT, tags = pcall(function() return CollectionService:GetAllTags() end)
    if okT and tags then
        table.sort(tags)
        for _, tag in ipairs(tags) do
            local okG, list = pcall(function() return CollectionService:GetTagged(tag) end)
            if okG and list and #list > 0 then
                local sample = {}
                for i = 1, math.min(2, #list) do sample[i] = fullName(list[i]) end
                L[#L + 1] = string.format("  %-30s x%-5d e.g. %s", tag, #list, table.concat(sample, " | "))
            end
        end
    else
        L[#L + 1] = "  (GetAllTags failed)"
    end
    L[#L + 1] = ""

    L[#L + 1] = "==== ENEMY CANDIDATES (Models with Humanoid / Health attr, not players) ===="
    local groups, order = {}, {}
    for i, d in ipairs(workspace:GetDescendants()) do
        if i % 3000 == 0 then task.wait() end
        local m
        if d:IsA("Humanoid") then
            m = d.Parent
        elseif d:IsA("Model") and (type(d:GetAttribute("Health")) == "number" or type(d:GetAttribute("HP")) == "number") then
            m = d
        end
        if m and m:IsA("Model") and not Players:GetPlayerFromCharacter(m) then
            local key = m.Parent and fullName(m.Parent) or "nil"
            local g = groups[key]
            if not g then
                g = { n = 0, names = {}, list = {} }
                groups[key] = g
                order[#order + 1] = key
            end
            g.n = g.n + 1
            if not g.names[m.Name] and #g.list < 8 then
                g.names[m.Name] = true
                g.list[#g.list + 1] = m.Name
            end
        end
    end
    for _, key in ipairs(order) do
        L[#L + 1] = string.format("  %s  x%d  e.g. %s", key, groups[key].n, table.concat(groups[key].list, ", "))
    end
    if #order == 0 then L[#L + 1] = "  (none right now)" end
    L[#L + 1] = ""

    local char = LP.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    L[#L + 1] = "My position: " .. (hrp and ser(hrp.Position) or "?")
    save("00_info.txt", L)
end

---------------------------------------------------------------- 01 remotes
do
    local L = { "==== REMOTES / BINDABLES ====", "" }
    local function isComm(d)
        return d:IsA("RemoteEvent") or d:IsA("RemoteFunction") or d:IsA("UnreliableRemoteEvent")
            or d:IsA("BindableEvent") or d:IsA("BindableFunction")
    end
    local n = 0
    for _, root in ipairs({ ReplicatedStorage, ReplicatedFirst, workspace, LP, StarterPlayer }) do
        for i, d in ipairs(root:GetDescendants()) do
            if i % 3000 == 0 then task.wait() end
            if isComm(d) then
                n = n + 1
                L[#L + 1] = string.format("%-22s %s%s", d.ClassName, fullName(d), attrsStr(d))
            end
        end
    end
    if getnilinstances then
        local ok, list = pcall(getnilinstances)
        if ok and list then
            L[#L + 1] = ""
            L[#L + 1] = "-- parented to nil --"
            for _, d in ipairs(list) do
                if typeof(d) == "Instance" and (isComm(d) or d:IsA("ModuleScript")) then
                    n = n + 1
                    L[#L + 1] = string.format("%-22s (nil).%s", d.ClassName, d.Name)
                end
            end
        end
    end
    L[#L + 1] = ""
    L[#L + 1] = "total: " .. n
    save("01_remotes.txt", L)
end

---------------------------------------------------------------- 10-14 trees
dumpRoot("ReplicatedStorage", ReplicatedStorage, "10_ReplicatedStorage.txt")
dumpRoot("ReplicatedFirst", ReplicatedFirst, "11_ReplicatedFirst.txt")
dumpRoot("Workspace", workspace, "12_Workspace.txt")

do
    local L = { "==== LocalPlayer : " .. LP.Name .. " (" .. LP.UserId .. ") ====", "" }
    L[#L + 1] = "attributes:" .. attrsStr(LP)
    L[#L + 1] = ""
    for _, c in ipairs(LP:GetChildren()) do
        if c:IsA("PlayerGui") then
            L[#L + 1] = "PlayerGui [PlayerGui]  (depth " .. CFG.PLAYERGUI_DEPTH .. ")"
            pcall(dumpChildren, c, 0, "", L, { maxDepth = CFG.PLAYERGUI_DEPTH })
        else
            pcall(dumpInst, c, 0, "", L, {})
        end
    end
    L[#L + 1] = ""
    if LP.Character then
        L[#L + 1] = "-- my character --"
        pcall(dumpInst, LP.Character, 0, "", L, {})
    end
    save("13_Player.txt", L)
end

dumpRoot("StarterPlayer", StarterPlayer, "14_StarterPlayer.txt")

---------------------------------------------------------------- 20 modules
local function fnSig(f)
    local ok, nparams, vararg = pcall(debug.info, f, "a")
    if ok and nparams then
        return "(" .. tostring(nparams) .. " args" .. (vararg and ", ..." or "") .. ")"
    end
    return "()"
end

local function countKeys(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function describe(v, depth, indent, L, seen)
    local t = typeof(v)
    if t ~= "table" then
        if t == "function" then
            L[#L + 1] = indent .. "function" .. fnSig(v)
        else
            L[#L + 1] = indent .. ser(v)
        end
        return
    end
    if seen[v] then
        L[#L + 1] = indent .. "<already shown>"
        return
    end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then L[#L + 1] = indent .. "{} (empty)" end
    for i, k in ipairs(keys) do
        if i > CFG.MODULE_MAX_KEYS then
            local rest = {}
            for j = i, #keys do rest[#rest + 1] = tostring(keys[j]) end
            L[#L + 1] = indent .. "... " .. #rest .. " more keys: " .. trunc(table.concat(rest, ", "), 3000)
            break
        end
        local val = rawget(v, k)
        local vt = typeof(val)
        local line = indent .. tostring(k) .. " : "
        if vt == "function" then
            line = line .. "function" .. fnSig(val)
        elseif vt == "table" then
            line = line .. "table[" .. countKeys(val) .. "]"
        else
            line = line .. ser(val)
        end
        L[#L + 1] = line
        if vt == "table" and depth < CFG.MODULE_DEPTH then
            describe(val, depth + 1, indent .. "    ", L, seen)
        end
    end
    local getmt = getrawmetatable or getmetatable
    local okM, mt = pcall(getmt, v)
    if okM and type(mt) == "table" and type(rawget(mt, "__index")) == "table" and rawget(mt, "__index") ~= v and depth < CFG.MODULE_DEPTH then
        L[#L + 1] = indent .. "<metatable.__index>"
        describe(rawget(mt, "__index"), depth + 1, indent .. "    ", L, seen)
    end
end

local function requireTimeout(m, secs)
    local done, ok, res = false, nil, nil
    task.spawn(function()
        ok, res = pcall(require, m)
        done = true
    end)
    local start = os.clock()
    while not done and os.clock() - start < secs do task.wait() end
    if not done then return false, "timeout (module yields)" end
    return ok, res
end

do
    local L = { "==== MODULES ====", "" }
    local loaded = {}
    local hasLoaded = false
    if getloadedmodules then
        local ok, list = pcall(getloadedmodules)
        if ok and list then
            hasLoaded = true
            for _, m in ipairs(list) do loaded[m] = true end
        end
    end
    if not hasLoaded then
        L[#L + 1] = "!! getloadedmodules not available - listing only (set REQUIRE_UNLOADED = true to require everything)"
    end
    local mods, seenMod = {}, {}
    local function add(m)
        if typeof(m) == "Instance" and m:IsA("ModuleScript") and not seenMod[m] then
            seenMod[m] = true
            mods[#mods + 1] = m
        end
    end
    local roots = { ReplicatedStorage, ReplicatedFirst, LP:FindFirstChildOfClass("PlayerScripts"), LP.Character, workspace }
    for _, root in ipairs(roots) do
        if root then
            for i, d in ipairs(root:GetDescendants()) do
                if i % 3000 == 0 then task.wait() end
                add(d)
            end
        end
    end
    for m in pairs(loaded) do add(m) end

    local nLoaded, nDumped = 0, 0
    for _, m in ipairs(mods) do
        local path = fullName(m)
        local isLoaded = loaded[m] == true
        if isLoaded then nLoaded = nLoaded + 1 end
        local skip = string.find(string.lower(path), "playermodule", 1, true) ~= nil
        L[#L + 1] = "== " .. path .. (isLoaded and "  [loaded]" or "  [not loaded]")
        if not skip and (isLoaded or CFG.REQUIRE_UNLOADED) then
            local ok, res = requireTimeout(m, 3)
            if ok then
                nDumped = nDumped + 1
                local okD, err = pcall(describe, res, 0, "    ", L, {})
                if not okD then L[#L + 1] = "    !! describe error: " .. tostring(err) end
            else
                L[#L + 1] = "    !! require failed: " .. trunc(tostring(res), 200)
            end
        end
        L[#L + 1] = ""
        task.wait()
    end
    table.insert(L, 2, string.format("modules: %d   loaded: %d   dumped: %d", #mods, nLoaded, nDumped))
    save("20_modules.txt", L)
end

---------------------------------------------------------------- src (decompile)
local decompiled = 0
if CFG.DECOMPILE ~= "off" and decompile then
    local targets, seenS = {}, {}
    local function matches(path)
        local p = string.lower(path)
        for _, s in ipairs(CFG.DECOMPILE_SKIP) do
            if string.find(p, s, 1, true) then return false end
        end
        if CFG.DECOMPILE == "all" then return true end
        for _, k in ipairs(CFG.KEYWORDS) do
            if string.find(p, k, 1, true) then return true end
        end
        return false
    end
    local function consider(d)
        if seenS[d] then return end
        if d:IsA("ModuleScript") or (d:IsA("LocalScript")) or (d:IsA("Script") and d.RunContext == Enum.RunContext.Client) then
            if matches(fullName(d)) then
                seenS[d] = true
                targets[#targets + 1] = d
            end
        end
    end
    local roots = { ReplicatedStorage, ReplicatedFirst, LP:FindFirstChildOfClass("PlayerScripts"),
        LP:FindFirstChildOfClass("PlayerGui"), LP:FindFirstChildOfClass("Backpack"), LP.Character, workspace }
    for _, root in ipairs(roots) do
        if root then
            for i, d in ipairs(root:GetDescendants()) do
                if i % 3000 == 0 then task.wait() end
                pcall(consider, d)
            end
        end
    end

    local index = { "==== DECOMPILED (" .. CFG.DECOMPILE .. ") ====", "" }
    for i, s in ipairs(targets) do
        if i > CFG.DECOMPILE_MAX then
            index[#index + 1] = "... stopped at DECOMPILE_MAX (" .. CFG.DECOMPILE_MAX .. "), " .. (#targets - CFG.DECOMPILE_MAX) .. " skipped"
            break
        end
        local path = fullName(s)
        local fname = string.gsub(path, "[^%w%._%-]", "_")
        if #fname > 150 then fname = string.sub(fname, 1, 150) .. "_" .. i end
        local done, ok, src = false, nil, nil
        task.spawn(function()
            ok, src = pcall(decompile, s)
            done = true
        end)
        local start = os.clock()
        while not done and os.clock() - start < CFG.DECOMPILE_TIMEOUT do task.wait() end
        if done and ok and type(src) == "string" and #src > 0 then
            pcall(writefile, DIR .. "/src/" .. fname .. ".lua", "-- " .. path .. " [" .. s.ClassName .. "]\n" .. src)
            decompiled = decompiled + 1
            index[#index + 1] = "OK    " .. path .. "  -> src/" .. fname .. ".lua  (" .. #src .. " chars)"
        else
            index[#index + 1] = "FAIL  " .. path .. "  " .. (done and trunc(tostring(src), 120) or "timeout")
        end
        if i % 10 == 0 then log("decompiled " .. i .. "/" .. math.min(#targets, CFG.DECOMPILE_MAX)) end
    end
    save("21_src_index.txt", index)
elseif CFG.DECOMPILE ~= "off" then
    save("21_src_index.txt", { "executor has no decompile() - skipped" })
end

---------------------------------------------------------------- done
log("DONE -> workspace/" .. DIR .. "  (" .. visited .. " instances, " .. decompiled .. " sources)")
notify("Done: " .. DIR)
if setclipboard then pcall(setclipboard, DIR) end
