extends "res://src/tests/test_support.gd"
## Phase 364 — character first: the host's half. A client profile maps to one character of the account per world (a
## listen host's local player and a remote join alike), takes the profile's creation through the host's validation,
## carries its XP between the player's own local worlds, and characters from before profiles become profiles.

const CharacterRoster := preload("res://src/character/character_roster.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const RegistryAccounts := preload("res://src/persistence/registry_accounts.gd")
const ProfileHost := preload("res://src/character/profile_host.gd")
const ProfileMigration := preload("res://src/character/profile_migration.gd")
const HostKey := preload("res://src/networking/host_key.gd")
const PlayerKey := preload("res://src/networking/player_key.gd")
const ProgressDelta := preload("res://src/networking/progress_delta.gd")
const CharacterImport := preload("res://src/networking/character_import.gd")
const PortabilityHost := preload("res://src/networking/portability_host.gd")
const DeltaStore := preload("res://src/networking/delta_store.gd")

const DIR := "user://test_profiles_364/"
const P1 := { "id": "0123456789abcdef0123456789abcdef", "name": "Akira", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }
const P2 := { "id": "fedcba9876543210fedcba9876543210", "name": "Bento", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }
const ACC := "player_1_1_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

func register() -> void:
	_run_test("profiles (host): a listen-host boot with a profile on a fresh world creates its character, no list, no screen", _test_listen_fresh)
	_run_test("profiles (host): a second boot binds the same character, a second profile gets another, an older one is mapped", _test_listen_again)
	_run_test("profiles (host): a profile this world refuses stays none and the screen opens prefilled with the refusal", _test_listen_refused)
	_run_test("profiles (host): the roster's profile map round-trips the record and drops a hostile one", _test_roster_record)
	_run_test("profiles (join): a join with a profile creates and maps the character; a rejoin binds the same one", _test_join_profile)
	_run_test("profiles (join): a malformed id, oversize fields or a refused choice leave the record in none", _test_join_bad_profile)
	_run_test("profiles (join): one account cannot bind a profile mapped to another account's character", _test_join_other_account)
	_run_test("profiles (xp): a delta of local world A is imported once by local world B, ignored by a dedicated local server", _test_xp_local_worlds)
	_run_test("profiles (xp): the client keeps deltas under the active profile and presents them", _test_xp_store_profile)
	_run_test("profiles (migration): created local characters become profiles mapped to their ids, once", _test_migration)
	_run_test("profiles (review): a delta signed with the shared key's own world id is never another local world's", _test_review_key_world)
	_run_test("profiles (review): the own-world exemption is the local player's only, a guest keeps the policy and caps", _test_review_guest_policy)
	_run_test("profiles (review): a record without a world id keeps the one minted for it across reloads", _test_review_world_id)
	_run_test("profiles (review): a host's assigned character id with old deltas becomes the profile's origin", _test_review_adopt_origin)
	_run_test("profiles (review): a profile made again with a deleted one's name maps the same account's character", _test_review_remap_name)

# ── rig ──────────────────────────────────────────────────────────────────

func _reg(store: Dictionary = {}) -> PlayerRegistry:
	var reg := PlayerRegistry.new()
	reg.is_authoritative = true
	reg.set_record_loader(func(pid: String) -> Dictionary: return (store.get(pid, {}) as Dictionary).duplicate(true))
	add_child(reg)
	return reg

func _root(reg: PlayerRegistry, profile: Dictionary, world: Dictionary) -> Node:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	gr._registry = reg
	gr._persistence_wiring.root = gr
	gr._roster_wiring.root = gr
	gr._creation_wiring.root = gr
	gr._roster_wiring.pick = true   # a menu boot
	gr._menu_profile = profile.duplicate()
	gr._loaded_world = world
	reg.roster.from_data(world.get("roster", {}), reg.looks_like_player_id)
	gr._persistence_wiring.bind_local_account()
	return gr

## Boot the local player as `load_world_records` does: bind, then the profile's creation. True when bound by profile.
func _boot(gr: Node, store: Dictionary = {}) -> bool:
	var by_profile: bool = gr._persistence_wiring.bind_local_for_boot()
	var pid: String = gr._registry.local_player_id
	if pid != "" and store.has(pid):   # `_load_local_player_record`
		gr._registry.apply_player_data(pid, (store[pid] as Dictionary).duplicate(true))
	if by_profile:
		ProfileHost.create_local(gr)
	return by_profile

## What a save keeps: the world's roster and names, and each resident record.
func _save(reg: PlayerRegistry, store: Dictionary) -> Dictionary:
	for pid in reg.get_player_ids():
		store[pid] = reg.get_player_data(pid)
	return { "local_player_id": reg.local_account, "local_character": reg.local_player_id,
		"roster": reg.roster.to_data(), "names": reg.names_to_data() }

func _wipe_tree(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for sub in DirAccess.get_directories_at(dir):
		_wipe_tree(dir.path_join(sub))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)

func _keyed_join(reg: PlayerRegistry, peer: int, fp: String, profile: Variant, character: String = "") -> String:
	reg.accounts.bind_key(peer, fp)
	reg.accounts.note_character_choice(peer, character)
	reg.accounts.note_profile_choice(peer, profile)
	return reg.resolve_identity(peer, "")

func _fp(n: int) -> String:
	return "ed25519:" + ("%064x" % n)

# ── host ─────────────────────────────────────────────────────────────────

func _test_listen_fresh() -> void:
	var reg := _reg()
	var gr := _root(reg, P1, {})
	assert_true(_boot(gr), "the profile binds the local character")
	assert_false(gr._roster_wiring.local_pending, "no character list waits")
	assert_false(gr._roster_wiring.open_local(), "and none opens")
	var pid: String = reg.local_player_id
	assert_eq(pid, reg.local_account, "a fresh world's first character is the profile's")
	var state: Dictionary = reg.creation_of(pid)
	assert_true(CreationRules.is_created(state), "the character is created")
	assert_eq(str(state["name"]), "Akira", "with the profile's name")
	assert_eq([str(state["gender"]), str(state["hair"]), int(state["hairColor"])], ["feminine", "hair_f_bob", 129], "and look")
	assert_false(CreationRules.should_offer(gr._creation_wiring.own_state()), "no creation screen is owed")
	assert_eq(gr._creation_wiring.profile_refusal, "", "nothing was refused")
	assert_eq(reg.roster.character_of_profile(reg.local_account, str(P1["id"])), pid, "the profile is mapped to it")
	if not CreationRules.starting_kit().is_empty():
		assert_false(reg.get_inventory(pid).get_contents().is_empty(), "the starting kit is in the bag")
	gr.free()
	reg.free()

func _test_listen_again() -> void:
	var store := {}
	var reg := _reg(store)
	var gr := _root(reg, P1, {})
	_boot(gr)
	var first: String = reg.local_player_id
	var world := _save(reg, store)
	gr.free()
	reg.free()
	# The second boot: the same character, no new one.
	reg = _reg(store)
	gr = _root(reg, P1, world)
	assert_true(_boot(gr, store), "bound by the profile again")
	assert_eq(reg.local_player_id, first, "a second boot binds the same character")
	assert_eq(reg.roster.count_of(reg.local_account), 1, "and makes none")
	gr.free()
	reg.free()
	# A second profile: another character, with its own name.
	reg = _reg(store)
	gr = _root(reg, P2, world)
	_boot(gr, store)
	var second: String = reg.local_player_id
	assert_true(second != first and reg.roster.account_of(second) == reg.local_account, "a second profile gets another character")
	assert_eq(reg.character_name(second), "Bento", "created with its own name")
	world = _save(reg, store)
	gr.free()
	reg.free()
	# A character made before profiles (no map) with the profile's name is mapped, not duplicated.
	(world["roster"][str(world["local_player_id"])] as Dictionary).erase("profiles")
	reg = _reg(store)
	var p3 := P1.duplicate()
	p3["id"] = "aaaaaaaaaaaaaaaabbbbbbbbbbbbbbbb"
	gr = _root(reg, p3, world)
	_boot(gr, store)
	assert_eq(reg.local_player_id, first, "a pre-phase character with the profile's name is mapped")
	assert_eq(reg.roster.count_of(reg.local_account), 2, "not duplicated")
	assert_eq(reg.roster.character_of_profile(reg.local_account, str(p3["id"])), first, "and the map remembers it")
	gr.free()
	reg.free()
	# Without a profile (a CLI boot) nothing changes: the account's last, the list as before for a menu boot.
	reg = _reg(store)
	gr = _root(reg, {}, world)
	assert_false(_boot(gr, store), "no profile, no profile bind")
	assert_true(gr._roster_wiring.local_pending, "a menu boot without a profile waits for the list as before")
	gr.free()
	reg.free()

func _test_listen_refused() -> void:
	# "Akira" is taken on this world by another account's character.
	var reg := _reg()
	var other := "player_1_9_" + "c".repeat(32)
	reg.roster.adopt_legacy(other)
	reg.note_name(other, "Akira")
	var world := { "local_player_id": ACC, "roster": reg.roster.to_data(), "names": reg.names_to_data() }
	reg.free()
	reg = _reg()
	var gr := _root(reg, P1, world)
	assert_true(_boot(gr), "the profile still names the character")
	var pid: String = reg.local_player_id
	assert_true(CreationRules.should_offer(reg.creation_of(pid)), "a refused name leaves the record in none")
	assert_eq(gr._creation_wiring.profile_refusal, "name_taken", "the refusal is kept for the screen")
	var ui := _new_test_ui()
	gr._ui = ui
	ui.show_creation({})
	gr._creation_wiring.prefill_from_profile()
	var c: Dictionary = ui.creation_screen.creation()
	assert_eq([str(c["name"]), str(c["gender"]), str(c["hair"]), int(c["hairColor"])], ["Akira", "feminine", "hair_f_bob", 129],
		"the screen opens prefilled with the profile")
	assert_eq(ui.creation_screen.error_text(), I18n.t(CreationRules.refusal_key("name_taken")), "and shows the refusal")
	ui.free()
	gr.free()
	reg.free()

func _test_roster_record() -> void:
	var r := CharacterRoster.new()
	r.adopt_legacy(ACC)
	var c2 := "player_1_2_" + "b".repeat(32)
	r.add_character(ACC, c2)
	assert_true(r.map_profile(ACC, str(P1["id"]), c2), "a profile maps to a character of the account")
	assert_false(r.map_profile(ACC, str(P2["id"]), c2), "a character takes one profile")
	assert_false(r.map_profile(ACC, "NOT-HEX", ACC), "a malformed id is refused")
	var back := CharacterRoster.new()
	back.from_data(r.to_data())
	assert_eq(back.character_of_profile(ACC, str(P1["id"])), c2, "the map round-trips the record")
	var hostile := r.to_data()
	hostile[ACC]["profiles"] = { str(P2["id"]): "player_9_9_" + "d".repeat(32), "zz": c2 }
	back.from_data(hostile)
	assert_eq(back.character_of_profile(ACC, str(P2["id"])), "", "a profile naming another's character is dropped")
	assert_eq(back.profile_of_character(ACC, c2), "", "and a malformed id")
	r.remove_character(c2)
	assert_eq(r.character_of_profile(ACC, str(P1["id"])), "", "a deleted character leaves the map")
	assert_eq(RegistryAccounts.clean_profile(P1), P1.merged({ "skinColor": 6, "eyeColor": 225, "eyes": "eyes_bright" }), "a well-formed profile is kept, the colours and eyes it lacks are the default's")
	var whole: Dictionary = P1.merged({ "skinColor": 31, "eyeColor": 157, "eyes": "eyes_cat" })
	assert_eq(RegistryAccounts.clean_profile(whole), whole, "the ones it has are kept")

# ── join ─────────────────────────────────────────────────────────────────

func _test_join_profile() -> void:
	var reg := _reg()
	var pid := _keyed_join(reg, 10, _fp(1), P1)
	assert_true(pid != "", "the join binds")
	var state: Dictionary = reg.creation_of(pid)
	assert_true(CreationRules.is_created(state) and str(state["name"]) == "Akira", "a join with a profile creates the character")
	var account: String = reg.roster.account_of(pid)
	assert_eq(reg.roster.character_of_profile(account, str(P1["id"])), pid, "and maps it")
	assert_eq(reg.accounts.profile_refusal(pid), "", "with no refusal")
	reg.unbind_peer(10)
	reg.accounts.forget_peer(10)
	assert_eq(_keyed_join(reg, 11, _fp(1), P1), pid, "a rejoin binds the same character")
	reg.unbind_peer(11)
	reg.accounts.forget_peer(11)
	var other := _keyed_join(reg, 12, _fp(1), P2)
	assert_true(other != pid and reg.roster.account_of(other) == account, "a second profile gets another character")
	reg.unbind_peer(12)
	reg.accounts.forget_peer(12)
	# Without a profile the join is as before: the account's last character.
	assert_eq(_keyed_join(reg, 13, _fp(1), null), other, "no profile: the account's last")
	reg.free()

func _test_join_bad_profile() -> void:
	var reg := _reg()
	var bad_id := P1.duplicate()
	bad_id["id"] = "0123456789ABCDEF0123456789ABCDEF"
	var pid := _keyed_join(reg, 20, _fp(2), bad_id)
	assert_true(CreationRules.should_offer(reg.creation_of(pid)), "a malformed id leaves the record in none")
	assert_eq(reg.roster.profile_of_character(reg.roster.account_of(pid), pid), "", "and maps nothing")
	var long := P1.duplicate()
	long["id"] = "11111111111111111111111111111111"
	long["name"] = "A".repeat(CreationRules.MAX_FIELD_LEN + 1)
	pid = _keyed_join(reg, 21, _fp(3), long)
	assert_true(CreationRules.should_offer(reg.creation_of(pid)), "an oversize field leaves the record in none")
	assert_true(RegistryAccounts.clean_profile({ "id": P1["id"], "name": "x", "gender": "y", "hair": "z", "a": 1, "b": 2, "c": 3, "d": 4, "e": 5 }).is_empty(),
		"a profile with extra keys is dropped")
	var refused := P1.duplicate()
	refused["id"] = "22222222222222222222222222222222"
	refused["gender"] = "nonesuch"
	pid = _keyed_join(reg, 22, _fp(4), refused)
	assert_true(CreationRules.should_offer(reg.creation_of(pid)), "a refused choice leaves the record in none")
	assert_eq(reg.accounts.profile_refusal(pid), "gender", "and names the refusal for the screen")
	assert_eq(reg.roster.character_of_profile(reg.roster.account_of(pid), str(refused["id"])), pid, "the character is still the profile's")
	reg.free()

func _test_join_other_account() -> void:
	var reg := _reg()
	var mine := _keyed_join(reg, 30, _fp(5), P1)
	reg.unbind_peer(30)
	reg.accounts.forget_peer(30)
	var theirs := _keyed_join(reg, 31, _fp(6), P1, mine)
	assert_true(theirs != "" and theirs != mine, "another account presenting the same profile id gets its own character")
	assert_true(reg.roster.account_of(theirs) != reg.roster.account_of(mine), "of its own account")
	assert_eq(reg.roster.character_of_profile(reg.roster.account_of(theirs), str(P1["id"])), theirs, "mapped in its own account")
	assert_true(CreationRules.should_offer(reg.creation_of(theirs)), "the name taken by the other account is refused here")
	reg.free()

# ── xp ───────────────────────────────────────────────────────────────────

func _world_key(base: Dictionary, world: String) -> Dictionary:
	var k := base.duplicate()
	k["world_id"] = world.repeat(32)
	return k

func _test_xp_local_worlds() -> void:
	var key := HostKey.ephemeral()   # the machine's listen-host key, shared by every local world
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var store := DIR + "deltas/"
	_wipe_tree(store)
	DirAccess.make_dir_recursive_absolute(store)
	var host_a := PortabilityHost.new(_world_key(key, "a"), "local", [], "", true)
	var host_b := PortabilityHost.new(_world_key(key, "b"), "local", [], "", true)
	var reg_a := _reg()
	var reg_b := _reg()
	host_a.on_local_bound(reg_a, "pa", fp, [])
	reg_a.add_skill_xp("pa", "Mining", 1500)
	var d := host_a.issue(reg_a, "pa", fp)
	assert_eq(int(d["skillXp"]["Mining"]), 1500, "world A issues the XP earned there")
	assert_true(DeltaStore.store(d, fp, store, "pa", str(P1["id"])), "kept under the profile")
	var presented := DeltaStore.to_present(fp, store, str(P1["id"]))
	host_b.on_local_bound(reg_b, "pb", fp, presented)
	assert_eq(reg_b.get_skill_xp("pb", "Mining"), 1500, "local world B imports A's delta (same key, other world id) under policy local")
	host_b.on_local_bound(reg_b, "pb", fp, presented)
	assert_eq(reg_b.get_skill_xp("pb", "Mining"), 1500, "counted once")
	assert_true(host_b.issue(reg_b, "pb", fp).is_empty(), "B does not issue back what it imported")
	var back := host_a.on_local_bound(reg_a, "pa", fp, presented)
	assert_eq(reg_a.get_skill_xp("pa", "Mining"), 1500, "A skips its own world's delta")
	assert_eq(str(back["refused"][0]["reason"]), CharacterImport.R_OWN, "named as its own")
	var dedicated := PortabilityHost.new(_world_key(key, "c"), "local", [], "", false)
	var reg_c := _reg()
	dedicated.note_presented(5, presented, 500)
	var r := dedicated.on_joined(reg_c, 5, "pc", fp)
	assert_eq(reg_c.get_skill_xp("pc", "Mining"), 0, "a dedicated server with policy local ignores it")
	assert_eq(str(r["reason"]), CharacterImport.R_POLICY, "by its policy")
	var other_host := PortabilityHost.new(HostKey.ephemeral(), "local", [], "", true)
	var reg_d := _reg()
	other_host.on_local_bound(reg_d, "pd", fp, presented)
	assert_eq(reg_d.get_skill_xp("pd", "Mining"), 0, "another machine's listen host keeps its policy")
	_wipe_tree(store)
	for reg in [reg_a, reg_b, reg_c, reg_d]:
		reg.free()

func _test_xp_store_profile() -> void:
	var store := DIR + "store/"
	_wipe_tree(store)
	DirAccess.make_dir_recursive_absolute(store)
	var key := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var d1 := ProgressDelta.make(key, fp, "player_1_2_abcd", { "Mining": 5 }, 1)
	var d2 := ProgressDelta.make(HostKey.ephemeral(), fp, "player_7_7_ffff", { "Mining": 7 }, 1)
	assert_true(DeltaStore.store(d1, fp, store, "player_1_2_abcd", str(P1["id"])), "a delta for one host's character")
	assert_true(DeltaStore.store(d2, fp, store, "player_7_7_ffff", str(P1["id"])), "and another's, both under the profile")
	assert_eq(DeltaStore.load_for(str(P1["id"]), store).size(), 2, "kept in the profile's folder")
	assert_eq(DeltaStore.load_for("player_1_2_abcd", store).size(), 0, "not under the host's character id")
	assert_eq(DeltaStore.to_present(fp, store, str(P1["id"])).size(), 2, "a join with the profile presents them")
	assert_false(DeltaStore.store(d1, fp, store, "player_other", str(P1["id"])), "a delta for another character than ours is still refused")
	_wipe_tree(store)

# ── migration ────────────────────────────────────────────────────────────

func _write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()

func _make_world(base: String, world_name: String, chars: Dictionary) -> String:
	var made := LocalWorlds.create(base, world_name, "12345")
	var dir := str(made["dir"])
	var ids: Array = chars.keys()
	_write_json(dir.path_join("world.json"), { "version": 6, "seed": 123456789012345, "local_player_id": ids[0],
		"roster": { ids[0]: { "characters": ids, "last": ids[0], "played": {} } } })
	for cid: String in ids:
		var c: Dictionary = chars[cid]
		_write_json(dir.path_join(ProfileMigration._player_file(cid)), { "creation": c })
	return dir

const LocalWorlds := preload("res://src/menu/local_worlds.gd")
const I18n := preload("res://src/core/i18n.gd")

func _test_migration() -> void:
	_wipe_tree(DIR)
	var base := DIR + "worlds/"
	var profiles := DIR + "characters/"
	var created := func(n: String) -> Dictionary: return { "state": "created", "name": n, "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }
	var c2 := "player_1_2_" + "b".repeat(32)
	var c3 := "player_1_3_" + "c".repeat(32)
	var w1 := _make_world(base, "One", { ACC: created.call("Akira"), c2: created.call("Bento"), c3: { "state": "none" } })
	var acc2 := "player_2_1_" + "d".repeat(32)
	var w2 := _make_world(base, "Two", { acc2: created.call("Akira") })
	DirAccess.make_dir_recursive_absolute(profiles.path_join(c2))   # c2 holds deltas from before (Phase 230)
	var made := ProfileMigration.run_once(base, "", profiles)
	assert_eq(made.size(), 2, "each created name becomes one profile (the uncreated character none)")
	var by_name := {}
	for p: Dictionary in made:
		by_name[str(p["name"])] = p
		var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(profiles.path_join(str(p["id"])).path_join("profile.json")))
		assert_true(saved is Dictionary and CharacterRoster.valid_profile_id(saved.get("id")) and str(saved["gender"]) == "feminine"
			and int(saved["hairColor"]) == 129 and int(saved["created"]) > 0 and int(saved["last_played"]) > 0, "profile.json holds its fields")
	var akira := str(by_name["Akira"]["id"])
	for pair: Array in [[w1, ACC], [w2, acc2]]:
		var rec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(pair[0]).path_join("world.json")))
		var r := CharacterRoster.new()
		r.from_data(rec["roster"])
		assert_eq(r.character_of_profile(str(pair[1]), akira), str(pair[1]), "the world maps the profile to its character")
		assert_eq(int(rec["seed"]), 123456789012345, "and the record is otherwise unchanged")
	var rec1: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w1.path_join("world.json")))
	var r1 := CharacterRoster.new()
	r1.from_data(rec1["roster"])
	assert_eq(r1.character_of_profile(ACC, str(by_name["Bento"]["id"])), c2, "the second character maps too")
	assert_eq(r1.profile_of_character(ACC, c3), "", "a character never created stays unmapped")
	assert_eq(DeltaStore.origins_of(str(by_name["Bento"]["id"]), profiles), [c2], "its delta folder is the profile's origin")
	assert_eq(ProfileMigration.run_once(base, "", profiles).size(), 0, "it runs once")
	_wipe_tree(DIR)

# ── review ───────────────────────────────────────────────────────────────

func _test_review_key_world() -> void:
	var key := HostKey.ephemeral()   # its world_id K: what every local world signed with before Phase 364
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var old := PortabilityHost.new(key, "local", [], "", false)
	var reg_old := _reg()
	old.on_local_bound(reg_old, "po", fp, [])
	reg_old.add_skill_xp("po", "Mining", 900)
	var d := old.issue(reg_old, "po", fp)
	assert_eq(str(d["worldId"]), str(key["world_id"]), "a pre-364 listen host signs with the key's world id")
	var signing := _world_key(key, "b")
	signing["key_world_id"] = str(key["world_id"])
	var host_b := PortabilityHost.new(signing, "local", [], "", true)
	var reg_b := _reg()
	var r := host_b.on_local_bound(reg_b, "pb", fp, [d])
	assert_eq(reg_b.get_skill_xp("pb", "Mining"), 0, "a menu world does not import the key's own-world delta again")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_OWN, "it is refused as this key's own")
	var imp := CharacterImport.new(str(key["fingerprint"]))
	imp.own_world_id = "b".repeat(32)
	imp.own_worlds = true
	assert_false(imp._other_own_world("xyz"), "a world id that is not well-formed is never another world's")
	for reg in [reg_old, reg_b]:
		reg.free()

func _test_review_guest_policy() -> void:
	var key := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var host_a := PortabilityHost.new(_world_key(key, "a"), "local", [], "", true)
	var reg_a := _reg()
	host_a.on_local_bound(reg_a, "pa", fp, [])
	var big := int(CharacterImport.default_bounds()["maxXpPerDelta"]) + 100
	reg_a.add_skill_xp("pa", "Mining", big)
	var d := host_a.issue(reg_a, "pa", fp)
	var host_b := PortabilityHost.new(_world_key(key, "b"), "local", [], "", true)
	var reg_b := _reg()
	host_b.note_presented(7, [d], 500)
	var r := host_b.on_joined(reg_b, 7, "guest", fp)
	assert_eq(reg_b.get_skill_xp("guest", "Mining"), 0, "a guest presenting the host key's other-world delta gets nothing under local")
	assert_eq(str(r["reason"]), CharacterImport.R_POLICY, "by the policy")
	var open_b := PortabilityHost.new(_world_key(key, "b"), "open", [], "", true)
	var reg_c := _reg()
	open_b.note_presented(8, [d], 500)
	r = open_b.on_joined(reg_c, 8, "guest", fp)
	assert_eq(reg_c.get_skill_xp("guest", "Mining"), 0, "and under open it is held to the per-delta cap")
	assert_eq(str(r["refused"][0]["reason"]), CharacterImport.R_CAP_DELTA, "refused by the cap")
	open_b.on_local_bound(reg_c, "local", fp, [d])
	assert_eq(reg_c.get_skill_xp("local", "Mining"), big, "the host's own local player still imports it past the cap")
	for reg in [reg_a, reg_b, reg_c]:
		reg.free()

func _test_review_world_id() -> void:
	var dir := DIR + "wid/"
	_wipe_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir + "world.json"
	var PW := load("res://src/persistence/persistence_wiring.gd")
	var fresh: String = PW.persist_world_id(path, {})
	assert_eq(HostKey.hex_bytes(fresh, HostKey.WORLD_ID_BYTES).size(), HostKey.WORLD_ID_BYTES, "a fresh world mints a well-formed id")
	assert_eq(PW.persist_world_id(path, {}), fresh, "a world with no record yet keeps it until its first save")
	_write_json(path, { "version": 6, "seed": 77 })
	var rec := { "version": 6, "seed": 77 }
	var id: String = PW.persist_world_id(path, rec)
	assert_eq(id, fresh, "the record adopts the id already kept for the world")
	var on_disk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_eq(str(on_disk.get("world_id", "")), id, "written into the record file at once")
	assert_eq(int(on_disk["seed"]), 77, "the record otherwise unchanged")
	assert_eq(PW.persist_world_id(path, on_disk), id, "a reload keeps the same id")
	_wipe_tree(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	_write_json(path, { "version": 6, "seed": 77 })
	var minted: String = PW.persist_world_id(path, { "version": 6, "seed": 77 })
	var reread: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_eq(PW.persist_world_id(path, reread), minted, "an old record's minted id survives a reload with no save between")
	_wipe_tree(dir)

func _test_review_adopt_origin() -> void:
	var store := DIR + "adopt/"
	_wipe_tree(store)
	DirAccess.make_dir_recursive_absolute(store)
	var key := HostKey.ephemeral()
	var fp := str(PlayerKey.ephemeral()["fingerprint"])
	var remote_char := "player_9_9_" + "e".repeat(32)
	var old := ProgressDelta.make(key, fp, remote_char, { "Mining": 40 }, 1)
	assert_true(DeltaStore.store(old, fp, store, remote_char), "a pre-364 delta kept under the remote host's character id")
	assert_true(ProfileStore_.save(P1.merged({ "created": 1, "last_played": 0 }), store), "the active profile")
	assert_eq(DeltaStore.to_present(fp, store, str(P1["id"])).size(), 0, "the profile does not present it yet")
	assert_true(DeltaStore.adopt_origin(str(P1["id"]), remote_char, store), "the host assigns that id: it becomes an origin")
	assert_eq(DeltaStore.origins_of(str(P1["id"]), store), [remote_char], "recorded")
	assert_eq(DeltaStore.to_present(fp, store, str(P1["id"])).size(), 1, "and presented from then on")
	assert_false(DeltaStore.adopt_origin(str(P1["id"]), remote_char, store), "once")
	assert_true(ProfileStore_.save(P2.merged({ "created": 1, "last_played": 0 }), store), "another profile")
	assert_false(DeltaStore.adopt_origin(str(P1["id"]), str(P2["id"]), store), "a profile's own folder is never an origin")
	assert_false(DeltaStore.adopt_origin(str(P1["id"]), "player_1_1_nothing", store), "nor an id with no deltas")
	_wipe_tree(store)

const ProfileStore_ := preload("res://src/character/profile_store.gd")

func _test_review_remap_name() -> void:
	var reg := _reg()
	var mine := _keyed_join(reg, 40, _fp(8), P1)
	reg.unbind_peer(40)
	reg.accounts.forget_peer(40)
	var again := P1.duplicate()
	again["id"] = "33333333333333333333333333333333"   # P1 deleted on the client, made again with its name
	assert_eq(_keyed_join(reg, 41, _fp(8), again), mine, "the new profile maps the account's character of its name")
	var account: String = reg.roster.account_of(mine)
	assert_eq(reg.roster.character_of_profile(account, str(again["id"])), mine, "mapped to it")
	assert_eq(reg.roster.character_of_profile(account, str(P1["id"])), "", "the old profile's mapping is dropped")
	reg.unbind_peer(41)
	reg.accounts.forget_peer(41)
	var theirs_profile := P1.duplicate()
	theirs_profile["id"] = "44444444444444444444444444444444"
	var theirs := _keyed_join(reg, 42, _fp(9), theirs_profile)
	assert_true(theirs != mine and reg.roster.account_of(theirs) != account, "another account never gets that character")
	assert_eq(reg.roster.character_of_profile(account, str(again["id"])), mine, "and the mapping stays")
	reg.free()
