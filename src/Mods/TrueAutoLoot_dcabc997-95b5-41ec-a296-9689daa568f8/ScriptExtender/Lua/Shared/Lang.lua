-- Translations. Text the player sees goes through L() (or LU/LC on the server), keyed by the
-- English text itself. Each language's table is in Shared/Lang/<Language>.lua.
Lang = { tables = {}, users = {}, cur = nil, folder = "TrueAutoLoot" }

-- the game's names for its languages, and which table each one uses
local SAME = { LatinSpanish = "Spanish" }

function Lang.add(langCode, strings)
    Lang.tables[langCode] = strings
end

-- marks text in data tables for the translators, it's translated where it's shown
function N(message)
    return message
end

function Lang.text(langCode, source, ...)
    if type(source) ~= "string" then return source end
    -- ImGui ids after ## stay as they are
    local message, imguiId = source:match("^(.-)(##.*)$")
    message = message or source
    local strings = Lang.tables[SAME[langCode] or langCode or ""]
    local result = strings and strings[message] or message
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, result, ...)
        result = ok and formatted or string.format(message, ...)
    end
    return result .. (imguiId or "")
end

function Lang.mine()
    if not Lang.cur then
        -- for trying a language out: put its name in Script Extender/<mod folder>/lang.txt
        local forced = Ext.IO.LoadFile(Lang.folder .. "/lang.txt")
        local ok, switches = pcall(Ext.Utils.GetGlobalSwitches)
        Lang.cur = forced and forced:match("%a+") or ok and switches and tostring(switches.Language) or "English"
    end
    return Lang.cur
end

-- on this player's screen
function L(message, ...)
    return Lang.text(Lang.mine(), message, ...)
end

-- server side: in a player's own language, by user id or by one of their characters
function LU(userId, message, ...)
    return Lang.text(Lang.users[userId] or Lang.mine(), message, ...)
end

function LC(charGuid, message, ...)
    local userId = charGuid and Osi.GetReservedUserID(charGuid)
    return LU(userId, message, ...)
end

function Lang.hello(channel)
    if Ext.IsServer() then
        channel:SetHandler(function(payload, peerId)
            if type(payload) == "table" and type(payload.lang) == "string" and #payload.lang < 40 then
                Lang.users[peerId - peerId % 65536 + 1] = payload.lang
            end
        end)
    else
        Ext.Events.GameStateChanged:Subscribe(function(event)
            if tostring(event.ToState) == "Running" then channel:SendToServer({ lang = Lang.mine() }) end
        end)
    end
end

-- SE v33 builds its window font before the game knows its language, so anything past Latin
-- (Cyrillic, Turkish, Japanese, Chinese) can come out as ????. Loading the game font again once
-- the language is known gets the right letters. Same name in every mod, SE only builds it once.
local REFONT = { Russian = true, Ukrainian = true, Turkish = true, Korean = true, Japanese = true,
    Chinese = true, ChineseTraditional = true }
function Lang.font(window)
    local lang = tostring(Ext.Utils.GetGlobalSwitches().Language)
    if REFONT[lang] and Ext.IMGUI.LoadFont("GameFont" .. lang, "", 36) then
        window.Font = "GameFont" .. lang
    end
    return window
end
