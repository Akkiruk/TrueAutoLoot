-- "(Empty)" on chest names. Only changed on this client, so it never ends up in a save
local labeled = {} -- chest -> the name handle it had

local function nameOf(entity)
    return entity and entity.DisplayName and entity.DisplayName.Name.Handle
end

local function addLabel(chestGuid)
    if labeled[chestGuid] then return end
    local nameRef = nameOf(Ext.Entity.Get(chestGuid))
    if not nameRef or nameRef.Handle == "ls::TranslatedStringRepository::s_HandleUnknown" then return end
    local original = nameRef.Handle
    local emptyHandle = original .. "_tal_empty"
    Ext.Loca.UpdateTranslatedString(emptyHandle, L("%s (Empty)", Ext.Loca.GetTranslatedString(original)))
    nameRef.Handle = emptyHandle
    labeled[chestGuid] = original
end

local function removeLabel(chestGuid)
    local original = labeled[chestGuid]
    labeled[chestGuid] = nil
    local nameRef = original and nameOf(Ext.Entity.Get(chestGuid))
    if nameRef then nameRef.Handle = original end
end

Net.Empty:SetHandler(function(payload)
    if payload.reset then
        for chestGuid in pairs(labeled) do removeLabel(chestGuid) end
    end
    for _, chestGuid in ipairs(payload.off or {}) do removeLabel(chestGuid) end
    for _, chestGuid in ipairs(payload.on or {}) do addLabel(chestGuid) end
end)

Ext.Events.GameStateChanged:Subscribe(function(event)
    local state = tostring(event.ToState)
    if state == "UnloadLevel" or state == "UnloadSession" or state == "Menu" then labeled = {} end
end)
