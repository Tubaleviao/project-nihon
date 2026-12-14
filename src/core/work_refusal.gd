extends RefCounted
## Phase 325 — the reasons a host gives for refusing a dig at its start (`GameBus.work_refused`), and their catalog
## lines. The host decides (`VoxelEdit.dig_refusal`, the reach check); a client shows only a reason listed here.

## `needs_pick` is told by the host's own Phase 303 notice and `nothing` (no span to dig) needs no line, so neither
## has a `work.refused.*` key; every other reason has one in both locales.
const REASONS := ["nothing", "needs_pick", "out_of_reach", "newcomer_ground", "foreign_circle", "no_permission"]
const SILENT := ["", "nothing", "needs_pick"]

## The catalog key for `reason`'s line, or "" when it is told elsewhere or not at all.
static func key(reason: String) -> String:
	if SILENT.has(reason) or not REASONS.has(reason):
		return ""
	return "work.refused.%s" % reason
