extends RefCounted
## How a worn item is coloured: its base palette index and shader channels (metalness, wear, roughness, emission). Methods moved out of `character_slice.gd` (Phase 405). `sl` is the owning slice, which keeps a forwarder for `base_index` and `material_opts`. Does not hold: sockets, meshes or the wear tiers (`character_slice.gd`), or gear drawn on a rig (`worn_gear.gd`).
var sl: Node

func _init(slice: Node) -> void:
	sl = slice

## Palette index that drives an equipment mesh's base colour (Phase 22): RIGID
## metal items resolve to a metals-region index (§21), otherwise the primary
## mask colour drives it (multi-mask-region rendering needs authored mask
## textures, deferred per §42). The deformation mode is normalised to upper case
## (fabric authors it as SKINNED/RIGID/HYBRID) and the metal branch is gated on
## the metal mask flag (masks.metal), consistent with the metalness channel.
func base_index(def: Dictionary, entry: Dictionary) -> int:
	var mode: String = str(def.get("deformationMode", "RIGID")).to_upper()
	var metal: String = str(def.get("metal", "none"))
	var masks: Dictionary = def.get("masks", {})
	if mode == "RIGID" and bool(masks.get("metal", false)) and metal != "none" and metal != "":
		return _metal_palette_index(metal)
	if bool(masks.get("primary", false)):
		return int(entry.get("primaryColor", 0))
	if bool(masks.get("accent", false)):
		return int(entry.get("accentColor", 0))
	return int(entry.get("secondaryColor", 0))

## Per-instance channel opts for an equipment mesh (§21–§23): metalness from
## the metal mask flag (masks.metal), wear from the discrete durability tiers,
## roughness from the metal tone + wear, emission from the emission mask flag +
## per-item emissionColor palette index.
func material_opts(def: Dictionary, entry: Dictionary) -> Dictionary:
	var metal: String = str(def.get("metal", "none"))
	var masks: Dictionary = def.get("masks", {})
	var durability: float = clampf(float(entry.get("durability", 1.0)), 0.0, 1.0)
	var metalness: float = 1.0 if bool(masks.get("metal", false)) else 0.0
	var wear: float = sl._wear_value(durability)
	var opts := {
		"primary_index":     int(entry.get("primaryColor", 0)),
		"secondary_index":   int(entry.get("secondaryColor", 0)),
		"accent_index":      int(entry.get("accentColor", 0)),
		"metalness":         metalness,
		"wear":              wear,
		"roughness":         _roughness_for(metal, wear, metalness),
		"emission_strength": 1.0 if bool(masks.get("emission", false)) else 0.0,
	}
	if bool(masks.get("emission", false)):
		opts["emission_index"] = _emission_index(def)
	return opts

## Metal tone → metals-region palette index (§21). The metals region bounds are
## read from the generated palette's `regions` field (palettes.js), not
## hardcoded; the within-region offset per tone is a content decision (dark
## ferrite → bright gold).
func _metal_palette_index(metal: String) -> int:
	var start: int = sl._region_bounds("metals")["start"]
	match metal:
		"iron", "ferrite":
			return start
		"steel", "veilsteel":
			return start + 16
		"bronze":
			return start + 24
		"gold":
			return start + 30
		_:
			return start + 8

## Emission colour is a palette index in the emission region (192–223, §22),
## read from the per-item emissionColor field, not a hardcoded RGB.
func _emission_index(def: Dictionary) -> int:
	var bounds: Dictionary = sl._region_bounds("emission")
	var idx := int(def.get("emissionColor", 200))
	return clampi(idx, int(bounds["start"]), int(bounds["end"]))

## Metal tone + wear → surface roughness (§21): different tones reflect light
## differently (iron rough, gold smooth) and wear roughens the surface.
func _roughness_for(metal: String, wear: float, metalness: float) -> float:
	var base := 0.55
	if metalness > 0.5:
		match metal:
			"iron", "ferrite":
				base = 0.55
			"steel", "veilsteel":
				base = 0.3
			"bronze":
				base = 0.4
			"gold":
				base = 0.2
			_:
				base = 0.5
	return clampf(base + wear * 0.35, 0.0, 1.0)
