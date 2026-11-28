--[[
    ACX Find - targeted follow-up to ACX Dump (Anime Champions X)
    Executor: Volt

    1. Scans the bytecode of every client script for NEEDLES (remote names etc.)
       and decompiles only the scripts that use them (+ the ALWAYS list).
    2. Probes live game state (read-only): my pack, enemy models -> entity -> pack -> server id,
       Packs.activeSummaries(), HostileFocus.resolve(), camp config.

    Output: <Volt workspace>/ACX/dump/<PlaceId>_find_<date>_<time>/
      00_hits.txt   which script references which needle
      probe.txt     live ECS probe
      src/*.lua     decompiled sources
    Run it while standing near enemies (better: right after clicking one so your team is fighting).
]]

local NEEDLES = {
    "EngagePack", "RetreatUnits", "ClaimDrop", "OpenChest", "UseChampionAbility", "ToggleAutoAbilities",
    "SetAutoAttack", "AwardDrops", "AfkIdle", "server_ids", "activeSummaries", "PackAttackOrder",
    "Overworld_Travel", "HubWarp_Request", "ChallengeBoss",
    "PullFromBanner", "OverworldBoss_ChestCooldown", "Raid_VoteCard", "Raid_ReadyNextStage", "MatchResults_SetVote",
    "Entity_TookDamage", "Cutscene", "maxPulls", "PullCount", "pullCount",
}

local ALWAYS = {
    -- every module ACX Auto Farm requires or hooks (re-check these after a game update)
    "Client.services.ClientBannerService",
    "Client.services.ClientLobbyService",
    "Client.services.ClientMatchResultsService",
    "Client.services.ClientHubWarpService",
    "Client.services.ClientOverworldTravelService",
    "Client.services.ClientConfirmationService",
    "Client.services.ClientDataService",
    "Client.services.ClientRosterService",
    "Client.services.ClientDpsMeterService",
    "Client.services.ClientOverworldBossService",
    "Client.services.ClientSettingsService",
    "Client.services.ClientMerchantService",
    "Client.services.ClientRaidRunService",
    "Client.services.ClientRaidSelectService",
    "Client.services.ClientTraitRerollService",
    "Client.HostileFocus",
    "Client.combat.creditedChampion",
    "Client.tags.Chest",
    "Client.tags.OverworldBossRespawn",
    "Client.ui.hud.BossRespawnCountdown",
    "Shared.BannerRules",
    "Shared.ChestClaimants",
    "Shared.ActionDefs",
    "Shared.CharacterDefs",
    "Shared.HubWarp",
    "Shared.combat.FormationProfile",
    "Client.services.ClientUnitOrderService",
    "Client.systems.CharacterTargetingSystem",
    "Client.systems.PackHoverVisuals",
    "Client.systems.FocusCircleSpawner",
    "Client.systems.drops.DropPhysics",
    "Client.systems.drops.DropCleanup",
    "Client.systems.drops.KillXPOrbs",
    "Shared.combat.Packs",
    "Shared.combat.UnitModels",
    "Shared.combat.Encounters",
    "Config.Controls",
}

local DECOMPILE_TIMEOUT = 20
local MAX_DECOMPILE = 150

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ReplicatedFirst   = game:GetService("ReplicatedFirst")
local StarterGui        = game:GetService("StarterGui")
local LP                = Players.LocalPlayer

local function log(s) print("[ACX find] " .. s) end
local function notify(text)
    pcall(function() StarterGui:SetCore("SendNotification", { Title = "ACX Find", Text = text, Duration = 6 }) end)
end

if not (writefile and makefolder) then error("[ACX find] executor has no writefile/makefolder") end
local DIR = "ACX/dump/" .. tostring(game.PlaceId) .. "_find_" .. os.date("%Y%m%d_%H%M%S")
for _, d in ipairs({ "ACX", "ACX/dump", DIR, DIR .. "/src" }) do
    pcall(function() if not (isfolder and isfolder(d)) then makefolder(d) end end)
end
local function save(name, lines)
    local ok, err = pcall(writefile, DIR .. "/" .. name, table.concat(lines, "\n"))
    log((ok and "wrote " or "FAILED ") .. name .. (ok and "" or (": " .. tostring(err))))
end

local function trunc(s, n)
    s = tostring(s)
    if #s > n then return string.sub(s, 1, n) .. "..." end
    return s
end
local function fullName(inst)
    local ok, n = pcall(function() return inst:GetFullName() end)
    return ok and n or tostring(inst)
end
local function ser(v)
    local t = typeof(v)
    if v == nil then return "nil" end
    if t == "string" then return string.format("%q", trunc(v, 100)) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "Vector3" then return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) end
    if t == "CFrame" then
        local p = v.Position
        return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
    end
    if t == "Instance" then return "<" .. v.ClassName .. ">" .. fullName(v) end
    if t == "EnumItem" then return tostring(v) end
    if t == "function" then return "function" end
    if t == "table" then return "table" end
    return t .. "(" .. trunc(tostring(v), 60) .. ")"
end

local function describe(v, depth, maxDepth, indent, L, seen)
    if type(v) ~= "table" then
        L[#L + 1] = indent .. ser(v)
        return
    end
    if seen[v] then L[#L + 1] = indent .. "<seen>"; return end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then L[#L + 1] = indent .. "{}" end
    for i, k in ipairs(keys) do
        if i > 60 then L[#L + 1] = indent .. "... " .. (#keys - 60) .. " more"; break end
        local val = rawget(v, k)
        if type(val) == "table" and depth < maxDepth then
            L[#L + 1] = indent .. tostring(k) .. " :"
            describe(val, depth + 1, maxDepth, indent .. "    ", L, seen)
        else
            L[#L + 1] = indent .. tostring(k) .. " : " .. ser(val)
        end
    end
end

local function resolveRS(dotted)
    local cur = ReplicatedStorage
    for part in string.gmatch(dotted, "[^%.]+") do
        cur = cur and cur:FindFirstChild(part)
    end
    return cur
end

notify("Scanning scripts...")
log("Output: workspace/" .. DIR)

---------------------------------------------------------------- 1. bytecode search
local hitsL = { "==== NEEDLE HITS (bytecode constant search) ====", "" }
local toDecompile, queued = {}, {}
local function queue(s, why)
    if s and not queued[s] then
        queued[s] = why
        toDecompile[#toDecompile + 1] = s
    end
end

for _, p in ipairs(ALWAYS) do
    local s = resolveRS(p)
    if s then queue(s, "always") else hitsL[#hitsL + 1] = "(missing ALWAYS) " .. p end
end

if getscriptbytecode then
    local roots = { ReplicatedStorage, ReplicatedFirst, LP:FindFirstChildOfClass("PlayerScripts"),
        LP:FindFirstChildOfClass("PlayerGui"), LP.Character }
    local scanned = 0
    for _, root in ipairs(roots) do
        if root then
            for _, d in ipairs(root:GetDescendants()) do
                if d:IsA("ModuleScript") or d:IsA("LocalScript") then
                    scanned = scanned + 1
                    local ok, bc = pcall(getscriptbytecode, d)
                    if ok and type(bc) == "string" and #bc > 0 then
                        local found = {}
                        for _, n in ipairs(NEEDLES) do
                            if string.find(bc, n, 1, true) then found[#found + 1] = n end
                        end
                        if #found > 0 then
                            local path = fullName(d)
                            hitsL[#hitsL + 1] = string.format("%-70s %s", path, table.concat(found, ", "))
                            if not string.find(string.lower(path), "cmdr", 1, true) then
                                queue(d, table.concat(found, ","))
                            end
                        end
                    end
                    if scanned % 60 == 0 then task.wait() end
                end
            end
        end
    end
    hitsL[#hitsL + 1] = ""
    hitsL[#hitsL + 1] = "scanned " .. scanned .. " scripts"
else
    hitsL[#hitsL + 1] = "!! getscriptbytecode not available - only ALWAYS list decompiled"
end
save("00_hits.txt", hitsL)

---------------------------------------------------------------- 2. live probe (read-only)
do
    local P = { "==== LIVE PROBE ====", "time " .. os.date("%H:%M:%S"), "" }
    local function req(path)
        local m = resolveRS(path)
        if not m then P[#P + 1] = "!! missing module " .. path; return nil end
        local ok, res = pcall(require, m)
        if not ok then P[#P + 1] = "!! require failed " .. path .. ": " .. tostring(res); return nil end
        return res
    end
    local Packs       = req("Shared.combat.Packs")
    local UnitModels  = req("Shared.combat.UnitModels")
    local world       = req("Shared.ecs.world")
    local Components  = req("Shared.Components")
    local replicator  = req("Client.replicator")
    local HostileFocus= req("Client.HostileFocus")
    local OverworldMode = req("Config.OverworldMode")

    local function sid(e)
        if not (replicator and e) then return "?" end
        local ok, v = pcall(function() return replicator.server_ids[e] end)
        return ok and tostring(v) or "err"
    end
    local function call(f, ...)
        if type(f) ~= "function" then return "nofunc" end
        local ok, a, b = pcall(f, ...)
        if not ok then return "ERR(" .. trunc(tostring(a), 80) .. ")" end
        if b ~= nil then return ser(a) .. ", " .. ser(b) end
        return ser(a)
    end

    -- my player entity + pack
    local myEntity, myPack
    if world and Components and Packs then
        pcall(function()
            for e, plr in world:query(Components.Player) do
                if plr == LP then
                    myEntity = e
                    myPack = Packs.ownedPack(e)
                end
            end
        end)
    end
    P[#P + 1] = "my player entity : " .. tostring(myEntity) .. "  server=" .. sid(myEntity)
    P[#P + 1] = "my pack          : " .. tostring(myPack) .. "  server=" .. sid(myPack)
    if Packs and myPack then
        P[#P + 1] = "  isPlayerSide=" .. call(Packs.isPlayerSide, myPack) .. " team=" .. call(Packs.team, myPack)
            .. " members=" .. call(function(p) return #Packs.members(p) end, myPack)
    end
    P[#P + 1] = ""

    -- HostileFocus
    if HostileFocus then
        P[#P + 1] = "-- HostileFocus.resolve() --"
        local ok, f = pcall(HostileFocus.resolve)
        if ok then describe(f, 0, 2, "  ", P, {}) else P[#P + 1] = "  ERR " .. tostring(f) end
        P[#P + 1] = ""
    end

    -- models in workspace -> entity -> pack
    P[#P + 1] = "-- workspace unit models --"
    local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
    local rows = 0
    for _, m in ipairs(workspace:GetChildren()) do
        if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") and not Players:GetPlayerFromCharacter(m) then
            rows = rows + 1
            if rows <= 60 then
                local e, pack
                if UnitModels then
                    local ok, r = pcall(UnitModels.entityOf, m)
                    if ok then e = r end
                end
                if e and Packs then
                    local ok, r = pcall(Packs.packOf, e)
                    if ok then pack = r end
                end
                local dist = (hrp and m.PrimaryPart) and string.format("%.0f", (m.PrimaryPart.Position - hrp.Position).Magnitude) or "?"
                local line = string.format("%-22s dist=%-5s ent=%s(s%s) pack=%s(s%s)", m.Name, dist, tostring(e), sid(e), tostring(pack), sid(pack))
                if pack and Packs then
                    line = line .. " playerSide=" .. call(Packs.isPlayerSide, pack) .. " live=" .. call(Packs.isLivePack, pack)
                        .. " active=" .. call(Packs.hasActiveMember, pack) .. " team=" .. call(Packs.team, pack)
                        .. " owner=" .. call(Packs.packOwner, pack) .. " centroid=" .. call(Packs.activeCentroid, pack)
                end
                P[#P + 1] = line
            end
        end
    end
    P[#P + 1] = "total unit models: " .. rows
    P[#P + 1] = ""

    -- one enemy entity: all its components (names) to learn health / camp fields
    if world and Components and UnitModels and Packs then
        local compNames = {}
        for k, v in pairs(Components) do
            if type(v) == "number" then compNames[v] = k end
        end
        local sample
        for _, m in ipairs(workspace:GetChildren()) do
            if not sample and m:IsA("Model") and m:FindFirstChildOfClass("Humanoid") then
                local ok, e = pcall(UnitModels.entityOf, m)
                if ok and e then
                    local okp, pack = pcall(Packs.packOf, e)
                    local okS, side = pcall(Packs.isPlayerSide, okp and pack or nil)
                    if okp and pack and okS and side == false then sample = { m = m, e = e, pack = pack } end
                end
            end
        end
        if sample then
            P[#P + 1] = "-- sample enemy " .. sample.m.Name .. " entity " .. tostring(sample.e) .. " components --"
            for id, name in pairs(compNames) do
                local okH, has = pcall(world.has, world, sample.e, id)
                if okH and has then
                    local okG, val = pcall(world.get, world, sample.e, id)
                    if okG and type(val) == "table" then
                        P[#P + 1] = "  " .. name .. " :"
                        describe(val, 0, 1, "      ", P, {})
                    else
                        P[#P + 1] = "  " .. name .. " = " .. ser(okG and val or nil)
                    end
                end
            end
            P[#P + 1] = "-- its pack " .. tostring(sample.pack) .. " components --"
            for id, name in pairs(compNames) do
                local okH, has = pcall(world.has, world, sample.pack, id)
                if okH and has then
                    local okG, val = pcall(world.get, world, sample.pack, id)
                    if okG and type(val) == "table" then
                        P[#P + 1] = "  " .. name .. " :"
                        describe(val, 0, 1, "      ", P, {})
                    else
                        P[#P + 1] = "  " .. name .. " = " .. ser(okG and val or nil)
                    end
                end
            end
        else
            P[#P + 1] = "(no enemy entity found for component sample)"
        end
        P[#P + 1] = ""
    end

    -- active pack summaries
    if Packs then
        P[#P + 1] = "-- Packs.activeSummaries() --"
        local ok, s = pcall(Packs.activeSummaries)
        if ok then describe(s, 0, 3, "  ", P, {}) else P[#P + 1] = "  ERR " .. tostring(s) end
        P[#P + 1] = ""
    end

    -- camps of current world
    if OverworldMode then
        local worldId = LP:GetAttribute(OverworldMode.CurrentWorldAttribute or "OverworldWorldId")
        P[#P + 1] = "-- OverworldMode.getCamps(" .. tostring(worldId) .. ") --"
        if worldId then
            local ok, c = pcall(OverworldMode.getCamps, worldId)
            if ok then describe(c, 0, 4, "  ", P, {}) else P[#P + 1] = "  ERR " .. tostring(c) end
        end
        P[#P + 1] = ""
    end

    -- player attributes
    local attrs = {}
    for k, v in pairs(LP:GetAttributes()) do attrs[#attrs + 1] = k .. "=" .. ser(v) end
    table.sort(attrs)
    P[#P + 1] = "-- player attributes --"
    for _, a in ipairs(attrs) do P[#P + 1] = "  " .. a end
    save("probe.txt", P)
end

---------------------------------------------------------------- 3. decompile
local idx = { "==== DECOMPILED ====", "" }
if decompile then
    notify("Decompiling " .. math.min(#toDecompile, MAX_DECOMPILE) .. " scripts...")
    for i, s in ipairs(toDecompile) do
        if i > MAX_DECOMPILE then
            idx[#idx + 1] = "... stopped at MAX_DECOMPILE, " .. (#toDecompile - MAX_DECOMPILE) .. " skipped"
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
        local t0 = os.clock()
        while not done and os.clock() - t0 < DECOMPILE_TIMEOUT do task.wait() end
        if done and ok and type(src) == "string" and #src > 0 then
            pcall(writefile, DIR .. "/src/" .. fname .. ".lua", "-- " .. path .. " [" .. s.ClassName .. "] (" .. queued[s] .. ")\n" .. src)
            idx[#idx + 1] = "OK    " .. path .. "  (" .. queued[s] .. ")"
        else
            idx[#idx + 1] = "FAIL  " .. path .. "  " .. (done and trunc(tostring(src), 120) or "timeout")
        end
    end
else
    idx[#idx + 1] = "executor has no decompile()"
end
save("01_src_index.txt", idx)

log("DONE -> workspace/" .. DIR)
notify("Done: " .. DIR)
