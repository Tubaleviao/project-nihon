extends RefCounted
## Base for the per-system wiring modules (Phase 132).
##
## A module owns the `GameBus` handlers (and the glue they call) for one system. `wire(ctx)` connects
## them through `connect_bus`, which remembers every connection so `unwire()` disconnects exactly what
## `wire` connected. `root` is the GameRoot that owns the slices.

const GameRoot := preload("res://src/core/game_root.gd")
const _WiringProbe := preload("res://src/core/tick_probe.gd")

var root: GameRoot = null
var _connections: Array = []

## Sets `root` and connects the module's handlers. A module overrides `_connect_all()`, not `wire`.
func wire(ctx: GameRoot) -> void:
	root = ctx
	_connect_all()

## Virtual: the module's `connect_bus(...)` calls.
func _connect_all() -> void:
	pass

## This machine's own ENet peer id: 1 on a host, this connection's unique id on a client, 0 on a client with no live
## connection. A module asks here, never `multiplayer.get_unique_id()` itself (a suite audit checks it).
func own_peer_id() -> int:
	return live_peer_id(root) if root._is_client else 1

## The unique id of `node`'s connection; 0 without one (between two joins, the host gone): asking a missing or closed
## peer logs an error on every call, and some modules ask every frame (#864, #1064). 1 out of the tree, which only a
## suite fixture is: its one body is peer 1.
static func live_peer_id(node: Node) -> int:
	if not node.is_inside_tree():
		return 1
	var mp := node.multiplayer
	if not mp.has_multiplayer_peer() or mp.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return 0
	return mp.get_unique_id()

## Virtual: per-frame work, called by GameRoot for every module once the host's boot has finished
## (the world record is loaded), so no module drives another's tick by hand.
func tick(_delta: float) -> void:
	pass

## Tick every module in order. Phase 183 — under the playtest profiler each tick is its own `TickProbe`
## phase, `tick:<module script>`.
static func tick_all(wirings: Array, delta: float) -> void:
	for w in wirings:
		if _WiringProbe.enabled:
			_WiringProbe.begin("tick:" + (w.get_script() as Script).resource_path.get_file().get_basename())
		w.tick(delta)
		_WiringProbe.end()

## Connects `handler` to `sig` once: a second call with the same pair is a no-op.
func connect_bus(sig: Signal, handler: Callable) -> void:
	if sig.is_connected(handler):
		return
	sig.connect(handler)
	_connections.append([sig, handler])

## Number of bus handlers this module currently holds connected.
func connection_count() -> int:
	return _connections.size()

func unwire() -> void:
	for pair: Array in _connections:
		var sig: Signal = pair[0]
		var handler: Callable = pair[1]
		if sig.is_connected(handler):
			sig.disconnect(handler)
	_connections.clear()
