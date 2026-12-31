extends RefCounted
## The player's HUD nodes (split out of `player_slice.gd`, Phase 402): the HP bar, the status effects, the aim tooltip, the
## placement line in the bottom-right corner and the work bar. `build` makes them once and hands them to the
## PlayerSlice, which keeps updating them; nothing is decided here.

const UiIcons := preload("res://src/ui/ui_icons.gd")

static func build(p: Node) -> void:
	p._hud = CanvasLayer.new()
	p._hud.name = "HUD"
	p._hud.layer = 10
	# HP bar — top-left corner, updates on every damage/heal event. The window dock sits under it.
	var hp_label := Label.new()
	hp_label.name = "HpLabel"
	hp_label.anchor_left = 0.0
	hp_label.anchor_right = 0.0
	hp_label.anchor_top = 0.0
	hp_label.anchor_bottom = 0.0
	hp_label.offset_left = 40.0
	hp_label.offset_right = 260.0
	hp_label.offset_top = 12.0
	hp_label.offset_bottom = 40.0
	hp_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	hp_label.add_theme_constant_override("outline_size", 5)
	hp_label.add_theme_font_size_override("font_size", 18)
	hp_label.add_theme_color_override("font_color", Color(0.85, 0.20, 0.20))
	p._hud.add_child(hp_label)
	p._hp_label = hp_label
	var hp_icon := TextureRect.new()
	hp_icon.name = "HpIcon"
	hp_icon.texture = UiIcons.load_icon(UiIcons.hud_key(UiIcons.HP))
	hp_icon.position = Vector2(12.0, 12.0)
	hp_icon.custom_minimum_size = Vector2(24.0, 24.0)
	hp_icon.size = Vector2(24.0, 24.0)
	hp_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hp_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hp_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p._hud.add_child(hp_icon)
	# Phase 129 — active status effects with their remaining time, top-right.
	p._status_label = Label.new()
	p._status_label.name = "StatusLabel"
	p._status_label.anchor_left = 1.0
	p._status_label.anchor_right = 1.0
	p._status_label.offset_left = -360.0
	p._status_label.offset_right = -12.0
	p._status_label.offset_top = 12.0
	p._status_label.offset_bottom = 40.0
	p._status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	p._status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p._status_label.add_theme_font_size_override("font_size", 16)
	p._status_label.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
	p._status_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	p._status_label.add_theme_constant_override("outline_size", 5)
	p._hud.add_child(p._status_label)
	p._status_icons = HBoxContainer.new()
	p._status_icons.name = "StatusIcons"
	p._status_icons.anchor_left = 1.0
	p._status_icons.anchor_right = 1.0
	p._status_icons.offset_left = -360.0
	p._status_icons.offset_right = -12.0
	p._status_icons.offset_top = 42.0
	p._status_icons.offset_bottom = 70.0
	p._status_icons.alignment = BoxContainer.ALIGNMENT_END
	p._status_icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p._hud.add_child(p._status_icons)
	p._update_hp_bar()
	# Aimed item name: a tooltip that follows the pointer (see `_update_aim_hud`).
	var aim_label := Label.new()
	aim_label.name = "AimLabel"
	aim_label.add_theme_font_size_override("font_size", 20)
	aim_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	aim_label.add_theme_constant_override("outline_size", 6)
	aim_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	aim_label.visible = false
	p._hud.add_child(aim_label)
	p._aim_label = aim_label
	p._interact.attach(p._hud)
	# Phase 268 — the station item being placed (and why the ghost is refused) shows at the bottom right.
	p._station_label = Label.new()
	p._station_label.name = "StationLabel"
	p._station_label.anchor_left = 1.0
	p._station_label.anchor_right = 1.0
	p._station_label.anchor_top = 1.0
	p._station_label.anchor_bottom = 1.0
	p._station_label.offset_left = -360.0
	p._station_label.offset_right = -12.0
	p._station_label.offset_top = -104.0   # over the bottom bar, whose boxes reach 70 px up
	p._station_label.offset_bottom = -80.0
	p._station_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	p._station_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p._station_label.add_theme_font_size_override("font_size", 14)
	p._station_label.add_theme_color_override("font_color", Color(0.6, 0.85, 1.0))
	p._station_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	p._station_label.add_theme_constant_override("outline_size", 5)
	# Phase 402: two lines while building; it grows up and to the left, never off the screen.
	p._station_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	p._station_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	p._hud.add_child(p._station_label)
	p._refresh_build_hint()
	p._work_hold = preload("res://src/player/work_hold.gd").new()
	p._hud.add_child(p._work_hold)
	p._work_hold.held_provider = func(action: String) -> String: return preload("res://src/core/work_time.gd").held_tool(p.inventory_slice, action)
	p._work_hold.block_probe = func(t: Dictionary) -> Variant: return null if p.voxel_slice == null else p.voxel_slice.work_target(t["position"], t["normal"], t["exact"])
	p.add_child(p._hud)
