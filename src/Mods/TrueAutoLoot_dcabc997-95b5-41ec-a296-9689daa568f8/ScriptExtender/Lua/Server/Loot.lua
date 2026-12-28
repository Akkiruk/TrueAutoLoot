-- Only take what the player could take by hand without it counting as stealing, and leave the
-- world as the game would: no unlocking, no disarming, no clearing owners, no opening anything.
Loot = {
    party = {},
    settings = {}, -- by the player's avatar
    logs = {},     -- by avatar, newest last, not saved
}

-- per player, so one player's settings don't hide loot from another
local skip = {}     -- avatar -> object -> when to look at it again
local glowing = {}  -- object -> { till, avatar, kind }
local queue = {}
local queued = {}   -- item -> true while it waits in the queue
local lastScan = {} -- char -> { x, z, time }
local busy = {}     -- char -> time it may loot again
local campChests = {}
local waiting = {}    -- avatar -> since when we've been waiting for their last settings
local handLooted = {} -- body or chest a player took something out of themselves: no more sparkle
local cameFrom = {}   -- item -> the body or chest it just left
local moving = {}     -- item -> when we moved it ourselves
local emptyNow = {}   -- chest -> true while nothing's in it
local leftHeavy = {}  -- avatar -> object -> the items in it nobody could carry

-- a new game asks the player's PC what they had last time, no answer by then means the defaults
local ANSWER_MS = 30000
local GLOW_MS = 12000 -- refreshed while someone is near, runs out by itself after
local RECHECK_EMPTY = 20000
local RECHECK_TOOK = 3000
local MAX_HEIGHT = 2.5
-- paintings, hanging meat and the top shelf can be this high, if it's our floor they hang above
local MAX_HANGING = 6
local EYES = 1.7
-- line of sight is picky about small things on the floor, so right next to it distance is enough
local CLOSE, CLOSE_HEIGHT = 2, 1.5
local PER_TICK = 12
local SCAN_EVERY = 1200
-- a little room left over, so someone filled up during a strength buff can still walk after it
local HEADROOM = 0.9
-- what people mind missing most may fill that last bit too, once nobody has normal room left
local USE_ALL = { magic = true, scrolls = true }

local function now()
    return Ext.Utils.MonotonicTime()
end

local function hasFlag(list, flagName)
    for _, flag in pairs(list or {}) do
        if tostring(flag) == flagName then return true end
    end
    return false
end

local HIDDEN = { "Invisible", "Invisible2", "OffStage", "ReservedForDialog", "Destroy", "Destroyed", "InUse",
    "LevelTransitionPending" }

-- staged by a quest, hidden, switched off by a script, busy in a scene or on its way out
local function isHidden(entity)
    if entity.Stealth or entity.InteractionDisabled then return true end
    local server = entity.ServerItem or entity.ServerCharacter
    for _, flagName in ipairs(HIDDEN) do
        if hasFlag(server.Flags, flagName) then return true end
    end
    return entity.ServerItem ~= nil and hasFlag(entity.ServerItem.Flags2, "InAutomatedDialog")
end

local avatarOf = {}
function Loot.refresh()
    Loot.party, avatarOf = {}, {}
    local byUser = {}
    for _, dbRow in pairs(Osi.DB_Avatars:Get(nil)) do
        local avatar = uid(dbRow[1])
        local userId = avatar and Osi.GetReservedUserID(avatar)
        if userId and not byUser[userId] then byUser[userId] = avatar end
    end
    local members = {}
    for _, dbRow in pairs(Osi.DB_PartyMembers:Get(nil)) do
        local charGuid = uid(dbRow[1])
        -- guests, pets and summons leave sooner or later and take what they carry with them
        if charGuid and Osi.IsSummon(charGuid) ~= 1 and Osi.IsPartyFollower(charGuid) ~= 1 and Osi.IsPlayer(charGuid) == 1 then
            members[#members + 1] = charGuid
        end
    end
    -- someone who joined and was handed a companion has no avatar of their own: that companion
    -- stands in for one
    for _, member in ipairs(members) do
        local userId = Osi.GetReservedUserID(member)
        if userId and not byUser[userId] then byUser[userId] = member end
    end
    local hostGuid = uid(Osi.GetHostCharacter())
    for _, member in ipairs(members) do
        Loot.party[member] = true
        avatarOf[member] = byUser[Osi.GetReservedUserID(member)] or hostGuid
    end
    campChests = {}
    for _, dbRow in pairs(Osi.DB_Camp_UserCampChest:Get(nil, nil)) do
        local chestGuid = uid(dbRow[2])
        if chestGuid then campChests[chestGuid] = true end
    end
end

function Loot.avatar(charGuid)
    return avatarOf[charGuid] or uid(Osi.GetHostCharacter())
end

-- the character that a player's settings hang off
function Loot.avatarOfUser(userId)
    for charGuid, avatar in pairs(avatarOf) do
        if Osi.GetReservedUserID(charGuid) == userId then return avatar end
    end
end

-- the others still count as party, they just never pick anything up
function Loot.looter(charGuid)
    local avatar = Loot.avatar(charGuid)
    local who = Loot.get(avatar).who
    if who == "main" then return charGuid == avatar end
    if who == "active" then
        local userId = Osi.GetReservedUserID(charGuid)
        return userId ~= nil and uid(Osi.GetCurrentCharacter(userId)) == charGuid
    end
    return true
end

function Loot.get(avatar)
    return Loot.settings[avatar] or Settings.defaults()
end

-- taking things before we know if they even want that would be too late to undo
local function knowsSettings(avatar)
    if Loot.settings[avatar] then return true end
    waiting[avatar] = waiting[avatar] or now()
    return now() - waiting[avatar] > ANSWER_MS
end

function Loot.forget(object)
    if not object then
        skip = {}
        return
    end
    for _, list in pairs(skip) do list[object] = nil end
end

local function isOurs(charGuid)
    return charGuid ~= nil and (Loot.party[charGuid] or Osi.IsPartyMember(charGuid, 1) == 1 or Osi.IsPlayer(charGuid) == 1)
end

-- someone owns it, so taking it would be stealing. A dead owner still counts: the game keeps a
-- dead trader's stock red. Only what's on the dead person's own body is fair game
local function isStealing(targetGuid, bodyGuid)
    local owner = uid(Osi.GetOwner(targetGuid))
    return owner ~= nil and owner ~= bodyGuid and not isOurs(owner) and Osi.IsCharacter(owner) == 1
end

-- a party member held it last: dropped, thrown, stashed in a chest, even before the mod was installed
local function wasOurs(targetGuid, entity)
    if entity.Vars.TrueAutoLoot_Left then return true end
    if isOurs(uid(Osi.GetOwner(targetGuid))) then return true end
    local history = entity.ServerOwneeHistory
    local lastOwner = history and history.LatestOwner
    return lastOwner ~= nil and lastOwner.Uuid ~= nil and isOurs(lastOwner.Uuid.EntityUuid)
end

-- "take", "glow", "quest" (glow, never take) or nil, plus the row of the window it falls under
local function judgeItem(itemGuid, entity, settings, bodyGuid)
    local serverItem = entity.ServerItem
    if not serverItem or not hasFlag(serverItem.Flags, "CanBePickedUp") or isHidden(entity) then return nil end
    if wasOurs(itemGuid, entity) or isStealing(itemGuid, bodyGuid) or Osi.IsTrapArmed(itemGuid) == 1 then return nil end
    local itemInfo = Classify.get(itemGuid, entity)
    if not itemInfo or itemInfo.type == "container" then return nil end
    if hasFlag(serverItem.Flags, "StoryItem") or Classify.quest(itemGuid, itemInfo) then
        return settings.questGlow and "quest" or nil
    end
    local nameKey = Classify.nameKey(entity)
    if nameKey and settings.never[nameKey] then return nil end
    local category = Classify.cat(entity, itemInfo)
    if category == "junk" and Classify.value(entity) < settings.junkMin then return nil end
    local pickMode = category and settings.cats[category]
    if pickMode == "take" or pickMode == "glow" then return pickMode, category end
end

local function listContents(entity)
    local items = {}
    if not entity.InventoryOwner then return items end
    for _, inventory in pairs(entity.InventoryOwner.Inventories) do
        -- a game list, next() doesn't work on those
        for _, invSlot in pairs(inventory.InventoryContainer and inventory.InventoryContainer.Items or {}) do
            local itemEntity = invSlot.Item
            local itemGuid = itemEntity and itemEntity.Uuid and itemEntity.Uuid.EntityUuid
            if itemGuid then items[#items + 1] = { id = itemGuid, e = itemEntity } end
        end
    end
    return items
end

-- the game only lists the chests of players who are connected, and only once the camp is set up
-- after a load. Every player chest has this template name, so it covers an offline friend's chest
-- and the first seconds after loading into camp
local function isCampChest(chestGuid)
    return campChests[chestGuid] or (Osi.GetTemplate(chestGuid) or ""):find("^CONT_PlayerCampChest") ~= nil
end

local function openable(chestGuid, entity, bodyGuid)
    return not isCampChest(chestGuid) and Osi.IsLocked(chestGuid) ~= 1 and Osi.IsTrapArmed(chestGuid) ~= 1
        and not isStealing(chestGuid, bodyGuid) and not wasOurs(chestGuid, entity) and not isHidden(entity)
end

local function ownedBody(bodyGuid)
    return #Osi.DB_OwnedCorpse:Get(bodyGuid, nil) > 0
end

local function lootableBody(bodyGuid, entity)
    if Osi.IsDead(bodyGuid) ~= 1 or isOurs(bodyGuid) or Osi.IsSummon(bodyGuid) == 1 or isHidden(entity) then return false end
    -- bodies the game treats as someone's (guards, townsfolk): looting them is a crime
    if ownedBody(bodyGuid) then return false end
    -- the game's own switch: off on the living and on bodies that vanish
    return entity.CanBeLooted ~= nil and entity.CanBeLooted.Flags ~= 0
end

-- a body, chest or bag; a pouch inside a chest counts, the pouch itself stays
local function sweepInside(entity, settings, found, depth, bodyGuid)
    for _, entry in ipairs(listContents(entity)) do
        if Osi.IsContainer(entry.id) == 1 then
            if depth < 2 and openable(entry.id, entry.e, bodyGuid) and not QUEST_ITEMS[entry.id] then
                sweepInside(entry.e, settings, found, depth + 1, bodyGuid)
            end
        else
            local pickMode, category = judgeItem(entry.id, entry.e, settings, bodyGuid)
            if pickMode == "take" then
                found.take[#found.take + 1] = { id = entry.id, cat = category }
            elseif pickMode == "quest" or (pickMode and not found.glow) then
                found.glow = pickMode
            end
        end
    end
end

-- players who want "(Empty)" on chest names
local function labelUsers()
    local users = {}
    for member in pairs(Loot.party) do
        local avatar = Loot.avatar(member)
        local userId = Osi.GetReservedUserID(avatar)
        if userId and Loot.get(avatar).emptyLabel then users[userId] = true end
    end
    return users
end

-- only once the game rolled what's in it, an unrolled chest reads empty too
function Loot.checkEmpty(chestGuid, entity)
    entity = entity or Ext.Entity.Get(chestGuid)
    if not entity or not entity.ServerItem or Osi.IsContainer(chestGuid) ~= 1 or Osi.GetInventoryOwner(chestGuid) then return end
    local empty = entity.HasGeneratedTreasure ~= nil and #listContents(entity) == 0 and not isCampChest(chestGuid) and not isHidden(entity)
    if (emptyNow[chestGuid] or false) == empty then return end
    emptyNow[chestGuid] = empty or nil
    local message = empty and { on = { chestGuid } } or { off = { chestGuid } }
    for userId in pairs(labelUsers()) do Net.Empty:SendToClient(message, userId) end
end

-- after a load or when the setting changes
function Loot.sendEmpty(userId, enabled)
    local chestList = {}
    if enabled then
        for chestGuid in pairs(emptyNow) do chestList[#chestList + 1] = chestGuid end
    end
    Net.Empty:SendToClient({ reset = true, on = chestList }, userId)
end

local KIND = { glow = GLOW.loot, quest = GLOW.quest, locked = GLOW.locked }

local function setGlow(targetGuid, glowKind, avatar)
    if handLooted[targetGuid] then return end
    local status = KIND[glowKind]
    local current = glowing[targetGuid]
    -- in co-op a quest glow wins, otherwise whoever lit it first keeps it
    if current and current.avatar ~= avatar and (current.kind == "quest" or glowKind ~= "quest") then return end
    for _, other in pairs(KIND) do
        if other ~= status and Osi.HasActiveStatus(targetGuid, other) == 1 then Osi.RemoveStatus(targetGuid, other) end
    end
    local timeNow = now()
    if not current or current.till - timeNow < GLOW_MS / 2 or Osi.HasActiveStatus(targetGuid, status) ~= 1 then
        Osi.ApplyStatus(targetGuid, status, GLOW_MS / 1000, 1)
        glowing[targetGuid] = { till = timeNow + GLOW_MS, avatar = avatar, kind = glowKind }
    end
end

function Loot.unglow(targetGuid, avatar)
    local current = targetGuid and glowing[targetGuid]
    if not current or (avatar and current.avatar ~= avatar) then return end
    glowing[targetGuid] = nil
    for _, status in pairs(KIND) do
        if Osi.HasActiveStatus(targetGuid, status) == 1 then Osi.RemoveStatus(targetGuid, status) end
    end
end

-- early enough to light it again before it runs out
local function glowRecheck(targetGuid, avatar)
    local current = glowing[targetGuid]
    if current and current.avatar == avatar then return current.till - GLOW_MS / 2 end
    return now() + GLOW_MS / 2
end

-- a locked chest the player could pick. Not someone else's (that's breaking in), and a trapped
-- one glows the same as any other so the glow never gives a trap away
local function pickable(chestGuid, entity, settings)
    -- some are locked by a script, with no lock you can pick
    if not entity.Lock or isCampChest(chestGuid) or isStealing(chestGuid) or wasOurs(chestGuid, entity) or isHidden(entity) then return false end
    if not settings.lockedLoot then return true end
    local inside = { take = {} }
    sweepInside(entity, settings, inside, 0)
    return #inside.take > 0 or inside.glow ~= nil
end

local function visitObject(targetGuid, entity, settings, found)
    if entity.ServerItem then
        if Osi.GetInventoryOwner(targetGuid) then return end
        if settings.locked and Osi.IsContainer(targetGuid) == 1 and Osi.IsLocked(targetGuid) == 1 then
            if QUEST_ITEMS[targetGuid] and settings.questGlow then
                found.glow = "quest"
            elseif pickable(targetGuid, entity, settings) then
                found.glow = "locked"
            end
            return
        end
        if Osi.IsContainer(targetGuid) == 1 then
            if not settings.chests or not openable(targetGuid, entity) then return end
            -- a chest the story watches being opened: leave it for the player, until they've emptied it
            if QUEST_ITEMS[targetGuid] then
                local isDone = entity.HasOpened and #listContents(entity) == 0
                if settings.questGlow and not isDone then found.glow = "quest" end
                return
            end
            sweepInside(entity, settings, found, 0)
        elseif settings.ground then
            local pickMode, category = judgeItem(targetGuid, entity, settings)
            if pickMode == "take" then
                found.take[#found.take + 1] = { id = targetGuid, cat = category }
            elseif pickMode then
                found.glow = pickMode
            end
        end
    elseif entity.ServerCharacter and settings.bodies and lootableBody(targetGuid, entity) then
        -- looting this one starts a scene
        if SCRIPT_BODIES[targetGuid] then
            if settings.questGlow then found.glow = "quest" end
            return
        end
        sweepInside(entity, settings, found, 0, targetGuid)
    end
end

-- a balcony or the storey above has a floor of its own
local function hangsAbove(standY, x, y, z)
    local floorY
    for _, height in pairs(Ext.Level.GetHeightsAt(x, z)) do
        if height <= y + 0.3 and (not floorY or height > floorY) then floorY = height end
    end
    return floorY ~= nil and math.abs(floorY - standY) <= MAX_HEIGHT
end

-- CanSeeThrough without the 2 is on secret doors and walls you can break, the game can't see through those either
local function isClear(from, to)
    return not Ext.Level.RaycastAny(from, to, { "Static", "Dynamic" }, { "Scenery", "Terrain", "Item" }, { "CanSeeThrough2" }, 1)
end

-- close enough and in plain sight, like for a person standing there
local function reachable(charGuid, targetGuid, x, y, z)
    local targetX, targetY, targetZ = Osi.GetPosition(targetGuid)
    if not targetX then return false end
    local up = targetY - y
    local isHigh = up > MAX_HEIGHT
    if up < -MAX_HEIGHT or up > MAX_HANGING or isHigh and not hangsAbove(y, targetX, targetY, targetZ) then return false end
    local flatDist = (targetX - x) ^ 2 + (targetZ - z) ^ 2
    if flatDist <= CLOSE * CLOSE and math.abs(up) <= CLOSE_HEIGHT then return true end
    if Osi.HasLineOfSight(charGuid, targetGuid) == 1 then return true end
    -- the game says no to paintings, they sit a few cm inside their wall. So look at the spot right
    -- in front of it too
    local eyes = { x, y + EYES, z }
    local step = 0.1 / math.sqrt(flatDist + (up - EYES) ^ 2)
    local front = { targetX + (x - targetX) * step, targetY + (eyes[2] - targetY) * step, targetZ + (z - targetZ) * step }
    if isClear(eyes, front) then return true end
    if isHigh then return false end
    -- and to anything behind a table or a crate, a person just looks over that
    local above = { targetX, targetY + 1.5, targetZ }
    return isClear(eyes, above) and isClear({ targetX, targetY + 0.2, targetZ }, above)
end

local function scanAround(charGuid, settings, manual)
    local x, y, z = Osi.GetPosition(charGuid)
    if not x then return 0 end
    local timeNow = now()
    lastScan[charGuid] = { x, z, timeNow }
    local avatar = Loot.avatar(charGuid)
    local skipped = skip[avatar] or {}
    skip[avatar] = skipped
    local heavyAt = leftHeavy[avatar] or {}
    leftHeavy[avatar] = heavyAt
    local count = 0
    for _, entity in ipairs(Ext.Entity.GetEntitiesAroundPosition({ x, y, z }, settings.range, true, true)) do
        local targetGuid = entity.Uuid and entity.Uuid.EntityUuid
        -- only items and bodies are worth the sight check, the rest is skipped straight away
        local worth = entity.ServerItem or (entity.ServerCharacter and entity.Death)
        if targetGuid and worth and (manual or (skipped[targetGuid] or 0) <= timeNow) and not Loot.party[targetGuid]
            and reachable(charGuid, targetGuid, x, y, z) then
            Loot.checkEmpty(targetGuid, entity)
            local found = { take = {} }
            visitObject(targetGuid, entity, settings, found)
            local taking = (settings.auto or manual) and #found.take > 0
            if taking then
                for _, entry in ipairs(found.take) do
                    if not queued[entry.id] then
                        queued[entry.id] = true
                        queue[#queue + 1] = { item = entry.id, cat = entry.cat, char = charGuid, from = targetGuid }
                        count = count + 1
                    end
                end
            end
            local stillHeavy
            for _, entry in ipairs(heavyAt[targetGuid] and found.take or {}) do
                if heavyAt[targetGuid][entry.id] then
                    stillHeavy = stillHeavy or {}
                    stillHeavy[entry.id] = true
                end
            end
            heavyAt[targetGuid] = stillHeavy
            -- a chest with both: take what's wanted, then it can sparkle for the rest
            if found.glow and (found.glow == "quest" or not taking) then
                setGlow(targetGuid, found.glow, avatar)
            elseif stillHeavy then
                setGlow(targetGuid, "glow", avatar)
            else
                Loot.unglow(targetGuid, avatar)
            end
            if stillHeavy then
                skipped[targetGuid] = glowRecheck(targetGuid, avatar)
            else
                skipped[targetGuid] = timeNow + (taking and RECHECK_TOOK or (found.glow and GLOW_MS / 2 or RECHECK_EMPTY))
            end
        end
    end
    return count
end

local pending = {} -- char -> weight already sent their way this tick

local function roomLeft(charGuid, share)
    local entity = Ext.Entity.Get(charGuid)
    local carried = entity and entity.InventoryWeight and entity.InventoryWeight.Weight
    local limit = entity and entity.EncumbranceStats and entity.EncumbranceStats.UnencumberedWeight
    if not carried or not limit then return 0 end
    return limit * share - carried - (pending[charGuid] or 0)
end

-- the one who walked past gets it, unless that would slow them down
local function pickReceiver(charGuid, weight, share)
    -- weightless things fit even on someone who's already full
    if weight <= 0 or roomLeft(charGuid, share) >= weight then return charGuid end
    local bestChar, bestRoom
    for member in pairs(Loot.party) do
        if member ~= charGuid and Loot.avatar(member) == Loot.avatar(charGuid) and Loot.looter(member) and not Loot.blocked(member) then
            local space = roomLeft(member, share)
            if space >= weight and (not bestRoom or space > bestRoom) then bestChar, bestRoom = member, space end
        end
    end
    return bestChar
end

local fresh = {} -- avatars whose log changed since it was last sent

local function logPickup(avatar, entry)
    fresh[avatar] = true
    local entries = Loot.logs[avatar] or {}
    Loot.logs[avatar] = entries
    local lastEntry = entries[#entries]
    if lastEntry and lastEntry.key == entry.key and lastEntry.name == entry.name and lastEntry.who == entry.who and now() - lastEntry.t < 30000 then
        lastEntry.n = lastEntry.n + entry.n
        lastEntry.t = now()
        return
    end
    entry.t = now()
    entries[#entries + 1] = entry
    if #entries > 40 then table.remove(entries, 1) end
end

local function topHolder(object)
    local holder = object
    for _ = 1, 6 do
        local owner = uid(Osi.GetInventoryOwner(holder))
        if not owner then break end
        holder = owner
    end
    return holder
end
Loot.top = topHolder

-- a queued job can be a fight or a few seconds old: is where it came from still fine?
local function stillFine(job)
    local source = job.from
    local entity = Ext.Entity.Get(source)
    if not entity then return false end
    local x, y, z = Osi.GetPosition(job.char)
    if not x or not reachable(job.char, source, x, y, z) then return false end
    if source == job.item then return true end
    if entity.ServerCharacter then return lootableBody(source, entity) and not SCRIPT_BODIES[source] end
    return openable(source, entity) and not QUEST_ITEMS[source]
end

local tooHeavy = {}

local function giveItem(job)
    local itemGuid = job.item
    queued[itemGuid] = nil
    local entity = Ext.Entity.Get(itemGuid)
    if not entity or not entity.ServerItem then return end
    -- it may have moved since it was found, into someone's bag for instance
    local holder = topHolder(itemGuid)
    if isOurs(holder) then return end
    if holder ~= itemGuid and holder ~= topHolder(job.from) then return end
    local avatar = Loot.avatar(job.char)
    local settings = Loot.get(avatar)
    if not stillFine(job) then
        -- they ran past it, whoever comes along behind can still get it
        if skip[avatar] then skip[avatar][job.from] = nil end
        return
    end
    local bodyGuid = Osi.IsCharacter(job.from) == 1 and job.from or nil
    if judgeItem(itemGuid, entity, settings, bodyGuid) ~= "take" then return end
    local amount = math.max(Osi.GetStackAmount(itemGuid) or 1, 1)
    local weight = (entity.Data and tonumber(entity.Data.Weight) or 0) * amount
    local taker = pickReceiver(job.char, weight, HEADROOM)
    if not taker and USE_ALL[job.cat] then taker = pickReceiver(job.char, weight, 1) end
    local heavyAt = leftHeavy[avatar] or {}
    local lit = glowing[job.from]
    if not taker then
        heavyAt[job.from] = heavyAt[job.from] or {}
        heavyAt[job.from][itemGuid] = true
        if not lit or lit.kind ~= "quest" then setGlow(job.from, "glow", avatar) end
        if skip[avatar] then skip[avatar][job.from] = glowRecheck(job.from, avatar) end
        if (tooHeavy[avatar] or 0) + 60000 < now() then
            tooHeavy[avatar] = now()
            Osi.ShowNotification(job.char, LC(job.char, "True Auto Loot: everyone is carrying too much, left some things behind."))
        end
        return
    end
    local itemName, nameKey = Classify.name(itemGuid), Classify.nameKey(entity)
    moving[itemGuid] = now()
    Osi.ToInventory(itemGuid, taker, amount, settings.popups and 1 or 0, 0)
    pending[taker] = (pending[taker] or 0) + weight
    logPickup(avatar, { name = itemName, key = nameKey or "", n = amount, who = Classify.name(taker), cat = job.cat })
    if job.cat == "junk" and settings.junkWares then
        -- the move itself clears the wares mark, so it goes on once it has landed
        Ext.Timer.WaitFor(300, function()
            local landed = Ext.Entity.Get(itemGuid)
            if landed and landed.ServerItem then landed.ServerItem.DontAddToHotbar = true end
        end)
    end
    local heavy = heavyAt[job.from]
    if heavy then heavy[itemGuid] = nil end
    -- there may be something left in there that it sparkles for
    if not (heavy and next(heavy)) and not (lit and lit.kind == "quest") then Loot.unglow(job.from, avatar) end
end

function Loot.removed(itemGuid, holder)
    local source = topHolder(holder)
    if not Loot.party[source] then cameFrom[itemGuid] = source end
end

-- someone took it out by hand, so they've had a look inside already
function Loot.landed(itemGuid)
    local source = cameFrom[itemGuid]
    cameFrom[itemGuid] = nil
    local movedByUs = moving[itemGuid] and now() - moving[itemGuid] < 3000
    moving[itemGuid] = nil
    if not source or movedByUs then return end
    handLooted[source] = true
    Loot.unglow(source)
end

local BUSY = { "InDialog", "IsTrading", "StoryControlled", "ReservedForDialog", "OffStage", "Floating" }

local function hasBusyFlag(charGuid)
    local entity = Ext.Entity.Get(charGuid)
    if not entity or not entity.ServerCharacter then return true end
    for _, flagName in ipairs(BUSY) do
        if hasFlag(entity.ServerCharacter.Flags, flagName) then return true end
    end
    return false
end

-- one of this player's characters is fighting or talking: the whole group waits, like a person
-- would. Other players in co-op carry on
local occupiedAt, occupied = 0, {}
local function occupiedFor(avatar)
    local timeNow = now()
    if timeNow - occupiedAt > 500 then
        occupiedAt, occupied = timeNow, {}
        for member in pairs(Loot.party) do
            local reason = Osi.IsInCombat(member) == 1 and "fight" or (hasBusyFlag(member) and Osi.IsDead(member) ~= 1 and "busy")
            if reason then
                local memberAvatar = Loot.avatar(member)
                if occupied[memberAvatar] ~= "fight" then occupied[memberAvatar] = reason end
            end
        end
    end
    return occupied[avatar]
end

function Loot.blocked(charGuid)
    if Osi.IsDead(charGuid) == 1 or (busy[charGuid] or 0) > now() then return true end
    return hasBusyFlag(charGuid) or occupiedFor(Loot.avatar(charGuid)) ~= nil
end

function Loot.wait(charGuid, delay)
    busy[charGuid] = math.max(busy[charGuid] or 0, now() + delay)
end

local partyAt = 0

-- runs every 0.7s. With auto pickup off it still looks around, for the glows
function Loot.tick()
    local timeNow = now()
    -- the party list fills in a moment after the level starts, and summons come and go
    if timeNow - partyAt > 5000 then
        partyAt = timeNow
        Loot.refresh()
    end
    for member in pairs(Loot.party) do
        if Loot.looter(member) and not Loot.blocked(member) and knowsSettings(Loot.avatar(member)) then
            local lastSeen = lastScan[member]
            local x, _, z = Osi.GetPosition(member)
            local moved = not lastSeen or not x or (x - lastSeen[1]) ^ 2 + (z - lastSeen[2]) ^ 2 > 2.25
            if not lastSeen or (moved and timeNow - lastSeen[3] > SCAN_EVERY) or timeNow - lastSeen[3] > 4000 then
                scanAround(member, Loot.get(Loot.avatar(member)), false)
            end
        end
    end
    pending = {}
    local done = 0
    while #queue > 0 and done < PER_TICK do
        local job = table.remove(queue, 1)
        if Loot.blocked(job.char) then
            queued[job.item] = nil
        else
            giveItem(job)
        end
        done = done + 1
    end
    local changed = fresh
    fresh = {}
    for avatar in pairs(changed) do Loot.sendLog(avatar) end
    for targetGuid, glowInfo in pairs(glowing) do
        if glowInfo.till < timeNow then glowing[targetGuid] = nil end
    end
end

-- "Loot Everything Nearby": that player's characters, right now, even with auto off.
-- Returns how many things, or nil and why not ("fight" or "busy")
function Loot.now(avatar)
    local reason = occupiedFor(avatar)
    if reason then return nil, reason end
    local count, anyone = 0, false
    for member in pairs(Loot.party) do
        if Loot.avatar(member) == avatar and Loot.looter(member) and not Loot.blocked(member) then
            anyone = true
            count = count + scanAround(member, Loot.get(avatar), true)
        end
    end
    if not anyone then return nil, "busy" end
    return count
end

function Loot.clear()
    queue, queued, lastScan, busy, glowing, pending, fresh, tooHeavy = {}, {}, {}, {}, {}, {}, {}, {}
    handLooted, cameFrom, moving, emptyNow, leftHeavy, waiting = {}, {}, {}, {}, {}, {}
    occupiedAt = 0
    Loot.logs = {}
    Loot.forget()
end
