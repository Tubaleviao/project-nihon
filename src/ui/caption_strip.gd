extends CanvasLayer
## Phase 349 — sound captions: the sounds the listener can hear, listed above the hotbar. Fed by `Sound.planned`;
## an event is captioned only when its fabric row has a `caption` key (footsteps and clicks have none). One line per
## event, counted when it repeats, gone after `LIFE_SEC`, at most `MAX_LINES` (the oldest is dropped). A positional
## sound gets an arrow for left, right or behind, from the emitter's place relative to the camera, and is left out
## past its `maxDistance`. Client presentation only.

const I18n := preload("res://src/core/i18n.gd")
const SoundEvents := preload("res://src/audio/sound_events.gd")

const MAX_LINES := 5
const LIFE_SEC := 4.0
const FADE_SEC := 1.0
const ARROWS := { "left": "<", "right": ">", "behind": "v", "": "" }
## Room kept under the strip for the hotbar.
const BOTTOM_RESERVE := 150.0

## Oldest first: { event, key, count, dir, age }.
var lines: Array = []
## `() -> Transform3D` of the listener, or null when there is none; the suite sets it.
var listener_fn: Callable = Callable()
var _box: VBoxContainer = null

func _init() -> void:
	name = "CaptionStrip"
	layer = 2
	_box = VBoxContainer.new()
	_box.anchor_left = 0.5
	_box.anchor_right = 0.5
	_box.anchor_top = 1.0
	_box.anchor_bottom = 1.0
	_box.offset_top = -BOTTOM_RESERVE
	_box.offset_bottom = -BOTTOM_RESERVE
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", 1)
	add_child(_box)

func _ready() -> void:
	GameBus.locale_changed.connect(_on_locale_changed)

func _exit_tree() -> void:
	if GameBus.locale_changed.is_connected(_on_locale_changed):
		GameBus.locale_changed.disconnect(_on_locale_changed)

func _on_locale_changed(_l: String) -> void:
	_render()

## Where `at` is for a listener at `view`: "behind", "left", "right", or "" when ahead.
static func direction(view: Transform3D, at: Vector3) -> String:
	var local := view.affine_inverse() * at
	if Vector2(local.x, local.z).length() < 0.5:
		return ""
	var angle := rad_to_deg(atan2(local.x, -local.z))
	if absf(angle) <= 45.0:
		return ""
	if absf(angle) >= 135.0:
		return "behind"
	return "right" if angle > 0.0 else "left"

func _listener() -> Variant:
	if listener_fn.is_valid():
		return listener_fn.call()
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return cam.global_transform if cam != null else null

## `plan` is `Sound.plan`'s.
func on_sound(plan: Dictionary) -> void:
	var event := str(plan.get("event", ""))
	var key := str(SoundEvents.event(event).get("caption", ""))
	if key == "":
		return
	var dir := ""
	var view: Variant = _listener()
	if str(plan.get("spatial", "")) == "3d" and view is Transform3D:
		var at: Vector3 = plan["position"]
		if (view as Transform3D).origin.distance_to(at) > float(plan.get("max_distance", 0.0)):
			return
		dir = direction(view, at)
	var count := 1
	for i in lines.size():
		if lines[i]["event"] == event:
			count = int(lines[i]["count"]) + 1
			lines.remove_at(i)
			break
	lines.append({ "event": event, "key": key, "count": count, "dir": dir, "age": 0.0 })
	while lines.size() > MAX_LINES:
		lines.pop_front()
	_render()

## One line as shown.
static func line_text(line: Dictionary) -> String:
	var text := I18n.t(str(line["key"]))
	if int(line["count"]) > 1:
		text = I18n.t("caption.count", [text, int(line["count"])])
	var arrow := str(ARROWS.get(str(line["dir"]), ""))
	if arrow != "":
		text = I18n.t("caption.direction", [arrow, text, I18n.t("caption.dir." + str(line["dir"]))])
	return text

func step(delta: float) -> void:
	var before := lines.size()
	for line in lines:
		line["age"] = float(line["age"]) + delta
	lines = lines.filter(func(l: Dictionary) -> bool: return float(l["age"]) < LIFE_SEC)
	if lines.size() != before:
		_render()
		return
	for i in mini(lines.size(), _box.get_child_count()):
		(_box.get_child(i) as Label).modulate.a = clampf((LIFE_SEC - float(lines[i]["age"])) / FADE_SEC, 0.0, 1.0)

func _process(delta: float) -> void:
	step(delta)

func _render() -> void:
	while _box.get_child_count() > lines.size():
		var c := _box.get_child(0)
		_box.remove_child(c)
		c.free()
	while _box.get_child_count() < lines.size():
		var l := Label.new()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_color_override("font_outline_color", Color.BLACK)
		l.add_theme_constant_override("outline_size", 5)
		_box.add_child(l)
	for i in lines.size():
		var label := _box.get_child(i) as Label
		label.text = line_text(lines[i])
		label.modulate.a = 1.0

## The labels' texts, top first (the suite reads them).
func texts() -> Array:
	return _box.get_children().map(func(l): return (l as Label).text)
