--[[============================================================================
    DKPWarmane - Core.lua
    
    The foundation module. Everything else depends on this.
    
    Responsibilities:
      1. Global addon namespace (DKPWarmane)
      2. SavedVariables database initialization (MyDKP_DB)
      3. Officer rank verification against the guild roster
      4. Anti-spoof sender validation (security gate)
      5. DKP manipulation helpers (award, deduct, history)
      6. Slash command /dkpw
      7. Chat command listener (!dkp)
    
    3.3.5a API Notes:
      - GetGuildRosterInfo(index) returns: name, rank, rankIndex, ...
      - GuildRoster() forces a roster update (async; data arrives on
        GUILD_ROSTER_UPDATE event)
      - No C_Timer, no C_ChatInfo — everything is classic 3.3.5a API
============================================================================]]--

-------------------------------------------------------------------------------
-- 1. GLOBAL NAMESPACE
--    Every module attaches to this table. Avoids polluting _G.
-------------------------------------------------------------------------------
DKPWarmane = DKPWarmane or {}

-- Addon metadata
DKPWarmane.name    = "DKPWarmane"
DKPWarmane.version = "1.0.0"
DKPWarmane.prefix  = "WDKP"   -- 4-char addon message prefix

-- Officer threshold: guild rank index <= this value is considered Officer.
-- Rank 0 = Guild Master, Rank 1 = Officer
DKPWarmane.OFFICER_MAX_RANK = 1

-- Cache of guild roster data, refreshed on GUILD_ROSTER_UPDATE
-- Key = "PlayerName" (no realm), Value = rankIndex (number)
DKPWarmane.rosterCache = {}

-- Flag: has the local player been identified as an officer?
DKPWarmane.isOfficer = false

-- Flag: is the addon fully initialized?
DKPWarmane.initialized = false

-- Flag: Debug logging enabled
DKPWarmane.debugMode = false

PLAYER_NAME = UnitName("player")

-------------------------------------------------------------------------------
-- 2. DEFAULT DATABASE STRUCTURE
--    This is used to fill in any missing keys when MyDKP_DB is first created
-- r when the schema is extended in a future version.
-------------------------------------------------------------------------------
local DB_DEFAULTS = {
    Points = {},           -- ["PlayerName"] = number (current DKP total)
    HistoryLog = {},       -- ordered array of transaction records
    Settings = {
        bossKillDKP    = 15,
        onTimeBonus    = 10,
        raidEndBonus   = 5,
        defaultPrices  = {
            Trinket = 200,
            Tier    = 100,
            Weapon  = 150,
            Other   = 50,
        },
        officerMaxRank = 1,   -- mirrors OFFICER_MAX_RANK, persisted so officers can change it
        rollTimer      = 15,  -- Duration of MS/OS/SR roll phases
        bidTimer       = 10,  -- Duration of auto-award after last bid
        Messages = {
            msgBidStart = "{item} is up for bid! Min bid: {minBid} DKP.",
            msgSRStart = "Please /roll for {item} (Soft Reserve)!",
            msgMSStart = "Please /roll for {item} (Main Spec)!",
            msgOSStart = "Please /roll for {item} (Off Spec)!",
            msgSRClosed = "Soft Reserve rolls CLOSED for {item}!",
            msgMSClosed = "Main Spec rolls CLOSED for {item}!",
            msgOSClosed = "Off Spec rolls CLOSED for {item}!",
            msgCountdown = "You have {timer} seconds to roll!",
            msgWinner = "{winner} has won {item} for {amount}!",
            msgMissingSR = "Missing Soft Reserves: {names}",
        },
        debugMode = false,
        showTradeTimer = true,
        announceTrade = true,
        allowRaidersViewAllDKP = true,
    },
    SoftReserves = {},     -- populated by Import.lua
    BidHistory   = {},     -- populated by Bidding.lua
}

-------------------------------------------------------------------------------
-- 3. DATABASE INITIALIZATION
--    Called once on ADDON_LOADED. Ensures MyDKP_DB exists and has all
--    required fields (non-destructive merge with defaults).
-------------------------------------------------------------------------------

--- Deep-merge defaults into an existing table without overwriting.
-- @param target  The table to merge into (existing SavedVariables).
-- @param source  The default values table.
local function MergeDefaults(target, source)
    for k, v in pairs(source) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then
                target[k] = {}
            end
            MergeDefaults(target[k], v)
        else
            -- Only set if the key is completely absent
            if target[k] == nil then
                target[k] = v
            end
        end
    end
end

--- Initialise the SavedVariables database.
function DKPWarmane:InitDB()
    -- If this is the first load, create the global table
    if not MyDKP_DB then
        MyDKP_DB = {}
    end

    -- Merge in any missing default keys
    MergeDefaults(MyDKP_DB, DB_DEFAULTS)

    -- Force officer rank threshold to 1 (GM=0, Officer=1)
    MyDKP_DB.Settings.officerMaxRank = 1

    -- Sync the runtime officer rank threshold with the persisted setting
    self.OFFICER_MAX_RANK = MyDKP_DB.Settings.officerMaxRank
    self.debugMode = MyDKP_DB.Settings.debugMode or false

    self:DebugPrint("Database initialized. |cff00ff00" .. self:CountPoints() .. "|r players tracked.")
end

function DKPWarmane:CountPoints()
    local n = 0
    for _ in pairs(MyDKP_DB.Points) do
        n = n + 1
    end
    return n
end

--- Determine the optimal network distribution channel (RAID \> PARTY \> GUILD)
-- This bypasses "GUILD" dropping issues on some private servers when grouped natively.
-- @return string  "RAID", "PARTY", or "GUILD"
function DKPWarmane:GetOptimalChannel()
    if GetNumRaidMembers() > 0 then return "RAID" end
    if GetNumPartyMembers() > 0 then return "PARTY" end
    return "GUILD"
end

-------------------------------------------------------------------------------
-- 4. OFFICER VERIFICATION
--    Critical security layer. Every incoming message that would modify data
--    must pass through ValidateSender() first.
-------------------------------------------------------------------------------

--- Refresh the cached guild roster.
--  Called on GUILD_ROSTER_UPDATE. Builds a lookup table: name -> rankIndex.
function DKPWarmane:RefreshRoster()
    wipe(self.rosterCache)

    -- 3.3.5a: GetNumGuildMembers() can return total, online or just total
    local numMembers = GetNumGuildMembers()
    self:DebugPrint("Roster refresh: " .. (numMembers or 0) .. " members found.")

    for i = 1, numMembers do
        -- 3.3.5a signature: name, rank, rankIndex, level, class, zone, note, officernote, online, status, classFileName
        local name, rank, rankIndex = GetGuildRosterInfo(i)
        if name then
            -- Strip realm name if present (some servers append "-Realm")
            local shortName = name:match("^([^%-]+)")
            self.rosterCache[shortName] = rankIndex
        end
    end
end

--- Check if a given player name is an Officer (rank index <= threshold).
-- @param name  Player name (no realm suffix).
-- @return boolean
function DKPWarmane:IsOfficer(name)
    local rankIndex = self.rosterCache[name]
    if rankIndex == nil then
        -- Player not found in cache; cannot verify → deny
        return false
    end
    return rankIndex <= self.OFFICER_MAX_RANK
end

--- Check if the LOCAL player is an officer.
--  Uses GetGuildInfo("player") first (reliable, doesn't need roster data),
--  then falls back to the roster cache.
-- @return boolean
function DKPWarmane:IsLocalPlayerOfficer()
    -- PRIMARY: GetGuildInfo returns guildName, rankName, rankIndex directly
    -- This works even before the roster cache is populated.   
    local guildName, rankName, rankIndex = GetGuildInfo("player")
    if rankIndex then
        self:DebugPrint("GetGuildInfo: rank='" .. (rankName or "?") .. "' index=" .. rankIndex .. " threshold=" .. self.OFFICER_MAX_RANK)
        return rankIndex <= self.OFFICER_MAX_RANK
    end

    -- FALLBACK: Check the roster cache
    local playerName = PLAYER_NAME
    return self:IsOfficer(playerName)
end

--- SECURITY GATE — Validate that a message sender is a guild officer.
--  Must be called before processing any incoming addon message that would
--  modify points, start a bid, or alter history.
-- @param sender  The sender name from the addon message event.
-- @return boolean  true if the sender is a verified officer, false otherwise.
function DKPWarmane:ValidateSender(sender)
    -- Strip realm suffix if present
    local shortName = sender:match("^([^%-]+)")

    if not self:IsOfficer(shortName) then
        -- Silently drop — do NOT print a warning (to avoid spam from malicious actors)
        return false
    end
    return true
end

-------------------------------------------------------------------------------
-- 5. DKP MANIPULATION HELPERS
--    All point changes flow through these functions. They update both the
--    Points table and the HistoryLog.
-------------------------------------------------------------------------------

--- Normalize a player name: first letter uppercase, rest lowercase.
--  WoW character names always follow this format.
-- @param name  Raw player name string.
-- @return string  Normalized name (e.g. "faazy" -> "Faazy").
function DKPWarmane:NormalizeName(name)
    if not name or name == "" then return name end
    name = name:trim()
    return name:sub(1,1):upper() .. name:sub(2):lower()
end

--- Award DKP to a player (positive delta).
-- @param player   Player name.
-- @param amount   Positive number of points to add.
-- @param reason   Human-readable reason string.
-- @param officer  Name of the officer performing the action.
function DKPWarmane:AwardDKP(player, amount, reason, officer)
    if not player or not amount then return end
    player = self:NormalizeName(player)  -- normalize case
    amount = math.abs(amount)  -- ensure positive

    -- Initialise the player entry if they don't exist yet
    if not MyDKP_DB.Points[player] then
        MyDKP_DB.Points[player] = 0
    end

    MyDKP_DB.Points[player] = MyDKP_DB.Points[player] + amount

    -- Record in history
    local finalReason = "" --(reason and reason ~= "") and reason or "Manual Award"
    local entry = {
        player    = player,
        delta     = amount,
        reason    = finalReason,
        officer   = officer or PLAYER_NAME,
        timestamp = time(),
    }
    --self:AddHistory(entry)

    self:Print("|cff00ff00+" .. amount .. "|r DKP to |cffffcc00" .. player .. "|r (" .. finalReason .. ")")

    -- Broadcast to guild (includes history data in the message)
    if self.BroadcastDKPUpdate then
        self:BroadcastDKPUpdate(player, amount, finalReason)
    end

    if self.RefreshAdminUI then self:RefreshAdminUI() end
    if self.RefreshRaiderUI then self:RefreshRaiderUI() end
end

--- Deduct DKP from a player (negative delta).
-- @param player   Player name.
-- @param amount   Positive number of points to subtract.
-- @param reason   Human-readable reason string.
-- @param officer  Name of the officer performing the action.
function DKPWarmane:DeductDKP(player, amount, reason, officer)
    if not player or not amount then return end
    player = self:NormalizeName(player)  -- normalize case
    amount = math.abs(amount)

    if not MyDKP_DB.Points[player] then
        MyDKP_DB.Points[player] = 0
    end

    MyDKP_DB.Points[player] = MyDKP_DB.Points[player] - amount

    local finalReason = ""--(reason and reason ~= "") and reason or "Manual Deduction"
    local entry = {
        player    = player,
        delta     = -amount,
        reason    = finalReason,
        officer   = officer or PLAYER_NAME,
        timestamp = time(),
    }
    --self:AddHistory(entry)

    self:Print("|cffff4444-" .. amount .. "|r DKP from |cffffcc00" .. player .. "|r (" .. finalReason .. ")")

    -- Broadcast to guild (includes history data in the message)
    if self.BroadcastDKPUpdate then
        self:BroadcastDKPUpdate(player, -amount, finalReason)
    end

    if self.RefreshAdminUI then self:RefreshAdminUI() end
    if self.RefreshRaiderUI then self:RefreshRaiderUI() end
end

--- Award DKP to the entire group (raid, party, or all tracked players).
-- @param amount  Points to award each member.
-- @param reason  Reason string.
function DKPWarmane:AwardRaid(amount, reason)
    local officer = PLAYER_NAME
    local names = {}

    -- 3.3.5a: Check raid first, then party, then fall back to all tracked players
    local raidCount = GetNumRaidMembers()
    local partyCount = GetNumPartyMembers()

    if raidCount > 0 then
        -- In a raid group
        for i = 1, raidCount do
            local name = GetRaidRosterInfo(i)
            if name then
                local shortName = name:match("^([^%-]+)")
                table.insert(names, self:NormalizeName(shortName))
            end
        end
        self:Print("|cff00ff00Raid group detected:|r " .. #names .. " members.")

    elseif partyCount > 0 then
        -- In a party (not raid)
        -- GetNumPartyMembers() returns 1-4 (excluding self)
        table.insert(names, self:NormalizeName(officer))  -- include self
        for i = 1, partyCount do
            local name = UnitName("party" .. i)
            if name then
                table.insert(names, self:NormalizeName(name))
            end
        end
        self:Print("|cff00ff00Party detected:|r " .. #names .. " members.")

    else
        -- Not in any group — prevent accidental mass-awards
        self:Print("|cffff4444You are not in a party or raid. Group award cancelled.|r")
        return
    end

    -- Award each member
    local finalReason = (reason and reason ~= "") and reason or "Group Award"
    for _, name in ipairs(names) do
        self:AwardDKP(name, amount, finalReason, officer)
    end

    self:Print("|cff00ff00Group award:|r +" .. amount .. " to " .. #names .. " members (" .. finalReason .. ")")
end

--- Deduct DKP from the entire group (raid, party).
-- @param amount  Points to deduct from each member.
-- @param reason  Reason string.
function DKPWarmane:DeductRaid(amount, reason)
    local officer = PLAYER_NAME
    local names = {}

    -- 3.3.5a: Check raid first, then party
    local raidCount = GetNumRaidMembers()
    local partyCount = GetNumPartyMembers()

    if raidCount > 0 then
        -- In a raid group
        for i = 1, raidCount do
            local name = GetRaidRosterInfo(i)
            if name then
                local shortName = name:match("^([^%-]+)")
                table.insert(names, self:NormalizeName(shortName))
            end
        end
    elseif partyCount > 0 then
        -- In a party (not raid)
        table.insert(names, self:NormalizeName(officer))  -- include self
        for i = 1, partyCount do
            local name = UnitName("party" .. i)
            if name then
                table.insert(names, self:NormalizeName(name))
            end
        end
    else
        self:Print("|cffff4444You are not in a party or raid. Group deduction cancelled.|r")
        return
    end

    -- Deduct each member
    local finalReason = (reason and reason ~= "") and reason or "Group Deduction"
    for _, name in ipairs(names) do
        self:DeductDKP(name, amount, finalReason, officer)
    end

    self:Print("|cffff4444Group deduction:|r -" .. amount .. " from " .. #names .. " members (" .. finalReason .. ")")
end

--- Append a transaction record to the history log.
-- @param entry  Table with keys: player, delta, reason, officer, timestamp.
function DKPWarmane:AddHistory(entry)
    if not entry then return end

    -- Ensure required fields
    entry.timestamp = entry.timestamp or time()
    entry.officer   = entry.officer or PLAYER_NAME

    table.insert(MyDKP_DB.HistoryLog, entry)

    -- Cap history at 500 entries to prevent bloat
    while #MyDKP_DB.HistoryLog > 500 do
        table.remove(MyDKP_DB.HistoryLog, 1)
    end
end

--- Get a player's current DKP total.
-- @param player  Player name.
-- @return number  Current DKP (0 if not tracked).
function DKPWarmane:GetDKP(player)
    return (MyDKP_DB and MyDKP_DB.Points and MyDKP_DB.Points[player]) or 0
end

-------------------------------------------------------------------------------
-- 6. UTILITY / PRINT
-------------------------------------------------------------------------------

--- Addon-branded print to the default chat frame.
-- @param msg  The message string.
function DKPWarmane:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[DKP]|r " .. (msg or ""))
end

--- Debug-only print. Only shows when debugMode is enabled via /dkpw debug.
-- @param msg  The message string.
function DKPWarmane:DebugPrint(msg)
    if not self.debugMode then return end
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[DKP]|r " .. (msg or ""))
end

--- Format a timestamp into a readable date string.
-- @param ts  Unix timestamp.
-- @return string  e.g. "04/07 14:30"
function DKPWarmane:FormatTime(ts)
    if not ts then return "N/A" end
    return date("%m/%d %H:%M", ts)
end

-------------------------------------------------------------------------------
-- 7. SLASH COMMAND  /dkpw
-------------------------------------------------------------------------------

SLASH_DKPWARMANE1 = "/dkpw"
SLASH_DKPWARMANE2 = "/dkp"

SlashCmdList["DKPWARMANE"] = function(input)
    local cmd = (input or ""):trim():lower()

    if cmd == "help" then
        DKPWarmane:Print("Commands:")
        DKPWarmane:Print("  /dkpw          - Toggle main window")
        DKPWarmane:Print("  /dkpw show     - Show main window")
        DKPWarmane:Print("  /dkpw hide     - Hide main window")
        DKPWarmane:Print("  /dkpw check    - Show your current DKP")
        DKPWarmane:Print("  /dkpw status   - Addon status info")
        DKPWarmane:Print("  /dkpw sync     - Request a sync from an officer")
        DKPWarmane:Print("  /dkpw version  - Show version mismatches detected")
        DKPWarmane:Print("  /dkpw debug    - Toggle debug messages")
        return
    end

    if cmd == "debug" then
        if MyDKP_DB and MyDKP_DB.Settings then
            MyDKP_DB.Settings.showDebugWindow = not MyDKP_DB.Settings.showDebugWindow
        end
        if DKPWarmaneDebugFrame then
            if MyDKP_DB.Settings.showDebugWindow then
                DKPWarmaneDebugFrame:Show()
                DKPWarmane:Print("|cff00ff00Debug window opened.|r")
            else
                DKPWarmaneDebugFrame:Hide()
                DKPWarmane:Print("|cffff4444Debug window closed.|r")
            end
        else
            DKPWarmane:Print("|cffff4444Debug module not loaded.|r")
        end
        return
    end

    if cmd == "" then
        DKPWarmane:ToggleMainFrame()
        return
    end

    if cmd == "show" then
        DKPWarmane:ShowMainFrame()
        return
    end

    if cmd == "hide" then
        DKPWarmane:HideMainFrame()
        return
    end

    if cmd == "check" then
        local name = PLAYER_NAME
        local pts  = DKPWarmane:GetDKP(name)
        DKPWarmane:Print("Your DKP: |cff00ff00" .. pts .. "|r")
        return
    end

    if cmd == "status" then
        DKPWarmane:Print("Version: " .. DKPWarmane.version)
        DKPWarmane:Print("Officer: " .. (DKPWarmane.isOfficer and "|cff00ff00Yes|r" or "|cffff4444No|r"))
        DKPWarmane:Print("Players tracked: " .. DKPWarmane:CountPoints())
        DKPWarmane:Print("History entries: " .. #MyDKP_DB.HistoryLog)
        return
    end

    if cmd == "sync" then
        DKPWarmane:Print("Requesting sync from officers...")
        if DKPWarmane.RequestSync then
            DKPWarmane:RequestSync()
        end
        return
    end

    if cmd == "version" then
        DKPWarmane:Print("Local version: |cff00ff00v" .. DKPWarmane.version .. "|r")
        local mismatches = DKPWarmane.versionMismatches or {}
        local count = 0
        for name, ver in pairs(mismatches) do
            DKPWarmane:Print("|cffff4444" .. name .. "|r: v" .. ver)
            count = count + 1
        end
        if count == 0 then
            DKPWarmane:Print("|cff00ff00All detected players are on the same version.|r")
        else
            DKPWarmane:Print("|cffff4444" .. count .. " player(s) with a different version.|r")
        end
        return
    end

    if cmd == "testcomm" then
        local ch = DKPWarmane:GetOptimalChannel()
        DKPWarmane:Print("|cff00FF00[TEST] Sending PING via " .. ch .. " as " .. PLAYER_NAME .. "|r")
        DKPWarmane:SendMsg("COMM_PING", { from = PLAYER_NAME, time = GetTime() }, ch)
        return
    end

    -- Fallback: toggle
    DKPWarmane:ToggleMainFrame()
end

--- Placeholder UI toggle functions (overridden by AdminUI / RaiderUI)
function DKPWarmane:ShowMainFrame()
    if self.mainFrame then
        self.mainFrame:Show()
        if self.RefreshAdminUI then self:RefreshAdminUI() end
        if self.RefreshRaiderUI then self:RefreshRaiderUI() end
    else
        self:Print("UI not yet loaded.")
    end
end

function DKPWarmane:HideMainFrame()
    if self.mainFrame then
        self.mainFrame:Hide()
    end
end

function DKPWarmane:GetAnnounceChannel()
    if GetNumRaidMembers() > 0 then
        return "RAID_WARNING"
    elseif GetNumPartyMembers() > 0 then
        return "PARTY"
    else
        return "GUILD"
    end
end

--- Get a list of players currently in raid/party who lack soft reserves
function DKPWarmane:GetMissingReservers()
    local expected = {}
    local missing = {}
    
    if GetNumRaidMembers() > 0 then
        for i = 1, GetNumRaidMembers() do
            local name = UnitName("raid"..i)
            if name then expected[name] = true end
        end
    elseif GetNumPartyMembers() > 0 then
        for i = 1, GetNumPartyMembers() do
            local name = UnitName("party"..i)
            if name then expected[name] = true end
        end
        local myName = PLAYER_NAME
        if myName then expected[myName] = true end
    end

    local maxReserves = 2
    for p, _ in pairs(expected) do
        local count = 0
        if MyDKP_DB and MyDKP_DB.SoftReserves and MyDKP_DB.SoftReserves[p] then
            for _, res in ipairs(MyDKP_DB.SoftReserves[p]) do
                count = count + (res.count or 1)
            end
        end
        if count < maxReserves then
            table.insert(missing, { name = p, missingCount = maxReserves - count })
        end
    end
    
    return missing
end

function DKPWarmane:ToggleMainFrame()
    if self.mainFrame and self.mainFrame:IsShown() then
        self:HideMainFrame()
    else
        self:ShowMainFrame()
    end
end

-------------------------------------------------------------------------------
-- 8. CHAT COMMAND LISTENER  (!dkp)
--    Officers can type in raid chat or whisper:
--      !dkp PlayerName +100 Boss Kill
--      !dkp PlayerName -50 Late Penalty
--    The addon parses this command and processes the DKP change.
-------------------------------------------------------------------------------

--- Parse a !dkp command string.
-- @param text    The chat message text (e.g. "!dkp Arthas +100 Boss Kill")
-- @param sender  Who sent the message.
function DKPWarmane:ParseChatCommand(text, sender)
    -- Only officers can use chat commands
    if not self:IsOfficer(sender) then return end

    -- Pattern: !dkp <playerName> <+/-amount> <reason...>
    local player, sign, amount, reason = text:match("^!dkp%s+(%S+)%s*([%+%-])(%d+)%s*(.*)")
    if not player then return end

    amount = tonumber(amount)
    if not amount or amount == 0 then return end

    reason = (reason and reason:trim() ~= "") and reason:trim() or "Chat Command"

    if sign == "+" then
        self:AwardDKP(player, amount, reason, sender)
    else
        self:DeductDKP(player, amount, reason, sender)
    end

    -- Broadcast the update to the raid so everyone's copy stays in sync
    if self.BroadcastDKPUpdate then
        self:BroadcastDKPUpdate(player)
    end
end

-------------------------------------------------------------------------------
-- 9. EVENT FRAME & INITIALIZATION
--    A hidden frame that listens to the critical lifecycle events.
-------------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame", "DKPWarmaneEventFrame", UIParent)

eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("GUILD_ROSTER_UPDATE")
eventFrame:RegisterEvent("PLAYER_GUILD_UPDATE")
eventFrame:RegisterEvent("CHAT_MSG_RAID")
eventFrame:RegisterEvent("CHAT_MSG_RAID_LEADER")
eventFrame:RegisterEvent("CHAT_MSG_WHISPER")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")

eventFrame:SetScript("OnEvent", function(self, event, ...)
    -- ADDON_LOADED fires once per addon. We only care about ours.
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == "DKPWarmane" then
            DKPWarmane:InitDB()
            if DKPWarmane.InitDebugUI then
                DKPWarmane:InitDebugUI()
            end
            DKPWarmane:DebugPrint("|cff00ccffWipeOut Loot|r v" .. DKPWarmane.version .. " loaded. Type |cffffcc00/dkpw|r for commands.")
        end

    -- PLAYER_ENTERING_WORLD fires after loading screens.
    -- Good time to request a guild roster update and set up officer status.
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Request fresh guild data (async — results arrive on GUILD_ROSTER_UPDATE)
        if IsInGuild() then
            GuildRoster()
        end

    -- GUILD_ROSTER_UPDATE fires when guild data is available.
    -- Rebuild our roster cache and re-check local officer status.
    elseif event == "GUILD_ROSTER_UPDATE" then
        DKPWarmane:RefreshRoster()

        local wasOfficer = DKPWarmane.isOfficer
        DKPWarmane.isOfficer = DKPWarmane:IsLocalPlayerOfficer()

        -- First time detection — but ONLY initialize if we actually have
        -- guild data. If the roster is empty, skip and retry on the next fire.
        if not DKPWarmane.initialized then
            -- Check that we actually got guild info before committing
            local guildName = GetGuildInfo("player")
            local rosterSize = 0
            for _ in pairs(DKPWarmane.rosterCache) do rosterSize = rosterSize + 1 end

            if not guildName and rosterSize == 0 then
                DKPWarmane:DebugPrint("Guild data not ready yet, will retry...")
                -- Request another roster update
                GuildRoster()
                return
            end

            DKPWarmane.initialized = true
            DKPWarmane:DebugPrint("Initializing. isOfficer=" .. tostring(DKPWarmane.isOfficer) .. " rosterSize=" .. rosterSize)

            if DKPWarmane.isOfficer then
                DKPWarmane:DebugPrint("Mode: |cff00ff00Officer|r — Admin tools enabled.")
                -- Initialize admin UI if the module is loaded
                if DKPWarmane.InitAdminUI then
                    DKPWarmane:InitAdminUI()
                end
                if DKPWarmane.ToggleTradeTimer then
                    DKPWarmane:ToggleTradeTimer()
                end
            else
                DKPWarmane:Print("Mode: |cffffcc00Raider|r — Read-only log & bidding.")
                -- Initialize raider UI if the module is loaded
                if DKPWarmane.InitRaiderUI then
                    DKPWarmane:InitRaiderUI()
                end
            end

            -- Regardless of role, request a sync from officers on login
            -- Also broadcast a version check so mismatches are detected early.
            if DKPWarmane.RequestSync then
                -- Slight delay to let everything settle
                -- 3.3.5a doesn't have C_Timer, so we use a simple OnUpdate approach
                local delayFrame = CreateFrame("Frame")
                local elapsed = 0
                delayFrame:SetScript("OnUpdate", function(self, dt)
                    elapsed = elapsed + dt
                    if elapsed >= 3 then
                        DKPWarmane:RequestSync()
                        if DKPWarmane.BroadcastVersionCheck then
                            DKPWarmane:BroadcastVersionCheck()
                        end
                        self:SetScript("OnUpdate", nil)
                    end
                end)
            end
        end

        -- If officer status changed mid-session, notify
        if DKPWarmane.initialized and wasOfficer ~= DKPWarmane.isOfficer then
            if DKPWarmane.isOfficer then
                DKPWarmane:DebugPrint("Your rank changed — |cff00ff00Officer mode|r enabled.")
            else
                DKPWarmane:DebugPrint("Your rank changed — |cffffcc00Raider mode|r enabled.")
            end
        end

    elseif event == "PLAYER_GUILD_UPDATE" then
        -- Player joined/left a guild; refresh
        if IsInGuild() then
            GuildRoster()
        end

    -- CHAT_MSG_RAID / CHAT_MSG_RAID_LEADER / CHAT_MSG_WHISPER
    -- Listen for !dkp commands from officers.
    elseif event == "CHAT_MSG_RAID" or event == "CHAT_MSG_RAID_LEADER" then
        local msg, sender = ...
        if msg and msg:sub(1, 4):lower() == "!dkp" then
            local shortSender = sender:match("^([^%-]+)")
            DKPWarmane:ParseChatCommand(msg, shortSender)
        end

    elseif event == "CHAT_MSG_WHISPER" then
        local msg, sender = ...
        if msg and msg:sub(1, 4):lower() == "!dkp" then
            local shortSender = sender:match("^([^%-]+)")
            DKPWarmane:ParseChatCommand(msg, shortSender)
        end
    end
end)

-------------------------------------------------------------------------------
-- 10. TOOLTIP HOOKS
--     Show Soft Reserves on item tooltips
-------------------------------------------------------------------------------
local function OnTooltipSetItem(self)
    if not DKPWarmane.initialized or not MyDKP_DB or not MyDKP_DB.SoftReserves then return end

    local name, link = self:GetItem()
    if not link then return end
    
    local itemId = link:match("item:(%d+)")
    if not itemId then return end

    if not DKPWarmane.GetReserversForItem then return end

    local reservers = DKPWarmane:GetReserversForItem(tonumber(itemId))
    if reservers and #reservers > 0 then
        self:AddLine(" ")
        self:AddLine("|cff00ccffSoft Reserved By:|r")
        for _, r in ipairs(reservers) do
            local suffix = r.count and r.count > 1 and (" (x" .. r.count .. ")") or ""
            self:AddLine(" - " .. r.player .. suffix, 1, 1, 1)
        end
        self:Show()
    end
end

if GameTooltip:HasScript("OnTooltipSetItem") then
    GameTooltip:HookScript("OnTooltipSetItem", OnTooltipSetItem)
end
if ItemRefTooltip:HasScript("OnTooltipSetItem") then
    ItemRefTooltip:HookScript("OnTooltipSetItem", OnTooltipSetItem)
end

-------------------------------------------------------------------------------
-- 11. QUICK ROLL HOOK (CTRL + SHIFT + CLICK)
-------------------------------------------------------------------------------
local orig_HandleModifiedItemClick = HandleModifiedItemClick
function HandleModifiedItemClick(link, ...)
    if IsControlKeyDown() and IsShiftKeyDown() and DKPWarmane and DKPWarmane.isOfficer then
        -- Close the manually opened dialogue box if it's there
        if DKPBidStartDialog then DKPBidStartDialog:Hide() end
        -- Instantly start the automated SR/MS/OS flow
        DKPWarmane:StartBid(link, 0, "ROLL")
        return
    end
    
    if orig_HandleModifiedItemClick then
        return orig_HandleModifiedItemClick(link, ...)
    end
end

--[[============================================================================
    END OF Core.lua
    
    Next in load order: Sync.lua
    Sync.lua will:
      - Register the "WDKP" addon message prefix
      - Handle REQ_SYNC / SYNC_POINTS / SYNC_HISTORY / DKP_UPDATE etc.
      - Implement chunked message serialization (254 byte limit)
============================================================================]]--
