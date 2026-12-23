extends RefCounted
## Phase 344 — `/kick`, `/ban`, `/unban`, `/mute`, `/unmute` and `/bans` on the host. `ChatSlice` has already checked that
## the speaker is an admin; the target is found by handle or shown name, and an admin or the speaker is never one.

const Rules := preload("res://src/admin/moderation_rules.gd")
const Store := preload("res://src/admin/moderation_store.gd")
const MAX_NAME_WORDS := 3
const MAX_LISTED := 20

var chat: Node
var store := Store.new()
## `(peer, key, args) -> void`: tell the peer why and end its connection (`NetModeration.kick`).
var kick_peer: Callable
## player id -> the `until` of the mute they were told of, so a muted player is told once.
var _told: Dictionary = {}
## The last players to leave, newest last: [{ id, name, handle }]. One who quits before the admin has typed the command can
## still be banned or muted by name; a handle is otherwise only known while its player is online.
var _left: Array = []
const MAX_LEFT := 64

func _init(chat_slice: Node) -> void:
	chat = chat_slice

func note_left(player_id: String) -> void:
	_told.erase(player_id)
	_left = _left.filter(func(p: Dictionary) -> bool: return p["id"] != player_id)
	_left.append({ "id": player_id, "name": str(chat._name_of(player_id)), "handle": str(chat._handle_of(player_id)) })
	if _left.size() > MAX_LEFT:
		_left.pop_front()

func run(cmd: String, speaker: String, args: Array) -> void:
	match cmd:
		"bans":
			_list(speaker)
		"unban":
			_lift("bans", cmd, speaker, args)
		"unmute":
			_lift("mutes", cmd, speaker, args)
		_:
			_act(cmd, speaker, args)

func _usage(speaker: String, cmd: String) -> void:
	chat._reply(speaker, str(Rules.table()["commands"][cmd]))

## /kick <player> [reason] · /ban, /mute <player> <duration> [reason]. The duration is never guessed: a mistyped one must
## not become a permanent ban.
func _act(cmd: String, speaker: String, args: Array) -> void:
	var timed := cmd != "kick"
	if args.size() < (2 if timed else 1):
		_usage(speaker, cmd)
		return
	var found := _target(args, speaker, timed)
	var target := str(found["id"])
	if target == "":
		chat._reply(speaker, "chat.no_player", [str(args[0])])
		return
	if target == speaker or chat._is_local(target):
		chat._reply(speaker, "moderation.err.self" if target == speaker else "moderation.err.admin")
		return
	if chat.is_admin(target):
		chat._reply(speaker, "moderation.err.admin")
		return
	var used := int(found["used"])
	var seconds := 0.0
	var typed := ""
	if timed:
		typed = str(args[used]) if used < args.size() else ""
		var d := Rules.parse_duration(typed)
		if not bool(d["ok"]):
			chat._reply(speaker, str(d["error"]), [Rules.bound("maxDurationDays")] if d["error"] == "moderation.err.too_long" else [])
			return
		seconds = float(d["seconds"])
		used += 1
	var reason := " ".join(PackedStringArray(args.slice(used))).left(Rules.bound("maxReasonLength"))
	var who := _who(target)
	var shown := str(found["name"])
	if timed:
		var now: float = store.clock.call()
		var entry := Rules.binding(who["key"], who["account"])
		entry.merge({ "name": shown, "handle": str(chat._handle_of(target)), "until": Rules.until(now, seconds),
			"reason": reason, "by": str(chat._handle_of(speaker)), "at": now })
		var refusal := store.add("bans" if cmd == "ban" else "mutes", entry)
		if refusal != "":
			chat._reply(speaker, refusal)
			return
	if cmd != "mute":
		var peer := int(chat._peer_of(target))
		if peer <= 1 and cmd == "kick":
			chat._unreachable(target, speaker)
			return
		if peer > 1 and kick_peer.is_valid():
			if cmd == "ban":
				var m := Rules.timed("moderation.refused.banned", seconds)
				kick_peer.call(peer, m["key"], m["args"])
			else:
				kick_peer.call(peer, "moderation.kicked_reason" if reason != "" else "moderation.kicked", [reason] if reason != "" else [])
	store.audit(str(chat._handle_of(speaker)), cmd, _audit_name(who, target), typed.to_lower(), reason)
	if timed:
		var done := Rules.timed("moderation.done." + cmd, seconds, [shown])
		chat._reply(speaker, done["key"], done["args"])
	else:
		chat._reply(speaker, "moderation.done.kick", [shown])

func _lift(kind: String, cmd: String, speaker: String, args: Array) -> void:
	if args.is_empty():
		_usage(speaker, cmd)
		return
	var typed := " ".join(PackedStringArray(args))
	var entry := store.named(kind, typed)
	if entry.is_empty():
		chat._reply(speaker, "moderation.err.not_listed", [typed])
		return
	var refusal := store.remove(kind, entry)
	if refusal != "":
		chat._reply(speaker, refusal)
		return
	store.audit(str(chat._handle_of(speaker)), cmd, str(entry["key"]) if entry["key"] != "" else str(entry["handle"]), "", "")
	chat._reply(speaker, "moderation.done." + cmd, [str(entry["name"])])

func _list(speaker: String) -> void:
	var bans := store.entries("bans")
	if bans.is_empty():
		chat._reply(speaker, "moderation.no_bans")
		return
	chat._reply(speaker, "moderation.bans", [bans.size()])
	var now: float = store.clock.call()
	for e: Dictionary in bans.slice(-MAX_LISTED):
		var line := Rules.timed("moderation.ban_line", Rules.left(e, now), [str(e["name"]), str(e["handle"])])
		chat._reply(speaker, line["key"], line["args"])

## Whether `player_id`'s chat and private messages go nowhere now. They are told once per mute, with the time left.
func silenced(player_id: String) -> bool:
	var who := _who(player_id)
	var e := store.find("mutes", who["key"], [who["account"]])
	if e.is_empty():
		_told.erase(player_id)
		return false
	if _told.get(player_id, null) != e["until"]:
		_told[player_id] = e["until"]
		var m := Rules.timed("moderation.muted", Rules.left(e, store.clock.call()))
		chat._reply(player_id, m["key"], m["args"])
	return true

## The longest run of words naming someone online, else (for a ban or a mute) someone who left lately.
func _target(args: Array, speaker: String, offline_too: bool) -> Dictionary:
	for n in range(mini(MAX_NAME_WORDS, args.size()), 0, -1):
		var id := str(chat._find_named(" ".join(PackedStringArray(args.slice(0, n))), speaker))
		if id != "":
			return { "id": id, "used": n, "name": str(chat._name_of(id)) }
	for n in range(mini(MAX_NAME_WORDS, args.size()) if offline_too else 0, 0, -1):
		var want := " ".join(PackedStringArray(args.slice(0, n))).to_lower()
		for i in range(_left.size() - 1, -1, -1):
			if str(_left[i]["name"]).to_lower() == want or str(_left[i]["handle"]).to_lower() == want:
				return { "id": _left[i]["id"], "used": n, "name": _left[i]["name"] }
	return { "id": "", "used": 1, "name": "" }

## The key and account behind a player id ("" for the key of an account that has none yet).
func _who(player_id: String) -> Dictionary:
	var reg: Node = chat.player_registry
	if reg == null or not "accounts" in reg:
		return { "key": "", "account": player_id }
	var account := str(reg.accounts.account_of(player_id))
	account = account if account != "" else player_id
	return { "key": str(reg.roster.key_of(account)), "account": account }

## What the audit log calls the target: the key fingerprint, else the public handle (an account id is a claim on it).
func _audit_name(who: Dictionary, target: String) -> String:
	return str(who["key"]) if str(who["key"]) != "" else str(chat._handle_of(target))
