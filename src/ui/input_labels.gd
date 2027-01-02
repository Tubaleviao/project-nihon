extends RefCounted
## Phase 220 — key labels read from the action map, so the controls legend follows project.godot. Names come
## from the catalog (`controls.key.<name>`, "Space" / "Espaço"); a key with no row falls back to the OS name.

const I18n := preload("res://src/core/i18n.gd")
const InputBinds := preload("res://src/ui/input_binds.gd")
const WindowShortcuts := preload("res://src/ui/window_shortcuts.gd")
const TextFocus := preload("res://src/ui/text_focus.gd")

## Phase 279 — the bare-key actions in `project.godot`'s input map (rebindable later from an options window).
const INTERACT := "interact"
const TOGGLE_EQUIPMENT := "toggle_equipment"
## Phase 371 — the key that carries a body or puts it down.
const CARRY := "carry"

## Gamepad buttons with a catalog row, by button index.
const PAD_KEYS := { JOY_BUTTON_A: "controls.key.pad_south" }

## The keys and mouse buttons bound to an input action, joined with " · " ("Space"), in the active locale. Gamepad buttons are
## listed only with `with_pad`. "" for an unknown action or one with nothing bound.
static func action_keys(action: String, with_pad: bool = false) -> String:
	if not InputMap.has_action(action):
		return ""
	var out: PackedStringArray = []
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var code: Key = ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode
			if code != KEY_NONE:
				out.append(key_name(code))
		elif ev is InputEventMouseButton:
			out.append(mouse_name(ev.button_index))
		elif with_pad and ev is InputEventJoypadButton and PAD_KEYS.has(ev.button_index):
			out.append(I18n.t(PAD_KEYS[ev.button_index]))
	return " · ".join(out)

## Phase 279 — the first key bound to `action` (its keycode, else its physical keycode), or KEY_NONE. The
## playtest bot presses this instead of a literal letter.
static func action_keycode(action: String) -> Key:
	if not InputMap.has_action(action):
		return KEY_NONE
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var code: Key = ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode
			if code != KEY_NONE:
				return code
	return KEY_NONE

## Phase 279 — true when `event` is a fresh press of a bare-key `action`: not an echo, not an Alt+letter window
## shortcut (Alt+E is the inventory, Alt+T the technology window) and not typed into a focused text field
## (Phase 219). The handlers read the action, never the keycode.
static func is_bare_action_press(event: InputEvent, action: String) -> bool:
	return is_press(event, action) and not event.is_echo() and not TextFocus.is_typing()

## Phase 346 — a press (an echo too) of the key or mouse button bound to `action`; never an Alt+letter window shortcut.
static func is_press(event: InputEvent, action: String) -> bool:
	if not (event is InputEventKey or event is InputEventMouseButton) or not event.pressed or not InputMap.has_action(action):
		return false
	return event.is_action(action) and not (event is InputEventKey and WindowShortcuts.is_window_key(event))

## Phase 346 — the release of what is bound to `action`.
static func is_release(event: InputEvent, action: String) -> bool:
	return (event is InputEventKey or event is InputEventMouseButton) and not event.pressed \
		and InputMap.has_action(action) and event.is_action(action)

## Phase 346 — whether what is bound to `action` is held now (a key by the walk rules, or a mouse button).
static func held(action: String) -> bool:
	var code := InputBinds.code_of(action)
	if code > 0:
		return WindowShortcuts.walk_down(code)
	return code < 0 and Input.is_mouse_button_pressed(-code as MouseButton)

const MOVES := { "move_forward": Vector3.FORWARD, "move_back": Vector3.BACK, "move_left": Vector3.LEFT, "move_right": Vector3.RIGHT }

## The held movement actions as a wish direction (x right, z back).
static func walk_vector() -> Vector3:
	var dir := Vector3.ZERO
	for action in MOVES:
		if held(action):   # Phase 214: held() ignores Alt+A / Alt+S (windows)
			dir += MOVES[action]
	return dir

## Movement keys held while the keyboard is elsewhere stay quiet until released once.
static func swallow_movement() -> void:
	for action in MOVES:
		var code := InputBinds.code_of(action)
		if code > 0 and Input.is_key_pressed(code as Key):
			WindowShortcuts.consume(code)

## A mouse button's name from the catalog.
static func mouse_name(button: int) -> String:
	var ids := { MOUSE_BUTTON_LEFT: "lmb", MOUSE_BUTTON_RIGHT: "rmb", MOUSE_BUTTON_MIDDLE: "mmb",
		MOUSE_BUTTON_XBUTTON1: "mouse4", MOUSE_BUTTON_XBUTTON2: "mouse5" }
	return I18n.t("controls.key." + str(ids.get(button, "lmb")))

## The name of a bind code: a key, a mouse button, or the catalog's dash for none.
static func code_name(code: int) -> String:
	if code == 0:
		return I18n.t("controls.bind.unbound")
	return key_name(code as Key) if code > 0 else mouse_name(-code)

## The movement keys as one word ("WASD", "ZQSD"), or a list when a key's name is longer than a letter.
static func move_keys() -> String:
	var names: PackedStringArray = []
	for a in ["move_forward", "move_left", "move_back", "move_right"]:
		names.append(action_keys(a))
	for n in names:
		if n.length() != 1:
			return " · ".join(names)
	return "".join(names)

## One key's name: its catalog row (`controls.key.space`) when there is one, else the OS name.
static func key_name(code: Key) -> String:
	var os_name := OS.get_keycode_string(code)
	var key := "controls.key." + os_name.to_lower().replace(" ", "_")
	return I18n.t(key) if I18n.has_key(key) else os_name

## Phase 289 — the input held for timed work, named for the player: a tree is worked with the left mouse button,
## a block (dig, mine) with Shift + the left mouse button (`PlayerSlice` input handling, the `?` legend's rows).
static func work_input(kind: String) -> String:
	var lmb := action_keys("primary")
	return lmb if kind == "tree" else key_name(KEY_SHIFT) + " + " + lmb

## The `?` legend (moved out of ui_slice.gd for its line cap, Phase 220; `UiSlice.controls_rows()` delegates here). Each row:
## { action, keys, desc, mouse } where `mouse` is a MouseButton for a drawn cue, or 0. `action` is the
## id a tutorial step names in `inputs` (Phase 184, `Tutorial.inputActions`), in this row order.
static func controls_rows() -> Array:
	var rows := _controls_rows_raw()
	for r in rows:
		r["category"] = str(CATEGORY_OF.get(str(r["action"]), "interface"))
	return rows

## Phase 327 — the legend's groups, in display order (`controls.cat.<id>` in the catalog), and the group of each
## row by its `action` id. A row not listed here lands in "interface".
const CATEGORIES := ["move", "world", "interface"]
const CATEGORY_OF := {
	"move": "move", "jump": "move", "look": "move", "zoom": "move", "mount": "move",
	"attack": "world", "mine": "world", "shovel_mode": "world", "place": "world", "next_block": "world",
	"station": "world", "tame": "world", "interact": "world", "chest": "world",
}

## A row's key text and drawn mouse cue for one action: the three wheel-mouse buttons are drawn, anything else named.
static func _bound(action: String, desc: String, row_id: String = "", prefix: String = "") -> Dictionary:
	var code := InputBinds.code_of(action)
	var drawn := code < 0 and -code <= MOUSE_BUTTON_MIDDLE
	var keys := prefix if drawn else (prefix + " " + action_keys(action)).strip_edges()
	return {"action": row_id if row_id != "" else action, "keys": keys, "desc": desc, "mouse": -code if drawn else 0}

static func _controls_rows_raw() -> Array:
	var look := _bound("look", I18n.t("controls.row2"))
	look["keys"] = (I18n.t("controls.key.hold") + " " + str(look["keys"])).strip_edges()
	var interact := action_keys(INTERACT)
	var station := _bound("primary", I18n.t("controls.row11", [action_keys("next_block"), action_keys("pick_up_station")]), "station")
	station["keys"] = "%s · %s" % [action_keys("next_block"), action_keys("pick_up_station")]
	return [
		{"action": "move", "keys": move_keys(), "desc": I18n.t("controls.row0"), "mouse": 0},
		_bound("jump", I18n.t("controls.row1")),
		look,
		{"action": "zoom", "keys": I18n.t("controls.key.scroll"), "desc": I18n.t("controls.row3"), "mouse": 0},
		{"action": "hotbar_use", "keys": "1 – 9", "desc": I18n.t("controls.row4"), "mouse": 0},
		{"action": "hotbar_expand", "keys": "▴", "desc": I18n.t("controls.row5"), "mouse": 0},
		{"action": "drag", "keys": I18n.t("controls.key.drag"), "desc": I18n.t("controls.row6"), "mouse": 0},
		_bound("primary", I18n.t("controls.row7"), "attack"),
		_bound("primary", I18n.t("controls.row8"), "mine", key_name(KEY_SHIFT) + " +"),
		_bound("shovel_mode", I18n.t("controls.row21")),   # Phase 301
		_bound("place", I18n.t("controls.row9")),
		_bound("next_block", I18n.t("controls.row10")),
		station,
		_bound("tame", I18n.t("controls.row12")),
		_bound("mount", I18n.t("controls.row19")),
		{"action": "interact", "keys": interact, "desc": I18n.t("controls.row20", [interact]), "mouse": 0},
		{"action": "equipment", "keys": action_keys(TOGGLE_EQUIPMENT), "desc": I18n.t("controls.row13"), "mouse": 0},
		{"action": "chest", "keys": "%s · Shift+%s · Ctrl+%s" % [interact, interact, interact], "desc": I18n.t("controls.row18"), "mouse": 0},
		{"action": "windows", "keys": WindowShortcuts.all_labels(), "desc": I18n.t("controls.row14", [WindowShortcuts.label_of("clan")]), "mouse": 0},
		{"action": "controls", "keys": "?", "desc": I18n.t("controls.row15"), "mouse": 0},
		{"action": "chat", "keys": "Enter · /", "desc": I18n.t("controls.row16"), "mouse": 0},
		{"action": "close", "keys": "ESC", "desc": I18n.t("controls.row17"), "mouse": 0},
	]
