# True Auto Loot

Source for True Auto Loot, a Baldur's Gate 3 mod: https://www.nexusmods.com/baldursgate3/mods/27277

Picks up loot as you walk past it, with filters for what's worth taking. Hands sorting off to Smart Bags when that's installed. Needs Script Extender.

`src` is the mod as it goes in the pak. The Lua is under `src/Mods/TrueAutoLoot_.../ScriptExtender/Lua`.

`data` has the loca xml and `quest_notes.py`, which reads the game's quest scripts so quest items get a glow instead of being picked up. `data/build.sh` converts and packs everything with LSLib's Divine, set `DIVINE` to your Divine.exe. Run it from Git Bash.

MIT licensed, see LICENSE. If you want to use something from here in your own mod, go for it no need to ask.
