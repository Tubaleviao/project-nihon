extends VBoxContainer
## Phase 332 — the Writing Station window: opened with E at a built writing station, it lists the books and
## blueprints the character knows, each with a Write action. The host times nothing here: it checks the station is
## in reach and the content is known (`WritingSlice.write`). The Technology window lists writings read-only.

var _sl: Node
var _list: VBoxContainer

func setup(sl: Node) -> void:
	_sl = sl
	add_theme_constant_override("separation", 6)
	var header := Label.new()
	header.text = sl.I18n.t("ui.writing_header")
	add_child(header)
	_list = VBoxContainer.new()
	_list.name = "WritingList"
	_list.add_theme_constant_override("separation", 4)
	add_child(_list)

## The rows this window lists: the writings whose content the local player knows (the host decides again).
func rows() -> Array:
	return _sl._m2.writing_rows().filter(func(r: Dictionary) -> bool: return bool(r["can_write"]))

## Rebuild the list; called whenever the technology view refreshes, so a newly learnt technology appears at once.
func refresh() -> void:
	if _list == null:
		return
	for child in _list.get_children():
		child.hide()   # stays parented until the frame frees it (as the technology box does): no stray node
		child.queue_free()
	for row in rows():
		var w: Dictionary = row
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 8)
		var btn := Button.new()
		btn.text = _sl.I18n.t("ui.write")
		btn.pressed.connect(_sl._m2.write_pressed.bind(str(w["id"])))
		hbox.add_child(btn)
		_sl._add_row_icon(hbox, _sl.item_icon_key(str(w["id"])))
		var lbl := Label.new()
		lbl.text = _sl.I18n.t("ui.writing_line", [_sl._m2.writing_name(w), w["cost"], _sl._m2.station_name(str(w["station"]))])
		hbox.add_child(lbl)
		_list.add_child(hbox)
