-- Translations. Text the player sees goes through L() (or LU/LC on the server), keyed by the
-- English text itself. Each language's table is in Shared/Lang/<Language>.lua.
Lang = { tables = {}, users = {}, cur = nil, folder = "TrueAutoLoot" }

-- the game's names for its languages, and which table each one uses
local SAME = { LatinSpanish = "Spanish" }

function Lang.add(code, t)
    Lang.tables[code] = t
end

-- marks text in data tables for the translators, it's translated where it's shown
function N(s)
    return s
end

function Lang.text(code, s, ...)
    if type(s) ~= "string" then return s end
    -- ImGui ids after ## stay as they are
    local text, id = s:match("^(.-)(##.*)$")
    text = text or s
    local t = Lang.tables[SAME[code] or code or ""]
    local out = t and t[text] or text
    if select("#", ...) > 0 then
        local ok, r = pcall(string.format, out, ...)
        out = ok and r or string.format(text, ...)
    end
    return out .. (id or "")
end

function Lang.mine()
    if not Lang.cur then
        -- for trying a language out: put its name in Script Extender/<mod folder>/lang.txt
        local forced = Ext.IO.LoadFile(Lang.folder .. "/lang.txt")
        local ok, sw = pcall(Ext.Utils.GetGlobalSwitches)
        Lang.cur = forced and forced:match("%a+") or ok and sw and tostring(sw.Language) or "English"
    end
    return Lang.cur
end

-- on this player's screen
function L(s, ...)
    return Lang.text(Lang.mine(), s, ...)
end

-- server side: in a player's own language, by user id or by one of their characters
function LU(user, s, ...)
    return Lang.text(Lang.users[user] or Lang.mine(), s, ...)
end

function LC(char, s, ...)
    local user = char and Osi.GetReservedUserID(char)
    return LU(user, s, ...)
end

function Lang.hello(channel)
    if Ext.IsServer() then
        channel:SetHandler(function(data, peer)
            if type(data) == "table" and type(data.lang) == "string" and #data.lang < 40 then
                Lang.users[peer - peer % 65536 + 1] = data.lang
            end
        end)
    else
        Ext.Events.GameStateChanged:Subscribe(function(e)
            if tostring(e.ToState) == "Running" then channel:SendToServer({ lang = Lang.mine() }) end
        end)
    end
end

-- SE v33 builds its window font before the game knows its language, so Russian, Ukrainian
-- and Turkish letters can come out as ????. Loading the game font again once the language is
-- known gets the right letters. Same name in every mod, SE only builds it once.
local CYR = { Russian = true, Ukrainian = true, Turkish = true }
function Lang.font(win)
    local lang = tostring(Ext.Utils.GetGlobalSwitches().Language)
    if CYR[lang] and Ext.IMGUI.LoadFont("GameFont" .. lang, "", 36) then
        win.Font = "GameFont" .. lang
    end
    return win
end
