extends RefCounted
## What the host accepts of a peer's own movement reports (moved out of `net_packets.gd` in Phase 385). A client
## simulates its body, so every report is a claim: travel is held to the peer's speed cap, a jump stands only at a place
## the host knows, the first report is judged from where the join put the body, and height from the host's own ground.
## A climb is refused at once; a body that stays above that without coming down is put back on the ground.

const TerrainSlice := preload("res://src/terrain/terrain_slice.gd")
const WorldPos := preload("res://src/terrain/world_pos.gd")

## peer_id -> { budget: metres of travel earned and unspent, msec: last report, pulled: last pull-back }.
var speed_ledger: Dictionary = {}
const SPEED_BUDGET_SECONDS := 1.0
## A jump past this is a long relocation. Long and short ones are timed apart, so a lag catch-up beside home does not
## use up the respawn that follows it.
const LONG_RELOCATE_M := 32.0
## One accepted relocation of each length per peer per this long: a client cannot string 'respawns' together.
const RELOCATE_MIN_MSEC := 10000
## How far from a known place an arrival may be: a respawn beside a blocked bed takes the nearest free cell.
const PLACE_SLACK_M := 8.0
var _relocated_msec: Dictionary = {}
var _nudged_msec: Dictionary = {}
## Phase 385 — `(peer_id) -> Array of scene Vector3 (chunk-zero frame)`: where `peer` may appear with no host teleport
## behind it. A client resolves its own death, so that is its bed and its spawn. Empty while it is mounted or carrying.
## Every other move (waystones, `/tp`, knock-backs) is the host's own teleport and arrives through `note_teleport`.
var places_of: Callable = Callable()
## peer -> { pos, msec }: where the join snapshot put the peer. Its first report is judged as travel from there.
var joined_at: Dictionary = {}
## peer -> true from a join until its next report: the join position, not an earlier character's report, is where it is.
var _rejoined: Dictionary = {}
## Phase 385 — `(peer_id, pos) -> float`: the highest a body may stand at `pos` (the host's ground or water there, plus
## a jump and whatever it stands on), INF when nothing bounds it (`/fly`). Unset: height is not judged.
var height_limit: Callable = Callable()
## peer -> the highest y its reports may carry now. It only follows the body down, and rises only to the ground's own
## limit, so a fall keeps its height and a climb through the air does not. The ground is read only when a report passes it.
var _ceiling: Dictionary = {}
## The stress recorder's host only (a debug build's): its bots report points of a pattern, not a body, so any place is a
## known one and height is not judged. The speed cap still is.
var load_test: bool = false
const RISE_M := 8.0   ## the slack over the ground, and over the body's own last height
## A join gets only wire rounding over the saved height: more would be gained again by every reconnect.
const JOIN_SLACK_M := 0.01
## `(peer_id)`: a jump to one of `places_of` was accepted; the owner spends whatever allowed it.
var place_used: Callable = Callable()
## `(peer_id) -> bool`: a death the host resolved still owes this peer its respawn jump. `place_used` spends it, so one
## owed inside `RELOCATE_MIN_MSEC` of the last jump is a new death's, and does not wait for the old one's pause (#1018).
var respawn_owed: Callable = Callable()
## `(peer_id, pos)`: a report within the travel budget stood; the owner lapses a respawn jump the body did not need.
var walked: Callable = Callable()
## Gravity is simulated by the client, so the host checks its effect: a body above `height_limit` must be at least
## `HANG_DROP_M` lower each `HANG_MSEC`. A real fall drops far more; a hover or a level walk through the air does not.
const HANG_MSEC := 3000
const HANG_DROP_M := 3.0
## peer -> { msec, y, aloft }: the last gravity sample (the ground is read once per `HANG_MSEC`). One carried over a
## reconnect holds `aged` instead of `msec` until the first report: how old it was when the player left.
var _hang: Dictionary = {}
## player id -> { y, aged }: the sample of a player who left in the air, so that reconnecting every few seconds is no
## way to hang there (#1018). The oldest goes when there are more than `MAX_LEFT_ALOFT`.
var _left_aloft: Dictionary = {}
const MAX_LEFT_ALOFT := 256

## #474 — a report that arrives after a lag stall may cover the stall's travel, up to this many seconds of it,
## so a legit carrier is not pulled back by its catch-up report. Average speed stays capped.
const SPEED_STALL_SECONDS := 3.0
const SPEED_PULLBACK_MIN_MS := 250
## Phase 235 — peer -> { pos: scene Vector3 (chunk-zero frame), msec, pullback }: where the host last teleported the
## peer, for the ledger. Kept for TELEPORT_ARRIVAL_GRACE_MSEC, longer than the slice's `TELEPORT_PENDING_MSEC`: a client
## may build the ground it lands on for several seconds before its first report from there, and that arrival is still
## not travel. Only a report within `TELEPORT_ARRIVED_M` of the host's own target is let through.
var teleport_arrivals: Dictionary = {}
const TELEPORT_ARRIVAL_GRACE_MSEC := 15000

## Phase 235 — the host teleported `peer` to `position` ({chunk, local}); `pullback` marks the ledger's own pull-back.
func note_teleport(peer: int, position: Dictionary, pullback: bool = false) -> void:
	teleport_arrivals[peer] = { "pos": WorldPos.to_scene(position, Vector2i.ZERO), "msec": Time.get_ticks_msec(),
		"pullback": pullback }

## The join snapshot put `peer` at `pos` (scene, chunk-zero frame).
## A repeated join of a peer that has reported since its first one (the handshake is re-answered) changes nothing: it
## would restart the gravity check and offer the stored position, which is behind the body, as an arrival.
func note_joined(peer: int, pos: Vector3, player_id: String = "") -> void:
	if joined_at.has(peer) and not _rejoined.has(peer):
		return
	joined_at[peer] = { "pos": pos, "msec": Time.get_ticks_msec() }
	_rejoined[peer] = true
	speed_ledger.erase(peer)
	_ceiling.erase(peer)
	_hang.erase(peer)
	if _left_aloft.has(player_id):
		_hang[peer] = { "y": float(_left_aloft[player_id]["y"]), "aged": int(_left_aloft[player_id]["aged"]), "aloft": true }
		_left_aloft.erase(player_id)
	teleport_arrivals[peer] = { "pos": pos, "msec": Time.get_ticks_msec(), "pullback": false, "slack": JOIN_SLACK_M }   # the first report from it is an arrival

## The connection is gone. `player_id` is whose it was: a gravity sample taken in the air waits for that player.
func forget(peer: int, player_id: String = "") -> void:
	var mark: Dictionary = _hang.get(peer, {})
	if player_id != "" and bool(mark.get("aloft", false)):
		_left_aloft.erase(player_id)   # to the end of the insertion order
		_left_aloft[player_id] = { "y": float(mark["y"]), "aged": mini(HANG_MSEC, _age(mark)) }
		if _left_aloft.size() > MAX_LEFT_ALOFT:
			_left_aloft.erase(_left_aloft.keys()[0])
	for d: Dictionary in [speed_ledger, _relocated_msec, teleport_arrivals, joined_at, _ceiling, _pulled_msec, _rejoined, _nudged_msec, _hang]:
		d.erase(peer)

## The position the host accepts for `peer` instead of its report at `pos`, or null when the report stands. A refused
## report pulls the peer back with a teleport, at most once per SPEED_PULLBACK_MIN_MS.
func judge(sl: Node, peer: int, pos: Vector3) -> Variant:
	var had: Variant = _last_place(sl, peer)
	var capped: Variant = _clamp_to_speed_cap(sl, peer, pos)
	if _rejoined.has(peer):
		# The join position is an arrival for the first report only: kept, it was one unbudgeted jump back (#1018).
		if bool((teleport_arrivals.get(peer, {}) as Dictionary).has("slack")):
			teleport_arrivals.erase(peer)
		_rejoined.erase(peer)
	if capped != null:
		# The height is a claim of its own: a report that is too fast must not carry a forged one through.
		var held: Vector3 = capped
		if _too_high(peer, held):
			held.y = (had as Vector3).y
		held = _grounded(peer, held)
		_pull_back(sl, peer, held)
		return held
	if _too_high(peer, pos):
		# The whole report is refused: a forged height is no evidence of where the body is.
		var back: Vector3 = had if had != null else Vector3(pos.x, float(_ceiling[peer]), pos.z)
		_pull_back(sl, peer, back)
		return back
	var down := _grounded(peer, pos)
	if down != pos:
		_pull_back(sl, peer, down)
		return down
	return null

## Where the host last had `peer`: its last report, else where the join put it, else null.
func _last_place(sl: Node, peer: int) -> Variant:
	if sl.has_last_known_state(peer) and not _rejoined.has(peer):
		return sl.get_last_known_state(peer)
	if load_test:
		return null
	return joined_at[peer]["pos"] if joined_at.has(peer) else null

func _too_high(peer: int, pos: Vector3) -> bool:
	if load_test or not height_limit.is_valid():
		return false
	if not _ceiling.has(peer) and joined_at.has(peer):
		_ceiling[peer] = float(joined_at[peer]["pos"].y) + JOIN_SLACK_M   # a player who left in mid-air comes back there
	if pos.y > float(_ceiling.get(peer, -INF)):
		var limit := float(height_limit.call(peer, pos))
		if pos.y > limit:
			_ceiling[peer] = maxf(limit, float(_ceiling.get(peer, limit)))
			return true
		_ceiling[peer] = limit
	_ceiling[peer] = minf(float(_ceiling[peer]), pos.y + RISE_M)
	return false

## `pos`, or the ground under it when the body has hung in the air over a whole sample.
func _grounded(peer: int, pos: Vector3) -> Vector3:
	if load_test or not height_limit.is_valid():
		return pos
	var now := Time.get_ticks_msec()
	var mark: Dictionary = _hang.get(peer, {})
	if mark.has("aged"):   # carried over a reconnect: the time away does not count, the body was nowhere
		mark = { "msec": now - int(mark["aged"]), "y": mark["y"], "aloft": mark["aloft"] }
		_hang[peer] = mark
	if not mark.is_empty() and now - int(mark["msec"]) < HANG_MSEC:
		return pos
	var limit := float(height_limit.call(peer, pos))
	var aloft := pos.y > limit
	_hang[peer] = { "msec": now, "y": pos.y, "aloft": aloft }
	if not aloft or not bool(mark.get("aloft", false)) or float(mark["y"]) - pos.y >= HANG_DROP_M:
		return pos
	_ceiling[peer] = limit
	return Vector3(pos.x, limit - RISE_M, pos.z)

## How old a gravity sample is (ms).
static func _age(mark: Dictionary) -> int:
	return int(mark["aged"]) if mark.has("aged") else Time.get_ticks_msec() - int(mark["msec"])

## Teleport `peer` to the place the host accepts, at most once per SPEED_PULLBACK_MIN_MS.
func _pull_back(sl: Node, peer: int, accepted: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if now - int(_pulled_msec.get(peer, -SPEED_PULLBACK_MIN_MS)) < SPEED_PULLBACK_MIN_MS:
		return
	_pulled_msec[peer] = now
	var back: Dictionary = sl.WorldPos.from_world(accepted.x, accepted.y, accepted.z)
	if sl.send_teleport(peer, back):
		# Phase 235 — the pull-back's own arrival is not a fresh start: the ledger keeps judging it.
		note_teleport(peer, back, true)
var _pulled_msec: Dictionary = {}

## The place `peer` may appear at by itself that `pos` is at, else null.
func _known_place(peer: int, pos: Vector3) -> Variant:
	if load_test:
		return pos
	if not places_of.is_valid():
		return null
	for place: Vector3 in places_of.call(peer):
		if Vector2(pos.x - place.x, pos.z - place.z).length() <= PLACE_SLACK_M:
			return place
	return null

## Issue #426 — the position the host accepts for `peer` when its report outruns `peer_speed_cap`, or null when the
## report stands (no cap, first report, within the earned travel budget, or an arrival at a known place). The caller
## pulls the peer back. Horizontal travel only.
func _clamp_to_speed_cap(sl: Node, peer: int, pos: Vector3) -> Variant:
	var last: Variant = _last_place(sl, peer)
	if not sl.peer_speed_cap.is_valid() or last == null:
		speed_ledger.erase(peer)
		return null
	var cap: float = float(sl.peer_speed_cap.call(peer))
	if cap <= 0.0:
		speed_ledger.erase(peer)
		return null
	var now := Time.get_ticks_msec()
	# Phase 235 — a report that has arrived at the spot the host itself just teleported the peer to (a waystone, a
	# respawn, an admin move) is not travel: the ledger starts again from it. Reports still in flight from before the
	# teleport, or anywhere else, are judged as usual (so a pull-back's own teleport never lets a cheat through).
	var pending: Variant = teleport_arrivals.get(peer, null)
	if pending is Dictionary and now - int(pending["msec"]) > TELEPORT_ARRIVAL_GRACE_MSEC:
		teleport_arrivals.erase(peer)
	elif pending is Dictionary and not bool(pending["pullback"]):
		var target: Vector3 = pending["pos"]
		if Vector2(pos.x - target.x, pos.z - target.z).length() <= sl.TELEPORT_ARRIVED_M:
			teleport_arrivals.erase(peer)
			speed_ledger.erase(peer)
			if not pending.has("slack"):   # a join is no new place: the sample the player left with goes on
				_hang.erase(peer)
			_ceiling[peer] = target.y + float(pending.get("slack", RISE_M))   # the height of the old place does not come along
			return null
	var max_budget: float = cap * SPEED_BUDGET_SECONDS
	var led: Dictionary = speed_ledger.get(peer, { "budget": max_budget, "msec": int(joined_at[peer]["msec"]) if _rejoined.has(peer) or not sl.has_last_known_state(peer) else now })
	var elapsed := float(now - int(led["msec"])) / 1000.0
	var limit := maxf(max_budget, cap * minf(elapsed, SPEED_STALL_SECONDS))
	var budget := minf(float(led["budget"]) + cap * elapsed, limit)
	led["msec"] = now
	var from: Vector3 = fold_nearest(last, pos)
	var gap := Vector2(pos.x - from.x, pos.z - from.z)
	if gap.length() <= budget:
		led["budget"] = budget - gap.length()
		speed_ledger[peer] = led
		if walked.is_valid():
			walked.call(peer, pos)
		return null
	# Past the budget it is no walk (a respawn may be a few metres past it): it stands on a place the host knows.
	var clock: Dictionary = _relocated_msec if gap.length() > LONG_RELOCATE_M else _nudged_msec
	if now - int(clock.get(peer, -RELOCATE_MIN_MSEC)) >= RELOCATE_MIN_MSEC or (respawn_owed.is_valid() and bool(respawn_owed.call(peer))):
		var place: Variant = _known_place(peer, pos)
		if place != null:
			clock[peer] = now
			if place_used.is_valid():
				place_used.call(peer)
			teleport_arrivals.erase(peer)   # a death push's landing, never reported by the dead body, is no way back
			speed_ledger.erase(peer)
			_hang.erase(peer)
			_ceiling[peer] = (place as Vector3).y + RISE_M   # the height of the old place does not come along
			return null
	led["budget"] = 0.0
	var accepted := Vector3(from.x + gap.x / gap.length() * budget, pos.y, from.z + gap.y / gap.length() * budget)
	speed_ledger[peer] = led
	return accepted

## Phase 235 — `from` as the body a client that folded (`PeerWiring.fold_local_player`: the antimeridian lap or a
## pole) has it: of `from` and its folded twins, the one nearest `pos`. A fold moves the body to the same ground
## under another name, so travel through it is measured, not the lap.
static func fold_nearest(from: Vector3, pos: Vector3) -> Vector3:
	var best := from
	var best_d := Vector2(pos.x - from.x, pos.z - from.z).length()
	var lap := Vector3(float(TerrainSlice.circumference_chunks()) * TerrainSlice.CHUNK_METERS, 0.0, 0.0)
	for twin: Vector3 in [from + lap, from - lap, TerrainSlice.fold_world_vec_like(from, true, 1),
			TerrainSlice.fold_world_vec_like(from, true, -1)]:
		var d := Vector2(pos.x - twin.x, pos.z - twin.z).length()
		if d < best_d:
			best = twin
			best_d = d
	return best
