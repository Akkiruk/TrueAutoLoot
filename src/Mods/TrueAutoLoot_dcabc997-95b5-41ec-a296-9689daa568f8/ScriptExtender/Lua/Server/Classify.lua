-- What an item is. Same rules as Smart Bags so both mods agree on what's a potion or a key.
Classify = {}

local GOLD = "1c3c9c74-34a1-4685-989e-410dc080be6f"

local TAG = {
    key = "9851fa99-5538-432a-8e77-c90929a88974",
    scroll = "dd86c045-0370-4ec9-b7c5-b0b160706f09",
    elixir = "71031c9c-eb3e-49b3-bf38-20ce078eff15",
    potion = "56c99a77-8f6a-4584-8e41-2a3b9f6b5261",
    coating = "354041e2-72d7-422d-ae75-aa0ac22d5ebd",
    arrow = "fa8afea4-4742-4467-bdef-69851bd15878",
    grenade = "fe0d86c3-a562-430e-a633-d8bf9bb27284",
    alch = "64b824e7-50c5-475a-98c2-52026e372d77",
    ingredient = "18aef887-d7c7-46b9-9443-e3bb4af14ac9",
    dye = "d8ef5332-ed2f-42cb-817d-bd2164673223",
    camp = "14e17bf7-a466-404a-b097-29642492a2b2",
    book = "8a8e253a-c081-45a1-9fa2-91b6901dc568",
    lockpick = "1013e720-9b0f-4783-8686-9b5506840088",
}

-- shiny things that only sell. The jewelry has nothing in common but its name
local TRINKETS = { "Brooch", "Earring", "Locket", "Harper_Pin", "Necklace", "Bracelet", "Pendant" }

local cache = {}

-- stats attributes depend on the modifier list, reading a missing one throws
local function readStat(statEntry, field)
    local ok, value = pcall(function() return statEntry[field] end)
    if ok then return value end
end

local function tagged(itemGuid, tagId)
    return Osi.IsTagged(itemGuid, tagId) == 1
end

local function statBases(statsId)
    local baseSet, statName = {}, statsId
    for _ = 1, 12 do
        if not statName or statName == "" or baseSet[statName] then break end
        baseSet[statName] = true
        local statEntry = Ext.Stats.Get(statName)
        statName = statEntry and statEntry.Using
    end
    return baseSet
end

local function hasBase(baseSet, ...)
    for _, wanted in ipairs({ ... }) do
        if wanted:sub(-1) == "*" then
            local prefix = wanted:sub(1, -2)
            for baseName in pairs(baseSet) do
                if baseName:sub(1, #prefix) == prefix then return true end
            end
        elseif baseSet[wanted] then
            return true
        end
    end
    return false
end

local function useActions(template)
    local ok, actions = pcall(function()
        local found = Ext.Template.GetTemplate(template)
        return found and found.OnUsePeaceActions
    end)
    return ok and actions or nil
end

local GEAR = { weapon = true, shield = true, armor = true, jewelry = true, instrument = true, clothes = true }

local function gearType(statEntry)
    if statEntry.ModifierList == "Weapon" then return "weapon" end
    local slot = readStat(statEntry, "Slot") or ""
    if slot == "Melee Offhand Weapon" then return "shield" end
    if slot == "Amulet" or slot == "Ring" then return "jewelry" end
    if slot == "MusicalInstrument" then return "instrument" end
    if slot:find("^Vanity") or slot == "Underwear" then return "clothes" end
    return "armor"
end

local function itemType(itemGuid, statEntry, base, template)
    if Osi.IsContainer(itemGuid) == 1 then return "container" end
    local modList = statEntry and statEntry.ModifierList
    if modList == "Weapon" or modList == "Armor" then
        -- Weightless' salami is a club you can eat
        if modList == "Weapon" and (Osi.ItemGetSupplyValue(itemGuid) or 0) > 0 then return "camp" end
        return gearType(statEntry)
    end
    if tagged(itemGuid,TAG.key) then return "key" end
    if tagged(itemGuid,TAG.scroll) or base._MagicScroll then return "scroll" end
    if tagged(itemGuid,TAG.elixir) then return "elixir" end
    -- oils are coatings that inherit from _Potion
    if tagged(itemGuid,TAG.coating) then return "coating" end
    if tagged(itemGuid,TAG.potion) or base._Potion then return "potion" end
    if base._Poison then return "coating" end
    if tagged(itemGuid,TAG.arrow) or base._Arrow then return "arrow" end
    if tagged(itemGuid,TAG.grenade) or base._Grenade then return "grenade" end
    -- water gets thrown to soak enemies and put out fires, players don't count it as junk
    if hasBase(base, "CONS_DRINK_Water*") then return "grenade" end
    if tagged(itemGuid,TAG.alch) or tagged(itemGuid,TAG.ingredient) or base.BASE_ALCH_Ingredient or base.BASE_ALCH_Extract then
        return "ingredient"
    end
    if tagged(itemGuid,TAG.dye) or base._Dyes then return "dye" end
    -- plates and cups carry the FOOD tag too, they only count when they're worth camp supplies
    if (Osi.ItemGetSupplyValue(itemGuid) or 0) > 0 or tagged(itemGuid,TAG.camp) then return "camp" end
    if tagged(itemGuid,TAG.book) or hasBase(base, "OBJ_Book*", "BOOK_*") then return "book" end
    if tagged(itemGuid,TAG.lockpick) or hasBase(base, "OBJ_Kit_ThievesTools", "OBJ_Kit_TrapDisarm", "OBJ_Camp_Pack*") then
        return "tool"
    end
    local category = statEntry and readStat(statEntry, "ObjectCategory") or ""
    if category:find("^PreciousGem") or base.OBJ_GemGeneric then return "gem" end
    local actions = useActions(template)
    if actions and #actions > 0 then return "usable" end
    return "misc"
end

local function isPrecious(itemGuid, base)
    -- the Selune and Shar idols are built on a silver bar
    if hasBase(base, "OBJ_Metalbar*") then return not base.OBJ_Idol_Selune end
    local templateName = Osi.GetTemplate(itemGuid) or ""
    for _, word in ipairs(TRINKETS) do
        if templateName:find(word, 1, true) then return true end
    end
    return false
end

local function buildInfo(itemGuid, template, statsId)
    local statEntry = statsId and Ext.Stats.Get(statsId)
    local base = statBases(statsId)
    local itemInfo = { tpl = template, stats = statsId }
    itemInfo.gold = base._Gold == true or template == GOLD
    itemInfo.type = itemType(itemGuid, statEntry, base, template)
    itemInfo.gear = GEAR[itemInfo.type] == true
    itemInfo.precious = itemInfo.type == "misc" and isPrecious(itemGuid, base)
    itemInfo.rotten = statsId ~= nil and statsId:find("Rotten") ~= nil
    itemInfo.statRarity = statEntry and readStat(statEntry, "Rarity")
    return itemInfo
end

function Classify.get(itemGuid, entity)
    local template = uid(Osi.GetTemplate(itemGuid)) or (entity.ServerItem and entity.ServerItem.Template and entity.ServerItem.Template.Id)
    local statsId = entity.Data and entity.Data.StatsId
    if not template then return nil end
    local cacheKey = template .. "|" .. tostring(statsId)
    local itemInfo = cache[cacheKey]
    if not itemInfo then
        itemInfo = buildInfo(itemGuid, template, statsId)
        cache[cacheKey] = itemInfo
    end
    return itemInfo
end

local RARITY = { Common = 0, Uncommon = 1, Rare = 2, VeryRare = 3, Epic = 3, Legendary = 4, Unique = 4, Divine = 4, Sentinel = 0 }

-- 0 Common .. 4 Legendary. Value.Rarity counts like the stats do (see Smart Bags 1.0.17)
function Classify.rarity(entity, itemInfo)
    local rarity = entity.Value and entity.Value.Rarity
    if type(rarity) == "number" then return rarity end
    return RARITY[tostring(rarity or itemInfo.statRarity or "")] or 0
end

function Classify.value(entity)
    return entity.Value and tonumber(entity.Value.Value) or 0
end

-- the scripts also hand out and check plain stuff by template (healing potions, daggers, food),
-- so a template match only counts for the one-off kinds. The exact placed item always counts
local ONEOFF = { key = true, book = true, misc = true, usable = true }

function Classify.quest(itemGuid, itemInfo)
    if Osi.IsStoryItem(itemGuid) == 1 or QUEST_ITEMS[itemGuid] then return true end
    return ONEOFF[itemInfo.type] == true and QUEST_ITEMS[itemInfo.tpl] == true
end

local CAT = {
    gem = "gems", potion = "potions", elixir = "potions", scroll = "scrolls", arrow = "arrows",
    grenade = "bombs", coating = "coatings", ingredient = "ingredients", camp = "food", tool = "tools",
    key = "keys", dye = "dyes", book = "books",
}

-- which row of the window an item falls under, nil for things we never pick up on our own
function Classify.cat(entity, itemInfo)
    if itemInfo.gold then return "gold" end
    -- rotten food is worth a camp supply point or two, but nobody wants to carry it
    if itemInfo.rotten then return "junk" end
    if itemInfo.gear then return Classify.rarity(entity, itemInfo) > 0 and "magic" or "plain" end
    if CAT[itemInfo.type] then return CAT[itemInfo.type] end
    if (itemInfo.type == "misc" or itemInfo.type == "usable") and Classify.value(entity) > 0 then
        return itemInfo.precious and "gems" or "junk"
    end
end

-- the name it's shown with; the handle is the same in every language, so "never pick this up"
-- covers every copy that looks the same to the player, whatever template it came from
function Classify.nameKey(entity)
    local ok, handle = pcall(function() return entity.DisplayName.Name.Handle.Handle end)
    if ok and type(handle) == "string" and handle:sub(1, 1) == "h" then return handle end
end

function Classify.name(itemGuid)
    local handle = Osi.GetDisplayName(itemGuid)
    return handle and Ext.Loca.GetTranslatedString(handle) or ""
end

function Classify.reset()
    cache = {}
end
