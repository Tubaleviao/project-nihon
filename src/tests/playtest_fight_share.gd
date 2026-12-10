extends RefCounted
## Phase 312 — the playtest `fight` step's HP-share check: the share the wire carries falls with the fight and reads 0
## at the end. Kept beside the bot, which is at its line cap.

## Reads `iid`'s HP share (after the step's hits), then lands the last blow on a nearly dead target. Returns
## `{ ok, first, last }`: `ok` when the share fell below 1 and ended at 0.
static func fall_to_zero(bot: Node, iid: String) -> Dictionary:
	var battle: Node = bot._root._battle
	var first: float = battle.hp_share(iid)
	battle.set_hp(iid, 1.0)   # a setter, not a poke at the record
	var rounds := 0
	while rounds < 6 and battle.hp_share(iid) > 0.0:
		GameBus.admin_healed.emit()
		GameBus.combat_round_requested.emit("player", iid)
		rounds += 1
		await bot._until(func(): return false, 0.7)
	var last: float = battle.hp_share(iid)
	return { "ok": first >= 0.0 and first < 1.0 and last == 0.0, "first": first, "last": last }
