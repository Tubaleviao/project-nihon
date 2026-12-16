extends RefCounted
## Phase 334 (#887) — the rules a player-to-player request shares, whether it asks for a trade (TradeSlice) or for a
## friendship (FriendSlice): how long it waits, how near the parties must stand, and how a client names its target.

## Seconds an unanswered request waits before it is dropped.
const REQUEST_TTL := 30.0
## Metres between the two parties when asked (a waiting trade request is also declined past it; a friend request only
## expires).
const REQUEST_RANGE := 16.0
## A client names a target by the peer id it sees on the wire: "@peer:<id>". It cannot know the target's player id.
const PEER_PREFIX := "@peer:"


## The party a "@peer:<id>" token names (through `party_of_peer`, peer id -> party id), "" when it names nobody.
## Any other string is returned as it is.
static func resolve_target(to: String, party_of_peer: Callable) -> String:
	if not to.begins_with(PEER_PREFIX):
		return to
	var digits := to.substr(PEER_PREFIX.length())
	if not digits.is_valid_int() or not party_of_peer.is_valid():
		return ""
	return str(party_of_peer.call(int(digits)))


## True when `a` and `b` stand within REQUEST_RANGE. With no position source (an unbound slice in a unit test) there is
## nothing to check, so it passes; a bound source that knows no position for either party refuses (#887): a peer whose
## state has not reached the host yet is not known to be near.
static func in_range(position_of: Callable, a: String, b: String) -> bool:
	if not position_of.is_valid():
		return true
	var pa: Variant = position_of.call(a)
	var pb: Variant = position_of.call(b)
	if not (pa is Vector3) or not (pb is Vector3):
		return false
	return (pa as Vector3).distance_to(pb as Vector3) <= REQUEST_RANGE
