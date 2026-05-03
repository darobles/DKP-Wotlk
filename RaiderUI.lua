--[[============================================================================
    DKPWarmane - RaiderUI.lua
    
    Read-only Raider UI. Shown when the local player is NOT an officer.
    
    Features:
      - Current DKP total displayed prominently
      - Scrollable transaction history log
      - Dynamic bid popup (handled by Bidding.lua)
      - Compact, clean Classic WoW aesthetic
============================================================================]]--

local ADDON = DKPWarmane

local FRAME_WIDTH  = 480
local FRAME_HEIGHT = 420
local ROW_HEIGHT   = 18
local VISIBLE_ROWS = 13

-------------------------------------------------------------------------------
-- 1. INITIALIZE RAIDER UI
--    Called from Core.lua when the local player is NOT an officer.
-------------------------------------------------------------------------------
function ADDON:InitRaiderUI()
    if self.raiderFrame then return end
    self:CreateRaiderFrame()
    -- Set as main frame for /dkpw toggle
    self.mainFrame = self.raiderFrame
    
    -- Auto-refresh when item data arrives from server
    local refreshFrame = CreateFrame("Frame")
    refreshFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    refreshFrame:SetScript("OnEvent", function()
        if ADDON.raiderFrame and ADDON.raiderFrame:IsShown() then
            ADDON:UpdateRaiderReserves()
        end
    end)
    
    self:DebugPrint("Raider UI initialized.")
end

function ADDON:RefreshRaiderUI()
    if not self.raiderFrame then return end
    self:UpdateRaiderDKP()
    self:UpdateRaiderHistory()
    self:UpdateRaiderReserves()
end

-------------------------------------------------------------------------------
-- 2. MAIN RAIDER FRAME
-------------------------------------------------------------------------------
function ADDON:CreateRaiderFrame()
    local f = CreateFrame("Frame", "DKPWarmaneRaiderFrame", UIParent)
    f:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    f:SetPoint("CENTER", 0, 50)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()

    f:SetBackdrop({
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.1, 0.95)

    -- Title bar
    local titleBg = f:CreateTexture(nil, "ARTWORK")
    titleBg:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    titleBg:SetSize(280, 64)
    titleBg:SetPoint("TOP", 0, 12)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", titleBg, "TOP", 0, -14)
    title:SetText("|cff00ccffWipeOut Loot|r")

    -- Close button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)

    -- DKP total display (prominent)
    local dkpBg = CreateFrame("Frame", nil, f)
    dkpBg:SetSize(FRAME_WIDTH - 32, 50)
    dkpBg:SetPoint("TOP", 0, -34)
    dkpBg:SetBackdrop({
        bgFile   = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    dkpBg:SetBackdropColor(0, 0.1, 0.2, 0.8)
    dkpBg:SetBackdropBorderColor(0, 0.6, 1, 0.6)

    local playerLabel = dkpBg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    playerLabel:SetPoint("LEFT", 12, 8)
    playerLabel:SetText("|cffffcc00Your DKP:|r")

    local dkpValue = dkpBg:CreateFontString(nil, "OVERLAY")
    dkpValue:SetPoint("RIGHT", -12, 8)
    dkpValue:SetFont("Fonts\\FRIZQT__.TTF", 22, "OUTLINE")
    dkpValue:SetTextColor(0, 1, 0)
    f.dkpValue = dkpValue

    local nameLabel = dkpBg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameLabel:SetPoint("LEFT", 12, -10)
    nameLabel:SetTextColor(0.7, 0.7, 0.7)
    f.nameLabel = nameLabel

    local rankLabel = dkpBg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    rankLabel:SetPoint("RIGHT", -12, -10)
    rankLabel:SetTextColor(0.7, 0.7, 0.7)
    rankLabel:SetText("|cff999999Raider|r")

    -- Tab System
    f.tabs = {}
    local tabNames = { "My DKP", "Reserves", "Bid UI", "Settings", "Players" }

    f.SetTab = function(id)
        for i, tab in ipairs(f.tabs) do
            if i == id then
                if i == 3 then
                    tab:SetBackdropColor(0.2, 0.05, 0.05, 1)
                else
                    tab:SetBackdropColor(0.2, 0.2, 0.2, 1)
                end
                if f.tabFrames[i] then f.tabFrames[i]:Show() end
            else
                tab:SetBackdropColor(0.1, 0.1, 0.1, 1)
                if f.tabFrames[i] then f.tabFrames[i]:Hide() end
            end
        end
        if id == 1 then ADDON:UpdateRaiderHistory()
        elseif id == 2 then ADDON:UpdateRaiderReserves()
        elseif id == 3 and ADDON.RefreshBidTab then ADDON:RefreshBidTab() 
        elseif id == 5 and ADDON.UpdateRaiderPlayers then ADDON:UpdateRaiderPlayers() end
    end

    local tabsWidth = math.floor((FRAME_WIDTH - 32) / #tabNames)
    for i, name in ipairs(tabNames) do
        local tab = CreateFrame("Button", nil, f)
        tab:SetSize(tabsWidth, 24)
        tab:SetPoint("TOPLEFT", 16 + (i-1)*tabsWidth, -92)
        tab:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 },
        })
        tab:SetBackdropColor(0.1, 0.1, 0.1, 1)

        local t = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        t:SetPoint("CENTER")
        t:SetText(name)

        tab:SetScript("OnClick", function() f.SetTab(i) end)
        f.tabs[i] = tab
    end

    f.tabFrames = {}
    ADDON.SetRaiderTab = f.SetTab

    ---------------------------------------------------------------------------
    -- TAB 1: HISTORY
    ---------------------------------------------------------------------------
    local hFrame = CreateFrame("Frame", nil, f)
    hFrame:SetAllPoints()
    f.tabFrames[1] = hFrame

    -- Column headers
    local colDate = hFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colDate:SetPoint("TOPLEFT", 16, -122)
    colDate:SetText("|cff999999Date|r")

    local colDelta = hFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colDelta:SetPoint("TOP", -10, -122)
    colDelta:SetText("|cff999999DKP|r")

    local colReason = hFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colReason:SetPoint("TOPRIGHT", -36, -122)
    colReason:SetText("|cff999999Reason|r")

    -- Scroll frame for history
    local scrollFrame = CreateFrame("ScrollFrame", "DKPRaiderScrollFrame", hFrame, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 12, -138)
    scrollFrame:SetPoint("BOTTOMRIGHT", -32, 44)
    hFrame.scrollFrame = scrollFrame

    -- Create history rows
    f.historyRows = {}
    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Frame", nil, hFrame)
        row:SetSize(FRAME_WIDTH - 48, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", scrollFrame, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0.01)

        local dateT = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        dateT:SetPoint("LEFT", 4, 0)
        dateT:SetWidth(100)
        dateT:SetJustifyH("LEFT")
        row.dateText = dateT

        local deltaT = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        deltaT:SetPoint("CENTER", -30, 0)
        deltaT:SetWidth(60)
        row.deltaText = deltaT

        local reasonT = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        reasonT:SetPoint("RIGHT", -4, 0)
        reasonT:SetWidth(260)
        reasonT:SetJustifyH("RIGHT")
        row.reasonText = reasonT

        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if self.link then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink(self.link)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)

        row:Hide()
        f.historyRows[i] = row
    end

    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function()
            ADDON:UpdateRaiderHistory()
        end)
    end)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local scrollBar = _G[self:GetName() .. "ScrollBar"]
        if scrollBar then scrollBar:SetValue(scrollBar:GetValue() - (delta * ROW_HEIGHT * 3)) end
    end)

    ---------------------------------------------------------------------------
    -- TAB 2: RESERVES
    ---------------------------------------------------------------------------
    local rFrame = CreateFrame("Frame", nil, f)
    rFrame:SetAllPoints()
    rFrame:Hide()
    f.tabFrames[2] = rFrame

    local hPlayer = rFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hPlayer:SetPoint("TOPLEFT", 16, -122)
    hPlayer:SetText("Player")

    local hItem = rFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hItem:SetPoint("TOPLEFT", 140, -122)
    hItem:SetText("Item Reserved")

    local rScroll = CreateFrame("ScrollFrame", "DKPRaiderResScrollFrame", rFrame, "FauxScrollFrameTemplate")
    rScroll:SetPoint("TOPLEFT", 12, -138)
    rScroll:SetPoint("BOTTOMRIGHT", -32, 44)
    rFrame.scrollFrame = rScroll

    f.resRows = {}
    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Frame", nil, rFrame)
        row:SetSize(FRAME_WIDTH - 48, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", rScroll, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0.01)

        local pText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        pText:SetPoint("LEFT", 4, 0)
        pText:SetWidth(120)
        pText:SetJustifyH("LEFT")
        row.playerText = pText

        local iText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        iText:SetPoint("LEFT", 124, 0)
        iText:SetWidth(310)
        iText:SetJustifyH("LEFT")
        row.itemText = iText

        -- Tooltip support
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if self.link then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink(self.link)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)

        row:Hide()
        f.resRows[i] = row
    end

    rScroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function()
            ADDON:UpdateRaiderReserves()
        end)
    end)
    rScroll:EnableMouseWheel(true)
    rScroll:SetScript("OnMouseWheel", function(self, delta)
        local scrollBar = _G[self:GetName() .. "ScrollBar"]
        if scrollBar then scrollBar:SetValue(scrollBar:GetValue() - (delta * ROW_HEIGHT * 3)) end
    end)

    ---------------------------------------------------------------------------
    -- TAB 3: BID UI
    ---------------------------------------------------------------------------
    local bFrame = CreateFrame("Frame", nil, f)
    bFrame:SetAllPoints()
    bFrame:Hide()
    f.tabFrames[3] = bFrame

    local noBidText = bFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    noBidText:SetPoint("CENTER", 0, -20)
    noBidText:SetText("|cff666666No active bid|r")
    bFrame.noBidText = noBidText

    local activeBidContainer = CreateFrame("Frame", nil, bFrame)
    activeBidContainer:SetAllPoints()
    bFrame.activeBidContainer = activeBidContainer

    local itemText = activeBidContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    itemText:SetPoint("TOP", 0, -35)
    itemText:SetWidth(280)
    itemText:SetJustifyH("CENTER")
    activeBidContainer.itemText = itemText

    local timerText = activeBidContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    timerText:SetPoint("TOPRIGHT", activeBidContainer, "TOPRIGHT", -16, -26)
    timerText:SetJustifyH("RIGHT")
    activeBidContainer.timerText = timerText

    local tipBtn = CreateFrame("Button", nil, activeBidContainer)
    tipBtn:SetPoint("TOPLEFT", itemText)
    tipBtn:SetPoint("BOTTOMRIGHT", itemText)
    tipBtn:SetScript("OnEnter", function()
        if ADDON.activeBidClient and ADDON.activeBidClient.itemLink then
            GameTooltip:SetOwner(tipBtn, "ANCHOR_RIGHT")
            GameTooltip:SetHyperlink(ADDON.activeBidClient.itemLink)
            GameTooltip:Show()
        end
    end)
    tipBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local minText = activeBidContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    minText:SetPoint("TOP", itemText, "BOTTOM", 0, -8)
    activeBidContainer.minText = minText

    local dkpText = activeBidContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    dkpText:SetPoint("TOP", minText, "BOTTOM", 0, -8)
    activeBidContainer.dkpText = dkpText

    local bidBox = CreateFrame("EditBox", "DKPRaiderBidBox", activeBidContainer, "InputBoxTemplate")
    bidBox:SetSize(80, 24)
    bidBox:SetPoint("TOP", dkpText, "BOTTOM", 0, -16)
    bidBox:SetAutoFocus(false)
    bidBox:SetNumeric(true)
    bidBox:SetMaxLetters(6)
    bidBox:EnableMouse(true)
    bidBox:EnableKeyboard(true)
    bidBox:SetScript("OnEnterPressed", function(self)
        if activeBidContainer.bidBtn then activeBidContainer.bidBtn:Click() end
        self:ClearFocus()
    end)
    bidBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    activeBidContainer.bidBox = bidBox

    local passBtn = CreateFrame("Button", nil, activeBidContainer, "UIPanelButtonTemplate")
    passBtn:SetSize(80, 26)
    passBtn:SetPoint("TOPRIGHT", bidBox, "BOTTOMLEFT", -16, -16)
    passBtn:SetText("Pass")
    passBtn:SetScript("OnClick", function()
        if not ADDON.activeBidClient then return end
        ADDON.activeBidClient.passed = true
        ADDON:Print("You passed on " .. (ADDON.activeBidClient.itemLink or "the item") .. ".")
        if ADDON.RefreshBidTab then ADDON:RefreshBidTab() end
    end)
    activeBidContainer.passBtn = passBtn

    local bidBtn = CreateFrame("Button", nil, activeBidContainer, "UIPanelButtonTemplate")
    bidBtn:SetSize(80, 26)
    bidBtn:SetPoint("TOPLEFT", bidBox, "BOTTOMRIGHT", 16, -16)
    bidBtn:SetText("|cff00ff00Bid|r")
    activeBidContainer.bidBtn = bidBtn
    local lastBidTime = 0
    bidBtn:SetScript("OnClick", function()
        if not ADDON.activeBidClient then return end
        local now = GetTime()
        if now - lastBidTime < 3 then
            ADDON:Print("|cffff4444Please wait " .. math.ceil(3 - (now - lastBidTime)) .. " seconds before bidding again.|r")
            return
        end
        lastBidTime = now
        local amount = tonumber(bidBox:GetText()) or 0
        if amount < (ADDON.activeBidClient.minBid or 0) then
            ADDON:Print("|cffff4444Bid must be at least " .. ADDON.activeBidClient.minBid .. " DKP!|r")
            return
        end
        local myDKP = ADDON:GetDKP(UnitName("player"))
        if amount > myDKP then
            ADDON:Print("|cffff4444You only have " .. myDKP .. " DKP!|r")
            return
        end
        ADDON:SendMsg("BID_SUBMIT", { itemLink = ADDON.activeBidClient.itemLink, amount = amount }, "WHISPER", ADDON.activeBidClient.officer)
        ADDON:Print("Bid of |cff00ff00" .. amount .. "|r submitted!")
    end)

    -- Bid List (Raider view of active bids)
    local bidListText = activeBidContainer:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bidListText:SetPoint("TOP", bidBox, "BOTTOM", 0, -50)
    bidListText:SetText("Current Bids:")

    activeBidContainer.bidRows = {}
    for i = 1, 8 do
        local row = CreateFrame("Frame", nil, activeBidContainer)
        row:SetSize(300, 18)
        row:SetPoint("TOP", bidListText, "BOTTOM", 0, -4 - (i - 1) * 20)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0.02)

        local nameT = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nameT:SetPoint("LEFT", 8, 0)
        row.nameText = nameT

        local amtT = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        amtT:SetPoint("RIGHT", -8, 0)
        row.amountText = amtT

        row:Hide()
        activeBidContainer.bidRows[i] = row
    end

    -- Sync request button (10s cooldown — prevents network spam)
    local syncBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    syncBtn:SetSize(100, 24)
    syncBtn:SetPoint("BOTTOMLEFT", 12, 12)
    local syncOrigText = "Request Sync"
    syncBtn:SetText(syncOrigText)
    local lastSyncTime = 0
    syncBtn:SetScript("OnClick", function()
        local now = GetTime()
        if now - lastSyncTime < 10 then return end
        lastSyncTime = now
        syncBtn:Disable()
        syncBtn:SetScript("OnUpdate", function(self, elapsed)
            local remain = math.ceil(10 - (GetTime() - lastSyncTime))
            if remain > 0 then
                self:SetText("|cff888888" .. remain .. "|r")
            else
                self:SetScript("OnUpdate", nil)
                self:Enable()
                self:SetText(syncOrigText)
            end
        end)
        if ADDON.RequestSync then ADDON:RequestSync() end
    end)

    -- Refresh button (3s cooldown — local only, light throttle)
    local refreshBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    refreshBtn:SetSize(80, 24)
    refreshBtn:SetPoint("BOTTOMRIGHT", -12, 12)
    local refreshOrigText = "Refresh"
    refreshBtn:SetText(refreshOrigText)
    local lastRefreshTime = 0
    refreshBtn:SetScript("OnClick", function()
        local now = GetTime()
        if now - lastRefreshTime < 3 then return end
        lastRefreshTime = now
        refreshBtn:Disable()
        refreshBtn:SetScript("OnUpdate", function(self, elapsed)
            local remain = math.ceil(3 - (GetTime() - lastRefreshTime))
            if remain > 0 then
                self:SetText("|cff888888" .. remain .. "|r")
            else
                self:SetScript("OnUpdate", nil)
                self:Enable()
                self:SetText(refreshOrigText)
            end
        end)
        ADDON:RefreshRaiderUI()
    end)


    ---------------------------------------------------------------------------
    -- TAB 5: PLAYERS
    ---------------------------------------------------------------------------
    local pFrame = CreateFrame("Frame", nil, f)
    pFrame:SetAllPoints()
    pFrame:Hide()
    f.tabFrames[5] = pFrame

    local pAlertText = pFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    pAlertText:SetPoint("CENTER", 0, 0)
    pAlertText:SetText("|cff666666Disabled by Administrator|r")
    pFrame.alertText = pAlertText

    local pHeaderName = pFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHeaderName:SetPoint("TOPLEFT", 20, -122)
    pHeaderName:SetText("|cff999999Player|r")

    local pHeaderDKP = pFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHeaderDKP:SetPoint("TOPRIGHT", -40, -122)
    pHeaderDKP:SetText("|cff999999DKP|r")

    local pScrollFrame = CreateFrame("ScrollFrame", "DKPRaiderPlayersScrollFrame", pFrame, "FauxScrollFrameTemplate")
    pScrollFrame:SetPoint("TOPLEFT", 12, -138)
    pScrollFrame:SetPoint("BOTTOMRIGHT", -32, 44)
    pFrame.scrollFrame = pScrollFrame

    pFrame.playerRows = {}
    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Frame", nil, pFrame)
        row:SetSize(FRAME_WIDTH - 48, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", pScrollFrame, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0.01)

        local nameT = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nameT:SetPoint("LEFT", 4, 0)
        row.nameText = nameT

        local dkpT = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        dkpT:SetPoint("RIGHT", -6, 0)
        row.dkpText = dkpT

        row:Hide()
        pFrame.playerRows[i] = row
    end

    pScrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function()
            ADDON:UpdateRaiderPlayers()
        end)
    end)
    pScrollFrame:EnableMouseWheel(true)
    pScrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local scrollBar = _G[self:GetName() .. "ScrollBar"]
        if scrollBar then scrollBar:SetValue(scrollBar:GetValue() - (delta * ROW_HEIGHT * 3)) end
    end)

    ---------------------------------------------------------------------------
    -- TAB 4: SETTINGS
    ---------------------------------------------------------------------------
    local sFrame = CreateFrame("Frame", nil, f)
    sFrame:SetAllPoints()
    sFrame:Hide()
    f.tabFrames[4] = sFrame

    local settingsTitle = sFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    settingsTitle:SetPoint("TOPLEFT", 16, -122)
    settingsTitle:SetText("|cffffcc00Settings|r")

    -- Debug Output Toggle
    local dbgCheck = CreateFrame("CheckButton", "DKPW_RaiderDebugCheck", sFrame, "UICheckButtonTemplate")
    dbgCheck:SetPoint("TOPLEFT", 16, -152)
    dbgCheck:SetSize(26, 26)
    local dbgCheckLabel = dbgCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    dbgCheckLabel:SetPoint("LEFT", dbgCheck, "RIGHT", 4, 0)
    dbgCheckLabel:SetText("|cff00ccffShow Debug Window|r")

    if MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.showDebugWindow == nil then
        MyDKP_DB.Settings.showDebugWindow = false
    end
    dbgCheck:SetChecked(MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.showDebugWindow or false)

    dbgCheck:SetScript("OnClick", function(self)
        if MyDKP_DB and MyDKP_DB.Settings then
            MyDKP_DB.Settings.showDebugWindow = self:GetChecked() and true or false
        end
        if DKPWarmaneDebugFrame then
            if self:GetChecked() then
                DKPWarmaneDebugFrame:Show()
            else
                DKPWarmaneDebugFrame:Hide()
            end
        end
    end)

    -- Auto-Popup Bid Toggle
    local autoPopupCheck = CreateFrame("CheckButton", "DKPW_RaiderAutoPopupCheck", sFrame, "UICheckButtonTemplate")
    autoPopupCheck:SetPoint("TOPLEFT", 16, -182)
    autoPopupCheck:SetSize(26, 26)
    local autoPopupCheckLabel = autoPopupCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    autoPopupCheckLabel:SetPoint("LEFT", autoPopupCheck, "RIGHT", 4, 0)
    autoPopupCheckLabel:SetText("|cff00ccffAuto-Popup on New Bid|r")

    if MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.autoPopupBid == nil then
        MyDKP_DB.Settings.autoPopupBid = true
    end
    autoPopupCheck:SetChecked(MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.autoPopupBid or true)

    autoPopupCheck:SetScript("OnClick", function(self)
        if MyDKP_DB and MyDKP_DB.Settings then
            MyDKP_DB.Settings.autoPopupBid = self:GetChecked() and true or false
        end
    end)

    -- Default to Tab 1
    f.SetTab(1)

    -- Make it closable with Escape
    tinsert(UISpecialFrames, "DKPWarmaneRaiderFrame")

    self.raiderFrame = f
    self:RefreshRaiderUI()
end

-------------------------------------------------------------------------------
-- 3. UPDATE FUNCTIONS
-------------------------------------------------------------------------------

function ADDON:UpdateRaiderDKP()
    if not self.raiderFrame then return end
    local playerName = UnitName("player")
    local dkp = self:GetDKP(playerName)
    self.raiderFrame.dkpValue:SetText(tostring(dkp))
    if dkp >= 0 then
        self.raiderFrame.dkpValue:SetTextColor(0, 1, 0)
    else
        self.raiderFrame.dkpValue:SetTextColor(1, 0.3, 0.3)
    end
    self.raiderFrame.nameLabel:SetText(playerName)
end

function ADDON:UpdateRaiderHistory()
    if not self.raiderFrame or not self.raiderFrame.tabFrames[1]:IsShown() then return end
    local playerName = UnitName("player")
    local myHistory = {}
    if MyDKP_DB and MyDKP_DB.HistoryLog then
        for _, entry in pairs(MyDKP_DB.HistoryLog) do
            if type(entry) == "table" and entry.player == playerName then
                table.insert(myHistory, entry)
            end
        end
    end
    
    -- Sort by timestamp to guarantee order even if the DB array has holes/corruption
    table.sort(myHistory, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)
    
    local reversed = {}
    for i = #myHistory, 1, -1 do table.insert(reversed, myHistory[i]) end
    local totalEntries = #reversed
    local scrollFrame = self.raiderFrame.tabFrames[1].scrollFrame
    FauxScrollFrame_Update(scrollFrame, totalEntries, VISIBLE_ROWS, ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(scrollFrame)
    for i = 1, VISIBLE_ROWS do
        local row = self.raiderFrame.historyRows[i]
        local dIdx = i + offset
        if dIdx <= totalEntries then
            local entry = reversed[dIdx]
            row.dateText:SetText(ADDON:FormatTime(entry.timestamp))
            if entry.delta >= 0 then
                row.deltaText:SetText("|cff00ff00+" .. entry.delta .. "|r")
            else
                row.deltaText:SetText("|cffff4444" .. entry.delta .. "|r")
            end
            local reason = entry.reason or ""
            local itemLink = reason:match("(|c%x+|Hitem:[^|]+|h%[[^%]]+%]%|h|r)")
            row.link = nil
            if itemLink then
                row.link = itemLink
                -- Remove the hidden hyperlink data so the string wraps/truncates gracefully without exposing raw text
                reason = reason:gsub("|Hitem:[^|]+|h(%[[^%]]+%])|h", "%1")
            elseif #reason > 32 then
                reason = reason:sub(1, 29) .. "..."
            end
            
            row.reasonText:SetText(reason)
            row:Show()
        else
            row:Hide()
        end
    end
end

function ADDON:UpdateRaiderReserves()
    if not self.raiderFrame or not self.raiderFrame.tabFrames[2]:IsShown() then return end

    local playerName = UnitName("player")
    local flatReserves = {}

    if MyDKP_DB and MyDKP_DB.SoftReserves then
        for p, items in pairs(MyDKP_DB.SoftReserves) do
            for _, res in ipairs(items) do
                local finalLink = nil
                if res.itemId and tonumber(res.itemId) then
                    finalLink = string.format("|Hitem:%d:0:0:0:0:0:0:0:0|h[%s]|h", res.itemId, res.itemName or "Unknown")
                end
                local _, itemLink = GetItemInfo(finalLink or res.itemName)
                local display = itemLink or finalLink or res.itemName
                local link = itemLink or finalLink

                if res.count and res.count > 1 then
                    display = display .. " |cffffff00x" .. res.count .. "|r"
                end

                table.insert(flatReserves, {
                    player = p,
                    itemName = display,
                    link = link,
                })
            end
        end
    end

    -- Append missing soft reservers
    if ADDON.GetMissingReservers then
        local missing = ADDON:GetMissingReservers()
        for _, m in ipairs(missing) do
            for i = 1, m.missingCount do
                table.insert(flatReserves, {
                    player = m.name,
                    itemName = "|cff888888No Reserve|r",
                    link = nil,
                })
            end
        end
    end

    -- Sort: me first, then by player, then by item name
    table.sort(flatReserves, function(a, b)
        local aMe = a.player == playerName and 1 or 0
        local bMe = b.player == playerName and 1 or 0
        if aMe ~= bMe then return aMe > bMe end
        if a.player ~= b.player then return a.player < b.player end
        return (a.itemName or "") < (b.itemName or "")
    end)

    -- Mark first row per player so name only shows once
    for i = 1, #flatReserves do
        flatReserves[i].isFirst = (i == 1) or (flatReserves[i].player ~= flatReserves[i-1].player)
    end

    local total = #flatReserves
    local scrollFrame = self.raiderFrame.tabFrames[2].scrollFrame
    FauxScrollFrame_Update(scrollFrame, total, VISIBLE_ROWS, ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(scrollFrame)

    for i = 1, VISIBLE_ROWS do
        local row = self.raiderFrame.resRows[i]
        local idx = i + offset
        if idx <= total then
            local entry = flatReserves[idx]

            -- Show player name only on first row per player
            if entry.isFirst then
                if entry.player == playerName then
                    row.playerText:SetText("|cffffcc00" .. entry.player .. "|r")
                else
                    row.playerText:SetText(entry.player)
                end
            else
                row.playerText:SetText("")
            end

            row.itemText:SetText(entry.itemName)
            row.link = entry.link
            row:Show()
        else
            row:Hide()
        end
    end
end

function ADDON:RefreshBidTab()
    if not self.raiderFrame then return end
    local bFrame = self.raiderFrame.tabFrames[3]
    if not bFrame then return end

    if self.activeBidClient then
        bFrame.noBidText:Hide()
        bFrame.activeBidContainer:Show()

        local container = bFrame.activeBidContainer
        container.itemText:SetText(self.activeBidClient.itemLink)
        
        if self.activeBidClient.passed then
            container.minText:SetText("|cffff0000You passed on this item.|r")
            if container.bidBtn then container.bidBtn:Hide() end
            if container.passBtn then container.passBtn:Hide() end
            if container.bidBox then container.bidBox:Hide() end
        else
            container.minText:SetText("|cff999999Min bid: " .. self.activeBidClient.minBid .. " DKP|r")
            if container.bidBtn then container.bidBtn:Show() end
            if container.passBtn then container.passBtn:Show() end
            if container.bidBox then container.bidBox:Show() end
        end

        local myDKP = self:GetDKP(UnitName("player"))
        container.dkpText:SetText("|cffffcc00Your DKP: " .. myDKP .. "|r")
        if not container.timerText:GetText() or container.timerText:GetText() == "" then
            container.timerText:SetText("")
        end
        
        -- Only override the bid box text if it hasn't been modified or if it's empty
        if container.bidBox:GetText() == "" then
            container.bidBox:SetText(tostring(self.activeBidClient.minBid))
        end

        local sorted = {}
        for _, b in ipairs(self.activeBidClient.bids or {}) do
            table.insert(sorted, b)
        end
        table.sort(sorted, function(a, b) 
            if a.amount == b.amount then
                if a.timestamp and b.timestamp then
                    return a.timestamp < b.timestamp
                end
            end
            return a.amount > b.amount
        end)

        if container.bidRows then
            for i = 1, 8 do
                local row = container.bidRows[i]
                if sorted[i] then
                    row.nameText:SetText(sorted[i].name)
                    row.amountText:SetText("|cff00ff00" .. sorted[i].amount .. " DKP|r")
                    row:Show()
                else
                    row:Hide()
                end
            end
        end
    else
        bFrame.noBidText:Show()
        bFrame.activeBidContainer:Hide()
        bFrame.activeBidContainer.timerText:SetText("")
    end
end

function ADDON:UpdateRaiderPlayers()
    if not self.raiderFrame then return end
    local pFrame = self.raiderFrame.tabFrames[5]
    if not pFrame then return end

    if not MyDKP_DB.Settings.allowRaidersViewAllDKP then
        pFrame.alertText:Show()
        pFrame.scrollFrame:Hide()
        for i = 1, VISIBLE_ROWS do pFrame.playerRows[i]:Hide() end
        return
    end

    pFrame.alertText:Hide()
    pFrame.scrollFrame:Show()

    local sortedPlayers = {}
    for name, pts in pairs(MyDKP_DB.Points) do
        if pts > 0 then
            table.insert(sortedPlayers, { name = name, dkp = pts })
        end
    end

    table.sort(sortedPlayers, function(a, b)
        if a.dkp == b.dkp then return a.name < b.name end
        return a.dkp > b.dkp
    end)

    local totalPlayers = #sortedPlayers
    local scrollFrame = pFrame.scrollFrame
    FauxScrollFrame_Update(scrollFrame, totalPlayers, VISIBLE_ROWS, ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(scrollFrame)

    for i = 1, VISIBLE_ROWS do
        local row = pFrame.playerRows[i]
        local idx = i + offset
        if idx <= totalPlayers then
            local p = sortedPlayers[idx]
            if p.name == UnitName("player") then
                row.nameText:SetText("|cffffcc00" .. p.name .. "|r")
            else
                row.nameText:SetText(p.name)
            end
            row.dkpText:SetText("|cffffcc00" .. p.dkp .. "|r")
            row:Show()
        else
            row:Hide()
        end
    end
end
