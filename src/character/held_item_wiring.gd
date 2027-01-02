extends "res://src/core/wiring.gd"
## Held-item wiring (Phase 280) — the hotbar's selected item shows in the character's hand.
##
## Host / offline: `held_item_intent` (the local player's, or a peer's bound to its connection) is validated
## (a holdable item the player has at least one of, within the rate limit), kept per player, shown on the
## avatar and sent to the peers whose AOI holds the player (`held_item_synced`). The host re-checks on every
## inventory change: a held item that left the pack is cleared and synced empty. Client: `peer_held_item_synced`
## shows the item on the avatar it names (this machine's own body included); one for an avatar not built yet waits.
##
## Phase 314 — one source for the hand: the host's `_held`. The host also sends each holder's own client its hand
## straight (`held_own` -> `own_held_item_synced`; the AOI fan-out needs a position the host may not have yet), and a
## client's `hand_resolver` reads that synced value, never its avatar. The host remembers the item each player's
## selected box names (`_wanted`): when that item enters the pack later it is held then, with no new intent.

const HeldItem := preload("res://src/character/held_item.gd")
const InventorySlice := preload("res://src/inventory/inventory_slice.gd")

## Player id -> item id held (host). Absent = empty hands.
var _held: Dictionary = {}
## Player id -> msec stamps of recent changes (host, rate limit).
var _stamps: Dictionary = {}
## Player id -> the latest item a rate-limited change asked for (host); retried on tick once the window frees.
var _deferred: Dictionary = {}
## Phase 314 — player id -> the item the player's selected hotbar box names (host), kept while it is not in the
## pack so it is held the moment it enters. Absent = an empty or skill box.
var _wanted: Dictionary = {}
## Phase 314 — client: the item the host last said this machine's own player holds ("" = empty hands).
var _own_held: String = ""
## Phase 367 — whether the host has synced this client's hand since it joined ("" then means an empty box).
var _own_chosen := false
## Peer id -> item id still to show on that peer's avatar (client, and a listen host's view of its clients).
var _pending: Dictionary = {}
## Peer id -> "instance|item" already on the avatar.
var _applied: Dictionary = {}

func _connect_all() -> void:
	_bind_hand(root._inventory)
	if root._voxel != null:
		root._voxel._edit._place.selected_block = block_of
	connect_bus(GameBus.held_item_intent, _on_intent)
	connect_bus(GameBus.peer_held_item_synced, _on_peer_synced)
	connect_bus(GameBus.own_held_item_synced, _on_own_synced)
	connect_bus(GameBus.player_identity_assigned, _on_identity_assigned)
	connect_bus(GameBus.inventory_synced, _on_inventory_synced)
	connect_bus(GameBus.inventory_changed, _on_local_inventory_changed)
	connect_bus(GameBus.dig_credit_synced, _on_credit_synced)   # Phase 370
	connect_bus(GameBus.player_joined, _on_player_joined)
	connect_bus(GameBus.player_left, _on_player_left)
	connect_bus(GameBus.peer_disconnected, _forget_peer)
	connect_bus(GameBus.peer_equipment_evicted, _forget_peer)
	connect_bus(GameBus.aoi_pair_entered, _on_aoi_pair_entered)

func unwire() -> void:
	_unbind_hand(root._inventory)
	for pid in _bound.keys():
		_unbind_hand(_bound[pid])
	_bound.clear()
	super.unwire()

## Phase 309 (#799) — each pack answers "what is in my owner's hand" through its own `hand_resolver` (an instance field,
## no process-wide state). The local pack is bound at wire time, a peer's pack when the peer joins or first sends an intent.
## player id -> the pack bound for it (host).
var _bound: Dictionary = {}

func _bind_hand(pack: Variant) -> void:
	if pack != null and is_instance_valid(pack):
		pack.hand_resolver = _hand_of_owner

func _unbind_hand(pack: Variant) -> void:
	if pack != null and is_instance_valid(pack) and pack.hand_resolver == _hand_of_owner:
		pack.hand_resolver = Callable()

## Host: bind the pack of registry player `pid` (created on first ask, as every other reader does).
func _bind_peer_pack(pid: String) -> void:
	if pid == "" or _is_local(pid) or root._registry == null or _bound.has(pid):
		return
	var pack: Node = root._registry.get_inventory(pid)
	if pack != null:
		_bind_hand(pack)
		_bound[pid] = pack

## Phase 309 — what a pack's owner holds in the hand ("" = the local pack): the selected hotbar item, else the equipped
## main hand. The host reads its own record of each player; a client reads its own body's view.
## A client reads its own body's held item, which only changes when the host syncs it (never ahead of the host's `_held`;
## the host never trusts a client's claim of what it wields).
## Phase 314: a client reads the hand the host synced to it (`_own_held`), never its body's mesh, so work checks, the
## work bar and the host agree.
func _hand_of_owner(owner_id: String) -> String:
	if root._is_client:
		return _own_hand()
	return hand_of(owner_id)

## Phase 367 — host: what a player has in the hand. A hand chosen from the hotbar is the hand ("" an empty box: bare
## hands, even with a main hand worn); a player who never chose one falls back to the worn main hand.
func hand_of(player_id: String) -> String:
	var pid := _local_id() if _is_local(player_id) else player_id
	if _held.has(pid):
		return str(_held[pid])
	return str(root._registry.get_equipment(pid).get("MainHand", ""))

## Phase 314 — a client's own hand: the item the host last synced (`held_own`), else the main hand it wears.
func _own_hand() -> String:
	if _own_chosen:
		return _own_held   # Phase 367: an empty box the host synced is bare hands
	if root._character == null:
		return ""
	var cid := str(root._character.get_player_character())
	return str(root._character.get_equipment_set(cid).get("MainHand", "")) if cid != "" else ""

func _local_id() -> String:
	return root._registry.local_player_id if not root._registry.local_player_id.is_empty() else "player"

func _is_local(player_id: String) -> bool:
	return player_id == "" or player_id == "player" or player_id == root._registry.local_player_id

func _peer_of(player_id: String) -> int:
	return 1 if _is_local(player_id) else root._registry.get_peer_id(player_id)

## What `player_id` holds in the pack, by the host's own record: item id -> count.
func _contents_of(player_id: String) -> Dictionary:
	if _is_local(player_id):
		return _with_credit(player_id, root._inventory.get_contents() if root._inventory != null else {})
	var inv: Node = root._registry.get_inventory(player_id) if root._registry.has_inventory(player_id) else null
	return _with_credit(player_id, inv.get_contents() if inv != null else {})

## Phase 370 — a material still placeable out of a broken item is held like one in the pack.
func _with_credit(player_id: String, contents: Dictionary) -> Dictionary:
	if root._voxel == null:
		return contents
	var credit: Dictionary = root._voxel.loose_credit("" if _is_local(player_id) else player_id)
	if credit.is_empty():
		return contents
	var out := contents.duplicate()
	for m in credit:
		out[m] = maxi(int(out.get(m, 0)), 1)
	return out

func _on_credit_synced(owner_id: String, _slabs: Dictionary) -> void:
	if not root._is_client:
		_recheck(_local_id() if _is_local(owner_id) else owner_id)

# ---------------------------------------------------------------------------
# Host
# ---------------------------------------------------------------------------

func _on_intent(item_id: String, player_id: String) -> void:
	if root._is_client:
		return   # a client's own intent is forwarded by the networking slice
	var pid := _local_id() if _is_local(player_id) else player_id
	_bind_peer_pack(pid)
	_deferred.erase(pid)   # the newest selection supersedes any rate-limited wish, an empty box included
	if item_id.begins_with(HeldItem.SKILL_PREFIX):
		# Phase 367 — a skill box keeps the worn main hand in the hand (only an empty box empties it).
		_wanted.erase(pid)
		var main := str(root._registry.get_equipment(pid).get("MainHand", ""))
		_hold(pid, main if main != "" and int(_contents_of(pid).get(main, 0)) >= 1 else "")
		return
	if item_id == "" or not HeldItem.holdable(item_id, GameData.ITEMS, GameData.MATERIALS):
		_wanted.erase(pid)
		_hold(pid, "")   # empty hands need no evidence; a box holding nothing usable must not keep the old item
		return
	_wanted[pid] = item_id   # Phase 314: kept, so the item is held when it enters the pack later
	item_id = _hand_for(pid, item_id)
	if int(_contents_of(pid).get(item_id, 0)) < 1:
		_hold(pid, "")   # not in the pack yet: the old item must not stay in the hand
		return
	var kept := HeldItem.admit(_stamps.get(pid, []), Time.get_ticks_msec())
	if kept.is_empty():
		_deferred[pid] = item_id   # over the rate limit: the latest wish waits, so a fast scroll ends on its last box
		return
	_stamps[pid] = kept
	_hold(pid, item_id)

## Phase 402 — what a selected box puts in the hand. A block box picks what to build WITH, so the worn main hand stays in
## the hand (a hammer builds, an axe still chops, a sword still strikes); with none worn, the block itself is held.
func _hand_for(pid: String, item_id: String) -> String:
	if not GameData.MATERIALS.has(item_id):
		return item_id
	var main := str(root._registry.get_equipment(pid).get("MainHand", ""))
	return main if main != "" and int(_contents_of(pid).get(main, 0)) >= 1 else item_id

## Phase 402 — host: the block `player_id`'s selected box names ("" for any other box): what their pieces are built of.
func block_of(player_id: String) -> String:
	var item := str(_wanted.get(_local_id() if _is_local(player_id) else player_id, ""))
	return item if GameData.MATERIALS.has(item) else ""

func _hold(pid: String, item_id: String) -> void:
	if _held.has(pid) and str(_held[pid]) == item_id:
		return
	_held[pid] = item_id   # Phase 367: "" is kept, an empty box chosen (bare hands, not the worn main hand)
	GameBus.held_item_synced.emit(pid, item_id)
	var peer := _peer_of(pid)
	if peer == 0:
		return
	_show(peer, item_id)
	var net: Variant = root._networking
	if net != null and net.is_host():
		if peer != 1:
			net._m2.send_own_held(peer, item_id)   # Phase 314: the holder's own client always learns its hand
		var at: Variant = _position_of(pid)
		if at != null:
			net._m2.send_held_item(peer, item_id, at)

func _position_of(player_id: String) -> Variant:
	if _is_local(player_id):
		return root._player.get_position() if root._player != null else null
	var peer := root._registry.get_peer_id(player_id)
	if peer != 0 and root._networking.has_last_known_state(peer):
		return root._networking.get_last_known_state(peer)
	return null

## A pack changed: a held item that is no longer in it is cleared and synced empty; Phase 314: the selected box's
## item that is now in it is held.
func _recheck(pid: String) -> void:
	var contents := _contents_of(pid)
	var item := str(_held.get(pid, ""))
	if item != "" and int(contents.get(item, 0)) < 1:
		_hold(pid, "")
	_take_up(pid, contents)

## Phase 314 — the item the selected box names entered the pack: it is held now, with no new intent. A rate-limited
## wish waits for the tick instead (a pack change never jumps the limit).
func _take_up(pid: String, contents: Dictionary) -> void:
	var want := _hand_for(pid, str(_wanted.get(pid, "")))
	if want == "" or _deferred.has(pid) or str(_held.get(pid, "")) == want:
		return
	if int(contents.get(want, 0)) < 1:
		return
	var kept := HeldItem.admit(_stamps.get(pid, []), Time.get_ticks_msec())
	if kept.is_empty():
		_deferred[pid] = want   # a take-up counts against the rate limit too; the tick holds it once the window frees
		return
	_stamps[pid] = kept
	_hold(pid, want)

## The item a player holds on the host ("" for empty hands); the id is the registry id ("player" = local).
func held_of(player_id: String) -> String:
	return str(_held.get(_local_id() if _is_local(player_id) else player_id, ""))

func _on_inventory_synced(owner_id: String, contents: Dictionary, _durabilities: Dictionary = {}) -> void:
	if root._is_client:
		return
	var pid := _local_id() if _is_local(owner_id) else owner_id
	contents = _with_credit(pid, contents)
	var item := str(_held.get(pid, ""))
	if item != "" and int(contents.get(item, 0)) < 1:
		_hold(pid, "")
	_take_up(pid, contents)

func _on_local_inventory_changed() -> void:
	if root._is_client:
		return
	var local := _local_id()
	_recheck(local)
	# Phase 314 — `inventory_changed` names no pack: a peer whose selected item is not in its hand yet is checked too
	# (only those, so a busy host does not walk every player on each change).
	for pid in _wanted.keys():
		var id := str(pid)
		if id != local and str(_held.get(id, "")) != str(_wanted[pid]):
			_recheck(id)

## Phase 293 (follow-up #719) — host: a holder new to a viewer's AOI. The viewer is told what is in the holder's
## hand now, not only at its next change.
func _on_aoi_pair_entered(viewer: int, subject: int) -> void:
	if root._is_client or root._networking == null:
		return
	var pid: String = _local_id() if subject == 1 else root._networking.get_player_id(subject)
	if pid != "" and _held.has(pid):   # Phase 367: an empty hand too, so the viewer does not draw the worn main hand
		root._networking._m2.send_peer_held_to(viewer, { subject: str(_held[pid]) })

## A late joiner learns what the players inside its AOI hold.
func _on_player_joined(peer_id: int, player_id: String, _reconnected: bool) -> void:
	if root._is_client:
		return
	_bind_peer_pack(player_id)
	if root._networking == null:
		return
	var out := {}
	for pid in _held:
		var peer := _peer_of(str(pid))
		if peer != 0 and peer != peer_id:   # Phase 367: an empty hand too, so the worn main hand is not drawn
			out[peer] = _held[pid]
	if not out.is_empty():
		root._networking._m2.send_peer_held_to(peer_id, out)

func _on_player_left(player_id: String) -> void:
	_deferred.erase(player_id)
	_wanted.erase(player_id)
	_held.erase(player_id)
	_stamps.erase(player_id)
	_bound.erase(player_id)

# ---------------------------------------------------------------------------
# Client (and the listen host's view of its clients)
# ---------------------------------------------------------------------------

func _on_peer_synced(peer_id: int, item_id: String) -> void:
	if not root._is_client:
		return
	_show(peer_id, item_id)

## Phase 314 — client: the host's record of this machine's own hand. Work checks read it (`_hand_of_owner`), and the
## own body shows it even when the AOI echo has not come.
func _on_own_synced(item_id: String) -> void:
	if not root._is_client:
		return
	_own_held = item_id
	_own_chosen = true
	var me := _own_peer()
	if me != 0:
		_show(me, item_id)   # out of the tree (suite) there is no own body to show it on

## Phase 314 — a (re)join starts with empty hands: the host forgot this player's hand when its connection dropped.
func _on_identity_assigned(_player_id: String) -> void:
	if root._is_client:
		_own_held = ""
		_own_chosen = false

## This machine's own peer id: 1 on a host, the unique id on a client (0 out of the tree, as in the suite).
func _own_peer() -> int:
	if not root._is_client:
		return 1
	# #864: no peer while a join reconnects pinned (`NetSession._reconnect_pinned`): asking would log an error.
	# A closed peer (the host is gone) logs one too, every frame while a hand is pending.
	if not root.is_inside_tree() or not root.multiplayer.has_multiplayer_peer() \
			or root.multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return 0
	return root.multiplayer.get_unique_id()

## Show `item_id` on peer `peer_id`'s avatar; the host's own body is peer 1 and a client's own body its unique id.
func _show(peer_id: int, item_id: String) -> void:
	if root._character == null:
		return
	_pending[peer_id] = item_id
	_apply_pending()

func _avatar_of(peer_id: int) -> String:
	if peer_id == _own_peer():
		return root._character.get_player_character()
	return root._character.get_peer_character(peer_id)

func _apply_pending() -> void:
	for peer in _pending.keys():
		var iid := _avatar_of(int(peer))
		if iid == "":
			continue
		var stamp := "%s|%s" % [iid, _pending[peer]]
		if _applied.get(peer, "") != stamp:
			_applied[peer] = stamp
			root._character.set_held_item(iid, str(_pending[peer]))

func _forget_peer(peer_id: int) -> void:
	_pending.erase(peer_id)
	_applied.erase(peer_id)

func tick(_delta: float) -> void:
	if not _deferred.is_empty() and not root._is_client:
		for pid in _deferred.keys():
			var wanted := str(_deferred[pid])
			if HeldItem.admit(_stamps.get(pid, []), Time.get_ticks_msec()).is_empty():
				continue
			_on_intent(wanted, str(pid))   # re-validates against the pack and re-applies the limit
	if root._character != null and not _pending.is_empty():
		_apply_pending()
