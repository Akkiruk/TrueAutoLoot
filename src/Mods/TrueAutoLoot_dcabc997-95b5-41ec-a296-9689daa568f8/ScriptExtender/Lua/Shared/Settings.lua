-- Each player has their own copy of these, kept in the save.
Settings = {}

-- one row each in the window, in this order. what = what the row covers, for the tooltip
Settings.CATS = {
    { id = "gold", name = N("Gold"), what = N("Coins and gold piles."), def = "take" },
    { id = "gems", name = N("Gems"), what = N("Gems."), def = "take" },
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
    local s = {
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
        emptyLabel = true,
        who = "party", -- party, main or active: who picks things up
        welcomed = false,
        cats = {},
        never = {},
    }
    for _, c in ipairs(Settings.CATS) do s.cats[c.id] = c.def end
    return s
end

local function isMode(v)
    return v == "take" or v == "glow" or v == "off"
end

-- anything missing or broken gets the default, so an old or hand-edited copy can't break anything
function Settings.clean(s)
    local d = Settings.defaults()
    if type(s) ~= "table" then return d end
    for k, v in pairs(d) do
        if type(v) ~= "table" and type(s[k]) == type(v) then d[k] = s[k] end
    end
    if d.who ~= "party" and d.who ~= "main" and d.who ~= "active" then d.who = "party" end
    d.range = math.max(Settings.RANGE_MIN, math.min(Settings.RANGE_MAX, math.floor(d.range + 0.5)))
    if type(s.cats) == "table" then
        for id in pairs(d.cats) do
            if isMode(s.cats[id]) then d.cats[id] = s.cats[id] end
        end
    end
    if type(s.never) == "table" then
        for k, name in pairs(s.never) do
            if type(k) == "string" and type(name) == "string" then d.never[k] = name end
        end
    end
    return d
end
