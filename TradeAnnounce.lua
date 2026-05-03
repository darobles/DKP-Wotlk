local ADDON = DKPWarmane

local announceCheck
local lastTradeTarget = ""
local tradeItems = {}
local tradePending = false

local function InitTradeAnnounce()
    if announceCheck then return end
    
    announceCheck = CreateFrame("CheckButton", "DKPWarmaneTradeAnnounceCheck", TradeFrame, "UICheckButtonTemplate")
    announceCheck:SetSize(24, 24)
    announceCheck:SetPoint("BOTTOMLEFT", TradeFrame, "BOTTOMLEFT", 85, 50)
    announceCheck:SetFrameLevel(TradeFrame:GetFrameLevel() + 10)
    
    local label = announceCheck:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", announceCheck, "RIGHT", 2, 1)
    label:SetText("|cff00ccffAnnounce|r")
    
    -- Load preference from DB
    if MyDKP_DB and MyDKP_DB.Settings then
        if MyDKP_DB.Settings.announceTrade == nil then MyDKP_DB.Settings.announceTrade = true end
        announceCheck:SetChecked(MyDKP_DB.Settings.announceTrade)
    else
        announceCheck:SetChecked(true)
    end
    
    announceCheck:SetScript("OnClick", function(self)
        if MyDKP_DB and MyDKP_DB.Settings then
            MyDKP_DB.Settings.announceTrade = self:GetChecked() and true or false
        end
    end)
    
    announceCheck:Show()
    ADDON:DebugPrint("Trade Announce checkbox created.")
end

--- Capture the trade target name from the trade window UI text.
local function GetTradeTargetName()
    -- In 3.3.5a, the recipient's name is displayed on the trade frame header
    if TradeFrameRecipientNameText then
        local name = TradeFrameRecipientNameText:GetText()
        if name and name ~= "" then return name end
    end
    -- Fallback: try scanning raid/party for someone nearby
    return "Unknown"
end

--- Snapshot the items we are giving away right now.
local function SnapshotTradeItems()
    wipe(tradeItems)
    for i = 1, 6 do
        local link = GetTradePlayerItemLink(i)
        if link then
            table.insert(tradeItems, link)
        end
    end
end

local f = CreateFrame("Frame")
f:RegisterEvent("TRADE_SHOW")
f:RegisterEvent("TRADE_ACCEPT_UPDATE")
f:RegisterEvent("TRADE_REQUEST_CANCEL")
f:RegisterEvent("CHAT_MSG_SYSTEM")
f:RegisterEvent("TRADE_PLAYER_ITEM_CHANGED")

f:SetScript("OnEvent", function(self, event, ...)
    if event == "TRADE_SHOW" then
        InitTradeAnnounce()
        lastTradeTarget = GetTradeTargetName()
        wipe(tradeItems)
        tradePending = false
        ADDON:DebugPrint("Trade opened with: " .. lastTradeTarget)
        
    elseif event == "TRADE_PLAYER_ITEM_CHANGED" then
        -- Refresh our snapshot whenever we add/remove items from our trade slots
        SnapshotTradeItems()
        
    elseif event == "TRADE_ACCEPT_UPDATE" then
        -- Both players clicked accept — snapshot items NOW before the window closes
        SnapshotTradeItems()
        tradePending = true
        ADDON:DebugPrint("Trade accepted — " .. #tradeItems .. " items snapshotted.")
        
    elseif event == "CHAT_MSG_SYSTEM" then
        local msg = ...
        if not msg then return end
        
        -- Check for trade completion (handles multiple languages)
        local isComplete = (msg == ERR_TRADE_COMPLETE) 
            or msg:match("Trade complete")
            or msg:match("trade complete")
        
        if isComplete and #tradeItems > 0 and lastTradeTarget ~= "" and lastTradeTarget ~= "Unknown" then
            local shouldAnnounce = true
            if MyDKP_DB and MyDKP_DB.Settings then
                shouldAnnounce = MyDKP_DB.Settings.announceTrade ~= false
            end
            
            if shouldAnnounce then
                local channel = ADDON:GetOptimalChannel()
                if channel == "GUILD" and not IsInGuild() then channel = "SAY" end
                
                for _, itemLink in ipairs(tradeItems) do
                    local outMsg = string.format("%s was Rewarded with %s", lastTradeTarget, itemLink)
                    SendChatMessage(outMsg, channel)
                    ADDON:DebugPrint("Announced: " .. outMsg .. " -> " .. channel)
                end
            end
            
            wipe(tradeItems)
            lastTradeTarget = ""
            tradePending = false
        end
        
    elseif event == "TRADE_REQUEST_CANCEL" then
        -- Trade was cancelled, clean up
        if not tradePending then
            wipe(tradeItems)
            lastTradeTarget = ""
        end
        -- If tradePending is true, we keep items around for the CHAT_MSG_SYSTEM that follows
    end
end)

ADDON:DebugPrint("TradeAnnounce module loaded.")
