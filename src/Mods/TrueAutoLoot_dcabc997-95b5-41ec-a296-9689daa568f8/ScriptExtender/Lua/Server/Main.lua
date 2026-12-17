local loaded = false
local playing = false -- past character creation, the hotbar spells are there

local function store()
    Ext.Vars.GetModVariables(ModuleUUID).TrueAutoLoot = { players = Loot.settings }
end

local function restore()
    local saved = Ext.Vars.GetModVariables(ModuleUUID).TrueAutoLoot or {}
    Loot.settings = {}
    for avatar, opts in pairs(saved.players or {}) do
        if uid(avatar) then Loot.settings[avatar] = Settings.clean(opts) end
    end
end

local function userOf(peer)
    -- peer id to user id, same as MCM does it
    return peer - peer % 65536 + 1
end


local function grant(char)
    for _, spell in ipairs({ SPELLS.settings, SPELLS.now }) do
        if Osi.HasSpell(char, spell) ~= 1 then Osi.AddSpell(char, spell, 0, 1) end
    end
end

local function handle(ch, fn)
    ch:SetRequestHandler(function(data, peer)
        local user = userOf(peer)
        if not loaded then return { error = LU(user, "Load a save first.") } end
        local avatar = Loot.avatarOfUser(user)
        if not avatar then return { error = LU(user, "Your character isn't ready yet, try again in a moment.") } end
        local ok, res = pcall(fn, data, user, avatar)
        if not ok then
            Ext.Utils.PrintWarning("[TrueAutoLoot] " .. tostring(res))
            return { error = LU(user, "Something went wrong, the Script Extender console has the details.") }
        end
        return res
    end)
end

local function logFor(avatar)
    local out = {}
    for _, entry in ipairs(Loot.logs[avatar] or {}) do
        out[#out + 1] = { name = entry.name, key = entry.key, n = entry.n, who = entry.who, cat = entry.cat }
    end
    return out
end

function Loot.sendLog(avatar)
    local user = Osi.GetReservedUserID(avatar)
    if user then Net.Feed:SendToClient({ log = logFor(avatar) }, user) end
end

handle(Net.Get, function(data, user, avatar)
    return { settings = Loot.get(avatar), log = logFor(avatar), ready = playing }
end)

handle(Net.Set, function(data, user, avatar)
    if type(data.settings) ~= "table" then return { ok = false } end
    local opts = Settings.clean(data.settings)
    -- the Never list only changes through its own buttons, so a slow reply can't undo one
    opts.never = Loot.get(avatar).never
    if opts.emptyLabel ~= Loot.get(avatar).emptyLabel then Loot.sendEmpty(user, opts.emptyLabel) end
    Loot.settings[avatar] = opts
    store()
    -- things passed over before may count now, and glows may need to go
    Loot.forget()
    return { ok = true }
end)

local REASONS = {
    fight = N("Not during a fight. Try again once it's over."),
    busy = N("Not while you're talking, trading or busy. Try again in a moment."),
}

-- the window translates the reason itself, it may be drawing in English
handle(Net.Now, function(data, user, avatar)
    local n, why = Loot.now(avatar)
    if not n then return { reason = REASONS[why] } end
    return { count = n }
end)

-- cut to a length without splitting a letter in two
local function trim(text, bytes)
    if #text <= bytes then return text end
    local cut = bytes
    while cut > 0 and text:byte(cut + 1) and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xC0 do
        cut = cut - 1
    end
    return text:sub(1, cut)
end

-- "never pick this up" from the log, and "allow it again" from the list
handle(Net.Never, function(data, user, avatar)
    local opts = Loot.get(avatar)
    if type(data.key) == "string" and data.key ~= "" then
        if data.on then
            opts.never[data.key] = type(data.name) == "string" and trim(data.name, 80) or data.key
        else
            opts.never[data.key] = nil
        end
        store()
        Loot.forget()
    end
    return { never = opts.never, log = logFor(avatar) }
end)

handle(Net.Log, function(data, user, avatar)
    return { log = logFor(avatar) }
end)

local function started(level)
    restore()
    Classify.reset()
    Loot.clear()
    Loot.refresh()
    loaded = true
    playing = not level:find("^SYS_CC")
    if not playing then return end
    for member in pairs(Loot.party) do grant(member) end
end

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", function(level, editor) started(level) end)

-- a Lua reset from the console wipes everything above, and no level start follows it
Ext.Events.ResetCompleted:Subscribe(function()
    local host = Osi.GetHostCharacter()
    if host then started(Osi.GetRegion(host) or "") end
end)

-- back to the menu or into another save: stop until the next level is up
Ext.Events.GameStateChanged:Subscribe(function(e)
    local to = tostring(e.ToState)
    if to == "UnloadLevel" or to == "UnloadSession" or to == "Menu" then
        loaded = false
        Loot.clear()
    end
end)

local acc = 0
Ext.Events.Tick:Subscribe(function(e)
    if not loaded then return end
    acc = acc + e.Time.DeltaTime
    if acc < 0.7 then return end
    acc = 0
    local ok, err = pcall(Loot.tick)
    if not ok then Ext.Utils.PrintWarning("[TrueAutoLoot] " .. tostring(err)) end
end)

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", function(char)
    if not loaded then return end
    Loot.refresh()
    local member = uid(char)
    if playing and Loot.party[member] then grant(member) end
end)

Ext.Osiris.RegisterListener("CharacterLeftParty", 1, "after", function(char)
    if loaded then Loot.refresh() end
end)

-- a body only becomes lootable a moment after the fight
Ext.Osiris.RegisterListener("CombatEnded", 1, "after", function(combat)
    if not loaded then return end
    for member in pairs(Loot.party) do Loot.wait(member, 1500) end
    Ext.Timer.WaitFor(1600, function() Loot.forget() end)
end)

Ext.Osiris.RegisterListener("Died", 1, "after", function(char)
    local body = uid(char)
    if loaded and body then Ext.Timer.WaitFor(1600, function() Loot.forget(body) end) end
end)

-- someone picked the lock: that chest counts now
Ext.Osiris.RegisterListener("Unlocked", 3, "after", function(item, char, key)
    if loaded then Loot.forget(uid(item)) end
end)

-- moving things into someone's inventory mid-jump stops the jump dead, so hold off from the
-- moment it starts. Same for flying and teleporting
local MOVES = { "Jump", "Fly", "MistyStep", "Teleport", "DimensionDoor", "FarStep", "Shadow_Step" }

Ext.Osiris.RegisterListener("UsingSpell", 5, "after", function(caster, spell, spellType, element, storyActionID)
    local member = uid(caster)
    if not loaded or not Loot.party[member] then return end
    for _, move in ipairs(MOVES) do
        if spell:find(move) then
            Loot.wait(member, 3000)
            return
        end
    end
end)

Ext.Osiris.RegisterListener("CastedSpell", 5, "after", function(caster, spell, spellType, element, action)
    if not loaded then return end
    local member = uid(caster)
    if not Loot.party[member] then return end
    if spell == SPELLS.settings then
        local user = Osi.GetReservedUserID(member)
        if user then Net.Open:SendToClient({}, user) end
    elseif spell == SPELLS.now then
        local n, why = Loot.now(Loot.avatar(member))
        if not n then
            Osi.ShowNotification(member, LC(member, REASONS[why]))
        elseif n == 0 then
            Osi.ShowNotification(member, LC(member, "Nothing to pick up nearby."))
        end
    end
end)

-- whatever a party member drops, throws, sells or puts away stays where they left it.
-- Marked straight away, a scan can come along before any timer would fire
Ext.Osiris.RegisterListener("RemovedFrom", 2, "after", function(obj, holder)
    if not loaded then return end
    obj, holder = uid(obj), uid(holder)
    if not obj or not holder then return end
    Loot.removed(obj, holder)
    if not Loot.party[Loot.top(holder)] then
        -- the chest still lists it for a moment
        Ext.Timer.WaitFor(150, function() Loot.checkEmpty(holder) end)
        return
    end
    local e = Ext.Entity.Get(obj)
    if not e or not e.ServerItem then return end
    e.Vars.TrueAutoLoot_Left = true
    -- sold to a trader: nothing to remember, the mark would just sit in the save
    Ext.Timer.WaitFor(300, function()
        local holder = Loot.top(obj)
        local item = Ext.Entity.Get(obj)
        if item and holder ~= obj and Osi.IsCharacter(holder) == 1 and not Loot.party[holder] then
            item.Vars.TrueAutoLoot_Left = nil
        end
    end)
end)

Ext.Osiris.RegisterListener("AddedTo", 3, "after", function(obj, holder, addType)
    if not loaded then return end
    obj = uid(obj)
    if not obj then return end
    -- only moved between our own people, or picked up by hand: nothing to remember or glow
    holder = uid(holder)
    if holder and not Loot.party[Loot.top(holder)] then Loot.checkEmpty(holder) end
    if Loot.party[Loot.top(obj)] then
        local e = Ext.Entity.Get(obj)
        if e and e.Vars.TrueAutoLoot_Left then e.Vars.TrueAutoLoot_Left = nil end
        Loot.unglow(obj)
        Loot.landed(obj)
    end
end)
