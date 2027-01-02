extends RefCounted
## Phase 351 — the pure rules of a sign: the fabric's `Signs` table and what a text may be.

const TextSanitize := preload("res://src/core/text_sanitize.gd")

static func rules() -> Dictionary:
	var out := { "stationType": "sign", "placementItem": "Sign", "maxLines": 4, "maxCharsPerLine": 24,
			"editsPerMinute": 6, "reachMetres": 3, "labelMetres": 24 }
	var res: Resource = GameData.WORLD_SYSTEMS.get("Signs", null)
	if res != null and res.get("rules") is Dictionary:
		out.merge(res.get("rules"), true)
	return out

static func station_type() -> String:
	return str(rules()["stationType"])

## `text` as the board keeps it: each line cleaned (no control or bidirectional characters), trailing empty lines
## gone. Returns { ok, text }; not ok when it has more lines or a longer line than the board holds.
static func prepare(text: String) -> Dictionary:
	var r := rules()
	var limit := int(r["maxLines"]) * (int(r["maxCharsPerLine"]) + 1)
	if text.length() > limit * 4:
		return { "ok": false, "text": "" }
	var lines: Array = []
	for line in text.replace("\r\n", "\n").split("\n"):
		lines.append(TextSanitize.clean(line))
	while not lines.is_empty() and lines[lines.size() - 1] == "":
		lines.pop_back()
	if lines.size() > int(r["maxLines"]) or lines.any(func(l: String) -> bool: return l.length() > int(r["maxCharsPerLine"])):
		return { "ok": false, "text": "" }
	return { "ok": true, "text": "\n".join(lines) }

## A saved or synced text cut to what the board holds.
static func clip(text: String) -> String:
	var r := rules()
	var out: Array = []
	for line in text.left(4096).split("\n"):
		if out.size() >= int(r["maxLines"]):
			break
		out.append(TextSanitize.clean(line).left(int(r["maxCharsPerLine"])))
	return "\n".join(out).strip_edges(false, true)
