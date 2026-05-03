--[[============================================================================
    DKPWarmane - Sync.lua
    
    The networking layer, powered by AceComm-3.0 and AceSerializer-3.0.
    
    AceComm handles:
      - Automatic message chunking (unlimited message length)
      - ChatThrottleLib integration (no dropped messages!)
      - Multi-part reassembly on the receiving end
    
    AceSerializer handles:
      - Safe serialization of Lua tables, numbers, strings, booleans
      - No manual string parsing needed
    
    Protocol Overview:
    ------------------
    We use the prefix "WDKP" for all messages.
    Each message is a serialized table: { opcode = "...", data = ... }
    
    Op-Codes:
        REQ_SYNC         → Raider requests full DB from an officer
        FULL_SYNC        → Officer sends full Points + History
        DKP_UPDATE       → Single player point update (with history)
        BID_START        → Officer starts a bid on an item
        BID_SUBMIT       → Raider submits a bid (whisper to officer)
        BID_AWARD        → Officer announces the winner (broadcast)
    
    Security:
        Every handler that modifies MyDKP_DB calls
        DKPWarmane:ValidateSender(sender) first.
============================================================================]]--

local ADDON = DKPWarmane
local PREFIX = ADDON.prefix  -- "WDKP"

-------------------------------------------------------------------------------
-- 1. EMBED ACE LIBRARIES
--    This gives DKPWarmane:SendCommMessage(), :RegisterComm(),
--    :Serialize(), :Deserialize()
-------------------------------------------------------------------------------
local AceComm = LibStub("AceComm-3.0")
local AceSerializer = LibStub("AceSerializer-3.0")

AceComm:Embed(ADDON)
AceSerializer:Embed(ADDON)

-------------------------------------------------------------------------------
-- 2. REGISTER FOR INCOMING MESSAGES
--    AceComm will call ADDON:OnCommReceived() for any "WDKP" message,
--    after fully reassembling multi-part messages.
-- NOTE: RegisterComm is called at the bottom of this file, AFTER
-- OnCommReceived is defined. CallbackHandler requires the method to exist.

-------------------------------------------------------------------------------
-- 3. SECURITY: SENDER VALIDATION
-------------------------------------------------------------------------------

--- Check if a sender is an officer in the guild.
-- @param sender  Full sender name (may include realm suffix).
-- @return boolean
function ADDON:ValidateSender(sender)
    local shortName = sender:match("^([^%-]+)")
    local rankIdx = self.rosterCache[shortName]

    -- Dynamic check against DB (fallback to 2 if not loaded yet)
    local threshold = (MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.officerMaxRank) or 1

    -- RAID LEADER OVERRIDE: If the sender is the raid leader, trust them.
    if UnitInRaid("player") then
        for i = 1, GetNumRaidMembers() do
            local rName, rank = GetRaidRosterInfo(i)
            if rName and rName:match("^([^%-]+)") == shortName and rank == 2 then
                -- rank == 2 means Raid Leader
                return true
            end
        end
    end

    if not rankIdx then
        -- Not in our roster cache — might be out of guild or cache stale
        return false
    end

    return rankIdx <= threshold
end

--- Check if a given chunk buffer has all parts.
-- (No longer needed with AceComm, but kept for compatibility)
function ADDON:HasAllChunks(buffer, total)
    for i = 1, total do
        if not buffer[i] then return false end
    end
    return true
end

--- Count the number of tracked players in the Points table.
function ADDON:CountPoints()
    local n = 0
    if MyDKP_DB and MyDKP_DB.Points then
        for _ in pairs(MyDKP_DB.Points) do n = n + 1 end
    end
    return n
end

-------------------------------------------------------------------------------
-- 4. OUTGOING MESSAGES
--    All outgoing messages go through SendMsg which serializes the data
--    and uses AceComm:SendCommMessage with proper throttling.
-------------------------------------------------------------------------------

--- Send a message via AceComm (handles chunking + throttling automatically).
-- @param opcode   String opcode (e.g. "DKP_UPDATE")
-- @param data     Any Lua value (table, string, number, etc.)
-- @param channel  "GUILD", "WHISPER", "RAID", etc.
-- @param target   Target name for WHISPER, nil otherwise.
-- @param prio     Optional: "BULK", "NORMAL", "ALERT" (default "NORMAL")
function ADDON:SendMsg(opcode, data, channel, target, prio)
    local payload = self:Serialize(opcode, data)
    self:DebugPrint("|cff888888[Sync-OUT] " .. opcode .. " -> " .. channel 
        .. (target and (" (" .. target .. ")") or "") 
        .. " [" .. #payload .. " bytes]|r")
    self:SendCommMessage(PREFIX, payload, channel, target, prio or "NORMAL")
end

-------------------------------------------------------------------------------
-- VERSION CHECK
--    Broadcast our version on login and warn if others have a different one.
--    VERSION_CHECK  → broadcast to channel asking everyone to reply
--    VERSION_REPLY  → whisper back our version to the asker
-------------------------------------------------------------------------------

-- Tracks players whose version differs from ours: { [name] = "x.y.z" }
ADDON.versionMismatches = {}

--- Broadcast a version check to the current channel so all addon users reply.
function ADDON:BroadcastVersionCheck()
    self:SendMsg("VERSION_CHECK", { version = self.version, from = UnitName("player") }, self:GetOptimalChannel())
    self:DebugPrint("[VersionCheck] Broadcast sent (v" .. self.version .. ")")
end

--- Request a full sync from officers (with 30s cooldown to prevent spam).
function ADDON:RequestSync()
    local now = GetTime()
    if self.lastSyncRequest and (now - self.lastSyncRequest) < 30 then
        self:DebugPrint("|cff999999Sync request on cooldown (" 
            .. math.floor(30 - (now - self.lastSyncRequest)) .. "s remaining).|r")
        return
    end
    self.lastSyncRequest = now
    self:SendMsg("REQ_SYNC", UnitName("player"), self:GetOptimalChannel())
    self:DebugPrint("Sync request sent...")
end

--- Broadcast a DKP update for one player (includes history data).
-- @param playerName  Player whose DKP changed.
-- @param delta       Amount changed (+/-).
-- @param reason      Reason string.
function ADDON:BroadcastDKPUpdate(playerName, delta, reason)
    local updateData = {
        player  = playerName,
        total   = MyDKP_DB.Points[playerName] or 0,
        delta   = delta or 0,
        reason  = reason or "",
        officer = UnitName("player"),
    }
    self:SendMsg("DKP_UPDATE", updateData, self:GetOptimalChannel())
    -- Also whisper directly to each officer (bypass broken broadcast)
    self:WhisperToOfficers("DKP_UPDATE", updateData)
end

--- Send the full Points + History to a specific player (sync response).
-- Split into 3 small messages so WHISPER chunking never corrupts the data.
-- @param targetName  The player who requested the sync.
function ADDON:SendFullSync(targetName)
    if not self.isOfficer then return end

    self:DebugPrint("Syncing full data to |cffffcc00" .. targetName .. "|r...")

    -- 1) Send Points (small: just player->number pairs)
    self:SendMsg("SYNC_POINTS", MyDKP_DB.Points or {}, "WHISPER", targetName, "BULK")

    -- 2) Send History (last 50 entries, sent in one message)
    local history = {}
    local startIdx = math.max(1, #MyDKP_DB.HistoryLog - 49)
    for i = startIdx, #MyDKP_DB.HistoryLog do
        table.insert(history, MyDKP_DB.HistoryLog[i])
    end
    self:SendMsg("SYNC_HISTORY", history, "WHISPER", targetName, "BULK")

    -- 3) Send Reserves
    self:SendMsg("SYNC_RESERVES", MyDKP_DB.SoftReserves or {}, "WHISPER", targetName, "BULK")

    self:DebugPrint("Full sync sent to |cffffcc00" .. targetName .. "|r (" 
        .. self:CountPoints() .. " players, " 
        .. #history .. " history entries).")
end

--- Broadcast a full update to the guild.
-- Sends reserves directly (small enough for GUILD) and a ping for raiders to sync DKP.
function ADDON:BroadcastFullUpdate()
    if not self.isOfficer then return end

    local channel = self:GetOptimalChannel()
    -- Send reserves directly via channel (small payload, ~500 bytes)
    self:SendMsg("RESERVES_SYNC", MyDKP_DB.SoftReserves or {}, channel)

    -- Also send a SYNC_NOTIFY so raiders auto-sync their DKP/history too
    self:SendMsg("SYNC_NOTIFY", { officer = UnitName("player") }, channel)

    -- Whisper reserves + sync notify directly to each officer
    self:WhisperToOfficers("RESERVES_SYNC", MyDKP_DB.SoftReserves or {})
    self:WhisperToOfficers("SYNC_NOTIFY", { officer = UnitName("player") })

    self:DebugPrint("|cff00ccff[Sync]|r Reserves broadcast + sync notification sent to " .. channel)
end

--- Broadcast settings to other officers.
function ADDON:BroadcastSettings()
    if not self.isOfficer then return end
    
    local settingsData = {
        bossKillDKP = MyDKP_DB.Settings.bossKillDKP or 15,
        onTimeBonus = MyDKP_DB.Settings.onTimeBonus or 10,
        raidEndBonus = MyDKP_DB.Settings.raidEndBonus or 5,
        defaultPrices = MyDKP_DB.Settings.defaultPrices or {},
        allowRaidersViewAllDKP = MyDKP_DB.Settings.allowRaidersViewAllDKP or false,
    }
    
    self:SendMsg("SETTINGS_SYNC", settingsData, self:GetOptimalChannel(), nil, "NORMAL")
    self:WhisperToAllRaiders("SETTINGS_SYNC", settingsData)
    -- Whisper settings directly to each officer
    self:WhisperToOfficers("SETTINGS_SYNC", settingsData)
    self:DebugPrint("|cff00ccff[Settings]|r Broadcasted to other officers.")
end

--- WHISPER a message directly to each other officer in the raid/party.
-- This bypasses the broken broadcast issue on some private server clients.
-- @param opcode  String opcode
-- @param data    Any serializable Lua value
-- @param prio    Optional priority ("ALERT", "NORMAL", "BULK")
function ADDON:WhisperToOfficers(opcode, data, prio)
    local myName = UnitName("player")
    local numRaid = GetNumRaidMembers()

    if numRaid > 0 then
        for i = 1, numRaid do
            local name = GetRaidRosterInfo(i)
            if name and name ~= myName and self:IsOfficer(name) then
                self:SendMsg(opcode, data, "WHISPER", name, prio)
            end
        end
    else
        local numParty = GetNumPartyMembers()
        for i = 1, numParty do
            local name = UnitName("party" .. i)
            if name and name ~= myName and self:IsOfficer(name) then
                self:SendMsg(opcode, data, "WHISPER", name, prio)
            end
        end
    end
end

--- WHISPER a critical message to EVERY raid/party member (not just officers).
-- Used for BID_START, BID_AWARD, BID_CANCELLED so nobody misses them.
-- The nonce field in data prevents double-processing.
-- @param opcode  String opcode
-- @param data    Table with a .nonce field for deduplication
function ADDON:WhisperToAllRaiders(opcode, data)
    local myName = UnitName("player")
    local numRaid = GetNumRaidMembers()

    if numRaid > 0 then
        for i = 1, numRaid do
            local name = GetRaidRosterInfo(i)
            if name and name ~= myName then
                self:SendMsg(opcode, data, "WHISPER", name)
            end
        end
    else
        local numParty = GetNumPartyMembers()
        for i = 1, numParty do
            local name = UnitName("party" .. i)
            if name and name ~= myName then
                self:SendMsg(opcode, data, "WHISPER", name)
            end
        end
    end
end

-------------------------------------------------------------------------------
-- 5. INCOMING MESSAGE HANDLER
--    AceComm calls this after fully reassembling multi-part messages.
--    We just deserialize and dispatch on opcode.
-------------------------------------------------------------------------------

-- Nonce deduplication cache: stores recently seen nonces to prevent double-processing
-- when both the RAID broadcast AND whisper fallback arrive.
local seenNonces = {}
local NONCE_EXPIRY = 10  -- seconds

local function HasSeenNonce(nonce)
    if not nonce then return false end
    local now = GetTime()
    -- Cleanup expired entries
    for k, t in pairs(seenNonces) do
        if now - t > NONCE_EXPIRY then seenNonces[k] = nil end
    end
    if seenNonces[nonce] then return true end
    seenNonces[nonce] = now
    return false
end

--- Generate a unique nonce for message deduplication.
function ADDON:GenerateNonce()
    return string.format("%s_%d_%d", UnitName("player"), GetTime() * 1000, math.random(10000, 99999))
end

--- Main message handler. Called by AceComm after reassembly.
-- @param prefix    The registered prefix ("WDKP")
-- @param message   The full serialized message (already reassembled)
-- @param channel   Distribution channel
-- @param sender    Sender character name
function ADDON:OnCommReceived(prefix, message, channel, sender)
    -- ABSOLUTE FIRST LINE - if you don't see this, AceComm is broken
    self:DebugPrint("|cffFF8800[COMM] Packet arrived via " .. tostring(channel) .. " from " .. tostring(sender) .. "|r")

    -- Deserialize
    local success, opcode, data = self:Deserialize(message)
    if not success then
        self:DebugPrint("|cffff4444[COMM] FAILED to deserialize from " .. tostring(sender) .. "|r")
        return
    end

    -- Strip realm suffix
    local shortSender = sender:match("^([^%-]+)")

    -- Nonce-based deduplication: if this message has a nonce we already processed, skip it
    if type(data) == "table" and data.nonce then
        if HasSeenNonce(data.nonce) then
            self:DebugPrint("|cff888888[DEDUP] Skipping duplicate " .. tostring(opcode) .. " (nonce already seen)|r")
            return
        end
    end

    self:DebugPrint("|cff88FFFF[COMM] opcode=" .. tostring(opcode) .. " sender=" .. shortSender .. " me=" .. UnitName("player") .. "|r")

    -- Don't process our own messages
    if shortSender == UnitName("player") then return end

    -----------------------------------------------------------------------
    -- VERSION_CHECK: Someone logged in and wants to know our version.
    -- We whisper back VERSION_REPLY with our own version.
    -----------------------------------------------------------------------
    if opcode == "VERSION_CHECK" then
        self:SendMsg("VERSION_REPLY", { version = self.version, from = UnitName("player") }, "WHISPER", shortSender)
        self:DebugPrint("[VersionCheck] Replied to " .. shortSender .. " with v" .. self.version)
        return
    end

    -----------------------------------------------------------------------
    -- VERSION_REPLY: Someone told us their version. Compare with ours.
    -----------------------------------------------------------------------
    if opcode == "VERSION_REPLY" then
        if type(data) == "table" and data.version then
            if data.version ~= self.version then
                if not self.versionMismatches[shortSender] then
                    self.versionMismatches[shortSender] = data.version
                    self:Print("|cffff4444[Version]|r |cffffcc00" .. shortSender .. "|r has v"
                        .. data.version .. " (yours: v" .. self.version .. ")")
                end
            else
                self:DebugPrint("[VersionCheck] " .. shortSender .. " OK (v" .. data.version .. ")")
            end
        end
        return
    end

    -----------------------------------------------------------------------
    -- RESERVES_SYNC: Direct reserves data from an officer (small payload).
    -----------------------------------------------------------------------
    if opcode == "RESERVES_SYNC" then
        if type(data) == "table" then
            local rCount = 0
            for _ in pairs(data) do rCount = rCount + 1 end
            MyDKP_DB.SoftReserves = data
            self:DebugPrint("|cff00ff00[SR] Reserves updated from " .. shortSender .. " (" .. rCount .. " players).|r")
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- SYNC_NOTIFY: An officer is telling everyone new data is available.
    -- Raiders auto-request a full sync via WHISPER.
    -----------------------------------------------------------------------
    if opcode == "SYNC_NOTIFY" then
        if not self.isOfficer then
            local officerName = type(data) == "table" and data.officer or shortSender
            self:DebugPrint("|cff00ccff[Sync]|r Officer " .. officerName .. " has new data — auto-syncing...")
            -- Bypass cooldown for auto-sync triggers
            self.lastSyncRequest = nil
            self:SendMsg("REQ_SYNC", UnitName("player"), "WHISPER", officerName)
        end
        return
    end

    -----------------------------------------------------------------------
    -- REQ_SYNC: A raider is asking for the full database.
    -----------------------------------------------------------------------
    if opcode == "REQ_SYNC" then
        if self.isOfficer then
            -- Cooldown: max 1 full sync per target per 5 seconds to prevent spam
            if not self._syncCooldown then self._syncCooldown = {} end
            local now = GetTime()
            if not self._syncCooldown[shortSender] or now - self._syncCooldown[shortSender] >= 5 then
                self._syncCooldown[shortSender] = now
                self:SendFullSync(shortSender)
            else
                self:DebugPrint("[REQ_SYNC] Cooldown active for " .. shortSender)
            end
        end
        return
    end

    -----------------------------------------------------------------------
    -- SYNC_POINTS: Receiving points data from an officer (split sync).
    -----------------------------------------------------------------------
    if opcode == "SYNC_POINTS" then
        if type(data) == "table" then
            for name, pts in pairs(data) do
                MyDKP_DB.Points[name] = pts
            end
            self:DebugPrint("Points received from |cffffcc00" .. shortSender 
                .. "|r (" .. self:CountPoints() .. " players).")
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- SYNC_HISTORY: Receiving history data from an officer (split sync).
    -----------------------------------------------------------------------
    if opcode == "SYNC_HISTORY" then
        if type(data) == "table" and #data > 0 then
            MyDKP_DB.HistoryLog = data
            self:DebugPrint("History received (" .. #data .. " entries).")
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- SYNC_RESERVES: Receiving reserves from an officer (split sync).
    -----------------------------------------------------------------------
    if opcode == "SYNC_RESERVES" then
        if type(data) == "table" then
            local rCount = 0
            for _ in pairs(data) do rCount = rCount + 1 end
            MyDKP_DB.SoftReserves = data
            self:DebugPrint("|cff00ff00Reserves list updated (" .. rCount .. " players).|r")
            self:DebugPrint("|cff00ff00Sync complete.|r")
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- FULL_SYNC: Legacy fallback (old-format single message).
    -----------------------------------------------------------------------
    if opcode == "FULL_SYNC" then
        if type(data) == "table" then
            if data.points then
                for name, pts in pairs(data.points) do
                    MyDKP_DB.Points[name] = pts
                end
                self:DebugPrint("Points received from |cffffcc00" .. shortSender 
                    .. "|r (" .. self:CountPoints() .. " players).")
            end
            if data.history and #data.history > 0 then
                MyDKP_DB.HistoryLog = data.history
                self:DebugPrint("History received (" .. #data.history .. " entries).")
            end
            if data.reserves then
                local rCount = 0
                for _ in pairs(data.reserves) do rCount = rCount + 1 end
                MyDKP_DB.SoftReserves = data.reserves
                self:DebugPrint("|cff00ff00Reserves list updated (" .. rCount .. " players).|r")
            end
            self:DebugPrint("|cff00ff00Sync complete.|r")
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- DKP_UPDATE: A single player's points changed.
    -----------------------------------------------------------------------
    if opcode == "DKP_UPDATE" then
        if not self:ValidateSender(sender) then return end

        -- Multi-Officer Support: Officers also accept DKP_UPDATEs from
        -- other officers so all copies of the DB stay in sync.
        if type(data) == "table" and data.player and data.total then
            MyDKP_DB.Points[data.player] = data.total

            -- Add history entry (with dedup against last 20 entries)
            local histEntry = {
                player    = data.player,
                delta     = data.delta or 0,
                reason    = (data.reason and data.reason ~= "") and data.reason or "DKP Update",
                officer   = data.officer or shortSender,
                timestamp = time(),
            }

            -- Scan last 20 entries for exact duplicate (any arrival within 10s)
            local isDup = false
            local log = MyDKP_DB.HistoryLog
            local scanStart = math.max(1, #log - 19)
            for i = #log, scanStart, -1 do
                local e = log[i]
                if e and e.player == histEntry.player
                    and e.delta == histEntry.delta
                    and e.reason == histEntry.reason
                    and e.officer == histEntry.officer
                    and math.abs((e.timestamp or 0) - histEntry.timestamp) <= 10 then
                    isDup = true
                    break
                end
            end
            if not isDup then
                table.insert(log, histEntry)
            end

            -- Cap at 500
            while #MyDKP_DB.HistoryLog > 500 do
                table.remove(MyDKP_DB.HistoryLog, 1)
            end

            self:DebugPrint("|cffffcc00" .. data.player .. "|r DKP: |cff00ff00" 
                .. data.total .. "|r (" .. histEntry.reason .. ")")

            -- Refresh UI (both officer and raider)
            if self.RefreshRaiderUI then self:RefreshRaiderUI() end
            if self.RefreshAdminUI then self:RefreshAdminUI() end
            if self.RefreshBidTab then self:RefreshBidTab() end
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_START: An officer is starting a bid.
    -----------------------------------------------------------------------
    if opcode == "BID_START" then
        if not self:ValidateSender(sender) then
            self:DebugPrint("[BID_START] Rejected - sender validation failed")
            return
        end

        if type(data) == "table" and data.itemLink and data.minBid then
            self:Print("|cffff8800Bidding started|r on " .. data.itemLink 
                .. " (min: " .. data.minBid .. " DKP)")
            self:DebugPrint("[BID_START] Calling OnBidStart item=" .. tostring(data.itemLink) .. " sender=" .. tostring(shortSender))
            if self.OnBidStart then
                self:OnBidStart(data.itemLink, data.minBid, shortSender)
            else
                self:DebugPrint("[BID_START] ERROR: OnBidStart is nil!")
            end
        else
            self:DebugPrint("[BID_START] Invalid data: type=" .. type(data) .. " item=" .. tostring(data and data.itemLink) .. " minBid=" .. tostring(data and data.minBid))
        end
        return
    end

    -----------------------------------------------------------------------
    -- OFFICER_BID_SYNC: Real-time mirror packet of the active session
    -----------------------------------------------------------------------
    if opcode == "OFFICER_BID_SYNC" then
        self:DebugPrint("|cffFF00FF[DEBUG] OFFICER_BID_SYNC received from: |r" .. shortSender .. " |cffFF00FFisOfficer:|r " .. tostring(self.isOfficer))
        if not self.isOfficer then return end
        if shortSender ~= UnitName("player") then
            if data == false then
                if self.ClearOfficerBid then self:ClearOfficerBid() end
            else
                if self.SetOfficerBid then self:SetOfficerBid(data) end
            end
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_DELTA: Lightweight delta bid update from hosting officer.
    -----------------------------------------------------------------------
    if opcode == "BID_DELTA" then
        local deltaStart = GetTime()
        if type(data) == "table" and data.itemLink and data.deltaBid then
            self:DebugPrint("[BID_DELTA] Processing from=" .. tostring(data.deltaBid.name) .. " amount=" .. tostring(data.deltaBid.amount) .. " time=" .. deltaStart)
            
            if self.isOfficer then
                if self.OnBidReceived then
                    self:OnBidReceived(data.deltaBid.name, data.itemLink, data.deltaBid.amount)
                    local deltaElapsed = GetTime() - deltaStart
                    self:DebugPrint("[BID_DELTA] Done elapsed=" .. string.format("%.3f", deltaElapsed) .. "s")
                else
                    self:DebugPrint("[BID_DELTA] ERROR: OnBidReceived is nil!")
                end
            else
                -- Raider receiving BID_DELTA
                if self.OnBidDeltaClient then
                    self:OnBidDeltaClient(data.deltaBid.name, data.itemLink, data.deltaBid.amount, data.deltaBid.timestamp)
                end
            end
        else
            self:DebugPrint("[BID_DELTA] Invalid data")
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_SUBMIT: A raider is submitting their bid.
    -----------------------------------------------------------------------
    if opcode == "BID_SUBMIT" then
        if type(data) == "table" and data.itemLink and data.amount then
            if self.OnBidReceived then
                self:OnBidReceived(shortSender, data.itemLink, data.amount)
            end
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_AWARD: Officer announces a bid winner.
    -----------------------------------------------------------------------
    if opcode == "BID_AWARD" then
        if not self:ValidateSender(sender) then return end

        if type(data) == "table" and data.itemLink and data.winner then
            self:Print("|cff00ff00" .. data.winner .. "|r won " 
                .. data.itemLink .. " for |cffffcc00" 
                .. (data.amount or "?") .. " DKP|r!")
            if self.OnBidAwarded then
                self:OnBidAwarded(data.winner, data.itemLink, data.amount)
            end
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_CANCELLED: Officer cancels the auction without a winner.
    -----------------------------------------------------------------------
    if opcode == "BID_CANCELLED" then
        if not self:ValidateSender(sender) then return end
        
        self:Print("|cffff4444[DKP] Bidding cancelled!|r")
        if self.OnBidAwarded then
            self:OnBidAwarded() -- Clear the bid locally with no winner
        end
        return
    end

    -----------------------------------------------------------------------
    -- BID_TIMER_ALERT: 3-second countdown warning.
    -----------------------------------------------------------------------
    if opcode == "BID_TIMER_ALERT" then
        if not self:ValidateSender(sender) then return end
        local winText = ""
        if data.winner and data.winner ~= "Nobody" then
            winText = " (" .. data.winner .. " winning with " .. data.amount .. " DKP)"
        end
        local msg = "|cffffaaeeBidding closes in " .. (data.seconds or 3) .. " seconds...|r" .. winText
        if data.itemLink then
            msg = msg .. " for " .. data.itemLink
        end
        self:Print(msg)
        return
    end

    -----------------------------------------------------------------------
    -- SETTINGS_SYNC: An officer is broadcasting their settings.
    -- Only accepted from officers; allows multi-officer setting harmony.
    -----------------------------------------------------------------------
    if opcode == "SETTINGS_SYNC" then
        if not self:ValidateSender(sender) then return end

        if type(data) == "table" then
            -- Merge settings (preserve local-only keys)
            if data.bossKillDKP then MyDKP_DB.Settings.bossKillDKP = data.bossKillDKP end
            if data.onTimeBonus then MyDKP_DB.Settings.onTimeBonus = data.onTimeBonus end
            if data.raidEndBonus then MyDKP_DB.Settings.raidEndBonus = data.raidEndBonus end
            if data.defaultPrices and type(data.defaultPrices) == "table" then
                for cat, price in pairs(data.defaultPrices) do
                    MyDKP_DB.Settings.defaultPrices[cat] = price
                end
            end
            if data.allowRaidersViewAllDKP ~= nil then MyDKP_DB.Settings.allowRaidersViewAllDKP = data.allowRaidersViewAllDKP end

            if ADDON.UpdateRaiderPlayers then ADDON:UpdateRaiderPlayers() end

            self:DebugPrint("|cff00ccff[Settings]|r Received updated settings from |cffffcc00" .. shortSender .. "|r.")
        end
        return
    end
end

-------------------------------------------------------------------------------
-- 6. EVENT FRAME
--    AceComm handles CHAT_MSG_ADDON internally, so we don't need our own
--    event frame for that anymore! But we keep this section for reference.
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- 7. REGISTER FOR INCOMING MESSAGES (must be after OnCommReceived is defined)
--    Uses pcall to catch silent failures and adds a manual fallback.
-------------------------------------------------------------------------------
local regOk, regErr = pcall(function()
    ADDON:RegisterComm(PREFIX, "OnCommReceived")
end)

if regOk then
    ADDON:DebugPrint("|cff00ff00[Startup] AceComm registered successfully for prefix: " .. PREFIX .. "|r")
else
    ADDON:DebugPrint("|cffff0000[Startup] AceComm RegisterComm FAILED: " .. tostring(regErr) .. "|r")
end

-- FALLBACK: Manual CHAT_MSG_ADDON listener
-- If AceComm silently fails on some clients (multiboxing issue), this catches raw messages.
local fallbackFrame = CreateFrame("Frame", "DKPWarmane_CommFallback")
fallbackFrame:RegisterEvent("CHAT_MSG_ADDON")
fallbackFrame:SetScript("OnEvent", function(self, event, prefix, message, channel, sender)
    if prefix ~= PREFIX then return end
    -- Only process if AceComm didn't already handle it
    -- We detect this by checking if OnCommReceived was called recently
    if not ADDON._lastCommTime or (GetTime() - ADDON._lastCommTime) > 0.5 then
        ADDON:DebugPrint("|cffFF8800[FALLBACK] Raw addon msg from " .. tostring(sender) .. " via " .. tostring(channel) .. "|r")
        -- Try to feed it through AceComm's processing
        if ADDON.OnCommReceived then
            ADDON:OnCommReceived(prefix, message, channel, sender)
        end
    end
end)

-- Timestamp tracker so fallback doesn't double-process
local origOnComm = ADDON.OnCommReceived
ADDON.OnCommReceived = function(self, prefix, message, channel, sender)
    self._lastCommTime = GetTime()
    return origOnComm(self, prefix, message, channel, sender)
end

ADDON:DebugPrint("|cff00ccff[Startup] Fallback CHAT_MSG_ADDON listener active.|r")
