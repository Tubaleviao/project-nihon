extends RefCounted
## Phase 403 — the playtest bot's drop step: drop things of different shapes from the inventory window as a player does,
## save a picture of them lying on the ground, then take the ones in reach back with the interact key, one press each.

const PickupVisuals := preload("res://src/loot/pickup_visuals.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## item id -> how many: a stack of logs, an ingot, a sword, an ore.
const KIT := { "Thornwood": 3, "FerriteIngot": 1, "FerriteShortSword": 1, "Ferrite": 2 }
## Metres from the body each drop lands, across and ahead of the camera.
const SPREAD := [Vector2(-1.2, 1.4), Vector2(-0.4, 1.8), Vector2(0.5, 1.8), Vector2(1.3, 1.4)]
const ZOOM_IN_M := 4.0
const PRESS_WAIT_S := 1.5

var bot: Node

func _init(playtest_bot: Node) -> void:
	bot = playtest_bot

func run() -> Array:
	var root: Node = bot._root
	var inv: Node = root._inventory
	var loot: Node = root._loot
	var player: Node = root._player
	await bot._settle_unharmed()
	root._ui.clear_window_focus()
	for id: String in KIT:
		var short: int = int(KIT[id]) - int(inv.get_item_count(id))
		if short > 0 and not inv.add_item(id, short):
			return [false, "the pack refused %d %s" % [short, id]]
	var had := {}
	for id: String in KIT:
		had[id] = inv.get_item_count(id)
	# The step is about these four: what earlier steps left lying is put out of the way first.
	for id in loot.ids():
		loot.consume_pickup(str(id))
	var fwd: Vector3 = -(player._pivot as Node3D).global_transform.basis.z
	fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
	var side := fwd.cross(Vector3.UP)
	var here: Vector3 = bot._player_pos()
	var i := 0
	for id: String in KIT:
		var at: Vector2 = SPREAD[i]
		GameBus.item_drop_requested.emit(id, int(KIT[id]), here + side * at.x + fwd * at.y)
		i += 1
	if loot.ids().size() != KIT.size():
		return [false, "%d of %d drops on the ground" % [loot.ids().size(), KIT.size()]]
	await bot._until(func() -> bool: return false, 1.2)   # the drops settle on the ground and the target is read
	var headless: bool = DisplayServer.get_name() == "headless"
	if not headless:
		var wrong: Array = _badly_drawn(loot)
		if not wrong.is_empty():
			return [false, "drawn wrong: %s" % str(wrong)]
	# The picture is taken by day and from close by; the session goes on at midnight, as the bot plays it (#794).
	var clock: RefCounted = root._clock
	var night: float = clock.time_days
	clock.time_days = floorf(night) + 0.5
	player._zoom(-ZOOM_IN_M)
	await bot._until(func() -> bool: return false, 0.5)
	await bot._screenshot("drop")
	player._zoom(ZOOM_IN_M)
	clock.time_days = night
	await bot._until(func() -> bool: return false, 0.3)
	# One press per item: the target is the one nearest the centre, and the next press takes the next.
	var key := InputLabels.action_keycode(InputLabels.INTERACT)
	var presses := 0
	while not loot.ids().is_empty() and presses < KIT.size() * 2:
		var left: int = loot.ids().size()
		var target: Dictionary = player._interact.target
		if str(target.get("kind", "")) != "pickup":
			return [false, "E's target is %s with %d drops in reach" % [str(target), left]]
		bot._key(key, true)
		bot._key(key, false)
		presses += 1
		await bot._until(func() -> bool: return loot.ids().size() < left, PRESS_WAIT_S)
		if left - loot.ids().size() > 1:
			return [false, "one press took %d drops" % (left - loot.ids().size())]
		await bot._until(func() -> bool: return false, 0.1)   # the next target is read on the next frame
	for id: String in KIT:
		if int(inv.get_item_count(id)) != int(had[id]):
			return [false, "%s: %d in the pack, %d before the drop (%d presses, %d still on the ground)" % [id, inv.get_item_count(id), had[id], presses, loot.ids().size()]]
	inv.consume_items(KIT)   # the pack has a weight cap and the next steps fill it themselves
	return [true, "dropped %s, drawn as themselves, taken back with %d presses" % [str(KIT.keys()), presses]]

## What is not drawn with its own model, or whose lowest point is not on the ground under it.
func _badly_drawn(loot: Node) -> Array:
	var out: Array = []
	var drawn: Dictionary = loot.visuals.drawn()
	for id in loot.ids():
		var item := str(loot.get_pickup(str(id))["item_id"])
		if not drawn.has(item) or drawn[item].mesh != PickupVisuals.model_of(item):
			out.append("%s has no model of its own" % item)
			continue
		var spot: Vector3 = loot.visuals.spot_of(str(id))
		var ground: float = bot._root._voxel.get_voxel_height_at(Vector2(spot.x, spot.z))
		if absf(spot.y - ground) > 0.6:
			out.append("%s lies at %.2f, the ground is at %.2f" % [item, spot.y, ground])
	return out
