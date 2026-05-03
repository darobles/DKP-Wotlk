--[[============================================================================
    DKPWarmane - MinimapButton.lua
    
    A draggable minimap icon that toggles the main DKP window.
    Left-click  = toggle main frame
    Right-click = show quick menu (status/sync)
    Drag        = reposition around the minimap

    Uses a standard WoW coin icon. No external libraries needed.
============================================================================]]--

local ADDON = DKPWarmane

-- The angle (in degrees) around the minimap. Saved in MyDKP_DB.
local minimapAngle = 220

-- Minimap button radius (distance from minimap center)
local BUTTON_RADIUS = 80

-------------------------------------------------------------------------------
-- 1. CREATE THE MINIMAP BUTTON
-------------------------------------------------------------------------------

local button = CreateFrame("Button", "DKPWarmaneMinimapButton", Minimap)
button:SetSize(32, 32)
button:SetFrameStrata("MEDIUM")
button:SetFrameLevel(8)
button:SetClampedToScreen(true)
button:SetMovable(true)
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

-- Main icon texture (gold coin — fits DKP theme)
local icon = button:CreateTexture(nil, "ARTWORK")
icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
icon:SetSize(20, 20)
icon:SetPoint("CENTER", 0, 0)
button.icon = icon

-- Border overlay (standard minimap button look)
local border = button:CreateTexture(nil, "OVERLAY")
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
border:SetSize(54, 54)
border:SetPoint("TOPLEFT", -2, 2)

-- Background
local bg = button:CreateTexture(nil, "BACKGROUND")
bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
bg:SetSize(24, 24)
bg:SetPoint("CENTER", 0, 0)
bg:SetVertexColor(0, 0, 0, 0.6)

-------------------------------------------------------------------------------
-- 2. POSITIONING (orbit around the minimap)
-------------------------------------------------------------------------------

--- Update the button position based on the current angle.
local function UpdatePosition()
    local rads = math.rad(minimapAngle)
    local x = math.cos(rads) * BUTTON_RADIUS
    local y = math.sin(rads) * BUTTON_RADIUS
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

--- Calculate angle from minimap center to cursor position.
local function GetAngleFromCursor()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    cx, cy = cx / scale, cy / scale
    return math.deg(math.atan2(cy - my, cx - mx))
end

-------------------------------------------------------------------------------
-- 3. DRAG HANDLING
-------------------------------------------------------------------------------

local isDragging = false

button:RegisterForDrag("LeftButton")

button:SetScript("OnDragStart", function(self)
    isDragging = true
    self:SetScript("OnUpdate", function()
        minimapAngle = GetAngleFromCursor()
        UpdatePosition()
    end)
end)

button:SetScript("OnDragStop", function(self)
    isDragging = false
    self:SetScript("OnUpdate", nil)
    -- Save the angle to DB
    if MyDKP_DB then
        MyDKP_DB.minimapAngle = minimapAngle
    end
end)

-------------------------------------------------------------------------------
-- 4. CLICK HANDLERS
-------------------------------------------------------------------------------

button:RegisterForClicks("LeftButtonUp", "RightButtonUp")

button:SetScript("OnClick", function(self, btn)
    if isDragging then return end

    if btn == "LeftButton" then
        if IsShiftKeyDown() then
            -- Shift+Click = Scan group gear
            if ADDON.TriggerGearScan then
                ADDON:TriggerGearScan()
            else
                ADDON:Print("|cffff4444GearScan module not loaded.|r")
            end
        else
            -- Normal click = Toggle main frame
            ADDON:ToggleMainFrame()
        end
    elseif btn == "RightButton" then
        -- Quick info
        local name = UnitName("player")
        local pts = ADDON:GetDKP(name)
        ADDON:Print("Your DKP: |cff00ff00" .. pts .. "|r")
        ADDON:Print("Mode: " .. (ADDON.isOfficer and "|cff00ff00Officer|r" or "|cffffcc00Raider|r"))
    end
end)

-------------------------------------------------------------------------------
-- 5. TOOLTIP
-------------------------------------------------------------------------------

button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("|cff00ccffWipeOut Loot|r", 1, 1, 1)
    GameTooltip:AddLine(" ")

    -- Show current DKP
    local name = UnitName("player")
    local pts = ADDON:GetDKP(name)
    GameTooltip:AddDoubleLine("Your DKP:", "|cff00ff00" .. pts .. "|r", 1, 0.82, 0, 1, 1, 1)

    -- Show mode
    if ADDON.isOfficer then
        GameTooltip:AddDoubleLine("Mode:", "|cff00ff00Officer|r", 1, 0.82, 0, 1, 1, 1)
    else
        GameTooltip:AddDoubleLine("Mode:", "|cffffcc00Raider|r", 1, 0.82, 0, 1, 1, 1)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff999999Left-Click:|r Toggle window", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cff999999Shift+Click:|r Scan group gear", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cff999999Right-Click:|r Quick status", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cff999999Drag:|r Reposition", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end)

button:SetScript("OnLeave", function(self)
    GameTooltip:Hide()
end)

-------------------------------------------------------------------------------
-- 6. INITIALIZATION
--    Load saved angle (after DB is ready) and set position.
-------------------------------------------------------------------------------

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- Load saved angle from DB
        if MyDKP_DB and MyDKP_DB.minimapAngle then
            minimapAngle = MyDKP_DB.minimapAngle
        end
        UpdatePosition()
        self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    end
end)

-- Set initial position
UpdatePosition()
