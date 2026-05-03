--[[============================================================================
    DKPWarmane - Bidding.lua
    
    The Bidding Engine. Handles both officer-side (start/aggregate/award)
    and raider-side (popup/submit) bid flows.
    
    Protocol (via Sync.lua addon messages):
      BID_START:ItemLink|MinBid    → Officer broadcasts to RAID
      BID_SUBMIT:ItemLink|Amount   → Raider whispers to Officer
      BID_AWARD:Winner|ItemLink|Amount → Officer broadcasts to RAID
============================================================================]]--

local ADDON = DKPWarmane

-- Current bid session state (officer side)
local activeBid = nil  -- { itemLink, minBid, bids = { {name, amount}, ... } }

-- Roll Tracker & Timer Frame
local rollTimerFrame = CreateFrame("Frame", nil, UIParent)
rollTimerFrame:Hide()
local rollTimeRemaining = 0

-- Auto-Bid Timer Frame
local autoBidTimerFrame = CreateFrame("Frame", nil, UIParent)
autoBidTimerFrame:Hide()
local autoBidTimeRemaining = 0

-- Raider-side bid popup reference
local bidPopup = nil

-- Officer-side bid dialog references
local bidStartDialog = nil
local bidManagerFrame = nil

-------------------------------------------------------------------------------
-- MULTI-OFFICER SYNC API
-------------------------------------------------------------------------------
function ADDON:SyncOfficerBid()
    if not self.isOfficer then return end
    local myName = UnitName("player")

    if activeBid and activeBid.host == myName then
        local channel = self:GetOptimalChannel()
        -- Broadcast for raiders (they receive broadcast fine)
        self:SendMsg("OFFICER_BID_SYNC", activeBid, channel)
        -- WHISPER directly to every other officer in the raid (bypass broken broadcast)
        self:WhisperOfficerSync(activeBid)
    elseif not activeBid then
        local channel = self:GetOptimalChannel()
        self:SendMsg("OFFICER_BID_SYNC", false, channel)
        self:WhisperOfficerSync(false)
    end
end

--- Send OFFICER_BID_SYNC via direct WHISPER to each officer in the raid.
-- This bypasses the broadcast issue where some clients don't receive RAID/GUILD messages.
function ADDON:WhisperOfficerSync(data)
    local myName = UnitName("player")
    local numRaid = GetNumRaidMembers()

    if numRaid > 0 then
        for i = 1, numRaid do
            local name = GetRaidRosterInfo(i)
            if name and name ~= myName and self:IsOfficer(name) then
                self:SendMsg("OFFICER_BID_SYNC", data, "WHISPER", name)
            end
        end
    else
        local numParty = GetNumPartyMembers()
        for i = 1, numParty do
            local name = UnitName("party" .. i)
            if name and name ~= myName and self:IsOfficer(name) then
                self:SendMsg("OFFICER_BID_SYNC", data, "WHISPER", name)
            end
        end
    end
end

function ADDON:SetOfficerBid(data)
    -- Skip if we are the host — host already has the live data
    if data and data.host and data.host == UnitName("player") then return end
    
    -- If data is false, the host cancelled or closed the bid session
    if not data then
        activeBid = nil
        self:HideBidManager()
        return
    end

    activeBid = data
    self:DebugPrint("[BidSet] SetOfficerBid host=" .. tostring(data.host) .. " item=" .. tostring(data.itemLink) .. " bids=" .. tostring(#(data.bids or {})))
    if activeBid then
        self:ShowBidManager()
    end
end

function ADDON:ClearOfficerBid()
    activeBid = nil
    if bidManagerFrame then
        self:RefreshBidManager()
    end
end

-------------------------------------------------------------------------------
-- AUTOMATED ROLL MANAGER
-------------------------------------------------------------------------------

function ADDON:ExecuteRollTransition(phase)
    if not activeBid or not phase then return end

    if phase == "MS" then
        activeBid.rollPhase = "MS"
        local openMsg = MyDKP_DB.Settings.Messages.msgMSStart or "Please /roll for {item} (Main Spec)!"
        openMsg = openMsg:gsub("{item}", activeBid.itemLink)
        SendChatMessage("[Loot] " .. openMsg, "RAID_WARNING")
        
        local timer = MyDKP_DB.Settings.rollTimer or 15
        local timerMsg = MyDKP_DB.Settings.Messages.msgCountdown or "You have {timer} seconds to roll!"
        timerMsg = timerMsg:gsub("{timer}", tostring(timer))
        SendChatMessage("[Timer] " .. timerMsg, "RAID")
        
        rollTimeRemaining = timer
        rollTimerFrame:Show()
        
        wipe(activeBid.bids)
        ADDON:RefreshBidManager()
    elseif phase == "OS" then
        activeBid.rollPhase = "OS"
        local openMsg = MyDKP_DB.Settings.Messages.msgOSStart or "Please /roll for {item} (Off Spec)!"
        openMsg = openMsg:gsub("{item}", activeBid.itemLink)
        SendChatMessage("[Loot] " .. openMsg, "RAID_WARNING")
        
        local timer = MyDKP_DB.Settings.rollTimer or 15
        local timerMsg = MyDKP_DB.Settings.Messages.msgCountdown or "You have {timer} seconds to roll!"
        timerMsg = timerMsg:gsub("{timer}", tostring(timer))
        SendChatMessage("[Timer] " .. timerMsg, "RAID")
        
        rollTimeRemaining = timer
        rollTimerFrame:Show()
        
        wipe(activeBid.bids)
        ADDON:RefreshBidManager()
    end
end

function ADDON:OnRollTimerExpired()
    if not activeBid then return end

    if activeBid.rollPhase == "SR" then
        local hasRolls = false
        for _, b in ipairs(activeBid.bids) do
            if b.amount and b.amount > 0 then
                hasRolls = true
                break
            end
        end
        
        if hasRolls then
            local closedMsg = MyDKP_DB.Settings.Messages.msgSRClosed or "Soft Reserve rolls CLOSED for {item}!"
            closedMsg = closedMsg:gsub("{item}", activeBid.itemLink)
            SendChatMessage("[SR] " .. closedMsg, "RAID_WARNING")
        else
            local delay = MyDKP_DB.Settings.autoPhaseDelay or 3
            if delay > 0 then
                local transitionMsg = MyDKP_DB.Settings.Messages.msgPhaseDelay or "No {phase} rolls detected. Transitioning in {delay} sec..."
                transitionMsg = transitionMsg:gsub("{phase}", "SR"):gsub("{delay}", tostring(delay))
                SendChatMessage("[Loot] " .. transitionMsg, "RAID")
                activeBid.pendingPhase = "MS"
                rollTimeRemaining = delay
                rollTimerFrame:Show()
            else
                SendChatMessage("[Loot] No SR rolls detected.", "RAID")
                ADDON:ExecuteRollTransition("MS")
            end
        end
        
    elseif activeBid.rollPhase == "MS" then
        local hasRolls = false
        for _ in pairs(activeBid.bids) do hasRolls = true; break end
        
        if hasRolls then
            local closedMsg = MyDKP_DB.Settings.Messages.msgMSClosed or "Main Spec rolls CLOSED for {item}!"
            closedMsg = closedMsg:gsub("{item}", activeBid.itemLink)
            SendChatMessage("[MS] " .. closedMsg, "RAID_WARNING")
        else
            local delay = MyDKP_DB.Settings.autoPhaseDelay or 3
            if delay > 0 then
                local transitionMsg = MyDKP_DB.Settings.Messages.msgPhaseDelay or "No {phase} rolls detected. Transitioning in {delay} sec..."
                transitionMsg = transitionMsg:gsub("{phase}", "MS"):gsub("{delay}", tostring(delay))
                SendChatMessage("[Loot] " .. transitionMsg, "RAID")
                activeBid.pendingPhase = "OS"
                rollTimeRemaining = delay
                rollTimerFrame:Show()
            else
                SendChatMessage("[Loot] No MS rolls detected.", "RAID")
                ADDON:ExecuteRollTransition("OS")
            end
        end
        
    elseif activeBid.rollPhase == "OS" then
        local closedMsg = MyDKP_DB.Settings.Messages.msgOSClosed or "Off Spec rolls CLOSED for {item}!"
        closedMsg = closedMsg:gsub("{item}", activeBid.itemLink)
        SendChatMessage("[OS] " .. closedMsg, "RAID_WARNING")
    end
end

rollTimerFrame:SetScript("OnUpdate", function(self, elapsed)
    if not activeBid or not activeBid.rollPhase or activeBid.rollPhase == "DKP" then 
        self:Hide()
        return 
    end
    
    local oldSecs = math.ceil(rollTimeRemaining)
    rollTimeRemaining = rollTimeRemaining - elapsed
    local newSecs = math.ceil(rollTimeRemaining)
    
    -- Print final 5-second countdown warnings to chat
    if not activeBid.pendingPhase and oldSecs > newSecs and newSecs <= 5 and newSecs > 0 then
        local timerMsg = MyDKP_DB.Settings.Messages.msgCountdown or "You have {timer} seconds to roll!"
        timerMsg = timerMsg:gsub("{timer}", tostring(newSecs))
        
        -- Fix grammar for singular second dynamically
        if newSecs == 1 then
            timerMsg = timerMsg:gsub("seconds", "second")
        end
        
        SendChatMessage("[Timer] " .. timerMsg, "RAID")
    end
    
    if rollTimeRemaining <= 0 then
        self:Hide()
        if activeBid.pendingPhase then
            local nextP = activeBid.pendingPhase
            activeBid.pendingPhase = nil
            ADDON:ExecuteRollTransition(nextP)
        else
            ADDON:OnRollTimerExpired()
        end
    end
end)

autoBidTimerFrame:SetScript("OnUpdate", function(self, elapsed)
    if not activeBid or activeBid.rollPhase ~= "DKP" then
        self:Hide()
        return
    end

    local oldSecs = math.ceil(autoBidTimeRemaining)
    autoBidTimeRemaining = autoBidTimeRemaining - elapsed
    local newSecs = math.ceil(autoBidTimeRemaining)

    -- Refresh UI timers locally
    if ADDON.RefreshBidManagerTimer then ADDON:RefreshBidManagerTimer(newSecs) end
    if ADDON.RefreshRaiderBidTimer then ADDON:RefreshRaiderBidTimer(newSecs) end

    -- Announce at exactly 3 seconds via local DKPWarmane:Print instead of RAID
    if oldSecs > newSecs and newSecs == 3 then
        local currentWinnerName = "Nobody"
        local currentWinnerAmount = 0
        if activeBid.bids and #activeBid.bids > 0 then
            local sorted = {}
            for _, b in ipairs(activeBid.bids) do
                table.insert(sorted, b)
            end
            table.sort(sorted, function(a, b) 
                if a.amount == b.amount then
                    local ta = a.timestamp or 0
                    local tb = b.timestamp or 0
                    return ta < tb
                end
                return (a.amount or 0) > (b.amount or 0)
            end)
            if sorted[1] then
                currentWinnerName = sorted[1].name
                currentWinnerAmount = sorted[1].amount
            end
        end

        local winText = ""
        if currentWinnerName ~= "Nobody" then
            winText = " (" .. currentWinnerName .. " winning with " .. currentWinnerAmount .. " DKP)"
        end

        -- Print to EVERYONE locally by sending a sync packet
        local timerData = { seconds = 3, winner = currentWinnerName, amount = currentWinnerAmount, itemLink = activeBid.itemLink }
        ADDON:SendMsg("BID_TIMER_ALERT", timerData, ADDON:GetOptimalChannel())
        ADDON:WhisperToAllRaiders("BID_TIMER_ALERT", timerData)
        
        -- Also do it locally for the host
        ADDON:Print("|cffffaaeeBidding closes in 3 seconds...|r" .. winText)
    end

    if autoBidTimeRemaining <= 0 then
        self:Hide()
        
        -- Automatically award to highest bidder
        if activeBid.bids and #activeBid.bids > 0 then
            local sorted = {}
            for _, b in ipairs(activeBid.bids) do
                table.insert(sorted, b)
            end
            table.sort(sorted, function(a, b) 
                if a.amount == b.amount then
                    local ta = a.timestamp or 0
                    local tb = b.timestamp or 0
                    return ta < tb
                end
                return (a.amount or 0) > (b.amount or 0)
            end)
            
            local winner = sorted[1]
            if winner then
                ADDON:AwardBidTo(winner.name)
            end
        else
            ADDON:CancelBid()
        end
    end
end)

local function OnChatSystemMsg(self, event, msg)
    if not activeBid then return end
    if activeBid.host and activeBid.host ~= UnitName("player") then return end
    if activeBid.rollPhase ~= "MS" and activeBid.rollPhase ~= "OS" and activeBid.rollPhase ~= "SR" then return end

    local roller, roll, minB, maxB = msg:match("^(%S+)%s.-(%d+)%s*%((%d+)%-(%d+)%)")
    if roller and minB == "1" and maxB == "100" then
        local rollNum = tonumber(roll)

        if activeBid.rollPhase == "SR" then
            for _, b in ipairs(activeBid.bids) do
                if b.name == roller then
                    if b.amount == 0 then
                        b.amount = rollNum
                        ADDON:RefreshBidManager()
                    end
                    break
                end
            end
        else
            local found = false
            for _, b in ipairs(activeBid.bids) do
                if b.name == roller then found = true; break end
            end
            if not found then
                table.insert(activeBid.bids, { name = roller, amount = rollNum })
                ADDON:RefreshBidManager()
            end
        end
    end
end

local rollListener = CreateFrame("Frame")
rollListener:RegisterEvent("CHAT_MSG_SYSTEM")
rollListener:SetScript("OnEvent", OnChatSystemMsg)

-------------------------------------------------------------------------------
-- 1. OFFICER: START BID DIALOG
--    A small popup where the officer types/links an item and sets min bid.
-------------------------------------------------------------------------------
function ADDON:ShowBidStartDialog()
    if not bidStartDialog then
        self:CreateBidStartDialog()
    end
    bidStartDialog.itemBox:SetText("")
    -- Default to 50 if nothing detected yet
    bidStartDialog.minBox:SetText("10")
    bidStartDialog:Show()
    bidStartDialog.itemBox:SetFocus()
end

--- Smart Price Detection: Categorizes an item link and returns the configured DKP price.
function ADDON:GetDefaultPriceForItem(itemLink)
    if not itemLink or itemLink == "" then return 50 end
    
    local name, _, _, _, _, _, _, _, itemEquipLoc = GetItemInfo(itemLink)
    if not name then return 50 end

    local prices = MyDKP_DB.Settings.defaultPrices or {}
    
    -- 1. Tier Token Check (keywords in WotLK)
    local tierKeywords = {"Trophy", "Vanquisher", "Protector", "Conqueror", "Regalia"}
    for _, kw in ipairs(tierKeywords) do
        if name:find(kw) then
            return prices.Tier or 100
        end
    end

    -- 2. Slot Mapping
    if itemEquipLoc == "INVTYPE_TRINKET" then
        return prices.Trinket or 200
    elseif itemEquipLoc == "INVTYPE_NECK" or itemEquipLoc == "INVTYPE_FINGER" then
        return prices.Jewelry or 150
    elseif itemEquipLoc == "INVTYPE_RELIC" then
        return prices.Relic or 100
    elseif itemEquipLoc == "INVTYPE_2HWEAPON" then
        return prices.Weapon2H or 200
    elseif itemEquipLoc == "INVTYPE_WEAPON" or itemEquipLoc == "INVTYPE_SHIELD" or 
           itemEquipLoc == "INVTYPE_HOLDABLE" or itemEquipLoc == "INVTYPE_WEAPONOFFHAND" then
        return prices.Weapon1H or 150
    elseif itemEquipLoc == "INVTYPE_RANGED" or itemEquipLoc == "INVTYPE_THROWN" or 
           itemEquipLoc == "INVTYPE_RANGEDRIGHT" then
        return prices.Ranged or 100
    elseif itemEquipLoc == "INVTYPE_HEAD" or itemEquipLoc == "INVTYPE_SHOULDER" or 
           itemEquipLoc == "INVTYPE_CHEST" or itemEquipLoc == "INVTYPE_ROBE" or 
           itemEquipLoc == "INVTYPE_WAIST" or itemEquipLoc == "INVTYPE_LEGS" or 
           itemEquipLoc == "INVTYPE_FEET" or itemEquipLoc == "INVTYPE_WRIST" or 
           itemEquipLoc == "INVTYPE_HANDS" or itemEquipLoc == "INVTYPE_CLOAK" then
        return prices.Armor or 100
    end

    -- Default fallback
    return prices.Other or 50
end

function ADDON:CreateBidStartDialog()
    local f = CreateFrame("Frame", "DKPBidStartDialog", UIParent)
    f:SetSize(380, 180)
    f:SetPoint("CENTER", 0, 100)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:Hide()

    f:SetBackdrop({
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    f:SetBackdropColor(0.1, 0.05, 0.0, 0.95)

    -- Title
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -14)
    title:SetText("|cffff8800Start Bid|r")

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)

    -- Item link input
    local itemLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    itemLabel:SetPoint("TOPLEFT", 16, -44)
    itemLabel:SetText("Item Link:")

    local itemBox = CreateFrame("EditBox", "DKPBidItemBox", f, "InputBoxTemplate")
    itemBox:SetSize(200, 22)
    itemBox:SetPoint("LEFT", itemLabel, "RIGHT", 8, 0)
    itemBox:SetAutoFocus(false)
    itemBox:SetMaxLetters(120)
    itemBox:EnableMouse(true)
    itemBox:EnableKeyboard(true)
    itemBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.itemBox = itemBox

    itemBox:SetScript("OnTextChanged", function(self, isUserInput)
        if not isUserInput then return end
        local text = self:GetText():trim()
        if text:find("item:%d+") then
            local price = ADDON:GetDefaultPriceForItem(text)
            f.minBox:SetText(tostring(price))
            -- Briefly highlight to show automation worked
            f.minBox:SetTextColor(0, 1, 0)
            -- 3.3.5a has no C_Timer; use a simple OnUpdate frame instead
            local flashFrame = CreateFrame("Frame")
            local flashElapsed = 0
            flashFrame:SetScript("OnUpdate", function(self, dt)
                flashElapsed = flashElapsed + dt
                if flashElapsed >= 1 then
                    f.minBox:SetTextColor(1, 1, 1)
                    self:SetScript("OnUpdate", nil)
                end
            end)
        end
    end)

    -- Info: how to paste an item link
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hint:SetPoint("TOPLEFT", 16, -72)
    hint:SetTextColor(0.6, 0.6, 0.6)
    hint:SetText("Shift-click an item in your bags to insert the link")

    -- Min bid input
    local minLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    minLabel:SetPoint("TOPLEFT", 16, -96)
    minLabel:SetText("Minimum Bid:")

    local minBox = CreateFrame("EditBox", "DKPBidMinBox", f, "InputBoxTemplate")
    minBox:SetSize(60, 22)
    minBox:SetPoint("LEFT", minLabel, "RIGHT", 8, 0)
    minBox:SetAutoFocus(false)
    minBox:SetNumeric(true)
    minBox:SetMaxLetters(6)
    minBox:SetText("50")
    minBox:EnableMouse(true)
    minBox:EnableKeyboard(true)
    minBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.minBox = minBox

    f:SetScript("OnHide", function(self)
        if self.itemBox then self.itemBox:ClearFocus() end
        if self.minBox then self.minBox:ClearFocus() end
    end)

    -- Start DKP button
    local startBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    startBtn:SetSize(140, 28)
    startBtn:SetPoint("BOTTOMLEFT", 20, 14)
    startBtn:SetText("|cff00ccffStart DKP Bid|r")
    startBtn:SetScript("OnClick", function()
        local itemLink = itemBox:GetText()
        local minBid = tonumber(minBox:GetText()) or 50
        if not itemLink or itemLink:trim() == "" then
            ADDON:Print("|cffff4444Enter an item link!|r")
            return
        end
        itemBox:ClearFocus()
        minBox:ClearFocus()
        ADDON:StartBid(itemLink, minBid, "DKP")
        f:Hide()
    end)

    -- MS/OS Roll button
    local rollBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    rollBtn:SetSize(140, 28)
    rollBtn:SetPoint("LEFT", startBtn, "RIGHT", 40, 0)
    rollBtn:SetText("|cff00ff00MS / OS Roll|r")
    rollBtn:SetScript("OnClick", function()
        local itemLink = itemBox:GetText()
        if not itemLink or itemLink:trim() == "" then
            ADDON:Print("|cffff4444Enter an item link!|r")
            return
        end
        itemBox:ClearFocus()
        minBox:ClearFocus()
        ADDON:StartBid(itemLink, 0, "ROLL")
        f:Hide()
    end)

    -- Allow item linking into the editbox
    local origChatEdit = ChatEdit_InsertLink
    hooksecurefunc("ChatEdit_InsertLink", function(link)
        if itemBox:HasFocus() then
            itemBox:SetText(link)
        end
    end)

    tinsert(UISpecialFrames, "DKPBidStartDialog")
    bidStartDialog = f
end

-------------------------------------------------------------------------------
-- 2. OFFICER: START / MANAGE / AWARD A BID
-------------------------------------------------------------------------------

--- Start a new bid session and broadcast to the raid.
function ADDON:StartBid(itemLink, minBid, mode)
    if not self.isOfficer then
        self:Print("|cffff4444Only officers can start bids.|r")
        return
    end

    local itemId = itemLink:match("item:(%d+)")
    local reservers = {}
    if itemId then
        reservers = ADDON:GetReserversForItem(tonumber(itemId))
    end
    
    local isSR = (#reservers > 0) and (mode ~= "DKP")

    activeBid = {
        itemLink = itemLink,
        minBid   = isSR and 0 or (mode == "ROLL" and 0 or (minBid or 50)),
        bids     = {},
        isSR     = isSR,
        isMSOS   = (not isSR) and (mode == "ROLL"),
        host     = UnitName("player"),
    }

    local timer = MyDKP_DB.Settings.rollTimer or 15

    if isSR then
        local names = {}
        for _, r in ipairs(reservers) do
            table.insert(activeBid.bids, { name = r.player, count = r.count, amount = 0 })
            table.insert(names, r.player .. (r.count and r.count > 1 and (" (x" .. r.count .. ")") or ""))
        end
        local msgRoll = MyDKP_DB.Settings.Messages.msgSRStart or "Please /roll for {item} (Soft Reserve)!"
        msgRoll = msgRoll:gsub("{item}", itemLink)
        
        local timerMsg = MyDKP_DB.Settings.Messages.msgCountdown or "You have {timer} seconds to roll!"
        timerMsg = timerMsg:gsub("{timer}", tostring(timer))

        SendChatMessage("[SR] " .. itemLink .. " is SOFT RESERVED by: " .. table.concat(names, ", ") .. " — " .. msgRoll, "RAID_WARNING")
        SendChatMessage("[Timer] " .. timerMsg, "RAID")
        self:Print("|cffffaaeeSoft Reserve Roll started|r on " .. itemLink)
        
        activeBid.rollPhase = "SR"
        rollTimeRemaining = timer
        rollTimerFrame:Show()
    elseif activeBid.isMSOS then
        local msgRoll = MyDKP_DB.Settings.Messages.msgMSStart or "Please /roll for {item} (Main Spec)!"
        msgRoll = msgRoll:gsub("{item}", itemLink)
        
        local timerMsg = MyDKP_DB.Settings.Messages.msgCountdown or "You have {timer} seconds to roll!"
        timerMsg = timerMsg:gsub("{timer}", tostring(timer))

        SendChatMessage("[Loot] " .. msgRoll, "RAID_WARNING")
        SendChatMessage("[Timer] " .. timerMsg, "RAID")
        self:Print("|cff00ff00MS Roll started|r on " .. itemLink)
        
        activeBid.rollPhase = "MS"
        rollTimeRemaining = timer
        rollTimerFrame:Show()
    else
        local bidStartData = { itemLink = itemLink, minBid = minBid, nonce = self:GenerateNonce() }
        self:SendMsg("BID_START", bidStartData, self:GetOptimalChannel())
        self:WhisperToAllRaiders("BID_START", bidStartData)

        local msgBid = MyDKP_DB.Settings.Messages.msgBidStart or "{item} is up for bid! Min bid: {minBid} DKP."
        msgBid = msgBid:gsub("{item}", itemLink):gsub("{minBid}", tostring(minBid))
        SendChatMessage("[DKP] " .. msgBid, "RAID_WARNING")

        self:Print("|cffff8800Bid started|r on " .. itemLink .. " (min: " .. minBid .. ")")

        activeBid.rollPhase = "DKP"

        -- Sync to other officers so they have the bid state
        self:SyncOfficerBid()
    end

    self:ShowBidManager()
end

--- Called by Sync.lua when a BID_SUBMIT or BID_DELTA is received.
function ADDON:OnBidReceived(senderName, itemLink, amount)
    local rxStart = GetTime()
    if not activeBid then
        self:DebugPrint("|cffff4444[BidRx] NO activeBid — dropping bid from " .. tostring(senderName) .. "|r")
        return
    end
    self:DebugPrint("[BidRx] START from=" .. senderName .. " amount=" .. amount .. " time=" .. rxStart)

    if activeBid.isSR or activeBid.isMSOS then
        -- Reject DKP bids if the item is soft reserved or MS/OS
        SendChatMessage("[DKP] This item is being rolled for! DKP bidding is disabled. Please /roll instead.", "WHISPER", nil, senderName)
        return
    end

    -- Replace the existing bid if the raider bids again (update)
    local found = false
    local bidTime = GetTime()
    for _, bid in ipairs(activeBid.bids or {}) do
        if bid.name == senderName then
            if bid.amount ~= amount then
                bid.amount = amount
                bid.timestamp = bidTime
            end
            found = true
            break
        end
    end

    if not found then
        table.insert(activeBid.bids, { name = senderName, amount = amount, timestamp = bidTime })
    end

    -- Trigger or reset auto-bid timer (if hosted by us and phase is DKP)
    if activeBid.rollPhase == "DKP" and activeBid.host == UnitName("player") then
        local bidTimerLength = MyDKP_DB.Settings.bidTimer or 10
        if bidTimerLength > 0 then
            autoBidTimeRemaining = bidTimerLength
            if not autoBidTimerFrame:IsShown() then
                autoBidTimerFrame:Show()
            end
        end
    end

    self:Print("|cffffcc00" .. senderName .. "|r bid |cff00ff00" .. amount .. "|r DKP")
    self:DebugPrint("[BidRx] Added bid from " .. senderName .. " amount=" .. amount .. " totalBids=" .. #activeBid.bids)

    -- Refresh bid manager display
    self:RefreshBidManager()
    local rxElapsed = GetTime() - rxStart
    self:DebugPrint("[BidRx] END total=" .. string.format("%.3f", rxElapsed) .. "s")
    -- Send lightweight delta to all raiders instead of full table (ALERT priority for speed)
    if activeBid and activeBid.host == UnitName("player") then
        self:WhisperToAllRaiders("BID_DELTA", { itemLink = activeBid.itemLink, deltaBid = { name = senderName, amount = amount, timestamp = bidTime } })
        -- To ensure officers get it if they aren't in raid (like test mode), we broadcast too
        self:SendMsg("BID_DELTA", { itemLink = activeBid.itemLink, deltaBid = { name = senderName, amount = amount, timestamp = bidTime } }, self:GetOptimalChannel())
    end
end

--- Award the item to a specific bidder.
function ADDON:AwardBidTo(winnerName)
    if not activeBid then return end

    -- Find the winning bid amount
    local winAmount = 0
    for _, bid in ipairs(activeBid.bids) do
        if bid.name == winnerName then
            winAmount = bid.amount
            break
        end
    end

    if activeBid.rollPhase ~= "DKP" then
        -- Initialize player points if they don't exist yet
        if not MyDKP_DB.Points[winnerName] then MyDKP_DB.Points[winnerName] = 0 end
        
        -- Silently add to history without printing a "-0 DKP" message
        self:AddHistory({
            player    = winnerName,
            delta     = 0,
            reason    = "Won " .. activeBid.itemLink .. " (" .. activeBid.rollPhase .. ")",
            officer   = "", --UnitName("player")
            timestamp = time(),
        })
        if self.BroadcastDKPUpdate then
            self:BroadcastDKPUpdate(winnerName, 0, "Won " .. activeBid.itemLink .. " (SR)")
        end

        local awardDataSR = { winner = winnerName, itemLink = activeBid.itemLink, amount = 0, isSR = true, nonce = self:GenerateNonce() }
        self:SendMsg("BID_AWARD", awardDataSR, self:GetOptimalChannel())
        self:WhisperToAllRaiders("BID_AWARD", awardDataSR)
        
        local msgWinner = MyDKP_DB.Settings.Messages.msgWinner or "{winner} has won {item} for {amount}!"
        msgWinner = msgWinner:gsub("{winner}", winnerName):gsub("{item}", activeBid.itemLink):gsub("{amount}", tostring(winAmount))
        SendChatMessage("[Winner] " .. msgWinner, "RAID_WARNING")
        
        self:Print("|cff00ff00" .. winnerName .. "|r awarded " .. activeBid.itemLink .. "!")
    else
        self:DeductDKP(winnerName, winAmount, "Won " .. activeBid.itemLink, UnitName("player"))
        local awardDataDKP = { winner = winnerName, itemLink = activeBid.itemLink, amount = winAmount, nonce = self:GenerateNonce() }
        self:SendMsg("BID_AWARD", awardDataDKP, self:GetOptimalChannel())
        self:WhisperToAllRaiders("BID_AWARD", awardDataDKP)
        
        local msgWinner = MyDKP_DB.Settings.Messages.msgWinner or "{winner} has won {item} for {amount}!"
        msgWinner = msgWinner:gsub("{winner}", winnerName):gsub("{item}", activeBid.itemLink):gsub("{amount}", tostring(winAmount) .. " DKP")
        SendChatMessage("[Winner] " .. msgWinner, "RAID_WARNING")
        
        self:Print("|cff00ff00" .. winnerName .. "|r awarded " .. activeBid.itemLink .. " for " .. winAmount .. " DKP!")
    end

    table.insert(MyDKP_DB.BidHistory, {
        itemLink = activeBid.itemLink,
        winner   = winnerName,
        amount   = activeBid.isSR and 0 or winAmount,
        bids     = activeBid.bids,
        isSR     = activeBid.rollPhase == "SR",
        isMSOS   = (activeBid.rollPhase == "MS" or activeBid.rollPhase == "OS"),
        rollPhase = activeBid.rollPhase,
        timestamp = time(),
    })

    if activeBid.host == UnitName("player") then
        self:SendMsg("OFFICER_BID_SYNC", false, self:GetOptimalChannel())
        self:WhisperOfficerSync(false)
    end
    -- Close session
    activeBid = nil
    autoBidTimerFrame:Hide()
    self:HideBidManager()
end

--- Cancel the current bid session.
function ADDON:CancelBid()
    if activeBid then
        autoBidTimerFrame:Hide()
        if activeBid.rollPhase == "DKP" then
            SendChatMessage("[DKP] Bidding CANCELLED on " .. activeBid.itemLink, "RAID")
        else
            SendChatMessage("[" .. activeBid.rollPhase .. "] Roll CANCELLED on " .. activeBid.itemLink, "RAID_WARNING")
        end
        local cancelData = { nonce = self:GenerateNonce() }
        self:SendMsg("BID_CANCELLED", cancelData, self:GetOptimalChannel())
        self:WhisperToAllRaiders("BID_CANCELLED", cancelData)
        if activeBid.host == UnitName("player") then
            self:SendMsg("OFFICER_BID_SYNC", false, self:GetOptimalChannel())
            self:WhisperOfficerSync(false)
        end
        activeBid = nil
        self:HideBidManager()
        self:Print("Session cancelled.")
    end
end

-------------------------------------------------------------------------------
-- 3. OFFICER: BID MANAGER FRAME
--    Shows incoming bids and allows the officer to award.
-------------------------------------------------------------------------------
function ADDON:ShowBidManager()
    if not DKPWarmaneAdminFrame and self.CreateAdminUI then
        self:CreateAdminUI()
    end
    if not bidManagerFrame then self:CreateBidManager() end
    
    if DKPWarmaneAdminFrame and not DKPWarmaneAdminFrame:IsShown() then
        DKPWarmaneAdminFrame:Show()
    end
    
    -- Only trigger the tab switch and Show() if the active bid manager isn't already visible.
    -- Calling :Show() repeatedly on an already shown frame strips focus from its EditBoxes!
    if not bidManagerFrame:IsShown() then
        bidManagerFrame:Show()
    end
    
    self:RefreshBidManager()
end

function ADDON:HideBidManager()
    if bidManagerFrame then bidManagerFrame:Hide() end
    if DKPWarmaneAdminFrame and DKPWarmaneAdminFrame.playersTab and DKPWarmaneAdminFrame:IsShown() then
        DKPWarmaneAdminFrame.playersTab:Click()
    end
end

function ADDON:CreateBidManager()
    local parent = DKPWarmaneAdminFrame or UIParent
    local f = CreateFrame("Frame", "DKPBidManagerFrame", parent)
    f:SetPoint("TOPLEFT", 12, -60)
    f:SetPoint("BOTTOMRIGHT", -12, 12)
    f:Hide()

    -- Item display
    local itemText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    itemText:SetPoint("TOPLEFT", 16, -8)
    itemText:SetWidth(480)
    itemText:SetJustifyH("LEFT")
    f.itemText = itemText

    -- Soft Reserve display
    local srText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    srText:SetPoint("TOPLEFT", 16, -26)
    srText:SetWidth(480)
    srText:SetJustifyH("LEFT")
    f.srText = srText

    local autoTimerText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    autoTimerText:SetPoint("TOPRIGHT", -16, -8)
    autoTimerText:SetJustifyH("RIGHT")
    f.autoTimerText = autoTimerText

    -- Tooltip area for item link
    local tipBtn = CreateFrame("Button", nil, f)
    tipBtn:SetPoint("TOPLEFT", itemText)
    tipBtn:SetPoint("BOTTOMRIGHT", itemText)
    tipBtn:SetScript("OnEnter", function()
        if activeBid and activeBid.itemLink then
            GameTooltip:SetOwner(tipBtn, "ANCHOR_RIGHT")
            GameTooltip:SetHyperlink(activeBid.itemLink)
            GameTooltip:Show()
        end
    end)
    tipBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Bid list area
    f.bidRows = {}
    for i = 1, 10 do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(480, 22)
        row:SetPoint("TOPLEFT", 16, -56 - (i - 1) * 24)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0.02)

        local nameT = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nameT:SetPoint("LEFT", 4, 0)
        row.nameText = nameT

        local amtT = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        amtT:SetPoint("RIGHT", -60, 0)
        row.amountText = amtT

        -- Award button per row
        local awardBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        awardBtn:SetSize(50, 20)
        awardBtn:SetPoint("RIGHT", -2, 0)
        awardBtn:SetText("Award")
        awardBtn:SetScript("OnClick", function()
            if activeBid and activeBid.host and activeBid.host ~= UnitName("player") then
                ADDON:Print("|cffff4444Only the hosting officer ("..activeBid.host..") can award this item.|r")
                return
            end
            if row.bidderName then
                ADDON:AwardBidTo(row.bidderName)
            end
        end)
        row.awardBtn = awardBtn

        row:Hide()
        f.bidRows[i] = row
    end

    -- Officer bid input
    local myDkpLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    myDkpLabel:SetPoint("BOTTOMLEFT", 16, 42)
    f.myDkpLabel = myDkpLabel

    local myBidLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    myBidLabel:SetPoint("BOTTOMLEFT", 16, 18)
    myBidLabel:SetText("DKP Bid:")

    local myBidBox = CreateFrame("EditBox", "DKPOfficerBidAmount", f, "InputBoxTemplate")
    myBidBox:SetSize(80, 22)
    myBidBox:SetPoint("LEFT", myBidLabel, "RIGHT", 6, 0)
    myBidBox:SetAutoFocus(false)
    myBidBox:SetNumeric(true)
    myBidBox:SetMaxLetters(6)
    myBidBox:EnableMouse(true)
    myBidBox:EnableKeyboard(true)
    
    myBidBox:SetScript("OnEnterPressed", function(self)
        if f.myBidBtn then f.myBidBtn:Click() end
        self:ClearFocus()
    end)
    myBidBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    f.myBidBox = myBidBox

    f:SetScript("OnHide", function(self)
        if self.myBidBox then self.myBidBox:ClearFocus() end
    end)

    local myBidBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.myBidBtn = myBidBtn
    myBidBtn:SetSize(80, 26)
    myBidBtn:SetPoint("LEFT", myBidBox, "RIGHT", 6, 0)
    myBidBtn:SetText("Place Bid")
    local myLastBidTime = 0
    myBidBtn:SetScript("OnClick", function()
        if not activeBid then return end
        local now = GetTime()
        if now - myLastBidTime < 3 then
            ADDON:Print("|cffff4444Please wait " .. math.ceil(3 - (now - myLastBidTime)) .. " seconds before bidding again.|r")
            return
        end
        myLastBidTime = now
        local amt = tonumber(myBidBox:GetText()) or 0
        if amt < activeBid.minBid then
            ADDON:Print("|cffff4444Your bid must be at least " .. activeBid.minBid .. " DKP!|r")
            return
        end
        local myDKP = ADDON:GetDKP(UnitName("player"))
        if amt > myDKP then
            ADDON:Print("|cffff4444You only have " .. myDKP .. " DKP!|r")
            return
        end

        if activeBid.host and activeBid.host ~= UnitName("player") then
            -- Secondary officer places a bid via whisper to host
            ADDON:SendMsg("BID_SUBMIT", { itemLink = activeBid.itemLink, amount = amt }, "WHISPER", activeBid.host)
        else
            -- Host officer places a bid locally
            ADDON:OnBidReceived(UnitName("player"), activeBid.itemLink, amt)
            ADDON:RefreshBidManager()
        end
        
        ADDON:Print("Your bid of |cff00ff00" .. amt .. "|r submitted!")
        myBidBox:SetText("")
    end)

    -- Cancel button
    local cancelBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    cancelBtn:SetSize(100, 26)
    cancelBtn:SetPoint("BOTTOMRIGHT", -16, 12)
    cancelBtn:SetText("|cffff4444Cancel Bid|r")
    cancelBtn:SetScript("OnClick", function()
        if activeBid and activeBid.host and activeBid.host ~= UnitName("player") then
            ADDON:Print("|cffff4444Only the hosting officer ("..activeBid.host..") can cancel this auction.|r")
            return
        end
        ADDON:CancelBid()
    end)

    tinsert(UISpecialFrames, "DKPBidManagerFrame")
    bidManagerFrame = f
end

function ADDON:RefreshRaiderBidTimer(secondsLeft)
    if not self.raiderFrame then return end
    local bFrame = self.raiderFrame.tabFrames[3]
    if bFrame and bFrame.activeBidContainer and bFrame.activeBidContainer.timerText then
        if secondsLeft and secondsLeft > 0 then
            bFrame.activeBidContainer.timerText:SetText("|cffff0000Closes in: " .. secondsLeft .. "s|r")
        else
            bFrame.activeBidContainer.timerText:SetText("")
        end
    end
end

function ADDON:RefreshBidManagerTimer(secondsLeft)
    if not bidManagerFrame then return end
    if not autoTimerText then return end -- Fallback safety

    if secondsLeft and secondsLeft > 0 then
        bidManagerFrame.autoTimerText:SetText("|cffff0000Closes in: " .. secondsLeft .. "s|r")
    else
        bidManagerFrame.autoTimerText:SetText("")
    end
end

function ADDON:RefreshBidManager()
    if not bidManagerFrame then return end
    
    if not activeBid then
        bidManagerFrame.itemText:SetText("|cff999999No active bid in progress.|r")
        bidManagerFrame.srText:SetText("")
        if bidManagerFrame.autoTimerText then bidManagerFrame.autoTimerText:SetText("") end
        if bidManagerFrame.myDkpLabel then
            local myDkp = ADDON:GetDKP(UnitName("player"))
            bidManagerFrame.myDkpLabel:SetText(string.format("Your Available DKP: |cffffcc00%d|r", myDkp))
        end
        for i = 1, 10 do
            if bidManagerFrame.bidRows[i] then
                bidManagerFrame.bidRows[i]:Hide()
            end
        end
        return
    end

    local startTime = GetTime()
    self:DebugPrint("[BidMgr] Refresh START host=" .. tostring(activeBid.host) .. " item=" .. tostring(activeBid.itemLink) .. " bids=" .. tostring(#(activeBid.bids or {})))

    local itemId = activeBid.itemLink:match("item:(%d+)")
    local srList = {}
    local isSRd = {}
    if itemId then
        local reservers = ADDON:GetReserversForItem(tonumber(itemId))
        for _, r in ipairs(reservers) do
            local suffix = r.count and r.count > 1 and (" (x" .. r.count .. ")") or ""
            table.insert(srList, r.player .. suffix)
            isSRd[r.player] = true
        end
    end

    local srTextStr = ""
    if #srList > 0 then
        srTextStr = "|cffffaaeeSoft Reserved by: " .. table.concat(srList, ", ") .. "|r"
    end
    bidManagerFrame.srText:SetText(srTextStr)

    if bidManagerFrame.myDkpLabel then
        local myDkp = ADDON:GetDKP(UnitName("player"))
        bidManagerFrame.myDkpLabel:SetText(string.format("Your Available DKP: |cffffcc00%d|r", myDkp))
    end

    if activeBid.rollPhase ~= "DKP" then
        bidManagerFrame.itemText:SetText("|cffffcc00Item:|r " .. activeBid.itemLink ..
            "  |cffffaaee(" .. activeBid.rollPhase .. " Phase)|r")
    else
        bidManagerFrame.itemText:SetText("|cffffcc00Item:|r " .. activeBid.itemLink ..
            "  |cff999999(Min: " .. activeBid.minBid .. ")|r")
    end

    -- Sort bids by amount descending, then by time ascending
    local sorted = {}
    for _, b in ipairs(activeBid.bids) do
        table.insert(sorted, b)
    end
    table.sort(sorted, function(a, b) 
        if a.amount == b.amount then
            local ta = a.timestamp or 0
            local tb = b.timestamp or 0
            return ta < tb
        end
        return (a.amount or 0) > (b.amount or 0)
    end)

    for i = 1, 10 do
        local row = bidManagerFrame.bidRows[i]
        if sorted[i] then
            local b = sorted[i]
            local dkp = self:GetDKP(b.name)
            local prefix = isSRd[b.name] and "|cffffaaee[SR]|r " or ""
            local suffix = (b.count and b.count > 1) and " |cffffff00x" .. b.count .. "|r" or ""
            row.nameText:SetText(prefix .. b.name .. suffix)
            if activeBid.rollPhase == "DKP" then
                row.amountText:SetText("|cff00ff00" .. b.amount .. " DKP|r  |cff999999(Has: " .. dkp .. ")|r")
            else
                row.amountText:SetText("|cff00ff00Roll: " .. b.amount .. "|r  |cff999999(Has: " .. dkp .. ")|r")
            end
            row.bidderName = b.name
            row:Show()
        else
            row:Hide()
        end
    end

    local elapsed = GetTime() - startTime
    self:DebugPrint("[BidMgr] Refresh END took " .. string.format("%.3f", elapsed) .. "s")
end

--------------------------------------------------------------------------------- 4. RAIDER: BID POPUP
---    Appears when BID_START is received. Lets raider submit or pass.
--------------------------------------------------------------------------------
function ADDON:OnBidStart(itemLink, minBid, officerName)
    self:DebugPrint("[BidStart] Called isOfficer=" .. tostring(self.isOfficer) .. " item=" .. tostring(itemLink) .. " autoPopup=" .. tostring(MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.autoPopupBid))
    -- Officers see the bid manager, not the popup
    if self.isOfficer then
        self:DebugPrint("[BidStart] Skipped - is officer")
        return
    end
    -- Check if auto-popup is enabled (default true)
    if MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.autoPopupBid == false then
        self:DebugPrint("[BidStart] Skipped - auto-popup disabled")
        return
    end
    self:DebugPrint("[BidStart] Showing popup")
    self:ShowBidPopup(itemLink, minBid, officerName)
end

function ADDON:ShowBidPopup(itemLink, minBid, officerName)
    self.activeBidClient = {
        itemLink = itemLink,
        minBid = minBid,
        officer = officerName,
        bids = {},
    }
    -- Show the raider frame if not already shown
    if self.raiderFrame then
        if not self.raiderFrame:IsShown() then
            self.raiderFrame:Show()
        end
        if self.SetRaiderTab then
            self.SetRaiderTab(3)  -- Switch to Bid UI tab
        end
    end
    if self.RefreshBidTab then self:RefreshBidTab() end
end

--- Called when BID_AWARD is received or on Cancel — clears client and officer bid state.
function ADDON:OnBidAwarded(winner, itemLink, amount)
    self.activeBidClient = nil
    activeBid = nil
    self:HideBidManager()
    if self.RefreshBidTab then self:RefreshBidTab() end
end

--- Raiders can call this to re-open the UI if they closed it accidentally.
function ADDON:ShowActiveBidPopup()
    if bidPopup and bidPopup.currentItem and bidPopup.currentItem ~= "" then
        bidPopup:Show()
        bidPopup.bidBox:SetFocus()
    else
        self:Print("|cffff4444No active bid found right now.|r")
    end
end

function ADDON:OnBidDeltaClient(senderName, itemLink, amount, timestamp)
    if not self.activeBidClient or self.activeBidClient.itemLink ~= itemLink then
        return
    end
    
    if not self.activeBidClient.bids then
        self.activeBidClient.bids = {}
    end
    
    local found = false
    for _, b in ipairs(self.activeBidClient.bids) do
        if b.name == senderName then
            b.amount = amount
            b.timestamp = timestamp or GetTime()
            found = true
            break
        end
    end
    
    if not found then
        table.insert(self.activeBidClient.bids, { name = senderName, amount = amount, timestamp = timestamp or GetTime() })
    end
    
    if self.RefreshBidTab then
        self:RefreshBidTab()
    end
end
