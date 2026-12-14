## Net harness step for portable characters (Phase 230), split out of `net_harness.gd` for its line cap.
## Over the real socket: the host signs a progress delta for XP the client gained and the client keeps it; then the
## client presents a delta signed by ANOTHER host key, the host (policy `open` for this step) imports it, and the XP
## is in the host's record. (A → B → A across two host processes is covered by the suite, `_test_world_trip`.)
extends RefCounted

const NetAddress := preload("res://src/networking/net_address.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const ProgressDelta := preload("res://src/networking/progress_delta.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")

const TAG := "progress_delta"
const DETAIL := "issued-kept-presented-imported"
const DIR := "user://harness_characters/"

func progress_delta(h: Node) -> void:
	if h._role == "host":
		var peers: PackedInt32Array = h._root.multiplayer.get_peers()
		var pid: String = h._root._networking.get_player_id(peers[0]) if peers.size() > 0 else ""
		if pid == "":
			h._report(TAG, "fail", "no_connected_peer")
			return
		var port: RefCounted = h._root._networking._m3.portability
		var before: int = h._root._registry.get_skill_xp(pid, "mining")
		h._root._registry.add_skill_xp(pid, "mining", 120)
		h._root._networking.issue_progress_deltas()
		# This step lets the host take a foreign host's deltas, as an `open` world does.
		port.importer.policy = "open"
		var imported: bool = await h._await_until(func(): return h._root._registry.get_skill_xp(pid, "mining") >= before + 120 + 75, h._step_timeout() * 4.0)
		var exact: bool = h._root._registry.get_skill_xp(pid, "mining") == before + 120 + 75
		port.importer.policy = "local"
		var ok := imported and exact
		h._report(TAG, h.verdict(ok, true), DETAIL if ok else "imported%d-exact%d-xp%d" % [int(imported), int(exact), h._root._registry.get_skill_xp(pid, "mining")])
		return
	DeltaStore.root_override = DIR
	var fp := str(h._root._networking._m3.player_key.get("fingerprint", ""))
	var kept: bool = await h._await_until(func():
		var cur: Array = DeltaStore.to_present(fp)
		return cur.size() > 0 and int(cur[0]["skillXp"].get("mining", 0)) == 120, h._step_timeout())
	# A delta signed by another host, for this player key, to present on the rejoin.
	var other := HostKey.ephemeral()
	var cid := ""
	var cur: Array = DeltaStore.to_present(fp)
	if cur.size() > 0:
		cid = str(cur[0]["characterId"])
	var foreign := ProgressDelta.make(other, fp, cid if cid != "" else "player_0_0_x", { "mining": 75 }, 1)
	var stored: bool = DeltaStore.store(foreign, fp)
	var a := NetAddress.parse(str(h._root._host_address))
	var own_account := str(h._root._networking.claimed_player_id)
	h._root._networking.disconnect_all()
	await h._await_settle(1.0 * h._time_scale)
	h._root._snapshot_pending = true
	h._root._handshake_elapsed = 0.0
	h._root._handshake_retries = 0
	h._root._snapshot_elapsed = 0.0
	var rejoined: bool = bool(a["ok"]) and h._root._networking.join(str(a["host"]), int(a["port"])) == OK and await h._await_until(func():
		return not h._root._snapshot_pending, h._step_timeout() * 3.0)
	var same: bool = rejoined and str(h._root._networking.claimed_player_id) == own_account
	var ok := kept and stored and rejoined and same
	h._report(TAG, h.verdict(ok, true), DETAIL if ok else "kept%d-stored%d-rejoined%d-same%d" % [int(kept), int(stored), int(rejoined), int(same)])
