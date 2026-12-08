extends RefCounted
## Phase 317 — which window owns the input. `UiSlice.focused_window` names it ("" = the world does); this holds the
## rules: the player body is told (`window_focus_hold`), the focused title bar carries a `focused` meta flag and a gold
## title, and a window's primary action (Space) runs.

const FOCUS_COLOR := Color(1.0, 0.82, 0.3)

## Mirror `sl.focused_window` onto the body and the title bars.
static func apply(sl: Node) -> void:
	if sl.player_slice != null:
		sl.player_slice.window_focus_hold = sl.focused_window != ""
	for k in sl._panels:
		var bar: Control = sl._panels[k].get_meta("title_bar", null)
		if bar == null:
			continue
		var on: bool = k == sl.focused_window
		bar.set_meta("focused", on)
		var label := bar.get_child(0) as Label
		if label != null:
			if on: label.add_theme_color_override("font_color", FOCUS_COLOR)
			else: label.remove_theme_color_override("font_color")

## Space in window `key`: crafting and station windows craft the selected recipe. False when it has no primary action.
static func primary_action(sl: Node, key: String) -> bool:
	var w: Node = sl.hand_window if key == sl.WINDOW_CRAFTING else (sl.station_window if key == sl.WINDOW_STATION else null)
	if w == null or not w.has_method("craft_selected"):
		return false
	w.craft_selected()
	return true

## Focus `key` when its window is open (the slice's `focus_window` forwards here).
static func focus(sl: Node, key: String) -> void:
	if sl._panels.has(key) and sl.is_window_open(key):
		sl.focused_window = key
		apply(sl)

## Return the focus to the world.
static func clear(sl: Node) -> void:
	if sl.focused_window != "":
		sl.focused_window = ""
		apply(sl)
