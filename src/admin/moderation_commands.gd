extends RefCounted
## Moderation commands (Phase 344) — `/kick`, `/ban`, `/unban`, `/mute`, `/unmute`, `/bans` and `/mutes`, run on the host. The chat
## slice has already checked that the speaker is an admin; this decides who may be acted on, changes the lists
## (`ModerationStore`), disconnects the player and writes the audit log.
##
## A ban or mute binds the account's player key (`ModerationRules.identity`), so another name or character of the same
## key is still under it. A banned key is refused by `ban_of`, which the packet router asks once the key is proved and
## before the connection may send anything else.

const Rules := preload("res://src/admin/moderation_rules.gd")
const Store := preload("res://src/admin/moderation_store.gd")
const ChatCommands := preload("res://src/core/chat_commands.gd")

## Words a typed player name may have (as `/msg`).
const MAX_NAME_WORDS := 3

## The chat slice: its registry, networking, admin check and reply lines.
var chat: Node = null
var store: Store = Store.new()
## Identity -> true: the muted players told so since they came on.
var _told: Dictionary = {}

func _init(chat_slice: Node) -> void:
	chat = chat_slice
	store.on_late_read = _drop_banned

func run(cmd: String, speaker: String, args: Array) -> void:
	match cmd:
		"kick": _kick(speaker, args)
		"ban": _punish(speaker, args, true)
		"mute": _punish(speaker, args, false)
		"unban": _lift(speaker, args, true)
		"unmute": _lift(speaker, args, false)
		"bans": _list(speaker, args, true)
		"mutes": _list(speaker, args, false)

# ---------------------------------------------------------------------------
# What the host asks
# ---------------------------------------------------------------------------

## The seconds left of the ban that keeps a connection out (`Rules.NO_END` for a permanent one), or 0 for none.
## `fingerprint` is the key it proved; `legacy_id` the pre-key id it presented.
func ban_of(fingerprint: String, legacy_id: String = "") -> int:
	var account := ""
	if chat.player_registry != null:
		account = chat.player_registry.roster.account_of_key(fingerprint)
	var entry := Rules.find_active(store.bans(), Rules.identities(fingerprint, account, legacy_id), store.now())
	return Rules.left(entry, store.now()) if not entry.is_empty() else 0

## Remove every connection whose key is banned: the ones let in while the list could not be read.
func _drop_banned() -> void:
	if chat.networking == null:
		return
	for peer: int in chat.networking._m2.join_auth.keyed_peers():
		var left := ban_of(chat.networking._m2.join_auth.fingerprint_of(peer))
		if left != 0:
			chat.networking._m2.remove_peer(peer, Rules.key("banned"), [Rules.time_arg(left)])

## Whether `player_id` is muted now, so its line is dropped. It hears so once each time it comes on.
func silenced(player_id: String) -> bool:
	if store.mutes().is_empty():
		return false
	var entry := Rules.find_active(store.mutes(), _identities_of(player_id), store.now())
	if entry.is_empty():
		return false
	_tell_muted(player_id, entry)
	return true

func forget_notice(player_id: String) -> void:
	if not _told.is_empty():
		_told.erase(_identity_of(player_id))

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

func _kick(speaker: String, args: Array) -> void:
	var t := _target(speaker, args, false)
	if not _may_act(speaker, "kick", args, t):
		return
	var pid: String = t["id"]
	var reason := _reason(args, int(t["used"]))
	if not _disconnect(pid, reason):
		chat._reply(speaker, Rules.key("offline"), [chat._name_of(pid)])
		return
	chat._reply(speaker, Rules.key("didKick"), [chat._name_of(pid)])
	_log(speaker, "kick", _identity_of(pid), chat._name_of(pid), 0, reason)

func _punish(speaker: String, args: Array, ban: bool) -> void:
	var cmd := "ban" if ban else "mute"
	var t := _target(speaker, args, true)
	if not _may_act(speaker, cmd, args, t):
		return
	var used := int(t["used"])
	var d := Rules.parse_duration(str(args[used]) if args.size() > used else "")
	if not bool(d["ok"]):
		chat._reply(speaker, Rules.key(str(d["error"])), [Rules.time_arg(Rules.bound("maxSeconds"))] if str(d["error"]) == "longDuration" else [])
		return
	var pid: String = t["id"]
	var id := _identity_of(pid)
	var name: String = chat._name_of(pid)
	var seconds := int(d["seconds"])
	var reason := _reason(args, used + 1)
	var entry := { "name": name, "handle": chat._handle_of(pid), "until": Rules.until_of(seconds, store.now()),
		"at": store.now(), "by": _identity_of(speaker), "reason": reason }
	if not store.put(store.bans() if ban else store.mutes(), id, entry, Rules.bound("maxBans" if ban else "maxMutes")):
		chat._reply(speaker, Rules.key("full"))
		return
	if not store.save():
		chat._reply(speaker, Rules.key("notSaved"))
	chat._reply(speaker, Rules.key("didBan" if ban else "didMute"), [name, Rules.time_arg(seconds)])
	_log(speaker, cmd, id, name, seconds, reason)
	if ban:
		_refuse_connection(pid, id, seconds)
	else:
		_told.erase(id)
		if chat._online_ids().has(pid):
			_tell_muted(pid, entry)

func _lift(speaker: String, args: Array, ban: bool) -> void:
	var cmd := "unban" if ban else "unmute"
	if args.is_empty():
		chat._reply(speaker, ChatCommands.USAGE[cmd])
		return
	var typed := " ".join(PackedStringArray(args))
	var entries := store.bans() if ban else store.mutes()
	var found := _entries_named(entries, typed)
	if found.is_empty() or found.any(func(e: Variant) -> bool: return _account_bound(e) != _account_bound(found[0])):
		var why := "ambiguous" if not found.is_empty() else ("notBanned" if ban else "notMuted")
		chat._reply(speaker, Rules.key(why), [typed])
		return
	var id: String = found[0]
	var name := str(entries[id]["name"])
	for e in found:
		entries.erase(e)
	if ban and chat.networking != null:
		chat.networking._m2.join_auth.forget_bans()
	if not store.save():
		chat._reply(speaker, Rules.key("notSaved"))
	chat._reply(speaker, Rules.key("didUnban" if ban else "didUnmute"), [name])
	_log(speaker, cmd, id, name, 0, "")
	if not ban:
		for e in found:
			_told.erase(e)
		for pid in chat._online_ids():
			if _identities_of(str(pid)).any(func(e: Variant) -> bool: return found.has(e)):
				chat._reply(str(pid), Rules.key("unmuted"))

## One page of the list, named by the first argument (the first page without one, the last past the end). A page and the
## line naming the next one fit the lines the chat box shows (`ChatSlice.VISIBLE_LINES`).
func _list(speaker: String, args: Array, ban: bool) -> void:
	var now := store.now()
	var all := store.bans() if ban else store.mutes()
	var ids: Array = all.keys().filter(func(id: Variant) -> bool: return Rules.active(all[id], now))
	if ids.is_empty():
		chat._reply(speaker, Rules.key("listEmpty" if ban else "mutesEmpty"))
		return
	var cap := Rules.bound("maxListed")
	var pages := ceili(float(ids.size()) / cap)
	var page := clampi(str(args[0]).left(Rules.MAX_DIGITS).to_int() if not args.is_empty() else 1, 1, pages)
	for id in ids.slice((page - 1) * cap, page * cap):
		var e: Dictionary = all[id]
		var reason := str(e["reason"])
		chat._reply(speaker, Rules.key("listLine"), [str(e["name"]), str(e["handle"]), Rules.time_arg(Rules.left(e, now)), reason if reason != "" else "-"])
	if page < pages:
		chat._reply(speaker, Rules.key("listMore"), [page, pages, "/%s %d" % ["bans" if ban else "mutes", page + 1]])

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

## The player the first words of `args` name: `{ id, used, ambiguous }` (`id` "" for nobody). `timed` (a ban or mute)
## also finds a player who has left, and reads a name only where a duration follows it: with a "Max" and a "Max Perm"
## here, `/ban Max perm` is Max's. When two players still fit, nobody is acted on: a kick or ban must not guess.
func _target(speaker: String, args: Array, timed: bool) -> Dictionary:
	var fits: Array = []
	var named: Array = []
	for n in range(mini(MAX_NAME_WORDS, args.size()), 0, -1):
		var typed := " ".join(PackedStringArray(args.slice(0, n)))
		var id: String = chat._find_named(typed, speaker)
		if id == "" and timed:
			id = known_player_named(chat.player_registry, typed)
		if id == "":
			continue
		named.append({ "id": id, "used": n, "ambiguous": false })
		if not timed or (args.size() > n and str(Rules.parse_duration(str(args[n]))["error"]) != "badDuration"):
			fits.append(named[-1])
	if fits.is_empty():
		return named[0] if not named.is_empty() else { "id": "", "used": 0, "ambiguous": false }
	if fits.any(func(f: Dictionary) -> bool: return f["id"] != fits[0]["id"]):
		return { "id": "", "used": 0, "ambiguous": true }
	return fits[0]

## Whether `cmd` may go on: a player was named, and it is neither the speaker nor another admin.
func _may_act(speaker: String, cmd: String, args: Array, target: Dictionary) -> bool:
	var pid: String = target["id"]
	if args.is_empty():
		chat._reply(speaker, ChatCommands.USAGE[cmd])
		return false
	if bool(target["ambiguous"]):
		chat._reply(speaker, Rules.key("ambiguousPlayer"))
		return false
	if pid == "":
		chat._reply(speaker, "chat.no_player", [str(args[0])])
		return false
	if _identity_of(pid) == _identity_of(speaker):
		chat._reply(speaker, Rules.key("self"))
		return false
	if _is_admin_account(pid):
		chat._reply(speaker, Rules.key("admin"), [chat._name_of(pid)])
		return false
	return true

## An account is an admin's when any of its characters is one: a ban binds them all.
func _is_admin_account(player_id: String) -> bool:
	if chat.is_admin(player_id):
		return true
	var reg: Node = chat.player_registry
	return reg.roster.characters_of(reg.accounts.account_of(player_id)).any(func(c: Variant) -> bool: return chat.is_admin(str(c)))

func _account_of(player_id: String) -> String:
	return chat.player_registry.accounts.account_of(player_id) if chat.player_registry != null else player_id

func _identity_of(player_id: String) -> String:
	var account := _account_of(player_id)
	var fp: String = chat.player_registry.roster.key_of(account) if chat.player_registry != null else ""
	return Rules.identity(fp, account)

func _identities_of(player_id: String) -> Array:
	var account := _account_of(player_id)
	var fp: String = chat.player_registry.roster.key_of(account) if chat.player_registry != null else ""
	return Rules.identities(fp, account)

func _reason(args: Array, from: int) -> String:
	return " ".join(PackedStringArray(args.slice(from))).left(Rules.bound("maxReasonLength"))

func _tell_muted(player_id: String, entry: Dictionary) -> void:
	var id := _identity_of(player_id)
	if _told.has(id):
		return
	_told[id] = true
	chat._reply(player_id, Rules.key("muted"), [Rules.time_arg(Rules.left(entry, store.now()))])

## Tell a player's client why it is removed, and drop it. False when it has no connection.
func _disconnect(player_id: String, reason: String) -> bool:
	var peer: int = chat._peer_of(player_id)
	if chat.networking == null or peer <= 1:
		return false
	chat.networking._m2.remove_peer(peer, Rules.key("kickedReason" if reason != "" else "kicked"), [reason] if reason != "" else [])
	return true

## Drop every connection of a player just banned: the one in the world and one still on the character screens.
func _refuse_connection(player_id: String, id: String, seconds: int) -> void:
	if chat.networking == null:
		return
	var peers: Array = chat.networking._m2.join_auth.peers_of(id)
	var peer: int = chat._peer_of(player_id)
	if peer > 1 and not peers.has(peer):
		peers.append(peer)
	for p in peers:
		chat.networking._m2.remove_peer(int(p), Rules.key("banned"), [Rules.time_arg(seconds)])

## The identities of the entries that hold and that `typed` names: by the handle or name kept in the entry, or by any
## other character of the player it binds. Every entry of a found account is included (one kept under its id from
## before its key, one under the key), so lifting leaves none behind.
func _entries_named(entries: Dictionary, typed: String) -> Array:
	var want := typed.to_lower()
	var held: Array = entries.keys().filter(func(id: Variant) -> bool: return Rules.active(entries[id], store.now()))
	var hits: Array = held.filter(func(id: Variant) -> bool: return str(entries[id]["handle"]).to_lower() == want)
	if hits.is_empty():
		hits = held.filter(func(id: Variant) -> bool: return str(entries[id]["name"]).to_lower() == want)
		var pid := known_player_named(chat.player_registry, typed)
		if pid != "":
			var ids := _identities_of(pid)
			hits.append_array(held.filter(func(id: Variant) -> bool: return ids.has(id) and not hits.has(id)))
	var accounts := hits.map(_account_bound)
	return held.filter(func(id: Variant) -> bool: return accounts.has(_account_bound(id)))

## The account an entry's identity binds, or the identity itself for a key this server has no account of.
func _account_bound(id: Variant) -> String:
	if str(id).begins_with(Rules.LEGACY_PREFIX):
		return str(id).trim_prefix(Rules.LEGACY_PREFIX)
	var account: String = chat.player_registry.roster.account_of_key(str(id)) if chat.player_registry != null else ""
	return account if account != "" else str(id)

func _log(speaker: String, action: String, target: String, name: String, seconds: int, reason: String) -> void:
	if not store.log_action({ "time": Time.get_datetime_string_from_unix_time(store.now()) + "Z", "actor": _identity_of(speaker),
			"actor_name": chat._name_of(speaker), "action": action, "target": target, "target_name": name,
			"duration": seconds, "reason": reason }):
		chat._reply(speaker, Rules.key("notSaved"))

## The player `typed` names among those this server knows, online or not: a created name in any case, or the exact
## handle of any character or account (a player who never made a character, or deleted it, has only that). "" for nobody.
static func known_player_named(registry: Node, typed: String) -> String:
	if registry == null:
		return ""
	var want := typed.to_lower()
	for player_id: String in registry._names:
		if str(registry._names[player_id]).to_lower() == want:
			return player_id
	if not want.begins_with(registry.HANDLE_PREFIX) or want.length() != registry.HANDLE_PREFIX.length() + registry.HANDLE_HEX_CHARS:
		return ""
	for player_id: String in registry._names.keys() + registry.roster.all_ids():
		if registry.public_handle(player_id) == want:
			return player_id
	return ""
