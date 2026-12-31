extends Node
## Trade slice — player-to-player trade sessions (Phase 24). Grounds the
## `EconomyIsPlayerDriven` constitution principle: two parties propose and
## counter-offer items, and a trade resolves only when both accept.
##
## A trade is a two-party session. Each party proposes what they give and what
## they want; either side may counter-offer; the exchange commits when both
## accept. The local player's Trade skill tier applies a broker fee to the
## goods they receive — higher Trade lowers the fee — making the social skill
## tree visibly affect a trade. (Diplomacy is scoped to NPC factions in the
## fabric and does not affect player-to-player trade.)
##
## Plug contract (GameBus signals emitted):
##   OUT : trade_completed(trade)   — the resolved trade record
##         trade_synced(data)       — authoritative full state (host)
##         inventory_synced(owner_id, contents, durabilities) — a remote party's pack after its trade (Phase 395)
##         trade_start_intent / trade_propose_intent / trade_accept_intent /
##         trade_reject_intent      — client intent
##   IN  : trade_start_intent / trade_propose_intent / trade_accept_intent /
##         trade_reject_intent      (host applies)
##         trade_synced(data)       — apply authoritative state (client)
##
## Public API:
##   start_trade(a, b)              -> String     (trade id)
##   propose(trade_id, party, give, want) -> Dictionary
##   counter_offer(trade_id, party, give, want) -> Dictionary
##   accept(trade_id, party)        -> Dictionary (auto-resolves when both accept)
##   reject(trade_id, party)        -> Dictionary
##   resolve(trade_id)              -> Dictionary (force-resolve both accepted)
##   get_trade(trade_id)            -> Dictionary
##   set_skill / get_skill / get_skills
##   set_party_inventory(party, inventory)  — override a party's inventory (tests)

## Local player party id.
const PARTY_PLAYER := "player"

## Preload the inventory slice so the exchange can use its static `transfer`.
const InventorySlice := preload("res://src/inventory/inventory_slice.gd")

## Trade tier → fraction of received goods withheld as a broker fee (fallback,
## mirroring the fabric TradeSystem.brokerFee default). Higher Trade lowers the
## fee; a master trades tax-free. Overridden from GameData in _ready().
const DEFAULT_BROKER_FEE: Dictionary = {
	"novice": 0.10,
	"apprentice": 0.08,
	"journeyman": 0.05,
	"expert": 0.02,
	"master": 0.0,
}

## Social skill whose tier drives the broker fee (fabric TradeSystem.feeSkill).
var _fee_skill: String = "Trade"

## Broker-fee table loaded from the fabric (TradeSystem.brokerFee); defaults to
## DEFAULT_BROKER_FEE until _ready() loads the authoritative values.
var _broker_fee: Dictionary = DEFAULT_BROKER_FEE.duplicate()

## Local player inventory (set by game_root). Default party inventory.
var inventory_slice: Node = null

## Host authority (Phase 18). The host resolves trades and broadcasts
## `trade_completed`; a client forwards intents to the host and applies
## `trade_synced` broadcasts (full remote-session negotiation is deferred — see
## ROADMAP).
var is_authoritative: bool = true

## Runtime player skill tiers: skill key → tier name, seeded novice.
var _skill_tiers: Dictionary = {}

## Party id → inventory node override (used by tests to model both sides).
var _party_inventory: Dictionary = {}

## Phase 331 — a trade starts as a REQUEST (state "request"): pending host state between two players that holds
## nobody's movement. It expires after REQUEST_TTL seconds (removed) and is declined when the parties drift past
## REQUEST_RANGE metres. Accepting by the target opens the trade (state "pending") and holds both bodies.
const RequestRules := preload("res://src/social/request_rules.gd")
const REQUEST_TTL := RequestRules.REQUEST_TTL
const REQUEST_RANGE := RequestRules.REQUEST_RANGE
const STATE_REQUEST := "request"
## A client names no counterparty id it cannot know: this token asks the host for the nearest other player.
const NEAREST := "@nearest"

## Clock in seconds (tests replace it).
var now_fn: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## party id -> Vector3 or null (set by game_root). Unset skips the range check; a null position refuses (#887).
var position_of: Callable = Callable()
## Phase 330 — peer id -> party id ("player" for the host body), "" when unknown.
var party_of_peer: Callable = Callable()
## Phase 330 — the friend-request slice rides on this one (a child), so the player menu's two actions share one binding.
var friends: Node = preload("res://src/social/friend_slice.gd").new()
## The local body: its `trade_hold` is assigned ONLY from here (Phase 331).
var player_slice: Node = null
var _registry: Node = null

var _merchant_stock: Dictionary = {}

## Active trades keyed by trade id.
var _trades: Dictionary = {}
## Phase 390 — trades that ended (trade id -> record), only for a window still showing one: the last FINISHED_KEPT, never
## saved, and sent once, with the sync that ends them.
const FINISHED_KEPT := 32
const FINISHED_STATES := ["completed", "rejected"]
var _finished: Dictionary = {}
## The records that ended since the last sync.
var _just_finished: Dictionary = {}

## Phase 382 — bounds of one side of an offer (a client's offer is stored and broadcast by the host).
const MAX_OFFER_ITEMS := 256
const MAX_QUANTITY := 1000000
const MAX_ITEM_ID_LENGTH := 64
var _next_id: int = 0

func _ready() -> void:
	add_child(friends)
	for skill_key in GameData.SKILLS:
		_skill_tiers[skill_key] = "novice"
	_load_trade_config()
	GameBus.trade_start_intent.connect(_on_start_intent)
	GameBus.trade_propose_intent.connect(_on_propose_intent)
	GameBus.trade_accept_intent.connect(_on_accept_intent)
	GameBus.trade_reject_intent.connect(_on_reject_intent)
	GameBus.trade_synced.connect(_on_trade_synced)
	set_process(true)

func _process(_delta: float) -> void:
	if is_authoritative:
		expire_requests()

## Load the broker-fee table and fee skill from the fabric TradeSystem entity so
## balance numbers stay fabric-first (single source of truth in GameData).
func _load_trade_config() -> void:
	var res: Resource = GameData.WORLD_SYSTEMS.get("TradeSystem", null)
	if res == null:
		return
	var fee: Variant = res.get("brokerFee")
	if fee is Dictionary and not fee.is_empty():
		_broker_fee = (fee as Dictionary).duplicate()
	var skill: String = str(res.get("feeSkill"))
	if skill != "":
		_fee_skill = skill

func set_skill(skill: String, tier: String) -> void:
	_skill_tiers[skill] = tier

func get_skill(skill: String) -> String:
	return str(_skill_tiers.get(skill, "novice"))

func get_skills() -> Dictionary:
	return _skill_tiers.duplicate()

## Override the inventory for a party (tests model both trade sides).
func set_party_inventory(party: String, inv: Node) -> void:
	_party_inventory[party] = inv

## Forget a party's inventory binding — see MarketSlice.clear_party_inventory:
## a freed node is not null, so a stale binding has to be removed when the
## registry frees a disconnected player's inventory.
func clear_party_inventory(party: String) -> void:
	_party_inventory.erase(party)

func _inventory_for(party: String) -> Node:
	if _party_inventory.has(party):
		var bound: Variant = _party_inventory[party]
		if is_instance_valid(bound):
			return bound
		_party_inventory.erase(party)
	if party == "player":
		return inventory_slice
	return null

## Open a trade between two parties; returns the trade id. On a client this
## forwards a start intent and returns "" (the host assigns the id).
func start_trade(party_a: String, party_b: String) -> String:
	if not is_authoritative:
		GameBus.trade_start_intent.emit(party_a, party_b)
		return ""
	if party_b == "merchant":
		# Phase 390: a new offer from the merchant replaces the one left open, so pressing Start again adds nothing.
		for old in _trades.keys():
			if _trades[old]["parties"] == [party_a, party_b]:
				_finish(_trades[old], "rejected")
	var id := "trade_%d" % _next_id
	_next_id += 1
	_trades[id] = {
		"id": id,
		"parties": [party_a, party_b],
		"offers": {},
		"accepted": {},
		"state": "pending",
	}
	_emit_synced()
	return id

## Set (or replace) a party's offer: what they give and what they want. On a
## client this forwards a propose intent and returns a "forwarded" marker.
func propose(trade_id: String, party: String, give: Dictionary, want: Dictionary) -> Dictionary:
	if not is_authoritative:
		GameBus.trade_propose_intent.emit(trade_id, party, give, want)
		return { "trade_id": trade_id, "success": false, "reason": "forwarded", "state": "pending" }
	var t: Dictionary = _record(trade_id)
	if t.is_empty():
		return _fail(trade_id, "unknown_trade")
	if not _is_party(t, party):
		return _fail(trade_id, "unknown_party")
	if str(t.get("state", "")) == STATE_REQUEST:
		return _fail(trade_id, "trade.refused.not_open")   # nothing is offered before the invited side accepts
	return _set_offer(t, party, give, want)

## Replace an existing offer (a party may only counter-offer after proposing).
## On a client this forwards a propose intent and returns a "forwarded" marker.
func counter_offer(trade_id: String, party: String, give: Dictionary, want: Dictionary) -> Dictionary:
	if not is_authoritative:
		GameBus.trade_propose_intent.emit(trade_id, party, give, want)
		return { "trade_id": trade_id, "success": false, "reason": "forwarded", "state": "pending" }
	var t: Dictionary = _record(trade_id)
	if t.is_empty():
		return _fail(trade_id, "unknown_trade")
	if not _is_party(t, party):
		return _fail(trade_id, "unknown_party")
	if str(t.get("state", "")) == STATE_REQUEST:
		return _fail(trade_id, "trade.refused.not_open")
	if not t["offers"].has(party):
		return _fail(trade_id, "no_offer")
	return _set_offer(t, party, give, want)

## Phase 382 — the one place an offer is written. Quantities that are not positive integers refuse the whole offer
## (a negative one would add items to the giver), and an offer whose terms changed clears both sides' accepts: nobody
## is held to terms they did not see. The same offer again is no change, and neither is a first offer of nothing, so
## two players who each propose-then-accept once finish.
func _set_offer(t: Dictionary, party: String, give: Dictionary, want: Dictionary) -> Dictionary:
	var id := str(t["id"])
	if str(t.get("state", "")) != "pending":
		return _fail(id, str(t.get("state", "")))
	var g: Variant = clean_counts(give)
	var w: Variant = clean_counts(want)
	if g == null or w == null:
		return _fail(id, "trade.refused.quantity")
	if not _all_known((g as Dictionary).keys() + (w as Dictionary).keys()):
		return _fail(id, "trade.refused.unknown_item")
	var offer := { "give": g, "want": w }
	var changed: bool = t["offers"].get(party, { "give": {}, "want": {} }) != offer
	t["offers"][party] = offer
	if changed:
		# Whoever had accepted the old terms is told their accept no longer holds (#1015).
		_tell_parties((t["accepted"] as Dictionary).keys().filter(func(p: Variant) -> bool: return str(p) != party), "trade.refused.changed")
		t["accepted"] = {}
		if not t.has("revs"):
			t["revs"] = {}   # a trade saved before Phase 382
		t["revs"][party] = int(t["revs"].get(party, 0)) + 1
	_emit_synced()
	return _state(id)

## True when every id names an item a pack can hold (the partner's window draws them).
func _all_known(ids: Array) -> bool:
	if inventory_slice == null or not inventory_slice.has_method("is_known_item"):
		return true
	return ids.all(func(i: Variant) -> bool: return inventory_slice.is_known_item(str(i)))

## Phase 382 — an offer map as { item_id: int }, or null when it is not one: every key a short non-empty string, every
## quantity a whole number from 1 to MAX_QUANTITY (JSON carries whole numbers as floats), at most MAX_OFFER_ITEMS kinds.
static func clean_counts(counts: Dictionary) -> Variant:
	if counts.size() > MAX_OFFER_ITEMS:
		return null
	var out := {}
	for k in counts:
		var q: Variant = counts[k]
		if not (k is String or k is StringName) or str(k) == "" or str(k).length() > MAX_ITEM_ID_LENGTH:
			return null
		if not (q is int or q is float) or not (float(q) >= 1.0 and float(q) <= float(MAX_QUANTITY)) or float(q) != floorf(float(q)):
			return null
		out[str(k)] = int(q)
	return out

## Phase 382 — how many times the partner's offer has changed, as this machine knows it. An accept carries it, so the
## host can refuse one sent before the partner swapped the offer.
func partner_rev(trade_id: String, party: String) -> int:
	var t: Dictionary = _record(trade_id)
	var revs: Dictionary = t.get("revs", {})
	for p in t.get("parties", []):
		if str(p) != party:
			return int(revs.get(p, 0))
	return 0

## Mark a party as accepting; the trade resolves the moment both accept. On a
## client this forwards an accept intent and returns a "forwarded" marker.
func accept(trade_id: String, party: String) -> Dictionary:
	if not is_authoritative:
		GameBus.trade_accept_intent.emit(trade_id, party, partner_rev(trade_id, party))
		return { "trade_id": trade_id, "success": false, "reason": "forwarded", "state": "pending" }
	var t: Dictionary = _record(trade_id)
	if t.is_empty():
		return _fail(trade_id, "unknown_trade")
	if not _is_party(t, party):
		return _fail(trade_id, "unknown_party")
	if str(t.get("state", "")) == STATE_REQUEST:
		# Only the invited side opens the trade; the asker cannot accept their own request.
		if t["parties"][1] != party:
			return _fail(trade_id, "trade.refused.not_target")
		if in_trade(t["parties"][0]) or in_trade(party):
			return _fail(trade_id, "trade.refused.busy")
		t["state"] = "pending"
		_emit_synced()
		return _state(trade_id)
	if str(t.get("state", "")) in FINISHED_STATES:
		return resolve(trade_id)   # a late accept: reports how the trade ended, moves nothing
	if not t["offers"].has(party):
		return _fail(trade_id, "no_offer")
	t["accepted"][party] = true
	var r := _maybe_resolve(trade_id)
	var key := _exchange_refusal(str(r.get("reason", "")))
	if key != "":
		# Both pressed and nothing moved: both are told why, once. The accepts are dropped, so resending one
		# accept cannot repeat the line on the partner's screen.
		t["accepted"] = {}
		_emit_synced()
		_tell_parties(t["parties"], key)
	return r

## Reject a trade; the session is closed for both parties. `party` is validated
## against the trade's parties (a non-party cannot reject). On a client this
## forwards a reject intent.
func reject(trade_id: String, party: String) -> Dictionary:
	if not is_authoritative:
		GameBus.trade_reject_intent.emit(trade_id, party)
		return { "trade_id": trade_id, "success": false, "reason": "forwarded", "state": "pending" }
	var t: Dictionary = _record(trade_id)
	if t.is_empty():
		return _fail(trade_id, "unknown_trade")
	if not _is_party(t, party):
		return _fail(trade_id, "unknown_party")
	if str(t.get("state", "")) in FINISHED_STATES:
		return _fail(trade_id, str(t["state"]))
	if str(t.get("state", "")) == STATE_REQUEST:
		_trades.erase(trade_id)   # a declined request leaves no record: ask/decline loops must not grow the broadcast
	else:
		_finish(t, "rejected")
	_emit_synced()
	return { "trade_id": trade_id, "success": false, "reason": "rejected", "state": "rejected" }

## Phase 331 — ask `to` for a trade. Refused with a reason key when either side is already in a trade, the
## parties are the same, or they are out of range. Returns { success, reason, trade_id }.
func request_trade(from: String, to: String) -> Dictionary:
	if not is_authoritative:
		GameBus.trade_start_intent.emit(from, to)
		return { "trade_id": "", "success": false, "reason": "forwarded", "state": STATE_REQUEST }
	if to == NEAREST:
		to = nearest_to(from)
		if to == "":
			return { "trade_id": "", "success": false, "reason": "trade.refused.nobody", "state": "failed" }
	elif to.begins_with(RequestRules.PEER_PREFIX):   # Phase 330: the player menu names its target by peer; the host resolves it
		to = RequestRules.resolve_target(to, party_of_peer)
		if to == "":
			return { "trade_id": "", "success": false, "reason": "trade.refused.nobody", "state": "failed" }
	if from == to or from == "" or to == "":
		return { "trade_id": "", "success": false, "reason": "trade.refused.self", "state": "failed" }
	if in_trade(from) or in_trade(to) or _has_request_between(from, to):
		return { "trade_id": "", "success": false, "reason": "trade.refused.busy", "state": "failed" }
	if not _in_range(from, to):
		return { "trade_id": "", "success": false, "reason": "trade.refused.range", "state": "failed" }
	var id := "trade_%d" % _next_id
	_next_id += 1
	_trades[id] = {
		"id": id, "parties": [from, to], "offers": {}, "accepted": {},
		"state": STATE_REQUEST, "requested_at": float(now_fn.call()),
	}
	_emit_synced()
	return { "trade_id": id, "success": true, "reason": "", "state": STATE_REQUEST }

## True while `party` is in an OPEN trade with another player (a request holds nobody; the merchant NPC's offer is
## a local exchange that never holds a body or blocks requests).
func in_trade(party: String) -> bool:
	return not open_trade_for(party).is_empty()

## The open (pending) player-to-player trade `party` is in, as a record, or {}.
func open_trade_for(party: String) -> Dictionary:
	for id in _trades:
		var t: Dictionary = _trades[id]
		if str(t.get("state", "")) == "pending" and party in t["parties"] and not ("merchant" in t["parties"]):
			return t.duplicate(true)
	return {}

## A request from `a` is already waiting, or one between the pair in the other direction: one at a time per asker,
## so spam cannot grow the broadcast.
func _has_request_between(a: String, b: String) -> bool:
	for id in _trades:
		var t: Dictionary = _trades[id]
		if str(t.get("state", "")) == STATE_REQUEST and (t["parties"][0] == a or (t["parties"][0] == b and t["parties"][1] == a)):
			return true
	return false

## Host: a party left (disconnect). Close its open trades and requests so nobody stays held waiting on them.
func reject_open_for(party: String) -> void:
	if not is_authoritative:
		return
	var changed := false
	for id in _trades.keys():
		var t: Dictionary = _trades[id]
		var st := str(t.get("state", ""))
		if party in t["parties"] and st == STATE_REQUEST:
			_trades.erase(id)   # a request leaves no record (see `reject`)
			changed = true
		elif party in t["parties"] and st == "pending":
			_finish(t, "rejected")
			changed = true
	if changed:
		_emit_synced()

## The pending request addressed to `party`, as a trade record, or {}.
func request_for(party: String) -> Dictionary:
	for id in _trades:
		var t: Dictionary = _trades[id]
		if str(t.get("state", "")) == STATE_REQUEST and t["parties"][1] == party:
			return t.duplicate(true)
	return {}

func _in_range(a: String, b: String) -> bool:
	return RequestRules.in_range(position_of, a, b)

## Drop requests past their time; decline those whose parties moved out of range. Host only.
func expire_requests() -> void:
	var changed := false
	var now: float = float(now_fn.call())
	for id in _trades.keys():
		var t: Dictionary = _trades[id]
		if str(t.get("state", "")) != STATE_REQUEST:
			continue
		var age: float = now - float(t.get("requested_at", now))
		# A negative age is a request restored from a save made before a restart: the tick clock began again.
		if age >= REQUEST_TTL or age < 0.0 or not _in_range(t["parties"][0], t["parties"][1]):
			_trades.erase(id)   # expired or declined for range: no record, so ask/decline loops cannot grow the broadcast
			changed = true
	if changed:
		_emit_synced()

## Phase 331 — wire the local body, the registry (online ids) and the networking slice (live positions of remote peers).
## The registry's records are durability artifacts (spawn or last save), never a live feed.
## Phase 336 — with `persistence`, a host keeps friendships on the player records (`before_write` joins the autosave).
func bind(player: Node, registry: Node, networking: Node = null, persistence: Node = null, before_write: Callable = Callable()) -> void:
	friends.is_authoritative = is_authoritative
	if networking != null:
		friends.bind(player, registry, networking)
	if is_authoritative and persistence != null:
		friends.bind_records(registry, persistence, before_write)
	player_slice = player
	_registry = registry
	party_of_peer = func(peer: int) -> String:
		if peer == 1:
			return "player" if networking != null and networking.is_host() else ""
		return networking.get_player_id(peer) if networking != null else ""
	position_of = func(party: String) -> Variant:
		if _is_local(party):
			return player_slice.get_position() if player_slice != null and is_instance_valid(player_slice) else null
		var peer: int = _registry.get_peer_id(party)
		if peer > 0 and networking != null and networking.has_last_known_state(peer):
			return networking.get_last_known_state(peer)
		return null   # unknown: the host refuses (#887); a client forwards the request and the range rule is the host's

## The nearest other online player to `party` (a party id, "player" for the local body), "" when alone or unbound.
func nearest_to(party: String) -> String:
	if _registry == null or not position_of.is_valid():
		return ""
	var best := ""
	var best_d := INF
	var me: Variant = position_of.call(party)
	for pid in _registry.get_online_player_ids():
		var other := str(pid)
		if other == party or (_is_local(other) and _is_local(party)):
			continue
		var pp: Variant = position_of.call(other)
		if not (me is Vector3 and pp is Vector3):
			continue   # an unknown position must not beat a real distance
		var d: float = (me as Vector3).distance_to(pp as Vector3)
		if d < best_d:
			best_d = d
			best = "player" if _is_local(other) else other   # the host's own body is the party "player"
	return best

func _is_local(party: String) -> bool:
	return party == "player" or (party != "" and _registry != null and party == _registry.local_player_id)

## The nearest other online player to the local body (host UI), "" when alone or unbound.
func nearest_other() -> String:
	return nearest_to("player")

## Phase 331 — the local body is held while it is a party to an open trade. The only writer of `trade_hold`.
func _refresh_hold() -> void:
	if player_slice == null or not is_instance_valid(player_slice):
		return
	player_slice.trade_hold = in_trade(PARTY_PLAYER)

func get_trade(trade_id: String) -> Dictionary:
	return _record(trade_id).duplicate(true)

## The live record of an active trade, or of one that ended lately; {} for neither.
func _record(trade_id: String) -> Dictionary:
	return _trades.get(trade_id, _finished.get(trade_id, {}))

## Phase 390 — a trade ended in `state`: it leaves the table, and the next sync tells its two parties how.
func _finish(t: Dictionary, state: String) -> void:
	t["state"] = state
	var id := str(t["id"])
	_trades.erase(id)
	_just_finished[id] = t
	_keep_finished(id, t)

func _keep_finished(id: String, t: Dictionary) -> void:
	_finished.erase(id)   # re-inserted last: the oldest goes first
	_finished[id] = t
	while _finished.size() > FINISHED_KEPT:
		_finished.erase(_finished.keys()[0])

## Force-resolve a trade whose two parties have accepted (also called
## automatically by accept). Exchanges give/want items between the parties'
## inventories, applying the local player's Trade broker fee.
func resolve(trade_id: String) -> Dictionary:
	if not is_authoritative:
		return { "trade_id": trade_id, "success": false, "reason": "forwarded", "state": "pending" }
	var t: Dictionary = _record(trade_id)
	if t.is_empty():
		return _fail(trade_id, "unknown_trade")
	if t["state"] == "completed":
		return { "trade_id": trade_id, "success": true, "reason": "", "state": "completed" }
	if t["state"] == "rejected":
		return _fail(trade_id, "rejected")
	var parties: Array = t["parties"]
	var accepted: Dictionary = t["accepted"]
	for party in parties:
		if not accepted.get(party, false):
			return _fail(trade_id, "not_accepted")
	return _resolve_exchange(t)

# ---------------------------------------------------------------------------
# Private
# ---------------------------------------------------------------------------

func _maybe_resolve(trade_id: String) -> Dictionary:
	var t: Dictionary = _record(trade_id)
	var parties: Array = t["parties"]
	for party in parties:
		if not t["accepted"].get(party, false):
			# A single-party acceptance mutates authoritative state (the
			# accepted flag) but doesn't resolve yet — broadcast it so clients
			# see who has accepted. The full resolve path (_resolve_exchange)
			# emits its own sync, so this only fires on the partial-accept path.
			_emit_synced()
			return _state(trade_id)
	return _resolve_exchange(t)

## Execute the exchange: A's give → B's inventory, B's give → A's inventory,
## with the local player's Trade broker fee applied to what they receive.
func _resolve_exchange(t: Dictionary) -> Dictionary:
	# Idempotent: once completed, never re-run the exchange. A double accept
	# (reachable by clicking the UI "accept" button twice) must not duplicate
	# the transferred items.
	if str(t.get("state", "")) == "completed":
		return { "trade_id": t["id"], "success": true, "reason": "", "state": "completed" }
	# A rejected trade is terminal: reject leaves the accepted flags intact, so
	# a late accept must not resolve a rejected session.
	if str(t.get("state", "")) == "rejected":
		return _fail(t["id"], "rejected")
	var parties: Array = t["parties"]
	var a: String = parties[0]
	var b: String = parties[1]
	var offer_a: Dictionary = t["offers"].get(a, {})
	var offer_b: Dictionary = t["offers"].get(b, {})
	if offer_a.is_empty() or offer_b.is_empty():
		return _fail(t["id"], "missing_offer")

	# Phase 382 — checked again here: a trade restored from an older save never went through `_set_offer`.
	var sides: Array = [offer_a.get("give", {}), offer_a.get("want", {}), offer_b.get("give", {}), offer_b.get("want", {})].map(
		func(c: Variant) -> Variant: return clean_counts(c) if c is Dictionary else null)
	if sides.has(null):
		return _fail(t["id"], "trade.refused.quantity")
	var give_a: Dictionary = sides[0]
	var give_b: Dictionary = sides[2]
	if not _covers(give_b, sides[1]) or not _covers(give_a, sides[3]):
		return _fail(t["id"], "trade.refused.want")   # each side gets at least what it asked for (before the broker fee)

	var inv_a := _inventory_for(a)
	var inv_b := _inventory_for(b)
	if inv_a == null or inv_b == null:
		return _fail(t["id"], "no_inventory")

	if not _can_consume(inv_a, give_a):
		return _fail(t["id"], "missing_goods:%s" % a)
	if not _can_consume(inv_b, give_b):
		return _fail(t["id"], "missing_goods:%s" % b)

	# The local player's Trade broker fee applies only to goods the LOCAL player
	# receives. When neither party is "player" (e.g. a host resolving a
	# peer-to-peer trade), no fee applies.
	var received_a: Dictionary = give_b.duplicate()
	var received_b: Dictionary = give_a.duplicate()
	var tax: float = float(_broker_fee.get(get_skill(_fee_skill), 0.10))
	if a == PARTY_PLAYER:
		received_a = _apply_tax(give_b, tax)
	elif b == PARTY_PLAYER:
		received_b = _apply_tax(give_a, tax)

	if not _can_add(inv_a, received_a):
		return _fail(t["id"], "inventory_full:%s" % a)
	if not _can_add(inv_b, received_b):
		return _fail(t["id"], "inventory_full:%s" % b)

	# Move the goods with two static transfers, each consuming the giver's FULL
	# give (so the broker fee is destroyed, not retained by the giver) and adding
	# only the (taxed) received amount to the receiver, carrying the removed
	# instances' exact per-instance durability (worst first).
	var r_a: Dictionary = InventorySlice.transfer(inv_b, inv_a, give_b, received_a)   # A receives (taxed) B's give
	if not bool(r_a.get("success", false)):
		return _fail(t["id"], str(r_a.get("reason", "transfer_failed")))
	# The pre-checks above (_can_consume + _can_add) guarantee both transfers
	# succeed, so the second cannot fail after the first has committed — no
	# rollback is needed.
	var r_b: Dictionary = InventorySlice.transfer(inv_a, inv_b, give_a, received_b)   # B receives (taxed) A's give
	if not bool(r_b.get("success", false)):
		return _fail(t["id"], str(r_b.get("reason", "transfer_failed")))

	_finish(t, "completed")
	_push_pack(a, inv_a)   # Phase 395: before the trade's own packets, so a client that hears "completed" has its goods
	_push_pack(b, inv_b)
	_emit_synced()
	GameBus.trade_completed.emit(t.duplicate(true))
	if "merchant" in t["parties"]:
		stock_merchant(_merchant_stock)
	return { "trade_id": t["id"], "success": true, "reason": "", "state": "completed" }

## The demo merchant's stock (DEBUG, `GameRoot`): filled up to `stock` now and again after each of its trades, so the
## second one completes as the first did (#1015). Items above `stock` are left alone.
func stock_merchant(stock: Dictionary) -> void:
	_merchant_stock = stock
	var inv := _inventory_for("merchant")
	if inv == null:
		return
	for item_id: String in stock:
		var missing := int(stock[item_id]) - int(inv.get_item_count(item_id))
		if missing > 0:
			inv.add_item(item_id, missing)

## Phase 395 — a remote party's pack as this trade left it, to its owner's peer alone (networking addresses it). The
## local player's pack is the one the trade changed.
func _push_pack(party: String, inv: Node) -> void:
	if not _is_local(party) and inv.has_method("get_durability_data"):
		GameBus.inventory_synced.emit(party, inv.get_contents(), inv.get_durability_data())

func _apply_tax(counts: Dictionary, tax: float) -> Dictionary:
	var out := {}
	for item_id in counts:
		var qty: int = int(counts[item_id])
		if qty <= 0:
			continue
		# The fee withholds a fraction of received goods; never let it round a
		# positive quantity down to zero — that would destroy the item outright.
		var received: int = maxi(1, int(round(float(qty) * (1.0 - tax))))
		out[item_id] = received
	return out

## True when `give` holds everything `want` asks for.
static func _covers(give: Dictionary, want: Dictionary) -> bool:
	for item_id in want:
		if int(give.get(item_id, 0)) < int(want[item_id]):
			return false
	return true

func _can_consume(inv: Node, counts: Dictionary) -> bool:
	for item_id in counts:
		if inv.get_item_count(item_id) < int(counts[item_id]):
			return false
	return true

func _can_add(inv: Node, counts: Dictionary) -> bool:
	return inv.can_add_items(counts)

func _state(trade_id: String) -> Dictionary:
	var t: Dictionary = _record(trade_id)
	return { "trade_id": trade_id, "success": true, "reason": "", "state": str(t.get("state", "pending")) }

func _fail(trade_id: String, reason: String) -> Dictionary:
	# The reported state reflects the trade's actual state, not a hardcoded
	# "failed": a resolve that fails on missing goods leaves the trade pending
	# (retryable), so the result and get_trade() stay consistent.
	var state := "failed"
	var t: Dictionary = _record(trade_id)
	if not t.is_empty():
		state = str(t.get("state", "pending"))
	return { "trade_id": trade_id, "success": false, "reason": reason, "state": state }

func _is_party(t: Dictionary, party: String) -> bool:
	return party in t["parties"]

## Full trade state for authoritative sync (all active sessions + id counter).
func get_trade_data() -> Dictionary:
	return { "trades": _trades.duplicate(true), "next_id": _next_id }

## Restore full trade state from an authoritative sync.
func apply_trade_data(data: Dictionary) -> void:
	_trades.clear()
	var trades: Variant = data.get("trades", {})
	if trades is Dictionary:
		for id in trades:
			if not (trades[id] is Dictionary):
				continue
			var t: Dictionary = (trades[id] as Dictionary).duplicate(true)
			if str(t.get("state", "")) in FINISHED_STATES:
				_keep_finished(str(id), t)   # a client's last word on it, or a save made before Phase 390
			else:
				_trades[str(id)] = t
	_next_id = int(data.get("next_id", _next_id))
	_refresh_hold()

# ---------------------------------------------------------------------------
# Authority (Phase 24) — intent forwarding + authoritative broadcast
# ---------------------------------------------------------------------------

func _on_start_intent(party_a: String, party_b: String) -> void:
	if is_authoritative:
		var r: Dictionary = request_trade(party_a, party_b)   # Phase 331: an invite is a request, not an open trade
		if not bool(r.get("success", false)) and party_a != "player":
			GameBus.system_message.emit(str(r.get("reason", "")), [], party_a)   # a client's refusal reaches that client

func _on_propose_intent(trade_id: String, party: String, give: Dictionary, want: Dictionary) -> void:
	if is_authoritative:
		_tell_refusal(party, propose(trade_id, party, give, want))

## Phase 382 — `seen_rev` is the partner's offer the sender was looking at: an accept that crossed a swap is refused.
## Only an open trade (`_trades`) is judged by it: one that has ended is reported as ended, never as "look again".
func _on_accept_intent(trade_id: String, party: String, seen_rev: int) -> void:
	if not is_authoritative:
		return
	if _trades.has(trade_id) and _is_party(_trades[trade_id], party) and seen_rev != partner_rev(trade_id, party):
		_tell_refusal(party, _fail(trade_id, "trade.refused.changed"))
		return
	var r := accept(trade_id, party)
	# An exchange that failed was told to both sides by `accept`; this is the request's refusal.
	if str(r.get("reason", "")) in ["trade.refused.busy", "trade.refused.not_target"]:
		_tell_refusal(party, r)

## A client's refused offer or accept reaches that client, when the reason is one written for players.
func _tell_refusal(party: String, r: Dictionary) -> void:
	var reason := str(r.get("reason", ""))
	if party != PARTY_PLAYER and reason.begins_with("trade.refused."):
		GameBus.system_message.emit(reason, [], party)

## The line for a failed exchange's reason, "" when the reason is not about the goods.
static func _exchange_refusal(reason: String) -> String:
	match reason.get_slice(":", 0):
		"trade.refused.want":
			return "trade.refused.want"
		"trade.refused.quantity":
			return "trade.refused.quantity"
		"missing_goods":
			return "trade.refused.missing_goods"
		"inventory_full":
			return "trade.refused.inventory_full"
	return ""

## Phase 382 — one line to each side. The host's own body is party "player", which the chat knows by its registry id;
## the merchant reads nothing.
func _tell_parties(parties: Array, key: String) -> void:
	for p in parties:
		var target := str(p)
		if target == "merchant":
			continue
		if target == PARTY_PLAYER and _registry != null:
			target = str(_registry.local_player_id)
		GameBus.system_message.emit(key, [], target)

func _on_reject_intent(trade_id: String, party: String) -> void:
	if is_authoritative:
		reject(trade_id, party)

func _on_trade_synced(data: Dictionary) -> void:
	if not is_authoritative:
		apply_trade_data(data)

func _emit_synced() -> void:
	_refresh_hold()
	if is_authoritative:
		var data := get_trade_data()
		data["trades"].merge(_just_finished.duplicate(true))
		_just_finished.clear()
		GameBus.trade_synced.emit(data)
