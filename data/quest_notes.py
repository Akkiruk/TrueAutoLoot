"""Lists what the quest scripts of the game and installed mods look at, so True Auto Loot never
picks it up on its own (it glows purple instead):

- named objects the story uses (S_..._<guid>), but only when picking one up would make something
  happen: a script reacts to it landing in someone's bags or leaving its spot, checks who has it
  or has it equipped, blocks or replaces the pickup, or it talks. Followed through the story's
  own lists and helpers (a list of items that a later rule hands to AddedTo counts too). Stuff a
  script only clears the owner of, puts an effect on, reads, or moves around later is normal loot.
- templates the scripts check. Scripts also hand out plain stuff by template (healing potions,
  daggers), so Classify.quest only trusts a template match for keys, notes and other one-off items.
- bodies with their own looting scene (DB_CustomLootCorpseResponse), never emptied for you.

Loot tables and Transmogrification Lite's table only list items, they're skipped.
Run (build.sh does it):  python -I quest_notes.py <goals folder> <src folder>
"""
import collections
import os
import re
import sys

goals, root = sys.argv[1], sys.argv[2]
GUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
cast = re.compile(r"\((ITEMROOT|ITEM|ROOT)\)\s*([A-Za-z0-9_]*?)_?(" + GUID + ")")
# plain props the scripts spawn or check by template (the bone Scratch fetches, the Devil's Fee skull,
# heads, bowls): every copy in the world would glow, so those templates don't count
generic = re.compile(r"^(?!UNI_).*_GEN_|^DEC_|^FUR_")
named = re.compile(r"\b([A-Za-z][A-Za-z0-9_]*?)_(" + GUID + ")")
bookish = re.compile(r"(?i)(^BOOK_|^S_.*(Note|Letter|Journal|Diary|Book|Orders|Contract|Invitation|Report|Log|Page"
                     r"|Parchment|Map|Ledger|Missive|Plans|Tome)|^LOOT_.*(Note|Letter|Book))")
skip = re.compile(r"\s*((AND|NOT)\s+)*DB_(WW_TL_|FED_|\w*(Loot|Pool|Drop|Distribution))", re.I)
body = re.compile(r"DB_CustomLootCorpseResponse\([^,]*,\s*[A-Za-z0-9_]*?_(" + GUID + ")")

# --- what counts as picking it up making something happen ---
ANY = None
# always about an item, so they're followed through the story's lists and helpers
CARRY = {
    "AddedTo": {0}, "RemovedFrom": {0}, "TemplateAddedTo": {1}, "TemplateRemovedFrom": {1},
    "MovedFromTo": {0}, "IsInInventoryOf": {0}, "IsInInventory": {0}, "GetInventoryOwner": {0},
    "GetDirectInventoryOwner": {0}, "InventoryHasItem": ANY,
    "Equipped": {0}, "Unequipped": {0}, "IsEquipped": {0}, "GetEquippedItem": {2},
    "ItemEnteredTrigger": {0}, "ItemLeftTrigger": {0}, "TriggerRegisterForItems": ANY,
    "DB_HasItemEvent": {0}, "DB_GiveItemToEvent": {0}, "DB_GiveItemToEventWithClear": {0},
    "DB_CustomMoveItemResponse": ANY, "CharacterPickpocketSuccess": {2},
}
# just as often about characters, so they only count when they name the item itself
DIRECT = {
    "DB_CustomUseItemResponse": ANY, "SetCanInteract": {0}, "PROC_BlockUseOfItem": ANY,
    "IsInTrigger": {0}, "DB_InRegion": {0}, "UseStarted": {1}, "UseFinished": {1},
    "GetPosition": {0}, "GetDistanceTo": ANY, "GetOwner": {0}, "ItemMoved": {0}, "Moved": {0},
}
PICKUP = re.compile(r"Pickup|PickUp")
TALKS = re.compile(r"Dialog|StartAD")
# past two hops it has walked into lists that hold characters too
HOPS = 2
who = re.compile(r"(?i)char|player|npc|speaker|partner|companion|avatar|origin|owner|target|source|guard|killer|attacker")
head = re.compile(r"^\s*(IF|PROC|QRY)\s*$")
then = re.compile(r"(?m)^\s*THEN\s*$")
callname = re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\(")
literal_arg = re.compile(r"([A-Za-z0-9_]*?)_?(" + GUID + r")\s*$")


def args_of(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        depth += (ch == "(") - (ch == ")")
        if ch == "," and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    out.append(cur)
    return [re.sub(r"^\s*\([A-Z]+\)", "", a).strip() for a in out]


def calls(text):
    found_calls, i = [], 0
    while True:
        m = callname.search(text, i)
        if not m:
            return found_calls
        depth, j = 1, m.end()
        while j < len(text) and depth:
            depth += (text[j] == "(") - (text[j] == ")")
            j += 1
        name = m.group(1)
        if not name.isupper() or "_" in name:  # (ITEM) and friends are casts
            found_calls.append((name, args_of(text[m.end():j - 1])))
        i = j


def story(name):
    return name.startswith(("DB_", "PROC_", "QRY_"))


found, bodies, named_seen = set(), set(), set()
blocks = []
for d, _, fs in os.walk(goals):
    for f in fs:
        if not f.endswith(".txt"):
            continue
        kind, cur = None, []
        for line in open(os.path.join(d, f), encoding="utf-8", errors="replace"):
            bodies.update(m.group(1) for m in body.finditer(line))
            line = line.split("//")[0]
            m = head.match(line)
            if m:
                blocks.append((kind, cur))
                kind, cur = m.group(1), []
                continue
            cur.append(line)
            if skip.match(line):
                continue
            for m in cast.finditer(line):
                kind_, name, g = m.groups()
                if kind_ == "ITEM" and not name.startswith("S_") or kind_ != "ITEM" and not generic.search(name):
                    found.add(g)
            for m in named.finditer(line):
                if m.group(1).startswith("S_"):
                    named_seen.add(m.group(2))
                elif bookish.search(m.group(1)):
                    found.add(m.group(2))
        blocks.append((kind, cur))

# every call with its part of the rule: head (the PROC/QRY being defined), if, then, or fact
rules, uses = [], collections.defaultdict(set)
for kind, lines in blocks:
    text = "".join(lines)
    if kind is None:
        parts = [("fact", text)]
    else:
        pieces = then.split(text, maxsplit=1)
        parts = [("if", pieces[0]), ("then", pieces[1] if len(pieces) > 1 else "")]
    rule = []
    for part, t in parts:
        for i, (name, args) in enumerate(calls(t)):
            if skip.match(name):
                continue
            rule.append((name, args, "head" if part == "if" and i == 0 and kind in ("PROC", "QRY") else part))
    rules.append(rule)
    for name, args, _ in rule:
        for k, a in enumerate(args):
            m = literal_arg.match(a)
            if m and m.group(1).startswith("S_"):
                uses[m.group(2)].add((name, k))

hot = {}  # (story list or helper, argument) -> hops from a real pickup check


def listed(table, name, k):
    p = table.get(name, False)
    return p is None or (p is not False and k in p)


def hop(name, k):
    if PICKUP.search(name) or listed(CARRY, name, k):
        return 0
    return hot.get((name, k))


def matters(name, k):
    return hop(name, k) is not None or TALKS.search(name) or listed(DIRECT, name, k)


changed = True
while changed:
    changed = False
    for rule in rules:
        byvar = collections.defaultdict(list)
        for name, args, part in rule:
            for k, a in enumerate(args):
                if a.startswith("_") and a != "_" and not who.search(a):
                    byvar[a].append((name, k, part))
        for spots in byvar.values():
            near = [h for h in (hop(n, k) for n, k, _ in spots) if h is not None]
            if not near or min(near) >= HOPS:
                continue
            # the list being read or the helper being defined learns it, a helper that just gets
            # handed the item afterwards doesn't
            for n, k, part in spots:
                if part in ("if", "head") and story(n) and hot.get((n, k), 99) > min(near) + 1:
                    hot[(n, k)] = min(near) + 1
                    changed = True

found.update(g for g, used in uses.items() if any(matters(n, k) for n, k in used))
# named somewhere that isn't a plain call, can't tell what it's for: keep it safe
found.update(named_seen - set(uses))

lua = ["-- generated by data/quest_notes.py from the quest scripts, don't edit by hand",
       "QUEST_ITEMS = {"]
lua += [f'    ["{g}"] = true,' for g in sorted(found)]
lua.append("}")
lua.append("SCRIPT_BODIES = {")
lua += [f'    ["{g}"] = true,' for g in sorted(bodies)]
lua.append("}")
out = os.path.join(root, "Mods", "TrueAutoLoot_dcabc997-95b5-41ec-a296-9689daa568f8", "ScriptExtender", "Lua",
                   "Server", "QuestItems.lua")
open(out, "w", encoding="utf-8").write("\n".join(lua) + "\n")
print(len(found), "quest items,", len(bodies), "bodies with a scene")
