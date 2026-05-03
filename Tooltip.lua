local ADDON = DKPWarmane

local function OnTooltipSetItem(self)
    local name, link = self:GetItem()
    if not link then return end
    
    local itemId = tonumber(link:match("item:(%d+)"))
    if not itemId then return end
    
    local reservers = ADDON:GetReserversForItem(itemId)
    if #reservers > 0 then
        self:AddLine(" ")
        self:AddLine("|cffff7d0aReserved by:|r")
        for _, r in ipairs(reservers) do
            local line = "  |cffffcc00" .. r.player .. "|r"
            if r.count > 1 then
                line = line .. " |cff999999(" .. r.count .. "x)|r"
            end
            if r.note and r.note ~= "" then
                line = line .. " |cff888888[" .. r.note .. "]|r"
            end
            self:AddLine(line)
        end
    end
end

-- Hook default GameTooltip
GameTooltip:HookScript("OnTooltipSetItem", OnTooltipSetItem)

-- Also hook ItemRefTooltip (for links in chat)
if ItemRefTooltip then
    ItemRefTooltip:HookScript("OnTooltipSetItem", OnTooltipSetItem)
end
