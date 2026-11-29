-- ACX Enemy Roles: read-only list of every overworld enemy with the game's own class / role data
-- (CharacterDefs, CharacterClasses, FormationProfile front / back slot, rank, stats, abilities)
-- plus the components on live enemy entities. Output: workspace/ACX/dump/enemy_roles_<time>.txt

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local function log(s) print("[ACX roles] " .. s) end
if not (writefile and makefolder) then error("[ACX roles] executor has no writefile/makefolder") end
for _, d in ipairs({ "ACX", "ACX/dump" }) do
    pcall(function() if not (isfolder and isfolder(d)) then makefolder(d) end end)
end
local FILE = "ACX/dump/enemy_roles_" .. os.date("%Y%m%d_%H%M%S") .. ".txt"

local L = { "==== ACX ENEMY ROLES ====", "time " .. os.date("%Y-%m-%d %H:%M:%S") .. "  place " .. tostring(game.PlaceId)
    .. "  version " .. tostring(game.PlaceVersion), "" }

local function trunc(s, n)
    s = tostring(s)
    if #s > n then return string.sub(s, 1, n) .. "..." end
    return s
end
local function ser(v)
    local t = typeof(v)
    if v == nil then return "nil" end
    if t == "string" then return string.format("%q", trunc(v, 80)) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "Vector3" then return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) end
    if t == "Instance" then return "<" .. v.ClassName .. ">" .. v.Name end
    if t == "function" then return "function" end
    if t == "table" then return "table" end
    return t
end
local function describe(v, depth, maxDepth, indent, seen)
    if type(v) ~= "table" then L[#L + 1] = indent .. ser(v); return end
    if seen[v] then L[#L + 1] = indent .. "<seen>"; return end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do
        if i > 80 then L[#L + 1] = indent .. "... " .. (#keys - 80) .. " more"; break end
        local val = rawget(v, k)
        if type(val) == "table" and depth < maxDepth then
            L[#L + 1] = indent .. tostring(k) .. " :"
            describe(val, depth + 1, maxDepth, indent .. "    ", seen)
        else
            L[#L + 1] = indent .. tostring(k) .. " : " .. ser(val)
        end
    end
end
local function req(path)
    local cur = ReplicatedStorage
    for part in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(part) end
    if not cur then L[#L + 1] = "!! missing " .. path; return nil end
    local ok, res = pcall(require, cur)
    if not ok then L[#L + 1] = "!! require failed " .. path; return nil end
    return res
end
local function call(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, r = pcall(f, ...)
    if ok then return r end
    return nil
end

local CharacterDefs    = req("Shared.CharacterDefs")
local CharacterClasses = req("Config.CharacterClasses")
local OverworldMode    = req("Config.OverworldMode")
local Formation        = req("Shared.combat.FormationProfile")
local ActionDefs       = req("Shared.ActionDefs")
local world            = req("Shared.ecs.world")
local Components       = req("Shared.Components")

---------------------------------------------------------------- classes
L[#L + 1] = "-- CharacterClasses --"
if CharacterClasses then
    for _, cls in ipairs(CharacterClasses.CHAMPION_ORDER or {}) do
        L[#L + 1] = "  " .. tostring(cls) .. "  teamRole=" .. ser(call(CharacterClasses.getTeamRole, cls))
            .. "  desc=" .. ser(call(CharacterClasses.getDescription, cls))
        local d = call(CharacterClasses.get, cls)
        if type(d) == "table" then describe(d, 0, 2, "      ", {}) end
    end
end
L[#L + 1] = ""

---------------------------------------------------------------- every enemy id (all worlds, camps included)
local ids, idWorld, order = {}, {}, {}
local cfg = ReplicatedStorage:FindFirstChild("Config")
local wf = cfg and cfg:FindFirstChild("OverworldMode")
wf = wf and wf:FindFirstChild("Worlds")
local function add(id, w)
    if type(id) == "string" and not ids[id] then ids[id] = true; idWorld[id] = w; order[#order + 1] = id end
end
if wf and OverworldMode then
    for _, m in ipairs(wf:GetChildren()) do
        local list = call(OverworldMode.getWorldEnemyIds, m.Name)
        if type(list) == "table" then
            for k, v in pairs(list) do add((type(v) == "string" and v) or (type(k) == "string" and k) or nil, m.Name) end
        end
        local camps = call(OverworldMode.getCamps, m.Name)
        if type(camps) == "table" then
            for _, camp in pairs(camps) do
                if type(camp) == "table" then
                    add(camp.bossCharacterId, m.Name)
                    if type(camp.pack) == "table" and type(camp.pack.characterIds) == "table" then
                        for _, cid in ipairs(camp.pack.characterIds) do add(cid, m.Name) end
                    end
                end
            end
        end
    end
end

-- compact numbers from stat-looking sub tables
local function statText(def)
    local parts = {}
    for _, key in ipairs({ "stats", "baseStats", "statMults", "statMult", "multipliers" }) do
        local t = def[key]
        if type(t) == "table" then
            local ks = {}
            for k, v in pairs(t) do if type(v) == "number" then ks[#ks + 1] = k end end
            table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
            for _, k in ipairs(ks) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(t[k]) end
        end
    end
    return table.concat(parts, " ")
end
local function actionText(def)
    local parts = {}
    if type(def.actions) == "table" and ActionDefs then
        for _, aid in pairs(def.actions) do
            local a = call(ActionDefs.get, aid)
            local off = call(ActionDefs.isOffensive, aid)
            parts[#parts + 1] = tostring(aid) .. "(" .. tostring(type(a) == "table" and a.actionType or "?")
                .. (off == false and ",support" or "") .. ")"
        end
    end
    return table.concat(parts, " ")
end

L[#L + 1] = "-- enemies: id | world | name | class | teamRole | rank | front slot | boss | stats | actions --"
local shownFull = 0
for _, id in ipairs(order) do
    local def = CharacterDefs and call(CharacterDefs.get, id)
    if type(def) == "table" then
        local cls = def.class or def.characterClass or def.role
        L[#L + 1] = table.concat({
            id, tostring(idWorld[id]), tostring(def.displayName),
            "class=" .. tostring(cls),
            "teamRole=" .. tostring(cls and CharacterClasses and call(CharacterClasses.getTeamRole, cls)),
            "rank=" .. tostring(def.rank or def.enemyRank),
            "front=" .. tostring(Formation and call(Formation.characterUsesFrontSlot, id)),
            "boss=" .. tostring(call(CharacterDefs.isBoss, id)),
            statText(def), actionText(def),
        }, " | ")
    else
        L[#L + 1] = id .. " | (no def)"
    end
end
L[#L + 1] = ""

-- full definition of the first few enemies, to see every field the game keeps
for _, id in ipairs(order) do
    if shownFull >= 3 then break end
    local def = CharacterDefs and call(CharacterDefs.get, id)
    if type(def) == "table" then
        shownFull = shownFull + 1
        L[#L + 1] = "-- full def: " .. id .. " --"
        describe(def, 0, 3, "  ", {})
        L[#L + 1] = ""
    end
end

---------------------------------------------------------------- live enemies: components (once per character id)
L[#L + 1] = "-- live enemy entities: components --"
if world and Components and Components.Character then
    local names = {}
    for k, v in pairs(Components) do if type(v) == "number" then names[v] = k end end
    local seenId, n = {}, 0
    pcall(function()
        for e, cid in world:query(Components.Character) do
            cid = tostring(cid)
            if ids[cid] and not seenId[cid] and n < 25 then
                seenId[cid], n = true, n + 1
                local list = {}
                for comp, name in pairs(names) do
                    local okH, has = pcall(world.has, world, e, comp)
                    if okH and has then
                        local okG, val = pcall(world.get, world, e, comp)
                        local txt = name
                        if okG and val ~= nil and type(val) ~= "table" then txt = name .. "=" .. trunc(ser(val), 30) end
                        list[#list + 1] = txt
                    end
                end
                table.sort(list)
                L[#L + 1] = "  " .. cid .. " : " .. table.concat(list, ", ")
            end
        end
    end)
    if n == 0 then L[#L + 1] = "  (no enemies streamed in - stand near enemies and run again)" end
end

local ok, err = pcall(writefile, FILE, table.concat(L, "\n"))
log((ok and "wrote " or "FAILED ") .. FILE .. (ok and "" or (": " .. tostring(err))))
pcall(function()
    StarterGui:SetCore("SendNotification", { Title = "ACX Enemy Roles", Text = ok and ("Saved " .. FILE) or "Write failed", Duration = 6 })
end)
