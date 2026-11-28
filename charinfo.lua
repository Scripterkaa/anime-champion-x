-- ACX Char Info: read-only probe of one enemy / boss definition + live entity.
-- Target id: getgenv().ACX_CHAR (default "spirit_user").
-- Output: workspace/ACX/dump/char_<id>_<time>.txt

local genv = (getgenv and getgenv()) or _G
local TARGET = tostring(genv.ACX_CHAR or "spirit_user")

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui        = game:GetService("StarterGui")
local LP                = Players.LocalPlayer

local function log(s) print("[ACX char] " .. s) end
local function notify(text)
    pcall(function() StarterGui:SetCore("SendNotification", { Title = "ACX Char Info", Text = text, Duration = 6 }) end)
end
if not (writefile and makefolder) then error("[ACX char] executor has no writefile/makefolder") end
for _, d in ipairs({ "ACX", "ACX/dump" }) do
    pcall(function() if not (isfolder and isfolder(d)) then makefolder(d) end end)
end
local FILE = "ACX/dump/char_" .. TARGET .. "_" .. os.date("%Y%m%d_%H%M%S") .. ".txt"

local function trunc(s, n)
    s = tostring(s)
    if #s > n then return string.sub(s, 1, n) .. "..." end
    return s
end
local function ser(v)
    local t = typeof(v)
    if v == nil then return "nil" end
    if t == "string" then return string.format("%q", trunc(v, 200)) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "Vector3" then return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) end
    if t == "CFrame" then local p = v.Position; return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z) end
    if t == "Instance" then
        local ok, n = pcall(function() return v:GetFullName() end)
        return "<" .. v.ClassName .. ">" .. (ok and n or "?")
    end
    if t == "function" then return "function" end
    if t == "table" then return "table" end
    return t .. "(" .. trunc(tostring(v), 80) .. ")"
end
local function describe(v, depth, maxDepth, indent, L, seen)
    if type(v) ~= "table" then L[#L + 1] = indent .. ser(v); return end
    if seen[v] then L[#L + 1] = indent .. "<seen>"; return end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then L[#L + 1] = indent .. "{}" end
    for i, k in ipairs(keys) do
        if i > 120 then L[#L + 1] = indent .. "... " .. (#keys - 120) .. " more"; break end
        local val = rawget(v, k)
        if type(val) == "table" and depth < maxDepth then
            L[#L + 1] = indent .. tostring(k) .. " :"
            describe(val, depth + 1, maxDepth, indent .. "    ", L, seen)
        else
            L[#L + 1] = indent .. tostring(k) .. " : " .. ser(val)
        end
    end
end

local L = { "==== ACX CHAR INFO: " .. TARGET .. " ====", "time " .. os.date("%Y-%m-%d %H:%M:%S") .. "  place " .. tostring(game.PlaceId), "" }
local function req(path)
    local cur = ReplicatedStorage
    for part in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(part) end
    if not cur then L[#L + 1] = "!! missing module " .. path; return nil end
    local ok, res = pcall(require, cur)
    if not ok then L[#L + 1] = "!! require failed " .. path .. ": " .. tostring(res); return nil end
    return res
end
local function call(f, ...)
    if type(f) ~= "function" then return false, "nofunc" end
    return pcall(f, ...)
end

local CharacterDefs = req("Shared.CharacterDefs")
local ActionDefs    = req("Shared.ActionDefs")
local OverworldMode = req("Config.OverworldMode")
local Bosses        = req("Config.Bosses")
local EnemyScaling  = req("Config.EnemyScaling")
local world         = req("Shared.ecs.world")
local Components    = req("Shared.Components")
local Packs         = req("Shared.combat.Packs")
local Fusion        = req("Packages.Fusion")
local UIGlobals     = req("Client.services.ClientUIService.UIGlobals")

---------------------------------------------------------------- 1. character definition
L[#L + 1] = "-- CharacterDefs.get(" .. TARGET .. ") --"
local def
if CharacterDefs then
    local ok, d = call(CharacterDefs.get, TARGET)
    if ok and type(d) == "table" then def = d; describe(d, 0, 6, "  ", L, {})
    else L[#L + 1] = "  (not found: " .. tostring(d) .. ")" end
    for _, fn in ipairs({ "isBoss", "isEnemy", "isChampion", "baseEnemyId", "isReleased" }) do
        local okF, r = call(CharacterDefs[fn], TARGET)
        L[#L + 1] = "  " .. fn .. "() = " .. (okF and ser(r) or ("ERR " .. tostring(r)))
    end
    L[#L + 1] = "  ENEMY_RANK_LADDER / ENEMY_SCALE_MULTIPLIER:"
    describe(CharacterDefs.ENEMY_RANK_LADDER, 0, 2, "      ", L, {})
    L[#L + 1] = "      ENEMY_SCALE_MULTIPLIER = " .. ser(CharacterDefs.ENEMY_SCALE_MULTIPLIER)
end
L[#L + 1] = ""

---------------------------------------------------------------- 2. its actions (every string in the def that ActionDefs knows)
L[#L + 1] = "-- actions --"
if ActionDefs and def then
    local done = {}
    local function scan(v, depth, seen)
        if depth > 6 then return end
        if type(v) == "string" then
            if not done[v] then
                done[v] = true
                local ok, a = call(ActionDefs.get, v)
                if ok and type(a) == "table" then
                    local okO, off = call(ActionDefs.isOffensive, v)
                    L[#L + 1] = "  ACTION " .. v .. "  offensive=" .. (okO and ser(off) or "?")
                    describe(a, 0, 6, "      ", L, {})
                    L[#L + 1] = ""
                end
            end
        elseif type(v) == "table" and not seen[v] then
            seen[v] = true
            for k, x in pairs(v) do scan(k, depth + 1, seen); scan(x, depth + 1, seen) end
        end
    end
    scan(def, 0, {})
end
L[#L + 1] = ""

---------------------------------------------------------------- 3. where it spawns (overworld camps) + boss arenas
L[#L + 1] = "-- overworld camps containing " .. TARGET .. " --"
if OverworldMode then
    local worlds = {}
    local wf = ReplicatedStorage:FindFirstChild("Config") and ReplicatedStorage.Config:FindFirstChild("OverworldMode")
    wf = wf and wf:FindFirstChild("Worlds")
    if wf then for _, m in ipairs(wf:GetChildren()) do worlds[#worlds + 1] = m.Name end end
    for _, w in ipairs(worlds) do
        local ok, camps = call(OverworldMode.getCamps, w)
        if ok and type(camps) == "table" then
            for campId, camp in pairs(camps) do
                local hit = (camp.bossCharacterId == TARGET) or campId == TARGET
                if not hit and type(camp.pack) == "table" and type(camp.pack.characterIds) == "table" then
                    for _, cid in pairs(camp.pack.characterIds) do if cid == TARGET then hit = true end end
                end
                if hit then
                    L[#L + 1] = "  world " .. w .. "  camp " .. tostring(campId)
                    describe(camp, 0, 5, "      ", L, {})
                end
            end
        end
        local okM, mult = call(EnemyScaling and EnemyScaling.getWorldStatMultiplier, w)
        if okM then L[#L + 1] = "  world " .. w .. " stat multiplier = " .. ser(mult) end
    end
end
if Bosses then
    local ok, all = call(Bosses.getAll)
    if ok and type(all) == "table" then
        for k, b in pairs(all) do
            if type(b) == "table" and b.featuredEnemyId == TARGET then
                L[#L + 1] = "  boss arena " .. tostring(k)
                describe(b, 0, 5, "      ", L, {})
            end
        end
    end
end
L[#L + 1] = ""

---------------------------------------------------------------- 4. live entities with this character
L[#L + 1] = "-- live entities --"
if world and Components and Components.Character then
    local compNames = {}
    for k, v in pairs(Components) do if type(v) == "number" then compNames[v] = k end end
    local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
    local found = 0
    pcall(function()
        for e, cid in world:query(Components.Character) do
            if cid == TARGET and found < 3 then
                found = found + 1
                local pos
                if Components.Position then local okP, p = pcall(world.get, world, e, Components.Position); if okP then pos = p end end
                local dist = (hrp and typeof(pos) == "Vector3") and string.format("%.0f", (pos - hrp.Position).Magnitude) or "?"
                L[#L + 1] = "  entity " .. tostring(e) .. "  dist=" .. dist
                local names = {}
                for id, name in pairs(compNames) do
                    local okH, has = pcall(world.has, world, e, id)
                    if okH and has then names[#names + 1] = { id = id, name = name } end
                end
                table.sort(names, function(a, b) return a.name < b.name end)
                for _, n in ipairs(names) do
                    local okG, val = pcall(world.get, world, e, n.id)
                    if okG and type(val) == "table" then
                        L[#L + 1] = "      " .. n.name .. " :"
                        describe(val, 0, 2, "          ", L, {})
                    else
                        L[#L + 1] = "      " .. n.name .. " = " .. ser(okG and val or nil)
                    end
                end
                if Packs then
                    local okp, pack = pcall(Packs.packOf, e)
                    if okp and pack then
                        local okM, mem = pcall(Packs.members, pack)
                        if okM and type(mem) == "table" then
                            L[#L + 1] = "      pack " .. tostring(pack) .. " members:"
                            for _, m in ipairs(mem) do
                                local okC, c = pcall(world.get, world, m, Components.Character)
                                local okH, hp = pcall(world.get, world, m, Components.CurrentHealth)
                                local okX, mx = pcall(world.get, world, m, Components.MaxHealth)
                                L[#L + 1] = "          " .. tostring(m) .. " " .. ser(okC and c) .. " hp " .. ser(okH and hp) .. "/" .. ser(okX and mx)
                            end
                        end
                    end
                end
                L[#L + 1] = ""
            end
        end
    end)
    if found == 0 then L[#L + 1] = "  (none streamed in - stand closer to its camp and run again)" end
end
if Fusion and UIGlobals and UIGlobals.Bosses then
    local ok, b = pcall(Fusion.peek, UIGlobals.Bosses)
    L[#L + 1] = "  UIGlobals.Bosses:"
    if ok then describe(b, 0, 3, "      ", L, {}) end
end
L[#L + 1] = ""

---------------------------------------------------------------- 5. camp markers in workspace
L[#L + 1] = "-- workspace parts with CampId / BossCampId = " .. TARGET .. " --"
for _, d in ipairs(workspace:GetDescendants()) do
    if d:IsA("BasePart") and (d:GetAttribute("CampId") == TARGET or d:GetAttribute("BossCampId") == TARGET) then
        local attrs = {}
        for k, v in pairs(d:GetAttributes()) do attrs[#attrs + 1] = k .. "=" .. ser(v) end
        table.sort(attrs)
        L[#L + 1] = "  " .. ser(d) .. " at " .. ser(d.Position) .. "  {" .. table.concat(attrs, ", ") .. "}"
    end
end

L[#L + 1] = ""

---------------------------------------------------------------- 6. boss respawn timers (tags + attributes) and clocks
local CS = game:GetService("CollectionService")
L[#L + 1] = "-- clocks --"
L[#L + 1] = "  os.time()                 = " .. tostring(os.time())
L[#L + 1] = "  workspace:GetServerTimeNow= " .. tostring(workspace:GetServerTimeNow())
pcall(function() L[#L + 1] = "  DateTime.now unix         = " .. tostring(DateTime.now().UnixTimestamp) end)
L[#L + 1] = "  os.clock()                = " .. tostring(os.clock())
for _, tag in ipairs({ "OverworldBossRespawn", "OverworldCampMarker" }) do
    L[#L + 1] = "-- tagged " .. tag .. " --"
    local okT, list = pcall(CS.GetTagged, CS, tag)
    for _, inst in ipairs(okT and list or {}) do
        local attrs = {}
        for k, v in pairs(inst:GetAttributes()) do attrs[#attrs + 1] = k .. "=" .. ser(v) end
        table.sort(attrs)
        local pos = inst:IsA("BasePart") and (" at " .. ser(inst.Position)) or ""
        L[#L + 1] = "  " .. ser(inst) .. pos .. "  {" .. table.concat(attrs, ", ") .. "}"
    end
end
if OverworldMode then
    local okR, r = call(OverworldMode.getCampRespawnSeconds, TARGET)
    L[#L + 1] = "  getCampRespawnSeconds(" .. TARGET .. ") = " .. (okR and ser(r) or ("ERR " .. tostring(r)))
end
L[#L + 1] = ""

---------------------------------------------------------------- 7. player data fields about bosses / chests / cooldowns
L[#L + 1] = "-- player data matching boss|chest|cool --"
local DataService = req("Client.services.ClientDataService")
if DataService and type(DataService.Fusion) == "table" and Fusion then
    local hits = 0
    local function walk(v, path, depth, seen)
        if hits > 200 or depth > 4 or type(v) ~= "table" or seen[v] then return end
        seen[v] = true
        for k, x in pairs(v) do
            local p = path .. "." .. tostring(k)
            local kl = string.lower(tostring(k))
            if string.find(kl, "boss") or string.find(kl, "chest") or string.find(kl, "cool") or string.find(kl, "respawn") then
                hits = hits + 1
                if type(x) == "table" then
                    L[#L + 1] = "  " .. p .. " :"
                    describe(x, 0, 3, "      ", L, {})
                else
                    L[#L + 1] = "  " .. p .. " = " .. ser(x)
                end
            elseif type(x) == "table" then
                walk(x, p, depth + 1, seen)
            end
        end
    end
    for key, state in pairs(DataService.Fusion) do
        local okP, val = pcall(Fusion.peek, state)
        if okP then
            local kl = string.lower(tostring(key))
            if string.find(kl, "boss") or string.find(kl, "chest") or string.find(kl, "cool") then
                L[#L + 1] = "  data." .. tostring(key) .. " :"
                describe(val, 0, 3, "      ", L, {})
            else
                walk(val, "data." .. tostring(key), 0, {})
            end
        end
    end
else
    L[#L + 1] = "  (ClientDataService.Fusion not available)"
end
L[#L + 1] = ""

---------------------------------------------------------------- 8. decompile the respawn countdown modules
L[#L + 1] = "-- decompiled sources --"
for _, path in ipairs({ "Client.tags.OverworldBossRespawn", "Client.ui.hud.BossRespawnCountdown", "Client.ui.hud.OverworldBossHUD" }) do
    local cur = ReplicatedStorage
    for part in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(part) end
    if not cur then
        L[#L + 1] = "!! missing " .. path
    elseif not decompile then
        L[#L + 1] = "!! no decompile() in this executor (" .. path .. ")"
    else
        local okD, src = pcall(decompile, cur)
        L[#L + 1] = "======== " .. path .. " ========"
        L[#L + 1] = okD and tostring(src) or ("!! decompile failed: " .. tostring(src))
        L[#L + 1] = ""
    end
end

local ok, err = pcall(writefile, FILE, table.concat(L, "\n"))
log((ok and "wrote " or "FAILED ") .. FILE .. (ok and "" or (": " .. tostring(err))))
notify(ok and ("Saved " .. FILE) or "Write failed")
