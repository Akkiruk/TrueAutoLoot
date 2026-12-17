-- These names end up in saves. Never rename them.
local serverOnly = { Server = true, Client = false, Persistent = true }

-- on an item a party member dropped, threw or put somewhere: we leave it alone after that
Ext.Vars.RegisterUserVariable("TrueAutoLoot_Left", serverOnly)
-- everyone's settings, by the player's own character
Ext.Vars.RegisterModVariable(ModuleUUID, "TrueAutoLoot", serverOnly)

Net = {}
for _, name in ipairs({ "Get", "Set", "Now", "Never", "Log", "Feed", "Open", "Lang", "Empty" }) do
    Net[name] = Ext.Net.CreateChannel(ModuleUUID, "TrueAutoLoot_" .. name)
end
Lang.hello(Net.Lang)

function uid(s)
    if type(s) ~= "string" or #s < 36 then return nil end
    local g = s:sub(-36)
    if g ~= "00000000-0000-0000-0000-000000000000" then return g end
end

SPELLS = { settings = "TrueAutoLoot_Settings", now = "TrueAutoLoot_LootNow" }
GLOW = { loot = "TRUEAUTOLOOT_GLOW", quest = "TRUEAUTOLOOT_GLOW_QUEST", locked = "TRUEAUTOLOOT_GLOW_LOCKED" }
