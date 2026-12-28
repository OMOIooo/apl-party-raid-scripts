--[[
    APL Party Raid - versi getgenv (rapi, perilaku sama dengan script inline
    "raid-only-v1 + trade+summon v231" di folder Party Raid Universal)

    Dibuat dari pembacaan read-only script yang jalan, 28 Des 2026.
    BELUM diterapkan ke Pebletz. Tes dulu di 1 akun sebelum save ke semua.

    Kontrol dari luar:
        getgenv().__APLPartyRaid.Stop()
        getgenv().__APLPartyRaid.Config.SummonMinGems = 60000
        print(getgenv().__APLPartyRaid.Status)

    Catatan kesetiaan perilaku:
    - Remote, argumen, angka, interval, dan format log dipertahankan.
    - Tidak ada salvage di script yang jalan, jadi tidak ditambahkan di sini.
    - Filter log "[secret" dipertahankan lewat Log lokal, tanpa menimpa
      print global.
    - Loop lama berhenti saat script di-run ulang (Generation), termasuk
      loop trade yang jedanya panjang.
]]

local G = getgenv()
G.__APLPartyRaid = G.__APLPartyRaid or {}
local S = G.__APLPartyRaid

S.Generation = (S.Generation or 0) + 1
local Generation = S.Generation
S.Enabled = true
S.Status = "starting"
S.Stats = S.Stats or { summons = 0, trades = 0, joins = 0 }
local stats = S.Stats

-- Auto-execute: antrikan loader supaya script jalan lagi sendiri
-- sesudah teleport/rejoin, sebelum game selesai load.
pcall(function()
    local q = queue_on_teleport or queueonteleport
        or (syn and syn.queue_on_teleport)
    if q then
        q('for i=1,10 do local ok,s=pcall(function() return game:HttpGet("https://raw.githubusercontent.com/OMOIooo/apl-party-raid-scripts/main/apl-party-raid-getgenv-v2.lua",true) end) if ok and #s>100 then loadstring(s)() break end task.wait(5) end')
    end
end)

local function Alive()
    return S.Enabled and Generation == S.Generation
end

-- task.wait yang bisa berhenti di tengah untuk jeda panjang.
local function WaitAlive(Seconds)
    local EndAt = os.clock() + Seconds
    while Alive() do
        local Remaining = EndAt - os.clock()
        if Remaining <= 0 then
            return true
        end
        task.wait(math.min(Remaining, 5))
    end
    return false
end

-- ============================================================
-- CONFIG
-- ============================================================
S.Config = S.Config or {}
local Config = S.Config

local Defaults = {
    HostUserId = 8789962606,
    FpsCap = 30,

    TeamCaptureTries = 12,
    TeamCaptureWait = 5,

    -- stayInParty
    RewardDelta = 300,          -- gems naik >= ini = reward
    RewardTimeoutSeconds = 360, -- tanpa reward 6 menit -> leave, join party lain
    StuckLeaveSeconds = 600,    -- tidak fighting + tanpa reward 10m -> leave
    WaitingMembersSeconds = 300,
    WaitingNoRewardSeconds = 300,
    StayFastSeconds = 45,       -- awal stay cek tiap 3 detik
    StayFastWait = 3,
    StayWait = 30,

    -- loop utama
    JoinFailWait = 8,
    NoPartyHopSeconds = 180,
    NoPartyWait = 5,

    -- trade
    TradeSecretInterval = 3990,
    TradeEggGearInterval = 45,
    TradeStepWait = 2,
    TradeAddWait = 0.5,
    GearMinRarity = 7,
    EggItemIds = { "beast_egg", "beastEggs", "egg", "ekey", "mtoken" },

    -- summon
    SummonMinGems = 60000,
    SummonCount = 50,
    SummonBanner = "masksandreapers",
    SummonMode = "normal",
    SummonWait = 1.5,
    SummonBannerEndedWait = 600,
    SummonIdleWait = 30,

    StatusInterval = 300,
}

for Key, Value in pairs(Defaults) do
    if Config[Key] == nil then
        Config[Key] = Value
    end
end
Config.RewardTimeoutSeconds = 360

local HOST = Config.HostUserId

-- ============================================================
-- PERFORMANCE / BLACKSCREEN
-- ============================================================
pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(false) end)
pcall(function() settings().Rendering.QualityLevel = 1 end)
pcall(function() game:GetService("Lighting").GlobalShadows = false end)
pcall(function() if setfpscap then setfpscap(Config.FpsCap) end end)
pcall(function()
    local L = game:GetService("Lighting")
    L.GlobalShadows = false
    for _, v in pairs(L:GetChildren()) do
        if v:IsA("PostEffect") then
            v.Enabled = false
        end
    end
end)
pcall(function() UserSettings():GetService("UserGameSettings").MasterVolume = 0 end)

-- Log lokal dengan filter yang sama seperti script lama.
local function Log(...)
    local First = tostring((...) or "")
    if First:find("%[secret") or First:find("Secret") then
        return
    end
    print(...)
end
Log("[blackscreen] rendering off")

-- ============================================================
-- SERVICES / REMOTES
-- ============================================================
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Rem = RS:WaitForChild("Remotes")
local raid = Rem:WaitForChild("Raid")
local trade = Rem:WaitForChild("Trade")
local tradeEv = Rem:WaitForChild("TradeEv")
local roll = Rem:WaitForChild("Roll")

pcall(function()
    local names = {}
    for _, v in ipairs(Rem:GetChildren()) do
        table.insert(names, v.Name .. ":" .. v.ClassName)
    end
    table.sort(names)
    Log("[remotes] " .. table.concat(names, ","))
end)

-- Debug nama gear: contoh isi gearIndex + modul data gear/item di client.
task.spawn(function()
    task.wait(5)
    pcall(function()
        local d = require(RS.Client.State).Data()
        if type(d.gearIndex) == "table" then
            local shown = 0
            for id, v in pairs(d.gearIndex) do
                if shown < 3 then
                    shown = shown + 1
                    if type(v) == "table" then
                        local fields = {}
                        for k, sub in pairs(v) do
                            table.insert(fields, tostring(k) .. "="
                                .. tostring(sub):sub(1, 40))
                        end
                        table.sort(fields)
                        Log("[gear] " .. tostring(id) .. " {"
                            .. table.concat(fields, ",") .. "}")
                    else
                        Log("[gear] " .. tostring(id) .. "="
                            .. tostring(v):sub(1, 80))
                    end
                end
            end
        end
        local idx = require(RS.Shared.ItemIndex)
        Log("[gear] ItemIndex type=" .. type(idx))
        local function dump(label, v, depth)
            if type(v) ~= "table" then
                Log("[gear] " .. label .. "=" .. tostring(v):sub(1, 120))
                return
            end
            local fields = {}
            for k, sub in pairs(v) do
                table.insert(fields, tostring(k) .. ":" .. type(sub)
                    .. (type(sub) ~= "table"
                        and ("=" .. tostring(sub):sub(1, 40)) or ""))
            end
            table.sort(fields)
            Log("[gear] " .. label .. " {"
                .. table.concat(fields, ","):sub(1, 700) .. "}")
            if depth < 2 then
                for k, sub in pairs(v) do
                    if type(sub) == "table" then
                        dump(label .. "." .. tostring(k), sub, depth + 1)
                    end
                end
            end
        end
        if type(idx) == "table" then
            dump("Rewards.gear", idx.Rewards and idx.Rewards.gear, 1)
            dump("KeysOf.gear", idx.KeysOf and idx.KeysOf.gear, 1)
            local function find(t, path, depth)
                if depth > 5 or type(t) ~= "table" then return end
                for k, v in pairs(t) do
                    if tostring(k) == "eq_ow_shawl" then
                        dump("found " .. path .. ".eq_ow_shawl", v, 1)
                    elseif type(v) == "table" then
                        find(v, path .. "." .. tostring(k), depth + 1)
                    end
                end
            end
            find(idx.Rewards, "Rewards", 1)
            find(idx.KeysOf, "KeysOf", 1)
            find(idx.SlotById, "SlotById", 1)
        end
    end)
end)

local savedTeam = nil
local inParty = false

-- Nama leader untuk log: host dikenal, sisanya dari player di server ini.
local function leaderLabel(p)
    local id = p and p.leaderId
    local name = p and (p.leaderName or p.leader or p.name)
    if id == HOST then
        name = "hoozenprem"
    elseif type(name) ~= "string" or name == "" then
        local plr = nil
        pcall(function() plr = Players:GetPlayerByUserId(tonumber(id)) end)
        name = plr and plr.Name or nil
    end
    if name then
        return name .. "(" .. tostring(id) .. ")"
    end
    return tostring(id)
end

local function ser(r)
    if type(r) ~= "table" then
        return tostring(r)
    end
    return "ok=" .. tostring(r.ok) .. " msg=" .. tostring(r.msg)
end

local function StateData()
    return require(RS.Client.State).Data()
end

-- ============================================================
-- TEAM
-- ============================================================
local function captureTeam()
    local ok, t = pcall(function()
        local d = StateData()
        local team = {}
        if type(d.team) == "table" then
            for i = 1, 4 do
                if d.team[i] and d.team[i] ~= "" then
                    table.insert(team, d.team[i])
                end
            end
        end
        if #team == 0 and type(d.owned) == "table" then
            local ks = {}
            for k, v in pairs(d.owned) do
                local key = nil
                if type(k) == "string" then
                    key = k
                elseif type(v) == "table" then
                    key = v.key or v.name or v.id
                end
                if type(key) == "string" and key ~= "" then
                    table.insert(ks, key)
                end
            end
            table.sort(ks)
            for i = 1, math.min(4, #ks) do
                table.insert(team, ks[i])
            end
        end
        return team
    end)
    if ok and type(t) == "table" and #t > 0 then
        savedTeam = t
        Log("[team] saved=" .. table.concat(t, ","))
    end
end

local function unequip()
    for i = 1, 4 do
        pcall(function() Rem.TeamSlot:FireServer(i, "") end)
    end
    pcall(function() Rem.SetTeam:FireServer({}) end)
end

local function equipBeforeJoin()
    if inParty then
        return true
    end
    local tries = 0
    while not savedTeam and tries < Config.TeamCaptureTries do
        captureTeam()
        if not savedTeam then
            tries = tries + 1
            if not WaitAlive(Config.TeamCaptureWait) then
                return false
            end
        end
    end
    if not savedTeam then
        Log("[team] capture failed, wait data")
        return false
    end
    for i = 1, 4 do
        pcall(function() Rem.TeamSlot:FireServer(i, savedTeam[i] or "") end)
    end
    pcall(function() Rem.SetTeam:FireServer(savedTeam) end)
    task.wait(0.5)
    return true
end

local function partyCount(p)
    if type(p) ~= "table" then
        return 0
    end
    for _, f in ipairs({ "members", "players", "count", "memberCount", "size", "filled", "n" }) do
        local v = p[f]
        if type(v) == "number" then
            return v
        end
        if type(v) == "table" then
            local n = 0
            for _ in pairs(v) do
                n = n + 1
            end
            if n > 0 then
                return n
            end
        end
    end
    return 0
end

-- ============================================================
-- STATUS LOOP
-- ============================================================
task.spawn(function()
    if not WaitAlive(10) then
        return
    end
    while Alive() do
        local ok, p = pcall(function()
            return require(RS.Client.State).Peek()
        end)
        if ok and type(p) == "table" then
            Log("[status]", Players.LocalPlayer.Name, "gems=" .. tostring(p.gems))
        end
        if not WaitAlive(Config.StatusInterval) then
            return
        end
    end
end)

-- ============================================================
-- STAY IN PARTY
-- ============================================================
-- Snapshot inventory untuk log reward raid: item apa yang bertambah.
local function invSnapshot()
    local snap = {}
    local ok, d = pcall(StateData)
    if not ok or type(d) ~= "table" then
        return snap
    end
    for k, v in pairs(d) do
        local key = tostring(k)
        if type(v) == "number" and key ~= "gems" then
            snap[key] = v
        elseif type(v) == "table" then
            local n = 0
            for id, sub in pairs(v) do
                n = n + 1
                local name = tostring(
                    type(sub) == "table" and (sub.name or sub.id or id) or id)
                local count = 1
                if type(sub) == "table" then
                    count = tonumber(sub.count or sub.qty or sub.amount) or 1
                elseif type(sub) == "number" then
                    count = sub
                end
                local subKey = key .. ":" .. name
                snap[subKey] = (snap[subKey] or 0) + count
            end
            snap[key .. "#size"] = n
        end
    end
    return snap
end

local function invDiff(before, after)
    local gained = {}
    for key, count in pairs(after) do
        local delta = count - (before[key] or 0)
        if delta > 0 then
            table.insert(gained, key .. " x" .. delta)
        end
    end
    table.sort(gained)
    return gained
end

local function stayInParty(leaderId, partyId)
    inParty = true
    S.Status = "in party"
    unequip()

    local t0 = os.time()
    local lastReward = t0
    local lastGems = 0
    local lastInv = invSnapshot()

    while Alive() do
        unequip()
        pcall(function() return raid:InvokeServer("vote", leaderId) end)

        local gok, g = pcall(function() return StateData().gems end)
        if gok and type(g) == "number" then
            if lastGems > 0 and g - lastGems >= Config.RewardDelta then
                lastReward = os.time()
                local nowInv = invSnapshot()
                local gained = invDiff(lastInv, nowInv)
                lastInv = nowInv
                Log("[raid] reward gems=" .. g
                    .. " (+" .. (g - lastGems) .. ")"
                    .. (#gained > 0
                        and (" items=" .. table.concat(gained, ",")
                            :gsub("Secret", "secret"))
                        or " items=-"))
            end
            lastGems = g
        end

        local lok, x = pcall(function() return raid:InvokeServer("list") end)
        local state = ""
        local members = 0
        if lok and type(x) == "table" and type(x.parties) == "table" then
            for _, q in ipairs(x.parties) do
                if tostring(q.id) == tostring(partyId) then
                    state = tostring(q.state or q.status or "")
                    members = partyCount(q)
                end
            end
        end

        local now = os.time()
        local fighting = state == "fight" or state == "fighting"
            or state == "started" or state == "reward"

        if now - lastReward >= Config.RewardTimeoutSeconds then
            Log("[raid] no reward 6m leave")
            pcall(function() return raid:InvokeServer("leave") end)
            break
        end

        if not fighting and now - lastReward >= Config.StuckLeaveSeconds then
            Log("[raid] stuck 10m leave")
            pcall(function() return raid:InvokeServer("leave") end)
            break
        end

        if not fighting
            and now - t0 >= Config.WaitingMembersSeconds
            and members >= 1 and members <= 3
            and now - lastReward >= Config.WaitingNoRewardSeconds then
            Log("[raid] waiting members 5m leave")
            pcall(function() return raid:InvokeServer("leave") end)
            break
        end

        local WaitFor = (os.time() - t0 < Config.StayFastSeconds)
            and Config.StayFastWait or Config.StayWait
        if not WaitAlive(WaitFor) then
            break
        end
    end

    inParty = false
    S.Status = "scan party"
end

-- ============================================================
-- TRADE
-- ============================================================
tradeEv.OnClientEvent:Connect(function(ev)
    if not Alive() then
        return
    end
    if type(ev) == "table" and ev.from == HOST then
        pcall(function() trade:InvokeServer("accept", HOST) end)
        Log("[trade] ready accept from host")
    end
end)

local function TradeSequence(Items, LogPrefix)
    -- Items: { {cat=..., id=..., count=...}, ... }
    local ok, res = pcall(function() return trade:InvokeServer("ask", HOST) end)
    Log("[trade] ask " .. (ok and ser(res) or tostring(res)))
    if not WaitAlive(Config.TradeStepWait) then
        return false
    end

    for _, it in ipairs(Items) do
        local ok2, res2 = pcall(function()
            return trade:InvokeServer("add", HOST, it.cat, it.id, it.count)
        end)
        Log("[trade] add " .. it.cat .. " " .. tostring(it.id)
            .. " x" .. tostring(it.count) .. " "
            .. (ok2 and ser(res2) or tostring(res2)))
        if not WaitAlive(Config.TradeAddWait) then
            return false
        end
    end

    local ok3, res3 = pcall(function() return trade:InvokeServer("ready", HOST) end)
    Log("[trade] ready " .. (ok3 and ser(res3) or tostring(res3)))
    if not WaitAlive(Config.TradeStepWait) then
        return false
    end

    -- Script lama: jalur secret lanjut lock+confirm, jalur egg/gear berhenti
    -- setelah ready. Perbedaan itu dipertahankan lewat LogPrefix.
    if LogPrefix == "secret" then
        local ok4, res4 = pcall(function() return trade:InvokeServer("lock", HOST) end)
        Log("[trade] lock " .. (ok4 and ser(res4) or tostring(res4)))
        if not WaitAlive(Config.TradeStepWait) then
            return false
        end
        local ok5, res5 = pcall(function() return trade:InvokeServer("confirm", HOST) end)
        Log("[trade] confirm " .. (ok5 and ser(res5) or tostring(res5)))
    end

    stats.trades = stats.trades + 1
    return true
end

-- Trade item secret
task.spawn(function()
    if not WaitAlive(5) then
        return
    end
    while Alive() do
        local host = Players:GetPlayerByUserId(HOST)
        if host then
            local ok, d = pcall(StateData)
            if ok and type(d) == "table" then
                local found = {}
                local cats = {
                    items = d.items,
                    gear = d.gear,
                    characters = d.characters,
                    pets = d.pets,
                }
                for cat, tbl in pairs(cats) do
                    if type(tbl) == "table" then
                        for id, v in pairs(tbl) do
                            local nm = tostring(
                                type(v) == "table" and (v.name or v.id or id) or id
                            ):lower()
                            if nm:find("secret")
                                and not (type(v) == "table" and (v.locked or v.equipped)) then
                                table.insert(found, {
                                    cat = cat,
                                    id = id,
                                    count = (type(v) == "table" and (v.count or v.qty)) or 1,
                                })
                            end
                        end
                    end
                end

                if #found > 0 then
                    Log("[trade] secret found " .. #found .. " -> host")
                    TradeSequence(found, "secret")
                end
            end
        end
        if not WaitAlive(Config.TradeSecretInterval) then
            return
        end
    end
end)

-- Trade egg + gear rarity >= 7
task.spawn(function()
    if not WaitAlive(5) then
        return
    end
    while Alive() do
        local host = Players:GetPlayerByUserId(HOST)
        if host then
            local ok, d = pcall(StateData)
            if ok and type(d) == "table" then
                local Items = {}
                local EggCount = 0
                local GearCount = 0

                for _, k in ipairs(Config.EggItemIds) do
                    local v = (d.items or {})[k]
                    if v then
                        local n = type(v) == "table"
                            and (v.count or v.amount or v.qty or 1) or v
                        table.insert(Items, { cat = "items", id = k, count = n })
                        EggCount = EggCount + 1
                    end
                end

                for id, v in pairs((d.gear or {}).characters or {}) do
                    local r = type(v) == "table" and (v.rarity or v.r) or nil
                    if type(r) == "number" and r >= Config.GearMinRarity
                        and not v.locked and not v.equipped then
                        table.insert(Items, { cat = "gear", id = id, count = 1 })
                        GearCount = GearCount + 1
                    end
                end

                if #Items > 0 then
                    Log("[trade] host eggs=" .. EggCount .. " gear7=" .. GearCount)
                    TradeSequence(Items, "egggear")
                end
            end
        end
        if not WaitAlive(Config.TradeEggGearInterval) then
            return
        end
    end
end)

-- ============================================================
-- SUMMON
-- ============================================================
task.spawn(function()
    while Alive() do
        local ok, g = pcall(function() return StateData().gems or 0 end)
        g = (ok and type(g) == "number") and g or 0

        if g >= Config.SummonMinGems then
            local okRoll, r = pcall(function()
                return roll:InvokeServer(
                    Config.SummonCount, Config.SummonBanner, Config.SummonMode
                )
            end)
            local okAfter, gemsAfter = pcall(function() return StateData().gems end)
            Log("[summon] x50 " .. (okRoll and ser(r) or tostring(r))
                .. " gems " .. g .. "->"
                .. tostring(okAfter and gemsAfter or nil))

            if okRoll and type(r) == "table" and r.ok then
                stats.summons = stats.summons + 1
            end

            if okRoll and type(r) == "table"
                and tostring(r.msg):find("banner has ended") then
                if not WaitAlive(Config.SummonBannerEndedWait) then
                    return
                end
            else
                if not WaitAlive(Config.SummonWait) then
                    return
                end
            end
        else
            if not WaitAlive(Config.SummonIdleWait) then
                return
            end
        end
    end
end)

-- ============================================================
-- STOP DARI LUAR
-- ============================================================
function S.Stop()
    S.Enabled = false
    S.Generation = (S.Generation or 0) + 1
    S.Status = "stopped"
    Log("[raid-only] stopped")
end

-- ============================================================
-- START + LOOP UTAMA
-- ============================================================
local _tries = 0
while Alive() and not savedTeam and _tries < Config.TeamCaptureTries do
    captureTeam()
    if not savedTeam then
        _tries = _tries + 1
        if not WaitAlive(Config.TeamCaptureWait) then
            break
        end
    end
end
if savedTeam then
    unequip()
end
Log("[raid-only] start", Players.LocalPlayer.Name)
S.Status = "scan party"

local zeroSince = nil

while Alive() do
    local ok, res = pcall(function() return raid:InvokeServer("list") end)
    local parties = {}
    if ok and type(res) == "table" and type(res.parties) == "table" then
        parties = res.parties
    end

    -- Join party open mana pun; party hoozenprem diprioritaskan kalau ada.
    local hostParty = nil
    local anyParty = nil
    local openCount = 0
    local openLeaders = {}
    for _, p in ipairs(parties) do
        openCount = openCount + 1
        local members = partyCount(p)
        local state = tostring(p.state or p.status or "")
        local joinable = members < 4
            and state ~= "fight" and state ~= "fighting"
            and state ~= "started" and state ~= "reward"
            and state ~= "full" and state ~= "closed"
        if p.leaderId == HOST and joinable then
            hostParty = p
        elseif joinable and (not anyParty
            or members > partyCount(anyParty)) then
            anyParty = p
        end
        table.insert(openLeaders, tostring(p.id) .. ":"
            .. leaderLabel(p) .. "(" .. members
            .. "/4," .. tostring(p.state or p.status or "?") .. ")")
    end
    hostParty = hostParty or anyParty

    if hostParty then
        zeroSince = nil
        if equipBeforeJoin() then
            local cnt = partyCount(hostParty)
            local ok2, r2 = pcall(function()
                return raid:InvokeServer("join", hostParty.id)
            end)
            Log("[raid] join party=" .. tostring(hostParty.id)
                .. " members=" .. cnt .. "/4 leader="
                .. leaderLabel(hostParty) .. " "
                .. (ok2 and ser(r2) or tostring(r2)))

            if ok2 and type(r2) == "table" and r2.ok then
                stats.joins = stats.joins + 1
                stayInParty(hostParty.leaderId, hostParty.id)
            else
                if not WaitAlive(Config.JoinFailWait) then
                    break
                end
            end
        else
            if not WaitAlive(Config.NoPartyWait) then
                break
            end
        end
    else
        if openCount == 0 then
            if not zeroSince then
                zeroSince = os.time()
            elseif os.time() - zeroSince > Config.NoPartyHopSeconds then
                Log("[raid] no parties 3m, hop server")
                zeroSince = nil
                pcall(function()
                    game:GetService("TeleportService"):Teleport(
                        game.PlaceId, Players.LocalPlayer
                    )
                end)
                if not WaitAlive(20) then
                    break
                end
            end
        end
        Log("[raid] no joinable party open=" .. openCount
            .. " parties=" .. table.concat(openLeaders, ","))
        if not WaitAlive(Config.NoPartyWait) then
            break
        end
    end
end

S.Status = "stopped"
Log("[raid-only] loop ended generation=" .. tostring(Generation))
