--[[
    Anime Champions X - ACX Auto Farm v3
    Executor: Volt            Hide / show: RightShift

    Farm  : engage enemy packs (Packs.activeSummaries + EngagePack), auto abilities, walk to drops
    Raid  : hub -> HubWarp "Raids" -> SetChosenChallenge -> ToggleReady -> (raid server) fight,
            vote boon card + ReadyNextStage at intermissions -> MatchResults.SetVote retry/next/lobby
            The raid runs on another server, so the script must also be in Volt autoexec
            (install_autoexec.bat installs Volt\autoexec\ACX_AutoFarm.luau).
    Load  : loadstring(game:HttpGet("https://raw.githubusercontent.com/Scripterkaa/anime-champion-x/main/autofarm.lua"))()
    Built from the game's own client code (dump 2026-11-28, build v1.0.3).
]]

local GAME_ID = 10778033190
local CFG = {
    StandOffset      = 12,
    EngageRange      = 105,   -- game limit 120 (flat)
    EngageRetry      = 3,
    EngageTimeout    = 25,
    StuckTimeout     = 30,
    BlacklistSeconds = 90,
    MaxDistance      = 3000,
    CollectRadius    = 70,
    CollectMaxTime   = 6,
    AntiAfkEvery     = 60,
    ChestRadius      = 150,   -- walk to chests within this distance (not while fighting)
    ChestReach       = 9,     -- game prompt reach is 15
    ChestRetry       = 4,
    ChestMaxTries    = 4,
    BoostMinDist     = 30,    -- flight boost: only when the team is this far from the pack
    BoostTrigger     = 100,   -- hop so the team is this far behind us (game flies past 80)
    BoostWait        = 1.5,   -- max hover time waiting for take-off
    BoostArrive      = 4,     -- max wait for the team to reach the pack
    SaveFile         = "ACX/farm_settings.json",
    RaidLog          = "ACX/raid_log.txt",
    SummonLog        = "ACX/summon_log.txt",
}

---------------------------------------------------------------- services
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")
local TweenService      = game:GetService("TweenService")
local UserInputService  = game:GetService("UserInputService")
local HttpService       = game:GetService("HttpService")
local CollectionService = game:GetService("CollectionService")
local StarterGui        = game:GetService("StarterGui")
local VirtualUser       = game:GetService("VirtualUser")
local LP                = Players.LocalPlayer
local okVIM, VIM = pcall(function() return game:GetService("VirtualInputManager") end)
if not okVIM then VIM = nil end

if game.GameId ~= GAME_ID then
    warn("[ACX] not Anime Champions X (GameId " .. tostring(game.GameId) .. ") - stopped")
    return
end

local genv = (getgenv and getgenv()) or _G
if genv.ACX_FARM and genv.ACX_FARM.Destroy then pcall(genv.ACX_FARM.Destroy) end

local function log(s) print("[ACX] " .. s) end
local function notify(text)
    pcall(function() StarterGui:SetCore("SendNotification", { Title = "ACX", Text = text, Duration = 5 }) end)
end

---------------------------------------------------------------- wait for the game client
do
    if not game:IsLoaded() then game.Loaded:Wait() end
    local client = ReplicatedStorage:WaitForChild("Client", 60)
    local target = client and client:FindFirstChild("services") and client.services:FindFirstChild("ClientUnitOrderService")
    local t0 = os.clock()
    while os.clock() - t0 < 60 do
        local ready = LP.Character ~= nil
        if ready and getloadedmodules and target then
            ready = false
            local ok, list = pcall(getloadedmodules)
            if ok and type(list) == "table" then
                for _, m in ipairs(list) do
                    if m == target then ready = true; break end
                end
            end
        end
        if ready then break end
        task.wait(1)
    end
end

---------------------------------------------------------------- game modules
local missing = {}
local function need(path, optional)
    local cur = ReplicatedStorage
    for part in string.gmatch(path, "[^%.]+") do
        cur = cur and cur:FindFirstChild(part)
    end
    if cur then
        local ok, res = pcall(require, cur)
        if ok then return res end
        if not optional then missing[#missing + 1] = path .. " (" .. tostring(res) .. ")" end
        return nil
    end
    if not optional then missing[#missing + 1] = path end
    return nil
end

local Net            = ReplicatedStorage:FindFirstChild("Network")
local Fusion         = need("Packages.Fusion")
local Packs          = need("Shared.combat.Packs")
local world          = need("Shared.ecs.world")
local C              = need("Shared.Components")
local replicator     = need("Client.replicator")
local HostileFocus   = need("Client.HostileFocus")
local UIGlobals      = need("Client.services.ClientUIService.UIGlobals")
local Encounters     = need("Shared.combat.Encounters", true)
local OverworldMode  = need("Config.OverworldMode", true)
local UnitOrder      = need("Client.services.ClientUnitOrderService", true)
local LobbyService   = need("Client.services.ClientLobbyService", true)
local MatchResults   = need("Client.services.ClientMatchResultsService", true)
local HubWarp        = need("Client.services.ClientHubWarpService", true)
local OverworldTravel= need("Client.services.ClientOverworldTravelService", true)
local ConfirmService = need("Client.services.ClientConfirmationService", true)
local Transition     = need("Client.services.ClientTeleportTransitionService", true)
local DataService    = need("Client.services.ClientDataService", true)
local RaidRun        = need("Config.RaidRun", true)
local RaidMode       = need("Config.RaidMode", true)
local ChestClaimants = need("Shared.ChestClaimants", true)
local ActionDefs     = need("Shared.ActionDefs", true)
local CharacterDefs  = need("Shared.CharacterDefs", true)
local RosterService  = need("Client.services.ClientRosterService", true)
local DpsMeter       = need("Client.services.ClientDpsMeterService", true)
local FormationProf  = need("Shared.combat.FormationProfile", true)
local creditedChamp  = need("Client.combat.creditedChampion", true)
local BannerConfig   = need("Config.BannerConfig", true)
local BannerRules    = need("Shared.BannerRules", true)
local RarityConfig   = need("Config.RarityConfig", true)
local StorageCfg     = need("Config.ChampionStorageConfig", true)
local SeasonPassCfg  = need("Config.SeasonPass", true)
local BannerSvc      = need("Client.services.ClientBannerService", true)
local PurchaseSvc    = need("Client.services.ClientPurchaseService", true)
local VipPass        = need("Shared.VipPass", true)

if not Net then missing[#missing + 1] = "Network" end
if #missing > 0 then
    local msg = "missing game modules: " .. table.concat(missing, ", ")
    notify("Game updated? " .. msg)
    error("[ACX] " .. msg)
end

local peek = Fusion.peek
local function pk(v)
    if v == nil then return nil end
    local ok, r = pcall(peek, v)
    if ok then return r end
    return nil
end
local function remote(name) return Net:FindFirstChild(name) end
local function gamemode() return pk(UIGlobals.GamemodeId) end

---------------------------------------------------------------- state + settings
local S = {
    running = true,
    -- saved settings
    farm = false, autoRaid = false, collect = true, antiafk = true,
    abilityMode = "smart", holdSec = 4, supportHp = 60,
    classModes = { Vanguard = "always", Slayer = "default", Marksman = "default", Mage = "default", Support = "always" },
    purifyAllies = 2, purifyStun = true, reservePurify = true, bossAllIn = true,
    chestNotify = true, bossPick = {},             -- [bossCharId] = true: travel + fight it when its chest is ready
    autoTravel = true, farmWorld = "auto", lastWorld = "",
    autoSummon = false,                              -- never saved: always off after a reload
    summonBanner = "", summonCount = "10", summonKeep = 0, summonStop = "off", summonStopShiny = false, skipCutscene = true,
    summonBooster = "none", summonBoosterOut = "stop",   -- booster item id / "best" / "none"; when out: "stop" / "go"
    learned = {},                  -- [championUid] = { dmg = per-cast burst, n = casts seen, rate = basic dps }
    manualByUs = {},               -- champions we switched to hand-cast (restored when Smart is turned off)
    skipBoss = true, skipTaken = true, autoResume = true, autoChest = true, keyChests = false,
    targetMode = "Nearest", moveMode = "Tween", tweenSpeed = 70, flightBoost = false,
    raidMageFirst = true,           -- raids: with 2+ packs, always go for the pack that has a Mage
    packFirst = false, packFirstSize = 4,   -- farm: attack packs with this many enemies first
    selected = {},                 -- [characterId] = true ; empty = all enemies
    raidBase = "auto", raidTier = "max", raidEnd = "retry", cardPick = "first",
    stats = { packs = 0, enemies = 0, drops = 0, raids = 0, chests = 0 },
    gameVersion = 0,                -- game.PlaceVersion the learned skill numbers belong to
    -- runtime
    target = nil, targetSince = 0, inRangeAt = nil, lastEngage = 0, lastHP = nil, lastProgress = 0,
    tracked = {}, justKilled = false, blacklist = {},
    status = "Idle", targetText = "-", raidStatus = "Off",
    conns = {}, tween = nil, moving = false, autoAtkBefore = nil, lastAutoSet = 0,
    startedAt = os.clock(), sessionKills = 0,
}
local R = {
    lastWarp = 0, lastChoose = 0, chooseTries = 0, lastReady = 0, backoffUntil = 0,
    lastInter = nil, voted = false, votedAt = 0, lastReadySend = 0,
    resultsHandled = false, resultsAt = 0, triedFallback = false, votedEnd = false, votedEndAt = 0,
}

local SAVE_KEYS = { "farm", "autoRaid", "collect", "antiafk", "skipBoss", "skipTaken", "autoResume",
    "autoChest", "keyChests", "flightBoost", "raidMageFirst", "packFirst", "packFirstSize", "abilityMode", "holdSec", "supportHp", "purifyAllies", "purifyStun", "reservePurify", "bossAllIn",
    "chestNotify", "autoTravel", "farmWorld", "lastWorld",
    "summonBanner", "summonCount", "summonKeep", "summonStop", "summonStopShiny", "skipCutscene",
    "summonBooster", "summonBoosterOut", "gameVersion",
    "targetMode", "moveMode", "tweenSpeed", "raidBase", "raidTier", "raidEnd", "cardPick" }

local function saveSettings()
    if not writefile then return end
    local data = { stats = S.stats, selected = {}, learned = S.learned, manualByUs = S.manualByUs, bossPick = {},
        classModes = S.classModes }
    for _, k in ipairs(SAVE_KEYS) do data[k] = S[k] end
    for id in pairs(S.selected) do data.selected[#data.selected + 1] = id end
    for id in pairs(S.bossPick) do data.bossPick[#data.bossPick + 1] = id end
    pcall(function()
        if makefolder and not (isfolder and isfolder("ACX")) then makefolder("ACX") end
        writefile(CFG.SaveFile, HttpService:JSONEncode(data))
    end)
end

local function loadSettings()
    if not (readfile and isfile) then return end
    local ok, d = pcall(function()
        if not isfile(CFG.SaveFile) then return nil end
        return HttpService:JSONDecode(readfile(CFG.SaveFile))
    end)
    if not ok or type(d) ~= "table" then return end
    for _, k in ipairs(SAVE_KEYS) do
        if d[k] ~= nil and type(d[k]) == type(S[k]) then S[k] = d[k] end
    end
    if type(d.selected) == "table" then
        for _, id in ipairs(d.selected) do
            if type(id) == "string" then S.selected[id] = true end
        end
    end
    if type(d.bossPick) == "table" then
        for _, id in ipairs(d.bossPick) do
            if type(id) == "string" then S.bossPick[id] = true end
        end
    end
    if type(d.classModes) == "table" then
        local okModes = { default = true, off = true, smart = true, always = true }
        for cls, m in pairs(d.classModes) do
            if S.classModes[cls] ~= nil and okModes[m] then S.classModes[cls] = m end
        end
    end
    if type(d.stats) == "table" then
        for k, v in pairs(d.stats) do
            if type(v) == "number" and S.stats[k] ~= nil then S.stats[k] = v end
        end
    end
    if type(d.learned) == "table" then
        for uid, L in pairs(d.learned) do
            if type(uid) == "string" and type(L) == "table" then
                S.learned[uid] = { dmg = tonumber(L.dmg), n = tonumber(L.n), rate = tonumber(L.rate), land = tonumber(L.land) }
            end
        end
    end
    if type(d.manualByUs) == "table" then
        for uid, v in pairs(d.manualByUs) do
            if type(uid) == "string" and v == true then S.manualByUs[uid] = true end
        end
    end
    if S.abilityMode ~= "off" and S.abilityMode ~= "smart" and S.abilityMode ~= "always" then S.abilityMode = "smart" end
end
loadSettings()
if not S.autoResume then S.farm = false end
do  -- game update: champion kits may have changed, so learned skill damage / cast times are stale
    local v = tonumber(game.PlaceVersion) or 0
    if v > 0 and S.gameVersion ~= v then
        if S.gameVersion > 0 and next(S.learned) ~= nil then
            S.learned = {}
            log("Game updated (version " .. S.gameVersion .. " -> " .. v .. "): learned skill numbers reset")
        end
        S.gameVersion = v
        saveSettings()
    end
end

---------------------------------------------------------------- config export / import
-- Export: copies  getgenv().config = { ... }  (every setting + picked enemies / bosses).
-- Import: put that line above the loadstring; it is applied over the saved settings at load and saved,
-- so autoexec reloads (raid servers) keep the same setup. Only known keys with the right type are used.
local ConfigIO = { applied = 0 }
do
    local LOADSTRING = 'loadstring(game:HttpGet("https://raw.githubusercontent.com/Scripterkaa/anime-champion-x/main/autofarm.lua"))()'
    local SKIP = { lastWorld = true, gameVersion = true }

    local function idList(set)
        local out = {}
        for id, on in pairs(set) do
            if type(id) == "string" and on then out[#out + 1] = id end
        end
        table.sort(out)
        for i, id in ipairs(out) do out[i] = string.format("%q", id) end
        return "{ " .. table.concat(out, ", ") .. " }"
    end

    function ConfigIO.text(withLoader)
        local L = { "getgenv().config = {" }
        for _, k in ipairs(SAVE_KEYS) do
            local v = S[k]
            if not SKIP[k] and v ~= nil then
                L[#L + 1] = "    " .. k .. " = " .. (type(v) == "string" and string.format("%q", v) or tostring(v)) .. ","
            end
        end
        L[#L + 1] = "    autoSummon = " .. tostring(S.autoSummon == true) .. ",   -- true = start summoning right away"
        L[#L + 1] = "    selected = " .. idList(S.selected) .. ",   -- enemies to farm, empty = all"
        L[#L + 1] = "    bossPick = " .. idList(S.bossPick) .. ",   -- bosses to fight when their chest is ready"
        local cm = {}
        for _, cls in ipairs({ "Vanguard", "Slayer", "Marksman", "Mage", "Support" }) do
            cm[#cm + 1] = cls .. " = " .. string.format("%q", tostring(S.classModes[cls] or "default"))
        end
        L[#L + 1] = "    classModes = { " .. table.concat(cm, ", ") .. " },   -- default / off / smart / always"
        L[#L + 1] = "}"
        if withLoader then L[#L + 1] = LOADSTRING end
        return table.concat(L, "\n")
    end

    -- copies to the clipboard (and always writes workspace/ACX/config_export.lua); true if copied
    function ConfigIO.copy(withLoader)
        local text = ConfigIO.text(withLoader)
        pcall(function()
            if makefolder and not (isfolder and isfolder("ACX")) then makefolder("ACX") end
            writefile("ACX/config_export.lua", text)
        end)
        local clip = setclipboard or toclipboard
        if clip and pcall(clip, text) then return true end
        return false
    end

    function ConfigIO.apply()
        local cfg = genv.ACX_CONFIG
        if type(cfg) ~= "table" then cfg = genv.config end
        if type(cfg) ~= "table" then return 0 end
        local n = 0
        for _, k in ipairs(SAVE_KEYS) do
            local v = cfg[k]
            if v ~= nil and not SKIP[k] then
                local want = type(S[k])
                if want == "string" and type(v) == "number" then v = tostring(v) end
                if want == "number" and type(v) == "string" then v = tonumber(v) end
                if v ~= nil and type(v) == want then S[k] = v; n = n + 1 end
            end
        end
        if type(cfg.autoSummon) == "boolean" then S.autoSummon = cfg.autoSummon; n = n + 1 end
        if type(cfg.classModes) == "table" then
            local okModes = { default = true, off = true, smart = true, always = true }
            for cls, m in pairs(cfg.classModes) do
                if S.classModes[cls] ~= nil and okModes[m] then S.classModes[cls] = m end
            end
            n = n + 1
        end
        for _, key in ipairs({ "selected", "bossPick" }) do
            local v = cfg[key]
            if type(v) == "table" then
                local set = {}
                for a, b in pairs(v) do
                    if type(b) == "string" then set[b] = true
                    elseif type(a) == "string" and b == true then set[a] = true end
                end
                S[key] = set
                n = n + 1
            end
        end
        if S.abilityMode ~= "off" and S.abilityMode ~= "smart" and S.abilityMode ~= "always" then S.abilityMode = "smart" end
        if S.summonCount == "20" then S.summonCount = "max" end
        if S.summonCount ~= "1" and S.summonCount ~= "10" and S.summonCount ~= "max" then S.summonCount = "10" end
        ConfigIO.applied = n
        if n > 0 then
            saveSettings()
            log("Config: applied " .. n .. " settings from getgenv().config")
        end
        return n
    end
end
ConfigIO.apply()

local function rlog(s)
    local line = os.date("%H:%M:%S") .. " [" .. tostring(gamemode()) .. "] " .. s
    print("[ACX raid] " .. s)
    pcall(function()
        if appendfile and isfile and isfile(CFG.RaidLog) then
            appendfile(CFG.RaidLog, line .. "\n")
        else
            local old = (isfile and isfile(CFG.RaidLog) and readfile(CFG.RaidLog)) or ""
            if #old > 200000 then old = string.sub(old, -100000) end
            writefile(CFG.RaidLog, old .. line .. "\n")
        end
    end)
end

local function setStatus(s) S.status = s end
local function setRaid(s) S.raidStatus = s end
local function addConn(c) S.conns[#S.conns + 1] = c; return c end
local function isActive() return S.running and (S.farm or S.autoRaid) end

---------------------------------------------------------------- ECS helpers
local function getHRP()
    local c = LP.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end
local function getHum()
    local c = LP.Character
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function flatDist(a, b)
    local d = a - b
    return Vector3.new(d.X, 0, d.Z).Magnitude
end
local function wget(e, comp)
    local ok, v = pcall(world.get, world, e, comp)
    if ok then return v end
    return nil
end
local function myPack()
    local found
    pcall(function()
        for e, plr in world:query(C.Player) do
            if plr == LP then found = e end
        end
    end)
    if not found then return nil end
    local ok, p = pcall(Packs.ownedPack, found)
    return ok and p or nil
end

---------------------------------------------------------------- boss chest cooldown tracker (per account)
-- The real cooldown is player data BossChestClears, which the server keeps private. We learn it from:
--   a) a boss chest spawning with our UserId as claimant -> chest awarded now, cooldown starts
--   b) Network.OverworldBoss_ChestCooldown(bossId, seconds) -> server: "next chest ready in <seconds>"
-- Times are unix (os.time) so they survive rejoins and server hops. Saved per UserId.
local CT = {
    file = "ACX/chest_cd_" .. tostring(LP.UserId) .. ".json",
    bosses = {},          -- [charId] = { awardAt, readyAt, cd, src }
    catalog = nil,        -- { {id, name, world, level, respawn} }
    bossSet = {},         -- [charId] = true for every world boss
    notified = {},        -- [charId] = readyAt already announced
    seenChest = {},       -- [ChestId] = true
    lastBossFight = 0,    -- os.clock() of the last boss fight we saw
    loadedAt = os.time(),
    started = false,
}

local function ctSave()
    if not writefile then return end
    pcall(function()
        if makefolder and not (isfolder and isfolder("ACX")) then makefolder("ACX") end
        writefile(CT.file, HttpService:JSONEncode({ bosses = CT.bosses }))
    end)
end
do
    local ok, d = pcall(function()
        if not (readfile and isfile and isfile(CT.file)) then return nil end
        return HttpService:JSONDecode(readfile(CT.file))
    end)
    if ok and type(d) == "table" and type(d.bosses) == "table" then
        for id, b in pairs(d.bosses) do
            if type(id) == "string" and type(b) == "table" then
                CT.bosses[id] = { awardAt = tonumber(b.awardAt), readyAt = tonumber(b.readyAt), cd = tonumber(b.cd),
                    src = type(b.src) == "string" and b.src or nil, awardSrc = type(b.awardSrc) == "string" and b.awardSrc or nil }
            end
        end
    end
end

local function bossName(id)
    if CharacterDefs then
        local ok, d = pcall(CharacterDefs.get, id)
        if ok and type(d) == "table" and type(d.displayName) == "string" and d.displayName ~= "" then return d.displayName end
    end
    return (string.gsub(tostring(id), "_", " "))
end

local function bossCatalog()
    if CT.catalog then return CT.catalog end
    local list = {}
    local cfg = ReplicatedStorage:FindFirstChild("Config")
    local wf = cfg and cfg:FindFirstChild("OverworldMode")
    wf = wf and wf:FindFirstChild("Worlds")
    if wf and OverworldMode then
        for _, w in ipairs(wf:GetChildren()) do
            local ok, camps = pcall(OverworldMode.getCamps, w.Name)
            if ok and type(camps) == "table" then
                for campId, camp in pairs(camps) do
                    local id = type(camp) == "table" and camp.boss and camp.bossCharacterId
                    if id and not CT.bossSet[id] then
                        CT.bossSet[id] = true
                        list[#list + 1] = { id = id, name = bossName(id), world = w.Name, level = tonumber(camp.level) or 0, campId = tostring(campId),
                            respawn = type(camp.boss) == "table" and tonumber(camp.boss.respawnSeconds) or nil }
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.name < b.name
    end)
    if #list > 0 then CT.catalog = list end
    return list
end

-- "ready" / "cooldown" (seconds left) / "learning" (awarded, length unknown) / "unknown"
local function chestState(id)
    local b = CT.bosses[id]
    if not b then return "unknown" end
    local now = os.time()
    if b.readyAt then
        if b.readyAt <= now then return "ready", 0 end
        return "cooldown", b.readyAt - now
    end
    if b.awardAt then return "learning", now - b.awardAt end
    return "unknown"
end
-- unknown / learning count as ready: one kill is enough for the server to tell us the real time
local function chestReady(id) return chestState(id) ~= "cooldown" end

local function ctAward(id, how)
    local now = os.time()
    local b = CT.bosses[id] or {}
    -- a re-detected chest after a script reload must not overwrite the real award time
    if how == "chest?" and b.awardAt and now - b.awardAt < 900 then return end
    CT.bosses[id] = b
    b.awardAt, b.src = now, how
    b.awardSrc = (how == "chest?") and "approx" or nil
    b.readyAt = (b.cd and b.cd > 0) and (now + b.cd) or nil
    CT.notified[id] = nil
    log("Boss chest " .. id .. " awarded (" .. how .. ")" .. (b.cd and (", next in " .. b.cd .. "s") or ", cooldown length not learned yet"))
    ctSave()
end

local function ctServer(id, secs)
    secs = tonumber(secs)
    if not (id and secs) then return end
    local now = os.time()
    if secs > 1e12 then secs = secs / 1000 end     -- just in case it is a timestamp, not a duration
    if secs > 1e9 then secs = secs - now end
    if secs < 0 then secs = 0 end
    local b = CT.bosses[id] or {}
    CT.bosses[id] = b
    b.readyAt, b.src = now + math.floor(secs + 0.5), "server"
    if b.awardAt and b.awardSrc ~= "approx" then
        local cd = b.readyAt - b.awardAt
        if cd >= 60 and cd <= 7 * 86400 then b.cd = math.floor(cd / 10 + 0.5) * 10 end
    end
    CT.notified[id] = nil
    log("Server: " .. id .. " chest ready in " .. math.floor(secs) .. "s" .. (b.cd and (" (cooldown " .. b.cd .. "s)") or ""))
    ctSave()
end

-- which boss does a chest at this position belong to?
local function bossNear(pos)
    local best, bestD
    if C.OverworldBoss then                       -- a) boss entity (alive or dying) right next to the chest
        pcall(function()
            for e in world:query(C.OverworldBoss) do
                local p = wget(e, C.Position)
                if typeof(p) == "Vector3" then
                    local d = flatDist(p, pos)
                    local ch = wget(e, C.Character)
                    if ch and d <= 60 and (not bestD or d < bestD) then best, bestD = tostring(ch), d end
                end
            end
        end)
    end
    if best or not OverworldMode then return best end
    -- b) boss camp marker nearby whose boss is down (or we just fought a boss)
    local ok, markers = pcall(CollectionService.GetTagged, CollectionService, OverworldMode.CampMarkerTag or "OverworldCampMarker")
    for _, m in ipairs(ok and markers or {}) do
        local campId = m:GetAttribute(OverworldMode.BossCampAttribute or "BossCampId")
        if campId and m:IsA("BasePart") and flatDist(m.Position, pos) <= 150 then
            local standing = m:GetAttribute(OverworldMode.CampStandingAttribute or "CampStanding")
            if standing ~= true or os.clock() - CT.lastBossFight < 30 then
                local wid = m:GetAttribute(OverworldMode.BossWorldAttribute or "BossWorldId")
                local okC, camps = pcall(OverworldMode.getCamps, wid)
                local camp = okC and type(camps) == "table" and camps[campId] or nil
                return (type(camp) == "table" and camp.bossCharacterId) or tostring(campId)
            end
        end
    end
    return nil
end

local function ctCheckChest(inst)
    if not (inst and inst.Parent) then return end
    local id = inst:GetAttribute("ChestId")
    if id == nil or CT.seenChest[id] then return end
    local part = inst:IsA("BasePart") and inst
        or (inst:IsA("Model") and (inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true))) or nil
    if not part then return end
    CT.seenChest[id] = true
    if ChestClaimants then
        local ok, may = pcall(ChestClaimants.mayClaim, inst:GetAttribute(ChestClaimants.ATTRIBUTE), LP.UserId)
        if ok and not may then return end
    end
    local boss = bossNear(part.Position)
    if boss then
        ctAward(boss, CT.started and "chest" or "chest?")
    end
end

-- if the game ever exposes BossChestClears to the client, take the exact times from it
local function ctReadData()
    local v = DataService and DataService.Fusion and pk(DataService.Fusion.BossChestClears)
    if type(v) ~= "table" then return end
    for id, t in pairs(v) do
        if type(t) == "table" then t = t.at or t.time or t.last or t.clearedAt end
        t = tonumber(t)
        if type(id) == "string" and t then
            if t > 1e12 then t = t / 1000 end
            local b = CT.bosses[id]
            if t > 1e9 and t <= os.time() + 60 and not (b and b.awardAt and math.abs(b.awardAt - t) < 5) then
                b = b or {}
                CT.bosses[id] = b
                b.awardAt, b.awardSrc, b.src = math.floor(t), "data", "data"
                if b.cd then b.readyAt = b.awardAt + b.cd end
                ctSave()
            end
        end
    end
end
local function serverId(e)
    local ok, id = pcall(function() return replicator:get_server_entity(e) end)
    if ok and id then return id end
    local ok2, id2 = pcall(function() return replicator.server_ids[e] end)
    if ok2 then return id2 end
    return nil
end
local function packAlive(pack)
    local ok1, live = pcall(Packs.isLivePack, pack)
    if not ok1 or not live then return false end
    local ok2, active = pcall(Packs.hasActiveMember, pack)
    return ok2 and active == true
end
local function packMembers(pack)
    local ok, m = pcall(Packs.members, pack)
    if ok and type(m) == "table" then return m end
    return {}
end
local function packCentroid(pack)
    local ok, c = pcall(Packs.activeCentroid, pack)
    if ok then return c end
    return nil
end
local function prettify(id)
    local s = string.gsub(tostring(id), "_", " ")
    s = string.gsub(s, "(%a)([%w]*)", function(a, b) return string.upper(a) .. b end)
    return s
end
local function packInfo(pack, members)
    members = members or packMembers(pack)
    local hp, mx, name, chars = 0, 0, nil, {}
    for _, m in ipairs(members) do
        local cur = wget(m, C.CurrentHealth)
        local max = wget(m, C.MaxHealth)
        if type(cur) == "number" then hp = hp + math.max(cur, 0) end
        if type(max) == "number" then mx = mx + max end
        local ch = wget(m, C.Character)
        if ch then chars[#chars + 1] = tostring(ch) end
        if not name and type(cur) == "number" and cur > 0 then
            name = wget(m, C.DisplayName) or (ch and prettify(ch))
        end
    end
    return { pack = pack, hp = hp, maxHp = mx, name = name or "?", chars = chars, count = #members }
end
local function currentFocus()
    local ok, f = pcall(HostileFocus.resolve)
    if ok and type(f) == "table" then return f end
    return nil
end

---------------------------------------------------------------- worlds
-- Every world (lobby champion_city + overworld maps) lives on this server; the game's travel menu calls
-- ClientOverworldTravelService.Travel(worldId). Current world = player attribute OverworldWorldId.
local CITY_ID    = (OverworldMode and OverworldMode.CITY_ID) or "champion_city"
local WORLD_ATTR = (OverworldMode and OverworldMode.CurrentWorldAttribute) or "OverworldWorldId"
local WD = { list = nil, enemyWorlds = nil, failed = {}, bossGiveUp = {}, jobId = nil, jobStart = 0 }

local function currentWorld()
    local w = LP:GetAttribute(WORLD_ATTR)
    if type(w) == "string" and w ~= "" then return w end
    if pk(UIGlobals.InCity) == true then return CITY_ID end
    local a = pk(UIGlobals.AreaId)
    return type(a) == "string" and a or nil
end
local function inWorld(id)
    if id == CITY_ID and pk(UIGlobals.InCity) == true then return true end
    return currentWorld() == id
end
local function worldName(id)
    if id == nil then return "-" end
    if id == CITY_ID then return "Lobby" end
    if OverworldMode and OverworldMode.getAreaName then
        local ok, n = pcall(OverworldMode.getAreaName, id)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return prettify(id)
end
-- overworld farm worlds in game order (lobby excluded, only maps that exist here)
local function worldList()
    if WD.list then return WD.list end
    local list, seen = {}, {}
    local maps = workspace:FindFirstChild("Maps")
    local function add(id)
        if type(id) == "string" and id ~= CITY_ID and not seen[id] and (not maps or maps:FindFirstChild(id)) then
            seen[id] = true
            list[#list + 1] = id
        end
    end
    if OverworldMode and OverworldMode.getWorldIds then
        local ok, ids = pcall(OverworldMode.getWorldIds)
        if ok and type(ids) == "table" then for _, id in ipairs(ids) do add(id) end end
    end
    local cfg = ReplicatedStorage:FindFirstChild("Config")
    local wf = cfg and cfg:FindFirstChild("OverworldMode")
    wf = wf and wf:FindFirstChild("Worlds")
    if wf then for _, m in ipairs(wf:GetChildren()) do add(m.Name) end end
    if #list > 0 then WD.list = list end
    return list
end
local function isFarmWorld(id)
    for _, w in ipairs(worldList()) do if w == id then return true end end
    return false
end
-- [characterId] = { worldId, ... }
local function enemyWorlds()
    if WD.enemyWorlds then return WD.enemyWorlds end
    local map = {}
    local function add(ch, w)
        if type(ch) ~= "string" then return end
        map[ch] = map[ch] or {}
        for _, x in ipairs(map[ch]) do if x == w then return end end
        table.insert(map[ch], w)
    end
    if OverworldMode then
        for _, w in ipairs(worldList()) do
            local ok, ids = pcall(OverworldMode.getWorldEnemyIds, w)
            if ok and type(ids) == "table" then
                for k, v in pairs(ids) do add((type(v) == "string" and v) or (type(k) == "string" and k) or nil, w) end
            end
            local okC, camps = pcall(OverworldMode.getCamps, w)
            if okC and type(camps) == "table" then
                for _, camp in pairs(camps) do
                    if type(camp) == "table" then
                        add(camp.bossCharacterId, w)
                        if type(camp.pack) == "table" and type(camp.pack.characterIds) == "table" then
                            for _, cid in ipairs(camp.pack.characterIds) do add(cid, w) end
                        end
                    end
                end
            end
        end
    end
    if next(map) then WD.enemyWorlds = map end
    return map
end

---------------------------------------------------------------- enemy catalog (dropdown, all worlds)
local function enemyCatalog()
    local map = {}
    local cur = currentWorld()
    local order = {}
    for i, w in ipairs(worldList()) do order[w] = i end
    for ch, ws in pairs(enemyWorlds()) do
        map[ch] = { id = ch, name = bossName(ch), alive = 0, worlds = ws }
    end
    local ok, sums = pcall(Packs.activeSummaries)
    if ok and type(sums) == "table" then
        for _, s in pairs(sums) do
            if type(s) == "table" and s.team ~= "player" and type(s.members) == "table" then
                for _, m in ipairs(s.members) do
                    local ch = wget(m, C.Character)
                    if ch then
                        ch = tostring(ch)
                        local e = map[ch]
                        if not e then e = { id = ch, name = bossName(ch), alive = 0, worlds = { cur } }; map[ch] = e end
                        local dn = wget(m, C.DisplayName)
                        if type(dn) == "string" and dn ~= "" then e.name = dn end
                        e.alive = e.alive + 1
                    end
                end
            end
        end
    end
    for id in pairs(S.selected) do
        if not map[id] then map[id] = { id = id, name = bossName(id), alive = 0, worlds = {} } end
    end
    local list = {}
    for _, e in pairs(map) do
        local first
        for _, w in ipairs(e.worlds or {}) do
            if w == cur then e.here = true end
            if not first or (order[w] or 99) < (order[first] or 99) then first = w end
        end
        if e.alive > 0 then e.here = true end
        e.world = e.here and cur or first
        e.sortKey = e.here and 0 or (order[e.world or ""] or 99)
        list[#list + 1] = e
    end
    table.sort(list, function(a, b)
        if a.sortKey ~= b.sortKey then return a.sortKey < b.sortKey end
        return a.name < b.name
    end)
    return list
end

---------------------------------------------------------------- boss / vessel skip list + target pick
local skipChars, pickTarget, packHasMage
do
    skipChars = {}
    local skipWorld = nil

    -- enemy class from the game's character definitions (Vanguard / Slayer / Marksman / Mage / Support)
    local classCache, classLogged = {}, {}
    local CLASS_KEYS = { "class", "characterClass", "combatClass", "classId", "role" }
    local function classOf(id)
        local c = classCache[id]
        if c == nil then
            c = false
            if CharacterDefs then
                local ok, d = pcall(CharacterDefs.get, id)
                if ok and type(d) == "table" then
                    for _, k in ipairs(CLASS_KEYS) do
                        if type(d[k]) == "string" and d[k] ~= "" then c = d[k]; break end
                    end
                end
            end
            classCache[id] = c
        end
        if gamemode() == "raid" and not classLogged[id] then      -- raid log shows what the check saw
            classLogged[id] = true
            rlog("Class of " .. tostring(id) .. ": " .. tostring(c or "unknown"))
        end
        return c or nil
    end

    -- does this pack still have a living Mage?
    function packHasMage(pack)
        for _, m in ipairs(packMembers(pack)) do
            local hp = wget(m, C.CurrentHealth)
            local ch = wget(m, C.Character)
            if ch and (type(hp) ~= "number" or hp > 0) then
                local cls = classOf(tostring(ch))
                if cls and string.lower(cls) == "mage" then return true end
            end
        end
        return false
    end

    local function refreshSkip()
        local wid = LP:GetAttribute("OverworldWorldId")
        if wid == skipWorld then return end
        skipWorld = wid
        skipChars = {}
        if not (wid and OverworldMode) then return end
        local ok, camps = pcall(OverworldMode.getCamps, wid)
        if not ok or type(camps) ~= "table" then return end
        for _, camp in pairs(camps) do
            if type(camp) == "table" and (camp.boss or camp.grants or camp.sealedBy or camp.bossCharacterId) then
                if camp.bossCharacterId then skipChars[camp.bossCharacterId] = true end
                if type(camp.pack) == "table" and type(camp.pack.characterIds) == "table" then
                    for _, cid in ipairs(camp.pack.characterIds) do skipChars[cid] = true end
                end
            end
        end
    end

    local function readyBossIn(info)
        for _, ch in ipairs(info.chars) do
            if S.bossPick[ch] and chestReady(ch) then return ch end
        end
        return nil
    end

    local function passesFilter(info, raid)
        if raid then return true end
        if readyBossIn(info) then return true end     -- its chest is ready: fight it even with skip / selection on
        if S.skipBoss then
            for _, ch in ipairs(info.chars) do
                if skipChars[ch] then return false end
            end
        end
        if next(S.selected) == nil then return true end
        for _, ch in ipairs(info.chars) do
            if S.selected[ch] then return true end
        end
        return false
    end

    local function takenByOthers(pack, mine, raid)
        if raid or not S.skipTaken or not Encounters then return false end
        local ok, enc = pcall(Encounters.encounterOf, pack)
        if not ok or not enc then return false end
        if mine then
            local ok2, same = pcall(Encounters.arePacksInSameEncounter, mine, pack)
            if ok2 and same then return false end
        end
        return true
    end

    -- mageOnly: only packs that have a Mage (raid switch)
    function pickTarget(raid, mageOnly)
        local hrp = getHRP()
        if not hrp then return nil end
        refreshSkip()
        local ok, sums = pcall(Packs.activeSummaries)
        if not ok or type(sums) ~= "table" then return nil end
        local mine = myPack()
        local now = os.clock()
        local best, bestScore, bestInfo
        local mageRule = raid and S.raidMageFirst
        if mageRule and not mageOnly then                   -- the rule only matters with 2+ enemy packs
            local packs = 0
            for pack, s in pairs(sums) do
                if type(s) == "table" and s.team ~= "player" and pack ~= mine and packAlive(pack) then packs = packs + 1 end
            end
            mageRule = packs > 1
        end
        for pack, s in pairs(sums) do
            if type(s) == "table" and s.team ~= "player" and s.centroid and pack ~= mine
                and not (S.blacklist[pack] and S.blacklist[pack] > now) and packAlive(pack) then
                local dist = flatDist(s.centroid, hrp.Position)
                if dist <= CFG.MaxDistance then
                    local info = packInfo(pack, s.members)
                    if info.hp > 0 and passesFilter(info, raid) and (readyBossIn(info) or not takenByOthers(pack, mine, raid)) then
                        local score
                        if S.targetMode == "Weakest" then score = info.hp
                        elseif S.targetMode == "Strongest" then score = -info.hp
                        else score = dist end
                        if readyBossIn(info) then score = -1e12 + dist end   -- boss with a ready chest goes first
                        local mage = (mageRule or mageOnly) and packHasMage(pack)
                        if mage then score = -1e11 + score end              -- raid: Mage packs first
                        if not raid and S.packFirst and info.count == S.packFirstSize then
                            score = -1e10 + score                              -- farm: packs of N first
                        end
                        if (mage or not mageOnly) and (not bestScore or score < bestScore) then
                            best, bestScore, bestInfo = pack, score, info
                        end
                    end
                end
            end
        end
        return best, bestInfo
    end
end

---------------------------------------------------------------- movement
local function stopTween()
    if S.tween then pcall(function() S.tween:Cancel() end); S.tween = nil end
    S.moving = false
end

local function moveTo(pos, untilFn)
    local hrp = getHRP()
    if not hrp then return end
    local goal = CFrame.new(pos)
    local dist = (hrp.Position - pos).Magnitude
    if S.moveMode == "Teleport" or dist < 20 then
        stopTween()
        hrp.CFrame = goal
        hrp.AssemblyLinearVelocity = Vector3.zero
        return
    end
    stopTween()
    local t = dist / math.max(S.tweenSpeed, 10)
    S.tween = TweenService:Create(hrp, TweenInfo.new(t, Enum.EasingStyle.Linear), { CFrame = goal })
    S.moving = true
    S.tween:Play()
    local t0 = os.clock()
    while isActive() and os.clock() - t0 < t + 0.1 and hrp.Parent do
        if untilFn and untilFn() then break end
        task.wait(0.05)
    end
    stopTween()
end

local function standPoint(centroid)
    local hrp = getHRP()
    local from = hrp and hrp.Position or (centroid + Vector3.new(CFG.StandOffset, 0, 0))
    local dir = Vector3.new(from.X - centroid.X, 0, from.Z - centroid.Z)
    if dir.Magnitude < 0.1 then dir = Vector3.new(1, 0, 0) end
    return centroid + dir.Unit * CFG.StandOffset + Vector3.new(0, 3, 0)
end

---------------------------------------------------------------- drops
local function collectDrops()
    local t0 = os.clock()
    while isActive() and os.clock() - t0 < CFG.CollectMaxTime do
        local hrp = getHRP()
        if not hrp then return end
        local best, bestD
        pcall(function()
            for _, info in world:query(C.DropInfo) do
                if type(info) == "table" and (info.state == "idle" or info.state == "burst") then
                    local pos = info.landingPosition or info.origin
                    if typeof(pos) == "Vector3" then
                        local d = (pos - hrp.Position).Magnitude
                        if d <= CFG.CollectRadius and d > 6 and (not bestD or d < bestD) then best, bestD = pos, d end
                    end
                end
            end
        end)
        if not best then return end
        setStatus("Collecting drops")
        moveTo(best + Vector3.new(0, 3, 0))
        S.stats.drops = S.stats.drops + 1
        task.wait(0.4)
    end
end

---------------------------------------------------------------- chests (tag "Chest", attribute ChestId)
local keyCount, openChests
do
    -- The game's own prompt opens a Robux key purchase when a Big Chest is locked, so we never press the
    -- prompt: we check claimant / key rules ourselves and send OpenChest(ChestId) like the game does.
    local chestSeen, chestTried = {}, {}

    function keyCount(itemId)
        local counts = DataService and DataService.Fusion and DataService.Fusion.ItemCounts
        if type(counts) ~= "table" then return 0 end
        return tonumber(pk(counts[itemId])) or 0
    end

    local function chestPart(inst)
        if inst:IsA("BasePart") then return inst end
        if inst:IsA("Model") then return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true) end
        return nil
    end

    local function chestOpenable(inst)
        if inst:GetAttribute("ChestId") == nil then return false end
        if not ChestClaimants then return true end
        local okM, may = pcall(ChestClaimants.mayClaim, inst:GetAttribute(ChestClaimants.ATTRIBUTE), LP.UserId)
        if okM and not may then return false end
        local key = inst:GetAttribute(ChestClaimants.KEY_ATTRIBUTE)
        if type(key) == "string" and key ~= "" then
            local free = inst:GetAttribute(ChestClaimants.FREE_ATTRIBUTE)
            local okF, isFree = pcall(ChestClaimants.opensFor, free, LP.UserId, 0)
            if okF and isFree then return true end
            if not S.keyChests then return false end
            local okK, opens = pcall(ChestClaimants.opensFor, free, LP.UserId, keyCount(key))
            return okK and opens == true
        end
        return true
    end

    -- returns how many openable chests are still around
    function openChests(allowMove)
        if not S.autoChest then return 0 end
        local hrp = getHRP()
        local r = remote("OpenChest")
        if not (hrp and r) then return 0 end
        local ok, list = pcall(CollectionService.GetTagged, CollectionService, "Chest")
        if not ok or type(list) ~= "table" then return 0 end
        local now, pending = os.clock(), 0
        for _, inst in ipairs(list) do
            local id = inst:GetAttribute("ChestId")
            local tried = id ~= nil and chestTried[id] or nil
            if id ~= nil and inst:IsDescendantOf(workspace) and (not tried or tried.n < CFG.ChestMaxTries) and chestOpenable(inst) then
                chestSeen[id] = chestSeen[id] or now
                local part = chestPart(inst)
                if part and now - chestSeen[id] > 1.5 then          -- let the spawn animation finish
                    local d = (part.Position - hrp.Position).Magnitude
                    if d <= CFG.ChestRadius then pending = pending + 1 end
                    if d > CFG.ChestReach and allowMove and d <= CFG.ChestRadius then
                        setStatus("Opening chest")
                        local dir = Vector3.new(hrp.Position.X - part.Position.X, 0, hrp.Position.Z - part.Position.Z)
                        if dir.Magnitude < 0.1 then dir = Vector3.new(1, 0, 0) end
                        moveTo(part.Position + dir.Unit * 5 + Vector3.new(0, 3, 0))
                        hrp = getHRP()
                        d = hrp and (part.Position - hrp.Position).Magnitude or math.huge
                    end
                    if d <= CFG.ChestReach and (not tried or now - tried.at > CFG.ChestRetry) then
                        pcall(function() r:FireServer(id) end)
                        if not tried then
                            S.stats.chests = S.stats.chests + 1
                            log("OpenChest " .. tostring(id))
                        end
                        chestTried[id] = { n = (tried and tried.n or 0) + 1, at = now }
                    end
                end
            end
        end
        return pending
    end
end

---------------------------------------------------------------- world travel
local travelTo, worldStep
do
    -- Uses the game's own travel (same as the Travel menu). Blocks until we land or it fails.
    function travelTo(id, why)
        if not id or inWorld(id) then return true end
        if gamemode() ~= "overworld" or not OverworldTravel then return false end
        local now = os.clock()
        if (WD.failed[id] or 0) > now then return false end
        if OverworldTravel.Busy and pk(OverworldTravel.Busy) == true then return false end
        stopTween()
        task.wait(0.2)
        setStatus("Travel to " .. worldName(id) .. (why and ("  (" .. why .. ")") or ""))
        log("Travel " .. tostring(currentWorld()) .. " -> " .. id .. (why and (" (" .. why .. ")") or ""))
        local ok, started = pcall(OverworldTravel.Travel, id)
        if not ok or started == false then
            WD.failed[id] = now + 10
            log("Travel to " .. id .. " not started: " .. tostring(started))
            return false
        end
        local t0 = os.clock()
        while S.running and os.clock() - t0 < 15 do
            if inWorld(id) then break end
            if os.clock() - t0 > 2 and OverworldTravel.Busy and pk(OverworldTravel.Busy) == false then break end
            task.wait(0.25)
        end
        local t1 = os.clock()
        while OverworldTravel.Busy and pk(OverworldTravel.Busy) == true and os.clock() - t1 < 8 do task.wait(0.2) end
        S.target, S.inRangeAt = nil, nil
        if inWorld(id) then
            WD.failed[id] = nil
            task.wait(1)                      -- let the new world stream in
            return true
        end
        WD.failed[id] = os.clock() + 60
        log("Travel to " .. id .. " failed (world locked?) - retry in 60s")
        setStatus("Travel to " .. worldName(id) .. " failed - locked?")
        return false
    end

    local function bossEntry(id)
        for _, b in ipairs(bossCatalog()) do if b.id == id then return b end end
        return nil
    end

    local function campMarker(campId)
        if not campId then return nil end
        local ok, list = pcall(CollectionService.GetTagged, CollectionService, (OverworldMode and OverworldMode.CampMarkerTag) or "OverworldCampMarker")
        if not ok or type(list) ~= "table" then return nil end
        local bossAttr = (OverworldMode and OverworldMode.BossCampAttribute) or "BossCampId"
        for _, m in ipairs(list) do
            if m:IsA("BasePart") and m:GetAttribute(bossAttr) == campId then return m end
        end
        for _, m in ipairs(list) do
            if m:IsA("BasePart") and m:GetAttribute("CampId") == campId then return m end
        end
        return nil
    end

    local function bossPackAround(id)
        local ok, sums = pcall(Packs.activeSummaries)
        if not ok or type(sums) ~= "table" then return false end
        for pack, s in pairs(sums) do
            if type(s) == "table" and s.team ~= "player" and type(s.members) == "table" and packAlive(pack) then
                for _, m in ipairs(s.members) do
                    if tostring(wget(m, C.Character)) == id then return true end
                end
            end
        end
        return false
    end

    -- a picked boss whose chest is ready and whose boss is standing (or unknown)
    local function bossJob()
        if next(S.bossPick) == nil then return nil end
        local now = os.clock()
        for _, b in ipairs(bossCatalog()) do
            if S.bossPick[b.id] and chestReady(b.id) and (WD.bossGiveUp[b.id] or 0) <= now and (WD.failed[b.world] or 0) <= now then
                local m = campMarker(b.campId)
                local standing = m and m:GetAttribute((OverworldMode and OverworldMode.CampStandingAttribute) or "CampStanding")
                if standing ~= false then return b, m end
            end
        end
        return nil
    end

    -- where the farm wants to be (nil = stay)
    local function desiredFarmWorld()
        local cur = currentWorld()
        if S.farmWorld ~= "auto" and S.farmWorld ~= "current" then
            if isFarmWorld(S.farmWorld) then return S.farmWorld end
            return nil
        end
        if S.farmWorld == "auto" and next(S.selected) ~= nil then
            local ew, cands = enemyWorlds(), {}
            for id in pairs(S.selected) do
                for _, w in ipairs(ew[id] or {}) do
                    if w == cur then return nil end          -- current world already has a picked enemy
                    cands[w] = true
                end
            end
            for _, w in ipairs(worldList()) do if cands[w] then return w end end
        end
        if cur == CITY_ID then                               -- nothing to farm in the lobby
            if isFarmWorld(S.lastWorld) then return S.lastWorld end
            return worldList()[1]
        end
        return nil
    end

    -- runs before farmStep in the overworld; true = it used this tick
    function worldStep()
        if gamemode() ~= "overworld" then return false end
        local cur = currentWorld()
        if cur and isFarmWorld(cur) and S.lastWorld ~= cur then S.lastWorld = cur end
        if not S.autoTravel then WD.job = nil; return false end
        local f = currentFocus()
        if f and f.phase == "engaged" then return false end          -- finish the fight first
        if S.justKilled or os.clock() - (S.lastKillAt or 0) < 6 then return false end   -- loot + chest first
        if openChests(false) > 0 then return false end

        local job, marker = bossJob()
        WD.job = job
        if job then
            if WD.jobId ~= job.id then WD.jobId, WD.jobStart = job.id, os.clock() end
            if os.clock() - WD.jobStart > 360 then                   -- 6 min and still no chest: give up for 10 min
                WD.bossGiveUp[job.id] = os.clock() + 600
                WD.jobId = nil
                log("Boss " .. job.id .. ": no chest after 6 min - skipping for 10 min")
                return false
            end
            if not inWorld(job.world) then
                if travelTo(job.world, job.name .. " chest") then return true end
            elseif not bossPackAround(job.id) and marker then
                local hrp = getHRP()
                if hrp and flatDist(marker.Position, hrp.Position) > 60 then
                    setStatus("Going to " .. job.name)
                    moveTo(standPoint(marker.Position), function() return bossPackAround(job.id) end)
                    return true
                end
                WD.bossGiveUp[job.id] = os.clock() + 120             -- at the camp but no boss: check again later
                log("Boss " .. job.id .. " not at its camp - check again in 2 min")
            else
                return false                                         -- boss is here: pickTarget puts it first
            end
        else
            WD.jobId = nil
        end

        local want = desiredFarmWorld()
        if want and not inWorld(want) then
            if travelTo(want, "farm") then return true end
        end
        return false
    end
end

---------------------------------------------------------------- summon (banners)
local SM, itemCount, bannerIds, bannerName, bannerOpen, pullCostOf, storageRoom, slog, installSkipHook, removeSkipHook, summonOnce
do
    -- The game's summon = Network.PullFromBanner:InvokeServer(bannerId, count, boosterItemId) and the cutscene is
    -- only the client presentation of the returned results. Calling the remote ourselves = no cutscene at all.
    -- Spends in-game currency only (banner pullCurrency, e.g. gems); never opens the store / Robux shortfall.
    SM = {
        status = "Off", last = "-", best = nil, bestRank = -1, pulled = 0, pulls = 0, dismantled = 0,
        counts = {}, shiny = 0, fails = 0, busy = false, orig = nil, hold = false, triedArea = false,
        boostersUsed = 0,
    }

    -- luck boosters (3rd PullFromBanner argument, one item per pull call; the game only boosts a full x10)
    local Balance = need("Config.Balance", true)
    local LiveEvents = need("Shared.LiveEvents", true)                       -- 2026-11-29: event price multipliers
    local LiveEventSvc = need("Client.services.ClientLiveEventService", true)
    local RepairRules = need("Shared.RepairRules", true)                     -- summon size upgrades (Raid Merchant)
    local FULL_PULL = (Balance and type(Balance.Summons) == "table" and tonumber(Balance.Summons.MAX_PULL_COUNT)) or 10
    SM.boosters = {
        { id = "luck_booster", name = "Luck Booster", short = "Luck", mult = 1.5 },
        { id = "super_luck_booster", name = "Super Luck Booster", short = "Super", mult = 3 },
        { id = "ultra_luck_booster", name = "Ultra Luck Booster", short = "Ultra", mult = 10 },
    }
    do
        local mults = Balance and type(Balance.Summons) == "table" and Balance.Summons.LUCK_BOOSTER_MULTIPLIERS
        if type(mults) == "table" then
            for _, b in ipairs(SM.boosters) do b.mult = tonumber(mults[b.id]) or b.mult end
        end
    end
    function SM.boosterName(id)
        for _, b in ipairs(SM.boosters) do if b.id == id then return b.name end end
        return tostring(id)
    end

    local function rarityRank(r)
        if RarityConfig and RarityConfig.getRank and type(r) == "string" then
            local ok, n = pcall(RarityConfig.getRank, r)
            if ok and type(n) == "number" then return n end
        end
        local fallback = { Common = 0, Rare = 1, Epic = 2, Legendary = 3, Mythic = 4, Secret = 5 }
        return fallback[r] or -1
    end

    function itemCount(id)
        if not (DataService and DataService.Fusion and id) then return 0 end
        local items = pk(DataService.Fusion.Items)
        if type(items) == "table" and items[id] ~= nil then return tonumber(items[id]) or 0 end
        local counts = DataService.Fusion.ItemCounts
        if type(counts) == "table" then return tonumber(pk(counts[id])) or 0 end
        return 0
    end

    function bannerIds()
        local list = {}
        if BannerRules and BannerRules.orderedIds then
            local ok, ids = pcall(BannerRules.orderedIds)
            if ok and type(ids) == "table" then for _, id in ipairs(ids) do list[#list + 1] = id end end
        end
        if #list == 0 and BannerConfig then
            for id, cfg in pairs(BannerConfig) do
                if type(cfg) == "table" and cfg.pullCurrency then list[#list + 1] = id end
            end
            table.sort(list)
        end
        return list
    end

    function bannerName(id)
        local cfg = BannerConfig and BannerConfig[id]
        if type(cfg) == "table" and type(cfg.displayName) == "string" then return cfg.displayName end
        return prettify(tostring(id))
    end

    local function bannerProgress()
        if BannerSvc and BannerSvc.progress then
            local ok, p = pcall(BannerSvc.progress, peek)
            if ok and type(p) == "table" then return p end
        end
        return nil
    end

    -- true / false, reason
    function bannerOpen(id)
        if not BannerRules then return true end
        local prog = bannerProgress()
        if not prog then return true end
        for _, fn in ipairs({ "isOpen", "isUnlocked" }) do
            if BannerRules[fn] then
                local ok, open = pcall(BannerRules[fn], id, prog)
                if ok and open == false then
                    local okR, why = pcall(BannerRules.lockReason, id, prog)
                    return false, (okR and type(why) == "string") and why or "locked"
                end
                if ok and open == true then return true end
            end
        end
        return true
    end

    local function ownsVip()
        if not PurchaseSvc then return false end
        local owned = pk(PurchaseSvc.OwnedPasses)
        return type(owned) == "table" and owned[(VipPass and VipPass.KEY) or "VIP"] == true
    end

    -- cost of one pull, like the game: BannerRules.pullCost(cfg, vip, live event multiplier)
    function pullCostOf(cfg, bannerId)
        local mult = 1
        if LiveEvents and LiveEventSvc and bannerId then
            local ok, m = pcall(LiveEvents.multiplier, pk(LiveEventSvc.Running), "banner_pull_cost", bannerId)
            if ok and type(m) == "number" and m > 0 then mult = m end
        end
        if BannerRules and BannerRules.pullCost then
            local ok, c = pcall(BannerRules.pullCost, cfg, ownsVip(), mult)
            if ok and type(c) == "number" and c > 0 then return c end
        end
        return math.max(1, math.floor((tonumber(cfg.pullCost) or 50) * mult + 0.5))
    end

    -- biggest summon this account can do: banner base + summon size upgrades
    function SM.maxPulls(cfg)
        local base = tonumber(cfg and cfg.maxPullCount) or FULL_PULL
        local extra = 0
        if RepairRules and RepairRules.extraPulls and DataService and DataService.Fusion then
            local ok, e = pcall(RepairRules.extraPulls, pk(DataService.Fusion.Repaired), pk(DataService.Fusion.ExtraPulls))
            if ok and type(e) == "number" then extra = e end
        end
        return base + extra
    end

    function storageRoom()
        if not (StorageCfg and DataService and DataService.Fusion) then return nil end
        local champs = pk(DataService.Fusion.Champions) or {}
        local cap = pk(DataService.Fusion.ChampionStorageCapacity)
        local ok, room = pcall(StorageCfg.room, champs, cap)
        if ok and type(room) == "number" then return room end
        return nil
    end

    function slog(s)
        print("[ACX summon] " .. s)
        pcall(function()
            local line = os.date("%Y-%m-%d %H:%M:%S") .. "  " .. s .. "\n"
            if appendfile and isfile and isfile(CFG.SummonLog) then appendfile(CFG.SummonLog, line)
            else
                local old = (isfile and isfile(CFG.SummonLog) and readfile(CFG.SummonLog)) or ""
                if #old > 200000 then old = string.sub(old, -100000) end
                writefile(CFG.SummonLog, old .. line)
            end
        end)
    end

    -- reads the server result, updates session stats; returns best { name, rarity, rank, shiny }, anyShiny
    local function readPull(bannerId, count, res, how)
        local list = (type(res) == "table" and type(res.results) == "table") and res.results or {}
        local best, anyShiny, parts = nil, false, {}
        for _, r in ipairs(list) do
            local cd = (type(r) == "table" and type(r.championData) == "table") and r.championData or r
            local id = type(cd) == "table" and cd.id or nil
            local def = nil
            if id and CharacterDefs then
                local ok, d = pcall(CharacterDefs.get, id)
                if ok and type(d) == "table" then def = d end
            end
            local rar = (def and def.rarity) or "?"
            local name = (def and def.displayName) or prettify(tostring(id))
            local shiny = type(cd) == "table" and cd.shiny == true
            local rank = rarityRank(rar)
            SM.counts[rar] = (SM.counts[rar] or 0) + 1
            SM.pulled = SM.pulled + 1
            if shiny then SM.shiny = SM.shiny + 1; anyShiny = true end
            if type(r) == "table" and r.dismantled then SM.dismantled = SM.dismantled + 1 end
            if not best or rank > best.rank then best = { name = name, rarity = rar, rank = rank, shiny = shiny } end
            if rank >= rarityRank("Legendary") or shiny then
                parts[#parts + 1] = (shiny and "SHINY " or "") .. rar .. " " .. name
            end
        end
        SM.pulls = SM.pulls + 1
        if best and best.rank > SM.bestRank then SM.best, SM.bestRank = best, best.rank end
        local text = string.format("x%d %s: %s", #list, bannerName(bannerId),
            #parts > 0 and table.concat(parts, ", ") or ("best " .. (best and (best.rarity .. " " .. best.name) or "-")))
        SM.last = text
        slog("[" .. how .. "] " .. text)
        return best, anyShiny
    end

    -- one server pull; returns best, anyShiny or nil, reason
    local function directPull(bannerId, count, booster, how)
        local r = remote("PullFromBanner")
        if not r then return nil, "PullFromBanner remote missing" end
        local ok, res, why = pcall(function() return r:InvokeServer(bannerId, count, booster) end)
        if not ok then return nil, tostring(res) end
        if type(res) ~= "table" then return nil, tostring(why or res or "refused") end
        if booster then SM.boostersUsed = SM.boostersUsed + 1 end
        return readPull(bannerId, count, res, how .. (booster and (" +" .. booster) or ""))
    end

    -- booster for a pull of n (full = full-size pull): id, or nil + "none" / "partial" / "out"
    local function pickBooster(n, full)
        local want = S.summonBooster
        if want == "none" or want == nil then return nil, "none" end
        if n < full then return nil, "partial" end
        if want == "best" then
            for i = #SM.boosters, 1, -1 do
                if itemCount(SM.boosters[i].id) > 0 then return SM.boosters[i].id end
            end
            return nil, "out"
        end
        if itemCount(want) > 0 then return want end
        return nil, "out"
    end

    -- instant summon for the game's own summon buttons (skips the cutscene)
    function installSkipHook()
        if not BannerSvc or SM.orig or type(BannerSvc.Pull) ~= "function" then return end
        local orig = BannerSvc.Pull
        SM.orig = orig
        BannerSvc.Pull = function(bannerId, count, booster)
            if not (S.running and S.skipCutscene) then return orig(bannerId, count, booster) end
            if SM.busy then return false end
            SM.busy = true
            local best, info = directPull(bannerId, count, booster, "manual")
            SM.busy = false
            if best then
                notify(SM.last)
                return true
            end
            if type(info) == "string" then log("Instant summon refused: " .. info) end
            return false
        end
    end
    function removeSkipHook()
        if BannerSvc and SM.orig then BannerSvc.Pull = SM.orig end
        SM.orig = nil
    end

    local function stopSummon(msg)
        S.autoSummon = false
        SM.status = msg
        slog("Auto summon stopped: " .. msg)
        notify("Summon stopped: " .. msg)
        if SM.onStop then pcall(SM.onStop) end
    end

    -- one summon step (count = nil -> setting); returns true if it pulled
    function summonOnce(auto)
        local id = S.summonBanner
        local cfg = BannerConfig and BannerConfig[id]
        if type(cfg) ~= "table" then SM.status = "Pick a banner"; return false end
        local cur = cfg.pullCurrency
        if type(cur) ~= "string" or string.find(string.lower(cur), "robux", 1, true) then
            SM.status = "Banner does not use an in-game currency"; return false
        end
        if gamemode() ~= "overworld" then SM.status = "Waiting (not in the overworld)"; return false end
        if SeasonPassCfg and SeasonPassCfg.LIVE_ATTRIBUTE and workspace:GetAttribute(SeasonPassCfg.LIVE_ATTRIBUTE) == nil then
            SM.status = "Waiting for game data"; return false
        end
        local open, why = bannerOpen(id)
        if not open then
            if auto then stopSummon("banner locked (" .. tostring(why) .. ")") else SM.status = "Locked: " .. tostring(why) end
            return false
        end
        local cost = pullCostOf(cfg, id)
        local have = itemCount(cur)
        local afford = math.floor((have - S.summonKeep) / cost)
        -- size: x1 / x10 / Max (= this account's biggest summon, bigger sizes come from the Raid Merchant)
        local maxN = SM.maxPulls(cfg)
        local want = (S.summonCount == "max") and maxN or math.min(tonumber(S.summonCount) or 1, maxN)
        if SM.cap then want = math.min(want, SM.cap) end
        local room = storageRoom()
        if afford < 1 then
            local msg = string.format("not enough %s (%d, keep %d, cost %d)", cur, have, S.summonKeep, cost)
            if auto then stopSummon(msg) else SM.status = msg end
            return false
        end
        if room and room < 1 then
            local msg = "champion storage full"
            if auto then stopSummon(msg) else SM.status = msg end
            return false
        end
        local n = math.max(1, math.min(want, afford, room or want))
        local booster, bwhy = pickBooster(n, FULL_PULL)     -- the game boosts pulls of x10 or more
        if bwhy == "out" and S.summonBoosterOut == "stop" then
            local msg = "out of " .. ((S.summonBooster == "best") and "luck boosters" or SM.boosterName(S.summonBooster))
            if auto then stopSummon(msg) else SM.status = msg end
            return false
        end
        SM.status = string.format("Summoning x%d on %s%s", n, bannerName(id), booster and (" + " .. SM.boosterName(booster)) or "")
        SM.busy = true
        local best, info = directPull(id, n, booster, auto and "auto" or "once")
        SM.busy = false
        if not best then
            SM.fails = SM.fails + 1
            slog("Pull refused: " .. tostring(info))
            if n > 10 and not SM.cap then                  -- this account cannot pull that many at once yet
                SM.cap, SM.fails = 10, 0
                slog("x" .. n .. " refused - using x10 (bigger sizes: Raid Merchant)")
                SM.status = "x" .. n .. " not unlocked - using x10"
                return false
            end
            -- maybe the server wants us at the lobby banner: try once from the Summon spot
            if not SM.triedArea and HubWarp and S.autoTravel then
                SM.triedArea, SM.hold = true, true
                slog("Retrying from the lobby Summon spot")
                pcall(function()
                    if travelTo(CITY_ID, "summon") then
                        pcall(HubWarp.Warp, "Summon")
                        task.wait(3)
                    end
                end)
                SM.hold = false
                return false
            end
            if SM.fails >= 3 then
                if auto then stopSummon("server refused the pull (" .. tostring(info) .. ")") end
            else
                SM.status = "Pull refused - retrying"
            end
            return false
        end
        SM.fails = 0
        if auto then
            local stopRank = (S.summonStop ~= "off") and rarityRank(S.summonStop) or nil
            if stopRank and best.rank >= stopRank then
                stopSummon("got " .. best.rarity .. " " .. best.name)
            elseif S.summonStopShiny and info == true then
                stopSummon("got a shiny")
            else
                SM.status = "Running  -  " .. string.format("%d %s left", itemCount(cur), cur)
            end
        else
            SM.status = "Done  -  " .. string.format("%d %s left", itemCount(cur), cur)
        end
        return true
    end
end

---------------------------------------------------------------- auto attack (game feature, needs pass)
local function ownsAutoAttack() return LP:GetAttribute("OwnsPass_AutoAttack") == true end
local function autoAttackOn()
    return LP:GetAttribute((OverworldMode and OverworldMode.AutoAttackAttribute) or "OverworldAutoAttack") == true
end
local function ensureAutoAttack(want)
    if not ownsAutoAttack() then return end
    local r = remote("SetAutoAttack")
    if r and autoAttackOn() ~= want and os.clock() - S.lastAutoSet > 5 then
        S.lastAutoSet = os.clock()
        pcall(function() r:FireServer(want) end)
    end
end

---------------------------------------------------------------- flight boost (experimental)
-- Champions walk at 16 studs/s but fly at 80 (CombatConfig.CHAMPION_FLIGHT: SPEED 80, TRIGGER_DISTANCE 80 from
-- the player; attack orders only fly past ADVANCE_TRIGGER_DISTANCE 150). Boost: hop past the pack so the team is
-- > BoostTrigger studs behind us, hover until they take off, then warp back to the pack - they fly to us.
local FB = { doneFor = nil, n = 0, flew = 0, saved = 0, last = "-" }
do
    local function champs()
        local out = {}
        local mp = myPack()
        if not mp then return out end
        for _, m in ipairs(packMembers(mp)) do
            if wget(m, C.Player) == nil then
                local hp = wget(m, C.CurrentHealth)
                local pos = wget(m, C.Position)
                if typeof(pos) == "Vector3" and (type(hp) ~= "number" or hp > 0) then out[#out + 1] = { e = m, pos = pos } end
            end
        end
        return out
    end
    local function center(list)
        if #list == 0 then return nil end
        local s = Vector3.zero
        for _, c in ipairs(list) do s = s + c.pos end
        return s / #list
    end
    local function anyFlying(list)
        if not C.Flying then return false end
        for _, c in ipairs(list) do
            local ok, has = pcall(world.has, world, c.e, C.Flying)
            if ok and has then return true end
        end
        return false
    end
    -- hold the character still at cf (no falling) for up to t seconds or until stopFn()
    local function hover(cf, t, stopFn)
        local t0 = os.clock()
        while S.running and os.clock() - t0 < t do
            local hrp = getHRP()
            if not hrp then return false end
            hrp.CFrame = cf
            hrp.AssemblyLinearVelocity = Vector3.zero
            if stopFn and stopFn() then return true end
            RunService.Heartbeat:Wait()
        end
        return false
    end

    -- true if it moved the character (caller re-reads positions)
    function FB.run(target)
        if not getHRP() then return false end
        local list = champs()
        local cc = center(list)
        if not cc then return false end
        local d = flatDist(cc, target)
        if d < CFG.BoostMinDist or anyFlying(list) then return false end
        local dir = Vector3.new(target.X - cc.X, 0, target.Z - cc.Z)
        if dir.Magnitude < 1 then return false end
        dir = dir.Unit
        local beyond = math.max(CFG.BoostTrigger - d, 0) + 10
        local P = target + dir * beyond + Vector3.new(0, 4, 0)
        stopTween()
        S.moving = true                                   -- noclip while hopping
        setStatus("Flight boost")
        local t0 = os.clock()
        local took = hover(CFrame.new(P), CFG.BoostWait, function()
            local l = champs()
            if anyFlying(l) then return true end
            local c2 = center(l)
            return c2 ~= nil and (c2 - cc).Magnitude > 25    -- moved too far for walking = in the air
        end)
        local hrp = getHRP()
        if hrp then                                        -- back to the pack, on our side of it
            hrp.CFrame = CFrame.new(standPoint(target))
            hrp.AssemblyLinearVelocity = Vector3.zero
        end
        S.moving = false
        FB.n = FB.n + 1
        if not took then
            FB.last = string.format("no take-off  (team %.0f studs away)", d)
            log("Flight boost: no take-off (team " .. math.floor(d) .. " studs away)")
            return true
        end
        FB.flew = FB.flew + 1
        local t1 = os.clock()
        while S.running and os.clock() - t1 < CFG.BoostArrive do
            local c3 = center(champs())
            if c3 and flatDist(c3, target) < 25 then break end
            task.wait(0.1)
        end
        local spent = os.clock() - t0
        local walk = d / 16
        FB.saved = FB.saved + math.max(walk - spent, 0)
        FB.last = string.format("%.1fs vs ~%.1fs walk  (%.0f studs)", spent, walk, d)
        log("Flight boost: " .. FB.last)
        return true
    end
end

---------------------------------------------------------------- farm engine
local function trackKills()
    for pack, count in pairs(S.tracked) do
        if not packAlive(pack) then
            S.tracked[pack] = nil
            S.stats.packs = S.stats.packs + 1
            S.stats.enemies = S.stats.enemies + count
            S.sessionKills = S.sessionKills + count
            S.justKilled = true
            S.lastKillAt = os.clock()
        end
    end
end

local function engage(pack)
    local id = serverId(pack)
    local r = remote("EngagePack")
    if not (id and r) then return false end
    pcall(function() r:FireServer(id) end)
    S.lastEngage = os.clock()
    return true
end

local function farmStep(raid)
    local hrp, hum = getHRP(), getHum()
    if not hrp or not hum or hum.Health <= 0 then setStatus("Waiting for character"); return end
    if not raid then ensureAutoAttack(true) end
    trackKills()
    local now = os.clock()

    local focus = currentFocus()
    if focus and focus.phase == "engaged" and type(focus.packs) == "table" then
        local tgt
        if S.target and focus.packSet and focus.packSet[S.target] and packAlive(S.target) then
            tgt = S.target
        else
            for _, p in ipairs(focus.packs) do
                if packAlive(p) then tgt = p; break end
            end
        end
        if raid and S.raidMageFirst and tgt and not packHasMage(tgt) and now - S.lastEngage > CFG.EngageRetry then
            local mp = pickTarget(true, true)
            if mp and mp ~= tgt then
                local mc = packCentroid(mp)
                if mc and flatDist(mc, hrp.Position) > CFG.EngageRange then moveTo(standPoint(mc)) end
                if engage(mp) then
                    S.target, S.targetSince, S.lastHP, S.lastProgress, S.inRangeAt = mp, now, nil, now, nil
                    S.targetText = "Mage pack"
                    setStatus("Switching to the Mage pack")
                    rlog("Switch to a pack with a Mage")
                    return
                end
            end
        end
        if tgt then
            if tgt ~= S.target then S.target, S.targetSince, S.lastHP, S.lastProgress = tgt, now, nil, now end
            local info = packInfo(tgt)
            S.tracked[tgt] = info.count
            if not S.lastHP or info.hp < S.lastHP then S.lastHP, S.lastProgress = info.hp, now end
            local c = packCentroid(tgt)
            if c and flatDist(c, hrp.Position) > 30 then moveTo(standPoint(c)) end
            local pct = info.maxHp > 0 and math.floor(info.hp / info.maxHp * 100) or 0
            S.targetText = string.format("%s x%d  -  %d%%", info.name, info.count, pct)
            setStatus("Fighting")
            if now - S.lastProgress > CFG.StuckTimeout then
                S.blacklist[tgt] = now + CFG.BlacklistSeconds
                log("No damage on " .. info.name .. " - skipping")
                S.target = nil
            end
            return
        end
    end

    if S.justKilled then
        S.justKilled = false
        if S.collect then collectDrops() end
    end
    openChests(true)

    if S.target and (not packAlive(S.target) or (S.blacklist[S.target] and S.blacklist[S.target] > now)) then
        S.target = nil
    end
    if not S.target then
        local p, info = pickTarget(raid)
        if not p then
            S.targetText = "-"
            setStatus(raid and "Waiting for enemies" or "No matching enemies here")
            return
        end
        S.target, S.targetSince, S.lastHP, S.lastProgress, S.inRangeAt = p, now, nil, now, nil
        S.targetText = string.format("%s x%d", info.name, info.count)
    end

    local tgt = S.target
    local c = packCentroid(tgt)
    if not c then S.target = nil; return end
    local dist = flatDist(c, hrp.Position)
    if S.flightBoost and not raid and FB.doneFor ~= tgt then
        FB.doneFor = tgt                                  -- one boost per target
        if FB.run(c) then
            hrp = getHRP()
            if not hrp then return end
            c = packCentroid(tgt) or c
            dist = flatDist(c, hrp.Position)
        end
    end
    if dist > CFG.EngageRange then
        setStatus(string.format("Moving  (%.0f studs)", dist))
        moveTo(standPoint(c), function()
            local f = currentFocus()
            return (f and f.phase == "engaged") or not packAlive(tgt)
        end)
        hrp = getHRP()
        if not hrp then return end
        c = packCentroid(tgt) or c
        dist = flatDist(c, hrp.Position)
    end
    if dist <= CFG.EngageRange then
        if not S.inRangeAt then S.inRangeAt = now end
        if dist > 30 then moveTo(standPoint(c)) end
        if now - S.lastEngage > CFG.EngageRetry then
            if engage(tgt) then
                setStatus("Engaging")
            else
                S.blacklist[tgt] = now + CFG.BlacklistSeconds
                S.target = nil
                return
            end
        end
    end
    if (S.inRangeAt and now - S.inRangeAt > CFG.EngageTimeout) or now - S.targetSince > CFG.EngageTimeout * 3 then
        log("Fight did not start on " .. S.targetText .. " - skipping")
        S.blacklist[tgt] = now + CFG.BlacklistSeconds
        S.target = nil
    end
end

local function engageNearestNow()
    local p = pickTarget(gamemode() ~= "overworld")
    if p then engage(p) end
end

---------------------------------------------------------------- smart abilities
local AB, fmtNum, ourChampions, abilityInfo, abilityTick, restoreAutoCast
do
    -- Learns real numbers from the game's own damage feed (Entity_TookDamage, credited to champions
    -- exactly like the game's DPS meter), then casts only what the fight needs:
    --   * pack dies from basic attacks within holdSec      -> hold every damage ability
    --   * otherwise cast the weakest ability that still finishes the pack (least waste),
    --     or the strongest one when none can finish alone
    --   * heal / buff abilities when team HP < supportHp % or the fight is long
    -- Smart mode switches our champions to hand-cast (ToggleAutoAbilities) so the game's own
    -- auto-cast does not fire them; Off restores the game's auto-cast.
    AB = {
        events = {}, lastReadyAt = {}, pending = {}, lastCast = {}, defCache = {},
        toggledAt = {}, toggleTries = {}, fightStart = nil, lastSmartCast = 0,
        teamDps = 0, packHp = 0, ttk = nil, decision = "-",
        -- skills still in their cast animation: damage on the way that the pack HP does not show yet
        inflight = {}, ourCastAt = {}, pendDmg = 0, inflightText = "-",
        DEFAULT_LAND = 1.2,      -- seconds from cast to damage, until a skill's real time is learned
    }

    function fmtNum(n)
        n = tonumber(n) or 0
        if n >= 1e9 then return string.format("%.1fB", n / 1e9) end
        if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
        if n >= 1e3 then return string.format("%.1fk", n / 1e3) end
        return tostring(math.floor(n))
    end

    do
        local feed = remote("Entity_TookDamage")
        if feed then
            addConn(feed.OnClientEvent:Connect(function(_, amount, _, source)
                if type(amount) ~= "number" or amount <= 0 or source == nil then return end
                local okS, se = pcall(function() return replicator:get_client_entity(source) end)
                if not okS or not se then return end
                local okO, owner = pcall(Packs.owningPlayer, se)
                if not okO or owner ~= LP then return end
                local uid
                if creditedChamp then
                    local okU, u = pcall(creditedChamp, se)
                    if okU then uid = u end
                end
                if uid == nil then uid = wget(se, C.ChampionUID) end
                if uid == nil then return end
                AB.events[#AB.events + 1] = { t = os.clock(), uid = tostring(uid), amount = amount }
            end))
        end
    end

    local function sumDamage(uid, t0, t1)
        local s = 0
        for _, e in ipairs(AB.events) do
            if e.t >= t0 and e.t <= t1 and e.uid == uid then s = s + e.amount end
        end
        return s
    end

    function ourChampions()
        local out = {}
        local rosterSet
        if RosterService then
            local roster = pk(RosterService.ActiveRoster)
            if type(roster) == "table" then
                rosterSet = {}
                for _, u in pairs(roster) do rosterSet[tostring(u)] = true end
            end
        end
        pcall(function()
            for e, uid in world:query(C.ChampionUID) do
                local key = tostring(uid)
                local mine
                if rosterSet then
                    mine = rosterSet[key] == true
                else
                    local ok, o = pcall(Packs.owningPlayer, e)
                    mine = ok and o == LP
                end
                if mine then out[#out + 1] = { e = e, uid = key, raw = uid } end
            end
        end)
        return out
    end

    -- does an ability definition cleanse? (applies the "Purified" status / removeStatus / cleanse)
    local function mentionsPurify(v, depth, seen)
        if type(v) == "string" then
            local l = string.lower(v)
            return string.find(l, "purif", 1, true) ~= nil or string.find(l, "cleans", 1, true) ~= nil
                or l == "removestatus"
        end
        if type(v) ~= "table" or depth > 5 or seen[v] then return false end
        seen[v] = true
        for k, x in pairs(v) do
            if mentionsPurify(k, depth + 1, seen) or mentionsPurify(x, depth + 1, seen) then return true end
        end
        return false
    end

    -- debuff components on our team (weight 3 = hard crowd control)
    local DEBUFFS = {
        { "Stunned", 3 }, { "TimeStopped", 3 }, { "Held", 3 }, { "Powerless", 3 },
        { "Poisoned", 2 }, { "Burning", 2 }, { "HolyBurning", 2 }, { "Bleeding", 2 },
        { "Cursed", 1 }, { "Wounded", 1 }, { "Weakened", 1 }, { "Slow", 1 }, { "Cauterised", 1 },
    }
    local function hasComp(e, name)
        local comp = C[name]
        if not comp then return false end
        local ok, has = pcall(world.has, world, e, comp)
        return ok and has == true
    end
    local function teamDebuffs()
        local p = myPack()
        if not p then return 0, false, {} end
        local allies, hard, names = 0, false, {}
        for _, m in ipairs(packMembers(p)) do
            local hp = wget(m, C.CurrentHealth)
            if (type(hp) ~= "number" or hp > 0) and not hasComp(m, "Purified") then
                local hit = false
                for _, d in ipairs(DEBUFFS) do
                    if hasComp(m, d[1]) then
                        hit = true
                        names[d[1]] = true
                        if d[2] >= 3 then hard = true end
                    end
                end
                if hit then allies = allies + 1 end
            end
        end
        return allies, hard, names
    end

    function abilityInfo(c)
        local cached = AB.defCache[c.uid]
        if cached then return cached end
        local champs = DataService and DataService.Fusion and pk(DataService.Fusion.Champions)
        if type(champs) ~= "table" then return { has = false } end   -- data not ready, do not cache
        local info = { has = false, offensive = true, name = tostring(wget(c.e, C.DisplayName) or c.uid) }
        pcall(function()
            local ch = champs[c.raw] or champs[c.uid]
            local cdef = ch and CharacterDefs and CharacterDefs.get(ch.id)
            if ch and not wget(c.e, C.DisplayName) then info.name = prettify(ch.id) end
            if type(cdef) == "table" then                 -- class: Vanguard / Slayer / Marksman / Mage / Support
                for _, k in ipairs({ "class", "characterClass", "combatClass", "classId", "role" }) do
                    local v = cdef[k]
                    if type(v) == "string" and v ~= "" then
                        for _, cls in ipairs({ "Vanguard", "Slayer", "Marksman", "Mage", "Support" }) do
                            if string.lower(v) == string.lower(cls) then info.class = cls end
                        end
                        if info.class then break end
                    end
                end
            end
            if cdef and type(cdef.actions) == "table" then
                for _, aid in pairs(cdef.actions) do
                    local d = ActionDefs and ActionDefs.get(aid)
                    if type(d) == "table" and d.actionType == "ability" then
                        info.has = true
                        info.ability = tostring(d.displayName or d.name or aid)
                        local okO, off = pcall(ActionDefs.isOffensive, d)
                        if not okO then okO, off = pcall(ActionDefs.isOffensive, aid) end
                        if okO and off ~= nil then info.offensive = off == true end
                        info.purify = mentionsPurify(aid, 0, {}) or mentionsPurify(d, 0, {})
                        break
                    end
                end
            end
        end)
        AB.defCache[c.uid] = info
        return info
    end

    local function ensureManual(champs, want)
        local r = remote("ToggleAutoAbilities")
        if not r or not C.ManualAbilities then return end
        local now = os.clock()
        for _, c in ipairs(champs) do
            if abilityInfo(c).has then
                local okH, manual = pcall(world.has, world, c.e, C.ManualAbilities)
                manual = okH and manual == true
                local tries = AB.toggleTries[c.uid] or 0
                if want and manual then
                    AB.toggleTries[c.uid] = 0
                elseif want and not manual and tries < 3 and now - (AB.toggledAt[c.uid] or 0) > 4 then
                    pcall(function() r:FireServer(c.raw) end)
                    S.manualByUs[c.uid] = true
                    AB.toggledAt[c.uid], AB.toggleTries[c.uid] = now, tries + 1
                elseif not want and manual and S.manualByUs[c.uid] and now - (AB.toggledAt[c.uid] or 0) > 4 then
                    pcall(function() r:FireServer(c.raw) end)
                    S.manualByUs[c.uid] = nil
                    AB.toggledAt[c.uid] = now
                elseif not want and not manual then
                    S.manualByUs[c.uid] = nil
                end
            end
        end
    end

    local function learnTick(champs, engaged, now)
        local keep = {}
        for _, e in ipairs(AB.events) do
            if now - e.t < 20 then keep[#keep + 1] = e end
        end
        AB.events = keep
        for _, c in ipairs(champs) do
            -- a cast shows up as AbilityCooldown.readyAt jumping forward (works for game auto-casts too)
            local cd = wget(c.e, C.AbilityCooldown)
            local readyAt = type(cd) == "table" and tonumber(cd.readyAt) or nil
            local last = AB.lastReadyAt[c.uid]
            local L = S.learned[c.uid] or {}
            if readyAt and last and readyAt > last + 0.5 then
                -- our own press was stamped in cast(); keep that earlier start time
                local mine = AB.ourCastAt[c.uid] ~= nil and now - AB.ourCastAt[c.uid] < 2
                local at = mine and AB.ourCastAt[c.uid] or now
                AB.pending[c.uid], AB.lastCast[c.uid] = at, at
                if not mine and abilityInfo(c).offensive then          -- cast by the game itself
                    AB.inflight[c.uid] = { at = at, est = L.dmg or (L.rate or 0) * 4,
                        land = L.land or AB.DEFAULT_LAND, name = abilityInfo(c).name }
                end
            end
            if readyAt then AB.lastReadyAt[c.uid] = readyAt end
            local castAt = AB.pending[c.uid]
            local W = math.min(8, math.max(3, (L.land or AB.DEFAULT_LAND) + 1.5))
            if castAt and now - castAt >= W then
                AB.pending[c.uid] = nil
                local t0, rate = castAt - 0.2, L.rate or 0
                local evs, total = {}, 0
                for _, e in ipairs(AB.events) do
                    if e.uid == c.uid and e.t >= t0 and e.t <= castAt + W then
                        evs[#evs + 1] = e
                        total = total + e.amount
                    end
                end
                table.sort(evs, function(a, b) return a.t < b.t end)
                local burst = total - rate * (W + 0.2)
                if burst > 0 then
                    L.dmg = L.dmg and (L.dmg * 0.6 + burst * 0.4) or burst
                    L.n = (L.n or 0) + 1
                    -- land time = when the extra (non-basic) damage reached 90 % of the burst
                    local acc, landT = 0, nil
                    for _, e in ipairs(evs) do
                        acc = acc + e.amount
                        if acc - rate * (e.t - t0) >= burst * 0.9 then landT = e.t - castAt; break end
                    end
                    if landT then
                        landT = math.max(0.1, math.min(landT, 8))
                        L.land = L.land and (L.land * 0.6 + landT * 0.4) or landT
                    end
                end
            end
            if engaged and AB.fightStart and now - AB.fightStart > 3
                and (not AB.lastCast[c.uid] or now - AB.lastCast[c.uid] > 6) then
                local r = sumDamage(c.uid, now - 3, now) / 3
                L.rate = L.rate and (L.rate * 0.85 + r * 0.15) or r
            end
            S.learned[c.uid] = L
        end
    end

    local function focusHp(focus)
        local hp = 0
        for _, p in ipairs(focus.packs or {}) do
            local ok, members = pcall(Packs.activeMembers, p)
            if ok and type(members) == "table" then
                for _, m in ipairs(members) do
                    local cur = wget(m, C.CurrentHealth)
                    if type(cur) == "number" then hp = hp + math.max(cur, 0) end
                end
            end
        end
        return hp
    end

    local function teamHpPercent()
        local p = myPack()
        if not p then return 100 end
        local hp, mx = 0, 0
        for _, m in ipairs(packMembers(p)) do
            local cur, max = wget(m, C.CurrentHealth), wget(m, C.MaxHealth)
            if type(cur) == "number" and type(max) == "number" and max > 0 then
                hp, mx = hp + math.max(cur, 0), mx + max
            end
        end
        if mx <= 0 then return 100 end
        return hp / mx * 100
    end

    -- est = expected damage: the skill counts as "landing" until its learned land time has passed
    local function cast(c, est)
        local ok, res = pcall(UnitOrder.ActivateAbility, c.raw)
        if not (ok and res == true) then return false end
        local now = os.clock()
        AB.ourCastAt[c.uid] = now
        if est and est > 0 then
            local L = S.learned[c.uid] or {}
            AB.inflight[c.uid] = { at = now, est = est, land = L.land or AB.DEFAULT_LAND, name = abilityInfo(c).name }
        end
        return true
    end

    -- damage of skills still in their animation that has not hit yet
    local function inflightDamage(now)
        local total, n, names, longest = 0, 0, {}, 0
        for uid, f in pairs(AB.inflight) do
            local window = (f.land or AB.DEFAULT_LAND) + 0.6
            local age = now - f.at
            local est = f.est or 0
            if age > window or est <= 0 then
                AB.inflight[uid] = nil
            else
                local L = S.learned[uid] or {}
                local landed = sumDamage(uid, f.at - 0.2, now) - (L.rate or 0) * (age + 0.2)
                local left = est - math.max(landed, 0)
                if left <= est * 0.1 then
                    AB.inflight[uid] = nil                          -- it hit
                else
                    total, n = total + left, n + 1
                    names[#names + 1] = f.name or "?"
                    longest = math.max(longest, window - age)
                end
            end
        end
        return total, n, names, longest
    end

    -- is the current fight a boss? (overworld boss component / BossFight tag / FormationProfile / camp list / raid boss bar)
    local function fightingBoss(focus)
        if not focus then return false end
        for _, p in ipairs(focus.packs or {}) do
            local ok, members = pcall(Packs.activeMembers, p)
            if ok and type(members) == "table" then
                for _, m in ipairs(members) do
                    if hasComp(m, "OverworldBoss") or hasComp(m, "BossFight") then return true end
                    if FormationProf then
                        local okB, isB = pcall(FormationProf.isBoss, m)
                        if okB and isB == true then return true end
                    end
                    local ch = wget(m, C.Character)
                    if ch and skipChars[tostring(ch)] and string.find(string.lower(tostring(ch)), "vessel", 1, true) == nil then
                        return true
                    end
                end
            end
        end
        local bosses = pk(UIGlobals.Bosses)
        return type(bosses) == "table" and next(bosses) ~= nil
    end

    function abilityTick()
        local now = os.clock()
        local focus = currentFocus()
        local engaged = focus ~= nil and focus.phase == "engaged"
        if engaged then AB.fightStart = AB.fightStart or now else AB.fightStart = nil end
        local champs = ourChampions()
        learnTick(champs, engaged, now)
        AB.debuffAllies, AB.debuffHard, AB.debuffNames = teamDebuffs()
        AB.boss = engaged and fightingBoss(focus) or false
        if AB.boss then CT.lastBossFight = now end

        local dps = 0
        for _, c in ipairs(champs) do
            local L = S.learned[c.uid]
            if L and L.rate then dps = dps + L.rate end
        end
        if dps <= 0 and DpsMeter then dps = tonumber(pk(DpsMeter.Dps)) or 0 end
        AB.teamDps = dps

        -- mode per champion: its class setting, or the main Abilities mode ("default" / unknown class)
        local modeOf, handOn, handOff = {}, {}, {}
        for _, c in ipairs(champs) do
            local cls = abilityInfo(c).class
            local m = cls and S.classModes[cls]
            if m == nil or m == "default" then m = S.abilityMode end
            modeOf[c.uid] = m
            if m == "off" then handOff[#handOff + 1] = c else handOn[#handOn + 1] = c end
        end
        ensureManual(handOff, false)                      -- off = the game's own auto-cast
        ensureManual(handOn, true)                        -- smart / always = we press it
        if #handOn == 0 then
            AB.ttk, AB.decision = nil, "Off (game auto-cast)"
            return
        end
        if not engaged or not UnitOrder then
            AB.ttk, AB.inflight, AB.pendDmg, AB.inflightText = nil, {}, 0, "-"
            return
        end
        local hp = focusHp(focus)
        local pend, pendN, pendNames, pendLeft = inflightDamage(now)
        local hpEff = math.max(hp - pend, 0)               -- HP left after the skills already on the way
        AB.packHp, AB.pendDmg = hp, pend
        AB.ttk = hpEff / math.max(dps, 1)
        AB.inflightText = pendN > 0 and string.format("%s  (%s, %.1fs)", table.concat(pendNames, ", "), fmtNum(pend), pendLeft) or "-"

        local ready = {}
        for _, c in ipairs(champs) do
            local info = abilityInfo(c)
            if info.has then
                local okR, isReady = pcall(UnitOrder.AbilityReady, c.raw)
                local justPressed = AB.ourCastAt[c.uid] ~= nil and now - AB.ourCastAt[c.uid] < 1
                if okR and isReady and not justPressed then
                    local L = S.learned[c.uid] or {}
                    local est = L.dmg or (L.rate or (dps / math.max(#champs, 1))) * 4
                    ready[#ready + 1] = { c = c, info = info, dmg = est, known = L.dmg ~= nil,
                        land = L.land or AB.DEFAULT_LAND }
                end
            end
        end
        if #ready == 0 then return end

        -- "always" champions fire as soon as ready (a reserved purify still waits for debuffs)
        local smartReady, alwaysNames = {}, {}
        for _, r in ipairs(ready) do
            local m = modeOf[r.c.uid]
            if m == "always" and not (r.info.purify and S.reservePurify) then
                if cast(r.c, r.info.offensive and r.dmg or nil) then alwaysNames[#alwaysNames + 1] = r.info.name end
            elseif m ~= "off" then
                smartReady[#smartReady + 1] = r
            end
        end
        if #alwaysNames > 0 then
            AB.decision = "Always: " .. table.concat(alwaysNames, ", ")
            pend, pendN, pendNames, pendLeft = inflightDamage(now)    -- count what they just fired
            hpEff = math.max(hp - pend, 0)
            AB.pendDmg, AB.ttk = pend, hpEff / math.max(dps, 1)
        end
        ready = smartReady
        if #ready == 0 then return end

        -- purify / cleanse: highest priority, only when there is something to remove
        local debuffed, hard = AB.debuffAllies or 0, AB.debuffHard
        if debuffed > 0 and (debuffed >= S.purifyAllies or (hard and S.purifyStun)) then
            for _, r in ipairs(ready) do
                if r.info.purify and cast(r.c) then
                    local list = {}
                    for n in pairs(AB.debuffNames or {}) do list[#list + 1] = n end
                    AB.decision = string.format("Purify %s (%d allies: %s)", r.info.name, debuffed, table.concat(list, ", "))
                    return
                end
            end
        end
        local function reserved(r) return r.info.purify and S.reservePurify end

        -- support abilities (heal / shield / buff)
        local teamHp = teamHpPercent()
        for _, r in ipairs(ready) do
            if not reserved(r) and not r.info.offensive and (teamHp < S.supportHp or AB.ttk > 12) then
                if cast(r.c) then
                    AB.decision = string.format("Support %s (team %d%%)", r.info.name, math.floor(teamHp))
                    return
                end
            end
        end

        -- boss: all-in, every ready damage ability right away (no hold, no finisher math)
        if AB.boss and S.bossAllIn then
            local n = 0
            for _, r in ipairs(ready) do
                if r.info.offensive and not reserved(r) and cast(r.c, r.dmg) then n = n + 1 end
            end
            if n > 0 then
                AB.lastSmartCast = now
                AB.decision = string.format("Boss all-in: %d skill%s (%s HP)", n, n > 1 and "s" or "", fmtNum(hp))
            end
            return
        end

        -- damage abilities
        if now - AB.lastSmartCast < 0.6 then return end      -- let the server register the last press
        if pendN > 0 and hpEff <= dps then                    -- skills still in their animation will finish it
            AB.decision = string.format("Wait - %d skill%s landing (%s vs %s HP)", pendN, pendN > 1 and "s" or "",
                fmtNum(pend), fmtNum(hp))
            return
        end
        if AB.ttk <= S.holdSec then
            AB.decision = string.format("Hold - dies in %.1fs%s", AB.ttk, pendN > 0 and " (skills landing)" or "")
            return
        end
        local off = {}
        for _, r in ipairs(ready) do
            if r.info.offensive and not reserved(r) then off[#off + 1] = r end
        end
        if #off == 0 then return end
        table.sort(off, function(a, b) return a.dmg < b.dmg end)
        -- a finisher must cover what is left after the skills already landing, counting basic hits
        -- during its own animation
        local pick
        for _, r in ipairs(off) do
            if r.dmg + dps * r.land >= hpEff then pick = r; break end
        end
        local finisher = pick ~= nil
        if not pick then pick = off[#off] end
        if cast(pick.c, pick.dmg) then
            AB.lastSmartCast = now
            AB.decision = string.format("%s %s (~%s vs %s HP%s)", finisher and "Finish" or "Burst", pick.info.name,
                (pick.known and "" or "?") .. fmtNum(pick.dmg), fmtNum(hpEff), pendN > 0 and " after landing" or "")
        end
    end

    function restoreAutoCast()
        AB.toggledAt = {}
        ensureManual(ourChampions(), false)
    end
end

---------------------------------------------------------------- raid helpers
local function raidPairs()
    local list = {}
    if not RaidRun then return list end
    local day = ReplicatedStorage:GetAttribute((RaidMode and RaidMode.DAY_ATTRIBUTE) or "RaidDay")
    local ok, ps = pcall(RaidRun.offeredPairs, day)
    if not ok or type(ps) ~= "table" then return list end
    local seen = {}
    for _, p in pairs(ps) do
        local id = (type(p) == "string" and p) or (type(p) == "table" and (p.baseId or p.base or p[1])) or nil
        if type(id) == "string" and not seen[id] then
            seen[id] = true
            local name = prettify(id)
            local okB, b = pcall(RaidRun.getBase, id)
            if okB and type(b) == "table" then
                name = b.displayName or b.name or b.title or name
            end
            list[#list + 1] = { id = id, name = tostring(name) }
        end
    end
    return list
end

local function maxRaidTier()
    local highest = DataService and DataService.Fusion and pk(DataService.Fusion.HighestRaidTier) or 0
    highest = tonumber(highest) or 0
    if RaidMode then
        local ok, t = pcall(RaidMode.openedTier, highest)
        if ok and tonumber(t) then return math.max(1, tonumber(t)) end
    end
    return math.max(1, highest)
end

local function tierLabel(t)
    if RaidMode then
        local ok, s = pcall(RaidMode.tierName, t)
        if ok and type(s) == "string" and s ~= "" then return s end
    end
    return "Tier " .. tostring(t)
end

local function chosenBase()
    if S.raidBase ~= "auto" then return S.raidBase end
    local ps = raidPairs()
    return ps[1] and ps[1].id or "marines"
end

local function chosenTier()
    if S.raidTier == "max" then return maxRaidTier() end
    return tonumber(S.raidTier) or 1
end

local function raidPromptPart()
    local ok, list = pcall(CollectionService.GetTagged, CollectionService, (RaidMode and RaidMode.PROMPT_TAG) or "RaidPrompt")
    if ok and type(list) == "table" then
        for _, inst in ipairs(list) do
            if inst:IsA("BasePart") then return inst end
            if inst:IsA("ProximityPrompt") and inst.Parent and inst.Parent:IsA("BasePart") then return inst.Parent end
            if inst:IsA("Model") then return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart") end
        end
    end
    local maps = workspace:FindFirstChild("Maps")
    local cc = maps and maps:FindFirstChild("champion_city")
    local b = cc and cc:FindFirstChild("Behaviour")
    return b and b:FindFirstChild("RaidTrigger")
end

local function withAutoConfirm(fn)
    local orig
    if ConfirmService and type(ConfirmService.Prompt) == "function" then
        orig = ConfirmService.Prompt
        local okSet = pcall(function()
            ConfirmService.Prompt = function(opts)
                if type(opts) == "table" and type(opts.on_confirm) == "function" then
                    task.spawn(opts.on_confirm)
                    return
                end
                return orig(opts)
            end
        end)
        if not okSet then orig = nil end
    end
    local ok, err = pcall(fn)
    if orig then pcall(function() ConfirmService.Prompt = orig end) end
    if not ok then rlog("error: " .. tostring(err)) end
end

local function castVote(opt)
    if not MatchResults then return end
    rlog("Vote " .. opt)
    withAutoConfirm(function() MatchResults.SetVote(opt) end)
end

local function transitionActive()
    if not Transition then return false end
    local v = pk(Transition.Active)
    return v ~= nil and v ~= false
end

local function offeredCards(json)
    local ok, data = pcall(HttpService.JSONDecode, HttpService, json)
    if not ok or type(data) ~= "table" or not RaidRun then return {} end
    local taken = {}
    local takenRaw = pk(UIGlobals.RaidCardsTaken)
    if takenRaw then
        local okT, ids = pcall(RaidRun.decodeTakenIds, takenRaw)
        if okT and type(ids) == "table" then
            for _, id in pairs(ids) do taken[tostring(id)] = true end
        end
    end
    local out, set, seen = {}, {}, {}
    local function scan(v, depth)
        if type(v) == "string" then
            if not set[v] and not taken[v] then
                local okB, b = pcall(RaidRun.getBoon, v)
                if okB and b ~= nil then set[v] = true; out[#out + 1] = v end
            end
        elseif type(v) == "table" and depth < 7 and not seen[v] then
            seen[v] = true
            for _, x in ipairs(v) do scan(x, depth + 1) end
            for k, x in pairs(v) do
                if type(k) ~= "number" then scan(k, depth + 1); scan(x, depth + 1) end
            end
        end
    end
    -- look in offer-like keys first so "First" means the first offered card
    for k, v in pairs(data) do
        local lk = string.lower(tostring(k))
        if string.find(lk, "offer", 1, true) or string.find(lk, "card", 1, true) or string.find(lk, "choice", 1, true)
            or string.find(lk, "boon", 1, true) or string.find(lk, "option", 1, true) then
            scan(v, 0)
        end
    end
    if #out == 0 then scan(data, 0) end
    return out
end

local function stageText()
    local label = pk(UIGlobals.StageLabel)
    local arena, maxA = pk(UIGlobals.StageCurrentArena), pk(UIGlobals.StageMaxArena)
    local left = pk(UIGlobals.StageEnemiesRemaining)
    local parts = {}
    if type(label) == "string" and label ~= "" then parts[#parts + 1] = label end
    if arena then parts[#parts + 1] = "Arena " .. tostring(arena) .. (maxA and ("/" .. tostring(maxA)) or "") end
    if left then parts[#parts + 1] = tostring(left) .. " left" end
    if #parts == 0 then return "-" end
    return table.concat(parts, "  -  ")
end

---------------------------------------------------------------- raid controller
-- returns true when the raid logic used this tick (farm should not run)
local function raidHubStep()
    local now = os.clock()
    if now < R.backoffUntil then
        setRaid(string.format("Queue failed - retry in %ds", math.ceil(R.backoffUntil - now)))
        return false
    end
    if not LobbyService then setRaid("Lobby service missing"); return false end
    local lobby = pk(LobbyService.CurrentLobby)
    if type(lobby) == "table" then
        R.chooseTries = 0
        if lobby.gamemodeId ~= "raid" then setRaid("In another lobby (" .. tostring(lobby.gamemodeId) .. ")"); return true end
        local ready = false
        for _, uid in pairs(lobby.readyUserIds or {}) do
            if uid == LP.UserId then ready = true end
        end
        if lobby.state == "selecting" and not ready and now - R.lastReady > 6 then
            R.lastReady = now
            rlog("ToggleReady (lobby " .. tostring(lobby.id) .. ")")
            pcall(LobbyService.ToggleReady)
            setRaid("Ready - starting raid")
        else
            setRaid(ready and "Ready - waiting for teleport" or ("Lobby: " .. tostring(lobby.state)))
        end
        return true
    end

    local hrp = getHRP()
    if not hrp then setRaid("Waiting for character"); return true end
    local part = raidPromptPart()
    if not part then setRaid("Raid portal not found"); return true end
    local d = (part.Position - hrp.Position).Magnitude
    if d > 250 then
        if not inWorld(CITY_ID) then                     -- the raid portal is in the lobby world
            setRaid("Travelling to the lobby")
            rlog("Travel to lobby from " .. tostring(currentWorld()))
            if not travelTo(CITY_ID, "raid") then setRaid("Travel to lobby failed - retrying") end
            return true
        end
        if now - R.lastWarp > 8 then
            R.lastWarp = now
            local ok, res = false, nil
            if HubWarp then ok, res = pcall(HubWarp.Warp, "Raids") end
            rlog("HubWarp Raids -> " .. tostring(ok) .. " " .. tostring(res))
            if not (ok and res) then
                setRaid("Walking to the raid portal")
                moveTo(part.Position + Vector3.new(0, 4, 0))
                return true
            end
        end
        setRaid("Going to the raid portal")
        return true
    end
    if d > 7 then
        setRaid("Walking to the raid portal")
        local dir = Vector3.new(hrp.Position.X - part.Position.X, 0, hrp.Position.Z - part.Position.Z)
        if dir.Magnitude < 0.1 then dir = Vector3.new(1, 0, 0) end
        moveTo(part.Position + dir.Unit * 4 + Vector3.new(0, 3, 0))
        return true
    end
    if now - R.lastChoose > 8 then
        R.lastChoose = now
        local base, tier = chosenBase(), chosenTier()
        local pp = part:FindFirstChildWhichIsA("ProximityPrompt")
        if pp and fireproximityprompt then pcall(fireproximityprompt, pp) end
        pcall(LobbyService.SetChosenChallenge, base, tier)
        R.chooseTries = R.chooseTries + 1
        rlog(string.format("SetChosenChallenge(%s, %s) try %d", tostring(base), tostring(tier), R.chooseTries))
        setRaid("Choosing " .. prettify(base) .. "  -  " .. tierLabel(tier))
        if R.chooseTries >= 4 then
            R.chooseTries = 0
            R.backoffUntil = now + 120
            rlog("No lobby after 4 tries - backing off 2 min (tier locked / no keys?)")
            notify("Raid queue failed - check raid / tier")
        end
    end
    return true
end

local function raidRunStep()
    local now = os.clock()
    if MatchResults then
        local has, ongoing = pk(MatchResults.HasMatchResults), pk(MatchResults.MatchOngoing)
        if has and not ongoing then
            if not R.resultsHandled then
                R.resultsHandled, R.resultsAt, R.triedFallback, R.votedEnd = true, now, false, false
                S.stats.raids = S.stats.raids + 1
                saveSettings()
                rlog("Run finished - outcome " .. tostring(pk(MatchResults.Outcome)))
            end
            -- open reward chests first, then vote (max 12 s wait)
            local chestsLeft = openChests(true)
            if not R.votedEnd and now - R.resultsAt > 2.5 and (chestsLeft == 0 or now - R.resultsAt > 12) then
                R.votedEnd = true
                R.votedEndAt = now
                castVote(S.raidEnd)
            elseif R.votedEnd and S.raidEnd == "next" and not R.triedFallback and now - R.votedEndAt > 12 then
                R.triedFallback = true
                if not transitionActive() then castVote("retry") end
            end
            setRaid(chestsLeft > 0 and not R.votedEnd and "Run finished - opening chests" or ("Run finished - voting " .. S.raidEnd))
            return
        end
        R.resultsHandled = false
    end

    local inter = pk(UIGlobals.RaidIntermission)
    if type(inter) == "string" and inter ~= "" then
        if inter ~= R.lastInter then
            R.lastInter, R.voted, R.lastReadySend = inter, false, 0
            rlog("Intermission: " .. string.sub(inter, 1, 3000))
        end
        if not R.voted then
            local cards = offeredCards(inter)
            local vr = remote("Raid_VoteCard")
            if #cards > 0 and vr then
                local pick = cards[1]
                if S.cardPick == "random" then pick = cards[math.random(1, #cards)] end
                pcall(function() vr:FireServer(pick) end)
                rlog("Vote card " .. pick .. "  (offered: " .. table.concat(cards, ", ") .. ")")
            else
                rlog("No boon ids found in intermission - ready only")
            end
            R.voted, R.votedAt = true, now
        elseif now - R.votedAt > 1.5 and now - R.lastReadySend > 6 then
            R.lastReadySend = now
            local rr = remote("Raid_ReadyNextStage")
            if rr then pcall(function() rr:FireServer() end) end
            rlog("Ready next stage")
        end
        setRaid("Intermission - card + ready")
        return
    end
    R.lastInter = nil

    setRaid("Fighting  -  " .. stageText())
    farmStep(true)
end

-- UI + loops live in their own function: Luau allows 200 locals per function
local function runUI()
    ---------------------------------------------------------------- UI theme (macOS dark, like Alt Hub)
    local T = {
        bg = Color3.fromRGB(28, 28, 30), panel = Color3.fromRGB(44, 44, 46), panel2 = Color3.fromRGB(58, 58, 60),
        hover = Color3.fromRGB(72, 72, 74), inset = Color3.fromRGB(36, 36, 38), line = Color3.fromRGB(255, 255, 255),
        text = Color3.fromRGB(245, 245, 247), muted = Color3.fromRGB(152, 152, 157), faint = Color3.fromRGB(107, 107, 112),
        accent = Color3.fromRGB(10, 132, 255), accentHi = Color3.fromRGB(64, 156, 255),
        ok = Color3.fromRGB(48, 209, 88), warn = Color3.fromRGB(255, 159, 10), bad = Color3.fromRGB(255, 69, 58),
        red = Color3.fromRGB(255, 95, 87), yellow = Color3.fromRGB(254, 188, 46), green = Color3.fromRGB(40, 200, 64),
    }
    local function pickFont(name, fallback)
        local ok, f = pcall(function() return Enum.Font[name] end)
        if ok and f then return f end
        return fallback
    end
    local F_REG  = pickFont("BuilderSans", Enum.Font.Gotham)
    local F_MED  = pickFont("BuilderSansMedium", Enum.Font.GothamMedium)
    local F_BOLD = pickFont("BuilderSansBold", Enum.Font.GothamBold)

    local function new(class, props, parent)
        local o = Instance.new(class)
        if props then for k, v in pairs(props) do o[k] = v end end
        if parent then o.Parent = parent end
        return o
    end
    local function corner(o, r) return new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end
    local function stroke(o, tr, color)
        return new("UIStroke", { Color = color or T.line, Transparency = tr or 0.9, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
    end
    local function padding(o, l, r, t, b)
        return new("UIPadding", { PaddingLeft = UDim.new(0, l or 0), PaddingRight = UDim.new(0, r or 0),
            PaddingTop = UDim.new(0, t or 0), PaddingBottom = UDim.new(0, b or 0) }, o)
    end
    local function vlist(o, gap)
        return new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, gap or 0) }, o)
    end
    local function hlist(o, gap)
        return new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, gap or 0), VerticalAlignment = Enum.VerticalAlignment.Center }, o)
    end
    local function tween(o, props, t)
        TweenService:Create(o, TweenInfo.new(t or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
    end
    local orders = setmetatable({}, { __mode = "k" })
    local function nextOrder(p) orders[p] = (orders[p] or 0) + 1; return orders[p] end

    ---------------------------------------------------------------- UI widgets
    local function label(parent, str, size, color, font, props)
        local l = new("TextLabel", { BackgroundTransparency = 1, Text = str, TextSize = size or 13, TextColor3 = color or T.text,
            Font = font or F_REG, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, parent)
        if props then for k, v in pairs(props) do l[k] = v end end
        return l
    end

    local function hoverFx(btn, normalFn, over)
        btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = over }, 0.1) end)
        btn.MouseLeave:Connect(function() tween(btn, { BackgroundColor3 = normalFn() }, 0.1) end)
    end

    local function section(page, title)
        local wrap = new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1, LayoutOrder = nextOrder(page) }, page)
        vlist(wrap, 6)
        if title then
            local l = label(wrap, string.upper(title), 11, T.faint, F_MED, { Size = UDim2.new(1, 0, 0, 14), LayoutOrder = 1 })
            padding(l, 6, 0, 0, 0)
        end
        local card = new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundColor3 = T.panel, BorderSizePixel = 0, LayoutOrder = 2 }, wrap)
        corner(card, 12)
        stroke(card, 0.93)
        vlist(card, 0)
        return card
    end

    local function divider(card)
        local holder = new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundTransparency = 1, LayoutOrder = nextOrder(card) }, card)
        new("Frame", { Size = UDim2.new(1, -14, 1, 0), Position = UDim2.fromOffset(14, 0), BackgroundColor3 = T.line,
            BackgroundTransparency = 0.93, BorderSizePixel = 0 }, holder)
    end

    local function row(card, titleStr, desc, rightW)
        if (orders[card] or 0) > 0 then divider(card) end
        rightW = rightW or 120
        local h = desc and 56 or 44
        local r = new("Frame", { Size = UDim2.new(1, 0, 0, h), BackgroundTransparency = 1, LayoutOrder = nextOrder(card) }, card)
        local left = new("Frame", { Size = UDim2.new(1, -(rightW + 34), 1, 0), Position = UDim2.fromOffset(14, 0),
            BackgroundTransparency = 1 }, r)
        local ll = vlist(left, 2)
        ll.VerticalAlignment = Enum.VerticalAlignment.Center
        local tl = label(left, titleStr, 14, T.text, F_MED, { Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1 })
        local dl
        if desc then dl = label(left, desc, 12, T.muted, F_REG, { Size = UDim2.new(1, 0, 0, 15), LayoutOrder = 2 }) end
        local right = new("Frame", { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X,
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 0), BackgroundTransparency = 1 }, r)
        hlist(right, 8)
        return r, right, tl, dl
    end

    local function switch(parent, initial, onChange)
        local state = initial and true or false
        local b = new("TextButton", { Size = UDim2.fromOffset(42, 24), BackgroundColor3 = state and T.ok or T.hover,
            Text = "", AutoButtonColor = false }, parent)
        corner(b, 12)
        local knob = new("Frame", { Size = UDim2.fromOffset(20, 20), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
            Position = state and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2) }, b)
        corner(knob, 10)
        local function set(v, silent)
            state = v and true or false
            tween(b, { BackgroundColor3 = state and T.ok or T.hover })
            tween(knob, { Position = state and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2) })
            if not silent and onChange then onChange(state) end
        end
        b.MouseButton1Click:Connect(function() set(not state) end)
        return set
    end

    local function segmented(parent, options, initial, onChange, width)
        local frame = new("Frame", { Size = UDim2.fromOffset(width or 210, 28), BackgroundColor3 = T.inset, BorderSizePixel = 0 }, parent)
        corner(frame, 8)
        stroke(frame, 0.92)
        padding(frame, 2, 2, 2, 2)
        hlist(frame, 2)
        local btns, current, n = {}, initial, #options
        local function paint()
            for id, b in pairs(btns) do
                local on = id == current
                tween(b, { BackgroundTransparency = on and 0 or 1 }, 0.12)
                b.TextColor3 = on and T.text or T.muted
            end
        end
        for i, opt in ipairs(options) do
            local id, text = opt, opt
            if type(opt) == "table" then id, text = opt.id, opt.label end
            local b = new("TextButton", { Size = UDim2.new(1 / n, -2 * (n - 1) / n, 1, 0), BackgroundColor3 = T.hover,
                BackgroundTransparency = 1, Text = text, Font = F_MED, TextSize = 12, TextColor3 = T.muted,
                AutoButtonColor = false, LayoutOrder = i }, frame)
            corner(b, 6)
            b.MouseButton1Click:Connect(function()
                current = id
                paint()
                if onChange then onChange(id) end
            end)
            btns[id] = b
        end
        paint()
        return function(v) current = v; paint() end
    end

    local function button(parent, text, kind, onClick, width)
        local base = (kind == "primary" and T.accent) or T.panel2
        local b = new("TextButton", { Size = UDim2.fromOffset(width or 0, 30),
            AutomaticSize = width and Enum.AutomaticSize.None or Enum.AutomaticSize.X, BackgroundColor3 = base, Text = text,
            TextColor3 = (kind == "danger" and T.bad) or (kind == "primary" and Color3.new(1, 1, 1)) or T.text,
            Font = F_MED, TextSize = 13, AutoButtonColor = false }, parent)
        corner(b, 8)
        if kind ~= "primary" then stroke(b, 0.86) end
        if not width then padding(b, 14, 14, 0, 0) end
        hoverFx(b, function() return base end, kind == "primary" and T.accentHi or T.hover)
        b.MouseButton1Click:Connect(function() if onClick then onClick() end end)
        return b
    end

    local function valueLabel(parent, str, color)
        return label(parent, str, 13, color or T.muted, F_REG, { Size = UDim2.fromOffset(0, 20), AutomaticSize = Enum.AutomaticSize.X,
            TextXAlignment = Enum.TextXAlignment.Right })
    end

    local function chevron(parent)
        local chev = new("Frame", { Size = UDim2.fromOffset(12, 8), BackgroundTransparency = 1 }, parent)
        for _, spec in ipairs({ { 3.5, 45 }, { 8.5, -45 } }) do
            local f = new("Frame", { Size = UDim2.fromOffset(7, 2), AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromOffset(spec[1], 4), Rotation = spec[2], BackgroundColor3 = T.muted, BorderSizePixel = 0 }, chev)
            corner(f, 1)
        end
        return chev
    end

    -- expandable dropdown inside a card. cfg: multi, items(), isSelected(id), onPick(id), summary(), tools {{label, fn}}
    local function dropdown(card, titleStr, desc, cfg)
        local r, right = row(card, titleStr, desc, 160)
        local value = valueLabel(right, "")
        local chev = chevron(right)
        local hit = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 3 }, r)
        local panel = new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = T.inset,
            BorderSizePixel = 0, Visible = false, LayoutOrder = nextOrder(card) }, card)
        padding(panel, 10, 10, 8, 10)
        vlist(panel, 6)
        local listFrame
        local open = false
        local render

        if cfg.tools then
            local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, LayoutOrder = 1 }, panel)
            hlist(bar, 6)
            for _, t in ipairs(cfg.tools) do
                local b = new("TextButton", { Size = UDim2.fromOffset(0, 24), AutomaticSize = Enum.AutomaticSize.X,
                    BackgroundColor3 = T.panel2, Text = t[1], TextColor3 = T.text, Font = F_MED, TextSize = 12, AutoButtonColor = false }, bar)
                corner(b, 6)
                stroke(b, 0.88)
                padding(b, 10, 10, 0, 0)
                hoverFx(b, function() return T.panel2 end, T.hover)
                b.MouseButton1Click:Connect(function() t[2](); render() end)
            end
        end
        listFrame = new("ScrollingFrame", { Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0,
            ScrollBarThickness = 3, ScrollBarImageColor3 = T.faint, AutomaticCanvasSize = Enum.AutomaticSize.Y,
            CanvasSize = UDim2.new(), LayoutOrder = 2 }, panel)
        vlist(listFrame, 2)
        local empty = label(panel, cfg.emptyText or "Nothing to show", 12, T.faint, F_REG, { Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 3, Visible = false })

        local function updateValue() value.Text = cfg.summary() end
        render = function()
            for _, ch in ipairs(listFrame:GetChildren()) do
                if ch:IsA("GuiObject") then ch:Destroy() end
            end
            local items = cfg.items()
            for i, it in ipairs(items) do
                local sel = cfg.isSelected(it.id)
                local item = new("TextButton", { Size = UDim2.new(1, -6, 0, 32), BackgroundColor3 = T.hover, BackgroundTransparency = 1,
                    Text = "", AutoButtonColor = false, LayoutOrder = i }, listFrame)
                corner(item, 6)
                local box = new("Frame", { Size = UDim2.fromOffset(18, 18), Position = UDim2.new(0, 8, 0.5, -9),
                    BackgroundColor3 = sel and T.accent or T.panel2, BorderSizePixel = 0 }, item)
                corner(box, cfg.multi and 5 or 9)
                if sel then
                    local dot = new("Frame", { Size = UDim2.fromOffset(8, 8), AnchorPoint = Vector2.new(0.5, 0.5),
                        Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, box)
                    corner(dot, cfg.multi and 2 or 4)
                else
                    stroke(box, 0.75)
                end
                label(item, it.name, 13, sel and T.text or T.muted, F_MED, { Size = UDim2.new(1, -150, 1, 0), Position = UDim2.fromOffset(36, 0) })
                if it.meta then
                    label(item, it.meta, 12, T.faint, F_REG, { Size = UDim2.new(0, 110, 1, 0), AnchorPoint = Vector2.new(1, 0),
                        Position = UDim2.new(1, -10, 0, 0), TextXAlignment = Enum.TextXAlignment.Right })
                end
                item.MouseEnter:Connect(function() tween(item, { BackgroundTransparency = 0.4 }, 0.08) end)
                item.MouseLeave:Connect(function() tween(item, { BackgroundTransparency = 1 }, 0.08) end)
                item.MouseButton1Click:Connect(function()
                    cfg.onPick(it.id)
                    render()
                    if not cfg.multi then
                        open = false
                        panel.Visible = false
                        tween(chev, { Rotation = 0 })
                    end
                end)
            end
            listFrame.Size = UDim2.new(1, 0, 0, math.min(#items * 34, cfg.maxHeight or 238))
            empty.Visible = #items == 0
            updateValue()
        end
        hit.MouseButton1Click:Connect(function()
            open = not open
            panel.Visible = open
            tween(chev, { Rotation = open and 180 or 0 })
            if open then render() end
        end)
        updateValue()
        return { refresh = function() if open then render() else updateValue() end end }
    end

    local function stepper(parent, get, set, step, minV, maxV, fmt)
        local frame = new("Frame", { Size = UDim2.fromOffset(124, 28), BackgroundColor3 = T.inset, BorderSizePixel = 0 }, parent)
        corner(frame, 8)
        stroke(frame, 0.92)
        local val = label(frame, "", 13, T.text, F_MED, { Size = UDim2.new(1, -60, 1, 0), Position = UDim2.fromOffset(30, 0),
            TextXAlignment = Enum.TextXAlignment.Center })
        local function paint() val.Text = string.format(fmt or "%d", get()) end
        local function mk(txt, x, delta)
            local b = new("TextButton", { Size = UDim2.fromOffset(26, 24), Position = UDim2.fromOffset(x, 2), BackgroundColor3 = T.panel2,
                Text = txt, TextColor3 = T.text, Font = F_BOLD, TextSize = 15, AutoButtonColor = false }, frame)
            corner(b, 6)
            hoverFx(b, function() return T.panel2 end, T.hover)
            b.MouseButton1Click:Connect(function()
                set(math.clamp(get() + delta, minV, maxV))
                paint()
            end)
        end
        mk("-", 2, -step)
        mk("+", 96, step)
        paint()
        return paint
    end

    local function tiles(page, defs)
        local wrap = new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            LayoutOrder = nextOrder(page) }, page)
        new("UIGridLayout", { CellSize = UDim2.new(0.5, -5, 0, 68), CellPadding = UDim2.fromOffset(10, 10),
            SortOrder = Enum.SortOrder.LayoutOrder }, wrap)
        local out = {}
        for i, d in ipairs(defs) do
            local tile = new("Frame", { BackgroundColor3 = T.panel, BorderSizePixel = 0, LayoutOrder = i }, wrap)
            corner(tile, 12)
            stroke(tile, 0.93)
            label(tile, d[2], 12, T.muted, F_MED, { Size = UDim2.new(1, -24, 0, 16), Position = UDim2.fromOffset(12, 10) })
            out[d[1]] = label(tile, "0", 22, d[3] or T.text, F_BOLD, { Size = UDim2.new(1, -24, 0, 28), Position = UDim2.fromOffset(12, 30) })
        end
        return out
    end

    ---------------------------------------------------------------- window
    local screen = new("ScreenGui", { Name = "ACX_Farm", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 100 })
    local parented = false
    pcall(function() if gethui then screen.Parent = gethui(); parented = true end end)
    if not parented then parented = pcall(function() screen.Parent = game:GetService("CoreGui") end) end
    if not parented then screen.Parent = LP:WaitForChild("PlayerGui") end

    local WIN_W, WIN_H, WIN_H_SMALL = 470, 580, 420
    local win = new("Frame", { Size = UDim2.fromOffset(WIN_W, WIN_H), Position = UDim2.new(0, 30, 0.5, -WIN_H / 2),
        BackgroundColor3 = T.bg, BorderSizePixel = 0, ClipsDescendants = true }, screen)
    corner(win, 12)
    stroke(win, 0.85)

    local titlebar = new("Frame", { Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1 }, win)
    local lights = new("Frame", { Size = UDim2.fromOffset(60, 12), Position = UDim2.new(0, 16, 0.5, -6), BackgroundTransparency = 1, ZIndex = 2 }, titlebar)
    hlist(lights, 8)
    local function light(color)
        local b = new("TextButton", { Size = UDim2.fromOffset(12, 12), BackgroundColor3 = color, Text = "", AutoButtonColor = false, ZIndex = 2 }, lights)
        corner(b, 6)
        stroke(b, 0.8, Color3.new(0, 0, 0))
        return b
    end
    local bClose, bMin, bZoom = light(T.red), light(T.yellow), light(T.green)
    label(titlebar, "ACX Auto Farm", 14, T.text, F_BOLD, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })
    local statusWrap = new("Frame", { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -16, 0, 0), BackgroundTransparency = 1 }, titlebar)
    hlist(statusWrap, 6)
    local statusDot = new("Frame", { Size = UDim2.fromOffset(8, 8), BackgroundColor3 = T.faint, BorderSizePixel = 0 }, statusWrap)
    corner(statusDot, 4)
    local statusTop = label(statusWrap, "Idle", 12, T.muted, F_MED, { Size = UDim2.fromOffset(0, 16), AutomaticSize = Enum.AutomaticSize.X })

    local tabbar = new("Frame", { Size = UDim2.new(1, -24, 0, 32), Position = UDim2.fromOffset(12, 44), BackgroundTransparency = 1 }, win)
    hlist(tabbar, 4)
    new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.fromOffset(0, 83), BackgroundColor3 = T.line,
        BackgroundTransparency = 0.9, BorderSizePixel = 0 }, win)
    local pages = new("Frame", { Size = UDim2.new(1, 0, 1, -84), Position = UDim2.fromOffset(0, 84), BackgroundTransparency = 1 }, win)

    local tabs, tabOrder = {}, 0
    local function selectTab(name)
        for n, t in pairs(tabs) do
            local on = n == name
            t.page.Visible = on
            tween(t.btn, { BackgroundTransparency = on and 0 or 1 }, 0.12)
            t.btn.TextColor3 = on and T.text or T.muted
            t.bar.Visible = on
        end
    end
    local function addTab(name)
        tabOrder = tabOrder + 1
        local btn = new("TextButton", { Size = UDim2.fromOffset(0, 30), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = T.panel2,
            BackgroundTransparency = 1, Text = name, TextColor3 = T.muted, Font = F_MED, TextSize = 13, AutoButtonColor = false,
            LayoutOrder = tabOrder }, tabbar)
        corner(btn, 8)
        padding(btn, 12, 12, 0, 0)
        local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 2), Position = UDim2.new(0, 0, 1, -2), BackgroundColor3 = T.accent,
            BorderSizePixel = 0, Visible = false }, btn)
        corner(bar, 1)
        local page = new("ScrollingFrame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
            ScrollBarThickness = 4, ScrollBarImageColor3 = T.faint, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollingDirection = Enum.ScrollingDirection.Y, Visible = false }, pages)
        padding(page, 14, 14, 14, 18)
        vlist(page, 14)
        btn.MouseButton1Click:Connect(function() selectTab(name) end)
        btn.MouseEnter:Connect(function() if not tabs[name].page.Visible then btn.TextColor3 = T.text end end)
        btn.MouseLeave:Connect(function() if not tabs[name].page.Visible then btn.TextColor3 = T.muted end end)
        tabs[name] = { btn = btn, bar = bar, page = page }
        return page
    end

    -- labels / widgets the loops and window controls update
    local vStatus, vTarget, vWorld, vAuto, vDeb, vDps, vTtk, vDec, learnedDD, vRaid, vStage, tile, vSumStatus, vGems, vStore, vSumN, vSumBest, vSumR, dLast, chestRows, vBossJob, unloadBtn, vBoost, vFB, vInfl

    ---------------------------------------------------------------- Farm tab
    do
        local pFarm = addTab("Farm")
        local cAuto = section(pFarm, "Automation")
        local _, rFarm = row(cAuto, "Auto Farm", "Engage enemy packs and pick up drops")
        local setFarmSwitch = switch(rFarm, S.farm, function(v)
            S.farm = v
            if v then
                S.autoAtkBefore = autoAttackOn()
                S.target = nil
            else
                stopTween()
                S.target = nil
                setStatus("Idle")
                if S.autoAtkBefore == false and not S.autoRaid then ensureAutoAttack(false) end
            end
            saveSettings()
        end)
        local _, rSt = row(cAuto, "Status")
        vStatus = valueLabel(rSt, "Idle", T.text)
        local _, rTg = row(cAuto, "Target")
        vTarget = valueLabel(rTg, "-")
        local _, rWo = row(cAuto, "World")
        vWorld = valueLabel(rWo, "-")

        local cTargets = section(pFarm, "Targets")
        local enemyDD = dropdown(cTargets, "Enemies", "Pick which enemies to farm", {
            multi = true,
            items = function()
                local list = {}
                for _, e in ipairs(enemyCatalog()) do
                    list[#list + 1] = { id = e.id, name = e.name,
                        meta = (e.alive > 0 and (e.alive .. " alive")) or (e.here and "here") or worldName(e.world) }
                end
                return list
            end,
            isSelected = function(id) return S.selected[id] == true end,
            onPick = function(id)
                if S.selected[id] then S.selected[id] = nil else S.selected[id] = true end
                S.target = nil
                saveSettings()
            end,
            summary = function()
                local n = 0
                for _ in pairs(S.selected) do n = n + 1 end
                if n == 0 then return "All enemies" end
                return n .. " selected"
            end,
            tools = {
                { "All in this world", function()
                    for _, e in ipairs(enemyCatalog()) do if e.here then S.selected[e.id] = true end end
                    S.target = nil
                    saveSettings()
                end },
                { "Clear (all)", function() S.selected = {}; S.target = nil; saveSettings() end },
                { "Refresh", function() end },
            },
            emptyText = "No enemies found",
        })
        local worldDD = dropdown(cTargets, "Farm world", "Travels there before farming", {
            multi = false,
            items = function()
                local cur = currentWorld()
                local list = {
                    { id = "auto", name = "Auto (where picked enemies are)" },
                    { id = "current", name = "Stay in current world" },
                }
                for _, w in ipairs(worldList()) do
                    list[#list + 1] = { id = w, name = worldName(w), meta = (w == cur) and "here" or nil }
                end
                return list
            end,
            isSelected = function(id) return S.farmWorld == id end,
            onPick = function(id) S.farmWorld = id; S.target = nil; saveSettings() end,
            summary = function()
                if S.farmWorld == "auto" then return "Auto" end
                if S.farmWorld == "current" then return "Current" end
                return worldName(S.farmWorld)
            end,
        })
        local _, rTrav = row(cTargets, "Travel between worlds", "Farm, raids and boss chests go to the right world")
        switch(rTrav, S.autoTravel, function(v) S.autoTravel = v; saveSettings() end)
        local _, rPri = row(cTargets, "Priority", nil, 230)
        segmented(rPri, { "Nearest", "Weakest", "Strongest" }, S.targetMode, function(v) S.targetMode = v; S.target = nil; saveSettings() end, 230)
        local _, rBoss = row(cTargets, "Skip bosses & vessels", "World bosses and story vessels")
        switch(rBoss, S.skipBoss, function(v) S.skipBoss = v; S.target = nil; saveSettings() end)
        local _, rPackN = row(cTargets, "Packs of N first", "Attack packs with this many enemies first", 180)
        stepper(rPackN, function() return S.packFirstSize end, function(v) S.packFirstSize = v; S.target = nil; saveSettings() end,
            1, 1, 8, "%d")
        switch(rPackN, S.packFirst, function(v) S.packFirst = v; S.target = nil; saveSettings() end)
        local _, rTaken = row(cTargets, "Skip packs others fight", "Leave other players' fights alone")
        switch(rTaken, S.skipTaken, function(v) S.skipTaken = v; S.target = nil; saveSettings() end)

        local cCombat = section(pFarm, "Combat")
        local _, rAb = row(cCombat, "Abilities", "Off = game's own auto-cast", 210)
        segmented(rAb, { { id = "off", label = "Off" }, { id = "smart", label = "Smart" }, { id = "always", label = "Always" } },
            S.abilityMode, function(v) S.abilityMode = v; saveSettings() end, 210)

        local cClass = section(pFarm, "Abilities per class")
        local CLASS_DESC = { Vanguard = "Tank", Slayer = "Melee damage", Marksman = "Ranged damage", Mage = "Magic damage",
            Support = "Heal / buff" }
        for _, cls in ipairs({ "Vanguard", "Slayer", "Marksman", "Mage", "Support" }) do
            local _, rCls = row(cClass, cls, CLASS_DESC[cls] .. "  -  Default = Abilities above", 260)
            segmented(rCls, { { id = "default", label = "Default" }, { id = "off", label = "Off" }, { id = "smart", label = "Smart" },
                { id = "always", label = "Always" } }, S.classModes[cls] or "default",
                function(v) S.classModes[cls] = v; saveSettings() end, 260)
        end
        local _, rCol = row(cCombat, "Collect drops", "Walk over loot after each fight")
        switch(rCol, S.collect, function(v) S.collect = v; saveSettings() end)
        local _, rCh = row(cCombat, "Auto open chests", "Opens chests you are allowed to claim")
        switch(rCh, S.autoChest, function(v) S.autoChest = v; saveSettings() end)
        local _, rKC = row(cCombat, "Open Big Chests", "Locked chests - uses your raid keys")
        switch(rKC, S.keyChests, function(v) S.keyChests = v; saveSettings() end)
        local _, rAA = row(cCombat, "Game auto attack", "Uses your AutoAttack pass")
        vAuto = valueLabel(rAA, "-")
        local _, rAct = row(cCombat, "Team", nil, 230)
        button(rAct, "Engage nearest", "primary", engageNearestNow)
        button(rAct, "Retreat", nil, function()
            local r = remote("RetreatUnits")
            if r then pcall(function() r:FireServer() end) end
            S.target = nil
        end)

        local cSmart = section(pFarm, "Smart abilities")
        local _, rHold = row(cSmart, "Hold if pack dies within", "Basic attacks finish it - save the skill", 124)
        stepper(rHold, function() return S.holdSec end, function(v) S.holdSec = v; saveSettings() end, 1, 1, 20, "%ds")
        local _, rSup = row(cSmart, "Heal / buff below team HP", "Support abilities wait for this", 124)
        stepper(rSup, function() return S.supportHp end, function(v) S.supportHp = v; saveSettings() end, 5, 10, 95, "%d%%")
        local _, rBossAI = row(cSmart, "Boss: all-in damage skills", "Fire every damage skill on bosses")
        switch(rBossAI, S.bossAllIn, function(v) S.bossAllIn = v; saveSettings() end)
        local _, rPurN = row(cSmart, "Purify at debuffed allies", "Cleanse when this many are debuffed", 124)
        stepper(rPurN, function() return S.purifyAllies end, function(v) S.purifyAllies = v; saveSettings() end, 1, 1, 6, "%d")
        local _, rPurS = row(cSmart, "Purify stuns instantly", "Stun / time stop / held / powerless")
        switch(rPurS, S.purifyStun, function(v) S.purifyStun = v; saveSettings() end)
        local _, rPurR = row(cSmart, "Save purify for debuffs", "Never spend it as a damage / support skill")
        switch(rPurR, S.reservePurify, function(v) S.reservePurify = v; saveSettings() end)
        local _, rDeb = row(cSmart, "Team debuffs", nil, 250)
        vDeb = valueLabel(rDeb, "-")
        local _, rDps = row(cSmart, "Team basic DPS")
        vDps = valueLabel(rDps, "-")
        local _, rTtk = row(cSmart, "Pack dies in")
        vTtk = valueLabel(rTtk, "-")
        local _, rInf = row(cSmart, "Skills landing", "Cast, animation not hit yet", 250)
        vInfl = valueLabel(rInf, "-")
        local _, rDec = row(cSmart, "Last decision", nil, 250)
        vDec = valueLabel(rDec, "-", T.text)
        learnedDD = dropdown(cSmart, "Learned damage", "Per champion, from real hits", {
            multi = false,
            items = function()
                local list = {}
                for _, c in ipairs(ourChampions()) do
                    local info = abilityInfo(c)
                    local L = S.learned[c.uid] or {}
                    local meta
                    if not info.has then
                        meta = "no ability"
                    elseif L.dmg then
                        meta = fmtNum(L.dmg) .. (L.land and string.format(" / %.1fs", L.land) or "/cast")
                    else
                        meta = "learning"
                    end
                    local kind = "-"
                    if info.has then
                        kind = info.purify and "purify" or (info.offensive and "dmg" or "support")
                    end
                    list[#list + 1] = { id = c.uid, name = info.name .. "  (" .. (info.class or "class?") .. ", " .. kind .. ", "
                        .. fmtNum(L.rate or 0) .. " dps)", meta = meta }
                end
                return list
            end,
            isSelected = function() return false end,
            onPick = function() end,
            summary = function()
                local n, total = 0, 0
                for _, c in ipairs(ourChampions()) do
                    if abilityInfo(c).has then
                        total = total + 1
                        if S.learned[c.uid] and S.learned[c.uid].dmg then n = n + 1 end
                    end
                end
                return n .. " / " .. total .. " learned"
            end,
            tools = {
                { "Forget all", function() S.learned = {}; saveSettings() end },
                { "Refresh", function() end },
            },
            emptyText = "No champions spawned yet",
        })
    end

    ---------------------------------------------------------------- Raid tab
    do
        local pRaid = addTab("Raid")
        local cRA = section(pRaid, "Auto Raid")
        local _, rRaid = row(cRA, "Auto Raid", "Queue, fight, pick cards, repeat")
        local setRaidSwitch = switch(rRaid, S.autoRaid, function(v)
            S.autoRaid = v
            R.backoffUntil, R.chooseTries = 0, 0
            if not v then stopTween(); setRaid("Off") end
            saveSettings()
            rlog("Auto Raid " .. (v and "ON" or "OFF"))
        end)
        local _, rRS = row(cRA, "Status")
        vRaid = valueLabel(rRS, "Off", T.text)
        local _, rStage = row(cRA, "Stage")
        vStage = valueLabel(rStage, "-")

        local cSetup = section(pRaid, "Run setup")
        local _, rMage = row(cSetup, "Mage packs first", "With 2+ packs, always attack the one with a Mage")
        switch(rMage, S.raidMageFirst, function(v) S.raidMageFirst = v; S.target = nil; saveSettings() end)
        local baseDD = dropdown(cSetup, "Raid", "Today's raids", {
            multi = false,
            items = function()
                local list = { { id = "auto", name = "Auto (first offered)" } }
                for _, p in ipairs(raidPairs()) do list[#list + 1] = { id = p.id, name = p.name } end
                return list
            end,
            isSelected = function(id) return S.raidBase == id end,
            onPick = function(id) S.raidBase = id; saveSettings() end,
            summary = function()
                if S.raidBase == "auto" then return "Auto" end
                return prettify(S.raidBase)
            end,
        })
        local tierDD = dropdown(cSetup, "Tier", "Difficulty", {
            multi = false,
            items = function()
                local list = { { id = "max", name = "Highest unlocked", meta = tierLabel(maxRaidTier()) } }
                for t = 1, maxRaidTier() do list[#list + 1] = { id = tostring(t), name = tierLabel(t) } end
                return list
            end,
            isSelected = function(id) return tostring(S.raidTier) == id end,
            onPick = function(id) S.raidTier = id; saveSettings() end,
            summary = function()
                if S.raidTier == "max" then return "Highest" end
                return tierLabel(tonumber(S.raidTier) or 1)
            end,
        })
        local _, rEnd = row(cSetup, "After a run", nil, 230)
        segmented(rEnd, { { id = "retry", label = "Retry" }, { id = "next", label = "Next tier" }, { id = "lobby", label = "Lobby" } },
            S.raidEnd, function(v) S.raidEnd = v; saveSettings() end, 230)
        local _, rCard = row(cSetup, "Card pick", "Boon vote between stages", 170)
        segmented(rCard, { { id = "first", label = "First" }, { id = "random", label = "Random" } },
            S.cardPick, function(v) S.cardPick = v; saveSettings() end, 170)

        local cRInfo = section(pRaid, "Needs autoexec")
        local _, rAE = row(cRInfo, "Autoexec", "Raids run on another server")
        local vAutoexec = valueLabel(rAE, genv.ACX_AUTOEXEC and "Installed" or "Not detected", genv.ACX_AUTOEXEC and T.ok or T.warn)
        local _, rQ = row(cRInfo, "Queue once now", nil, 150)
        button(rQ, "Start raid", "primary", function()
            if not S.autoRaid then setRaidSwitch(true) end
            R.backoffUntil, R.lastChoose = 0, 0
        end)
    end

    ---------------------------------------------------------------- Stats tab
    do
        local pStats = addTab("Stats")
        tile = tiles(pStats, {
            { "packs", "Packs cleared" }, { "enemies", "Enemies killed" },
            { "raids", "Raids finished", T.accentHi }, { "chests", "Chests opened", T.yellow },
            { "drops", "Drop trips" }, { "keys", "Raid keys" },
            { "session", "Session time" }, { "rate", "Kills / hour", T.ok },
        })
        local cStatInfo = section(pStats, nil)
        local _, rReset = row(cStatInfo, "Totals are saved", "Kept across rejoins and raid teleports", 120)
        button(rReset, "Reset", "danger", function()
            S.stats = { packs = 0, enemies = 0, drops = 0, raids = 0, chests = 0 }
            S.sessionKills, S.startedAt = 0, os.clock()
            saveSettings()
        end)
    end

    ---------------------------------------------------------------- Summon tab
    do
        local pSum = addTab("Summon")
        local cSA = section(pSum, "Auto summon")
        local _, rAS = row(cSA, "Auto summon", "Keeps summoning until a stop rule hits")
        local setAutoSummon = switch(rAS, S.autoSummon == true, function(v)
            S.autoSummon = v
            SM.fails, SM.triedArea = 0, false
            SM.status = v and "Starting" or "Off"
            if v then slog("Auto summon started on " .. bannerName(S.summonBanner)) end
        end)
        SM.onStop = function() setAutoSummon(false, true) end
        local _, rSS = row(cSA, "Status")
        vSumStatus = valueLabel(rSS, "Off")
        local _, rSO = row(cSA, "Summon once", "One pull with the settings below", 110)
        button(rSO, "Summon", "primary", function()
            if SM.busy or S.autoSummon then return end
            task.spawn(function()
                local ok, err = pcall(summonOnce, false)
                if not ok then SM.status = "Error: " .. tostring(err) end
            end)
        end)

        local cBan = section(pSum, "Banner")
        if not (BannerConfig and BannerConfig[S.summonBanner]) then
            for _, id in ipairs(bannerIds()) do
                if bannerOpen(id) then S.summonBanner = id end      -- newest open banner
            end
        end
        dropdown(cBan, "Banner", "Which banner to summon on", {
            multi = false,
            items = function()
                local list = {}
                for _, id in ipairs(bannerIds()) do
                    local cfg = BannerConfig and BannerConfig[id]
                    local open = bannerOpen(id)
                    list[#list + 1] = { id = id, name = bannerName(id),
                        meta = (not open and "locked") or (type(cfg) == "table" and cfg.world and worldName(cfg.world)) or nil }
                end
                return list
            end,
            isSelected = function(id) return S.summonBanner == id end,
            onPick = function(id) S.summonBanner = id; SM.fails, SM.triedArea = 0, false; saveSettings() end,
            summary = function()
                if BannerConfig and BannerConfig[S.summonBanner] then return bannerName(S.summonBanner) end
                return "Pick one"
            end,
            emptyText = "No banners found",
        })
        if S.summonCount == "20" then S.summonCount = "max" end
        local _, rPS = row(cBan, "Pull size", "Max = your biggest size (Raid Merchant upgrades)", 190)
        segmented(rPS, { { id = "1", label = "x1" }, { id = "10", label = "x10" }, { id = "max", label = "Max" } },
            S.summonCount, function(v) S.summonCount = v; SM.cap = nil; saveSettings() end, 190)
        local _, rKG = row(cBan, "Keep gems", "Never spend below this", 124)
        stepper(rKG, function() return S.summonKeep end, function(v) S.summonKeep = v; saveSettings() end, 500, 0, 1000000, "%d")
        dropdown(cBan, "Luck booster", "Used on pulls of x10 or more", {
            multi = false,
            items = function()
                local list = {
                    { id = "none", name = "No booster" },
                    { id = "best", name = "Best I own (Ultra > Super > Luck)" },
                }
                for _, b in ipairs(SM.boosters) do
                    list[#list + 1] = { id = b.id, name = string.format("%s  x%s", b.name, tostring(b.mult)),
                        meta = itemCount(b.id) .. " owned" }
                end
                return list
            end,
            isSelected = function(id) return S.summonBooster == id end,
            onPick = function(id) S.summonBooster = id; saveSettings() end,
            summary = function()
                if S.summonBooster == "none" then return "None" end
                if S.summonBooster == "best" then return "Best owned" end
                return SM.boosterName(S.summonBooster)
            end,
        })
        local _, rBO = row(cBan, "When boosters run out", nil, 170)
        segmented(rBO, { { id = "stop", label = "Stop" }, { id = "go", label = "Go on" } }, S.summonBoosterOut,
            function(v) S.summonBoosterOut = v; saveSettings() end, 170)
        local _, rBOw = row(cBan, "Boosters owned", nil, 220)
        vBoost = valueLabel(rBOw, "-")
        local _, rGm = row(cBan, "Gems")
        vGems = valueLabel(rGm, "-")
        local _, rStor = row(cBan, "Champion storage")
        vStore = valueLabel(rStor, "-")

        local cStop = section(pSum, "Stop when")
        local _, rSR = row(cStop, "Rarity or better", nil, 260)
        segmented(rSR, { { id = "off", label = "Off" }, { id = "Legendary", label = "Legend" }, { id = "Mythic", label = "Mythic" },
            { id = "Secret", label = "Secret" } }, S.summonStop, function(v) S.summonStop = v; saveSettings() end, 260)
        local _, rSSh = row(cStop, "Shiny")
        switch(rSSh, S.summonStopShiny, function(v) S.summonStopShiny = v; saveSettings() end)
        row(cStop, "Out of gems / storage full", "Always stops (never opens the shop)")

        local cCut = section(pSum, "Cutscene")
        local _, rCut = row(cCut, "Skip summon cutscene", "Also when you press Summon in the game")
        switch(rCut, S.skipCutscene, function(v) S.skipCutscene = v; saveSettings() end)

        local cSes = section(pSum, "This session")
        local _, rSN = row(cSes, "Summoned")
        vSumN = valueLabel(rSN, "0")
        local _, rSB = row(cSes, "Best")
        vSumBest = valueLabel(rSB, "-")
        local _, rSRa = row(cSes, "By rarity", nil, 260)
        vSumR = valueLabel(rSRa, "-")
        dLast = select(4, row(cSes, "Last pull", "-"))
        local _, rSLog = row(cSes, "Summon log", "workspace/ACX/summon_log.txt")
        valueLabel(rSLog, "Volt workspace")
    end

    ---------------------------------------------------------------- Bosses tab (chest cooldowns)
    do
        local pBoss = addTab("Bosses")
        local cChest = section(pBoss, "Boss chest cooldowns")
        chestRows = {}
        do
            local cat = bossCatalog()
            if #cat == 0 then
                row(cChest, "No world bosses found", "Game config not loaded - reload the script")
            end
            for _, b in ipairs(cat) do
                local base = worldName(b.world) .. "  -  Lv " .. b.level
                local _, rB, _, dl = row(cChest, b.name, base, 200)
                local v = valueLabel(rB, "unknown", T.faint)
                local bid = b.id
                switch(rB, S.bossPick[bid] == true, function(on)
                    if on then S.bossPick[bid] = true else S.bossPick[bid] = nil end
                    WD.bossGiveUp[bid] = nil
                    S.target = nil
                    saveSettings()
                end)
                chestRows[#chestRows + 1] = { id = b.id, base = base, desc = dl, value = v }
            end
        end
        local cBossOpt = section(pBoss, "Options")
        local _, rBJ = row(cBossOpt, "Boss run")
        vBossJob = valueLabel(rBJ, "-")
        local _, rCN = row(cBossOpt, "Notify when a chest is ready")
        switch(rCN, S.chestNotify, function(v) S.chestNotify = v; saveSettings() end)
        local cBossInfo = section(pBoss, "How it knows")
        row(cBossInfo, "Your chest spawns", "Cooldown starts now (saved per account)")
        row(cBossInfo, "Kill while on cooldown", "Server sends the exact time left")
        row(cBossInfo, "Switch on a boss", "Farm travels + fights it when its chest is ready")
        row(cBossInfo, "Unknown / learning", "Counts as ready - one kill teaches the time")
        local _, rCR = row(cBossInfo, "Forget timers", "Clears this account's saved cooldowns", 110)
        button(rCR, "Reset", "danger", function()
            CT.bosses, CT.notified = {}, {}
            ctSave()
        end)
    end

    ---------------------------------------------------------------- Settings tab
    do
        local pSet = addTab("Settings")
        local cMove = section(pSet, "Movement")
        local _, rMv = row(cMove, "Move mode", nil, 170)
        segmented(rMv, { "Tween", "Teleport" }, S.moveMode, function(v) S.moveMode = v; saveSettings() end, 170)
        local _, rSp = row(cMove, "Tween speed", "Studs per second", 124)
        stepper(rSp, function() return S.tweenSpeed end, function(v) S.tweenSpeed = v; saveSettings() end, 10, 20, 200, "%d")
        local _, rFB = row(cMove, "Flight boost (experimental)", "Pull the team into flight, then warp to the pack")
        switch(rFB, S.flightBoost, function(v) S.flightBoost = v; saveSettings() end)
        local _, rFBL = row(cMove, "Last boost", nil, 260)
        vFB = valueLabel(rFBL, "-")

        local cGen = section(pSet, "General")
        local _, rAfk = row(cGen, "Anti-AFK", "Stops the game's AFK mode / server hop")
        switch(rAfk, S.antiafk, function(v) S.antiafk = v; saveSettings() end)
        local _, rRes = row(cGen, "Resume on rejoin", "Turn Farm back on when the script reloads")
        switch(rRes, S.autoResume, function(v) S.autoResume = v; saveSettings() end)
        local _, rKey = row(cGen, "Hide / show window")
        valueLabel(rKey, "RightShift")
        local _, rLog = row(cGen, "Raid log", "workspace/ACX/raid_log.txt")
        valueLabel(rLog, "Volt workspace")

        local cConf = section(pSet, "Config")
        local function copied(ok)
            notify(ok and "Config copied - paste it above the loadstring" or "No clipboard - saved to workspace/ACX/config_export.lua")
        end
        local _, rEx = row(cConf, "Export config", "Copies getgenv().config = { ... }", 110)
        button(rEx, "Copy", "primary", function() copied(ConfigIO.copy(false)) end)
        local _, rExL = row(cConf, "Export with loadstring", "Config + loadstring, ready to run", 110)
        button(rExL, "Copy", nil, function() copied(ConfigIO.copy(true)) end)
        local _, rCfgIn = row(cConf, "Loaded from config")
        valueLabel(rCfgIn, ConfigIO.applied > 0 and ("yes  (" .. ConfigIO.applied .. " settings)") or "no",
            ConfigIO.applied > 0 and T.ok or T.muted)

        local cDanger = section(pSet, nil)
        local _, rUn = row(cDanger, "Unload script", "Stops everything and closes the window", 110)
        unloadBtn = button(rUn, "Unload", "danger")

        selectTab("Farm")
    end

    ---------------------------------------------------------------- window controls
    local minimized, small = false, false
    bMin.MouseButton1Click:Connect(function()
        minimized = not minimized
        tween(win, { Size = UDim2.fromOffset(WIN_W, minimized and 44 or (small and WIN_H_SMALL or WIN_H)) }, 0.2)
    end)
    bZoom.MouseButton1Click:Connect(function()
        small = not small
        minimized = false
        tween(win, { Size = UDim2.fromOffset(WIN_W, small and WIN_H_SMALL or WIN_H) }, 0.2)
    end)
    do
        local dragging, dragStart, startPos
        titlebar.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging, dragStart, startPos = true, input.Position, win.Position
                input.Changed:Connect(function()
                    if input.UserInputState == Enum.UserInputState.End then dragging = false end
                end)
            end
        end)
        addConn(UserInputService.InputChanged:Connect(function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                local d = input.Position - dragStart
                win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end))
    end
    addConn(UserInputService.InputBegan:Connect(function(input, gp)
        if not gp and input.KeyCode == Enum.KeyCode.RightShift then win.Visible = not win.Visible end
    end))

    local function destroy()
        S.running = false
        S.farm = false
        stopTween()
        pcall(restoreAutoCast)      -- give champions back to the game's auto-cast
        pcall(removeSkipHook)       -- give the game its own summon (with cutscene) back
        saveSettings()
        for _, c in ipairs(S.conns) do pcall(function() c:Disconnect() end) end
        pcall(function() screen:Destroy() end)
        if genv.ACX_FARM and genv.ACX_FARM.Destroy == destroy then genv.ACX_FARM = nil end
        log("Stopped")
    end
    genv.ACX_FARM = { Destroy = destroy, State = S }
    bClose.MouseButton1Click:Connect(destroy)
    unloadBtn.MouseButton1Click:Connect(destroy)

    ---------------------------------------------------------------- loops
    addConn(LP.Idled:Connect(function()
        if S.antiafk then
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end
    end))
    task.spawn(function()
        while S.running do
            task.wait(CFG.AntiAfkEvery)
            if S.running and S.antiafk and isActive() and VIM then
                pcall(function()
                    VIM:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
                    task.wait(0.05)
                    VIM:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
                end)
            end
        end
    end)

    addConn(RunService.Stepped:Connect(function()
        if not (S.running and S.moving) then return end
        local char = LP.Character
        if not char then return end
        for _, p in ipairs(char:GetDescendants()) do
            if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
        end
    end))

    local function fmtTime(sec)
        sec = math.floor(sec)
        return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
    end
    local function fmtDur(sec)
        sec = math.max(0, math.floor(sec))
        if sec >= 3600 then return fmtTime(sec) end
        return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
    end
    local function fmtAgo(sec)
        sec = math.max(0, math.floor(sec))
        if sec < 60 then return sec .. "s" end
        if sec < 3600 then return math.floor(sec / 60) .. "m" end
        return string.format("%dh%02dm", math.floor(sec / 3600), math.floor(sec / 60) % 60)
    end

    local function updateChestRows()
        for _, r in ipairs(chestRows) do
            local st, n = chestState(r.id)
            local b = CT.bosses[r.id]
            if st == "ready" then
                r.value.Text, r.value.TextColor3 = "READY", T.ok
            elseif st == "cooldown" then
                r.value.Text, r.value.TextColor3 = "ready in " .. fmtDur(n), T.warn
            elseif st == "learning" then
                r.value.Text, r.value.TextColor3 = "opened " .. fmtAgo(n) .. " ago", T.muted
            else
                r.value.Text, r.value.TextColor3 = "unknown", T.faint
            end
            if r.desc then
                r.desc.Text = r.base .. ((b and b.cd) and ("  -  cooldown " .. fmtDur(b.cd)) or "")
            end
        end
    end

    -- summon: instant-summon hook for the game's own buttons + auto summon loop
    installSkipHook()
    task.spawn(function()
        while S.running do
            if S.autoSummon and not SM.busy then
                local ok, err = pcall(summonOnce, true)
                if not ok then SM.status = "Error: " .. tostring(err); log("summon error: " .. tostring(err)) end
            end
            task.wait(S.autoSummon and 1.2 or 0.5)
        end
    end)

    -- chest cooldown tracker: events + 1 s tick (notifications, private data fallback)
    bossCatalog()
    do
        local rCd = remote("OverworldBoss_ChestCooldown")
        if rCd then
            addConn(rCd.OnClientEvent:Connect(function(bossId, secs) pcall(ctServer, tostring(bossId), secs) end))
        end
        addConn(CollectionService:GetInstanceAddedSignal("Chest"):Connect(function(inst)
            task.delay(0.6, function() pcall(ctCheckChest, inst) end)
        end))
        local okT, list = pcall(CollectionService.GetTagged, CollectionService, "Chest")
        for _, inst in ipairs(okT and list or {}) do pcall(ctCheckChest, inst) end
        CT.started = true
    end
    task.spawn(function()
        while S.running do
            pcall(ctReadData)
            local now = os.time()
            for id, b in pairs(CT.bosses) do
                if b.readyAt and b.readyAt <= now and b.readyAt >= CT.loadedAt and CT.notified[id] ~= b.readyAt then
                    CT.notified[id] = b.readyAt
                    log("Boss chest ready: " .. id)
                    if S.chestNotify then notify(bossName(id) .. " chest is ready") end
                end
            end
            task.wait(1)
        end
    end)

    task.spawn(function()
        local lastSave, lastLearnRefresh = os.clock(), 0
        while S.running do
            local mode = gamemode()
            vStatus.Text = S.status
            vTarget.Text = S.targetText
            vRaid.Text = S.autoRaid and S.raidStatus or "Off"
            vStage.Text = (mode == "raid") and stageText() or "-"
            if ownsAutoAttack() then
                vAuto.Text = autoAttackOn() and "On" or "Off"
                vAuto.TextColor3 = autoAttackOn() and T.ok or T.muted
            else
                vAuto.Text = "No pass"
            end
            local busy = S.farm or S.autoRaid
            statusDot.BackgroundColor3 = (S.autoRaid and T.accentHi) or (S.farm and T.ok) or T.faint
            statusTop.Text = (S.autoRaid and "Raid") or (S.farm and "Farming") or "Idle"
            statusTop.TextColor3 = busy and T.text or T.muted
            local el = os.clock() - S.startedAt
            tile.packs.Text = tostring(S.stats.packs)
            tile.enemies.Text = tostring(S.stats.enemies)
            tile.raids.Text = tostring(S.stats.raids)
            tile.drops.Text = tostring(S.stats.drops)
            tile.chests.Text = tostring(S.stats.chests)
            tile.keys.Text = tostring(keyCount("challenge_key"))
            tile.session.Text = fmtTime(el)
            tile.rate.Text = el > 60 and tostring(math.floor(S.sessionKills / el * 3600)) or "-"
            vDps.Text = AB.teamDps > 0 and fmtNum(AB.teamDps) or "learning"
            vTtk.Text = AB.ttk and string.format("%.1fs  (%s HP%s)", AB.ttk, fmtNum(AB.packHp),
                (AB.pendDmg or 0) > 0 and (", " .. fmtNum(AB.pendDmg) .. " landing") or "") or "-"
            vDec.Text = AB.decision
            if vInfl then vInfl.Text = AB.inflightText end
            updateChestRows()
            vWorld.Text = (mode == "overworld") and worldName(currentWorld()) or tostring(mode or "-")
            vSumStatus.Text = SM.status
            vSumStatus.TextColor3 = S.autoSummon and T.ok or T.muted
            local bcfg = BannerConfig and BannerConfig[S.summonBanner]
            if type(bcfg) == "table" then
                vGems.Text = string.format("%d  (%d per pull, max x%d)", itemCount(bcfg.pullCurrency),
                    pullCostOf(bcfg, S.summonBanner), SM.maxPulls(bcfg))
            end
            if vBoost then
                local parts = {}
                for _, b in ipairs(SM.boosters) do parts[#parts + 1] = b.short .. " " .. itemCount(b.id) end
                vBoost.Text = table.concat(parts, "   ") .. (SM.boostersUsed > 0 and ("   (used " .. SM.boostersUsed .. ")") or "")
            end
            local room = storageRoom()
            vStore.Text = room and (room .. " free slots") or "-"
            vStore.TextColor3 = (room and room < 10) and T.warn or T.muted
            vSumN.Text = string.format("%d  (%d pulls)", SM.pulled, SM.pulls)
            vSumBest.Text = SM.best and ((SM.best.shiny and "SHINY " or "") .. SM.best.rarity .. "  " .. SM.best.name) or "-"
            vSumR.Text = string.format("R %d  E %d  L %d  M %d  S %d  shiny %d", SM.counts.Rare or 0, SM.counts.Epic or 0,
                SM.counts.Legendary or 0, SM.counts.Mythic or 0, SM.counts.Secret or 0, SM.shiny)
            if dLast then dLast.Text = SM.last end
            if vFB then
                vFB.Text = (FB.n > 0) and string.format("%s   (%d/%d flew, ~%ds saved)", FB.last, FB.flew, FB.n, math.floor(FB.saved)) or "-"
            end
            if WD.job then
                vBossJob.Text, vBossJob.TextColor3 = WD.job.name .. "  (" .. worldName(WD.job.world) .. ")", T.ok
            else
                local n = 0
                for _ in pairs(S.bossPick) do n = n + 1 end
                vBossJob.Text = n == 0 and "no boss switched on" or ("waiting  (" .. n .. " picked)")
                vBossJob.TextColor3 = T.muted
            end
            if (AB.debuffAllies or 0) > 0 then
                local list = {}
                for n in pairs(AB.debuffNames or {}) do list[#list + 1] = n end
                table.sort(list)
                vDeb.Text = AB.debuffAllies .. " allies: " .. table.concat(list, ", ")
                vDeb.TextColor3 = AB.debuffHard and T.bad or T.warn
            else
                vDeb.Text = AB.boss and "none  (boss fight)" or "none"
                vDeb.TextColor3 = T.muted
            end
            if os.clock() - lastLearnRefresh > 2 then
                lastLearnRefresh = os.clock()
                learnedDD.refresh()
            end
            if os.clock() - lastSave > 30 then lastSave = os.clock(); saveSettings() end
            task.wait(0.3)
        end
    end)

    task.spawn(function()
        local tick2 = false
        while S.running do
            local okA, errA = pcall(abilityTick)
            if not okA then log("abilityTick error: " .. tostring(errA)) end
            tick2 = not tick2
            if tick2 and S.autoChest and isActive() and not S.moving then pcall(openChests, false) end
            task.wait(0.5)
        end
    end)

    task.spawn(function()
        local lastMode
        while S.running do
            local mode = gamemode()
            if mode ~= lastMode then
                lastMode = mode
                S.target = nil
                if S.autoRaid then rlog("Gamemode " .. tostring(mode)) end
            end
            local ok, err = pcall(function()
                if S.autoRaid and mode == "raid" then
                    raidRunStep()
                elseif S.autoRaid and mode == "overworld" and raidHubStep() then
                    -- raid queue owns this tick
                elseif SM.hold then
                    setStatus("Summon: going to the banner")
                elseif S.farm and mode == "overworld" and worldStep() then
                    -- travelling between worlds / walking to a boss camp
                elseif S.farm and mode ~= nil then
                    farmStep(mode ~= "overworld")
                end
            end)
            if not ok then
                setStatus("Error: " .. tostring(err))
                log("loop error: " .. tostring(err))
                task.wait(1)
            end
            task.wait(0.2)
        end
    end)

    if S.farm then setStatus("Resumed") else setStatus("Ready") end
    log("ACX Auto Farm v3 loaded (mode " .. tostring(gamemode()) .. "). RightShift = hide/show")
    if S.autoRaid then rlog("Script loaded with Auto Raid ON") end
end
runUI()
