--[[============================================================================
    DKPWarmane - BiSIndex.lua
    
    Builds a fast reverse-lookup index from the BiS lists.
    Given any item ID, instantly find which class/spec/phase lists it as BiS.
    
    Also provides:
      ADDON:GetBiSInfoForItem(itemID)
        → returns { {class, spec, phase, slotName, rank}, ... } or nil
      ADDON:FindBiSUpgradeUsers(itemID)
        → cross-references GearCache to find raid members who need this item
============================================================================]]--

local ADDON = DKPWarmane

-------------------------------------------------------------------------------
-- 1. REVERSE INDEX: itemID → list of {class, spec, phase, slotName, rank}
-------------------------------------------------------------------------------
local BiSIndex = {}   -- [itemID] = { {class=, spec=, phase=, slotName=, rank=}, ... }
local indexBuilt = false

local function BuildBiSIndex()
    if indexBuilt then return end
    if not Bistooltip_wowtbc_bislists then
        ADDON:Print("|cffff4444BiS data not loaded.|r")
        return
    end

    local count = 0
    for className, specs in pairs(Bistooltip_wowtbc_bislists) do
        for specName, phases in pairs(specs) do
            for phaseName, slots in pairs(phases) do
                for slotIdx, slotData in ipairs(slots) do
                    local slotName = slotData.slot_name or ("Slot " .. slotIdx)
                    -- Each slot has up to 6 ranked item IDs at keys [1]-[6]
                    for rank = 1, 6 do
                        local itemID = slotData[rank]
                        if itemID and itemID > 0 then
                            if not BiSIndex[itemID] then
                                BiSIndex[itemID] = {}
                            end
                            table.insert(BiSIndex[itemID], {
                                class    = className,
                                spec     = specName,
                                phase    = phaseName,
                                slotName = slotName,
                                rank     = rank,
                            })
                            count = count + 1
                        end
                    end
                end
            end
        end
    end

    indexBuilt = true
    ADDON:DebugPrint("|cff00ccff[BiS]|r Index built: " .. count .. " entries across " .. 
        ADDON:CountTableKeys(BiSIndex) .. " unique items.")
end

-- Helper to count table keys
function ADDON:CountTableKeys(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-------------------------------------------------------------------------------
-- 2. QUERY: Is this item BiS for any spec?
-------------------------------------------------------------------------------
function ADDON:GetBiSInfoForItem(itemID)
    if not indexBuilt then BuildBiSIndex() end
    return BiSIndex[itemID]
end

--- Check if a specific item is BiS (simple boolean)
function ADDON:IsItemBiS(itemID)
    if not indexBuilt then BuildBiSIndex() end
    return BiSIndex[itemID] ~= nil
end

-------------------------------------------------------------------------------
-- 3. CROSS-REFERENCE: Who in the raid needs this item?
--    Checks GearCache — if a raider's class+spec matches a BiS entry,
--    AND they don't already have this item equipped, they need it.
-------------------------------------------------------------------------------

-- WoW class names as returned by UnitClass (English locale)
local ClassMap = {
    ["DEATHKNIGHT"] = "Death knight",
    ["DRUID"]       = "Druid",
    ["HUNTER"]      = "Hunter",
    ["MAGE"]        = "Mage",
    ["PALADIN"]     = "Paladin",
    ["PRIEST"]      = "Priest",
    ["ROGUE"]       = "Rogue",
    ["SHAMAN"]      = "Shaman",
    ["WARRIOR"]     = "Warrior",
    ["WARLOCK"]     = "Warlock",
}

function ADDON:FindBiSUpgradeUsers(itemID)
    if not indexBuilt then BuildBiSIndex() end
    
    local bisEntries = BiSIndex[itemID]
    if not bisEntries then return nil end
    
    local cache = MyDKP_DB and MyDKP_DB.GearCache or {}
    local results = {}
    
    -- Get all raid/party members
    local numRaid = GetNumRaidMembers()
    local numParty = GetNumPartyMembers()
    
    local units = {}
    if numRaid > 0 then
        for i = 1, numRaid do
            table.insert(units, "raid" .. i)
        end
    elseif numParty > 0 then
        table.insert(units, "player")
        for i = 1, numParty do
            table.insert(units, "party" .. i)
        end
    end
    
    for _, unit in ipairs(units) do
        if UnitExists(unit) then
            local name = UnitName(unit)
            local _, engClass = UnitClass(unit)
            local bisClassName = ClassMap[engClass]
            
            if name and bisClassName then
                -- Check if this item is BiS for this player's class
                local isUpgrade = false
                local matchingSpecs = {}
                
                for _, entry in ipairs(bisEntries) do
                    if entry.class == bisClassName then
                        -- Check if player already has this item equipped
                        local alreadyHas = false
                        if cache[name] then
                            for _, equippedID in pairs(cache[name]) do
                                if equippedID == itemID then
                                    alreadyHas = true
                                    break
                                end
                            end
                        end
                        
                        if not alreadyHas then
                            isUpgrade = true
                            matchingSpecs[entry.spec] = entry.rank
                        end
                    end
                end
                
                if isUpgrade then
                    table.insert(results, {
                        name  = name,
                        class = bisClassName,
                        specs = matchingSpecs,
                    })
                end
            end
        end
    end
    
    return #results > 0 and results or nil
end

-------------------------------------------------------------------------------
-- 4. INIT
-------------------------------------------------------------------------------
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- Build the index after a short delay to not block login
        local timer = CreateFrame("Frame")
        local elapsed = 0
        timer:SetScript("OnUpdate", function(self, dt)
            elapsed = elapsed + dt
            if elapsed >= 2 then
                BuildBiSIndex()
                self:SetScript("OnUpdate", nil)
            end
        end)
        initFrame:UnregisterEvent("PLAYER_ENTERING_WORLD")
    end
end)

-------------------------------------------------------------------------------
-- 5. LOOT ANNOUNCER: Auto-detect BiS upgrades when looting
-------------------------------------------------------------------------------
local lootFrame = CreateFrame("Frame")
lootFrame:RegisterEvent("LOOT_OPENED")

-- Extract item ID from an item link like "|cff...|Hitem:12345:...|h[Name]|h|r"
local function GetItemIDFromLink(link)
    if not link then return nil end
    local id = link:match("item:(%d+)")
    return id and tonumber(id) or nil
end

-- Class color codes for pretty output
local CLASS_COLORS = {
    ["Death knight"] = "|cffc41f3b",
    ["Druid"]        = "|cffff7d0a",
    ["Hunter"]       = "|cffabd473",
    ["Mage"]         = "|cff69ccf0",
    ["Paladin"]      = "|cfff58cba",
    ["Priest"]       = "|cffffffff",
    ["Rogue"]        = "|cfffff569",
    ["Shaman"]       = "|cff0070de",
    ["Warrior"]      = "|cffc79c6e",
    ["Warlock"]      = "|cff9482c9",
}

function ADDON:AnnounceBiSForItem(itemID, itemLink)
    if not indexBuilt then BuildBiSIndex() end

    -- Check if the item is in our BiS database at all
    local bisInfo = BiSIndex[itemID]
    if not bisInfo then return end

    -- Find who in the raid/party needs it
    local upgradeUsers = ADDON:FindBiSUpgradeUsers(itemID)

    local displayLink = itemLink or ("ItemID:" .. itemID)

    if upgradeUsers and #upgradeUsers > 0 then
        -- Header
        ADDON:Print("|cff00ff00=== BiS UPGRADE DETECTED ===|r")
        ADDON:Print(displayLink .. " is BiS for:")
        for _, user in ipairs(upgradeUsers) do
            local color = CLASS_COLORS[user.class] or "|cffffffff"
            local specList = {}
            for spec, rank in pairs(user.specs) do
                table.insert(specList, spec .. " #" .. rank)
            end
            ADDON:Print("  " .. color .. user.name .. "|r (" .. table.concat(specList, ", ") .. ")")
        end
        ADDON:Print("|cff00ff00=============================|r")
    else
        -- Item is BiS but everyone who could use it already has it
        -- Only print this if the item IS in the BiS list (informational)
        ADDON:Print("|cff888888" .. displayLink .. " is BiS but no one in the group needs it.|r")
    end
end

lootFrame:SetScript("OnEvent", function(self, event)
    -- Check if announcer is enabled
    if not MyDKP_DB or not MyDKP_DB.Settings then return end
    if not MyDKP_DB.Settings.BiSAnnounce then return end
    if not indexBuilt then BuildBiSIndex() end

    -- Scan all items in the loot window
    local numItems = GetNumLootItems()
    for i = 1, numItems do
        local link = GetLootSlotLink(i)
        if link then
            local itemID = GetItemIDFromLink(link)
            if itemID and BiSIndex[itemID] then
                ADDON:AnnounceBiSForItem(itemID, link)
            end
        end
    end
end)

-------------------------------------------------------------------------------
-- 6. SLASH COMMAND: /bistest <itemID> — Simulate a loot drop
-------------------------------------------------------------------------------
SLASH_DKPBISTEST1 = "/bistest"
SlashCmdList["DKPBISTEST"] = function(msg)
    if not indexBuilt then BuildBiSIndex() end

    local itemID = tonumber(msg:match("(%d+)"))
    if not itemID then
        ADDON:Print("|cffff4444Usage: /bistest <itemID>|r")
        ADDON:Print("Example: /bistest 50400")
        return
    end

    -- Check if item is in BiS database
    local bisInfo = BiSIndex[itemID]
    if not bisInfo then
        ADDON:Print("|cffff4444Item " .. itemID .. " is NOT in the BiS database.|r")
        return
    end

    -- Show what specs it's BiS for
    ADDON:Print("|cff00ccff[BiS Test]|r Item " .. itemID .. " is BiS for:")
    for _, entry in ipairs(bisInfo) do
        ADDON:Print("  |cffffcc00" .. entry.class .. "|r - " .. entry.spec .. 
            " (" .. entry.phase .. ", " .. entry.slotName .. ", Rank #" .. entry.rank .. ")")
    end

    -- Try to get the real item link for a nicer display
    local _, link = GetItemInfo(itemID)

    -- Now simulate the upgrade check
    ADDON:Print("|cff00ccff[BiS Test]|r Checking raid members...")
    ADDON:AnnounceBiSForItem(itemID, link)
end
