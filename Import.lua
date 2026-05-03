--[[============================================================================
    DKPWarmane - Import.lua
    Soft Reserve CSV Import Module.
    Provides an EditBox where officers can paste CSV from softres.it.
    Populates MyDKP_DB.SoftReserves.
    
    Supported CSV formats:
      Full:       Name,Class,ItemId,ItemName,Note
      Simplified: Name,ItemId
============================================================================]]--

local ADDON = DKPWarmane
local importFrame = nil

-------------------------------------------------------------------------------
-- 1. SHOW / HIDE
-------------------------------------------------------------------------------
function ADDON:ShowImportFrame()
    if not importFrame then self:CreateImportFrame() end
    importFrame:Show()
    importFrame.editBox:SetText("")
    importFrame.editBox:SetFocus()
end

function ADDON:HideImportFrame()
    if importFrame then importFrame:Hide() end
end

-------------------------------------------------------------------------------
-- 2. CREATE THE IMPORT FRAME
-------------------------------------------------------------------------------
function ADDON:CreateImportFrame()
    local f = CreateFrame("Frame", "DKPWarmaneImportFrame", UIParent)
    f:SetSize(450, 380)
    f:SetPoint("CENTER", 0, 50)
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
    titleBg:SetSize(260, 64)
    titleBg:SetPoint("TOP", 0, 12)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -4)
    title:SetText("|cff00ccffImport SR|r")

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -2, -2)

    -- Instructions
    local inst = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    inst:SetPoint("TOPLEFT", 16, -36)
    inst:SetPoint("TOPRIGHT", -16, -36)
    inst:SetJustifyH("LEFT")
    inst:SetText("|cffffcc00Paste your softres.it CSV below:|r\n"..
        "|cff999999Format: Name,Class,ItemId,ItemName,Note|r")

    -- Scroll frame for the edit box
    local sf = CreateFrame("ScrollFrame", "DKPImportScrollFrame", f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 16, -78)
    sf:SetPoint("BOTTOMRIGHT", -36, 60)

    local editBox = CreateFrame("EditBox", "DKPImportEditBox", sf)
    editBox:SetMultiLine(true)
    editBox:SetAutoFocus(false)
    editBox:SetFontObject(ChatFontNormal)
    editBox:SetSize(sf:GetWidth(), 200)
    editBox:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
    sf:SetScrollChild(editBox)
    f.editBox = editBox

    -- Buttons
    local importBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    importBtn:SetSize(120, 28)
    importBtn:SetPoint("BOTTOMRIGHT", -16, 18)
    importBtn:SetText("|cff00ff00Import|r")
    importBtn:SetScript("OnClick", function()
        ADDON:ParseCSV(editBox:GetText())
        -- Close the import window and switch to Reserves tab
        f:Hide()
        if ADDON.adminFrame and ADDON.adminFrame.reservesTab then
            ADDON.adminFrame.reservesTab:Click()
        end
    end)

    local clearBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    clearBtn:SetSize(80, 28)
    clearBtn:SetPoint("RIGHT", importBtn, "LEFT", -8, 0)
    clearBtn:SetText("Clear")
    clearBtn:SetScript("OnClick", function()
        editBox:SetText("")
        editBox:SetFocus()
    end)

    -- Status text
    local status = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    status:SetPoint("BOTTOMLEFT", 16, 24)
    f.statusText = status

    tinsert(UISpecialFrames, "DKPWarmaneImportFrame")
    importFrame = f
end

-------------------------------------------------------------------------------
-- 3. CSV PARSER
-------------------------------------------------------------------------------
function ADDON:ParseCSV(text)
    if not text or text:trim() == "" then
        self:Print("|cffff4444No data to import.|r")
        return
    end

    MyDKP_DB.SoftReserves = {}
    local count, errors = 0, 0
    
    local headerMap = {}
    local isFirstLine = true

    for line in text:gmatch("[^\r\n]+") do
        line = line:trim()
        if line ~= "" then
            if isFirstLine then
                -- Parse the header to dynamically map column indices
                local colIndex = 1
                for field in line:gmatch("([^,]+)") do
                    local headerName = field:trim():lower()
                    headerName = headerName:gsub('^"(.*)"$', '%1') -- strip quotes
                    headerMap[headerName] = colIndex
                    colIndex = colIndex + 1
                end
                isFirstLine = false
            else
                local parsed = self:ParseCSVLine(line, headerMap)
                if parsed then
                    local pName = parsed.name
                    if not MyDKP_DB.SoftReserves[pName] then
                        MyDKP_DB.SoftReserves[pName] = {}
                    end
                    local existing = nil
                    for _, r in ipairs(MyDKP_DB.SoftReserves[pName]) do
                        if r.itemId == parsed.itemId then
                            existing = r
                            break
                        end
                    end
                    
                    if existing then
                        existing.count = (existing.count or 1) + 1
                    else
                        table.insert(MyDKP_DB.SoftReserves[pName], {
                            itemId   = parsed.itemId,
                            itemName = parsed.itemName or ("Item:" .. parsed.itemId),
                            note     = parsed.note or "",
                            count    = 1,
                        })
                    end
                    count = count + 1
                else
                    errors = errors + 1
                end
            end
        end
    end

    local playerCount = 0
    for _ in pairs(MyDKP_DB.SoftReserves) do playerCount = playerCount + 1 end

    self:Print("|cff00ff00Import complete:|r " .. count .. " reserves from " .. playerCount .. " players.")
    if errors > 0 then
        self:Print("|cffff4444" .. errors .. " lines could not be parsed.|r")
    end
    if importFrame and importFrame.statusText then
        importFrame.statusText:SetText("|cff00ff00Imported: " .. count .. " reserves|r")
    end
    
    if ADDON.RefreshAdminUI then
        ADDON:RefreshAdminUI()
    end

    -- Auto-broadcast the updated reserves to all raiders
    if ADDON.BroadcastFullUpdate then
        ADDON:BroadcastFullUpdate()
        self:Print("|cff00ccff[Sync]|r Reserves automatically broadcast to raid.")
    end
end

function ADDON:ParseCSVLine(line, headerMap)
    local fields = {}
    local inQuotes = false
    local fieldStart = 1
    
    -- Proper CSV line parse, supporting quotes and empty fields (e.g. ,,)
    for i = 1, #line do
        local c = line:sub(i, i)
        if c == '"' then
            inQuotes = not inQuotes
        elseif c == ',' and not inQuotes then
            table.insert(fields, line:sub(fieldStart, i - 1):trim())
            fieldStart = i + 1
        end
    end
    table.insert(fields, line:sub(fieldStart):trim())

    for i, v in ipairs(fields) do
        fields[i] = v:gsub('^"(.*)"$', '%1')
    end

    -- If there's no dynamic header map, fallback to old static behavior
    if not headerMap["name"] and not headerMap["raider name"] then 
        if tonumber(fields[2]) then
            return { name = fields[1], itemId = tonumber(fields[2]),
                     itemName = fields[3], note = fields[4] or "" }
        elseif #fields >= 3 and tonumber(fields[3]) then
            return { name = fields[1], class = fields[2], itemId = tonumber(fields[3]),
                     itemName = fields[4], note = fields[5] or "" }
        end
        return nil
    end

    -- Dynamic Header map lookup (softres.it format)
    local nameIdx = headerMap["name"] or headerMap["raider name"]
    local itemIdx = headerMap["itemid"] or headerMap["item id"] or headerMap["id"]
    local itemNameIdx = headerMap["item"] or headerMap["item name"]
    local noteIdx = headerMap["note"] or headerMap["raider note"]

    if not nameIdx or not itemIdx or not fields[nameIdx] or not fields[itemIdx] then
        return nil
    end
    
    local itemId = tonumber(fields[itemIdx])
    if not itemId then return nil end

    return { 
        name = fields[nameIdx], 
        itemId = itemId,
        itemName = itemNameIdx and fields[itemNameIdx] or ("Item:" .. itemId), 
        note = noteIdx and fields[noteIdx] or "" 
    }
end

function ADDON:GetSoftReserves(playerName)
    if not MyDKP_DB or not MyDKP_DB.SoftReserves then return {} end
    return MyDKP_DB.SoftReserves[playerName] or {}
end

function ADDON:GetReserversForItem(itemId)
    local result = {}
    if not MyDKP_DB or not MyDKP_DB.SoftReserves then return result end
    for name, reserves in pairs(MyDKP_DB.SoftReserves) do
        for _, r in ipairs(reserves) do
            if r.itemId == itemId then
                table.insert(result, { player = name, note = r.note, count = r.count or 1 })
            end
        end
    end
    return result
end
