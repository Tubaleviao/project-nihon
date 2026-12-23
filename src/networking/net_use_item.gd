extends RefCounted
## Phase 341 — eating and drinking on the host's side of the wire, apart from `net_packets.gd` for its line cap. The
## packet names an item and nothing else: the user is the connection's player, and `ConsumableSlice` checks the pack,
## the cooldown and the rate.

static func route(sl: Node, sender: int, payload: Dictionary) -> void:
	var actor: String = sl._actor_id(sender)
	if actor == "":
		sl._refuse_unhandshaked(sender, "use_item_intent")
		return
	var id: Variant = payload.get("id", "")
	if id is String and id != "":
		GameBus.use_item_intent.emit((id as String).left(64), actor)
