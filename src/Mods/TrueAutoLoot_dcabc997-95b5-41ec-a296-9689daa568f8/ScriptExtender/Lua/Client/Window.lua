local GREY = { 0.72, 0.72, 0.72, 1 }
local GREEN = { 0.55, 0.85, 0.55, 1 }
local GOLD = { 0.95, 0.8, 0.4, 1 }
local RED = { 0.95, 0.45, 0.4, 1 }
local PURPLE = { 0.8, 0.6, 1, 1 }
local BLUE = { 0.55, 0.7, 1, 1 }

local settings -- this player's settings, as the server last sent them
local pickups = {}
local window, logWindow, welcomeWindow
local ready = false

local catName = {}
for _, category in ipairs(Settings.CATS) do catName[category.id] = category.name end

local function newWindow(title)
    return Lang.font(Ext.IMGUI.NewWindow(L(title)))
end

local function addNote(parent, message, color)
    local label = parent:AddText(message)
    label.TextWrapPos = 0
    label:SetColor("Text", color or GREY)
    return label
end

local function addTooltip(widget, message)
    widget:Tooltip():AddText(message).TextWrapPos = 420
    return widget
end

local function clearChildren(parent)
    for _, child in ipairs(parent.Children) do child:Destroy() end
end

-- the last settings stay on this PC too, so the next new game starts with them.
-- a .txt because the modpack tools send every .json along to other people
local LAST = "TrueAutoLoot/last-settings.txt"

local function keepLast()
    Ext.IO.SaveFile(LAST, Ext.Json.Stringify(settings))
end

local function readLast()
    local ok, last = pcall(Ext.Json.Parse, Ext.IO.LoadFile(LAST) or "{}")
    return ok and last or {}
end

local function askServer(channel, request, onReply)
    Net[channel]:RequestToServer(request or {}, function(reply)
        if reply.settings then settings = reply.settings end
        if reply.never and settings then
            settings.never = reply.never
            keepLast()
        end
        if reply.log then pickups = reply.log end
        if onReply then onReply(reply) end
    end)
end

local render, fillLog

-- every change goes off by itself, a moment later so dragging the slider isn't a flood
local sendSeq = 0
local function changed(delay)
    sendSeq = sendSeq + 1
    local mySeq = sendSeq
    Ext.Timer.WaitFor(delay or 300, function()
        if mySeq == sendSeq and settings then
            askServer("Set", { settings = settings })
            keepLast()
        end
    end)
end

-- rebuilding destroys the widget that was clicked, so it waits a tick
local pending = false
local function redraw()
    if pending then return end
    pending = true
    Ext.Timer.WaitFor(1, function()
        pending = false
        if window and window.Open then render() end
    end)
end

local MODES = {
    { id = "take", name = N("Take"), desc = N("Pick it up and put it in your bags."), color = GREEN },
    { id = "glow", name = N("Sparkle"), desc = N("Leave it where it is, but give it a red glow so you can see it."), color = RED },
    { id = "off", name = N("Leave"), desc = N("Ignore it completely."), color = GREY },
}

local function categories(parent)
    parent:AddSeparatorText(L("What to pick up"))
    addNote(parent, L("For each kind of thing, choose Take, Sparkle or Leave. Hover over a name to see what it covers."))
    local catTable = parent:AddTable("TALcats", 4)
    -- shares of the width, so longer words in other languages still fit
    catTable:AddColumn("Kind", "WidthStretch", 1.6)
    for i = 1, 3 do catTable:AddColumn("Mode" .. i, "WidthStretch", 1) end
    local junkGroup = parent:AddGroup("TALjunk")
    for _, category in ipairs(Settings.CATS) do
        local tableRow = catTable:AddRow()
        local nameText = tableRow:AddCell():AddText(L(category.name))
        nameText.TextWrapPos = 0
        addTooltip(nameText, L(category.what))
        local radios = {}
        for i, pickMode in ipairs(MODES) do
            local radio = tableRow:AddCell():AddRadioButton(L(pickMode.name) .. "##" .. category.id .. pickMode.id, settings.cats[category.id] == pickMode.id)
            radio:SetColor("Text", pickMode.color)
            addTooltip(radio, L("%s: %s", L(category.name), L(pickMode.desc)))
            radio.OnChange = function()
                for j, other in ipairs(radios) do other.Active = j == i end
                settings.cats[category.id] = pickMode.id
                junkGroup.Visible = settings.cats.junk ~= "off"
                changed()
            end
            radios[i] = radio
        end
    end
    junkGroup.Visible = settings.cats.junk ~= "off"
    junkGroup:AddText(L("Only junk worth at least"))
    local minInput = junkGroup:AddInputInt(L("gold") .. "##junkMin", settings.junkMin)
    minInput.SameLine = true
    minInput.ItemWidth = 140
    minInput.OnChange = function(input)
        if input.Value[1] < 0 then input.Value = { 0, 0, 0, 0 } end
        settings.junkMin = input.Value[1]
        -- halfway through typing 50 it says 5, don't go and grab all of that
        changed(1500)
    end
    addNote(junkGroup, L("Leave it at 0 for all junk. It looks at the price of one item, not of the whole stack."))
    addNote(parent, L("Sparkle: the thing stays where it is and glows red. If it's inside a chest or on a body, the chest or body glows."), RED)
    addNote(parent, L("Quest items are never picked up for you, because picking them up can start a scene. They glow purple instead, grab them yourself."), PURPLE)
end

local function showLog()
    if not logWindow then
        logWindow = newWindow(N("What did it pick up?"))
        logWindow.Closeable = true
        local viewport = Ext.IMGUI.GetViewportSize()
        logWindow:SetSize({ math.max(560, viewport[1] * 0.3), math.max(520, viewport[2] * 0.55) }, "FirstUseEver")
        -- next to the settings, not on top of them
        logWindow:SetPos({ viewport[1] * 0.4, viewport[2] * 0.06 }, "FirstUseEver")
    end
    logWindow.Open = true
    logWindow.Visible = true
    askServer("Log", {}, function() fillLog() end)
    fillLog()
end

render = function()
    clearChildren(window)
    if not settings then
        addNote(window, L("Load a save first."))
        return
    end

    local autoBox = window:AddCheckbox(L("Pick things up automatically as I walk around"), settings.auto)
    autoBox.OnChange = function(checkbox)
        settings.auto = checkbox.Checked
        changed()
        redraw()
    end
    if settings.auto then
        addNote(window, L("On. Whatever is set to Take below gets picked up when you walk near it. It waits until fights and conversations are over."), GREEN)
    else
        addNote(window, L("Off. Things only get picked up when you press the button below, or cast Loot Everything Nearby from your hotbar."))
    end
    addNote(window, L("It never steals, never takes quest items, never opens anything locked or trapped, and never weighs anyone down. Things you drop yourself stay where you left them."))

    local lootButton = window:AddButton(L("Loot everything nearby now"))
    local logButton = window:AddButton(L("What did it pick up?"))
    logButton.SameLine = true
    addTooltip(logButton, L("See what was picked up, stop something from being picked up, and find out why something wasn't."))
    logButton.OnClick = showLog
    local status = window:AddText("")
    lootButton.OnClick = function()
        status.Label = ""
        -- a minimum typed just now may not be sent yet
        askServer("Set", { settings = settings })
        askServer("Now", {}, function(reply)
            local reason = reply.reason or reply.error
            if reason then
                status.Label = L(reason)
                status:SetColor("Text", RED)
            else
                if reply.count == 0 then
                    status.Label = L("Nothing to pick up nearby.")
                elseif reply.count == 1 then
                    status.Label = L("Picking up 1 thing.")
                else
                    status.Label = L("Picking up %d things.", reply.count)
                end
                status:SetColor("Text", GREEN)
            end
        end)
    end

    categories(window)

    window:AddSeparatorText(L("Where from"))
    for _, place in ipairs({
        { "ground", L("Things lying on the ground") },
        { "bodies", L("Bodies, once the fight is over") },
        { "chests", L("Chests, barrels and crates") },
    }) do
        local placeBox = window:AddCheckbox(place[2], settings[place[1]])
        placeBox.OnChange = function(checkbox)
            settings[place[1]] = checkbox.Checked
            changed()
        end
    end
    addNote(window, L("Locked or trapped chests, and anything that belongs to someone, are always left alone. Pick a lock yourself and that chest counts after."))

    window:AddSeparatorText(L("Locked chests"))
    local lockedBox = window:AddCheckbox(L("Make locked chests glow blue, so you know where to pick a lock"), settings.locked)
    lockedBox:SetColor("Text", BLUE)
    lockedBox.OnChange = function(checkbox)
        settings.locked = checkbox.Checked
        changed()
        redraw()
    end
    if settings.locked then
        local worthBox = window:AddCheckbox(L("Only if there's something inside you'd take or sparkle"), settings.lockedLoot)
        worthBox.OnChange = function(checkbox) settings.lockedLoot = checkbox.Checked; changed() end
    end
    addNote(window, L("Opening them is up to you. Locked chests that belong to someone never glow, picking those is a crime."))

    window:AddSeparatorText(L("How far"))
    local rangeSlider = window:AddSliderInt("##range", settings.range, Settings.RANGE_MIN, Settings.RANGE_MAX)
    rangeSlider.ItemWidth = 260
    local rangeText = window:AddText(L("metres (about %d feet)", math.floor(settings.range * 3.28 + 0.5)))
    rangeText.SameLine = true
    rangeSlider.OnChange = function(slider)
        settings.range = slider.Value[1]
        rangeText.Label = L("metres (about %d feet)", math.floor(settings.range * 3.28 + 0.5))
        changed()
    end
    addNote(window, L("Only things this close to one of your characters, that they can see, on the same floor."))

    window:AddSeparatorText(L("Who picks things up"))
    local whoRadios = {}
    for i, option in ipairs({
        { id = "party", name = L("Everyone in the party"), tip = L("Whoever walks past it takes it, or someone with room if they're carrying too much.") },
        { id = "main", name = L("Only my main character"), tip = L("Companions and hirelings leave loot alone, it all goes to the character you made.") },
        { id = "active", name = L("Only the character I'm controlling"), tip = L("Switch to someone else and they take over.") },
    }) do
        local radio = window:AddRadioButton(option.name .. "##who" .. option.id, settings.who == option.id)
        addTooltip(radio, option.tip)
        radio.OnChange = function()
            for j, other in ipairs(whoRadios) do other.Active = j == i end
            settings.who = option.id
            changed()
        end
        whoRadios[i] = radio
    end

    window:AddSeparatorText(L("Extras"))
    local questBox = window:AddCheckbox(L("Make quest items glow purple"), settings.questGlow)
    questBox.OnChange = function(checkbox) settings.questGlow = checkbox.Checked; changed() end
    local emptyBox = window:AddCheckbox(L("Add (Empty) to the name of chests with nothing in them"), settings.emptyLabel)
    emptyBox.OnChange = function(checkbox) settings.emptyLabel = checkbox.Checked; changed() end
    local popupBox = window:AddCheckbox(L("Show the usual popup for each thing picked up"), settings.popups)
    popupBox.OnChange = function(checkbox) settings.popups = checkbox.Checked; changed() end
    local waresBox = window:AddCheckbox(L("Mark junk as wares, so a trader buys it all in one go (when Junk is set to Take)"), settings.junkWares)
    addTooltip(waresBox, L("Wares go in the Sell All Wares button when you trade."))
    waresBox.OnChange = function(checkbox) settings.junkWares = checkbox.Checked; changed() end

    window:AddSeparator()
    local resetButton = window:AddButton(L("Back to the recommended settings"))
    addTooltip(resetButton, L("Your Never list stays as it is."))
    resetButton.OnClick = function()
        local never, welcomed = settings.never, settings.welcomed
        settings = Settings.defaults()
        settings.never, settings.welcomed = never, welcomed
        askServer("Set", { settings = settings }, function() redraw() end)
        keepLast()
    end
    addNote(window, L("Changes save by themselves, and your next new game starts with them too. In co-op every player has their own settings, for the characters they control."))
end

local WHY = {
    N("It belongs to someone, so taking it would be stealing."),
    N("It's a quest item. Those glow purple, pick them up yourself."),
    N("It's locked or trapped. Pick the lock or disarm it yourself, then it counts."),
    N("You dropped it, threw it or put it there yourself."),
    N("Its row is set to Sparkle or Leave, or you pressed Never on it."),
    N("It's junk that's worth less than the minimum you set."),
    N("It's too far, on another floor, or behind a wall."),
    N("Everyone would be weighed down. It tells you when that happens."),
    N("You're in a fight, a conversation or trading. It waits until that's over."),
    N("Automatic pickup is switched off at the top of the settings."),
    N("Its place (ground, bodies or chests) is unticked under Where from."),
}

fillLog = function()
    if not logWindow or not logWindow.Open or not settings then return end
    clearChildren(logWindow)

    logWindow:AddSeparatorText(L("Picked up lately"))
    if #pickups == 0 then
        addNote(logWindow, L("Nothing yet. Walk past some loot!"))
    else
        addNote(logWindow, L("Newest first. Picked up something you didn't want? Press Never and it won't happen again."))
        for i = #pickups, 1, -1 do
            local entry = pickups[i]
            local itemText = entry.n > 1 and L("%s x%d", entry.name, entry.n) or entry.name
            local logLine = L("%s got %s", entry.who, itemText)
            if catName[entry.cat] then logLine = logLine .. "  (" .. L(catName[entry.cat]) .. ")" end
            if entry.key == "" then
                logWindow:AddText(logLine)
            elseif settings.never[entry.key] then
                addNote(logWindow, logLine .. "  " .. L("(won't be picked up again)"))
            else
                local button = logWindow:AddButton(L("Never") .. "##never" .. i)
                addTooltip(button, L("Never pick up anything called %s again. To stop a whole kind of thing, set its row to Leave instead.", entry.name))
                button.OnClick = function()
                    askServer("Never", { key = entry.key, name = entry.name, on = true }, function() Ext.Timer.WaitFor(1, fillLog) end)
                end
                logWindow:AddText(logLine).SameLine = true
            end
        end
    end

    logWindow:AddSeparatorText(L("Never picked up"))
    local keys = {}
    for nameKey in pairs(settings.never) do keys[#keys + 1] = nameKey end
    table.sort(keys, function(first, second) return settings.never[first] < settings.never[second] end)
    if #keys == 0 then
        addNote(logWindow, L("Empty. Press Never next to something above to add it here."))
    else
        for i, nameKey in ipairs(keys) do
            local button = logWindow:AddButton(L("Allow again") .. "##allow" .. i)
            button.OnClick = function()
                askServer("Never", { key = nameKey, on = false }, function() Ext.Timer.WaitFor(1, fillLog) end)
            end
            logWindow:AddText(settings.never[nameKey]).SameLine = true
        end
    end

    logWindow:AddSeparatorText(L("Why didn't it pick something up?"))
    for _, reason in ipairs(WHY) do logWindow:AddBulletText(L(reason)) end
end

local function showWindow()
    if not window then
        window = newWindow(N("True Auto Loot"))
        window.Closeable = true
        local viewport = Ext.IMGUI.GetViewportSize()
        window:SetSize({ math.max(660, viewport[1] * 0.36), math.max(700, viewport[2] * 0.8) }, "FirstUseEver")
    end
    window.Open = true
    window.Visible = true
    askServer("Get", {}, function() render() end)
    render()
end

-- once per player per save, after character creation: what just happened and where the settings are
local function showWelcome()
    if not settings or settings.welcomed or not ready then return end
    if not welcomeWindow then
        welcomeWindow = newWindow(N("True Auto Loot is on"))
        welcomeWindow.Closeable = true
        welcomeWindow.AlwaysAutoResize = true
        for _, line in ipairs({
            { L("From now on gold, potions, scrolls, arrows and other useful things get picked up for you as you walk past them.") },
            { L("It never steals, never takes quest items (those glow purple instead), and never opens anything locked or trapped.") },
            { L("To change what it picks up, cast Auto Loot Settings. It's on your hotbar, and in your spellbook if your hotbar is full."), GOLD },
        }) do
            local label = welcomeWindow:AddText(line[1])
            label.TextWrapPos = 480
            if line[2] then label:SetColor("Text", line[2]) end
        end
        local openButton = welcomeWindow:AddButton(L("Show me the settings"))
        local okButton = welcomeWindow:AddButton(L("Got it"))
        okButton.SameLine = true
        local function dismiss()
            settings.welcomed = true
            askServer("Set", { settings = settings })
            keepLast()
            welcomeWindow.Open = false
        end
        openButton.OnClick = function() dismiss(); showWindow() end
        okButton.OnClick = dismiss
        welcomeWindow.OnClose = dismiss
    end
    welcomeWindow.Open = true
    welcomeWindow.Visible = true
end

Net.Open:SetHandler(showWindow)

-- the server sends the log along each time something gets picked up
Net.Feed:SetHandler(function(payload)
    pickups = payload.log
    fillLog()
end)

-- Escape closes our windows and doesn't also open the game menu
Ext.Events.KeyInput:Subscribe(function(event)
    if event.Event ~= "KeyDown" or event.Repeat or tostring(event.Key) ~= "ESCAPE" then return end
    -- the log window first, it sits on top
    local topWindow = logWindow and logWindow.Open and logWindow or window and window.Open and window
    if topWindow then
        topWindow.Open = false
        event:PreventAction()
    end
end)

local function checkReady()
    askServer("Get", {}, function(reply)
        ready = reply.ready == true
        -- the server isn't set up yet, or we're still in character creation: look again later
        if reply.error or not ready then
            Ext.Timer.WaitFor(reply.error and 3000 or 10000, checkReady)
            return
        end
        if reply.new then
            askServer("Start", { settings = readLast() }, showWelcome)
            return
        end
        -- from before we kept them
        if settings.welcomed and not Ext.IO.LoadFile(LAST) then keepLast() end
        showWelcome()
        if window and window.Open then render() end
    end)
end

Ext.Events.GameStateChanged:Subscribe(function(event)
    local state = tostring(event.ToState)
    if state == "Running" then
        -- the server may still be setting up right after the load
        Ext.Timer.WaitFor(2500, checkReady)
    elseif state == "Menu" or state == "UnloadSession" or state == "LoadSession" then
        settings, pickups, ready = nil, {}, false
        if welcomeWindow then welcomeWindow.Open = false end
        if window then window.Open = false end
        if logWindow then logWindow.Open = false end
    end
end)

-- SE queues clicks for IMGUI from the start and only plays them once something exists there.
-- without MCM our window was the first thing, so world clicks from before it opened landed in it
Ext.IMGUI.EnableDemo(false)
