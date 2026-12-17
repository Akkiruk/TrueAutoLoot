local GREY = { 0.72, 0.72, 0.72, 1 }
local GREEN = { 0.55, 0.85, 0.55, 1 }
local GOLD = { 0.95, 0.8, 0.4, 1 }
local RED = { 0.95, 0.45, 0.4, 1 }
local PURPLE = { 0.8, 0.6, 1, 1 }
local BLUE = { 0.55, 0.7, 1, 1 }

local opts -- this player's settings, as the server last sent them
local log = {}
local win, logWin, welcomeWin
local ready = false

local catName = {}
for _, c in ipairs(Settings.CATS) do catName[c.id] = c.name end

local function newWindow(title)
    return Lang.font(Ext.IMGUI.NewWindow(L(title)))
end

local function note(parent, text, color)
    local txt = parent:AddText(text)
    txt.TextWrapPos = 0
    txt:SetColor("Text", color or GREY)
    return txt
end

local function tip(widget, text)
    widget:Tooltip():AddText(text).TextWrapPos = 420
    return widget
end

local function clear(parent)
    for _, child in ipairs(parent.Children) do child:Destroy() end
end

local function ask(channel, data, done)
    Net[channel]:RequestToServer(data or {}, function(reply)
        if reply.settings then opts = reply.settings end
        if reply.never and opts then opts.never = reply.never end
        if reply.log then log = reply.log end
        if done then done(reply) end
    end)
end

local render, fillLog

-- every change goes off by itself, a moment later so dragging the slider isn't a flood
local sendSeq = 0
local function changed()
    sendSeq = sendSeq + 1
    local mine = sendSeq
    Ext.Timer.WaitFor(300, function()
        if mine == sendSeq and opts then ask("Set", { settings = opts }) end
    end)
end

-- rebuilding destroys the widget that was clicked, so it waits a tick
local pending = false
local function redraw()
    if pending then return end
    pending = true
    Ext.Timer.WaitFor(1, function()
        pending = false
        if win and win.Open then render() end
    end)
end

local MODES = {
    { id = "take", name = N("Take"), desc = N("Pick it up and put it in your bags."), color = GREEN },
    { id = "glow", name = N("Sparkle"), desc = N("Leave it where it is, but give it a red glow so you can see it."), color = RED },
    { id = "off", name = N("Leave"), desc = N("Ignore it completely."), color = GREY },
}

local function categories(parent)
    parent:AddSeparatorText(L("What to pick up"))
    note(parent, L("For each kind of thing, choose Take, Sparkle or Leave. Hover over a name to see what it covers."))
    local grid = parent:AddTable("TALcats", 4)
    -- shares of the width, so longer words in other languages still fit
    grid:AddColumn("Kind", "WidthStretch", 1.6)
    for i = 1, 3 do grid:AddColumn("Mode" .. i, "WidthStretch", 1) end
    for _, c in ipairs(Settings.CATS) do
        local row = grid:AddRow()
        local name = row:AddCell():AddText(L(c.name))
        name.TextWrapPos = 0
        tip(name, L(c.what))
        local radios = {}
        for i, mode in ipairs(MODES) do
            local radio = row:AddCell():AddRadioButton(L(mode.name) .. "##" .. c.id .. mode.id, opts.cats[c.id] == mode.id)
            radio:SetColor("Text", mode.color)
            tip(radio, L("%s: %s", L(c.name), L(mode.desc)))
            radio.OnChange = function()
                for j, other in ipairs(radios) do other.Active = j == i end
                opts.cats[c.id] = mode.id
                changed()
            end
            radios[i] = radio
        end
    end
    note(parent, L("Sparkle: the thing stays where it is and glows red. If it's inside a chest or on a body, the chest or body glows."), RED)
    note(parent, L("Quest items are never picked up for you, because picking them up can start a scene. They glow purple instead, grab them yourself."), PURPLE)
end

local function showLog()
    if not logWin then
        logWin = newWindow(N("What did it pick up?"))
        logWin.Closeable = true
        local vp = Ext.IMGUI.GetViewportSize()
        logWin:SetSize({ math.max(560, vp[1] * 0.3), math.max(520, vp[2] * 0.55) }, "FirstUseEver")
        -- next to the settings, not on top of them
        logWin:SetPos({ vp[1] * 0.4, vp[2] * 0.06 }, "FirstUseEver")
    end
    logWin.Open = true
    logWin.Visible = true
    ask("Log", {}, function() fillLog() end)
    fillLog()
end

render = function()
    clear(win)
    if not opts then
        note(win, L("Load a save first."))
        return
    end

    local auto = win:AddCheckbox(L("Pick things up automatically as I walk around"), opts.auto)
    auto.OnChange = function(box)
        opts.auto = box.Checked
        changed()
        redraw()
    end
    if opts.auto then
        note(win, L("On. Whatever is set to Take below gets picked up when you walk near it. It waits until fights and conversations are over."), GREEN)
    else
        note(win, L("Off. Things only get picked up when you press the button below, or cast Loot Everything Nearby from your hotbar."))
    end
    note(win, L("It never steals, never takes quest items, never opens anything locked or trapped, and never weighs anyone down. Things you drop yourself stay where you left them."))

    local now = win:AddButton(L("Loot everything nearby now"))
    local what = win:AddButton(L("What did it pick up?"))
    what.SameLine = true
    tip(what, L("See what was picked up, stop something from being picked up, and find out why something wasn't."))
    what.OnClick = showLog
    local said = win:AddText("")
    now.OnClick = function()
        said.Label = ""
        ask("Now", {}, function(reply)
            local why = reply.reason or reply.error
            if why then
                said.Label = L(why)
                said:SetColor("Text", RED)
            else
                if reply.count == 0 then
                    said.Label = L("Nothing to pick up nearby.")
                elseif reply.count == 1 then
                    said.Label = L("Picking up 1 thing.")
                else
                    said.Label = L("Picking up %d things.", reply.count)
                end
                said:SetColor("Text", GREEN)
            end
        end)
    end

    categories(win)

    win:AddSeparatorText(L("Where from"))
    for _, place in ipairs({
        { "ground", L("Things lying on the ground") },
        { "bodies", L("Bodies, once the fight is over") },
        { "chests", L("Chests, barrels and crates") },
    }) do
        local box = win:AddCheckbox(place[2], opts[place[1]])
        box.OnChange = function(b)
            opts[place[1]] = b.Checked
            changed()
        end
    end
    note(win, L("Locked or trapped chests, and anything that belongs to someone, are always left alone. Pick a lock yourself and that chest counts after."))

    win:AddSeparatorText(L("Locked chests"))
    local locked = win:AddCheckbox(L("Make locked chests glow blue, so you know where to pick a lock"), opts.locked)
    locked:SetColor("Text", BLUE)
    locked.OnChange = function(box)
        opts.locked = box.Checked
        changed()
        redraw()
    end
    if opts.locked then
        local worth = win:AddCheckbox(L("Only if there's something inside you'd take or sparkle"), opts.lockedLoot)
        worth.OnChange = function(box) opts.lockedLoot = box.Checked; changed() end
    end
    note(win, L("Opening them is up to you. Locked chests that belong to someone never glow, picking those is a crime."))

    win:AddSeparatorText(L("How far"))
    local far = win:AddSliderInt("##range", opts.range, Settings.RANGE_MIN, Settings.RANGE_MAX)
    far.ItemWidth = 260
    local farText = win:AddText(L("metres (about %d feet)", math.floor(opts.range * 3.28 + 0.5)))
    farText.SameLine = true
    far.OnChange = function(slider)
        opts.range = slider.Value[1]
        farText.Label = L("metres (about %d feet)", math.floor(opts.range * 3.28 + 0.5))
        changed()
    end
    note(win, L("Only things this close to one of your characters, that they can see, on the same floor."))

    win:AddSeparatorText(L("Who picks things up"))
    local whoRadios = {}
    for i, w in ipairs({
        { id = "party", name = L("Everyone in the party"), tip = L("Whoever walks past it takes it, or someone with room if they're carrying too much.") },
        { id = "main", name = L("Only my main character"), tip = L("Companions and hirelings leave loot alone, it all goes to the character you made.") },
        { id = "active", name = L("Only the character I'm controlling"), tip = L("Switch to someone else and they take over.") },
    }) do
        local radio = win:AddRadioButton(w.name .. "##who" .. w.id, opts.who == w.id)
        tip(radio, w.tip)
        radio.OnChange = function()
            for j, other in ipairs(whoRadios) do other.Active = j == i end
            opts.who = w.id
            changed()
        end
        whoRadios[i] = radio
    end

    win:AddSeparatorText(L("Extras"))
    local quest = win:AddCheckbox(L("Make quest items glow purple"), opts.questGlow)
    quest.OnChange = function(box) opts.questGlow = box.Checked; changed() end
    local empty = win:AddCheckbox(L("Add (Empty) to the name of chests with nothing in them"), opts.emptyLabel)
    empty.OnChange = function(box) opts.emptyLabel = box.Checked; changed() end
    local pops = win:AddCheckbox(L("Show the usual popup for each thing picked up"), opts.popups)
    pops.OnChange = function(box) opts.popups = box.Checked; changed() end
    local wares = win:AddCheckbox(L("Mark junk as wares, so a trader buys it all in one go (when Junk is set to Take)"), opts.junkWares)
    tip(wares, L("Wares go in the Sell All Wares button when you trade."))
    wares.OnChange = function(box) opts.junkWares = box.Checked; changed() end

    win:AddSeparator()
    local reset = win:AddButton(L("Back to the recommended settings"))
    tip(reset, L("Your Never list stays as it is."))
    reset.OnClick = function()
        local never, welcomed = opts.never, opts.welcomed
        opts = Settings.defaults()
        opts.never, opts.welcomed = never, welcomed
        ask("Set", { settings = opts }, function() redraw() end)
    end
    note(win, L("Changes save by themselves. In co-op every player has their own settings, for the characters they control."))
end

local WHY = {
    N("It belongs to someone, so taking it would be stealing."),
    N("It's a quest item. Those glow purple, pick them up yourself."),
    N("It's locked or trapped. Pick the lock or disarm it yourself, then it counts."),
    N("You dropped it, threw it or put it there yourself."),
    N("Its row is set to Sparkle or Leave, or you pressed Never on it."),
    N("It's too far, on another floor, or behind a wall."),
    N("Everyone would be weighed down. It tells you when that happens."),
    N("You're in a fight, a conversation or trading. It waits until that's over."),
    N("Automatic pickup is switched off at the top of the settings."),
    N("Its place (ground, bodies or chests) is unticked under Where from."),
}

fillLog = function()
    if not logWin or not logWin.Open or not opts then return end
    clear(logWin)

    logWin:AddSeparatorText(L("Picked up lately"))
    if #log == 0 then
        note(logWin, L("Nothing yet. Walk past some loot!"))
    else
        note(logWin, L("Newest first. Picked up something you didn't want? Press Never and it won't happen again."))
        for i = #log, 1, -1 do
            local entry = log[i]
            local what = entry.n > 1 and L("%s x%d", entry.name, entry.n) or entry.name
            local line = L("%s got %s", entry.who, what)
            if catName[entry.cat] then line = line .. "  (" .. L(catName[entry.cat]) .. ")" end
            if entry.key == "" then
                logWin:AddText(line)
            elseif opts.never[entry.key] then
                note(logWin, line .. "  " .. L("(won't be picked up again)"))
            else
                local btn = logWin:AddButton(L("Never") .. "##never" .. i)
                tip(btn, L("Never pick up anything called %s again. To stop a whole kind of thing, set its row to Leave instead.", entry.name))
                btn.OnClick = function()
                    ask("Never", { key = entry.key, name = entry.name, on = true }, function() Ext.Timer.WaitFor(1, fillLog) end)
                end
                logWin:AddText(line).SameLine = true
            end
        end
    end

    logWin:AddSeparatorText(L("Never picked up"))
    local keys = {}
    for k in pairs(opts.never) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return opts.never[a] < opts.never[b] end)
    if #keys == 0 then
        note(logWin, L("Empty. Press Never next to something above to add it here."))
    else
        for i, k in ipairs(keys) do
            local btn = logWin:AddButton(L("Allow again") .. "##allow" .. i)
            btn.OnClick = function()
                ask("Never", { key = k, on = false }, function() Ext.Timer.WaitFor(1, fillLog) end)
            end
            logWin:AddText(opts.never[k]).SameLine = true
        end
    end

    logWin:AddSeparatorText(L("Why didn't it pick something up?"))
    for _, why in ipairs(WHY) do logWin:AddBulletText(L(why)) end
end

local function show()
    if not win then
        win = newWindow(N("True Auto Loot"))
        win.Closeable = true
        local vp = Ext.IMGUI.GetViewportSize()
        win:SetSize({ math.max(660, vp[1] * 0.36), math.max(700, vp[2] * 0.8) }, "FirstUseEver")
    end
    win.Open = true
    win.Visible = true
    ask("Get", {}, function() render() end)
    render()
end

-- once per player per save, after character creation: what just happened and where the settings are
local function welcome()
    if not opts or opts.welcomed or not ready then return end
    if not welcomeWin then
        welcomeWin = newWindow(N("True Auto Loot is on"))
        welcomeWin.Closeable = true
        welcomeWin.AlwaysAutoResize = true
        for _, line in ipairs({
            { L("From now on gold, potions, scrolls, arrows and other useful things get picked up for you as you walk past them.") },
            { L("It never steals, never takes quest items (those glow purple instead), and never opens anything locked or trapped.") },
            { L("To change what it picks up, cast Auto Loot Settings. It's on your hotbar, and in your spellbook if your hotbar is full."), GOLD },
        }) do
            local txt = welcomeWin:AddText(line[1])
            txt.TextWrapPos = 480
            if line[2] then txt:SetColor("Text", line[2]) end
        end
        local open = welcomeWin:AddButton(L("Show me the settings"))
        local ok = welcomeWin:AddButton(L("Got it"))
        ok.SameLine = true
        local function done()
            opts.welcomed = true
            ask("Set", { settings = opts })
            welcomeWin.Open = false
        end
        open.OnClick = function() done(); show() end
        ok.OnClick = done
        welcomeWin.OnClose = done
    end
    welcomeWin.Open = true
    welcomeWin.Visible = true
end

Net.Open:SetHandler(show)

-- the server sends the log along each time something gets picked up
Net.Feed:SetHandler(function(data)
    log = data.log
    fillLog()
end)

-- Escape closes our windows and doesn't also open the game menu
Ext.Events.KeyInput:Subscribe(function(e)
    if e.Event ~= "KeyDown" or e.Repeat or tostring(e.Key) ~= "ESCAPE" then return end
    -- the log window first, it sits on top
    local w = logWin and logWin.Open and logWin or win and win.Open and win
    if w then
        w.Open = false
        e:PreventAction()
    end
end)

local function checkReady()
    ask("Get", {}, function(reply)
        ready = reply.ready == true
        -- the server isn't set up yet, or we're still in character creation: look again later
        if reply.error or not ready then
            Ext.Timer.WaitFor(reply.error and 3000 or 10000, checkReady)
            return
        end
        welcome()
        if win and win.Open then render() end
    end)
end

Ext.Events.GameStateChanged:Subscribe(function(e)
    local to = tostring(e.ToState)
    if to == "Running" then
        -- the server may still be setting up right after the load
        Ext.Timer.WaitFor(2500, checkReady)
    elseif to == "Menu" or to == "UnloadSession" or to == "LoadSession" then
        opts, log, ready = nil, {}, false
        if welcomeWin then welcomeWin.Open = false end
        if win then win.Open = false end
        if logWin then logWin.Open = false end
    end
end)

-- SE queues clicks for IMGUI from the start and only plays them once something exists there.
-- without MCM our window was the first thing, so world clicks from before it opened landed in it
Ext.IMGUI.EnableDemo(false)
