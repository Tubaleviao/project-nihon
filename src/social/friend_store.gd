extends RefCounted
## Phase 336 — where friendships live. This one keeps them in memory (an unbound FriendSlice in a unit test, a client);
## `RecordFriendStore` keeps them on the host's player records. FriendSlice talks to either through these methods:
##
##   friends_of(party) -> Array          the ids `party`'s own record lists (one side; the slice checks both)
##   write_pair(a, la, b, lb) -> bool    set both lists together, or neither (false = nothing changed)
##   last_seen(party) -> float           unix seconds of the party's last disconnect, 0 when unknown
##   is_online(party) -> bool            the party is connected now
##   note_online(party, online)          a party connected or left (the record store reads the registry instead)
##   is_loaded(party) -> bool            its record is in memory, so checking it lists the other side back is cheap
##   has_record(party) -> bool           the character still exists (a deleted one's id is pruned from lists)
##   blocked_of(party) -> Array          the ids `party` blocks (Phase 345)
##   letters_of(party) -> Array          the letters waiting for `party` (Phase 345)
##   write_fields({ party: { friends | blocked | letters: Array } }) -> bool   all together, or nothing

var _friends: Dictionary = {}    # party -> { other: true }
var _seen: Dictionary = {}       # party -> unix seconds
var _online: Dictionary = {}     # party -> true
## Test hook: when set and returning true, `write_pair` fails without changing anything.
var fault: Callable = Callable()

func friends_of(party: String) -> Array:
	var out: Array = (_friends.get(party, {}) as Dictionary).keys()
	out.sort()
	return out

func write_pair(a: String, la: Array, b: String, lb: Array) -> bool:
	return write_fields({ a: { "friends": la }, b: { "friends": lb } })

var _blocked: Dictionary = {}    # party -> Array
var _letters: Dictionary = {}    # party -> Array

func blocked_of(party: String) -> Array:
	return (_blocked.get(party, []) as Array).duplicate()

func letters_of(party: String) -> Array:
	return (_letters.get(party, []) as Array).duplicate(true)

func write_fields(changes: Dictionary) -> bool:
	if fault.is_valid() and bool(fault.call()):
		return false
	for party: String in changes:
		var fields: Dictionary = changes[party]
		if fields.has("friends"):
			_put(party, fields["friends"])
		if fields.has("blocked"):
			_blocked[party] = (fields["blocked"] as Array).duplicate()
		if fields.has("letters"):
			_letters[party] = (fields["letters"] as Array).duplicate(true)
	return true

func is_loaded(_party: String) -> bool:
	return true

func has_record(_party: String) -> bool:
	return true

func last_seen(party: String) -> float:
	return float(_seen.get(party, 0.0))

func is_online(party: String) -> bool:
	return _online.has(party)

func note_online(party: String, online: bool, unix: float = -1.0) -> void:
	if online:
		_online[party] = true
	else:
		_online.erase(party)
		_seen[party] = Time.get_unix_time_from_system() if unix < 0.0 else unix

func _put(party: String, list: Array) -> void:
	if list.is_empty():
		_friends.erase(party)
		return
	var d := {}
	for f in list:
		d[str(f)] = true
	_friends[party] = d
