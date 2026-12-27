extends RefCounted
## The receive-side seq dedup in front of the router, moved out of `net_packets.gd` for its line cap (Phase 397). The
## channels live on the networking slice `sl` (`_recv_seen`, `_recv_seq`, `_seq_gap_warn_ms`).

const ClientInput := preload("res://src/networking/client_input.gd")

## Phase 19 — sequence dedup / gap detection.
## Uses a per-type sliding window so reordered-but-unseen packets are accepted
## (returned true) rather than silently dropped. Only true duplicates (the same
## seq already in the seen window) and packets older than DEDUP_WINDOW behind
## the frontier are dropped (returned false).
## Gap warnings are rate-limited to one per second per (peer, type) channel.
static func accept(sl: Node, sender: int, payload: Dictionary) -> bool:
	if not ClientInput.is_number(payload.get("seq", null)):
		return true   # legacy packet without seq — accept (one that is no number is refused by the router)
	var seq: int = int(payload["seq"])
	var ptype: String = str(payload.get("type", "_"))
	var key: String = "%d:%s" % [sender, ptype]

	if not sl._recv_seen.has(key):
		# Phase 397 — the type is the sender's own text and a channel lives until it disconnects: both are bounded.
		if ptype.length() > MAX_TYPE_CHARS or _channel_count(sl, sender) >= MAX_PEER_CHANNELS:
			ClientInput.warn("channel", "NetworkingSlice: peer %d opens too many or too long packet types — dropped" % sender)
			return false
		sl._recv_seen[key] = {}
	var seen: Dictionary = sl._recv_seen[key]

	# True duplicate: this exact seq was already accepted in the window.
	if seen.has(seq):
		return false

	var last: int = sl._recv_seq.get(key, -1)

	# Phase 256 — a binary layout carries `seq` as a u16: a counter far behind the frontier has wrapped, so
	# the channel starts a new lap rather than refusing every packet until the sender catches up.
	if last >= 0 and sl.PacketCodec.has_layout(ptype) and last - seq > sl.PacketCodec.SEQ_MOD / 2:
		seen.clear()
		last = -1

	# Too stale: more than DEDUP_WINDOW behind the frontier — cannot reorder.
	if last >= 0 and seq < last - sl.DEDUP_WINDOW:
		return false

	# Forward gap (packet loss): log at most once per second per channel.
	if last >= 0 and seq > last + 1:
		var now_ms: float = float(Time.get_ticks_msec())
		var gap_last: float = float(sl._seq_gap_warn_ms.get(key, -sl.SEQ_GAP_WARN_INTERVAL_MS))
		if now_ms - gap_last >= sl.SEQ_GAP_WARN_INTERVAL_MS:
			ClientInput.warn("seq_gap", "NetworkingSlice: seq gap — peer %d type '%s' frontier %d got %d" % [sender, ClientInput.clip(ptype), last, seq])
			sl._seq_gap_warn_ms[key] = now_ms

	# Mark seen and prune entries beyond the window.
	seen[seq] = true
	var cutoff: int = seq - sl.DEDUP_WINDOW
	for k: int in seen.keys():
		if k < cutoff:
			seen.erase(k)

	# Advance the frontier only when this seq is higher.
	if seq > last:
		sl._recv_seq[key] = seq

	return true

const MAX_TYPE_CHARS := 48
const MAX_PEER_CHANNELS := 256

static func _channel_count(sl: Node, sender: int) -> int:
	var prefix := "%d:" % sender
	var n := 0
	for key: String in sl._recv_seen:
		if key.begins_with(prefix):
			n += 1
	return n
