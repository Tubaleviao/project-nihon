extends RefCounted
## Phase 311 — E is the one interact key. Each frame it finds the target (`InteractTarget`: the interactable in
## reach nearest the screen centre, in line of sight), draws an "E" prompt over it with the action's name, and a
## press of the `interact` action acts on that target and nothing else: pick a loose or dropped item up (Phase 403), open a station's
## window, open a chest or door, skin a carcass (Phase 371); Shift+E picks a lock, Ctrl+E hits it.

const InteractTarget := preload("res://src/player/interact_target.gd")
const InputLabels := preload("res://src/ui/input_labels.gd")
const I18n := preload("res://src/core/i18n.gd")
const CarcassRules := preload("res://src/loot/carcass_rules.gd")
const CarcassHover := preload("res://src/player/carcass_hover.gd")
const NewcomerGrounds := preload("res://src/world/newcomer_grounds.gd")

## The candidate E acts on now ({} for none).
var target: Dictionary = {}
## `(here: Vector3) -> Array` of the boats and rafts near the player (`{id, pos, aboard}`, scene frame); wired by
## VehicleWiring (Phase 234). Unset, no vehicle is offered.
var vehicles_near: Callable = Callable()
## `(here: Vector3, reach: float) -> Array` of the dropped items E can take (LootWiring, Phase 403). Unset, none is offered.
var pickups_near: Callable = Callable()
## Dropped items asked for and not yet gone (id -> ticks ms): left out of the targets for ASKED_MS, so the next press takes
## the next item instead of asking for the same one again while the host answers.
var _asked: Dictionary = {}
const ASKED_MS := 700
## `() -> bool`: the farming the interact key does here (FarmingWiring, Phase 338); false when there is none.
var farm_use: Callable = Callable()
var _prompt: Label = null

func attach(hud: Node) -> void:
	_prompt = Label.new()
	_prompt.name = "InteractPrompt"
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.add_theme_font_size_override("font_size", 20)
	_prompt.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_prompt.add_theme_constant_override("outline_size", 6)
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.visible = false
	hud.add_child(_prompt)

## The prompt's text for a candidate: the key's label, then the action's name.
static func prompt_text(c: Dictionary) -> String:
	if c.is_empty():
		return ""
	var args: Array = [I18n.content("creature", str(c["creature"]))] if c.has("creature") else []
	if c.has("item"):
		args = [I18n.content("item", str(c["item"])), int(c.get("quantity", 1))]
	return "[%s]\n%s" % [InputLabels.action_keys(InputLabels.INTERACT), I18n.t(str(c.get("name_key", "")), args)]

## Phase 371 — the uncarried bodies in harvest reach of `here` with something left to take, as `InteractTarget.gather`
## candidates. None while the player carries one. With an `inventory`, only a body the held tool can work at least one
## entry of is offered, so E keeps its other jobs (casting a rod, eating) beside a body it could not skin. Phase 378 —
## with no such body, bones in reach are offered (whatever is held), so E on them says nothing is left.
static func bodies_near(carcasses: Node, here: Vector3, carrying: bool, inventory: Node = null) -> Array:
	var out: Array = []
	if carcasses == null or carrying:
		return out
	var near := CarcassHover.candidates(carcasses, here, Vector3.ZERO)
	if near.is_empty():
		return out
	var held: Array = CarcassHover.held_tools(inventory)
	var bones: Array = []
	for c: Dictionary in near:
		var id := str(c["id"])
		var entries: Array = carcasses.entries_of(id)
		if entries.is_empty():
			bones.append({ "id": id, "pos": c["point"], "creature": carcasses.creature_of(id), "name_key": "interact.bones" })
			continue
		if inventory != null and CarcassRules.prompt_for(entries, held, false)[0] != "hud.carcass.harvest":
			continue
		out.append({ "id": id, "pos": c["point"], "creature": carcasses.creature_of(id) })
	return out if not out.is_empty() else bones

## Whether E acts on the body `id` now.
func targets_carcass(id: String) -> bool:
	return id != "" and str(target.get("kind", "")) == "carcass" and str(target.get("id", "")) == id

## Recompute the target for `player` (a PlayerSlice) and move the prompt over it.
func refresh(player: Node, loose_slice: Node, visible_ok: bool) -> void:
	target = {}
	var cam: Camera3D = player._camera
	if visible_ok and cam != null and cam.is_inside_tree() and player.station_slice != null:
		var here: Vector3 = player.get_position()
		var origin: Vector3 = player._origin.value
		var loose: Array = []
		if loose_slice != null and loose_slice.has_method("items_near"):
			# The host's pick reach is the fabric's (NewcomerGrounds pickReachMetres), so the prompt never offers
			# an item the host would refuse as too far.
			var reach := float(NewcomerGrounds.rule()["pickReachMetres"])
			var ground: Callable = loose_slice.height_fn
			for it: Dictionary in loose_slice.items_near(Vector2(here.x, here.z), reach):
				var xz: Vector2 = it["xz"]
				var h: float = float(ground.call(xz)) if ground.is_valid() else NAN
				loose.append({ "id": str(it["id"]), "pos": Vector3(xz.x, (here.y if is_nan(h) else h) + 0.3, xz.y) })
		var vehicles: Array = vehicles_near.call(here) if vehicles_near.is_valid() else []
		var cands := InteractTarget.gather(here, player.station_slice.get_all_stations(), loose, vehicles,
			bodies_near(player.carcass_slice, here, player.carrying, player.inventory_slice), drops_near(here))
		var eye: Vector3 = cam.global_position - origin
		var fwd: Vector3 = -cam.global_transform.basis.z
		var body: RID = player._body.get_rid() if player._body != null else RID()
		# Nothing behind the camera is a target: its prompt could not be drawn.
		var los := func(c: Dictionary) -> bool:
			var at := c["pos"] as Vector3
			return not cam.is_position_behind(at + origin) and (at.distance_to(here) < 1.5 or _clear(cam, origin, at, body))
		target = InteractTarget.pick(cands, eye, fwd, los)
	if _prompt == null:
		return
	if target.is_empty() or cam == null:
		_prompt.visible = false
		return
	_prompt.text = prompt_text(target)
	_prompt.position = cam.unproject_position((target["pos"] as Vector3) + player._origin.value) - Vector2(_prompt.size.x * 0.5, 56.0)
	_prompt.visible = true

## Whether nothing solid but the target itself lies between the camera and `at` (logical coordinates). The
## player's own body (`skip`) is not an obstacle: the follow camera sits behind it, so the ray often crosses it.
static func _clear(cam: Camera3D, origin: Vector3, at: Vector3, skip: RID = RID()) -> bool:
	var space := cam.get_world_3d().direct_space_state
	var from := cam.global_position
	var to := at + origin
	var q := PhysicsRayQueryParameters3D.create(from, to)
	if skip.is_valid():
		q.exclude = [skip]
	var hit := space.intersect_ray(q)
	return hit.is_empty() or (hit["position"] as Vector3).distance_to(to) < 1.5

## A key event: if it is a bare press of the interact action, act on the target. True when it was handled.
func handle(event: InputEvent, alive: bool) -> bool:
	if not alive or not InputLabels.is_bare_action_press(event, InputLabels.INTERACT):
		return false
	if target.is_empty():
		return false   # Phase 322: nothing here to act on; the player may cast a held rod
	if str(target.get("kind", "")) == "pickup" and not _is_chord(event):
		var id := str(target["id"])
		if _asked.has(id):
			return true   # one request per item: the target moves on at the next refresh
		_asked[id] = Time.get_ticks_msec()
	act(target, event.shift_pressed, event.ctrl_pressed)
	return true

## The dropped items in the loose items' reach of `here` that were not asked for a moment ago.
func drops_near(here: Vector3) -> Array:
	if not pickups_near.is_valid():
		return []
	var now := Time.get_ticks_msec()
	for id: String in _asked.keys():
		if now - int(_asked[id]) > ASKED_MS:
			_asked.erase(id)
	return (pickups_near.call(here, float(NewcomerGrounds.rule()["pickReachMetres"])) as Array).filter(
		func(p: Dictionary) -> bool: return not _asked.has(str(p["id"])))

## Do `t`'s action: pick up, open, or (Shift / Ctrl on a chest or door) pick its lock or hit it.
static func act(t: Dictionary, shift: bool, ctrl: bool) -> void:
	match str(t.get("kind", "")):
		"loose":
			if not shift and not ctrl:
				GameBus.loose_pick_requested.emit(str(t["id"]), "")
		"pickup":
			if not shift and not ctrl:
				GameBus.pickup_requested.emit(str(t["id"]))   # Phase 403: the click's own path; the host checks it
		"station":
			if not shift and not ctrl:
				GameBus.station_window_requested.emit(str(t["id"]))
		"carcass":
			if not shift and not ctrl:
				GameBus.harvest_intent.emit(str(t["id"]), "")
		"lock":
			GameBus.chest_intent.emit("pick" if shift else ("hit" if ctrl else "use"), { "id": str(t["id"]) }, "")
		"vehicle":
			# Phase 234 — Shift picks the boat up; E boards it, or disembarks when aboard.
			if shift:
				GameBus.vehicle_intent.emit("pick_up", { "id": str(t["id"]) }, "")
			elif bool(t.get("aboard", false)):
				GameBus.vehicle_intent.emit("disembark", {}, "")
			else:
				GameBus.vehicle_intent.emit("board", { "id": str(t["id"]) }, "")

## Phase 338 — E with nothing else to act on harvests, tills or plants the spot ahead (`farm_use`). True when it did.
## Not with Shift or Ctrl: those pick a lock or hit a door, and a near miss must not spend a seed.
func try_farm(event: InputEvent, alive: bool) -> bool:
	return alive and farm_use.is_valid() and InputLabels.is_bare_action_press(event, InputLabels.INTERACT) \
		and not _is_chord(event) and bool(farm_use.call())

## Whether Shift or Ctrl is held with the key of `event` (the pick-lock and hit chords).
static func _is_chord(event: InputEvent) -> bool:
	var key := event as InputEventKey
	return key != null and ((key.shift_pressed and key.keycode != KEY_SHIFT) or (key.ctrl_pressed and key.keycode != KEY_CTRL))

## Phase 322 — E with a rod in the hand and nothing else to act on casts it ahead of the player; the host checks the
## water, the reach and the rod (FishingSlice). With no rod held nothing is sent. True when a cast was sent.
static func try_cast(event: InputEvent, alive: bool, inventory: Node, facing: Vector2) -> bool:
	if not alive or inventory == null or not InputLabels.is_bare_action_press(event, InputLabels.INTERACT):
		return false
	if not inventory.has_method("held_for_work") or str(inventory.held_for_work("fish")) == "":
		return false
	var ahead := facing * preload("res://src/world/fishing_rules.gd").reach()
	GameBus.fish_intent.emit("cast", { "dx": ahead.x, "dz": ahead.y }, "")
	return true

## Phase 341 — the interact key with nothing to act on and no rod to cast eats or drinks what the selected hotbar box
## holds (`ConsumableWiring` reads the box; nothing is sent when it holds no food or drink). Shift+E and Ctrl+E are the
## pick-lock and hit chords, so a near miss on a door must not eat instead.
static func try_use(event: InputEvent, alive: bool) -> bool:
	if not alive or not InputLabels.is_bare_action_press(event, InputLabels.INTERACT):
		return false
	if _is_chord(event):
		return false
	GameBus.hotbar_use_requested.emit()
	return true
