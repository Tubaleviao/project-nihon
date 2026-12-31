extends RefCounted
## Phase 345 — the rules of blocking and letters, pure. Bounds come from the fabric (`Social`), never over the hard
## caps of the player record (`RecordSanitize`).

const RecordSanitize := preload("res://src/persistence/record_sanitize.gd")

## The one refusal a blocked sender hears. It never says why.
const UNAVAILABLE := "social.refused.unavailable"

## { maxBlocked, maxPerRecipient, maxPerSender, maxLength, ttlSeconds }.
static func rules() -> Dictionary:
	var out := { "maxBlocked": RecordSanitize.MAX_BLOCKED, "maxPerRecipient": RecordSanitize.MAX_LETTERS,
			"maxPerSender": 5, "maxLength": RecordSanitize.MAX_LETTER_LENGTH, "ttlSeconds": 14 * 86400 }
	var res: Resource = GameData.WORLD_SYSTEMS.get("Social", null)
	if res == null:
		return out
	var letters: Dictionary = res.get("letters")
	out["maxBlocked"] = clampi(int((res.get("block") as Dictionary).get("maxBlocked", out["maxBlocked"])), 1, RecordSanitize.MAX_BLOCKED)
	out["maxPerRecipient"] = clampi(int(letters.get("maxPerRecipient", out["maxPerRecipient"])), 1, RecordSanitize.MAX_LETTERS)
	out["maxPerSender"] = maxi(1, int(letters.get("maxPerSender", out["maxPerSender"])))
	out["maxLength"] = clampi(int(letters.get("maxLength", out["maxLength"])), 1, RecordSanitize.MAX_LETTER_LENGTH)
	out["ttlSeconds"] = maxi(1, int(letters.get("ttlSeconds", out["ttlSeconds"])))
	return out

## Whether the block list `blocked` covers `who`: the id itself, or another character of the same account (`account_of`
## answers "" when unknown), so switching characters does not get round a block.
static func is_blocked(blocked: Array, who: String, account_of: Callable = Callable()) -> bool:
	if who == "" or blocked.is_empty():
		return false
	if blocked.has(who):
		return true
	if not account_of.is_valid():
		return false
	var account := str(account_of.call(who))
	return account != "" and blocked.any(func(x: Variant) -> bool: return str(account_of.call(str(x))) == account)

## The letters of `box` still alive at `now`.
static func live_letters(box: Array, now: int, ttl: int) -> Array:
	return box.filter(func(l: Dictionary) -> bool: return now - int(l["at"]) < ttl)

## Why `from` may not add a letter to `box` (expired letters already dropped), "" when it may.
static func refusal(box: Array, from: String, r: Dictionary) -> String:
	if box.size() >= int(r["maxPerRecipient"]):
		return "social.refused.mailbox_full"
	if box.filter(func(l: Dictionary) -> bool: return str(l["from"]) == from).size() >= int(r["maxPerSender"]):
		return "social.refused.sender_full"
	return ""
