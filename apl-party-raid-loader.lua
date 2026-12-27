-- APL Party Raid loader (loadstring + HttpGet)
-- Ganti URL di bawah dengan raw URL file apl-party-raid-getgenv-v2.lua
-- yang sudah kamu upload (GitHub raw / gist raw / server sendiri).
-- URL harus bisa dibuka tanpa login dan isinya teks Lua mentah.

local SCRIPT_URL = "https://raw.githubusercontent.com/OMOIooo/apl-party-raid-scripts/main/apl-party-raid-getgenv-v2.lua"

-- Config opsional: isi sebelum loadstring, dibaca script utama lewat getgenv.
getgenv().__APLPartyRaid = getgenv().__APLPartyRaid or {}
getgenv().__APLPartyRaid.Config = getgenv().__APLPartyRaid.Config or {
    -- HostUserId = 8789962606,
    -- SummonMinGems = 60000,
}

local function LoadOnce()
    local Ok, Source = pcall(function()
        return game:HttpGet(SCRIPT_URL)
    end)
    if not Ok or type(Source) ~= "string" or #Source < 100 then
        warn("[APL loader] HttpGet gagal: " .. tostring(Source))
        return false
    end

    local Fn, Err = loadstring(Source)
    if not Fn then
        warn("[APL loader] loadstring gagal: " .. tostring(Err))
        return false
    end

    local RunOk, RunErr = pcall(Fn)
    if not RunOk then
        warn("[APL loader] script error: " .. tostring(RunErr))
        return false
    end
    return true
end

-- Retry terbatas saat start saja. Jangan panggil HttpGet di dalam loop raid.
for Attempt = 1, 5 do
    if LoadOnce() then
        break
    end
    task.wait(5 * Attempt)
end
