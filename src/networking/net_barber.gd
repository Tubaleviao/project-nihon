extends RefCounted
## Phase 236 — the Barber's wire, split out of `net_packets.gd` for its line cap. A client forwards `barber_intent`
## (`what` is "style" or "color", `value` a hair id or a palette index); the host binds the connection's player and
## `BarberSlice` checks the item, the bench in reach and the tables.

## Client → host.
static func forward(sl: Node, what: String, value: Variant) -> void:
	if sl._role != sl.Role.CLIENT:
		return
	sl._broadcast({ "type": "barber_intent", "what": what, "value": value })

## Host: one `barber_intent` packet from `sender`. The actor is the connection's player, never a name in the payload;
## the value is kept only as a short string or a finite number.
static func route(sl: Node, sender: int, payload: Dictionary) -> void:
	var actor: String = sl._actor_id(sender)
	if actor == "":
		sl._refuse_unhandshaked(sender, "barber_intent")
		return
	var value: Variant = payload.get("value", "")
	if value is String:
		value = (value as String).left(64)
	elif not ((value is int or value is float) and is_finite(float(value))):
		value = ""
	GameBus.barber_intent.emit(str(payload.get("what", "")).left(16), value, actor)
