local loaded = false
local playing = false -- past character creation, the hotbar spells are there

local function saveSettings()
    Ext.Vars.GetModVariables(ModuleUUID).TrueAutoLoot = { players = Loot.settings }
end

local function loadSettings()
    local saved = Ext.Vars.GetModVariables(ModuleUUID).TrueAutoLoot or {}
    Loot.settings = {}
    for avatar, settings in pairs(saved.players or {}) do
        if uid(avatar) then Loot.settings[avatar] = Settings.clean(settings) end
    end
end

local function userOf(peerId)
    -- peer id to user id, same as MCM does it
    return peerId - peerId % 65536 + 1
end


local function grantSpells(charGuid)
    for _, spell in ipairs({ SPELLS.settings, SPELLS.now }) do
        if Osi.HasSpell(charGuid, spell) ~= 1 then Osi.AddSpell(charGuid, spell, 0, 1) end
    end
end

local function onRequest(channel, handler)
    channel:SetRequestHandler(function(request, peerId)
        local userId = userOf(peerId)
        if not loaded then return { error = LU(userId, "Load a save first.") } end
        local avatar = Loot.avatarOfUser(userId)
        if not avatar then return { error = LU(userId, "Your character isn't ready yet, try again in a moment.") } end
        local ok, result = pcall(handler, request, userId, avatar)
        if not ok then
            Ext.Utils.PrintWarning("[TrueAutoLoot] " .. tostring(result))
            return { error = LU(userId, "Something went wrong, the Script Extender console has the details.") }
        end
        return result
    end)
end

local function logFor(avatar)
    local entries = {}
    for _, entry in ipairs(Loot.logs[avatar] or {}) do
        entries[#entries + 1] = { name = entry.name, key = entry.key, n = entry.n, who = entry.who, cat = entry.cat }
    end
    return entries
end

function Loot.sendLog(avatar)
    local userId = Osi.GetReservedUserID(avatar)
    if userId then Net.Feed:SendToClient({ log = logFor(avatar) }, userId) end
end

onRequest(Net.Get, function(request, userId, avatar)
    return { settings = Loot.get(avatar), log = logFor(avatar), ready = playing, new = Loot.settings[avatar] == nil }
end)

-- a new game starts with what the player had last time
onRequest(Net.Start, function(request, userId, avatar)
    if not Loot.settings[avatar] then
        Loot.settings[avatar] = Settings.clean(request.settings)
        saveSettings()
        Loot.sendEmpty(userId, Loot.settings[avatar].emptyLabel)
        Loot.forget()
    end
    return { settings = Loot.settings[avatar] }
end)

onRequest(Net.Set, function(request, userId, avatar)
    if type(request.settings) ~= "table" then return { ok = false } end
    local settings = Settings.clean(request.settings)
    -- the Never list only changes through its own buttons, so a slow reply can't undo one
    settings.never = Loot.get(avatar).never
    if settings.emptyLabel ~= Loot.get(avatar).emptyLabel then Loot.sendEmpty(userId, settings.emptyLabel) end
    Loot.settings[avatar] = settings
    saveSettings()
    -- things passed over before may count now, and glows may need to go
    Loot.forget()
    return { ok = true }
end)

local REASONS = {
    fight = N("Not during a fight. Try again once it's over."),
    busy = N("Not while you're talking, trading or busy. Try again in a moment."),
}

-- the window translates the reason itself, it may be drawing in English
onRequest(Net.Now, function(request, userId, avatar)
    local count, reason = Loot.now(avatar)
    if not count then return { reason = REASONS[reason] } end
    return { count = count }
end)

-- cut to a length without splitting a letter in two
local function trim(message, maxBytes)
    if #message <= maxBytes then return message end
    local cutAt = maxBytes
    while cutAt > 0 and message:byte(cutAt + 1) and message:byte(cutAt + 1) >= 0x80 and message:byte(cutAt + 1) < 0xC0 do
        cutAt = cutAt - 1
    end
    return message:sub(1, cutAt)
end

-- "never pick this up" from the log, and "allow it again" from the list
onRequest(Net.Never, function(request, userId, avatar)
    local settings = Loot.get(avatar)
    if type(request.key) == "string" and request.key ~= "" then
        if request.on then
            settings.never[request.key] = type(request.name) == "string" and trim(request.name, 80) or request.key
        else
            settings.never[request.key] = nil
        end
        Loot.settings[avatar] = settings
        saveSettings()
        Loot.forget()
    end
    return { never = settings.never, log = logFor(avatar) }
end)

onRequest(Net.Log, function(request, userId, avatar)
    return { log = logFor(avatar) }
end)

local function started(level)
    loadSettings()
    Classify.reset()
    Loot.clear()
    Loot.refresh()
    loaded = true
    playing = not level:find("^SYS_CC")
    if not playing then return end
    for member in pairs(Loot.party) do grantSpells(member) end
end

Ext.Osiris.RegisterListener("LevelGameplayStarted", 2, "after", function(level, editor) started(level) end)

-- a Lua reset from the console wipes everything above, and no level start follows it
Ext.Events.ResetCompleted:Subscribe(function()
    local hostGuid = Osi.GetHostCharacter()
    if hostGuid then started(Osi.GetRegion(hostGuid) or "") end
end)

-- back to the menu or into another save: stop until the next level is up
Ext.Events.GameStateChanged:Subscribe(function(event)
    local state = tostring(event.ToState)
    if state == "UnloadLevel" or state == "UnloadSession" or state == "Menu" then
        loaded = false
        Loot.clear()
    end
end)

local elapsed = 0
Ext.Events.Tick:Subscribe(function(event)
    if not loaded then return end
    elapsed = elapsed + event.Time.DeltaTime
    if elapsed < 0.7 then return end
    elapsed = 0
    local ok, err = pcall(Loot.tick)
    if not ok then Ext.Utils.PrintWarning("[TrueAutoLoot] " .. tostring(err)) end
end)

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", function(charGuid)
    if not loaded then return end
    Loot.refresh()
    local member = uid(charGuid)
    if playing and Loot.party[member] then grantSpells(member) end
end)

Ext.Osiris.RegisterListener("CharacterLeftParty", 1, "after", function(charGuid)
    if loaded then Loot.refresh() end
end)

-- a body only becomes lootable a moment after the fight
Ext.Osiris.RegisterListener("CombatEnded", 1, "after", function(combat)
    if not loaded then return end
    for member in pairs(Loot.party) do Loot.wait(member, 1500) end
    Ext.Timer.WaitFor(1600, function() Loot.forget() end)
end)

Ext.Osiris.RegisterListener("Died", 1, "after", function(charGuid)
    local bodyGuid = uid(charGuid)
    if loaded and bodyGuid then Ext.Timer.WaitFor(1600, function() Loot.forget(bodyGuid) end) end
end)

-- someone picked the lock: that chest counts now
Ext.Osiris.RegisterListener("Unlocked", 3, "after", function(itemGuid, charGuid, keyGuid)
    if loaded then Loot.forget(uid(itemGuid)) end
end)

-- moving things into someone's inventory mid-jump stops the jump dead, so hold off from the
-- moment it starts. Same for flying and teleporting
local MOVES = { "Jump", "Fly", "MistyStep", "Teleport", "DimensionDoor", "FarStep", "Shadow_Step" }

Ext.Osiris.RegisterListener("UsingSpell", 5, "after", function(caster, spell, spellType, element, storyActionID)
    local member = uid(caster)
    if not loaded or not Loot.party[member] then return end
    for _, moveSpell in ipairs(MOVES) do
        if spell:find(moveSpell) then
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
        local userId = Osi.GetReservedUserID(member)
        if userId then Net.Open:SendToClient({}, userId) end
    elseif spell == SPELLS.now then
        local count, reason = Loot.now(Loot.avatar(member))
        if not count then
            Osi.ShowNotification(member, LC(member, REASONS[reason]))
        elseif count == 0 then
            Osi.ShowNotification(member, LC(member, "Nothing to pick up nearby."))
        end
    end
end)

-- whatever a party member drops, throws, sells or puts away stays where they left it.
-- Marked straight away, a scan can come along before any timer would fire
Ext.Osiris.RegisterListener("RemovedFrom", 2, "after", function(itemGuid, holder)
    if not loaded then return end
    itemGuid, holder = uid(itemGuid), uid(holder)
    if not itemGuid or not holder then return end
    Loot.removed(itemGuid, holder)
    if not Loot.party[Loot.top(holder)] then
        -- the chest still lists it for a moment
        Ext.Timer.WaitFor(150, function() Loot.checkEmpty(holder) end)
        return
    end
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem then return end
    entity.Vars.TrueAutoLoot_Left = true
    -- sold to a trader: nothing to remember, the mark would just sit in the save
    Ext.Timer.WaitFor(300, function()
        local newHolder = Loot.top(itemGuid)
        local itemEntity = Ext.Entity.Get(itemGuid)
        if itemEntity and newHolder ~= itemGuid and Osi.IsCharacter(newHolder) == 1 and not Loot.party[newHolder] then
            itemEntity.Vars.TrueAutoLoot_Left = nil
        end
    end)
end)

Ext.Osiris.RegisterListener("AddedTo", 3, "after", function(itemGuid, holder, addType)
    if not loaded then return end
    itemGuid = uid(itemGuid)
    if not itemGuid then return end
    -- only moved between our own people, or picked up by hand: nothing to remember or glow
    holder = uid(holder)
    local top = holder and Loot.top(holder)
    if top and not Loot.party[top] then
        Loot.checkEmpty(holder)
        -- loot mods fill chests and bodies late, often after we already looked inside
        Loot.forget(top)
    end
    if Loot.party[Loot.top(itemGuid)] then
        local entity = Ext.Entity.Get(itemGuid)
        if entity and entity.Vars.TrueAutoLoot_Left then entity.Vars.TrueAutoLoot_Left = nil end
        Loot.unglow(itemGuid)
        Loot.landed(itemGuid)
    end
end)
