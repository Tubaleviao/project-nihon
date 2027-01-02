extends RefCounted
## Phase 346 — the one store of key and mouse binds. The defaults are the input map of `project.godot` as it is at
## boot; the player's overrides live under `input.binds` in `user://settings.json`; the two merged are written back
## into `InputMap`, so every reader of the input map follows a rebind with no code of its own.
##
## A bind is one int: a keycode (> 0), a mouse button (< 0, `-MOUSE_BUTTON_*`) or 0 (nothing). Gamepad binds are
## out of scope: joypad events in the input map are never touched.
##
## Fixed on purpose (`RESERVED`, and never listed here): Esc, Enter, keypad Enter, Tab, `/`, `?`, Backspace, 1-9
## (the bottom hotbar row), the Shift / Ctrl / Alt / Meta modifiers and their chords (Shift+click mines, Shift+E and
## Ctrl+E work a lock, Ctrl flies down, Alt opens a window), and the scroll wheel (zoom).

const Diag := preload("res://src/core/diag.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")

const WORLD := "world"
const WINDOW := "window"
const HOTBAR_PREFIX := "hotbar_box_"
const HOTBAR_FIRST := 9
const HOTBAR_LAST := 17
const WINDOW_PREFIX := "window_"
const GESTURE := "gesture_wheel"

const RESERVED: Array = [
	KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB, KEY_SLASH, KEY_BACKSPACE, KEY_QUESTION,
	KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META,
	KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9,
]
const MOUSE_BINDABLE: Array = [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]

## Every rebindable action, in the controls window's order: id (the input map's) -> category.
const WORLD_ACTIONS := {
	"move_forward": "move", "move_back": "move", "move_left": "move", "move_right": "move",
	"jump": "move", "look": "move", "mount": "move",
	"primary": "world", "place": "world", "strike": "world", "interact": "world", "carry": "world",
	"next_block": "world", "pick_up_station": "world", "tame": "world", "shovel_mode": "world",
	"toggle_equipment": "world",
	"gesture_wheel": "interface", "map_zoom_in": "interface", "map_zoom_out": "interface",
}
const WINDOWS: Array = ["attributes", "skills", "inventory", "equipment", "clan", "crafting", "technology", "market",
	"proposals", "map", "settlement", "admin", "friends"]

## action -> the codes of `project.godot`'s keys and mouse buttons, taken before the first override is applied.
static var _defaults: Dictionary = {}
static var _overrides: Dictionary = {}
static var _loaded_path: String = ""

static func actions() -> Array:
	var out: Array = WORLD_ACTIONS.keys()
	for w in WINDOWS:
		out.append(WINDOW_PREFIX + str(w))
	for i in range(HOTBAR_FIRST, HOTBAR_LAST + 1):
		out.append(HOTBAR_PREFIX + str(i))
	return out

static func has(action: String) -> bool:
	return actions().has(action)

static func context_of(action: String) -> String:
	return WINDOW if action.begins_with(WINDOW_PREFIX) else WORLD

static func category_of(action: String) -> String:
	if WORLD_ACTIONS.has(action):
		return str(WORLD_ACTIONS[action])
	return "interface"

## Keys only, no mouse: a window (Alt is implied), a hotbar box and the gesture wheel.
static func key_only(action: String) -> bool:
	return context_of(action) == WINDOW or action.begins_with(HOTBAR_PREFIX) or action == GESTURE

# ---------------------------------------------------------------------------
# Pure
# ---------------------------------------------------------------------------

static func code_of_event(ev: InputEvent) -> int:
	if ev is InputEventKey:
		var k := ev as InputEventKey
		return int(k.keycode if k.keycode != KEY_NONE else k.physical_keycode)
	if ev is InputEventMouseButton:
		return -int((ev as InputEventMouseButton).button_index)
	return 0

## `overrides` as they may be used: known actions with a usable code; the rest is dropped without error.
static func sanitize_overrides(raw: Variant) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for action in raw:
			var v: Variant = raw[action]
			if action is String and has(action) and (v is int or v is float) and (int(v) == 0 or valid_code(action, int(v))):
				out[action] = int(v)
	return out

## Whether `code` may ever be bound to `action`, leaving other actions aside.
static func valid_code(action: String, code: int) -> bool:
	if code < 0:
		return not key_only(action) and MOUSE_BINDABLE.has(-code)
	if code == 0 or RESERVED.has(code):
		return false
	if action.begins_with(HOTBAR_PREFIX):   # a box takes a letter, 0 or a function key
		return (code >= KEY_A and code <= KEY_Z) or code == KEY_0 or (code >= KEY_F1 and code <= KEY_F12)
	return true

## action -> codes: the defaults with the overrides laid over them.
static func merge(defaults: Dictionary, overrides: Dictionary) -> Dictionary:
	var out := {}
	for action in defaults:
		out[action] = (defaults[action] as Array).duplicate()
		if overrides.has(action):
			var code := int(overrides[action])
			out[action] = [code] if code != 0 else []
	return out

## The other action of the same context that already holds `code`, or "". `skip` names actions to overlook.
static func holder_in(merged: Dictionary, action: String, code: int, skip: Array = []) -> String:
	if code == 0:
		return ""
	for other in merged:
		if other != action and not skip.has(other) and context_of(str(other)) == context_of(action) \
				and (merged[other] as Array).has(code):
			return str(other)
	return ""

## The outcome of giving `code` to `action`: `{ ok, reason, other, overrides }`. `reason` is "" | "unknown" |
## "reserved" | "invalid" | "conflict"; a conflict is refused with the other action in `other` unless `swap`, when
## the two trade keys (the other is left unbound when it cannot take the old one).
static func plan(defaults: Dictionary, overrides: Dictionary, action: String, code: int, swap: bool = false) -> Dictionary:
	var res := { "ok": false, "reason": "", "other": "", "overrides": overrides.duplicate() }
	if not defaults.has(action):
		res["reason"] = "unknown"
		return res
	if not valid_code(action, code):
		res["reason"] = "reserved" if RESERVED.has(code) else "invalid"
		return res
	var merged := merge(defaults, overrides)
	var other := holder_in(merged, action, code)
	var out: Dictionary = res["overrides"]
	if other != "":
		res["other"] = other
		if not swap:
			res["reason"] = "conflict"
			return res
		var old: Array = merged[action]
		var back := int(old[0]) if not old.is_empty() else 0
		out[other] = back if back != 0 and valid_code(other, back) else 0
	out[action] = code
	res["ok"] = true
	return res

# ---------------------------------------------------------------------------
# The store
# ---------------------------------------------------------------------------

## Read the overrides (once per settings file) and apply them. Called at boot and by every accessor here.
static func ensure() -> void:
	if _loaded_path != LocaleSettings.settings_path:
		load_binds()

## Read `input.binds` (and the Phase 196 gesture key, moved in once) and write the merged map into the input map.
static func load_binds() -> void:
	_capture_defaults()
	_loaded_path = LocaleSettings.settings_path
	var data := _read()
	var input: Dictionary = data.get("input", {}) if data.get("input", {}) is Dictionary else {}
	_overrides = sanitize_overrides(input.get("binds", {}))
	if data.has("gesture_key"):
		var old: Variant = data["gesture_key"]
		if (old is float or old is int) and not _overrides.has(GESTURE):
			var res := plan(_defaults, _overrides, GESTURE, int(old))
			if res["ok"]:
				_overrides = res["overrides"]
		data.erase("gesture_key")
		_write(data)
		_save()
	_apply()

## Phase 196's hotbar file kept its box keys (`binds`, one per box): take them into the store once.
static func adopt_hotbar(box_codes: Array) -> void:
	ensure()
	var data := _read()
	var input: Dictionary = data.get("input", {}) if data.get("input", {}) is Dictionary else {}
	if bool(input.get("hotbar_migrated", false)):
		return
	for i in range(HOTBAR_FIRST, mini(HOTBAR_LAST + 1, box_codes.size())):
		var res := plan(_defaults, _overrides, HOTBAR_PREFIX + str(i), int(box_codes[i]))
		if res["ok"]:
			_overrides = res["overrides"]
	_save(true)
	_apply()

static func merged() -> Dictionary:
	ensure()
	return merge(_defaults, _overrides)

## The first code of `action` now (0 = unbound).
static func code_of(action: String) -> int:
	var codes: Array = merged().get(action, [])
	return int(codes[0]) if not codes.is_empty() else 0

static func holder(action: String, code: int, skip: Array = []) -> String:
	return holder_in(merged(), action, code, skip)

static func is_default(action: String) -> bool:
	ensure()
	return not _overrides.has(action)

## `plan` against the live binds, saved and applied when it succeeds.
static func bind(action: String, code: int, swap: bool = false) -> Dictionary:
	ensure()
	var res := plan(_defaults, _overrides, action, code, swap)
	if res["ok"]:
		_overrides = res["overrides"]
		_save()
		_apply()
	return res

static func unbind(action: String) -> void:
	ensure()
	if has(action):
		_overrides[action] = 0
		_save()
		_apply()

## Put `action` back on its `project.godot` keys. Refused like `bind` when another action holds one of them,
## unless `swap` (the other takes this action's present key).
static func reset(action: String, swap: bool = false) -> Dictionary:
	ensure()
	var res := { "ok": false, "reason": "unknown", "other": "" }
	if not _defaults.has(action):
		return res
	var next := _overrides.duplicate()
	next.erase(action)
	var now := code_of(action)
	for code in _defaults[action]:
		var other := holder_in(merge(_defaults, next), action, int(code))
		if other == "":
			continue
		if not swap:
			return { "ok": false, "reason": "conflict", "other": other }
		next[other] = now if now != 0 and valid_code(other, now) and now != int(code) else 0
	_overrides = next
	_save()
	_apply()
	return { "ok": true, "reason": "", "other": "" }

static func reset_all() -> void:
	ensure()
	_overrides = {}
	_save()
	_apply()

## Every label that names a key re-renders on the signal a language switch already sends them.
static func announce(bus: Node) -> void:
	bus.locale_changed.emit(TranslationServer.get_locale())

static func _capture_defaults() -> void:
	if not _defaults.is_empty():
		return
	for action in actions():
		if not InputMap.has_action(action):
			Diag.warn("InputBinds: project.godot has no action %s" % action)
			continue
		var codes: Array = []
		for ev in InputMap.action_get_events(action):
			var code := code_of_event(ev)
			if code != 0:
				codes.append(code)
		_defaults[action] = codes
		_default_events[action] = InputMap.action_get_events(action)

static var _default_events: Dictionary = {}

## Each action's events, in `project.godot`'s order; an override takes the place of the keys and mouse buttons and
## leaves the gamepad's.
static func _apply() -> void:
	for action in _defaults:
		InputMap.action_erase_events(action)
		if _overrides.has(action) and int(_overrides[action]) != 0:
			InputMap.action_add_event(action, _event_for(action, int(_overrides[action])))
		for ev in _default_events[action]:
			if not _overrides.has(action) or code_of_event(ev) == 0:
				InputMap.action_add_event(action, ev)

static func _event_for(action: String, code: int) -> InputEvent:
	var ev: InputEvent
	if code < 0:
		var m := InputEventMouseButton.new()
		m.button_index = -code as MouseButton
		ev = m
	else:
		var k := InputEventKey.new()
		k.keycode = code as Key
		k.alt_pressed = context_of(action) == WINDOW
		ev = k
	ev.device = -1
	return ev

static func _read() -> Dictionary:
	if not FileAccess.file_exists(LocaleSettings.settings_path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(LocaleSettings.settings_path)) == OK and json.data is Dictionary:
		return json.data
	return {}

static func _write(data: Dictionary) -> void:
	var f := FileAccess.open(LocaleSettings.settings_path, FileAccess.WRITE)
	if f == null:
		Diag.warn("InputBinds: could not write %s" % LocaleSettings.settings_path)
		return
	f.store_string(JSON.stringify(data))

static func _save(hotbar_migrated: bool = false) -> void:
	var data := _read()
	var input: Dictionary = data.get("input", {}) if data.get("input", {}) is Dictionary else {}
	input["binds"] = _overrides
	if hotbar_migrated:
		input["hotbar_migrated"] = true
	data["input"] = input
	_write(data)
