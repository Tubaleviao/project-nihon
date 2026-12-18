extends RefCounted
## Phase 363 — gathering needs the right tool. The reasons a host gives for a start refused for the tool in hand, and
## the catalog key of the notice it sends for each: rock or ore wants a pick (Phase 303), soil a shovel, a tree an axe.
## Kept apart from `WorkRefusal` (which reads `work_hold.gd`) so the terrain scripts can read it without a cycle.

const BouldersRules := preload("res://src/terrain/boulders_rules.gd")

const REASONS := ["needs_pick", "needs_shovel", "needs_axe"]

## The catalog key of the notice for a missing-tool `reason`, or "" for any other reason.
static func notice_key(reason: String) -> String:
	match reason:
		"needs_pick":
			return BouldersRules.needs_pick_key()
		"needs_shovel":
			return "hold.needs_shovel"
		"needs_axe":
			return "hold.needs_axe"
	return ""
