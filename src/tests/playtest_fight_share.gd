extends RefCounted
## Phase 312 — the playtest `fight` step's HP-share check: the share the wire carries falls with the fight and reads 0
## at the end. Kept beside the bot, which is at its line cap.

## Lands blows on `iid` from a full-ish HP until its share reaches 0. Reads the share after the first hit (`first`),
## then after the last (`last`). Returns `{ ok, first, last }`: `ok` when the first hit left the share below 1 and the
## fight ended at 0.
static func fall_to_zero(bot: Node, iid: String) -> Dictionary:
	var battle: Node = bot._root._battle
	battle.set_hp(iid, 1.0)
	var rounds := 0
	var first := -1.0
	while rounds < 6 and (rounds == 0 or battle.hp_share(iid) > 0.0):
		GameBus.admin_healed.emit()
		GameBus.combat_round_requested.emit("player", iid)
		rounds += 1
		await bot._until(func(): return false, 0.7)
		if rounds == 1:
			first = battle.hp_share(iid)
	var last: float = battle.hp_share(iid)
	return { "ok": first >= 0.0 and first < 1.0 and last == 0.0, "first": first, "last": last }
