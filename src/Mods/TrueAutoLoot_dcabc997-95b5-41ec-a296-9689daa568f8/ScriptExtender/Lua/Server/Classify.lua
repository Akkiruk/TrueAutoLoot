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

local cache = {}

-- stats attributes depend on the modifier list, reading a missing one throws
local function get(stat, key)
    local ok, v = pcall(function() return stat[key] end)
    if ok then return v end
end

local function tagged(item, tag)
    return Osi.IsTagged(item, tag) == 1
end

local function bases(statsId)
    local set, name = {}, statsId
    for _ = 1, 12 do
        if not name or name == "" or set[name] then break end
        set[name] = true
        local s = Ext.Stats.Get(name)
        name = s and s.Using
    end
    return set
end

local function hasBase(set, ...)
    for _, wanted in ipairs({ ... }) do
        if wanted:sub(-1) == "*" then
            local pre = wanted:sub(1, -2)
            for name in pairs(set) do
                if name:sub(1, #pre) == pre then return true end
            end
        elseif set[wanted] then
            return true
        end
    end
    return false
end

local function useActions(tpl)
    local ok, list = pcall(function()
        local t = Ext.Template.GetTemplate(tpl)
        return t and t.OnUsePeaceActions
    end)
    return ok and list or nil
end

local GEAR = { weapon = true, shield = true, armor = true, jewelry = true, instrument = true, clothes = true }

local function gearType(stat)
    if stat.ModifierList == "Weapon" then return "weapon" end
    local slot = get(stat, "Slot") or ""
    if slot == "Melee Offhand Weapon" then return "shield" end
    if slot == "Amulet" or slot == "Ring" then return "jewelry" end
    if slot == "MusicalInstrument" then return "instrument" end
    if slot:find("^Vanity") or slot == "Underwear" then return "clothes" end
    return "armor"
end

local function itemType(item, stat, base, tpl)
    if Osi.IsContainer(item) == 1 then return "container" end
    local list = stat and stat.ModifierList
    if list == "Weapon" or list == "Armor" then
        -- Weightless' salami is a club you can eat
        if list == "Weapon" and (Osi.ItemGetSupplyValue(item) or 0) > 0 then return "camp" end
        return gearType(stat)
    end
    if tagged(item, TAG.key) then return "key" end
    if tagged(item, TAG.scroll) or base._MagicScroll then return "scroll" end
    if tagged(item, TAG.elixir) then return "elixir" end
    -- oils are coatings that inherit from _Potion
    if tagged(item, TAG.coating) then return "coating" end
    if tagged(item, TAG.potion) or base._Potion then return "potion" end
    if base._Poison then return "coating" end
    if tagged(item, TAG.arrow) or base._Arrow then return "arrow" end
    if tagged(item, TAG.grenade) or base._Grenade then return "grenade" end
    -- water gets thrown to soak enemies and put out fires, players don't count it as junk
    if hasBase(base, "CONS_DRINK_Water*") then return "grenade" end
    if tagged(item, TAG.alch) or tagged(item, TAG.ingredient) or base.BASE_ALCH_Ingredient or base.BASE_ALCH_Extract then
        return "ingredient"
    end
    if tagged(item, TAG.dye) or base._Dyes then return "dye" end
    -- plates and cups carry the FOOD tag too, they only count when they're worth camp supplies
    if (Osi.ItemGetSupplyValue(item) or 0) > 0 or tagged(item, TAG.camp) then return "camp" end
    if tagged(item, TAG.book) or hasBase(base, "OBJ_Book*", "BOOK_*") then return "book" end
    if tagged(item, TAG.lockpick) or hasBase(base, "OBJ_Kit_ThievesTools", "OBJ_Kit_TrapDisarm", "OBJ_Camp_Pack*") then
        return "tool"
    end
    local cat = stat and get(stat, "ObjectCategory") or ""
    if cat:find("^PreciousGem") or base.OBJ_GemGeneric then return "gem" end
    local acts = useActions(tpl)
    if acts and #acts > 0 then return "usable" end
    return "misc"
end

local function build(item, tpl, statsId)
    local stat = statsId and Ext.Stats.Get(statsId)
    local base = bases(statsId)
    local info = { tpl = tpl, stats = statsId }
    info.gold = base._Gold == true or tpl == GOLD
    info.type = itemType(item, stat, base, tpl)
    info.gear = GEAR[info.type] == true
    info.rotten = statsId ~= nil and statsId:find("Rotten") ~= nil
    info.statRarity = stat and get(stat, "Rarity")
    return info
end

function Classify.get(item, e)
    local tpl = uid(Osi.GetTemplate(item)) or (e.ServerItem and e.ServerItem.Template and e.ServerItem.Template.Id)
    local statsId = e.Data and e.Data.StatsId
    if not tpl then return nil end
    local key = tpl .. "|" .. tostring(statsId)
    local info = cache[key]
    if not info then
        info = build(item, tpl, statsId)
        cache[key] = info
    end
    return info
end

local RARITY = { Common = 0, Uncommon = 1, Rare = 2, VeryRare = 3, Epic = 3, Legendary = 4, Unique = 4, Divine = 4, Sentinel = 0 }

-- 0 Common .. 4 Legendary. Value.Rarity counts like the stats do (see Smart Bags 1.0.17)
function Classify.rarity(e, info)
    local r = e.Value and e.Value.Rarity
    if type(r) == "number" then return r end
    return RARITY[tostring(r or info.statRarity or "")] or 0
end

function Classify.value(e)
    return e.Value and tonumber(e.Value.Value) or 0
end

-- the scripts also hand out and check plain stuff by template (healing potions, daggers, food),
-- so a template match only counts for the one-off kinds. The exact placed item always counts
local ONEOFF = { key = true, book = true, misc = true, usable = true }

function Classify.quest(item, info)
    if Osi.IsStoryItem(item) == 1 or QUEST_ITEMS[item] then return true end
    return ONEOFF[info.type] == true and QUEST_ITEMS[info.tpl] == true
end

local CAT = {
    gem = "gems", potion = "potions", elixir = "potions", scroll = "scrolls", arrow = "arrows",
    grenade = "bombs", coating = "coatings", ingredient = "ingredients", camp = "food", tool = "tools",
    key = "keys", dye = "dyes", book = "books",
}

-- which row of the window an item falls under, nil for things we never pick up on our own
function Classify.cat(e, info)
    if info.gold then return "gold" end
    -- rotten food is worth a camp supply point or two, but nobody wants to carry it
    if info.rotten then return "junk" end
    if info.gear then return Classify.rarity(e, info) > 0 and "magic" or "plain" end
    if CAT[info.type] then return CAT[info.type] end
    if (info.type == "misc" or info.type == "usable") and Classify.value(e) > 0 then return "junk" end
end

-- the name it's shown with; the handle is the same in every language, so "never pick this up"
-- covers every copy that looks the same to the player, whatever template it came from
function Classify.nameKey(e)
    local ok, h = pcall(function() return e.DisplayName.Name.Handle.Handle end)
    if ok and type(h) == "string" and h:sub(1, 1) == "h" then return h end
end

function Classify.name(item)
    local h = Osi.GetDisplayName(item)
    return h and Ext.Loca.GetTranslatedString(h) or ""
end

function Classify.reset()
    cache = {}
end
