extends RefCounted
## Phase 372 — what one gathering work gave its worker: the host tells the owner through `GameBus.items_gathered`, and the
## owner's chat shows it as one line. Works are `WORKS`; crafting, trades, chest moves and the starting kit are not gathering.

const I18n := preload("res://src/core/i18n.gd")

const WORKS := ["dig", "fell", "pickup", "harvest", "fish", "farm"]
## Most kinds of item one packet may name, and most units of one: bounded like any network input.
const MAX_KINDS := 12
const MAX_UNITS := 1000000

## Host: `player_id` ("" = this machine's own player) got `items` ({ id: units banked }) from one `work`; `dropped` is what
## did not fit in the pack. Nothing gathered and nothing dropped tells nothing.
static func tell(player_id: String, work: String, items: Dictionary, dropped: Dictionary = {}) -> void:
	var got := _positive(items)
	var lost := _positive(dropped)
	if not got.is_empty() or not lost.is_empty():
		GameBus.items_gathered.emit(player_id, work, got, lost)

static func _positive(d: Dictionary) -> Dictionary:
	var out := {}
	for id in d:
		if str(id) != "" and int(d[id]) > 0:
			out[str(id)] = int(d[id])
	return out

## Whether `player_id` is this machine's own player.
static func is_local(player_id: String, registry: Object) -> bool:
	return player_id == "" or player_id == "player" or (registry != null and player_id == str(registry.local_player_id))

## Client: a received `{ id: units }`, with unknown ids, bad counts and anything past `MAX_KINDS` left out.
static func clean(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for id in raw:
		if out.size() >= MAX_KINDS:
			break
		var n: Variant = raw[id]
		if not (id is String) or not _known(id):
			continue
		if (n is int or n is float) and is_finite(float(n)) and float(n) >= 1.0:
			out[id] = int(minf(float(n), float(MAX_UNITS)))
	return out

## A fabric item or material, or a creature drop (`raw_boar_meat`), which has only a catalog name.
static func _known(id: String) -> bool:
	return GameData.ITEMS.has(id) or GameData.MATERIALS.has(id) or I18n.has_content("item", id)

## The chat line for one work, as a key + args the box renders in the player's locale (and again after a language switch).
static func message(items: Dictionary, dropped: Dictionary) -> Dictionary:
	if dropped.is_empty():
		return I18n.msg("chat.gathered.line", [I18n.counted_ref(items)])
	if items.is_empty():
		return I18n.msg("chat.gathered.dropped", [I18n.counted_ref(dropped)])
	return I18n.msg("chat.gathered.partial", [I18n.counted_ref(items), I18n.counted_ref(dropped)])
