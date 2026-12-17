"""Lists every piece of text the player sees (L, N, LU, LC calls in the Lua) into strings.json,
for the translators. Run: python -I strings.py
"""
import glob
import json
import os
import re

here = os.path.dirname(os.path.abspath(__file__))
lua = os.path.join(here, "..", "src", "Mods", "TrueAutoLoot_dcabc997-95b5-41ec-a296-9689daa568f8", "ScriptExtender", "Lua")
call = re.compile(r'\b(?:L|N|LU|LC)\(\s*(?:[A-Za-z_.0-9]+\s*,\s*)?"((?:[^"\\]|\\.)*)"')

found = []
for f in sorted(glob.glob(os.path.join(lua, "**", "*.lua"), recursive=True)):
    if "QuestItems" in f or os.sep + "Lang" in f:
        continue
    for m in call.finditer(open(f, encoding="utf-8").read()):
        text = m.group(1).replace('\\"', '"')
        if text not in found:
            found.append(text)
json.dump(found, open(os.path.join(here, "strings.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print(len(found), "strings")
