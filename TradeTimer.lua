local ADDON = DKPWarmane

ADDON.TradeItems = {}

local updateFrame = CreateFrame("Frame")
local mainFrame
local ITEM_ROWS = {}
local ROW_HEIGHT = 20

local tooltipScanner = CreateFrame("GameTooltip", "DKPWarmaneTradeTimerScanner", nil, "GameTooltipTemplate")
tooltipScanner:SetOwner(WorldFrame, "ANCHOR_NONE")

local function ParseTimeToSeconds(timeStr)
    local seconds = 0
    if not timeStr then return 0 end
    
    for num, text in timeStr:gmatch("(%d+)%s*([^%d%s,.]*)") do
        num = tonumber(num)
        text = string.lower(text)
        if text:match("^h") or text:match("stunde") or text:match("час") or text:match("hora") then
            seconds = seconds + num * 3600
        elseif text:match("^m") or text:match("мин") then
            seconds = seconds + num * 60
        elseif text:match("^s") or text:match("сек") then
            seconds = seconds + num
        end
    end
    
    return seconds
end

local function FormatTime(seconds)
    if seconds <= 0 then return "0:00" end
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = math.floor(seconds % 60)
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s)
    else
        return string.format("%d:%02d", m, s)
    end
end

local function ExtractTimeFromTooltip()
    for i = 2, tooltipScanner:NumLines() do
        local fontString = _G["DKPWarmaneTradeTimerScannerTextLeft"..i]
        if fontString then
            local text = fontString:GetText()
            if text and text:match("eligible to loot") then
                local timePart = text:match("for the next (.+)") or text:match("for (.+)") or text
                return ParseTimeToSeconds(timePart)
            end
        end
    end
    return 0
end

local lastScanTime = 0
local function ScanBagsForTradeTimers()
    local now = GetTime()
    if now - lastScanTime < 2.0 then return end
    lastScanTime = now
    
    local activeItems = {}
    
    for k, v in pairs(ADDON.TradeItems) do
        if v.isTest then
            activeItems[k] = v
        end
    end
    
    for bag = 0, 4 do
        for slot = 1, GetContainerNumSlots(bag) do
            local itemLink = GetContainerItemLink(bag, slot)
            if itemLink then
                tooltipScanner:ClearLines()
                tooltipScanner:SetBagItem(bag, slot)
                local timeLeft = ExtractTimeFromTooltip()
                
                if timeLeft > 0 then
                    local itemIcon = GetContainerItemInfo(bag, slot)
                    if not itemIcon then
                        local _, _, _, _, _, _, _, _, _, tex = GetItemInfo(itemLink)
                        itemIcon = tex
                    end
                    local matchedKey = nil
                    for k, v in pairs(ADDON.TradeItems) do
                        if v.link == itemLink and not v.isTest and not v.matchedThisScan then
                            if math.abs(v.timeLeft - timeLeft) < 5 then
                                matchedKey = k
                                v.matchedThisScan = true
                                break
                            end
                        end
                    end
                    
                    if matchedKey then
                        activeItems[matchedKey] = ADDON.TradeItems[matchedKey]
                        activeItems[matchedKey].timeLeft = timeLeft
                    else
                        local key = bag .. "_" .. slot .. "_" .. timeLeft
                        activeItems[key] = {
                            link = itemLink,
                            icon = itemIcon,
                            timeLeft = timeLeft,
                            maxTime = 7200,
                            matchedThisScan = true
                        }
                    end
                end
            end
        end
    end
    
    for k, v in pairs(activeItems) do
        v.matchedThisScan = nil
    end
    
    ADDON.TradeItems = activeItems
end

local function GetOrCreateRow(index)
    if ITEM_ROWS[index] then return ITEM_ROWS[index] end
    
    local row = CreateFrame("Frame", nil, mainFrame)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -25 - (index - 1) * ROW_HEIGHT)
    row:SetPoint("RIGHT", 0, 0)
    
    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetTexture(0, 0, 0, 0.5)
    
    local bar = CreateFrame("StatusBar", nil, row)
    bar:SetPoint("TOPLEFT", ROW_HEIGHT + 4, -2)
    bar:SetPoint("BOTTOMRIGHT", -2, 2)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetMinMaxValues(0, 7200)
    row.bar = bar
    
    local icon = row:CreateTexture(nil, "OVERLAY")
    icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
    icon:SetPoint("LEFT", 2, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon = icon
    
    local nameObj = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nameObj:SetPoint("LEFT", 5, 0)
    nameObj:SetPoint("RIGHT", -50, 0)
    nameObj:SetJustifyH("LEFT")
    row.name = nameObj
    
    local timeObj = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    timeObj:SetPoint("RIGHT", -5, 0)
    timeObj:SetJustifyH("RIGHT")
    row.timeObj = timeObj
    
    ITEM_ROWS[index] = row
    return row
end

local updateTimer = 0
local function OnUpdate(self, dt)
    updateTimer = updateTimer + dt
    
    -- Smooth tick down locally
    for k, v in pairs(ADDON.TradeItems) do
        v.timeLeft = math.max(0, v.timeLeft - dt)
        if v.timeLeft <= 0 and v.isTest then
            ADDON.TradeItems[k] = nil
        end
    end
    
    if updateTimer > 0.5 then
        updateTimer = 0
        ScanBagsForTradeTimers()
        
        -- Sort items from lowest time to highest
        local sorted = {}
        for k, v in pairs(ADDON.TradeItems) do
            table.insert(sorted, v)
        end
        table.sort(sorted, function(a, b) return a.timeLeft < b.timeLeft end)
        
        if #sorted == 0 then
            mainFrame:Hide()
            return
        else
            mainFrame:Show()
            -- Calculation: 40px (header/title) + (rows * spacing) + 12px (bottom padding)
            local totalHeight = 40 + (#sorted * (ROW_HEIGHT + 2)) + 12
            mainFrame:SetHeight(totalHeight)
        end
        
        for i = 1, #sorted do
            local row = GetOrCreateRow(i)
            row:SetPoint("TOPLEFT", 10, -40 - (i - 1) * (ROW_HEIGHT + 2))
            row:SetPoint("RIGHT", -10, 0)
            
            local item = sorted[i]
            
            -- Set Icon with fallback
            local finalIcon = item.icon or "Interface\\Icons\\INV_Misc_QuestionMark"
            row.icon:SetTexture(finalIcon)
            row.name:SetText(item.link)
            row.timeObj:SetText(FormatTime(item.timeLeft))
            
            row.bar:SetMinMaxValues(0, item.maxTime)
            row.bar:SetValue(item.timeLeft)
            
            local ratio = item.timeLeft / item.maxTime
            if ratio > 0.5 then
                row.bar:SetStatusBarColor(0, 0.8, 0, 0.9) -- Vibrant Green
            elseif ratio > 0.2 then
                row.bar:SetStatusBarColor(0.9, 0.9, 0, 0.9) -- Vibrant Yellow
            else
                row.bar:SetStatusBarColor(1, 0, 0, 0.9) -- Vibrant Red
            end
            
            row:Show()
        end
        
        for i = #sorted + 1, #ITEM_ROWS do
            ITEM_ROWS[i]:Hide()
        end
    end
end

function ADDON:InitTradeTimer()
    if mainFrame then return end
    
    ROW_HEIGHT = 26 -- Making it slightly taller for premium look
    
    mainFrame = CreateFrame("Frame", "DKPWarmaneTradeTimerFrame", UIParent)
    mainFrame:SetSize(300, 60)
    mainFrame:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", mainFrame.StartMoving)
    mainFrame:SetScript("OnDragStop", mainFrame.StopMovingOrSizing)
    
    -- Backdrop: Officer Style
    mainFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    mainFrame:SetBackdropColor(0, 0, 0, 0.95)
    
    -- Title Ribbon
    local titleBg = mainFrame:CreateTexture(nil, "ARTWORK")
    titleBg:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    titleBg:SetSize(220, 42)
    titleBg:SetPoint("TOP", 0, 10)

    local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", titleBg, "TOP", 0, -10)
    title:SetText("|cff00ccffTrade Expiration|r")
    
    -- Close button
    local close = CreateFrame("Button", nil, mainFrame, "UIPanelCloseButton")
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() mainFrame:Hide() end)
    
    mainFrame:Hide()
end

function ADDON:ToggleTradeTimer()
    if not mainFrame then self:InitTradeTimer() end
    
    local shouldRun = self.isOfficer and MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.showTradeTimer
    
    if shouldRun then
        updateFrame:SetScript("OnUpdate", OnUpdate)
        -- Don't force show mainFrame here; OnUpdate will show it if there are items
    else
        updateFrame:SetScript("OnUpdate", nil)
        mainFrame:Hide()
    end
end

-- Generates a mock item for testing the UI
function ADDON:AddTestTradeItem()
    if not mainFrame then self:InitTradeTimer() end
    
    local testItems = {
        { link = "\124cffa335ee\124Hitem:50339:0:0:0:0:0:0:0:0\124h[Zod's Repeating Longbow]\124h\124r", icon = "Interface\\Icons\\INV_Weapon_Bow_45" },
        { link = "\124cffa335ee\124Hitem:50346:0:0:0:0:0:0:0:0\124h[Nibelung]\124h\124r", icon = "Interface\\Icons\\INV_Staff_103" },
        { link = "\124cffa335ee\124Hitem:54572:0:0:0:0:0:0:0:0\124h[Charred Twilight Scale]\124h\124r", icon = "Interface\\Icons\\INV_QirajRelic_Ruby" }
    }
    
    local picked = testItems[math.random(1, #testItems)]
    local id = "test_" .. math.random(1000, 9999)
    local tLeft = math.random(60, 7200)
    
    self.TradeItems[id] = {
        link = picked.link,
        icon = picked.icon,
        timeLeft = tLeft,
        maxTime = 7200,
        isTest = true
    }
    
    -- Ensure it starts updating
    if not (self.isOfficer and MyDKP_DB.Settings.showTradeTimer) then
        self:Print("|cffff4444Must have Trade Timer enabled in Settings & be Officer.|r")
    else
        self:DebugPrint("Added test item: " .. picked.link)
    end
end

function ADDON:ClearTestItems()
    for k, v in pairs(self.TradeItems) do
        if v.isTest then
            self.TradeItems[k] = nil
        end
    end
end

ADDON:DebugPrint("TradeTimer module successfully compiled and loaded!")
