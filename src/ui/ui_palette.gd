extends RefCounted
## Phase 349 — the colours of the markers a player must tell apart, by role and by the `palette` setting
## (`nihon/ui/palette`). Pure: role -> colour. Colour is never the only cue: every role is also told by text or
## shape (the bar's cells, the HP label, "-" on damage taken, the dot's shape beside Online / Offline, the cards'
## own sentences). `TOLD_APART` pairs differ by at least `MIN_CONTRAST` in lightness, which every kind of colour
## vision sees; the suite computes it.

const SETTING := "nihon/ui/palette"
const PALETTES: Array = ["default", "deuteranopia", "protanopia", "tritanopia"]
const ROLES: Array = ["health_bar", "stamina_bar", "creature_hp_high", "creature_hp_mid", "creature_hp_low",
	"hostile", "friendly", "damage_dealt", "damage_taken", "online", "offline", "request_trade", "request_friend"]
const TOLD_APART: Array = [["hostile", "friendly"], ["damage_dealt", "damage_taken"], ["online", "offline"]]
## WCAG contrast ratio.
const MIN_CONTRAST := 1.5

const _DEFAULT := {
	"health_bar": Color(0.85, 0.20, 0.20), "stamina_bar": Color(0.95, 0.80, 0.20),
	"creature_hp_high": Color(0.35, 0.85, 0.30), "creature_hp_mid": Color(0.95, 0.80, 0.20), "creature_hp_low": Color(0.95, 0.30, 0.25),
	"hostile": Color(0.95, 0.30, 0.25), "friendly": Color(0.60, 0.95, 0.60),
	"damage_dealt": Color(1.00, 0.85, 0.20), "damage_taken": Color(1.00, 0.30, 0.25),
	"online": Color(0.60, 1.00, 0.60), "offline": Color(0.62, 0.62, 0.62),
	"request_trade": Color(1.00, 0.85, 0.30), "request_friend": Color(0.60, 0.95, 0.60),
}
## What each colour-blind palette changes: blue against orange for red-green, cyan against red for blue-yellow.
const _CHANGES := {
	"deuteranopia": {
		"health_bar": Color(0.90, 0.50, 0.10), "creature_hp_high": Color(0.40, 0.75, 1.00), "creature_hp_low": Color(0.90, 0.50, 0.10),
		"hostile": Color(0.85, 0.42, 0.05), "friendly": Color(0.55, 0.85, 1.00),
		"damage_taken": Color(0.35, 0.55, 1.00), "online": Color(0.40, 0.80, 1.00), "offline": Color(0.55, 0.55, 0.55),
		"request_friend": Color(0.55, 0.85, 1.00),
	},
	"protanopia": {
		"health_bar": Color(0.95, 0.60, 0.10), "creature_hp_high": Color(0.45, 0.70, 1.00), "creature_hp_low": Color(0.95, 0.60, 0.10),
		"hostile": Color(0.80, 0.45, 0.00), "friendly": Color(0.65, 0.88, 1.00),
		"damage_taken": Color(0.30, 0.55, 1.00), "online": Color(0.50, 0.85, 1.00), "offline": Color(0.55, 0.55, 0.55),
		"request_friend": Color(0.65, 0.88, 1.00),
	},
	"tritanopia": {
		"stamina_bar": Color(0.40, 0.90, 0.90), "creature_hp_high": Color(0.40, 0.90, 0.90), "creature_hp_mid": Color(1.00, 0.65, 0.75),
		"hostile": Color(0.90, 0.25, 0.35), "friendly": Color(0.60, 0.95, 0.95),
		"damage_dealt": Color(0.60, 1.00, 1.00), "damage_taken": Color(1.00, 0.30, 0.45),
		"online": Color(0.50, 0.95, 0.95), "offline": Color(0.58, 0.55, 0.55),
		"request_trade": Color(1.00, 0.70, 0.80), "request_friend": Color(0.60, 0.95, 0.95),
	},
}

static func current() -> String:
	var p := str(ProjectSettings.get_setting(SETTING, "default"))
	return p if PALETTES.has(p) else "default"

## The colour of `role` in `palette` ("" = the player's). White for a role that does not exist.
static func color(role: String, palette: String = "") -> Color:
	var p := palette if palette != "" else current()
	var changes: Dictionary = _CHANGES.get(p, {})
	return changes.get(role, _DEFAULT.get(role, Color.WHITE))

static func _linear(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

static func luminance(c: Color) -> float:
	return 0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b)

static func contrast(a: Color, b: Color) -> float:
	var x := luminance(a)
	var y := luminance(b)
	return (maxf(x, y) + 0.05) / (minf(x, y) + 0.05)
