extends "res://src/core/wiring.gd"
## Phase 342 — exploring, sailing, trading and leading grow their skills. The host reads all of it from its own state:
## where a body stands (the reports `MotionGuard` accepted), how far its simulation moved a boat, a trade or a sale it
## settled, a proposal it ratified, a clan join it resolved. A client sends nothing for this and is told only its XP.
## What was already paid is in the character's record (`Deeds`).

const Deeds := preload("res://src/character/deeds.gd")
const WorkSkills := preload("res://src/character/work_skills.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")
const PlayerRegistry := preload("res://src/persistence/player_registry.gd")

const SAMPLE_SECONDS := 0.5
## Farther than this between two samples is no travel: an admin flying at top speed (270 m/s) stays under it.
const JUMP_M := 256.0

var _since_sample := 0.0
## player_id -> { cell, x, z, jumps }: where the last sample had the body, and its peer's `MotionGuard.jumps` then.
var _seen: Dictionary = {}

func _connect_all() -> void:
	if root._is_client:
		return
	connect_bus(GameBus.trade_completed, _on_trade_completed)
	connect_bus(GameBus.market_sold, _on_market_sold)
	connect_bus(GameBus.proposal_ratified, _on_proposal_ratified)
	connect_bus(GameBus.clan_recruited, _on_clan_recruited)
	connect_bus(GameBus.vehicle_driven, _on_vehicle_driven)
	connect_bus(GameBus.player_left, forget)
	# This machine's own body moves without a report: its jumps are these two.
	connect_bus(GameBus.player_teleport, func(_pos: Dictionary) -> void: forget(_local_id()))
	connect_bus(GameBus.player_respawned, func(_pos: Vector3) -> void: forget(_local_id()))

func tick(delta: float) -> void:
	if root._is_client or root._registry == null:
		return
	_since_sample += delta
	if _since_sample < SAMPLE_SECONDS:
		return
	_since_sample = 0.0
	for pid: String in root._registry.get_online_player_ids():
		sample(pid, _position_of(pid), _jumps_of(pid))

## The next sample of `player_id` starts afresh: the cell it is then in was not travelled into.
func forget(player_id: String) -> void:
	_seen.erase(player_id)

# ── exploring ────────────────────────────────────────────────────────────

## Note that `player_id`'s body is at `pos` ({chunk, local}), after `jumps` jumps the host accepted for it. Pays when it
## travelled into a cell it was never paid for.
func sample(player_id: String, pos: Dictionary, jumps: int = 0) -> void:
	if pos.is_empty():
		return
	var limits := WorkSkills.limits("discover")
	if limits.is_empty():
		return
	var at := PlayerRegistry.canonical_world_pos(pos)
	var x: float = at["chunk"].x * WorldPos.CHUNK_METERS + float(at["local"].x)
	var z: float = at["chunk"].y * WorldPos.CHUNK_METERS + float(at["local"].z)
	var size := float(limits["cellMetres"])
	var cell := "%d,%d" % [floori(x / size), floori(z / size)]
	var was: Dictionary = _seen.get(player_id, {})
	_seen[player_id] = { "cell": cell, "x": x, "z": z, "jumps": jumps }
	if was.is_empty() or str(was["cell"]) == cell or int(was["jumps"]) != jumps \
			or absf(x - float(was["x"])) + absf(z - float(was["z"])) > JUMP_M:
		return
	if Deeds.discover(_deeds(player_id), cell, limits):
		WorkSkills.grant(root._registry, player_id, WorkSkills.row("discover"))

func _position_of(player_id: String) -> Dictionary:
	if player_id == _local_id():
		return root._player.get_world_pos() if root._player != null and not root._is_server else {}
	var peer: int = root._registry.get_peer_id(player_id)
	return root._networking.get_last_known_exact(peer) if peer != 0 and root._networking != null else {}

func _jumps_of(player_id: String) -> int:
	if player_id == _local_id() or root._networking == null:
		return 0
	return int(root._networking._m2.motion.jumps.get(root._registry.get_peer_id(player_id), 0))

# ── sailing ──────────────────────────────────────────────────────────────

func _on_vehicle_driven(player_id: String, metres: float) -> void:
	if root._registry == null or not root._registry.has_player(player_id):
		return
	var km := Deeds.voyage(_deeds(player_id), metres, floori(_days()), WorkSkills.limits("voyage"))
	if km > 0:
		WorkSkills.grant(root._registry, player_id, WorkSkills.row("voyage"), km)

# ── trading ──────────────────────────────────────────────────────────────

func _on_trade_completed(record: Dictionary) -> void:
	var parties: Array = record.get("parties", [])
	if parties.size() == 2 and _moved_goods(record):
		_pay_trade(_id_of(str(parties[0])), _id_of(str(parties[1])))
		_pay_trade(_id_of(str(parties[1])), _id_of(str(parties[0])))

## Two empty offers complete too: a trade that moved nothing is no trade to learn from.
static func _moved_goods(record: Dictionary) -> bool:
	var offers: Dictionary = record.get("offers", {})
	return offers.values().any(func(o: Variant) -> bool: return o is Dictionary and not (o as Dictionary).get("give", {}).is_empty())

func _on_market_sold(seller: String, buyer: String) -> void:
	_pay_trade(_id_of(seller), _id_of(buyer))

func _pay_trade(player_id: String, partner: String) -> void:
	if partner == "" or same_player(player_id, partner):
		return
	_with_record(player_id, func() -> void:
		if Deeds.trade(_deeds(player_id), _account_of(partner), floori(_days()), WorkSkills.limits("trade")):
			WorkSkills.grant(root._registry, player_id, WorkSkills.row("trade")))

# ── leading ──────────────────────────────────────────────────────────────

func _on_proposal_ratified(proposal_id: String, _title: String) -> void:
	if root._proposal != null:
		_pay_lead(_id_of(str(root._proposal.get_proposal(proposal_id).get("author", ""))), "")

## The clan remembers its recruits too, so another officer inviting one back is paid nothing within the window.
func _on_clan_recruited(clan_id: String, recruit: String, inviter: String) -> void:
	if same_player(inviter, recruit):
		return
	var account := _account_of(recruit)
	var window := int(WorkSkills.limits("lead").get("repeatDays", 1))
	if root._clans == null or root._clans.note_recruit(clan_id, account, floori(_days()), window):
		_pay_lead(inviter, account)

func _pay_lead(player_id: String, recruit: String) -> void:
	_with_record(player_id, func() -> void:
		if Deeds.lead(_deeds(player_id), recruit, floori(_days()), WorkSkills.limits("lead")):
			WorkSkills.grant(root._registry, player_id, WorkSkills.row("lead")))

# ── records ──────────────────────────────────────────────────────────────

## Whether two characters belong to one player: the same account, or accounts bound to the same key.
func same_player(a: String, b: String) -> bool:
	var of_a := _account_of(a)
	var of_b := _account_of(b)
	var key: String = root._registry.roster.key_of(of_a)
	return of_a == of_b or (key != "" and key == root._registry.roster.key_of(of_b))

func _account_of(player_id: String) -> String:
	return root._registry.accounts.account_of(player_id)

## Run `pay` with `player_id`'s record in memory. A seller, an author or an inviter may be away: their record is read
## from disk, paid, written back and let go. A party with no record (a merchant) is not paid.
func _with_record(player_id: String, pay: Callable) -> void:
	var reg := root._registry
	if player_id == "" or reg == null:
		return
	if reg.is_online(player_id):
		pay.call()
		return
	if reg.has_player(player_id):
		return   # on its way out: its record was just written and is about to be dropped
	reg._ensure_record_loaded(player_id)
	if not reg.has_player(player_id):
		return
	pay.call()
	if root._persistence != null:
		root._persistence.save_player(player_id, reg.get_player_data(player_id))
	reg.evict_player(player_id)

func _deeds(player_id: String) -> Dictionary:
	return root._registry.ensure_player(player_id).get_or_add("deeds", {})

func _id_of(party: String) -> String:
	return _local_id() if party == "player" else party

func _local_id() -> String:
	return str(root._registry.local_player_id) if root._registry != null else ""

func _days() -> float:
	return root._clock.time_days if root._clock != null else 0.0
