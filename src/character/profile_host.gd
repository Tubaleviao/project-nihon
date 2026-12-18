extends RefCounted
## Phase 364 — a listen host's side of the menu's character profile (`root._menu_profile`, { id, name, gender, hair,
## hairColor }). The profile is chosen before the world: the world load binds the local account's character the
## profile maps to (`RegistryAccounts.profile_character`: mapped, else a created character with its name, else a
## fresh one) instead of opening the in-world character list, and a character with no creation takes the profile's
## through the host's own validation, so the creation screen opens only when this world refuses it (prefilled).
##
## Progress: the host key of a listen host is shared by every local world, and each menu world signs with its own
## world id (`PersistenceWiring.world_id`). At boot the profile's stored deltas are imported (deltas this key issued
## in the machine's other worlds count whatever the import policy, `CharacterImport.own_worlds`); at every save the
## local player's new XP is issued as a delta and stored under the profile, for the next world it enters.
## Without a profile (CLI, harness and test boots) nothing here runs.

const RegistryAccounts := preload("res://src/persistence/registry_accounts.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")

## The menu profile, checked like a remote one ({} for none or a malformed one).
static func profile_of(root: Node) -> Dictionary:
	return RegistryAccounts.clean_profile(root._menu_profile) if not root._menu_profile.is_empty() else {}

## World load: choose the local character for the profile (`PersistenceWiring.chosen_character`). True when one was
## chosen; false without a profile, or when the account is at its character limit (the list opens as before).
static func choose_local(root: Node) -> bool:
	var profile := profile_of(root)
	if profile.is_empty():
		return false
	var made: Dictionary = root._registry.accounts.profile_character(root._registry.local_account, profile)
	if made.has("reason"):
		push_warning("ProfileHost: the profile has no character in this world (%s); the character list opens" % str(made["reason"]))
		return false
	root._persistence_wiring.chosen_character = str(made["id"])
	return true

## After the local record loaded: a character with no creation takes the profile's. Returns "" or the refusal, which
## the creation screen shows (`CreationWiring.profile_refusal`).
static func create_local(root: Node) -> String:
	var profile := profile_of(root)
	var pid: String = root._registry.local_player_id
	if profile.is_empty() or pid == "":
		return ""
	var reason: String = root._registry.accounts.apply_profile_creation(pid, profile)
	if root._creation_wiring != null:
		root._creation_wiring.profile_refusal = reason
	return reason

## The local player's key: the one a client join would present (`--identity-dir`), loaded once.
static func player_key(root: Node) -> Dictionary:
	var m3: RefCounted = root._networking._m3 if root._networking != null else null
	if m3 == null:
		return {}
	if (m3.player_key as Dictionary).is_empty():
		m3.player_key = PlayerKey.load_or_create(root._boot_wiring.identity_dir)
	return m3.player_key

static func _portability(root: Node) -> RefCounted:
	if root._is_server or root._is_client or root._networking == null:
		return null
	return root._networking._m3.portability

## Boot, after the host is up: import the profile's deltas into the local character. The import result, {} when
## nothing ran.
static func import_local(root: Node) -> Dictionary:
	var profile := profile_of(root)
	var port := _portability(root)
	var pid: String = root._registry.local_player_id
	if profile.is_empty() or port == null or pid == "":
		return {}
	var fp := str(player_key(root).get("fingerprint", ""))
	return port.on_local_bound(root._registry, pid, fp, DeltaStore.to_present(fp, "", str(profile["id"])))

## Save: issue the local player's new XP as a delta and keep it under the profile. True when one was stored.
static func issue_local(root: Node) -> bool:
	var profile := profile_of(root)
	var port := _portability(root)
	var pid: String = root._registry.local_player_id
	if profile.is_empty() or port == null or pid == "":
		return false
	var fp := str(player_key(root).get("fingerprint", ""))
	var d: Dictionary = port.issue(root._registry, pid, fp)
	return not d.is_empty() and DeltaStore.store(d, fp, "", pid, str(profile["id"]))
