-- Each player has their own copy of these, kept in the save.
Settings = {}

-- one row each in the window, in this order. what = what the row covers, for the tooltip
Settings.CATS = {
    { id = "gold", name = N("Gold"), what = N("Coins and gold piles."), def = "take" },
    { id = "gems", name = N("Gems, ingots and jewelry"), what = N("Gems, bars of gold or silver, and jewelry you can't wear, like brooches and earrings. Rings and amulets you can wear count as armour."), def = "take" },
    { id = "potions", name = N("Potions and elixirs"), what = N("Healing potions, elixirs and other drinkable potions."), def = "take" },
    { id = "scrolls", name = N("Scrolls"), what = N("Spell scrolls."), def = "take" },
    { id = "arrows", name = N("Arrows"), what = N("Special arrows."), def = "take" },
    { id = "bombs", name = N("Bombs and throwables"), what = N("Alchemist's fire, acid vials, smokepowder, bottles of water and other things you throw."), def = "take" },
    { id = "coatings", name = N("Poisons and weapon oils"), what = N("Poisons and oils you put on a weapon."), def = "take" },
    { id = "ingredients", name = N("Alchemy ingredients"), what = N("Plants, mushrooms and other things you make potions from."), def = "take" },
    { id = "food", name = N("Camp food"), what = N("Food and drink that counts as camp supplies."), def = "take" },
    { id = "tools", name = N("Lockpicks and kits"), what = N("Thieves' tools and trap disarm kits."), def = "take" },
    { id = "keys", name = N("Keys"), what = N("Keys. Keys a quest needs are never taken, they glow purple instead."), def = "take" },
    { id = "dyes", name = N("Dyes"), what = N("Dyes for your clothes and armour."), def = "take" },
    { id = "books", name = N("Books and notes"), what = N("Books, letters and notes. Ones a quest needs are never taken, they glow purple instead."), def = "glow" },
    { id = "magic", name = N("Magic weapons and armour"), what = N("Weapons, armour, shields, rings and amulets that are Uncommon or better (green, blue, purple, gold names)."), def = "take" },
    { id = "plain", name = N("Plain weapons, armour and clothes"), what = N("Ordinary weapons, armour, clothes and instruments (white names). Heavy, and mostly only worth a little gold."), def = "off" },
    { id = "junk", name = N("Junk you can sell"), what = N("Cups, plates, candlesticks and other odds and ends that are only worth gold."), def = "off" },
}

Settings.RANGE_MIN, Settings.RANGE_MAX = 3, 15

function Settings.defaults()
    local settings = {
        v = 1,
        auto = true,
        range = 8,
        ground = true,
        bodies = true,
        chests = true,
        questGlow = true,
        locked = true,
        lockedLoot = true,
        popups = true,
        junkWares = true,
        junkMin = 0, -- gold, for one item. 0 = all junk
        emptyLabel = true,
        who = "party", -- party, main or active: who picks things up
        welcomed = false,
        cats = {},
        never = {},
    }
    for _, category in ipairs(Settings.CATS) do settings.cats[category.id] = category.def end
    return settings
end

local function isMode(value)
    return value == "take" or value == "glow" or value == "off"
end

-- anything missing or broken gets the default, so an old or hand-edited copy can't break anything
function Settings.clean(saved)
    local result = Settings.defaults()
    if type(saved) ~= "table" then return result end
    for field, value in pairs(result) do
        if type(value) ~= "table" and type(saved[field]) == type(value) then result[field] = saved[field] end
    end
    if result.who ~= "party" and result.who ~= "main" and result.who ~= "active" then result.who = "party" end
    result.range = math.max(Settings.RANGE_MIN, math.min(Settings.RANGE_MAX, math.floor(result.range + 0.5)))
    result.junkMin = math.max(0, math.floor(result.junkMin))
    if type(saved.cats) == "table" then
        for catId in pairs(result.cats) do
            if isMode(saved.cats[catId]) then result.cats[catId] = saved.cats[catId] end
        end
    end
    if type(saved.never) == "table" then
        for nameKey, name in pairs(saved.never) do
            if type(nameKey) == "string" and type(name) == "string" then result.never[nameKey] = name end
        end
    end
    return result
end
