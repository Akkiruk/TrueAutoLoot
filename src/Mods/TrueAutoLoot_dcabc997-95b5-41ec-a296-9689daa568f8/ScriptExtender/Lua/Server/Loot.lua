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
local handLooted = {} -- body or chest a player took something out of themselves: no more sparkle
local cameFrom = {}   -- item -> the body or chest it just left
local moving = {}     -- item -> when we moved it ourselves
local emptyNow = {}   -- chest -> true while nothing's in it

local GLOW_MS = 12000 -- refreshed while someone is near, runs out by itself after
local RECHECK_EMPTY = 20000
local RECHECK_TOOK = 3000
local MAX_HEIGHT = 2.5
-- line of sight is picky about small things on the floor, so right next to it distance is enough
local CLOSE, CLOSE_HEIGHT = 2, 1.5
local PER_TICK = 12
local SCAN_EVERY = 1200
-- a little room left over, so someone filled up during a strength buff can still walk after it
local HEADROOM = 0.9

local function now()
    return Ext.Utils.MonotonicTime()
end

local function hasFlag(list, name)
    for _, flag in pairs(list or {}) do
        if tostring(flag) == name then return true end
    end
    return false
end

local HIDDEN = { "Invisible", "Invisible2", "OffStage", "ReservedForDialog", "Destroy", "Destroyed", "InUse",
    "LevelTransitionPending" }

-- staged by a quest, hidden, switched off by a script, busy in a scene or on its way out
local function hidden(e)
    if e.Stealth or e.InteractionDisabled then return true end
    local srv = e.ServerItem or e.ServerCharacter
    for _, name in ipairs(HIDDEN) do
        if hasFlag(srv.Flags, name) then return true end
    end
    return e.ServerItem ~= nil and hasFlag(e.ServerItem.Flags2, "InAutomatedDialog")
end

local avatarOf = {}
function Loot.refresh()
    Loot.party, avatarOf = {}, {}
    local byUser = {}
    for _, row in pairs(Osi.DB_Avatars:Get(nil)) do
        local avatar = uid(row[1])
        local user = avatar and Osi.GetReservedUserID(avatar)
        if user and not byUser[user] then byUser[user] = avatar end
    end
    local members = {}
    for _, row in pairs(Osi.DB_PartyMembers:Get(nil)) do
        local c = uid(row[1])
        -- guests, pets and summons leave sooner or later and take what they carry with them
        if c and Osi.IsSummon(c) ~= 1 and Osi.IsPartyFollower(c) ~= 1 and Osi.IsPlayer(c) == 1 then
            members[#members + 1] = c
        end
    end
    -- someone who joined and was handed a companion has no avatar of their own: that companion
    -- stands in for one
    for _, c in ipairs(members) do
        local user = Osi.GetReservedUserID(c)
        if user and not byUser[user] then byUser[user] = c end
    end
    local host = uid(Osi.GetHostCharacter())
    for _, c in ipairs(members) do
        Loot.party[c] = true
        avatarOf[c] = byUser[Osi.GetReservedUserID(c)] or host
    end
    campChests = {}
    for _, row in pairs(Osi.DB_Camp_UserCampChest:Get(nil, nil)) do
        local chest = uid(row[2])
        if chest then campChests[chest] = true end
    end
end

function Loot.avatar(char)
    return avatarOf[char] or uid(Osi.GetHostCharacter())
end

-- the character that a player's settings hang off
function Loot.avatarOfUser(user)
    for c, avatar in pairs(avatarOf) do
        if Osi.GetReservedUserID(c) == user then return avatar end
    end
end

-- the others still count as party, they just never pick anything up
function Loot.looter(c)
    local avatar = Loot.avatar(c)
    local who = Loot.get(avatar).who
    if who == "main" then return c == avatar end
    if who == "active" then
        local user = Osi.GetReservedUserID(c)
        return user ~= nil and uid(Osi.GetCurrentCharacter(user)) == c
    end
    return true
end

function Loot.get(avatar)
    local opts = Loot.settings[avatar]
    if not opts then
        opts = Settings.defaults()
        Loot.settings[avatar] = opts
    end
    return opts
end

function Loot.forget(obj)
    if not obj then
        skip = {}
        return
    end
    for _, list in pairs(skip) do list[obj] = nil end
end

local function ours(char)
    return char ~= nil and (Loot.party[char] or Osi.IsPartyMember(char, 1) == 1 or Osi.IsPlayer(char) == 1)
end

-- someone owns it, so taking it would be stealing. A dead owner still counts: the game keeps a
-- dead trader's stock red. Only what's on the dead person's own body is fair game
local function stealing(obj, body)
    local owner = uid(Osi.GetOwner(obj))
    return owner ~= nil and owner ~= body and not ours(owner) and Osi.IsCharacter(owner) == 1
end

-- a party member held it last: dropped, thrown, stashed in a chest, even before the mod was installed
local function wasOurs(obj, e)
    if e.Vars.TrueAutoLoot_Left then return true end
    if ours(uid(Osi.GetOwner(obj))) then return true end
    local hist = e.ServerOwneeHistory
    local last = hist and hist.LatestOwner
    return last ~= nil and last.Uuid ~= nil and ours(last.Uuid.EntityUuid)
end

-- "take", "glow", "quest" (glow, never take) or nil, plus the row of the window it falls under
local function judge(item, e, opts, body)
    local srv = e.ServerItem
    if not srv or not hasFlag(srv.Flags, "CanBePickedUp") or hidden(e) then return nil end
    if wasOurs(item, e) or stealing(item, body) or Osi.IsTrapArmed(item) == 1 then return nil end
    local info = Classify.get(item, e)
    if not info or info.type == "container" then return nil end
    if hasFlag(srv.Flags, "StoryItem") or Classify.quest(item, info) then
        return opts.questGlow and "quest" or nil
    end
    local key = Classify.nameKey(e)
    if key and opts.never[key] then return nil end
    local cat = Classify.cat(e, info)
    local mode = cat and opts.cats[cat]
    if mode == "take" or mode == "glow" then return mode, cat end
end

local function contents(e)
    local out = {}
    if not e.InventoryOwner then return out end
    for _, inv in pairs(e.InventoryOwner.Inventories) do
        -- a game list, next() doesn't work on those
        for _, slot in pairs(inv.InventoryContainer and inv.InventoryContainer.Items or {}) do
            local itemEnt = slot.Item
            local id = itemEnt and itemEnt.Uuid and itemEnt.Uuid.EntityUuid
            if id then out[#out + 1] = { id = id, e = itemEnt } end
        end
    end
    return out
end

-- the game only lists the chests of players who are connected, and only once the camp is set up
-- after a load. Every player chest has this template name, so it covers an offline friend's chest
-- and the first seconds after loading into camp
local function campChest(box)
    return campChests[box] or (Osi.GetTemplate(box) or ""):find("^CONT_PlayerCampChest") ~= nil
end

local function openable(box, e)
    return not campChest(box) and Osi.IsLocked(box) ~= 1 and Osi.IsTrapArmed(box) ~= 1
        and not stealing(box) and not wasOurs(box, e) and not hidden(e)
end

local function ownedBody(c)
    return #Osi.DB_OwnedCorpse:Get(c, nil) > 0
end

local function lootableBody(c, e)
    if Osi.IsDead(c) ~= 1 or ours(c) or Osi.IsSummon(c) == 1 or hidden(e) then return false end
    -- bodies the game treats as someone's (guards, townsfolk): looting them is a crime
    if ownedBody(c) then return false end
    -- the game's own switch: off on the living and on bodies that vanish
    return e.CanBeLooted ~= nil and e.CanBeLooted.Flags ~= 0
end

-- a body, chest or bag; a pouch inside a chest counts, the pouch itself stays
local function sweep(e, opts, found, depth, body)
    for _, it in ipairs(contents(e)) do
        if Osi.IsContainer(it.id) == 1 then
            if depth < 2 and openable(it.id, it.e) and not QUEST_ITEMS[it.id] then
                sweep(it.e, opts, found, depth + 1, body)
            end
        else
            local mode, cat = judge(it.id, it.e, opts, body)
            if mode == "take" then
                found.take[#found.take + 1] = { id = it.id, cat = cat }
            elseif mode == "quest" or (mode and not found.glow) then
                found.glow = mode
            end
        end
    end
end

-- players who want "(Empty)" on chest names
local function labelUsers()
    local out = {}
    for c in pairs(Loot.party) do
        local avatar = Loot.avatar(c)
        local user = Osi.GetReservedUserID(avatar)
        if user and Loot.get(avatar).emptyLabel then out[user] = true end
    end
    return out
end

-- only once the game rolled what's in it, an unrolled chest reads empty too
function Loot.checkEmpty(box, e)
    e = e or Ext.Entity.Get(box)
    if not e or not e.ServerItem or Osi.IsContainer(box) ~= 1 or Osi.GetInventoryOwner(box) then return end
    local empty = e.HasGeneratedTreasure ~= nil and #contents(e) == 0 and not campChest(box) and not hidden(e)
    if (emptyNow[box] or false) == empty then return end
    emptyNow[box] = empty or nil
    local msg = empty and { on = { box } } or { off = { box } }
    for user in pairs(labelUsers()) do Net.Empty:SendToClient(msg, user) end
end

-- after a load or when the setting changes
function Loot.sendEmpty(user, on)
    local list = {}
    if on then
        for box in pairs(emptyNow) do list[#list + 1] = box end
    end
    Net.Empty:SendToClient({ reset = true, on = list }, user)
end

local KIND = { glow = GLOW.loot, quest = GLOW.quest, locked = GLOW.locked }

local function glow(obj, kind, avatar)
    if handLooted[obj] then return end
    local status = KIND[kind]
    local cur = glowing[obj]
    -- in co-op a quest glow wins, otherwise whoever lit it first keeps it
    if cur and cur.avatar ~= avatar and (cur.kind == "quest" or kind ~= "quest") then return end
    for _, other in pairs(KIND) do
        if other ~= status and Osi.HasActiveStatus(obj, other) == 1 then Osi.RemoveStatus(obj, other) end
    end
    local t = now()
    if not cur or cur.till - t < GLOW_MS / 2 or Osi.HasActiveStatus(obj, status) ~= 1 then
        Osi.ApplyStatus(obj, status, GLOW_MS / 1000, 1)
        glowing[obj] = { till = t + GLOW_MS, avatar = avatar, kind = kind }
    end
end

function Loot.unglow(obj, avatar)
    local cur = obj and glowing[obj]
    if not cur or (avatar and cur.avatar ~= avatar) then return end
    glowing[obj] = nil
    for _, status in pairs(KIND) do
        if Osi.HasActiveStatus(obj, status) == 1 then Osi.RemoveStatus(obj, status) end
    end
end

-- a locked chest the player could pick. Not someone else's (that's breaking in), and a trapped
-- one glows the same as any other so the glow never gives a trap away
local function pickable(obj, e, opts)
    -- some are locked by a script, with no lock you can pick
    if not e.Lock or campChest(obj) or stealing(obj) or wasOurs(obj, e) or hidden(e) then return false end
    if not opts.lockedLoot then return true end
    local inside = { take = {} }
    sweep(e, opts, inside, 0)
    return #inside.take > 0 or inside.glow ~= nil
end

local function visit(obj, e, opts, found)
    if e.ServerItem then
        if Osi.GetInventoryOwner(obj) then return end
        if opts.locked and Osi.IsContainer(obj) == 1 and Osi.IsLocked(obj) == 1 then
            if QUEST_ITEMS[obj] and opts.questGlow then
                found.glow = "quest"
            elseif pickable(obj, e, opts) then
                found.glow = "locked"
            end
            return
        end
        if Osi.IsContainer(obj) == 1 then
            if not opts.chests or not openable(obj, e) then return end
            -- a chest the story watches being opened: leave it for the player
            if QUEST_ITEMS[obj] then
                if opts.questGlow then found.glow = "quest" end
                return
            end
            sweep(e, opts, found, 0)
        elseif opts.ground then
            local mode, cat = judge(obj, e, opts)
            if mode == "take" then
                found.take[#found.take + 1] = { id = obj, cat = cat }
            elseif mode then
                found.glow = mode
            end
        end
    elseif e.ServerCharacter and opts.bodies and lootableBody(obj, e) then
        -- looting this one starts a scene
        if SCRIPT_BODIES[obj] then
            if opts.questGlow then found.glow = "quest" end
            return
        end
        sweep(e, opts, found, 0, obj)
    end
end

-- close enough and in plain sight, like for a person standing there
local function reachable(char, obj, x, y, z)
    local ox, oy, oz = Osi.GetPosition(obj)
    if not ox then return false end
    local dy = math.abs(oy - y)
    if dy > MAX_HEIGHT then return false end
    if (ox - x) ^ 2 + (oz - z) ^ 2 <= CLOSE * CLOSE and dy <= CLOSE_HEIGHT then return true end
    return Osi.HasLineOfSight(char, obj) == 1
end

local function scan(char, opts, manual)
    local x, y, z = Osi.GetPosition(char)
    if not x then return 0 end
    local t = now()
    lastScan[char] = { x, z, t }
    local avatar = Loot.avatar(char)
    local mine = skip[avatar] or {}
    skip[avatar] = mine
    local n = 0
    for _, e in ipairs(Ext.Entity.GetEntitiesAroundPosition({ x, y, z }, opts.range, true, true)) do
        local obj = e.Uuid and e.Uuid.EntityUuid
        -- only items and bodies are worth the sight check, the rest is skipped straight away
        local worth = e.ServerItem or (e.ServerCharacter and e.Death)
        if obj and worth and (manual or (mine[obj] or 0) <= t) and not Loot.party[obj]
            and reachable(char, obj, x, y, z) then
            Loot.checkEmpty(obj, e)
            local found = { take = {} }
            visit(obj, e, opts, found)
            local taking = (opts.auto or manual) and #found.take > 0
            if taking then
                for _, it in ipairs(found.take) do
                    if not queued[it.id] then
                        queued[it.id] = true
                        queue[#queue + 1] = { item = it.id, cat = it.cat, char = char, from = obj }
                        n = n + 1
                    end
                end
            end
            -- a chest with both: take what's wanted, then it can sparkle for the rest
            if found.glow and (found.glow == "quest" or not taking) then
                glow(obj, found.glow, avatar)
            else
                Loot.unglow(obj, avatar)
            end
            mine[obj] = t + (taking and RECHECK_TOOK or (found.glow and GLOW_MS / 2 or RECHECK_EMPTY))
        end
    end
    return n
end

local pending = {} -- char -> weight already sent their way this tick

local function room(char)
    local e = Ext.Entity.Get(char)
    local carried = e and e.InventoryWeight and e.InventoryWeight.Weight
    local limit = e and e.EncumbranceStats and e.EncumbranceStats.UnencumberedWeight
    if not carried or not limit then return 0 end
    return limit * HEADROOM - carried - (pending[char] or 0)
end

-- the one who walked past gets it, unless that would slow them down
local function receiver(char, weight)
    if room(char) >= weight then return char end
    local best, bestRoom
    for c in pairs(Loot.party) do
        if c ~= char and Loot.avatar(c) == Loot.avatar(char) and Loot.looter(c) and not Loot.blocked(c) then
            local r = room(c)
            if r >= weight and (not bestRoom or r > bestRoom) then best, bestRoom = c, r end
        end
    end
    return best
end

local fresh = {} -- avatars whose log changed since it was last sent

local function note(avatar, entry)
    fresh[avatar] = true
    local log = Loot.logs[avatar] or {}
    Loot.logs[avatar] = log
    local last = log[#log]
    if last and last.key == entry.key and last.name == entry.name and last.who == entry.who and now() - last.t < 30000 then
        last.n = last.n + entry.n
        last.t = now()
        return
    end
    entry.t = now()
    log[#log + 1] = entry
    if #log > 40 then table.remove(log, 1) end
end

local function top(obj)
    local cur = obj
    for _ = 1, 6 do
        local up = uid(Osi.GetInventoryOwner(cur))
        if not up then break end
        cur = up
    end
    return cur
end
Loot.top = top

-- a queued job can be a fight or a few seconds old: is where it came from still fine?
local function stillFine(job, opts)
    local from = job.from
    local e = Ext.Entity.Get(from)
    if not e then return false end
    local x, y, z = Osi.GetPosition(job.char)
    if not x or not reachable(job.char, from, x, y, z) then return false end
    if from == job.item then return true end
    if e.ServerCharacter then return lootableBody(from, e) and not SCRIPT_BODIES[from] end
    return openable(from, e) and not QUEST_ITEMS[from]
end

local tooHeavy = {}

local function give(job)
    local item = job.item
    queued[item] = nil
    local e = Ext.Entity.Get(item)
    if not e or not e.ServerItem then return end
    -- it may have moved since it was found, into someone's bag for instance
    local holder = top(item)
    if ours(holder) then return end
    if holder ~= item and holder ~= top(job.from) then return end
    local avatar = Loot.avatar(job.char)
    local opts = Loot.get(avatar)
    if not stillFine(job, opts) then return end
    local body = Osi.IsCharacter(job.from) == 1 and job.from or nil
    if judge(item, e, opts, body) ~= "take" then return end
    local amount = math.max(Osi.GetStackAmount(item) or 1, 1)
    local weight = (e.Data and tonumber(e.Data.Weight) or 0) * amount
    local to = receiver(job.char, weight)
    if not to then
        -- don't keep coming back for it every few seconds
        if skip[avatar] then skip[avatar][job.from] = now() + RECHECK_EMPTY end
        if (tooHeavy[avatar] or 0) + 60000 < now() then
            tooHeavy[avatar] = now()
            Osi.ShowNotification(job.char, LC(job.char, "True Auto Loot: everyone is carrying too much, left some things behind."))
        end
        return
    end
    local name, key = Classify.name(item), Classify.nameKey(e)
    moving[item] = now()
    Osi.ToInventory(item, to, amount, opts.popups and 1 or 0, 0)
    pending[to] = (pending[to] or 0) + weight
    note(avatar, { name = name, key = key or "", n = amount, who = Classify.name(to), cat = job.cat })
    if job.cat == "junk" and opts.junkWares then
        -- the move itself clears the wares mark, so it goes on once it has landed
        Ext.Timer.WaitFor(300, function()
            local landed = Ext.Entity.Get(item)
            if landed and landed.ServerItem then landed.ServerItem.DontAddToHotbar = true end
        end)
    end
    Loot.unglow(job.from, avatar)
end

function Loot.removed(obj, holder)
    local src = top(holder)
    if not Loot.party[src] then cameFrom[obj] = src end
end

-- someone took it out by hand, so they've had a look inside already
function Loot.landed(obj)
    local src = cameFrom[obj]
    cameFrom[obj] = nil
    local ours = moving[obj] and now() - moving[obj] < 3000
    moving[obj] = nil
    if not src or ours then return end
    handLooted[src] = true
    Loot.unglow(src)
end

local BUSY = { "InDialog", "IsTrading", "StoryControlled", "ReservedForDialog", "OffStage", "Floating" }

local function hasBusyFlag(char)
    local e = Ext.Entity.Get(char)
    if not e or not e.ServerCharacter then return true end
    for _, name in ipairs(BUSY) do
        if hasFlag(e.ServerCharacter.Flags, name) then return true end
    end
    return false
end

-- one of this player's characters is fighting or talking: the whole group waits, like a person
-- would. Other players in co-op carry on
local occupiedAt, occupied = 0, {}
local function occupiedFor(avatar)
    local t = now()
    if t - occupiedAt > 500 then
        occupiedAt, occupied = t, {}
        for c in pairs(Loot.party) do
            local why = Osi.IsInCombat(c) == 1 and "fight" or (hasBusyFlag(c) and Osi.IsDead(c) ~= 1 and "busy")
            if why then
                local a = Loot.avatar(c)
                if occupied[a] ~= "fight" then occupied[a] = why end
            end
        end
    end
    return occupied[avatar]
end

function Loot.blocked(char)
    if Osi.IsDead(char) == 1 or (busy[char] or 0) > now() then return true end
    return hasBusyFlag(char) or occupiedFor(Loot.avatar(char)) ~= nil
end

function Loot.wait(char, ms)
    busy[char] = math.max(busy[char] or 0, now() + ms)
end

local partyAt = 0

-- runs every 0.7s. With auto pickup off it still looks around, for the glows
function Loot.tick()
    local t = now()
    -- the party list fills in a moment after the level starts, and summons come and go
    if t - partyAt > 5000 then
        partyAt = t
        Loot.refresh()
    end
    for c in pairs(Loot.party) do
        if Loot.looter(c) and not Loot.blocked(c) then
            local last = lastScan[c]
            local x, _, z = Osi.GetPosition(c)
            local moved = not last or not x or (x - last[1]) ^ 2 + (z - last[2]) ^ 2 > 2.25
            if not last or (moved and t - last[3] > SCAN_EVERY) or t - last[3] > 4000 then
                scan(c, Loot.get(Loot.avatar(c)), false)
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
            give(job)
        end
        done = done + 1
    end
    local sent = fresh
    fresh = {}
    for avatar in pairs(sent) do Loot.sendLog(avatar) end
    for obj, g in pairs(glowing) do
        if g.till < t then glowing[obj] = nil end
    end
end

-- "Loot Everything Nearby": that player's characters, right now, even with auto off.
-- Returns how many things, or nil and why not ("fight" or "busy")
function Loot.now(avatar)
    local why = occupiedFor(avatar)
    if why then return nil, why end
    local n, anyone = 0, false
    for c in pairs(Loot.party) do
        if Loot.avatar(c) == avatar and Loot.looter(c) and not Loot.blocked(c) then
            anyone = true
            n = n + scan(c, Loot.get(avatar), true)
        end
    end
    if not anyone then return nil, "busy" end
    return n
end

function Loot.clear()
    queue, queued, lastScan, busy, glowing, pending, fresh, tooHeavy = {}, {}, {}, {}, {}, {}, {}, {}
    handLooted, cameFrom, moving, emptyNow = {}, {}, {}, {}
    occupiedAt = 0
    Loot.logs = {}
    Loot.forget()
end
