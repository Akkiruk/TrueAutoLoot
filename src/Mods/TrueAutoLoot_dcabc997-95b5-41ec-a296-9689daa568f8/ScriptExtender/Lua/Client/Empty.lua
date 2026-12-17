-- "(Empty)" on chest names. Only changed on this client, so it never ends up in a save
local labeled = {} -- chest -> the name handle it had

local function nameOf(e)
    return e and e.DisplayName and e.DisplayName.Name.Handle
end

local function mark(box)
    if labeled[box] then return end
    local h = nameOf(Ext.Entity.Get(box))
    if not h or h.Handle == "ls::TranslatedStringRepository::s_HandleUnknown" then return end
    local orig = h.Handle
    local ours = orig .. "_tal_empty"
    Ext.Loca.UpdateTranslatedString(ours, L("%s (Empty)", Ext.Loca.GetTranslatedString(orig)))
    h.Handle = ours
    labeled[box] = orig
end

local function unmark(box)
    local orig = labeled[box]
    labeled[box] = nil
    local h = orig and nameOf(Ext.Entity.Get(box))
    if h then h.Handle = orig end
end

Net.Empty:SetHandler(function(data)
    if data.reset then
        for box in pairs(labeled) do unmark(box) end
    end
    for _, box in ipairs(data.off or {}) do unmark(box) end
    for _, box in ipairs(data.on or {}) do mark(box) end
end)

Ext.Events.GameStateChanged:Subscribe(function(e)
    local to = tostring(e.ToState)
    if to == "UnloadLevel" or to == "UnloadSession" or to == "Menu" then labeled = {} end
end)
