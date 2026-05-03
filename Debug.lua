--[[============================================================================
    DKPWarmane - Debug.lua
    
    A scrollable, copyable debug log window for addon testing.
    All DebugPrint output goes ONLY to this window (never to chat).
    Use the "Copy" button or Ctrl+A / Ctrl+C to copy log contents.
============================================================================]]--

local ADDON = DKPWarmane
local MAX_LOG_ENTRIES = 500

function ADDON:InitDebugUI()
    if self.debugFrame then return end

    local f = CreateFrame("Frame", "DKPWarmaneDebugFrame", UIParent)
    f:SetSize(620, 420)
    f:SetPoint("BOTTOMRIGHT", -20, 100)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("HIGH")
    f:Hide()

    -- Background
    f:SetBackdrop({
        bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile     = true, tileSize = 16, edgeSize = 16,
        insets   = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0, 0, 0, 0.95)

    -- Header title
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText("|cff00ccffDKPWarmane Debug Log|r")

    -- Entry counter
    local counter = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    counter:SetPoint("LEFT", title, "RIGHT", 12, 0)
    counter:SetTextColor(0.5, 0.5, 0.5)
    f.counter = counter

    -- Close Button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)
    closeBtn:SetScript("OnClick", function()
        f:Hide()
        if MyDKP_DB and MyDKP_DB.Settings then
            MyDKP_DB.Settings.showDebugWindow = false
        end
    end)

    -- Copy Button — selects all text so the user can Ctrl+C
    local copyBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    copyBtn:SetSize(70, 20)
    copyBtn:SetPoint("TOPRIGHT", closeBtn, "TOPLEFT", -4, -6)
    copyBtn:SetText("Copy All")
    f.copyBtn = copyBtn

    -- Clear Button
    local clearBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    clearBtn:SetSize(60, 20)
    clearBtn:SetPoint("RIGHT", copyBtn, "LEFT", -4, 0)
    clearBtn:SetText("Clear")
    clearBtn:SetScript("OnClick", function()
        ADDON.debugLog = {}
        ADDON:UpdateDebugWindow()
    end)

    -- Scroll Frame
    local sf = CreateFrame("ScrollFrame", "DKPWarmaneDebugScrollFrame", f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 12, -35)
    sf:SetPoint("BOTTOMRIGHT", -32, 12)

    -- EditBox for copyable text
    local editBox = CreateFrame("EditBox", "DKPWarmaneDebugEditBox", sf)
    editBox:SetMultiLine(true)
    editBox:SetAutoFocus(false)
    editBox:SetFontObject(ChatFontNormal)
    editBox:SetWidth(sf:GetWidth())
    editBox:SetText("")
    editBox:EnableMouse(true)
    editBox:EnableKeyboard(true)
    editBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- Don't allow editing (read-only feel)
    editBox:SetScript("OnChar", function(self) self:SetText(ADDON:GetDebugLogText()) end)
    editBox:SetScript("OnTextChanged", function(self, userInput)
        if userInput then
            self:SetText(ADDON:GetDebugLogText())
        end
    end)
    sf:SetScrollChild(editBox)
    f.editBox = editBox

    -- Wire up Copy button
    copyBtn:SetScript("OnClick", function()
        editBox:SetFocus()
        editBox:HighlightText()
    end)

    -- OnShow: refresh
    f:SetScript("OnShow", function()
        ADDON:UpdateDebugWindow()
    end)

    self.debugFrame = f
    self.debugLog = self.debugLog or {}

    ---------------------------------------------------------------------------
    -- HOOK: Override DebugPrint so messages go ONLY to the debug window
    ---------------------------------------------------------------------------
    self.DebugPrint = function(addon, msg)
        addon:LogToDebugWindow(msg)
    end

    -- If the setting says we should be visible, show now
    if MyDKP_DB and MyDKP_DB.Settings and MyDKP_DB.Settings.showDebugWindow then
        f:Show()
    end
end

-------------------------------------------------------------------------------
-- Strip WoW color codes for the copyable text (so pasted output is clean)
-------------------------------------------------------------------------------
local function StripColors(text)
    if not text then return "" end
    text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
    text = text:gsub("|r", "")
    text = text:gsub("|H.-|h", "")
    text = text:gsub("|h", "")
    return text
end

-------------------------------------------------------------------------------
-- Build the full log text (plain, no color codes)
-------------------------------------------------------------------------------
function ADDON:GetDebugLogText()
    if not self.debugLog then return "" end
    local lines = {}
    for _, entry in ipairs(self.debugLog) do
        table.insert(lines, StripColors(entry))
    end
    return table.concat(lines, "\n")
end

-------------------------------------------------------------------------------
-- Log a message to the debug window
-------------------------------------------------------------------------------
function ADDON:LogToDebugWindow(msg)
    if not self.debugLog then self.debugLog = {} end

    local timestamp = date("%H:%M:%S")
    table.insert(self.debugLog, "[" .. timestamp .. "] " .. (msg or "nil"))

    if #self.debugLog > MAX_LOG_ENTRIES then
        table.remove(self.debugLog, 1)
    end

    -- Throttle UI redraws to prevent EditBox spam during heavy bidding
    local now = GetTime()
    if not self._nextDebugUpdate or now >= self._nextDebugUpdate then
        self._nextDebugUpdate = now + 0.5
        self:UpdateDebugWindow()
    end
end

-------------------------------------------------------------------------------
-- Refresh the debug window contents
-------------------------------------------------------------------------------
function ADDON:UpdateDebugWindow()
    if not self.debugFrame or not self.debugFrame:IsShown() then return end

    local text = self:GetDebugLogText()
    self.debugFrame.editBox:SetText(text)

    -- Update counter
    if self.debugFrame.counter then
        self.debugFrame.counter:SetText("|cff888888(" .. #self.debugLog .. " entries)|r")
    end

    -- Auto-scroll to bottom
    local sf = _G["DKPWarmaneDebugScrollFrame"]
    if sf then
        sf:UpdateScrollChildRect()
        local maxScroll = sf:GetVerticalScrollRange()
        sf:SetVerticalScroll(maxScroll)
    end
end
