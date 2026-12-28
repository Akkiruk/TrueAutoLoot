"""Makes the red sparkle in src: the glow of the game's Arcane Lock, the one locked chests get,
in red. Only needed again when the look changes. python -I glow.py
"""
import os
import subprocess
import tempfile
import xml.etree.ElementTree as ET

MOD = "TrueAutoLoot_dcabc997-95b5-41ec-a296-9689daa568f8"
EFFECT = "b9a3c1f4-6f0d-4c58-9d0e-5b7f3e2a8c61"
STATUS_EFFECT = "2d7e5a90-41cb-4b3f-8a16-c0f97d64e3b8" # Status_BOOST.txt points at this one
LOCK = "8785a957-8e81-ce6d-8b9d-61eb7cae4b12"
LOCK_STATUS = "f4ee8056-d215-4493-9509-899c642c371d"
MATERIALS = {
    "3db5bdca-ac99-dfc3-f94a-0ad45e6e89f1": "5c1e0a37-8d42-4f6b-a9e3-1b70c4d25f81",
    "bb99f4f9-8225-dce4-3dd4-666e55ca42eb": "5c1e0a37-8d42-4f6b-a9e3-1b70c4d25f82",
    "8242d96c-1fc7-4bc7-2f5d-de010e7df5d9": "5c1e0a37-8d42-4f6b-a9e3-1b70c4d25f83",
}
SWAPS = {
    **MATERIALS,
    LOCK: EFFECT,
    LOCK_STATUS: STATUS_EFFECT,
    # the colour strip, from Utility_05 (blue) to Reduce_01 (red)
    "5659c610-746c-2ba7-62d5-11363687c68e": "b5fa0b98-1511-b19c-b45e-656bcbcf9967",
}
EFFECT_BANK = "Public/Shared/Content/Assets/Effects/Effects/[PAK]_Status/_merged.lsf"
MATERIAL_BANK = "Public/Shared/Content/Assets/Effects/Materials/[PAK]_OverlayMaterial/_merged.lsf"

here = os.path.dirname(os.path.abspath(__file__))
public = os.path.join(here, "..", "src", "Public", MOD)
divine = os.environ.get("DIVINE", r"C:\Users\rboon\Tools\Divine\Divine.exe")
game = os.environ.get("BG3_DATA", r"C:\SteamLibrary\steamapps\common\Baldurs Gate 3\Data")
tmp = tempfile.mkdtemp()


def run(*args):
    subprocess.run([divine, "-g", "bg3", *args], check=True, stdout=subprocess.DEVNULL)


def unpack(pak, inside, name):
    raw, text = os.path.join(tmp, name + ".lsf"), os.path.join(tmp, name + ".lsx")
    run("-a", "extract-single-file", "-s", os.path.join(game, pak), "-d", raw, "-f", inside)
    run("-a", "convert-resource", "-i", "lsf", "-o", "lsx", "-s", raw, "-d", text)
    return ET.parse(text)


def pack(tree, *where):
    for attribute in tree.iter("attribute"):
        attribute.set("value", SWAPS.get(attribute.get("value"), attribute.get("value")))
    text, out = os.path.join(tmp, "out.lsx"), os.path.join(public, *where)
    tree.write(text, encoding="utf-8", xml_declaration=True)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    run("-a", "convert-resource", "-i", "lsx", "-o", "lsf", "-s", text, "-d", out)


def field(node, name):
    return next(a for a in node.findall("attribute") if a.get("id") == name)


def resources(tree, region, wanted):
    """throws out everything else in a bank and returns what's left"""
    root = tree.getroot()
    for part in root.findall("region"):
        if part.get("id") != region:
            root.remove(part)
    kept = []
    for parent in list(root.iter("children")):
        for entry in parent.findall("node"):
            if entry.get("id") != "Resource":
                continue
            if field(entry, "ID").get("value") in wanted:
                kept.append(entry)
            else:
                parent.remove(entry)
    return kept


effect = unpack("Effects.pak", "Public/Shared/Assets/Effects/Effects_Banks/Status/VFX_Status_Arcane_Lock_01.lsfx", "lock")
# its light would flood a room with a dozen things to pick up
for parent in list(effect.iter("children")):
    for part in parent.findall("node"):
        if part.get("id") == "EffectComponent" and field(part, "Type").get("value") == "Light":
            parent.remove(part)
pack(effect, "Assets", "Effects", "TrueAutoLoot_Sparkle.lsfx")

bank = unpack("Shared.pak", EFFECT_BANK, "bank")
[entry] = resources(bank, "EffectBank", {LOCK})
field(entry, "Name").set("value", "TrueAutoLoot_Sparkle")
field(entry, "EffectName").set("value", "TrueAutoLoot_Sparkle")
field(entry, "SourceFile").set("value", f"Public/{MOD}/Assets/Effects/TrueAutoLoot_Sparkle.lsfx")
pack(bank, "Content", "Assets", "Effects", "[PAK]_TrueAutoLoot", "_merged.lsf")

materials = unpack("Shared.pak", MATERIAL_BANK, "materials")
for number, entry in enumerate(resources(materials, "MaterialBank", MATERIALS), 1):
    field(entry, "Name").set("value", f"TrueAutoLoot_Sparkle_{number}")
pack(materials, "Content", "Assets", "Materials", "[PAK]_TrueAutoLoot", "_merged.lsf")

info = unpack("Shared.pak", f"Public/Shared/MultiEffectInfos/{LOCK_STATUS}.lsf", "info")
field(info.getroot().find("region/node"), "Name").set("value", "TrueAutoLoot_Sparkle")
pack(info, "MultiEffectInfos", STATUS_EFFECT + ".lsf")
