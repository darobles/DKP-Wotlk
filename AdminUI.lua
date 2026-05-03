--[[============================================================================
    DKPWarmane - AdminUI.lua
    
    The Officer Admin Panel. Only shown when the local player is an Officer.
    
    Features:
      - Main admin frame with player list and DKP totals
      - Award/Deduct DKP for a selected player or the entire raid
      - Quick-action buttons: On-Time Bonus, Boss Kill, Raid End
      - Settings sub-panel to configure default DKP values
      - Manual point entry with reason field
    
    UI Components:
      - Uses standard WoW 3.3.5a templates (UIPanelButtonTemplate, etc.)
      - Classic Warcraft aesthetic with dark backgrounds and gold accents
============================================================================]]--

local ADDON = DKPWarmane

-- Constants for UI sizing
local FRAME_WIDTH   = 560
local FRAME_HEIGHT  = 480
local ROW_HEIGHT    = 20
local VISIBLE_ROWS  = 12

-- Track selected player in the list
local selectedPlayer = nil

-------------------------------------------------------------------------------
-- 0. STATIC POPUPS (Confirmation Dialogs)
-------------------------------------------------------------------------------
StaticPopupDialogs["DKP_CONFIRM_ACTION"] = {
    text = "%s",
    button1 = "Yes",
    button2 = "No",
    OnAccept = function(self, data)
        if data and data.callback then data.callback() end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

-------------------------------------------------------------------------------
-- 1. INITIALIZE THE ADMIN UI
--    Called from Core.lua when the local player is confirmed as an officer.
-------------------------------------------------------------------------------

function ADDON:InitAdminUI()
    -- Destroy and rebuild if it already exists (ensures code changes apply on reload)
    if self.adminFrame then
        self.adminFrame:Hide()
        self.adminFrame = nil
    end

    self:CreateAdminFrame()
    self:CreatePlayerList()
    self:CreateControlPanel()
    self:CreateSettingsPanel()
    self:CreateReservesPanel()
    self:CreateHistoryPanel()

    -- Set as the main frame for /dkpw toggle
    self.mainFrame = self.adminFrame
    
    -- Auto-refresh when item data arrives from server
    local refreshFrame = CreateFrame("Frame")
    refreshFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    refreshFrame:SetScript("OnEvent", function()
        if ADDON.adminFrame and ADDON.adminFrame:IsShown() then
            ADDON:UpdateReservesList()
        end
    end)

    self:DebugPrint("Admin UI initialized.")
end

--- Refresh the admin UI data (player list, totals).
function ADDON:RefreshAdminUI()
    if not self.adminFrame then return end
    self:UpdatePlayerList()
    self:UpdateReservesList()
    self:UpdateHistoryList()
end

-------------------------------------------------------------------------------
-- 2. MAIN ADMIN FRAME
-------------------------------------------------------------------------------

function ADDON:CreateAdminFrame()
    local f = CreateFrame("Frame", "DKPWarmaneAdminFrame", UIParent)
    f:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    f:SetPoint("CENTER", 0, 50)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()

    -- Background
    f:SetBackdrop({
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile     = true,
        tileSize = 32,
        edgeSize = 32,
        insets   = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.1, 0.95)

    -- Title bar
    local titleBg = f:CreateTexture(nil, "ARTWORK")
    titleBg:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    titleBg:SetSize(450, 64)
    titleBg:SetPoint("TOP", 0, 12)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", titleBg, "TOP", 0, -14)
    title:SetText("|cff00ccffWIU Loot|r — Officer Panel")
    f.title = title

    -- Close button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)

    -- Tab buttons at the top
    local tabWidth = math.floor((FRAME_WIDTH - 32) / 5)
    local playersTab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    playersTab:SetSize(tabWidth, 24)
    playersTab:SetPoint("TOPLEFT", 16, -32)
    playersTab:SetText("Players")
    playersTab:SetScript("OnClick", function()
        if f.playerListFrame then 
            f.playerListFrame:Show() 
            ADDON:UpdatePlayerList()
        end
        if f.settingsFrame then f.settingsFrame:Hide() end
        if f.reservesFrame then f.reservesFrame:Hide() end
        if f.historyFrame then f.historyFrame:Hide() end
        if DKPBidManagerFrame then DKPBidManagerFrame:Hide() end
        if f.controlPanel then f.controlPanel:Show() end
    end)
    f.playersTab = playersTab

    local settingsTab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    settingsTab:SetSize(tabWidth, 24)
    settingsTab:SetPoint("LEFT", playersTab, "RIGHT", 4, 0)
    settingsTab:SetText("Settings")
    settingsTab:SetScript("OnClick", function()
        if f.playerListFrame then f.playerListFrame:Hide() end
        if f.settingsFrame then f.settingsFrame:Show() end
        if f.reservesFrame then f.reservesFrame:Hide() end
        if f.historyFrame then f.historyFrame:Hide() end
        if DKPBidManagerFrame then DKPBidManagerFrame:Hide() end
        if f.controlPanel then f.controlPanel:Hide() end
    end)

    local reservesTab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    reservesTab:SetSize(tabWidth, 24)
    reservesTab:SetPoint("LEFT", settingsTab, "RIGHT", 4, 0)
    reservesTab:SetText("Reserves")
    reservesTab:SetScript("OnClick", function()
        if f.playerListFrame then f.playerListFrame:Hide() end
        if f.settingsFrame then f.settingsFrame:Hide() end
        if f.historyFrame then f.historyFrame:Hide() end
        if DKPBidManagerFrame then DKPBidManagerFrame:Hide() end
        if f.controlPanel then f.controlPanel:Hide() end
        if f.reservesFrame then 
            f.reservesFrame:Show() 
            ADDON:UpdateReservesList()
        end
    end)
    f.reservesTab = reservesTab

    local historyTab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    historyTab:SetSize(tabWidth, 24)
    historyTab:SetPoint("LEFT", reservesTab, "RIGHT", 4, 0)
    historyTab:SetText("History")
    historyTab:SetScript("OnClick", function()
        if f.playerListFrame then f.playerListFrame:Hide() end
        if f.settingsFrame then f.settingsFrame:Hide() end
        if f.reservesFrame then f.reservesFrame:Hide() end
        if DKPBidManagerFrame then DKPBidManagerFrame:Hide() end
        if f.controlPanel then f.controlPanel:Hide() end
        if f.historyFrame then 
            f.historyFrame:Show() 
            ADDON:UpdateHistoryList()
        end
    end)
    f.historyTab = historyTab

    local bidTab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    bidTab:SetSize(tabWidth, 24)
    bidTab:SetPoint("LEFT", historyTab, "RIGHT", 4, 0)
    bidTab:SetText("Bids")
    bidTab:SetScript("OnClick", function()
        if f.playerListFrame then f.playerListFrame:Hide() end
        if f.settingsFrame then f.settingsFrame:Hide() end
        if f.reservesFrame then f.reservesFrame:Hide() end
        if f.historyFrame then f.historyFrame:Hide() end
        if f.controlPanel then f.controlPanel:Hide() end
        ADDON:ShowBidManager()
    end)
    f.activeBidTab = bidTab

    -- Player count footer
    local footer = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    footer:SetPoint("BOTTOMLEFT", 16, 10)
    footer:SetTextColor(0.6, 0.6, 0.6)
    f.footer = footer

    -- Make it close on Escape
    tinsert(UISpecialFrames, "DKPWarmaneAdminFrame")

    self.adminFrame = f
end

-------------------------------------------------------------------------------
-- 3. PLAYER LIST (Scrollable)
--    Shows all tracked players and their DKP totals.
-------------------------------------------------------------------------------

function ADDON:CreatePlayerList()
    local parent = self.adminFrame

    local listFrame = CreateFrame("Frame", nil, parent)
    listFrame:SetPoint("TOPLEFT", 12, -60)
    listFrame:SetPoint("BOTTOMRIGHT", -12, 160)
    parent.playerListFrame = listFrame

    -- Column headers
    local headerBg = listFrame:CreateTexture(nil, "BACKGROUND")
    headerBg:SetTexture(0, 0, 0, 0.4)
    headerBg:SetPoint("TOPLEFT", 0, 0)
    headerBg:SetPoint("TOPRIGHT", 0, 0)
    headerBg:SetHeight(20)

    local nameHeader = listFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameHeader:SetPoint("TOPLEFT", 8, -4)
    nameHeader:SetText("|cffffcc00Player|r")

    local filterCheck = CreateFrame("CheckButton", "DKPWarmaneRaidFilterCheck", listFrame, "OptionsCheckButtonTemplate")
    filterCheck:SetSize(22, 22)
    filterCheck:SetPoint("TOPLEFT", 100, -2)
    local filterLabel = listFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    filterLabel:SetPoint("LEFT", filterCheck, "RIGHT", 0, 1)
    filterLabel:SetText("|cff999999Show Raid Only|r")

    parent.showRaidOnly = false
    filterCheck:SetScript("OnClick", function(self)
        parent.showRaidOnly = self:GetChecked() and true or false
        ADDON:UpdatePlayerList()
    end)

    local dkpHeader = listFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dkpHeader:SetPoint("TOPRIGHT", -24, -4)
    dkpHeader:SetText("|cffffcc00DKP|r")

    -- Scroll frame
    local scrollFrame = CreateFrame("ScrollFrame", "DKPAdminScrollFrame", listFrame, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 0, -20)
    scrollFrame:SetPoint("BOTTOMRIGHT", -24, 0)
    parent.scrollFrame = scrollFrame

    -- Create row buttons
    parent.rows = {}
    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Button", nil, listFrame)
        row:SetSize(listFrame:GetWidth() - 24, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", 0, -20 - (i - 1) * ROW_HEIGHT)

        -- Alternating row background
        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        if i % 2 == 0 then
            bg:SetTexture(1, 1, 1, 0.03)
        else
            bg:SetTexture(0, 0, 0, 0.02)
        end

        -- Highlight texture
        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetTexture(1, 1, 1, 0.1)

        -- Selected indicator
        local selected = row:CreateTexture(nil, "BORDER")
        selected:SetAllPoints()
        selected:SetTexture(0, 0.5, 1, 0.2)
        selected:Hide()
        row.selectedTex = selected

        -- Player name
        local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nameText:SetPoint("LEFT", 8, 0)
        nameText:SetJustifyH("LEFT")
        row.nameText = nameText

        -- DKP value
        local dkpText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        dkpText:SetPoint("RIGHT", -8, 0)
        dkpText:SetJustifyH("RIGHT")
        row.dkpText = dkpText

        -- Click handler
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            if button == "RightButton" then
                if self.playerName then
                    local name = self.playerName
                    StaticPopup_Show("DKP_CONFIRM_ACTION", "Are you sure you wish to permanently delete " .. name .. " from the database?", nil, {
                        callback = function()
                            if MyDKP_DB and MyDKP_DB.Points then
                                local oldPoints = MyDKP_DB.Points[name] or 0
                                MyDKP_DB.Points[name] = nil
                                
                                --ADDON:AddHistory({
                                --    player    = name,
                                --    delta     = -oldPoints,
                                --    reason    = "Record Deleted",
                                --    officer   = UnitName("player"),
                                --    timestamp = time(),
                                --})
                                
                                if ADDON.BroadcastDKPUpdate then
                                    ADDON:BroadcastDKPUpdate(name, -oldPoints, "Record Deleted")
                                end
                                
                                if selectedPlayer == name then
                                    selectedPlayer = nil
                                    if ADDON.adminFrame and ADDON.adminFrame.targetBox then
                                        ADDON.adminFrame.targetBox:SetText("")
                                    end
                                end
                                ADDON:UpdatePlayerList()
                                ADDON:Print("Deleted " .. name .. " from the database.")
                            end
                        end
                    })
                end
            else
                selectedPlayer = self.playerName
                ADDON:HighlightSelectedRow()
            end
        end)

        parent.rows[i] = row
    end

    -- Scroll handler
    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function()
            ADDON:UpdatePlayerList()
        end)
    end)

    -- Enable mouse wheel scrolling
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local scrollBar = _G[self:GetName() .. "ScrollBar"]
        if scrollBar then
            scrollBar:SetValue(scrollBar:GetValue() - (delta * ROW_HEIGHT * 3))
        end
    end)
end

--- Build a sorted list of players and update the visible rows.
function ADDON:UpdatePlayerList()
    if not self.adminFrame or not self.adminFrame.scrollFrame then return end

    -- Build sorted player list
    local sortedPlayers = {}
    local added = {}
    
    local showRaidOnly = self.adminFrame.showRaidOnly

    -- Pre-calculate raid members if filter is active
    local raidMembers = {}
    if showRaidOnly then
        local rCount = GetNumRaidMembers()
        local pCount = GetNumPartyMembers()
        if rCount > 0 then
            for i = 1, rCount do
                local name = GetRaidRosterInfo(i)
                if name then raidMembers[name] = true end
            end
        elseif pCount > 0 then
            for i = 1, pCount do
                local name = UnitName("party" .. i)
                if name then raidMembers[name] = true end
            end
            raidMembers[UnitName("player")] = true
        else
            -- Not in any group, just show self
            raidMembers[UnitName("player")] = true
        end
    end
    
    if MyDKP_DB and MyDKP_DB.Points then
        for name, pts in pairs(MyDKP_DB.Points) do
            if not showRaidOnly or raidMembers[name] then
                table.insert(sortedPlayers, { name = name, dkp = pts })
                added[name] = true
            end
        end
    end

    -- Add players with 0 DKP (either from Guild Roster or active Raid)
    if not showRaidOnly and ADDON.rosterCache then
        for name, _ in pairs(ADDON.rosterCache) do
            if not added[name] then
                table.insert(sortedPlayers, { name = name, dkp = 0 })
                added[name] = true
            end
        end
    elseif showRaidOnly then
        for name in pairs(raidMembers) do
            if not added[name] then
                table.insert(sortedPlayers, { name = name, dkp = 0 })
                added[name] = true
            end
        end
    end

    -- Sort by DKP descending
    table.sort(sortedPlayers, function(a, b)
        return a.dkp > b.dkp
    end)

    local totalPlayers = #sortedPlayers
    local scrollFrame = self.adminFrame.scrollFrame

    FauxScrollFrame_Update(scrollFrame, totalPlayers, VISIBLE_ROWS, ROW_HEIGHT)

    local offset = FauxScrollFrame_GetOffset(scrollFrame)

    for i = 1, VISIBLE_ROWS do
        local row = self.adminFrame.rows[i]
        local dataIndex = i + offset

        if dataIndex <= totalPlayers then
            local data = sortedPlayers[dataIndex]
            row.nameText:SetText(data.name)
            row.playerName = data.name

            -- Color-code DKP values
            if data.dkp >= 0 then
                row.dkpText:SetText("|cff00ff00" .. data.dkp .. "|r")
            else
                row.dkpText:SetText("|cffff4444" .. data.dkp .. "|r")
            end

            row:Show()
        else
            row:Hide()
        end
    end

    -- Update footer
    if self.adminFrame.footer then
        self.adminFrame.footer:SetText("Players: " .. totalPlayers .. "  |  Selected: " .. (selectedPlayer or "None"))
    end

    self:HighlightSelectedRow()
end

--- Highlight the currently selected player row.
function ADDON:HighlightSelectedRow()
    if not self.adminFrame or not self.adminFrame.rows then return end

    for _, row in ipairs(self.adminFrame.rows) do
        -- Only highlight if both playerName and selectedPlayer are non-nil
        if row.playerName and selectedPlayer and row.playerName == selectedPlayer then
            row.selectedTex:Show()
        else
            row.selectedTex:Hide()
        end
    end

    -- Also update the target box if we have one
    if self.adminFrame.targetBox and selectedPlayer then
        self.adminFrame.targetBox:SetText(selectedPlayer)
    end
end

-------------------------------------------------------------------------------
-- 4. CONTROL PANEL
--    Award/Deduct controls, quick actions, and text inputs.
-------------------------------------------------------------------------------

function ADDON:CreateControlPanel()
    local parent = self.adminFrame

    -- Control panel container — raised above the player list so inputs are clickable
    local cp = CreateFrame("Frame", nil, parent)
    cp:SetPoint("BOTTOMLEFT", 12, 28)
    cp:SetPoint("BOTTOMRIGHT", -12, 28)
    cp:SetHeight(128)
    cp:SetFrameLevel(parent:GetFrameLevel() + 10)
    cp:EnableMouse(true)
    parent.controlPanel = cp

    -- Solid background so clicks don't fall through to the list behind
    local cpBg = cp:CreateTexture(nil, "BACKGROUND")
    cpBg:SetAllPoints()
    cpBg:SetTexture(0.05, 0.05, 0.1, 0.95)

    -- Separator line
    local sep = cp:CreateTexture(nil, "ARTWORK")
    sep:SetTexture(1, 0.82, 0, 0.3)
    sep:SetSize(cp:GetWidth(), 1)
    sep:SetPoint("TOP", 0, 2)

    -- Row 1: Target Player + Amount + Reason inputs
    local targetLabel = cp:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    targetLabel:SetPoint("TOPLEFT", 0, -8)
    targetLabel:SetText("Target:")

    local targetBox = CreateFrame("EditBox", "DKPAdminTargetBox", cp, "InputBoxTemplate")
    targetBox:SetSize(90, 22)
    targetBox:SetPoint("LEFT", targetLabel, "RIGHT", 4, 0)
    targetBox:SetAutoFocus(false)
    targetBox:SetMaxLetters(20)
    targetBox:SetText("")
    targetBox:EnableMouse(true)
    targetBox:EnableKeyboard(true)
    targetBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    parent.targetBox = targetBox

    local amountLabel = cp:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    amountLabel:SetPoint("LEFT", targetBox, "RIGHT", 8, 0)
    amountLabel:SetText("Amt:")

    local amountBox = CreateFrame("EditBox", "DKPAdminAmountBox", cp, "InputBoxTemplate")
    amountBox:SetSize(50, 22)
    amountBox:SetPoint("LEFT", amountLabel, "RIGHT", 4, 0)
    amountBox:SetAutoFocus(false)
    amountBox:SetNumeric(true)
    amountBox:SetMaxLetters(6)
    amountBox:SetText("0")
    amountBox:EnableMouse(true)
    amountBox:EnableKeyboard(true)
    amountBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    parent.amountBox = amountBox

    local reasonLabel = cp:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    reasonLabel:SetPoint("LEFT", amountBox, "RIGHT", 8, 0)
    reasonLabel:SetText("Reason:")

    local reasonBox = CreateFrame("EditBox", "DKPAdminReasonBox", cp, "InputBoxTemplate")
    reasonBox:SetSize(120, 22)
    reasonBox:SetPoint("LEFT", reasonLabel, "RIGHT", 4, 0)
    reasonBox:SetAutoFocus(false)
    reasonBox:SetMaxLetters(80)
    reasonBox:SetText("")
    reasonBox:EnableMouse(true)
    reasonBox:EnableKeyboard(true)
    reasonBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    parent.reasonBox = reasonBox

    -- Helper: get the target player name from either the textbox or list selection
    local function GetTarget()
        local typed = targetBox:GetText():trim()
        if typed ~= "" then return typed end
        return selectedPlayer
    end

    -- Row 2: Award / Deduct / Raid Award buttons
    local awardBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    awardBtn:SetSize(90, 24)
    awardBtn:SetPoint("TOPLEFT", 0, -40)
    awardBtn:SetText("|cff00ff00Award|r")
    awardBtn:SetScript("OnClick", function()
        local target = GetTarget()
        local amount = tonumber(amountBox:GetText()) or 0
        local reason = reasonBox:GetText()
        if target and amount > 0 then
            local confirmMsg = string.format("Award |cff00ff00%d|r DKP to |cffffcc00%s|r for |cffffffff%s|r?", amount, target, reason ~= "" and reason or "Manual Award")
            StaticPopup_Show("DKP_CONFIRM_ACTION", confirmMsg, nil, {
                callback = function()
                    ADDON:AwardDKP(target, amount, reason)
                    ADDON:UpdatePlayerList()
                end
            })
        else
            ADDON:Print("|cffff4444Enter a target name and amount.|r")
        end
    end)

    local deductBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    deductBtn:SetSize(90, 24)
    deductBtn:SetPoint("LEFT", awardBtn, "RIGHT", 16, 0)
    deductBtn:SetText("|cffff4444Deduct|r")
    deductBtn:SetScript("OnClick", function()
        local target = GetTarget()
        local amount = tonumber(amountBox:GetText()) or 0
        local reason = reasonBox:GetText()
        if target and amount > 0 then
            local confirmMsg = string.format("Deduct |cffff4444%d|r DKP from |cffffcc00%s|r for |cffffffff%s|r?", amount, target, reason ~= "" and reason or "Manual Deduction")
            StaticPopup_Show("DKP_CONFIRM_ACTION", confirmMsg, nil, {
                callback = function()
                    ADDON:DeductDKP(target, amount, reason)
                    ADDON:UpdatePlayerList()
                end
            })
        else
            ADDON:Print("|cffff4444Enter a target name and amount.|r")
        end
    end)

    local raidAwardBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    raidAwardBtn:SetSize(120, 24)
    raidAwardBtn:SetPoint("LEFT", deductBtn, "RIGHT", 16, 0)
    raidAwardBtn:SetText("|cff00ff00Raid Award|r")
    raidAwardBtn:SetScript("OnClick", function()
        local amount = tonumber(amountBox:GetText()) or 0
        local reason = reasonBox:GetText()
        if amount > 0 then
            local confirmMsg = string.format("Award |cff00ff00%d|r DKP to |cffff8800EVERYONE|r in the group for |cffffffff%s|r?", amount, reason ~= "" and reason or "Group Award")
            StaticPopup_Show("DKP_CONFIRM_ACTION", confirmMsg, nil, {
                callback = function()
                    ADDON:AwardRaid(amount, reason)
                    ADDON:UpdatePlayerList()
                end
            })
        else
            ADDON:Print("|cffff4444Enter an amount greater than 0.|r")
        end
    end)

    local raidDeductBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    raidDeductBtn:SetSize(120, 24)
    raidDeductBtn:SetPoint("LEFT", raidAwardBtn, "RIGHT", 16, 0)
    raidDeductBtn:SetText("|cffff4444Raid Deduct|r")
    raidDeductBtn:SetScript("OnClick", function()
        local amount = tonumber(amountBox:GetText()) or 0
        local reason = reasonBox:GetText()
        if amount > 0 then
            local confirmMsg = string.format("Deduct |cffff4444%d|r DKP from |cffff8800EVERYONE|r in the group for |cffffffff%s|r?", amount, reason ~= "" and reason or "Group Deduction")
            StaticPopup_Show("DKP_CONFIRM_ACTION", confirmMsg, nil, {
                callback = function()
                    ADDON:DeductRaid(amount, reason)
                    ADDON:UpdatePlayerList()
                end
            })
        else
            ADDON:Print("|cffff4444Enter an amount greater than 0.|r")
        end
    end)

    -- Row 3: Quick action buttons
    local quickLabel = cp:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    quickLabel:SetPoint("TOPLEFT", 0, -74)
    quickLabel:SetText("|cffffcc00Quick:|r")

    local onTimeBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    onTimeBtn:SetSize(120, 24)
    onTimeBtn:SetPoint("LEFT", quickLabel, "RIGHT", 12, 0)
    onTimeBtn:SetText("On-Time Bonus")
    onTimeBtn:SetScript("OnClick", function()
        local bonus = MyDKP_DB.Settings.onTimeBonus or 10
        ADDON:AwardRaid(bonus, "On-Time Bonus")
        ADDON:UpdatePlayerList()
    end)

    local bossKillBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    bossKillBtn:SetSize(100, 24)
    bossKillBtn:SetPoint("LEFT", onTimeBtn, "RIGHT", 16, 0)
    bossKillBtn:SetText("Boss Kill")
    bossKillBtn:SetScript("OnClick", function()
        local bonus = MyDKP_DB.Settings.bossKillDKP or 15
        ADDON:AwardRaid(bonus, "Boss Kill")
        ADDON:UpdatePlayerList()
    end)

    local raidEndBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    raidEndBtn:SetSize(100, 24)
    raidEndBtn:SetPoint("LEFT", bossKillBtn, "RIGHT", 16, 0)
    raidEndBtn:SetText("Raid End")
    raidEndBtn:SetScript("OnClick", function()
        local bonus = MyDKP_DB.Settings.raidEndBonus or 5
        ADDON:AwardRaid(bonus, "Raid End Bonus")
        ADDON:UpdatePlayerList()
    end)

    -- Row 4: Bidding & Import buttons
    local bidBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    bidBtn:SetSize(110, 24)
    bidBtn:SetPoint("TOPLEFT", 0, -108)
    bidBtn:SetText("|cffff8800Start Bid|r")
    bidBtn:SetScript("OnClick", function()
        if ADDON.ShowBidStartDialog then
            ADDON:ShowBidStartDialog()
        else
            ADDON:Print("|cffff4444Bidding module not loaded.|r")
        end
    end)

    local importBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    importBtn:SetSize(110, 24)
    importBtn:SetPoint("LEFT", bidBtn, "RIGHT", 16, 0)
    importBtn:SetText("Import CSV")
    importBtn:SetScript("OnClick", function()
        if ADDON.ShowImportFrame then
            ADDON:ShowImportFrame()
        else
            ADDON:Print("|cffff4444Import module not loaded.|r")
        end
    end)

    local syncBtn = CreateFrame("Button", nil, cp, "UIPanelButtonTemplate")
    syncBtn:SetSize(110, 24)
    syncBtn:SetPoint("LEFT", importBtn, "RIGHT", 16, 0)
    syncBtn:SetText("Broadcast All")
    syncBtn:SetScript("OnClick", function()
        if ADDON.BroadcastFullUpdate then
            ADDON:BroadcastFullUpdate()
            ADDON:Print("Full broadcast sent to raid.")
        end
    end)


    
    cp:SetScript("OnHide", function()
        if parent.targetBox then parent.targetBox:ClearFocus() end
        if parent.amountBox then parent.amountBox:ClearFocus() end
        if parent.reasonBox then parent.reasonBox:ClearFocus() end
    end)
end

-------------------------------------------------------------------------------
-- 5. SETTINGS PANEL
--    Configure default DKP values for boss kill, on-time, etc.
-------------------------------------------------------------------------------

function ADDON:ShowImportDKPFrame()
    if not self.adminFrame.importDkpFrame then
        local parent = self.adminFrame
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(400, 300)
        f:SetPoint("CENTER", 0, 0)
        f:SetFrameStrata("DIALOG")
        f:EnableMouse(true)
        
        f:SetBackdrop({
            bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.1, 0.95)

        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOP", 0, -16)
        title:SetText("Import (Overwrite) DKP from CSV")

        local inst = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        inst:SetPoint("TOP", 0, -40)
        inst:SetText("|cffff4444WARNING:|r This will OVERWRITE all current DKP!")

        local closeBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        closeBtn:SetSize(80, 26)
        closeBtn:SetPoint("BOTTOMRIGHT", -20, 16)
        closeBtn:SetText("Cancel")
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local sf = CreateFrame("ScrollFrame", "DKPImportDataScrollFrame", f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 20, -70)
        sf:SetPoint("BOTTOMRIGHT", -40, 50)

        local editBox = CreateFrame("EditBox", "DKPImportDataEditBox", sf)
        editBox:SetMultiLine(true)
        editBox:SetAutoFocus(true)
        editBox:SetFontObject(ChatFontNormal)
        editBox:SetSize(sf:GetWidth(), 500)
        editBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        sf:SetScrollChild(editBox)
        
        f.editBox = editBox

        local runBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        runBtn:SetSize(120, 26)
        runBtn:SetPoint("RIGHT", closeBtn, "LEFT", -10, 0)
        runBtn:SetText("|cff00ff00Overwrite DB|r")
        runBtn:SetScript("OnClick", function()
            local text = f.editBox:GetText()
            if not text or text:trim() == "" then return end
            
            local playersImported = 0
            MyDKP_DB.Points = {} -- WIPE CURRENT DB!
            
            for line in text:gmatch("[^\r\n]+") do
                line = line:trim()
                if line ~= "" then
                    -- Match Name (no spaces/commas), then any number of spaces/tabs/commas, then a number
                    local p, d = string.match(line, "^([^,%s\t]+)[,%s\t]+([-0-9]+)")
                    if p and d then
                        p = p:trim()
                        if p:lower() ~= "player" then -- skip header
                            p = ADDON:NormalizeName(p)
                            MyDKP_DB.Points[p] = tonumber(d) or 0
                            playersImported = playersImported + 1
                        end
                    end
                end
            end
            
            f:Hide()
            ADDON:Print("|cff00ff00Successfully overwritten " .. playersImported .. " players' DKP.|r")
            
            -- Log import to history
            --ADDON:AddHistory({
            --    player = UnitName("player"),
            --    delta = 0,
            --    reason = "DKP Imported/Overwritten (" .. playersImported .. " players)",
            --})
            if ADDON.UpdatePlayerList then ADDON:UpdatePlayerList() end
            if ADDON.UpdateHistoryList then ADDON:UpdateHistoryList() end
            
            -- Broadcast full DKP data to all raid/party members + officers
            if ADDON.SendMsg then
                local channel = ADDON:GetOptimalChannel()
                
                -- Send full Points table
                ADDON:SendMsg("SYNC_POINTS", MyDKP_DB.Points or {}, channel)
                
                -- Send last 50 history entries
                local history = {}
                local startIdx = math.max(1, #MyDKP_DB.HistoryLog - 49)
                for i = startIdx, #MyDKP_DB.HistoryLog do
                    table.insert(history, MyDKP_DB.HistoryLog[i])
                end
                ADDON:SendMsg("SYNC_HISTORY", history, channel)
                
                -- Send reserves
                ADDON:SendMsg("RESERVES_SYNC", MyDKP_DB.SoftReserves or {}, channel)
                
                -- Also whisper directly to each officer
                if ADDON.WhisperToOfficers then
                    ADDON:WhisperToOfficers("SYNC_POINTS", MyDKP_DB.Points or {})
                    ADDON:WhisperToOfficers("SYNC_HISTORY", history)
                    ADDON:WhisperToOfficers("RESERVES_SYNC", MyDKP_DB.SoftReserves or {})
                end
                
                ADDON:Print("|cff00ff00Full DKP + History broadcast sent to group.|r")
            end
        end)

        parent.importDkpFrame = f
    end

    local f = self.adminFrame.importDkpFrame
    f.editBox:SetText("")
    f:Show()
end

-------------------------------------------------------------------------------
-- 6. SETTINGS PANEL
--    Configure default DKP values for boss kill, on-time, etc.
-------------------------------------------------------------------------------

function ADDON:ShowExportCSVFrame()
    if not self.adminFrame.exportFrame then
        local parent = self.adminFrame
        local f = CreateFrame("Frame", nil, parent)
        f:SetSize(400, 300)
        f:SetPoint("CENTER", 0, 0)
        f:SetFrameStrata("DIALOG")
        f:EnableMouse(true)
        
        f:SetBackdrop({
            bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.1, 0.95)

        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOP", 0, -16)
        title:SetText("Export DKP to CSV")

        local inst = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        inst:SetPoint("TOP", 0, -40)
        inst:SetText("Press Ctrl+C to copy your DKP list!")

        local closeBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        closeBtn:SetSize(100, 26)
        closeBtn:SetPoint("BOTTOM", 0, 16)
        closeBtn:SetText("Close")
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local sf = CreateFrame("ScrollFrame", "DKPExportScrollFrame", f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 20, -70)
        sf:SetPoint("BOTTOMRIGHT", -40, 50)

        local editBox = CreateFrame("EditBox", "DKPExportEditBox", sf)
        editBox:SetMultiLine(true)
        editBox:SetAutoFocus(true)
        editBox:SetFontObject(ChatFontNormal)
        editBox:SetSize(sf:GetWidth(), 500)
        editBox:SetScript("OnEscapePressed", function(self) f:Hide() end)
        editBox:SetScript("OnCursorChanged", function(self)
            if self:HasFocus() then self:HighlightText() end
        end)
        sf:SetScrollChild(editBox)

        f.editBox = editBox
        parent.exportFrame = f
    end

    local f = self.adminFrame.exportFrame
    
    -- Generate CSV String
    local dataLines = {}
    if MyDKP_DB and MyDKP_DB.Points then
        for player, dkp in pairs(MyDKP_DB.Points) do
            table.insert(dataLines, string.format("%s, %d", player, dkp))
        end
    end
    table.sort(dataLines)
    table.insert(dataLines, 1, "Player, DKP")

    local csvString = table.concat(dataLines, "\n")
    
    f.editBox:SetText(csvString)
    f.editBox:HighlightText()
    f:Show()

    -- Log export to history
    local playerCount = #dataLines - 1 -- minus header
    --ADDON:AddHistory({
    --    player = UnitName("player"),
    --    delta = 0,
    --    reason = "DKP Exported (" .. playerCount .. " players)",
    --})
    if ADDON.UpdateHistoryList then ADDON:UpdateHistoryList() end
end

-------------------------------------------------------------------------------
-- 6. SETTINGS PANEL
--    Configure default DKP values for boss kill, on-time, etc.
-------------------------------------------------------------------------------

function ADDON:CreateSettingsPanel()
    local parent = self.adminFrame

    local sf = CreateFrame("Frame", nil, parent)
    sf:SetPoint("TOPLEFT", 12, -60)
    sf:SetPoint("BOTTOMRIGHT", -12, 28)
    sf:Hide()
    parent.settingsFrame = sf
    
    -- Sub-Tabs Nav
    local mainTabBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    mainTabBtn:SetSize(100, 22)
    mainTabBtn:SetPoint("TOPLEFT", 8, -4)
    mainTabBtn:SetText("Main Settings")

    local msgTabBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    msgTabBtn:SetSize(100, 22)
    msgTabBtn:SetPoint("LEFT", mainTabBtn, "RIGHT", 4, 0)
    msgTabBtn:SetText("Messages")

    local dkpTabBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    dkpTabBtn:SetSize(100, 22)
    dkpTabBtn:SetPoint("LEFT", msgTabBtn, "RIGHT", 4, 0)
    dkpTabBtn:SetText("DKP Data")

    local gearTabBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    gearTabBtn:SetSize(100, 22)
    gearTabBtn:SetPoint("LEFT", dkpTabBtn, "RIGHT", 4, 0)
    gearTabBtn:SetText("Gear Cache")

    -- Four Containers
    local mainSf = CreateFrame("Frame", nil, sf)
    mainSf:SetPoint("TOPLEFT", 0, -30)
    mainSf:SetPoint("BOTTOMRIGHT", 0, 0)

    local msgSf = CreateFrame("Frame", nil, sf)
    msgSf:SetPoint("TOPLEFT", 0, -30)
    msgSf:SetPoint("BOTTOMRIGHT", 0, 0)
    msgSf:Hide()

    local dkpSf = CreateFrame("Frame", nil, sf)
    dkpSf:SetPoint("TOPLEFT", 0, -30)
    dkpSf:SetPoint("BOTTOMRIGHT", 0, 0)
    dkpSf:Hide()

    local gearSf = CreateFrame("Frame", nil, sf)
    gearSf:SetPoint("TOPLEFT", 0, -30)
    gearSf:SetPoint("BOTTOMRIGHT", 0, 0)
    gearSf:Hide()

    mainTabBtn:SetScript("OnClick", function() mainSf:Show(); msgSf:Hide(); dkpSf:Hide(); gearSf:Hide() end)
    msgTabBtn:SetScript("OnClick", function() mainSf:Hide(); msgSf:Show(); dkpSf:Hide(); gearSf:Hide() end)
    dkpTabBtn:SetScript("OnClick", function() mainSf:Hide(); msgSf:Hide(); dkpSf:Show(); gearSf:Hide() end)
    gearTabBtn:SetScript("OnClick", function() mainSf:Hide(); msgSf:Hide(); dkpSf:Hide(); gearSf:Show() end)

    ---------------------------------------------------------------------------
    -- MAIN SETTINGS SUB-PANEL
    ---------------------------------------------------------------------------
    local scrollFrame = CreateFrame("ScrollFrame", "DKPSettingsScrollFrame", mainSf, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 0, 0)
    scrollFrame:SetPoint("BOTTOMRIGHT", -26, 40) 

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(400, 500) 
    scrollFrame:SetScrollChild(scrollChild)

    local title = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 8, -8)
    title:SetText("|cffffcc00Settings|r")

    local function CreateSettingRow(labelText, yOffset, key, defaultVal)
        local label = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetPoint("TOPLEFT", 8, yOffset)
        label:SetText(labelText)

        local boxName = "DKPW_SettingBox_" .. tostring(key):gsub("%s+", "")
        local box = CreateFrame("EditBox", boxName, scrollChild, "InputBoxTemplate")
        box:SetSize(60, 22)
        box:SetPoint("TOPLEFT", 120, yOffset + 2)
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetMaxLetters(6)
        box:SetText(tostring(MyDKP_DB.Settings[key] or defaultVal))

        box:SetScript("OnEnterPressed", function(self)
            MyDKP_DB.Settings[key] = tonumber(self:GetText()) or defaultVal
            self:ClearFocus()
            ADDON:Print(labelText .. " set to " .. MyDKP_DB.Settings[key])
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
        box:SetScript("OnEditFocusLost", function(self)
            MyDKP_DB.Settings[key] = tonumber(self:GetText()) or defaultVal
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
        return box
    end

    CreateSettingRow("Boss Kill DKP:", -40, "bossKillDKP", 15)
    CreateSettingRow("On-Time Bonus:", -70, "onTimeBonus", 10)
    CreateSettingRow("Raid End Bonus:", -100, "raidEndBonus", 5)
    CreateSettingRow("Roll Timer (s):", -130, "rollTimer", 15)
    CreateSettingRow("Auto Bid Timer (s):", -160, "bidTimer", 10)
    CreateSettingRow("Phase Delay (s):", -190, "autoPhaseDelay", 3)

    -- Debug Window Toggle
    local dbgCheck = CreateFrame("CheckButton", "DKPW_DebugWindowCheck", scrollChild, "UICheckButtonTemplate")
    dbgCheck:SetPoint("TOPLEFT", 8, -220)
    dbgCheck:SetSize(26, 26)
    local dbgCheckLabel = dbgCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    dbgCheckLabel:SetPoint("LEFT", dbgCheck, "RIGHT", 4, 0)
    dbgCheckLabel:SetText("|cff00ccffShow Debug Window|r")

    if MyDKP_DB.Settings.showDebugWindow == nil then MyDKP_DB.Settings.showDebugWindow = false end
    dbgCheck:SetChecked(MyDKP_DB.Settings.showDebugWindow)

    dbgCheck:SetScript("OnClick", function(self)
        MyDKP_DB.Settings.showDebugWindow = self:GetChecked() and true or false
        if DKPWarmaneDebugFrame then
            if MyDKP_DB.Settings.showDebugWindow then
                DKPWarmaneDebugFrame:Show()
            else
                DKPWarmaneDebugFrame:Hide()
            end
        end
    end)

    -- Trade Timer Toggle
    local tradeTimerCheck = CreateFrame("CheckButton", "DKPW_TradeTimerCheck", scrollChild, "UICheckButtonTemplate")
    tradeTimerCheck:SetPoint("TOPLEFT", 8, -250)
    tradeTimerCheck:SetSize(26, 26)
    local tradeTimerLabel = tradeTimerCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    tradeTimerLabel:SetPoint("LEFT", tradeTimerCheck, "RIGHT", 4, 0)
    tradeTimerLabel:SetText("|cff00ccffShow Trade Timers|r")

    if MyDKP_DB.Settings.showTradeTimer == nil then MyDKP_DB.Settings.showTradeTimer = true end
    tradeTimerCheck:SetChecked(MyDKP_DB.Settings.showTradeTimer)

    tradeTimerCheck:SetScript("OnClick", function(self)
        MyDKP_DB.Settings.showTradeTimer = self:GetChecked() and true or false
        if ADDON.ToggleTradeTimer then ADDON:ToggleTradeTimer() end
    end)

    -- Test Trade Timer Button
    local testTradeTimerBtn = CreateFrame("Button", "DKPW_TestTradeTimerBtn", scrollChild, "UIPanelButtonTemplate")
    testTradeTimerBtn:SetSize(120, 22)
    testTradeTimerBtn:SetPoint("LEFT", tradeTimerLabel, "RIGHT", 20, 0)
    testTradeTimerBtn:SetText("Test Timer")
    testTradeTimerBtn:SetScript("OnClick", function()
        if ADDON.AddTestTradeItem then ADDON:AddTestTradeItem() end
    end)

    -- Clear Test Button
    local clearTradeTimerBtn = CreateFrame("Button", "DKPW_ClearTradeTimerBtn", scrollChild, "UIPanelButtonTemplate")
    clearTradeTimerBtn:SetSize(120, 22)
    clearTradeTimerBtn:SetPoint("LEFT", testTradeTimerBtn, "RIGHT", 10, 0)
    clearTradeTimerBtn:SetText("Clear Test")
    clearTradeTimerBtn:SetScript("OnClick", function()
        if ADDON.ClearTestItems then ADDON:ClearTestItems() end
    end)

    -- Announce Trade Toggle
    local announceTradeCheck = CreateFrame("CheckButton", "DKPW_AnnounceTradeCheck", scrollChild, "UICheckButtonTemplate")
    announceTradeCheck:SetPoint("TOPLEFT", 8, -275)
    announceTradeCheck:SetSize(26, 26)
    local announceTradeLabel = announceTradeCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    announceTradeLabel:SetPoint("LEFT", announceTradeCheck, "RIGHT", 4, 0)
    announceTradeLabel:SetText("|cff00ccffAnnounce Loot Trades|r")

    if MyDKP_DB.Settings.announceTrade == nil then MyDKP_DB.Settings.announceTrade = true end
    announceTradeCheck:SetChecked(MyDKP_DB.Settings.announceTrade)

    announceTradeCheck:SetScript("OnClick", function(self)
        MyDKP_DB.Settings.announceTrade = self:GetChecked() and true or false
    end)

    -- Allow Raiders View All DKP Toggle
    local viewAllDkpCheck = CreateFrame("CheckButton", "DKPW_ViewAllDkpCheck", scrollChild, "UICheckButtonTemplate")
    viewAllDkpCheck:SetPoint("TOPLEFT", 8, -270)
    viewAllDkpCheck:SetSize(26, 26)
    local viewAllDkpLabel = viewAllDkpCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    viewAllDkpLabel:SetPoint("LEFT", viewAllDkpCheck, "RIGHT", 4, 0)
    viewAllDkpLabel:SetText("|cff00ccffAllow Raiders to view all DKP (requires sync)|r")

    if MyDKP_DB.Settings.allowRaidersViewAllDKP == nil then MyDKP_DB.Settings.allowRaidersViewAllDKP = false end
    viewAllDkpCheck:SetChecked(MyDKP_DB.Settings.allowRaidersViewAllDKP)

    viewAllDkpCheck:SetScript("OnClick", function(self)
        MyDKP_DB.Settings.allowRaidersViewAllDKP = self:GetChecked() and true or false
        if ADDON.BroadcastSettings then 
            ADDON:BroadcastSettings() 
        end
    end)

    -- Default item prices section
    local pricesTitle = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    pricesTitle:SetPoint("TOPLEFT", 8, -315)
    pricesTitle:SetText("|cffffcc00Default Item Prices|r")

    local priceCategories = { "Trinket", "Armor", "Weapon 1H", "Weapon 2H", "Ranged", "Relic", "Jewelry", "Other" }
    for idx, cat in ipairs(priceCategories) do
        local yOff = -345 - (idx - 1) * 30
        local label = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetPoint("TOPLEFT", 8, yOff)
        label:SetText(cat .. ":")

        local boxName = "DKPW_PriceBox_" .. tostring(cat):gsub("%s+", "")
        local box = CreateFrame("EditBox", boxName, scrollChild, "InputBoxTemplate")
        box:SetSize(60, 22)
        box:SetPoint("TOPLEFT", 120, yOff + 2) 
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetMaxLetters(6)
        box:SetText(tostring(MyDKP_DB.Settings.defaultPrices[cat] or 50))

        box:SetScript("OnEnterPressed", function(self)
            MyDKP_DB.Settings.defaultPrices[cat] = tonumber(self:GetText()) or 50
            self:ClearFocus()
            ADDON:Print(cat .. " price set to " .. MyDKP_DB.Settings.defaultPrices[cat])
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
        box:SetScript("OnEditFocusLost", function(self)
            MyDKP_DB.Settings.defaultPrices[cat] = tonumber(self:GetText()) or 50
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
    end

    ---------------------------------------------------------------------------
    -- MESSAGES SUB-PANEL
    ---------------------------------------------------------------------------
    local msgScroll = CreateFrame("ScrollFrame", "DKPMsgScrollFrame", msgSf, "UIPanelScrollFrameTemplate")
    msgScroll:SetPoint("TOPLEFT", 0, 0)
    msgScroll:SetPoint("BOTTOMRIGHT", -26, 40)

    local msgChild = CreateFrame("Frame", nil, msgScroll)
    msgChild:SetSize(400, 750)
    msgScroll:SetScrollChild(msgChild)

    local msgTitle = msgChild:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    msgTitle:SetPoint("TOPLEFT", 8, -8)
    msgTitle:SetText("|cffffcc00Auto Announcement Templates|r")
    
    local function CreateMsgRow(labelText, yOffset, key, defaultVal)
        local label = msgChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetPoint("TOPLEFT", 8, yOffset)
        label:SetText(labelText)

        local boxName = "DKPW_MsgBox_" .. tostring(key)
        local box = CreateFrame("EditBox", boxName, msgChild, "InputBoxTemplate")
        box:SetSize(350, 22)
        box:SetPoint("TOPLEFT", 8, yOffset - 18)
        box:SetAutoFocus(false)
        -- Ensure Messages exists
        if not MyDKP_DB.Settings.Messages then MyDKP_DB.Settings.Messages = {} end
        
        local currentVal = MyDKP_DB.Settings.Messages[key]
        if not currentVal or currentVal == "" then currentVal = defaultVal end
        box:SetText(currentVal)

        box:SetScript("OnEnterPressed", function(self)
            local txt = self:GetText()
            if txt == "" then 
                txt = defaultVal 
                self:SetText(txt)
            end
            MyDKP_DB.Settings.Messages[key] = txt
            self:ClearFocus()
            ADDON:Print("Message template saved!")
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
        box:SetScript("OnEditFocusLost", function(self)
            local txt = self:GetText()
            if txt == "" then 
                txt = defaultVal 
                self:SetText(txt)
            end
            MyDKP_DB.Settings.Messages[key] = txt
            if ADDON.BroadcastSettings then ADDON:BroadcastSettings() end
        end)
    end

    CreateMsgRow("Bid Start (uses {item}, {minBid}):", -40, "msgBidStart", "{item} is up for bid! Min bid: {minBid} DKP.")
    CreateMsgRow("SR Roll Start (uses {item}):", -100, "msgSRStart", "Please /roll for {item} (Soft Reserve)!")
    CreateMsgRow("MS Roll Start (uses {item}):", -160, "msgMSStart", "Please /roll for {item} (Main Spec)!")
    CreateMsgRow("OS Roll Start (uses {item}):", -220, "msgOSStart", "Please /roll for {item} (Off Spec)!")
    CreateMsgRow("SR Rolls Closed (uses {item}):", -280, "msgSRClosed", "Soft Reserve rolls CLOSED for {item}!")
    CreateMsgRow("MS Rolls Closed (uses {item}):", -340, "msgMSClosed", "Main Spec rolls CLOSED for {item}!")
    CreateMsgRow("OS Rolls Closed (uses {item}):", -400, "msgOSClosed", "Off Spec rolls CLOSED for {item}!")
    CreateMsgRow("Countdown (uses {timer}):", -460, "msgCountdown", "You have {timer} seconds to roll!")
    CreateMsgRow("Winner Announced (uses {winner}, {item}, {amount}):", -520, "msgWinner", "{winner} has won {item} for {amount}!")
    CreateMsgRow("Missing SRs (uses {names}):", -580, "msgMissingSR", "Missing Soft Reserves: {names}")
    CreateMsgRow("Phase Delay (uses {phase}, {delay}):", -640, "msgPhaseDelay", "No {phase} rolls detected. Transitioning in {delay} sec...")

    -- Shared Sync Settings button 
    local syncBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    syncBtn:SetSize(120, 26)
    syncBtn:SetPoint("BOTTOMRIGHT", -8, 8)
    syncBtn:SetText("Sync Settings")
    syncBtn:SetScript("OnClick", function()
        if ADDON.BroadcastSettings then
            ADDON:BroadcastSettings()
        end
    end)

    ---------------------------------------------------------------------------
    -- DKP DATA SUB-PANEL
    ---------------------------------------------------------------------------
    local dkpTitle = dkpSf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    dkpTitle:SetPoint("TOPLEFT", 8, -8)
    dkpTitle:SetText("|cffffcc00DKP Data Management|r")

    local dkpDesc = dkpSf:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    dkpDesc:SetPoint("TOPLEFT", 8, -32)
    dkpDesc:SetPoint("TOPRIGHT", -8, -32)
    dkpDesc:SetJustifyH("LEFT")
    dkpDesc:SetText("Mass import and export the entire guild's DKP pool.\nData is processed in a standard spreadsheet format (Player Name, DKP count).")

    local exportDkpBtn = CreateFrame("Button", nil, dkpSf, "UIPanelButtonTemplate")
    exportDkpBtn:SetSize(160, 26)
    exportDkpBtn:SetPoint("TOPLEFT", 8, -80)
    exportDkpBtn:SetText("Export DKP to CSV")
    exportDkpBtn:SetScript("OnClick", function() ADDON:ShowExportCSVFrame() end)

    local importDkpBtn = CreateFrame("Button", nil, dkpSf, "UIPanelButtonTemplate")
    importDkpBtn:SetSize(160, 26)
    importDkpBtn:SetPoint("TOPLEFT", 8, -120)
    importDkpBtn:SetText("|cffff4444Import DKP from CSV|r")
    importDkpBtn:SetScript("OnClick", function() ADDON:ShowImportDKPFrame() end)

    ---------------------------------------------------------------------------
    -- GEAR CACHE SUB-PANEL
    ---------------------------------------------------------------------------
    local gearTitle = gearSf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    gearTitle:SetPoint("TOPLEFT", 8, -8)
    gearTitle:SetText("|cffffcc00Gear Scanner|r")

    local gearDesc = gearSf:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    gearDesc:SetPoint("TOPLEFT", 8, -32)
    gearDesc:SetPoint("TOPRIGHT", -8, -32)
    gearDesc:SetJustifyH("LEFT")
    gearDesc:SetText("Inspect and cache every raid member's equipment.\nShift+Click the minimap button to scan, or use the button below.")

    local scanBtn = CreateFrame("Button", nil, gearSf, "UIPanelButtonTemplate")
    scanBtn:SetSize(160, 26)
    scanBtn:SetPoint("TOPLEFT", 8, -80)
    scanBtn:SetText("|cff00ff00Scan Group|r")
    scanBtn:SetScript("OnClick", function()
        if ADDON.TriggerGearScan then
            ADDON:TriggerGearScan()
        else
            ADDON:Print("|cffff4444GearScan module not loaded.|r")
        end
    end)

    local viewGearBtn = CreateFrame("Button", nil, gearSf, "UIPanelButtonTemplate")
    viewGearBtn:SetSize(160, 26)
    viewGearBtn:SetPoint("TOPLEFT", 8, -120)
    viewGearBtn:SetText("View Gear Cache")
    viewGearBtn:SetScript("OnClick", function() ADDON:ShowGearViewer() end)

    -- =========================================================================
    -- BiS LOOT ANNOUNCER SECTION
    -- =========================================================================
    local bisTitle = gearSf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    bisTitle:SetPoint("TOPLEFT", 8, -170)
    bisTitle:SetText("|cffffcc00BiS Loot Announcer|r")

    local bisDesc = gearSf:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bisDesc:SetPoint("TOPLEFT", 8, -190)
    bisDesc:SetPoint("TOPRIGHT", -8, -190)
    bisDesc:SetJustifyH("LEFT")
    bisDesc:SetText("When enabled, automatically checks every looted item against\nthe BiS database and announces upgrades for raid members.")

    -- Enable/Disable Checkbox
    local bisCheck = CreateFrame("CheckButton", "DKPW_BiSAnnounceCheck", gearSf, "UICheckButtonTemplate")
    bisCheck:SetPoint("TOPLEFT", 8, -230)
    bisCheck:SetSize(26, 26)
    local bisCheckLabel = bisCheck:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    bisCheckLabel:SetPoint("LEFT", bisCheck, "RIGHT", 4, 0)
    bisCheckLabel:SetText("|cff00ff00Enable BiS Announcer|r")

    -- Init the saved setting
    if MyDKP_DB and MyDKP_DB.Settings then
        if MyDKP_DB.Settings.BiSAnnounce == nil then
            MyDKP_DB.Settings.BiSAnnounce = false
        end
        bisCheck:SetChecked(MyDKP_DB.Settings.BiSAnnounce)
    end

    bisCheck:SetScript("OnClick", function(self)
        if not MyDKP_DB then return end
        if not MyDKP_DB.Settings then MyDKP_DB.Settings = {} end
        MyDKP_DB.Settings.BiSAnnounce = self:GetChecked() and true or false
        if MyDKP_DB.Settings.BiSAnnounce then
            ADDON:Print("|cff00ff00BiS Loot Announcer ENABLED.|r Looted items will be checked.")
        else
            ADDON:Print("|cffff4444BiS Loot Announcer DISABLED.|r")
        end
    end)

    -- Test BiS Button
    local testBisBtn = CreateFrame("Button", nil, gearSf, "UIPanelButtonTemplate")
    testBisBtn:SetSize(160, 26)
    testBisBtn:SetPoint("TOPLEFT", 8, -265)
    testBisBtn:SetText("|cffff8800Test BiS (Item 50400)|r")
    testBisBtn:SetScript("OnClick", function()
        SlashCmdList["DKPBISTEST"]("50400")
    end)

    local testDesc = gearSf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    testDesc:SetPoint("TOPLEFT", 8, -295)
    testDesc:SetPoint("TOPRIGHT", -8, -295)
    testDesc:SetJustifyH("LEFT")
    testDesc:SetText("Simulates a loot drop of Nibelung (ID: 50400).\nUse |cff00ccff/bistest <itemID>|r in chat to test any item.")
end

-------------------------------------------------------------------------------
-- 6. RESERVES LIST
-------------------------------------------------------------------------------
function ADDON:CreateReservesPanel()
    local parent = self.adminFrame

    local sf = CreateFrame("Frame", nil, parent)
    sf:SetPoint("TOPLEFT", 12, -60)
    sf:SetPoint("BOTTOMRIGHT", -12, 160)
    sf:Hide()
    parent.reservesFrame = sf

    -- Column headers
    local headerBg = sf:CreateTexture(nil, "BACKGROUND")
    headerBg:SetTexture(0, 0, 0, 0.4)
    headerBg:SetPoint("TOPLEFT", 0, 0)
    headerBg:SetPoint("TOPRIGHT", 0, 0)
    headerBg:SetHeight(20)

    local nameHeader = sf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameHeader:SetPoint("TOPLEFT", 8, -4)
    nameHeader:SetWidth(120)
    nameHeader:SetJustifyH("LEFT")
    nameHeader:SetText("|cffffcc00Player|r")

    local itemHeader = sf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    itemHeader:SetPoint("LEFT", nameHeader, "RIGHT", 8, 0)
    itemHeader:SetWidth(260)
    itemHeader:SetJustifyH("LEFT")
    itemHeader:SetText("|cffffcc00Item Reserved|r")

    local noteHeader = sf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    noteHeader:SetPoint("LEFT", itemHeader, "RIGHT", 8, 0)
    noteHeader:SetWidth(160)
    noteHeader:SetJustifyH("LEFT")
    noteHeader:SetText("|cffffcc00Notes|r")

    -- Scroll frame
    local scrollFrame = CreateFrame("ScrollFrame", "DKPReservesScrollFrame", sf, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 0, -20)
    scrollFrame:SetPoint("BOTTOMRIGHT", -24, 0)
    sf.scrollFrame = scrollFrame

    -- Rows
    sf.rows = {}
    local VISIBLE_SR_ROWS = 12
    for i = 1, VISIBLE_SR_ROWS do
        local row = CreateFrame("Button", nil, sf)
        row:SetHeight(20)
        row:SetPoint("TOPLEFT", 4, -20 - (i - 1) * 20)
        row:SetPoint("TOPRIGHT", -28, -20 - (i - 1) * 20)

        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        highlight:SetBlendMode("ADD")

        local nText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        nText:SetPoint("LEFT", 4, 0)
        nText:SetWidth(120)
        nText:SetJustifyH("LEFT")
        row.nameText = nText

        local iText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        iText:SetPoint("LEFT", nText, "RIGHT", 8, 0)
        iText:SetWidth(260)
        iText:SetJustifyH("LEFT")
        row.itemText = iText

        local noText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        noText:SetPoint("LEFT", iText, "RIGHT", 8, 0)
        noText:SetWidth(160)
        noText:SetJustifyH("LEFT")
        row.noteText = noText

        local divider = row:CreateTexture(nil, "BACKGROUND")
        divider:SetHeight(1)
        divider:SetPoint("BOTTOMLEFT", 0, 0)
        divider:SetPoint("BOTTOMRIGHT", 0, 0)
        divider:SetTexture(1, 1, 1, 0.1)
        row.divider = divider

        row:Hide()
        sf.rows[i] = row

        -- Tooltip support
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if self.link or (self.noteStr and self.noteStr ~= "") then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if self.link then
                    GameTooltip:SetHyperlink(self.link)
                end
                
                if self.noteStr and self.noteStr ~= "" then
                    if self.link then GameTooltip:AddLine(" ") end
                    GameTooltip:AddLine("|cff00ccffNote:|r " .. self.noteStr, 1, 1, 1, true)
                end
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(self)
            GameTooltip:Hide()
        end)
    end

    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, 20, function() ADDON:UpdateReservesList() end)
    end)
    
    -- Add mousewheel support
    parent.reservesFrame:SetScript("OnMouseWheel", function(self, delta)
        local current = scrollFrame:GetVerticalScroll()
        local step = 20 * 3
        if delta > 0 then
            scrollFrame:SetVerticalScroll(math.max(0, current - step))
        else
            local maxScroll = math.max(0, scrollFrame:GetVerticalScrollRange())
            scrollFrame:SetVerticalScroll(math.min(maxScroll, current + step))
        end
        ADDON:UpdateReservesList()
    end)
    parent.reservesFrame:EnableMouseWheel(true)

    -- Import CSV Button
    local importBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    importBtn:SetSize(120, 26)
    importBtn:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 0, -114)
    importBtn:SetText("Import CSV")
    importBtn:SetScript("OnClick", function()
        if ADDON.ShowImportFrame then
            ADDON:ShowImportFrame()
        end
    end)

    -- Announce Missing Button
    local announceBtn = CreateFrame("Button", nil, sf, "UIPanelButtonTemplate")
    announceBtn:SetSize(140, 26)
    announceBtn:SetPoint("LEFT", importBtn, "RIGHT", 10, 0)
    announceBtn:SetText("Announce Missing")
    announceBtn:SetScript("OnClick", function()
        if ADDON.GetMissingReservers then
            local missing = ADDON:GetMissingReservers()
            if not missing or #missing == 0 then
                ADDON:Print("Everyone in the raid/party has a Soft Reserve!")
            else
                local nameStrings = {}
                for _, m in ipairs(missing) do
                    if type(m) == "table" and m.name then
                        table.insert(nameStrings, m.name .. " (" .. m.missingCount .. " missing)")
                    elseif type(m) == "string" then
                        table.insert(nameStrings, m)
                    end
                end
                local names = table.concat(nameStrings, ", ")
                -- Truncate if the list is absurdly long to prevent WoW chat disconnects
                if #names > 200 then
                    names = names:sub(1, 197) .. "..."
                end
                
                local missingTpl = "Missing Soft Reserves: {names}"
                if MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.Messages and MyDKP_DB.Settings.Messages.msgMissingSR then
                    local tmp = tostring(MyDKP_DB.Settings.Messages.msgMissingSR)
                    if tmp ~= "" and tmp ~= "nil" then missingTpl = tmp end
                end
                
                -- Use string.gsub carefully avoiding multiple returns issue
                local finalMsg = string.gsub(missingTpl, "{names}", names)
                local channel = ADDON.GetAnnounceChannel and ADDON:GetAnnounceChannel() or "RAID_WARNING"
                
                ADDON:Print("|cff00ff00[Debug]|r Sending to " .. channel .. ": " .. finalMsg)
                SendChatMessage(finalMsg, channel)
            end
        end
    end)
end

function ADDON:UpdateReservesList()
    if not self.adminFrame or not self.adminFrame.reservesFrame then return end
    if not self.adminFrame.reservesFrame:IsShown() then return end

    local flatReserves = {}

    if MyDKP_DB and MyDKP_DB.SoftReserves then
        for player, items in pairs(MyDKP_DB.SoftReserves) do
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
                    player = player,
                    itemName = display,
                    note = res.note or "",
                    link = link,
                })
            end
        end
    end

    if ADDON.GetMissingReservers then
        local missing = ADDON:GetMissingReservers()
        for _, m in ipairs(missing) do
            for i = 1, m.missingCount do
                table.insert(flatReserves, {
                    player = m.name,
                    itemName = "|cff888888No Reserve|r",
                    note = "",
                    link = nil,
                })
            end
        end
    end

    table.sort(flatReserves, function(a, b)
        if a.player == b.player then
            return (a.itemName or "") < (b.itemName or "")
        end
        return a.player < b.player
    end)

    -- Mark first/last rows per player for UI grouping
    for i = 1, #flatReserves do
        flatReserves[i].isFirst = (i == 1) or (flatReserves[i].player ~= flatReserves[i-1].player)
        flatReserves[i].isLast = (i == #flatReserves) or (flatReserves[i].player ~= flatReserves[i+1].player)
    end

    local sf = self.adminFrame.reservesFrame
    local numItems = #flatReserves
    local VISIBLE_SR_ROWS = 12

    FauxScrollFrame_Update(sf.scrollFrame, numItems, VISIBLE_SR_ROWS, 20)
    local offset = FauxScrollFrame_GetOffset(sf.scrollFrame)

    for i = 1, VISIBLE_SR_ROWS do
        local idx = offset + i
        local row = sf.rows[i]
        if idx <= numItems then
            local entry = flatReserves[idx]
            
            if entry.isFirst then
                row.nameText:SetText(entry.player)
            else
                row.nameText:SetText("")
            end
            
            row.itemText:SetText(entry.itemName)
            
            local displayNote = entry.note or ""
            if #displayNote > 22 then
                displayNote = displayNote:sub(1, 20) .. "..."
            end
            row.noteText:SetText(displayNote)
            
            row.link = entry.link
            row.noteStr = entry.note or ""
            
            if entry.isLast then
                row.divider:Show()
            else
                row.divider:Hide()
            end
            
            row:Show()
        else
            row:Hide()
        end
    end
end

function ADDON:CreateHistoryPanel()
    local parent = self.adminFrame
    local hf = CreateFrame("Frame", nil, parent)
    hf:SetPoint("TOPLEFT", 12, -60)
    hf:SetPoint("BOTTOMRIGHT", -12, 28)
    hf:Hide()
    parent.historyFrame = hf

    -- Header
    local hdr1 = hf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hdr1:SetText("Player")
    hdr1:SetPoint("TOPLEFT", 8, -4)

    local hdr2 = hf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    hdr2:SetText("Reason")
    hdr2:SetPoint("TOPLEFT", 130, -4)

    local hAmt = hf:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hAmt:SetPoint("TOPLEFT", 335, -4)
    hAmt:SetText("DKP")

    local hTime = hf:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hTime:SetPoint("TOPLEFT", 395, -4)
    hTime:SetText("Time")

    -- ScrollFrame
    local scrollFrame = CreateFrame("ScrollFrame", "DKPAdminHistoryScroll", hf, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 0, -22)
    scrollFrame:SetPoint("BOTTOMRIGHT", -26, 4)
    hf.scrollFrame = scrollFrame

    hf.rows = {}
    for i = 1, 18 do
        local row = CreateFrame("Frame", nil, hf)
        row:SetSize(FRAME_WIDTH - 64, 20)
        row:SetPoint("TOPLEFT", 0, -20 - (i - 1) * 20)

        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture(1, 1, 1, i % 2 == 0 and 0.05 or 0.02)

        local wText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        wText:SetPoint("LEFT", 8, 0)
        wText:SetWidth(120)
        wText:SetJustifyH("LEFT")
        row.winnerText = wText

        local iText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        iText:SetPoint("LEFT", 130, 0)
        iText:SetWidth(200)
        iText:SetJustifyH("LEFT")
        row.itemText = iText

        local aText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        aText:SetPoint("LEFT", 335, 0)
        aText:SetWidth(50)
        aText:SetJustifyH("LEFT")
        row.amountText = aText

        local tText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        tText:SetPoint("LEFT", 395, 0)
        tText:SetWidth(80)
        tText:SetJustifyH("LEFT")
        row.timeText = tText

        row:Hide()
        hf.rows[i] = row

        -- Tooltip support
        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            if self.link then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink(self.link)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(self)
            GameTooltip:Hide()
        end)
    end

    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, 20, function() ADDON:UpdateHistoryList() end)
    end)
    
    hf:SetScript("OnMouseWheel", function(self, delta)
        local current = scrollFrame:GetVerticalScroll()
        local step = 20 * 3
        if delta > 0 then
            scrollFrame:SetVerticalScroll(math.max(0, current - step))
        else
            local maxScroll = math.max(0, scrollFrame:GetVerticalScrollRange())
            scrollFrame:SetVerticalScroll(math.min(maxScroll, current + step))
        end
        ADDON:UpdateHistoryList()
    end)
    hf:EnableMouseWheel(true)
end

function ADDON:UpdateHistoryList()
    if not self.adminFrame or not self.adminFrame.historyFrame then return end
    if not self.adminFrame.historyFrame:IsShown() then return end

    local history = {}
    if MyDKP_DB and MyDKP_DB.HistoryLog then
        for _, entry in pairs(MyDKP_DB.HistoryLog) do
            if type(entry) == "table" then
                table.insert(history, entry)
            end
        end
    end
    table.sort(history, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)

    local numItems = #history
    local VISIBLE_ROWS = 18

    FauxScrollFrame_Update(self.adminFrame.historyFrame.scrollFrame, numItems, VISIBLE_ROWS, 20)
    local offset = FauxScrollFrame_GetOffset(self.adminFrame.historyFrame.scrollFrame)

    for i = 1, VISIBLE_ROWS do
        local idx = numItems - (offset + i - 1) -- Show newest first
        local row = self.adminFrame.historyFrame.rows[i]
        
        if idx >= 1 and idx <= numItems then
            local data = history[idx]
            row.winnerText:SetText(data.player)
            
            local reasonText = data.reason or ""
            local itemLink = reasonText:match("(|c%x+|Hitem:[^|]+|h%[[^%]]+%]%|h|r)")
            if itemLink then
                reasonText = reasonText:gsub("|Hitem:[^|]+|h(%[[^%]]+%])|h", "%1")
            elseif #reasonText > 28 then
                reasonText = reasonText:sub(1, 25) .. "..."
            end
            
            row.itemText:SetText(reasonText)
            
            if data.delta >= 0 then
                row.amountText:SetText("|cff00ff00+" .. data.delta .. "|r")
            else
                row.amountText:SetText("|cffff4444" .. data.delta .. "|r")
            end
            
            row.timeText:SetText(self:FormatTime(data.timestamp))
            row.link = itemLink
            row:Show()
        else
            row:Hide()
        end
    end
end

--[[============================================================================
    END OF AdminUI.lua
============================================================================]]--
