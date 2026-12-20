extends "res://src/core/wiring.gd"
## Phase 259 — timed work, the host's own player (a listen host or single player): the start intent is answered
## with the duration the host computed. A remote client's start/cancel/claim arrive as packets and reach the same
## `WorkHost` through `NetworkingSlice.work_host`.

const WorkHost := preload("res://src/core/work_host.gd")
const WorkRefusal := preload("res://src/core/work_refusal.gd")

var host := WorkHost.new()

func _connect_all() -> void:
	host.tree_slice = root._tree
	host.voxel_slice = root._voxel
	if root._networking != null:
		root._networking.set_meta("work_host", host)
		host.chunk_loaded = _chunk_loaded
	connect_bus(GameBus.work_start_requested, _on_start)
	connect_bus(GameBus.work_refused, _on_refused)
	connect_bus(GameBus.work_cancel_requested, _on_cancel)
	connect_bus(GameBus.player_damaged, _on_damaged)
	connect_bus(GameBus.block_span_edited, _on_tile_edited)

## #913 — the host edited a span of a block tile: kept work on the blocks it overlaps is dropped (a new block there
## starts from zero); blocks above or below it on the same tile keep theirs.
func _on_tile_edited(tile: Vector2i, bottom: float, top: float) -> void:
	host.on_tile_edited(tile, bottom, top)

func _on_start(kind: String, tree_id: String, position: Vector3, normal: Vector3, exact: Dictionary, player_id: String) -> void:
	if root._is_client:
		# The host binds the actor to the connection and answers with a `work_started` packet.
		var net := root._networking
		var packet := { "type": "work_start_intent", "work": kind, "tree_id": tree_id, "normal": [normal.x, normal.y, normal.z] }
		if net._is_exact_pos(exact) and net.WorldPos.is_plausible_pos(exact):
			packet["pk"] = net.WorldPos.pos_to_packet_text(exact)
		else:
			packet["position"] = net.WorldPos.to_wire(position)
		net._broadcast(packet)
		return
	var r := host.start(player_id, kind, tree_id, position, normal, exact, Time.get_ticks_msec() * 0.001)
	if bool(r["ok"]):
		# Phase 357 — a resumed job tells the worker the time left, so the client's own hold claims when the host's does.
		GameBus.work_started.emit(str(r["key"]), float(r["duration"]) * (1.0 - host.sessions.resumed(player_id)), str(r["action"]), str(r["material"]))
	elif kind == "block" or kind == "tree":
		GameBus.work_refused.emit(str(r.get("reason", "")), {})   # Phase 325: refused before any time is spent

## Phase 325 — this player's refused start, told with its reason's line (a needs-pick refusal is told by the host's
## own Phase 303 notice; nothing to dig needs no line).
## Addressed to this machine's own player: a "" target is broadcast to every client by a host.
func _on_refused(reason: String, _at: Dictionary) -> void:
	var key := WorkRefusal.key(reason)
	var me: String = str(root._registry.local_player_id) if root._registry != null else ""
	if key != "":
		GameBus.system_message.emit(key, [], me)

func _on_cancel(player_id: String) -> void:
	if root._is_client:
		root._networking._broadcast({ "type": "work_cancel_intent" })
	else:
		host.cancel(player_id)

## Being hit cancels the work (the progress is lost, nothing is spent).
func _on_damaged(_damage: float, _attacker: String, target_id: String) -> void:
	host.cancel("" if target_id == "player" else target_id)

## Phase 357 — whether the chunk of block tile `tile` is in the streamed set (a kept job on an unloaded chunk is dropped).
func _chunk_loaded(tile: Vector2i) -> bool:
	var cm: Variant = root._chunk_manager
	if cm == null:
		return true
	var size: int = root._voxel.CHUNK_SIZE if root._voxel != null else 64
	return cm._loaded.has(cm._chunk_key(Vector2i(floori(float(tile.x) / size), floori(float(tile.y) / size))))   # wrapped like the loader
