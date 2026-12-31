#!/usr/bin/env python3
"""Regenerate the committed placeholder textures.

Placeholders live at canonical ``res://`` paths under ``assets/`` so a public
clone always resolves every asset reference. The ``.raw`` suffix keeps Godot's
import pipeline from claiming the file, so its raw bytes survive intact in any
export — see ``assets/README.md`` and ``tools/build_pck.sh``. Production art
(kept in the private ``project-nihon-assets`` repo) is packed into a ``.pck``
that overlays it at runtime.

The body detail texture is an intentionally ugly magenta/black checkerboard so a
shipped placeholder can never be mistaken for real art. The body masks
(``color_mask`` R/G/B = Primary/Secondary/Accent, ``channel`` R/G/B =
Metal/Emission/Wear) are all black, opaque RGBA: base colour only, no channel,
which is what the character shader does with no mask bound. The player rig's own
detail sheet (``textures/characters/player.png.raw``, laid out on the rig's UVs)
is all white, opaque RGBA: what ``detail_tex`` does unbound, so binding it on
the rig changes nothing in a public clone.

    python3 tools/gen_placeholder.py                # every placeholder below
    python3 tools/gen_placeholder.py <out>          # <out>'s own sheet, to <out>
    python3 tools/gen_placeholder.py --mask <out>   # a black mask, to <out>
    python3 tools/gen_placeholder.py --white <out>  # a white sheet, to <out>
    python3 tools/gen_placeholder.py --check        # writes nothing: 1 when a sheet is missing, stale or unlisted (CI)

Item icons and models are not written here: ``tools/gen_item_assets.py`` owns item art. The GraywolfPack creature
textures (``textures/creatures/GraywolfPack*.png.raw``) are the checkerboard (base) and
two black masks (``_channel``, ``_color_mask``), like the player's. The nine roster creatures
(``CREATURE_SIZES``) get the same three sheets at 128x128 or 64x64; so do the item meshes
(``ITEM_TEXTURE_SIZES``, ``textures/items/``). The character-creation eyes (Phase 180,
``textures/characters/eyes/<id>.png.raw``, ``EYES``) are two dark ovals on a transparent 32x32 sheet. The chibi
bodies (``textures/characters/bodies/chibi_body_{m,f}{,_color_mask,_channel}.png.raw``, ``CHIBI_BODIES``) get a
white sheet and two black masks at 64x64: their colours are vertex colours (Phase 405).

A bare ``<out>`` writes the sheet its default path gets (black for the mask
files, white for the rig detail file) and the checkerboard for any other path.
The default outputs resolve against the repo root, so the script works from
any directory.
"""
import json
import struct
import sys
import zlib
from pathlib import Path

SIZE = 64
CELL = 8
COL_A = (255, 0, 255)   # magenta
COL_B = (8, 8, 8)       # near-black
MASK = (0, 0, 0, 255)   # opaque black: no mask region, no channel
WHITE = (255, 255, 255, 255)  # opaque white: detail multiplies by 1


ROOT = Path(__file__).resolve().parent.parent
CHECKER_OUT = ROOT / "assets/textures/placeholder_character.png.raw"
MASK_OUTS = (ROOT / "assets/textures/characters/player_color_mask.png.raw",
             ROOT / "assets/textures/characters/player_channel.png.raw")
RIG_DETAIL_OUT = ROOT / "assets/textures/characters/player.png.raw"
WOLF_OUT = ROOT / "assets/textures/creatures/GraywolfPack.png.raw"
WOLF_MASK_OUTS = (ROOT / "assets/textures/creatures/GraywolfPack_channel.png.raw",
                  ROOT / "assets/textures/creatures/GraywolfPack_color_mask.png.raw")
# Creature roster: name -> texture size (the base sheet, ``_color_mask`` and ``_channel`` share it).
CREATURE_SIZES = {
    "ForestBoar": 128, "SteppeBison": 128, "CinderGargoyle": 128, "VoidSerpent": 128, "LavaSlug": 128,
    "RiftWarden": 128, "GlimmerFox": 64, "RidgeHawk": 64, "VeilStalker": 64,
}
CREATURE_DIR = ROOT / "assets/textures/creatures"
# Item meshes' textures: name -> size (small items are 32x32, the boats 128x128, the rest 64x64): the size the art uses.
ITEM_TEXTURE_SIZES = {
    "CarpenterAxe": 64, "FerritePick": 64, "FerriteShortSword": 32, "FerriteShield": 64, "FerriteHelmet": 64,
    "VeilsteelLongsword": 64, "VeilsteelPick": 64, "VoiditeEdge": 32, "AethermiteBow": 64,
    "SkinningKnife": 32, "BoneSaw": 32, "VeilsteelChestplate": 64, "DuskfiberCloak": 64, "NoviceTunic": 64,
    "AethermiteDust": 64, "AshiteBlock": 64, "FieldRations": 64, "LumenfiteOrb": 64, "ThornwoodPlank": 64,
    "Hearth": 64, "Waystone": 64, "Bed": 64, "Chest": 64, "Door": 64, "Lockpick": 32, "AethermiteShard": 32, "EnchantedAethermiteShard": 32, "AlchemyPotion": 32,
    "FerriteIngot": 32, "VeilsteelIngot": 32, "RefinedVoiditeShard": 32, "VoidRuneTablet": 32,
    # Phase 209 — written books and blueprints.
    "BookTechBasicSmithing": 32, "BookTechMasterForge": 32, "BookTechBasicCarpentry": 32, "BookTechTextileWeaving": 32, "BookTechArcaneForging": 32, "BookTechAlchemy": 32, "BookTechVoidMastery": 32, "BlueprintRecipeBed": 32, "BlueprintRecipeChest": 32, "BlueprintRecipeDoor": 32, "BlueprintRecipeHearth": 32, "BlueprintPalisade": 32, "BlueprintStorehouse": 32, "BlueprintWorkshop": 32, "BlueprintWatchtower": 32,
    # Cement and the construction-tech books (project-nihon-assets#73).
    "Cement": 64, "BookTechConcrete": 32, "BookTechLeyframe": 32, "BookTechSteel": 32,
    # Phase 268/274 — stone tools, stations and station blueprints (project-nihon#657).
    "StoneAxe": 64, "StonePick": 64, "StoneShovel": 64, "Branch": 64, "AlchemyBench": 64, "CarpentryBench": 64, "MasonryBench": 64, "WritingStation": 64, "VoidShieldedWorkshop": 64, "Forge": 64, "ArcaneForge": 64, "MasterForge": 64,
    "StoneHammer": 32, "BlueprintRecipeWritingStation": 32, "FerriteHammer": 32, "VeilsteelHammer": 32, "StoneKnife": 32, "LooseStone": 32, "BlueprintRecipeAlchemyBench": 32, "BlueprintRecipeArcaneForge": 32, "BlueprintRecipeCarpentryBench": 32, "BlueprintRecipeForge": 32, "BlueprintRecipeMasonryBench": 32, "BlueprintRecipeMasterForge": 32, "BlueprintRecipeVoidShieldedWorkshop": 32, "BlueprintRecipeWaystone": 32,
    # Hair dyes, fish, the barber's scissors, the fishing rod and the stylist bench (project-nihon#942).
    "ChestnutHairDye": 32, "DuskHairDye": 32, "EmberHairDye": 32, "FrostHairDye": 32, "GoldHairDye": 32, "NightHairDye": 32, "RiverTrout": 32, "LakeCarp": 32, "SeaMackerel": 32, "Scissors": 32, "BlueprintRecipeStylistBench": 32, "WoodenRod": 64, "StylistBench": 64,
    # Phase 341 — cooked fish.
    "CookedFish": 32,
    # Phase 234 — boats, their nails and their book.
    "Boat": 128, "Raft": 128, "FerriteNails": 32, "BookTechBoatbuilding": 64,
    # Phase 338 — farming.
    "StoneHoe": 64, "SunwheatSeeds": 32, "MarrowrootSeeds": 32, "DuskbeanSeeds": 32, "Sunwheat": 32, "Marrowroot": 32, "Duskbean": 32,
}
ITEM_TEXTURE_DIR = ROOT / "assets/textures/items"
# Item meshes with no sheets of their own: the ground variants, drawn with their item's (`gen_item_assets.py`).
NO_SHEET = ("Branch_v1", "Branch_v2", "LooseStone_v1", "LooseStone_v2")
MANIFEST = ROOT / "assets/manifest.json"
# Phase 180 — the eyes of the creation gender presets (fabric/gameplay/characters/appearances.js).
EYES = ("chibi_eyes_m", "chibi_eyes_f")
EYES_DIR = ROOT / "assets/textures/characters/eyes"
EYES_SIZE = 32
# Phase A20 batch 3 — the chibi bodies' sheets (64x64 on the body's UV grid): a white detail
# sheet and two black masks, like the player rig's. The art repo ships `models/characters/bodies/<id>.glb.raw`.
CHIBI_BODIES = ("chibi_body_m", "chibi_body_f")
BODIES_DIR = ROOT / "assets/textures/characters/bodies"
BODY_SIZE = 64


def _chunk(ctype: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data))


def _png(width: int, height: int, color_at) -> bytes:
    """8-bit RGB, or RGBA when `color_at` returns four components (at every pixel)."""
    channels = len(color_at(0, 0))
    if channels not in (3, 4):
        raise ValueError(f"color_at must return 3 or 4 components, got {channels}")
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter type 0
        for x in range(width):
            px = color_at(x, y)
            if len(px) != channels:
                raise ValueError(f"pixel ({x}, {y}) has {len(px)} components, expected {channels}")
            raw.extend(px)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6 if channels == 4 else 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", ihdr)
        + _chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + _chunk(b"IEND", b"")
    )


def checker(x: int, y: int):
    return COL_A if ((x // CELL) + (y // CELL)) % 2 == 0 else COL_B


def black(x: int, y: int):
    return MASK


def white(x: int, y: int):
    return WHITE


def eyes(x: int, y: int):
    """Two tall dark ovals with a white glint: the placeholder chibi eyes."""
    for cx in (10.5, 21.5):
        dx, dy = (x - cx) / 4.5, (y - 16.5) / 7.0
        if dx * dx + dy * dy <= 1.0:
            return (250, 250, 252, 255) if (x - cx + 1.5) ** 2 + (y - 13.5) ** 2 <= 2.5 else (30, 24, 36, 255)
    return (0, 0, 0, 0)


def _write(out: Path, color_at, size: int = SIZE) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(_png(size, size, color_at))
    print(f"wrote {out}")


# Every default output and the sheet it gets: the no-argument run writes all of
# them, and a bare ``<out>`` naming one of them writes its sheet.
OUTPUTS = {
    CHECKER_OUT: checker,
    **{out: black for out in MASK_OUTS},
    RIG_DETAIL_OUT: white,
    WOLF_OUT: checker,
    **{out: black for out in WOLF_MASK_OUTS},
}
# Roster creatures: (path, sheet, size) for the base sheet and the two black masks.
CREATURE_OUTPUTS = [
    (CREATURE_DIR / f"{name}{suffix}.png.raw", sheet, size)
    for name, size in CREATURE_SIZES.items()
    for suffix, sheet in (("", checker), ("_color_mask", black), ("_channel", black))
]
CREATURE_OUTPUTS += [
    (ITEM_TEXTURE_DIR / f"{name}{suffix}.png.raw", sheet, size)
    for name, size in ITEM_TEXTURE_SIZES.items()
    for suffix, sheet in (("", checker), ("_color_mask", black), ("_channel", black))
]
CREATURE_OUTPUTS += [(EYES_DIR / f"{name}.png.raw", eyes, EYES_SIZE) for name in EYES]
CREATURE_OUTPUTS += [
    (BODIES_DIR / f"{name}{suffix}.png.raw", sheet, BODY_SIZE)
    for name in CHIBI_BODIES
    for suffix, sheet in (("", white), ("_color_mask", black), ("_channel", black))
]


def _pixels(png: bytes) -> tuple:
    """(header, unpacked rows) of a PNG this script wrote. The packed bytes depend on the zlib build, so they are not compared."""
    header, packed, at = b"", b"", 8
    while at + 8 <= len(png):
        length, kind = struct.unpack(">I", png[at:at + 4])[0], png[at + 4:at + 8]
        body = png[at + 8:at + 8 + length]
        header, packed = (body, packed) if kind == b"IHDR" else (header, packed + body if kind == b"IDAT" else packed)
        at += 12 + length
    return header, zlib.decompress(packed)


def item_problems(meshes: list) -> list:
    """The item meshes among the manifest keys `meshes` that have no sheets here, and the sheets and exceptions of no mesh."""
    head, tail = "models/items/", ".glb.raw"
    names = {key[len(head):-len(tail)] for key in meshes if key.startswith(head) and key.endswith(tail)}
    known = set(ITEM_TEXTURE_SIZES) | set(NO_SHEET)
    return [f"{name}: an item mesh with no size in ITEM_TEXTURE_SIZES (or name it in NO_SHEET)" for name in sorted(names - known)] + [
        f"{name}: sheets for no item mesh" for name in sorted(known - names)]


def check() -> list:
    """What is wrong with the committed sheets: missing, not what this script draws, or left out of the manifest."""
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    problems = item_problems(list(manifest["meshes"]))
    for path, sheet, size in [(out, sheet, SIZE) for out, sheet in OUTPUTS.items()] + CREATURE_OUTPUTS:
        key = path.relative_to(ROOT / "assets").as_posix()
        if manifest["textures"].get(key) != key:
            problems.append(f"{key}: not listed in {MANIFEST.name}")
        if not path.exists():
            problems.append(f"{key}: missing")
        elif _pixels(path.read_bytes()) != _pixels(_png(size, size, sheet)):
            problems.append(f"{key}: not the {size}x{size} sheet this script draws")
    return problems


FLAGS = {"--mask": black, "--white": white}


def main() -> None:
    args = sys.argv[1:]
    if args == ["--check"]:
        problems = check()
        for line in problems:
            print("FAIL", line)
        print("placeholder sheets are stale: run `python3 tools/gen_placeholder.py`" if problems else "ok: placeholder sheets current")
        sys.exit(1 if problems else 0)
    if len(args) == 2 and args[0] in FLAGS:
        _write(Path(args[1]), FLAGS[args[0]])
    elif len(args) == 1 and not args[0].startswith("-"):
        out = Path(args[0])
        sizes = {path.resolve(): (sheet, size) for path, sheet, size in CREATURE_OUTPUTS}
        sheet, size = sizes.get(out.resolve(), (OUTPUTS.get(out.resolve(), checker), SIZE))
        _write(out, sheet, size)
    elif not args:
        for out, color_at in OUTPUTS.items():
            _write(out, color_at)
        for path, sheet, size in CREATURE_OUTPUTS:
            _write(path, sheet, size)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
