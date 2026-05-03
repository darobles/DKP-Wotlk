--[[============================================================================
    DKPWarmane - GearScan.lua
    Raid Gear Scanner & Cache Viewer.
    
    Shift+Click the minimap button to scan your raid/party gear.
    View cached gear from Settings > DKP Data > View Gear Cache.
    
    Uses GearScore-style NotifyInspect + timed read (no INSPECT_READY event).
    Data persists in MyDKP_DB.GearCache across sessions.
============================================================================]]--

local ADDON = DKPWarmane

-------------------------------------------------------------------------------
-- 1. STATE & CONSTANTS
-------------------------------------------------------------------------------
local InspectQueue = {}
local isScanning = false
local lastInspectTime = 0
local currentUnit = nil
local waitingForInspect = false

local SlotNames = {
    [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist", [10] = "Hands",
    [11] = "Finger 1", [12] = "Finger 2", [13] = "Trinket 1", [14] = "Trinket 2",
    [15] = "Back", [16] = "Main Hand", [17] = "Off Hand", [18] = "Ranged", [19] = "Tabard"
}

-- OnUpdate driver frame
local ScanFrame = CreateFrame("Frame", "DKPWarmaneScanFrame", UIParent)

-------------------------------------------------------------------------------
-- 2. GEAR READING
-------------------------------------------------------------------------------
local function ReadGear(unit)
    if not UnitExists(unit) then return false end
    local name = UnitName(unit)
    if not name then return false end

    local gear = {}
    local foundItems = 0
    for i = 1, 19 do
        local link = GetInventoryItemLink(unit, i)
        if link then
            local _, _, id = string.find(link, "item:(%d+)")
            gear[i] = tonumber(id)
            foundItems = foundItems + 1
        end
    end

    if foundItems > 0 then
        if not MyDKP_DB.GearCache then MyDKP_DB.GearCache = {} end
        MyDKP_DB.GearCache[name] = gear
        ADDON:Print("Captured gear for |cffffcc00" .. name .. "|r (" .. foundItems .. " items)")
        -- Live-update the viewer if open
        if ADDON.UpdateGearViewer then ADDON:UpdateGearViewer() end
        return true
    end
    return false
end

-------------------------------------------------------------------------------
-- 3. QUEUE PROCESSING (GearScore-style: NotifyInspect + 2s delay read)
-------------------------------------------------------------------------------
local function ProcessQueue()
    if not isScanning then return end

    local now = GetTime()

    -- Phase 2: If we sent a NotifyInspect, wait 2s then read gear
    if waitingForInspect then
        if now - lastInspectTime < 2.0 then
            return -- still waiting
        end
        if currentUnit and UnitExists(currentUnit) then
            ReadGear(currentUnit)
        end
        waitingForInspect = false
        currentUnit = nil
    end

    -- Queue empty?
    if #InspectQueue == 0 then
        ADDON:Print("|cff00ff00Gear scan complete.|r")
        isScanning = false
        return
    end

    -- Phase 1: Pick next unit and send NotifyInspect
    local unit = table.remove(InspectQueue, 1)

    if not UnitExists(unit) or not UnitIsConnected(unit) then
        return ProcessQueue() -- skip disconnected
    end

    -- Self: read directly
    if UnitIsUnit(unit, "player") then
        ReadGear("player")
        return ProcessQueue()
    end

    if not UnitIsVisible(unit) then
        ADDON:Print("Skipping " .. (UnitName(unit) or unit) .. ": Not visible.")
        return ProcessQueue()
    end

    -- Send inspect request
    currentUnit = unit
    waitingForInspect = true
    lastInspectTime = now
    NotifyInspect(unit)
    ADDON:Print("Inspecting |cffffcc00" .. UnitName(unit) .. "|r...")
end

ScanFrame:SetScript("OnUpdate", function(self, elapsed)
    if isScanning then
        ProcessQueue()
    end
end)

-------------------------------------------------------------------------------
-- 4. TRIGGER SCAN (called by Shift+Click on minimap)
-------------------------------------------------------------------------------
function ADDON:TriggerGearScan()
    local numRaid = GetNumRaidMembers()
    local numParty = GetNumPartyMembers()

    InspectQueue = {}
    waitingForInspect = false
    currentUnit = nil

    if numRaid > 0 then
        for i = 1, numRaid do
            table.insert(InspectQueue, "raid" .. i)
        end
        self:Print("|cff00ccff[GearScan]|r Starting raid scan (" .. numRaid .. " members)...")
    elseif numParty > 0 then
        table.insert(InspectQueue, "player")
        for i = 1, numParty do
            table.insert(InspectQueue, "party" .. i)
        end
        self:Print("|cff00ccff[GearScan]|r Starting party scan (" .. (numParty + 1) .. " members)...")
    else
        table.insert(InspectQueue, "player")
        self:Print("|cff00ccff[GearScan]|r Scanning yourself...")
    end

    isScanning = true
    lastInspectTime = 0
end

-------------------------------------------------------------------------------
-- 5. VIEWER UI
-------------------------------------------------------------------------------
local viewerFrame = nil
local selectedPlayer = nil
local playerRows = {}
local itemRows = {}
local playerScroll = nil

function ADDON:CreateGearViewerFrame()
    if viewerFrame then return end

    local f = CreateFrame("Frame", "DKPGearViewerFrame", UIParent)
    f:SetSize(500, 420)
    f:SetPoint("CENTER", 0, 0)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("DIALOG")
    f:Hide()

    f:SetBackdrop({
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.1, 0.95)

    -- Title
    local titleBg = f:CreateTexture(nil, "ARTWORK")
    titleBg:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    titleBg:SetSize(280, 64)
    titleBg:SetPoint("TOP", 0, 12)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -4)
    title:SetText("|cff00ccffGear Cache Viewer|r")
    f.titleText = title

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)

    -- Player List (Left side)
    local pList = CreateFrame("Frame", nil, f)
    pList:SetSize(155, 330)
    pList:SetPoint("TOPLEFT", 15, -40)
    pList:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12, insets = {left=2, right=2, top=2, bottom=2}
    })
    pList:SetBackdropColor(0.1, 0.1, 0.1, 0.8)

    playerScroll = CreateFrame("ScrollFrame", "DKPGearPlayerScroll", pList, "FauxScrollFrameTemplate")
    playerScroll:SetPoint("TOPLEFT", 5, -5)
    playerScroll:SetPoint("BOTTOMRIGHT", -25, 5)

    for i = 1, 15 do
        local row = CreateFrame("Button", nil, pList)
        row:SetSize(125, 20)
        row:SetPoint("TOPLEFT", 5, -5 - (i - 1) * 20)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")

        local text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        text:SetPoint("LEFT", 5, 0)
        row.text = text

        row:SetScript("OnClick", function()
            selectedPlayer = row.playerName
            ADDON:UpdateGearViewer()
        end)
        playerRows[i] = row
    end

    -- Item List (Right side)
    local iArea = CreateFrame("Frame", nil, f)
    iArea:SetSize(290, 330)
    iArea:SetPoint("TOPRIGHT", -15, -40)
    iArea:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12, insets = {left=2, right=2, top=2, bottom=2}
    })
    iArea:SetBackdropColor(0.1, 0.1, 0.1, 0.8)

    for i = 1, 19 do
        local row = CreateFrame("Frame", nil, iArea)
        row:SetSize(270, 16)
        row:SetPoint("TOPLEFT", 5, -5 - (i - 1) * 16)

        local slotText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        slotText:SetPoint("LEFT", 2, 0)
        slotText:SetTextColor(0.7, 0.7, 0.7)
        row.slotText = slotText

        local itemText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        itemText:SetPoint("LEFT", 75, 0)
        itemText:SetPoint("RIGHT", -2, 0)
        itemText:SetJustifyH("LEFT")
        row.itemText = itemText

        row:EnableMouse(true)
        row:SetScript("OnEnter", function()
            if row.itemID then
                GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink("item:" .. row.itemID)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)

        itemRows[i] = row
    end

    -- Footer Buttons
    local clearBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    clearBtn:SetSize(100, 24)
    clearBtn:SetPoint("BOTTOMLEFT", 15, 12)
    clearBtn:SetText("Clear All")
    clearBtn:SetScript("OnClick", function()
        MyDKP_DB.GearCache = {}
        selectedPlayer = nil
        ADDON:UpdateGearViewer()
        ADDON:Print("Gear cache cleared.")
    end)

    local delBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    delBtn:SetSize(110, 24)
    delBtn:SetPoint("LEFT", clearBtn, "RIGHT", 6, 0)
    delBtn:SetText("Delete Player")
    delBtn:SetScript("OnClick", function()
        if selectedPlayer and MyDKP_DB.GearCache then
            MyDKP_DB.GearCache[selectedPlayer] = nil
            selectedPlayer = nil
            ADDON:UpdateGearViewer()
        end
    end)

    local scanBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    scanBtn:SetSize(100, 24)
    scanBtn:SetPoint("LEFT", delBtn, "RIGHT", 6, 0)
    scanBtn:SetText("|cff00ff00Scan Group|r")
    scanBtn:SetScript("OnClick", function()
        ADDON:TriggerGearScan()
    end)

    tinsert(UISpecialFrames, "DKPGearViewerFrame")
    viewerFrame = f
end

-------------------------------------------------------------------------------
-- 6. UPDATE VIEWER
-------------------------------------------------------------------------------
function ADDON:UpdateGearViewer()
    if not viewerFrame or not viewerFrame:IsShown() then return end

    local cache = MyDKP_DB.GearCache or {}
    local names = {}
    for name in pairs(cache) do table.insert(names, name) end
    table.sort(names)

    local numPlayers = #names
    FauxScrollFrame_Update(playerScroll, numPlayers, 15, 20)
    local offset = FauxScrollFrame_GetOffset(playerScroll)

    for i = 1, 15 do
        local row = playerRows[i]
        local idx = i + offset
        if idx <= numPlayers then
            row.playerName = names[idx]
            row.text:SetText(names[idx])
            if selectedPlayer == names[idx] then
                row:LockHighlight()
            else
                row:UnlockHighlight()
            end
            row:Show()
        else
            row:Hide()
        end
    end

    -- Update item slots
    if selectedPlayer and cache[selectedPlayer] then
        viewerFrame.titleText:SetText("|cff00ccffGear:|r " .. selectedPlayer)
        for i = 1, 19 do
            local row = itemRows[i]
            row.slotText:SetText(SlotNames[i] or ("Slot " .. i))
            local itemID = cache[selectedPlayer][i]
            if itemID then
                row.itemID = itemID
                local _, link = GetItemInfo(itemID)
                row.itemText:SetText(link or "Loading...")
            else
                row.itemID = nil
                row.itemText:SetText("|cff666666Empty|r")
            end
        end
    else
        viewerFrame.titleText:SetText("|cff00ccffGear Cache Viewer|r")
        for i = 1, 19 do
            itemRows[i].itemText:SetText("")
            itemRows[i].slotText:SetText("")
            itemRows[i].itemID = nil
        end
    end
end

-------------------------------------------------------------------------------
-- 7. SHOW/HIDE VIEWER
-------------------------------------------------------------------------------
function ADDON:ShowGearViewer()
    if not viewerFrame then self:CreateGearViewerFrame() end
    
    -- Wire up scroll handler (must be done after creation)
    playerScroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, 20, function() ADDON:UpdateGearViewer() end)
    end)
    
    viewerFrame:Show()
    self:UpdateGearViewer()
end

-------------------------------------------------------------------------------
-- 8. INIT — ensure GearCache exists in DB
-------------------------------------------------------------------------------
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_ENTERING_WORLD" then
        if not MyDKP_DB.GearCache then MyDKP_DB.GearCache = {} end
        self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    end
end)
