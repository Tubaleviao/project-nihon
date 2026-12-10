extends "res://src/core/wiring.gd"
## Fishing wiring (Phase 322) — builds the host's `FishingSlice` (where a peer stands, what water is there), ticks
## its casts and tells each angler how it went: `fish.refused.<code>`, `fish.cast` and `fish.caught` through
## `system_message`, which reaches that player alone.

const FishingSlice := preload("res://src/world/fishing_slice.gd")
const FishingRules := preload("res://src/world/fishing_rules.gd")
const Hydrology := preload("res://src/terrain/hydrology.gd")
const WorldShape := preload("res://src/terrain/world_shape.gd")
const I18n := preload("res://src/core/i18n.gd")

var slice: Node = null

func make_slice(ctx: GameRoot) -> Node:
	root = ctx
	slice = FishingSlice.new()
	slice.registry = root._registry
	slice.is_host = not root._is_client
	slice.position_of = root._chest_wiring.player_pos
	slice.water_kind_of = self.water_kind_at
	return slice

func _connect_all() -> void:
	connect_bus(GameBus.fish_cast_started, _on_started)
	connect_bus(GameBus.fish_resolved, _on_resolved)

## The water kind ("river", "lake", "sea" or "") at a world point, from the host's own terrain.
func water_kind_at(x: float, z: float) -> String:
	var seed_v: int = int(root._terrain.get_world_seed())
	var width := Hydrology.water_width_at(seed_v, x, z)
	var ground := float(root._terrain.get_height_at(Vector2(x, z)))
	return FishingRules.kind_from(width, ground, WorldShape.sea_level())

func tick(delta: float) -> void:
	if not root._is_client and slice != null:
		slice.tick(delta)

func _on_started(player_id: String, _kind: String, _seconds: float) -> void:
	if not root._is_client:
		root._chest_wiring._push_inventory(player_id)   # the cast wore the rod: the angler's own pack follows
		GameBus.system_message.emit("fish.cast", [], player_id)

func _on_resolved(player_id: String, item: String, qty: int, reason: String) -> void:
	if root._is_client or player_id == "":
		return
	if reason == "rate":
		return
	if reason != "":
		GameBus.system_message.emit("fish.refused." + reason if reason != "moved" else "fish.lost", [], player_id)
		return
	root._chest_wiring._push_inventory(player_id)   # the catch is in the host's pack for a client: send it
	GameBus.system_message.emit("fish.caught", [qty, I18n.ref("item", item)], player_id)
