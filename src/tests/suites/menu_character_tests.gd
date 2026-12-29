extends "res://src/tests/test_support.gd"
## Phase 364 — character first: the home page has no join button, Play opens the Characters page (profiles kept on
## this machine by ProfileStore), Create saves a profile through the creation screen and refuses a bad name, Play with
## a profile opens the worlds page with its local worlds and its servers (ping, or "offline" after OFFLINE_MS), the
## menu's choice carries the profile, and a server is remembered on a successful login, not on Connect.

const GameRoot := preload("res://src/core/game_root.gd")
const MainMenu := preload("res://src/menu/main_menu.gd")
const MenuWiring := preload("res://src/menu/menu_wiring.gd")
const RecentServers := preload("res://src/menu/recent_servers.gd")
const ProfileStoreScript := preload("res://src/character/profile_store.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")
const ServerStatus := preload("res://src/networking/server_status.gd")
const I18n := preload("res://src/core/i18n.gd")

const VALID := { "name": "Akira", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }

func register() -> void:
	_run_test("menu (364): profiles save, list newest played first, and skip folders that are not profiles", _test_profile_store)
	_run_test("menu (364): the home page has Play, Options and Quit, no join button", _test_home_no_join)
	_run_test("menu (364): Play opens the characters page; Create saves a profile and refuses a bad name", _test_characters_page)
	_run_test("menu (364): Play with a profile opens the worlds page with worlds and servers; choices carry it", _test_worlds_page)
	_run_test("menu (364): a server row shows its ping, or offline after the timeout", _test_server_ping_offline)
	_run_test("menu (364): a server is remembered on a successful login, not on Connect", _test_remember_on_login)
	_run_test("menu (364): every new key is in both catalog columns", _test_catalog_364)

func _temp_dir(tag: String) -> String:
	var dir := "user://test_menu364_%s_%d/" % [tag, randi()]
	DirAccess.make_dir_recursive_absolute(dir)
	return dir

func _remove(dir: String) -> void:
	for sub in DirAccess.get_directories_at(dir):
		_remove(dir.path_join(sub))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)

func _menu(profiles: String, worlds: String = "") -> MainMenu:
	var menu: MainMenu = MainMenu.new()
	menu.characters.root = profiles
	menu.worlds_base = worlds if worlds != "" else profiles + "worlds/"
	DirAccess.make_dir_recursive_absolute(menu.worlds_base)
	menu.legacy_dir = ""
	menu.recent_path = profiles + "recent.json"
	menu.lan_targets = []   # no broadcast from the suite
	add_child(menu)
	return menu

func _test_profile_store() -> void:
	var root := _temp_dir("store")
	var id := ProfileStoreScript.mint_id()
	assert_true(ProfileStoreScript.valid_id(id), "a minted id is 32 lowercase hex: %s" % id)
	assert_true(ProfileStoreScript.mint_id() != id, "two mints differ")
	for bad in ["", "abc", id.to_upper(), id.left(31), id + "0", "../" + id.left(29), "g".repeat(32)]:
		assert_false(ProfileStoreScript.valid_id(bad), "%s is not an id" % bad)
	var a := ProfileStoreScript.make(VALID, 100)
	assert_true(not a.is_empty() and ProfileStoreScript.valid_id(str(a["id"])), "a valid creation makes a profile")
	assert_true(ProfileStoreScript.make({ "name": "A", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }).is_empty(), "a refused name makes none")
	assert_true(ProfileStoreScript.save(a, root), "it saves")
	var back := ProfileStoreScript.load_profile(str(a["id"]), root)
	assert_eq(back, a, "and reads back the same (round trip)")
	var b := ProfileStoreScript.make({ "name": "Hikari", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }, 200)
	ProfileStoreScript.save(b, root)
	var list := ProfileStoreScript.list(root)
	assert_eq(list.map(func(p: Dictionary) -> String: return str(p["name"])), ["Hikari", "Akira"], "never played: newest created first")
	assert_true(ProfileStoreScript.touch(str(a["id"]), root, 500), "touch marks it played")
	list = ProfileStoreScript.list(root)
	assert_eq(str(list[0]["id"]), str(a["id"]), "the profile played last is first")
	assert_eq(int(list[0]["last_played"]), 500, "with its time")
	# A delta folder (Phase 230), a stray folder and a corrupt or forged profile are not listed.
	var delta_id := ProfileStoreScript.mint_id()
	DirAccess.make_dir_recursive_absolute(root + delta_id)
	var f := FileAccess.open(root + delta_id + "/deltas.json", FileAccess.WRITE)
	f.store_string("[]")
	f.close()
	DirAccess.make_dir_recursive_absolute(root + "stray")
	var forged := ProfileStoreScript.mint_id()
	DirAccess.make_dir_recursive_absolute(root + forged)
	f = FileAccess.open(root + forged + "/profile.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({ "id": str(a["id"]), "name": "Copy", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }))
	f.close()
	var bad_name := ProfileStoreScript.mint_id()
	DirAccess.make_dir_recursive_absolute(root + bad_name)
	f = FileAccess.open(root + bad_name + "/profile.json", FileAccess.WRITE)
	f.store_string("not json")
	f.close()
	assert_eq(ProfileStoreScript.list(root).size(), 2, "only the two profiles are listed")
	assert_true(FileAccess.file_exists(root + delta_id + "/deltas.json"), "the delta folder is left alone")
	assert_eq(ProfileStoreScript.level_of(str(a["id"]), root), 0, "no deltas: level 0")
	assert_false(ProfileStoreScript.remove(delta_id, root), "a folder that is not a profile is not removed")
	assert_true(ProfileStoreScript.remove(str(b["id"]), root), "a profile is removed")
	assert_false(DirAccess.dir_exists_absolute(root + str(b["id"])), "with its folder")
	assert_eq(ProfileStoreScript.choice_of(a), { "id": a["id"], "name": "Akira", "gender": "feminine", "hair": "hair_f_bob", "hairColor": 129, "skinColor": 6, "eyeColor": 225, "eyes": "eyes_bright" },
		"the choice carries id, name and look only")
	_remove(root)

func _test_home_no_join() -> void:
	var dir := _temp_dir("home")
	var menu := _menu(dir)
	var texts: Array = menu._pages[MainMenu.PAGE_HOME].find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	assert_eq(texts, [I18n.t("menu.play"), I18n.t("menu.options"), I18n.t("menu.quit")], "Play, Options and Quit only")
	menu.free()
	_remove(dir)

func _test_characters_page() -> void:
	var dir := _temp_dir("chars")
	var menu := _menu(dir)
	var play: Button = menu._pages[MainMenu.PAGE_HOME].find_children("*", "Button", true, false)[0]
	play.pressed.emit()
	assert_eq(menu.page(), MainMenu.PAGE_CHARACTERS, "Play opens the characters page")
	assert_true(menu.characters._play.disabled, "its Play needs a selection")
	assert_false(menu.characters.play(), "and does nothing without one")
	menu.characters.open_create()
	assert_eq(menu.page(), MainMenu.PAGE_CREATE, "Create opens the creation screen")
	var screen = menu.characters.screen
	assert_true(screen != null and screen.is_inside_tree() and screen.menu_mode, "inside the menu, in menu mode")
	assert_true(screen != null and screen.has_rig(), "with a doll from its own CharacterSlice")
	var intents: Array = []
	var on_intent := func(action: String, _c: Dictionary, _w: String) -> void: intents.append(action)
	GameBus.character_creation_intent.connect(on_intent)
	screen.choice = VALID.duplicate()
	screen.set_name_text("A")
	screen.submit()
	assert_eq(ProfileStoreScript.list(dir).size(), 0, "a refused name saves nothing")
	assert_eq(screen.error_text(), I18n.t(CreationRules.refusal_key("name_length")), "and shows the reason")
	assert_eq(menu.page(), MainMenu.PAGE_CREATE, "on the screen still")
	screen.set_name_text("Akira")
	screen.submit()
	GameBus.character_creation_intent.disconnect(on_intent)
	assert_eq(intents, [], "the menu's screen never sends the in-world intent")
	var saved := ProfileStoreScript.list(dir)
	assert_eq(saved.size(), 1, "a valid creation saves a profile")
	assert_eq(menu.page(), MainMenu.PAGE_CHARACTERS, "and returns to the list")
	assert_true(menu.characters.screen == null and not screen.is_inside_tree() and menu.find_child("CreationDollSlice", true, false) == null,
		"the screen leaves and its slice is freed")
	menu.characters.flush()
	assert_false(is_instance_valid(screen), "the screen is freed on the next frame")
	if saved.size() == 1:
		assert_eq(menu.characters.selected(), str(saved[0]["id"]), "with the new profile selected")
		assert_eq(str(saved[0]["name"]), "Akira", "named as typed")
	assert_false(menu.characters._play.disabled, "Play is enabled")
	assert_eq(menu.characters._list.get_child_count(), 1, "one row")
	# Phase 364 review — one name, one local profile (hosts map a profile to a character by its name).
	menu.characters.open_create()
	var dup = menu.characters.screen
	dup.choice = VALID.duplicate()
	dup.set_name_text("akira")
	dup.submit()
	assert_eq(ProfileStoreScript.list(dir).size(), 1, "a name another profile has (case aside) saves nothing")
	assert_eq(dup.error_text(), I18n.t(CreationRules.refusal_key(ProfileStoreScript.R_NAME_PROFILE)), "and names the refusal")
	assert_true(ProfileStoreScript.name_in_use("Akira", dir), "the name is in use")
	assert_false(ProfileStoreScript.name_in_use("Akira", dir, str(saved[0]["id"]) if saved.size() == 1 else ""), "but not by the profile itself")
	dup.back()
	menu.characters.flush()
	# Back from the screen saves nothing and frees it.
	menu.characters.open_create()
	menu.characters.screen.back()
	assert_eq(menu.page(), MainMenu.PAGE_CHARACTERS, "Back closes the screen")
	assert_true(menu.characters.screen == null, "and closes it")
	assert_eq(ProfileStoreScript.list(dir).size(), 1, "saving nothing")
	# Delete asks first.
	var id := menu.characters.selected()
	menu.characters.request_delete()
	assert_eq(menu.page(), MainMenu.PAGE_CONFIRM_CHARACTER, "Delete asks for a confirmation")
	menu.characters.cancel_delete()
	assert_eq(ProfileStoreScript.list(dir).size(), 1, "Cancel keeps it")
	menu.characters.request_delete(id)
	assert_true(menu.characters.confirm_delete(), "a confirmed delete removes it")
	assert_eq(ProfileStoreScript.list(dir).size(), 0, "the list is empty")
	assert_eq(menu.characters.selected(), "", "and nothing is selected")
	menu.free()
	_remove(dir)

func _test_worlds_page() -> void:
	var dir := _temp_dir("worlds")
	var menu := _menu(dir)
	var p := ProfileStoreScript.make(VALID, 1)
	ProfileStoreScript.save(p, dir)
	RecentServers.remember("10.9.9.9:7000", "", menu.recent_path, 5)
	menu.create_world("Alpha", "11")
	menu.show_page(MainMenu.PAGE_CHARACTERS)
	menu.characters.select(str(p["id"]))
	assert_true(menu.characters.play(), "Play with a profile")
	assert_eq(menu.page(), MainMenu.PAGE_PLAY, "opens the worlds page")
	assert_eq(menu._world_list.get_child_count(), 1, "listing the local world")
	assert_eq(menu._recent_list.get_child_count(), 1, "and the server logged into")
	assert_true(menu._lan_list != null and menu._pages[MainMenu.PAGE_PLAY].is_ancestor_of(menu._lan_list), "and the LAN servers on the same page")
	assert_true(menu._pages[MainMenu.PAGE_PLAY].is_ancestor_of(menu._recent_list), "the servers are on the worlds page")
	var chosen: Array = []
	menu.start_requested.connect(func(c: Dictionary) -> void: chosen.append(c))
	assert_true(menu.play_world("alpha"), "a local world plays")
	var want := ProfileStoreScript.choice_of(p)
	if chosen.size() == 1:
		assert_eq(chosen[0]["profile"], want, "the host choice carries the profile")
	assert_true(int(ProfileStoreScript.load_profile(str(p["id"]), dir)["last_played"]) > 0, "which is marked played")
	(menu._recent_list.get_child(0).get_child(0) as Button).pressed.emit()
	assert_eq(chosen.size(), 2, "a server row joins on click")
	if chosen.size() == 2:
		assert_eq(str(chosen[1]["mode"]), "join", "as a join")
		assert_eq(str(chosen[1]["address"]), "10.9.9.9:7000", "of that server")
		assert_eq(chosen[1]["profile"], want, "carrying the profile")
	# Add server opens the old join form, whose Back returns to the worlds page.
	menu.show_page(MainMenu.PAGE_JOIN)
	assert_true(menu._address_edit.is_visible_in_tree(), "Add server shows the address form")
	var back: Button = menu._pages[MainMenu.PAGE_JOIN].get_children().filter(func(n: Node) -> bool: return n is Button)[-1]
	back.pressed.emit()
	assert_eq(menu.page(), MainMenu.PAGE_PLAY, "its Back returns to the worlds page")
	var wback: Button = menu._pages[MainMenu.PAGE_PLAY].get_children().filter(func(n: Node) -> bool: return n is Button)[-1]
	wback.pressed.emit()
	assert_eq(menu.page(), MainMenu.PAGE_CHARACTERS, "the worlds page's Back returns to the characters")
	# The root keeps what the choice carried for the host side.
	var root: GameRoot = GameRoot.new()
	assert_true(root._menu_wiring.apply_choice({ "mode": "host", "dir": "user://worlds/alpha/", "seed": 9, "profile": want }), "applied")
	assert_eq(root._menu_profile, want, "the root keeps the profile")
	root._menu_wiring.apply_choice({ "mode": "join", "address": "10.0.0.2", "profile": "not a dict" })
	assert_eq(root._menu_profile, {}, "a profile that is not a dictionary is none")
	root.free()
	menu.free()
	_remove(dir)

func _test_server_ping_offline() -> void:
	var dir := _temp_dir("ping")
	var menu := _menu(dir)
	RecentServers.remember("10.9.9.8:7000", "", menu.recent_path, 4)
	RecentServers.remember("10.9.9.9:7000", "", menu.recent_path, 5)
	menu.show_page(MainMenu.PAGE_PLAY)
	assert_eq(menu.ping_text("10.9.9.9:7000"), "", "nothing while it is asked")
	var st := { "players": 1, "max_players": 8, "world_name": "W", "protocol": ServerStatus.PROTOCOL_VERSION, "game_port": 7000, "game_version": "" }
	menu.apply_answers([{ "key": "recent:10.9.9.9:7000", "ip": "10.9.9.9", "rtt_ms": 42, "status": st }])
	assert_eq(menu.ping_text("10.9.9.9:7000"), I18n.t("menu.join.ping", ["42"]), "an answer shows its ping")
	menu.expire_pings(menu._recent_asked_ms + MainMenu.OFFLINE_MS - 1)
	assert_eq(menu.ping_text("10.9.9.8:7000"), "", "not offline before the timeout")
	menu.expire_pings(menu._recent_asked_ms + MainMenu.OFFLINE_MS)
	assert_eq(menu.ping_text("10.9.9.8:7000"), I18n.t("menu.servers.offline"), "offline after it")
	assert_eq(menu.ping_text("10.9.9.9:7000"), I18n.t("menu.join.ping", ["42"]), "the one that answered keeps its ping")
	var row: Button = menu._recent_list.get_child(1).get_child(0)
	assert_false(row.disabled, "an offline server is still joinable")
	menu.show_page(MainMenu.PAGE_CHARACTERS)
	assert_true(menu._probe == null, "leaving the worlds page stops it")
	menu.free()
	_remove(dir)

func _test_remember_on_login() -> void:
	var dir := _temp_dir("login")
	var menu := _menu(dir)
	assert_eq(menu.request_join("10.0.0.5", ""), "", "Connect")
	assert_eq(RecentServers.load_list(menu.recent_path), [], "does not remember the server")
	menu.free()
	var root: GameRoot = GameRoot.new()
	var w: MenuWiring = root._menu_wiring
	w.recent_path = dir + "recent.json"
	w._join_friend = ""
	w._remember_host_key_on_join("10.0.0.5")
	# A world snapshot is the successful login: the entry is written then.
	var net: NetworkingSlice = NetworkingSlice.new()
	net._m3.hello_host_key = "ab".repeat(32)
	root._networking = net
	w._remember_host_key({})
	var list := RecentServers.load_list(w.recent_path)
	assert_true(list.size() == 1 and str(list[0]["address"]) == "10.0.0.5", "the first snapshot remembers it")
	if list.size() == 1:
		assert_eq(str(list[0].get("key", "")), "ab".repeat(32), "with the key its hello named")
	for i in 20:
		RecentServers.remember("h%d.example" % i, "", w.recent_path, 10 + i)
	assert_eq(RecentServers.load_list(w.recent_path).size(), 16, "up to 16 servers are kept")
	root._networking = null
	net.free()
	w.unwire()
	root.free()
	_remove(dir)

func _test_catalog_364() -> void:
	var cats: Dictionary = I18n.parse_csv("res://locale/ui.csv")["catalog"]
	var keys := ["menu.character.title", "menu.character.play", "menu.character.create", "menu.character.delete",
		"menu.character.delete_confirm", "menu.character.delete_yes", "menu.character.none", "menu.character.row",
		"menu.character.row_never", "menu.character.error_write", "menu.servers.title", "menu.servers.add",
		"menu.servers.offline", "creation.save", "creation.refuse.name_profile"]
	for loc in ["en", "pt_BR"]:
		for k in keys:
			assert_true((cats.get(loc, {}) as Dictionary).has(k), "%s has %s" % [loc, k])
	assert_false((cats.get("en", {}) as Dictionary).has("menu.join"), "the home page's join key is gone")
