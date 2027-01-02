extends "res://src/core/wiring.gd"
## Phase 223 — the main menu's glue: whether a boot opens it, what its choice sets on the root, and the
## way back to it when a join started from it fails. `root` is the GameRoot that owns the slices.
##
## A boot with none of MENU_SKIP_ARGS (a player launching the game) opens the menu and builds no world;
## `GameRoot._build_and_boot` runs only once the menu asks for a world or a server. Every flag CI and
## the tools pass skips the menu, so those boots are what they were before it.

const InputBinds := preload("res://src/ui/input_binds.gd")
const GameSettings := preload("res://src/core/game_settings.gd")
const RegistryWire := preload("res://src/networking/registry_wire.gd")
const CharacterImport := preload("res://src/networking/character_import.gd")
const MainMenu := preload("res://src/menu/main_menu.gd")
const LocalWorlds := preload("res://src/menu/local_worlds.gd")
const ProfileMigration := preload("res://src/character/profile_migration.gd")
const NativeBuilder := preload("res://src/terrain/native_builder.gd")
const LocaleSettings := preload("res://src/core/locale_settings.gd")
const PersistenceSlice := preload("res://src/persistence/persistence_slice.gd")
const RecentServers := preload("res://src/menu/recent_servers.gd")
const CreationRules := preload("res://src/character/creation_rules.gd")

## The explored map of a boot that is not a menu world (a client, the pre-menu save): one folder, per seed.
const SHARED_REVEALED_DIR := "user://saves/client"

## The boot user args that skip the main menu: every role and run flag CI and the tools pass.
const MENU_SKIP_ARGS := ["--server", "--client", "--run-tests", "--quit-after-boot", "--playtest-bot",
	"--net-harness", "--friend", "--stress-bots", "--stress-host", "--stress-watch", "--registry", "--bake-planet"]

## Phase 224 (#599) — `--menu-join <addr>`: the net harness's third process. It is NOT a menu-skip flag: the
## boot opens the real main menu, then joins `addr` through the menu's own path (`MainMenu.join_choice` →
## `start`), prints MENU_JOINED_LINE once the world snapshot arrived and quits 0 a few seconds later (so the
## host sees it report a position); a join that fails or times out quits 1.
const MENU_JOIN_ARG := "--menu-join"
const MENU_JOINED_LINE := "[Menu] joined from the main menu"
const MENU_JOIN_TIMEOUT := 120.0
const MENU_JOIN_SETTLE := 6.0
## Phase 364 — the harness menu join's profile name, and the line it prints when the host still owed a creation.
const MENU_JOIN_PROFILE_NAME := "Menuka"
const MENU_JOIN_CREATION_LINE := "[Menu] menu join was offered the creation screen"
var _menu_join_active: bool = false
var _menu_join_done: bool = false

## The user args the menu decision reads; the suite sets it to boot "with no args".
var boot_args_override: Variant = null
## A catalog key the menu shows on open (a failed join's reason), set by `main.gd`.
var notice: String = ""
## #706 — the notice key's params (a build refusal names the host's version and this one's).
var notice_args: Array = []
var menu: MainMenu = null
## True once the menu started this boot: only then does a failed join return to it.
var from_menu: bool = false
## The local world the menu chose ({dir, seed, name}), applied before the world boot; {} otherwise.
var world: Dictionary = {}
## Phase 224 — set once Exit to main menu or Quit ran, so a second press does not save twice.
var leaving: bool = false

## Phase 224 — the Esc menu's choices (local intents from `UiSlice`).
func _connect_all() -> void:
	connect_bus(GameBus.exit_to_menu_requested, exit_to_menu)
	connect_bus(GameBus.quit_game_requested, quit_game)

static func should_show_main_menu(args: Array) -> bool:
	for a in args:
		if MENU_SKIP_ARGS.has(str(a)):
			return false
	return true

func boot_user_args() -> Array:
	if boot_args_override is Array:
		return boot_args_override
	return Array(OS.get_cmdline_user_args())

## Open the menu when this boot has no boot user args. True when it did (the caller then stops).
func open_if_no_boot_args() -> bool:
	if not should_show_main_menu(boot_user_args()):
		return false
	LocaleSettings.apply_startup()
	GameSettings.apply_startup()   # Phase 225 — saved sound, graphics and look options
	InputBinds.load_binds()   # Phase 346 — the player's own keys over project.godot's
	ProfileMigration.run_once()   # Phase 364 — existing local characters become profiles, once
	root.set_process(false)
	root.set_physics_process(false)
	menu = MainMenu.new()
	menu.name = "MainMenu"
	root.add_child(menu)
	menu.show_notice(notice, notice_args)
	menu.start_requested.connect(start)
	# Phase 277 — the menu's music (cross-fading from the world's track when the player has just left a world);
	# a headless menu (the harness's menu join) stays silent.
	root._audio_wiring.apply_boot_role(false, DisplayServer.get_name() == "headless")
	root._audio_wiring.start_menu_music()
	print("[Menu] main menu open")
	var join_addr := menu_join_address(boot_user_args())
	if join_addr != "":
		_menu_join.call_deferred(join_addr)
	elif boot_user_args().has(MENU_PUBLIC_JOIN_ARG):
		_menu_public_join.call_deferred()
	elif menu_public_find(boot_user_args()) != "":
		_menu_public_find.call_deferred(menu_public_find(boot_user_args()), boot_user_args().has(MENU_PUBLIC_CACHED_ARG))
	return true

static func menu_join_address(args: Array) -> String:
	var i := args.find(MENU_JOIN_ARG)
	return str(args[i + 1]) if i >= 0 and i + 1 < args.size() else ""

## Phase 364 — a `--menu-join` login is not remembered: the harness never lands in the player's own list.
const MENU_JOIN_RECENT := ""

## `--menu-join`: what the Join form's Connect does, from the menu that is open now.
func _menu_join(addr: String) -> void:
	var choice := MainMenu.join_choice(addr, "")
	if not bool(choice["ok"]) or menu == null:
		print("[Menu] menu join refused: %s" % addr)
		root.get_tree().quit(1)
		return
	menu.recent_path = MENU_JOIN_RECENT   # Phase 364: the harness's login never lands in the player's own list
	# Phase 364 — the menu join plays a character profile: the host maps it to a created character, no screen.
	choice["profile"] = { "id": Crypto.new().generate_random_bytes(16).hex_encode(), "name": MENU_JOIN_PROFILE_NAME,
		"gender": "feminine", "hair": "hair_f_bob", "hairColor": 129 }
	_arm_menu_join(MENU_JOIN_TIMEOUT)
	menu.start_requested.emit(choice)

## The harness's menu client is joining: quit 0 a few seconds after the world snapshot arrived, 1 on the timeout.
func _arm_menu_join(timeout_s: float) -> void:
	_menu_join_active = true
	var tree := root.get_tree()
	tree.create_timer(timeout_s).timeout.connect(func() -> void:
		if not _menu_join_done:
			print("[Menu] menu join timed out")
			tree.quit(1))
	# Phase 226 — the headless menu join enters as the account's last character (a first join: a new one).
	GameBus.character_roster_synced.connect(func(peer_id: int, roster: Dictionary) -> void:
		if peer_id == 0:
			GameBus.character_chosen.emit(str(roster.get("last", ""))), CONNECT_ONE_SHOT)
	GameBus.world_snapshot_received.connect(func(_d: Dictionary) -> void:
		if _menu_join_done:
			return
		_menu_join_done = true
		print(MENU_JOINED_LINE)
		tree.create_timer(MENU_JOIN_SETTLE).timeout.connect(func() -> void:
			# Phase 364 — the profile's character entered created: no creation screen was owed.
			if root._menu_profile.is_empty() or CreationRules.is_created(root._creation_wiring.own_state()):
				tree.quit(0)
			else:
				print(MENU_JOIN_CREATION_LINE)
				tree.quit(1)), CONNECT_ONE_SHOT)

## Phase 298 — `--menu-public-join`: the registry harness's client. It opens the Join page's Public servers tab
## (registries from `--registries`) and plays the tab as a player would:
##   1. once at least two servers show with their players and ping, it prints PUBLIC_SHOWN_LINE (the rows follow);
##   2. once one of them leaves the list (the driver stopped that host), it prints PUBLIC_DROPPED_LINE + its name;
##   3. it clicks the first remaining row and joins through the menu, like `--menu-join` (MENU_JOINED_LINE, quit 0).
## Any step not reached within PUBLIC_JOIN_TIMEOUT quits 1.
const MENU_PUBLIC_JOIN_ARG := "--menu-public-join"
const PUBLIC_SHOWN_LINE := "[Menu] public list shows"
const PUBLIC_DROPPED_LINE := "[Menu] public list dropped"
const PUBLIC_JOIN_TIMEOUT := 400.0
const PUBLIC_HARNESS_REFRESH_MS := 3000
const PUBLIC_HARNESS_CACHE := "user://registry-harness/server_list.json"
var _public_seen: Array = []
var _public_stage: int = 0

## Phase 299 — `--menu-public-find <world>`: the registry harness's later clients. With a fresh cache, wait until the
## Public servers tab shows `world` answered and verified, print PUBLIC_FOUND_LINE and quit 0. With
## `--menu-public-cached` the cache the last run saved is kept (every registry may be down): print the tab's notice
## once, then join `world` from the list as soon as its row is joinable (quits as `--menu-join` does).
const MENU_PUBLIC_FIND_ARG := "--menu-public-find"
const MENU_PUBLIC_CACHED_ARG := "--menu-public-cached"
const PUBLIC_FOUND_LINE := "[Menu] public list found"
var _find_name: String = ""
## Phase 299 — the address a menu join is entering, until its world arrives.
var _join_address: String = ""
## Phase 299 — the host key a join from the public list expects its hello to name (hex), "" for any.
var _expected_host_key: String = ""
## Phase 364 — the friend code a menu join used and the menu's recent-servers file: the server is remembered there
## once the login succeeds (the first world snapshot), not on Connect.
var _join_friend: String = ""
var recent_path: String = RecentServers.DEFAULT_PATH
var _find_join: bool = false
var _find_noticed: bool = false

static func menu_public_find(args: Array) -> String:
	var i := args.find(MENU_PUBLIC_FIND_ARG)
	return str(args[i + 1]) if i >= 0 and i + 1 < args.size() else ""

func _menu_public_find(world_name: String, cached: bool) -> void:
	if menu == null:
		root.get_tree().quit(1)
		return
	_find_name = world_name
	_find_join = cached
	menu.public_servers.refresh_ms = PUBLIC_HARNESS_REFRESH_MS
	menu.public_servers.cache_path = PUBLIC_HARNESS_CACHE
	menu.recent_path = PUBLIC_HARNESS_CACHE.get_base_dir() + "/recent_servers.json"
	DirAccess.make_dir_recursive_absolute(PUBLIC_HARNESS_CACHE.get_base_dir())
	if not cached:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PUBLIC_HARNESS_CACHE))
	menu.show_page(MainMenu.PAGE_JOIN)
	menu.show_public_tab()
	_arm_menu_join(PUBLIC_JOIN_TIMEOUT)
	root.get_tree().process_frame.connect(_public_find_step)

func _public_find_step() -> void:
	if menu == null:
		root.get_tree().process_frame.disconnect(_public_find_step)
		return
	if _find_join and not _find_noticed and not menu.public_servers.fetching and menu.public_servers.notice != "":
		_find_noticed = true
		print("[Menu] public notice %s" % menu.public_servers.notice)
	for r in menu.public_rows():
		if str(r["name"]) != _find_name or not bool(r["joinable"]):
			continue
		root.get_tree().process_frame.disconnect(_public_find_step)
		print("%s %s key %s" % [PUBLIC_FOUND_LINE, r["name"], r["fingerprint"]])
		if not _find_join:
			_menu_join_done = true
			root.get_tree().quit(0)
			return
		print("[Menu] joining %s from the cached list" % r["name"])
		var err: String = menu.join_public(r)
		if err != "":
			print("[Menu] public join refused: %s" % err)
			root.get_tree().quit(1)
		return

func _menu_public_join() -> void:
	if menu == null:
		root.get_tree().quit(1)
		return
	menu.public_servers.refresh_ms = PUBLIC_HARNESS_REFRESH_MS
	menu.public_servers.cache_path = PUBLIC_HARNESS_CACHE   # never the player's own cached list or recent servers
	menu.recent_path = PUBLIC_HARNESS_CACHE.get_base_dir() + "/recent_servers.json"
	DirAccess.make_dir_recursive_absolute(PUBLIC_HARNESS_CACHE.get_base_dir())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PUBLIC_HARNESS_CACHE))
	menu.show_page(MainMenu.PAGE_JOIN)
	menu.show_public_tab()
	_arm_menu_join(PUBLIC_JOIN_TIMEOUT)
	root.get_tree().process_frame.connect(_public_join_step)

func _public_join_step() -> void:
	if menu == null:
		root.get_tree().process_frame.disconnect(_public_join_step)
		return
	var rows: Array = menu.public_rows().filter(func(r: Dictionary) -> bool: return bool(r["answered"]))
	var names: Array = rows.map(func(r: Dictionary) -> String: return str(r["name"]))
	if _public_stage == 0 and rows.size() >= 2:
		_public_stage = 1
		_public_seen = names
		print("%s %d" % [PUBLIC_SHOWN_LINE, rows.size()])
		for r in rows:
			print("[Menu] public row %s players %d/%d ping %d ms" % [r["name"], int(r["players"]), int(r["max_players"]), int(r["ping"])])
		return
	if _public_stage == 1:
		var listed: Array = menu.public_servers.entries.map(func(e: Dictionary) -> String: return str(e["world_name"]))
		for n in _public_seen:
			if not listed.has(n):
				_public_stage = 2
				print("%s %s" % [PUBLIC_DROPPED_LINE, n])
				break
		return
	if _public_stage == 2 and not rows.is_empty():
		_public_stage = 3
		root.get_tree().process_frame.disconnect(_public_join_step)
		print("[Menu] joining %s from the public list" % rows[0]["name"])
		var err: String = menu.join_public(rows[0])
		if err != "":
			print("[Menu] public join refused: %s" % err)
			root.get_tree().quit(1)

## The menu's choice → the role fields the boot reads. Re-checked here: it is the player's own input,
## and a host save folder must be one under `user://`.
func apply_choice(choice: Dictionary) -> bool:
	var mode := str(choice.get("mode", ""))
	if mode == "join" or mode == "host":
		root._menu_profile = choice.get("profile", {}) if choice.get("profile", {}) is Dictionary else {}   # Phase 364: the host side checks it
	if mode == "join":
		var checked := MainMenu.join_choice(str(choice.get("address", "")), str(choice.get("friend", "")))
		if not bool(checked["ok"]):
			return false
		root._is_client = true
		root._is_server = false
		root._host_address = str(checked["address"])
		root._friend_code_arg = str(checked["friend"])
		_expected_host_key = str(choice.get("host_key", ""))   # Phase 299: a public row names its key
		world = {}
		return true
	if mode == "host":
		var dir := str(choice.get("dir", ""))
		if not dir.begins_with("user://") or dir.contains("..") or not dir.ends_with("/"):
			return false
		root._is_client = false
		root._is_server = false
		world = { "dir": dir, "seed": int(choice.get("seed", 0)), "name": str(choice.get("name", "")),   # Phase 297: the status answer's name
			"public": bool(choice.get("public", false)),   # Phase 298: "Show in server list"
			"region": RegistryWire.region_of(choice.get("region", "")),
			"import_policy": str(choice.get("import_policy", "local")) if str(choice.get("import_policy", "local")) in CharacterImport.POLICIES else "local",   # Phase 230
			"trusted_hosts": choice.get("trusted_hosts", []) if choice.get("trusted_hosts", []) is Array else [] }
		return true
	return false

## The menu asked for a world or a server: close it and run the boot `_ready` would have run.
func start(choice: Dictionary) -> void:
	if menu == null or not apply_choice(choice):
		return
	from_menu = true
	if str(choice.get("mode", "")) == "join":
		recent_path = menu.recent_path
		_join_friend = str(choice.get("friend", ""))
		_remember_host_key_on_join(str(choice.get("address", "")))
	root._roster_wiring.pick = root._menu_profile.is_empty()   # Phase 226 list only without a Phase 364 profile
	root.remove_child(menu)
	menu.queue_free()
	menu = null
	NativeBuilder.init()
	root.set_process(true)
	root.set_physics_process(true)
	print("[Menu] starting %s" % str(choice.get("mode", "")))
	await root._build_and_boot()

## Phase 299 — once the joined host's world arrives, its recent-server entry remembers the key its hello named, so the
## Join screen can warn when the address later answers for another key. Phase 364: that is also when the server is
## remembered at all (a successful login), up to RecentServers.MAX_ENTRIES.
func _remember_host_key_on_join(address: String) -> void:
	_join_address = address
	connect_bus(GameBus.world_snapshot_received, _remember_host_key)

## Through `connect_bus`, so it goes with this root (`unwire`) when a join fails and the menu comes back.
## A join from the public list was to the host whose signed entry and status answer named `_expected_host_key`: a
## hello that named another key (an address relaying another host's status port, or a host re-keyed since the list
## was fetched) ends the join with `menu.join.fail_host_key` before the world is shown, instead of entering silently.
func _remember_host_key(_d: Dictionary) -> void:
	if _join_address == "" or root == null or not is_instance_valid(root) or root._networking == null:
		return
	var key := str(root._networking._m3.hello_host_key)
	var address := _join_address
	_join_address = ""   # once per join
	if host_key_refusal(_expected_host_key, key) != "":
		print("[Menu] the host's key is not the listed one — leaving")
		var net: Node = root._networking
		join_failed(host_key_refusal(_expected_host_key, key))   # first: the disconnect's own "lost host" is then ignored
		if is_instance_valid(net):
			net.disconnect_all()
		return
	if recent_path == MENU_JOIN_RECENT:
		return
	RecentServers.remember(address, _join_friend, recent_path)
	if key != "":
		RecentServers.remember_key(address, key, recent_path)

## The refusal a join gets when the host's hello named `hello_key` and the list named `expected` (both hex): "" when
## nothing was expected or they match.
static func host_key_refusal(expected: String, hello_key: String) -> String:
	return "" if expected == "" or expected == hello_key else "menu.join.fail_host_key"

## Point the authoritative save at the chosen world and adopt its seed before the world boot (a world
## record on disk still wins, see `PersistenceWiring.load_world_records`). A no-op for any other boot.
func apply_world() -> void:
	if world.is_empty():
		return
	var dir := str(world["dir"])
	root._persistence.server_save_dir = dir
	root._terrain.set_world_seed(int(world["seed"]), false)   # Phase 302: the bake is the boot's (`BakeBoot`, then `load_world_records`)
	if root._minimap != null:
		root._minimap.revealed_dir = revealed_dir_for(dir)
	LocalWorlds.touch(dir)
	print("[Menu] local world %s" % dir)

## Phase 224 (#599) — where a local world keeps this machine's explored map: inside its own folder, so two worlds
## made with the same seed never share one, and deleting the world deletes its map. The pre-menu save keeps the
## shared folder it always used (its explored map is already there).
static func revealed_dir_for(world_dir: String) -> String:
	if world_dir == "" or world_dir == PersistenceSlice.DEFAULT_SERVER_SAVE_DIR:
		return SHARED_REVEALED_DIR
	return world_dir.trim_suffix("/")

## Phase 224 — Exit to main menu from the Esc menu. A listen host writes the world and the explored map first
## (the same save as closing the window); a client has no records to write. `main.gd` then drops this root
## (`close()` disconnects) and opens the main menu on a fresh one.
func exit_to_menu() -> void:
	if leaving:
		return
	leaving = true
	print("[Menu] exit to main menu")
	root.save_before_leave()
	root.menu_return_requested.emit("", [])

## Phase 224 — Quit game from the Esc menu: the window-close path (save, then quit).
func quit_game() -> void:
	if leaving:
		return
	leaving = true
	root.quit_game()

## A join the menu started failed, or lost its host: back to the menu with `reason_key`. A client
## booted with `--client` keeps the old behaviour (it logs and stays).
func join_failed(reason_key: String, args: Array = []) -> void:
	if not from_menu or not root._is_client:
		return
	if _menu_join_active:   # the harness's menu client: a lost host after the join is its normal end
		print("[Menu] menu join ended — %s" % reason_key)
		root.get_tree().quit(menu_join_exit_code(_menu_join_done, reason_key))
		return
	print("[Menu] join failed — %s" % reason_key)
	from_menu = false
	root.menu_return_requested.emit(reason_key, args)

## #706 — the harness's menu client's exit code: 0 after a join, MENU_JOIN_BUILD_REFUSED when the host refused this
## build (another protocol or game version), 1 for any other failure.
const MENU_JOIN_BUILD_REFUSED := 2
const BUILD_REFUSAL_KEYS := ["menu.join.fail_version", "menu.join.fail_protocol_newer", "menu.join.fail_protocol_older"]
static func menu_join_exit_code(joined: bool, reason_key: String) -> int:
	if joined:
		return 0
	return MENU_JOIN_BUILD_REFUSED if BUILD_REFUSAL_KEYS.has(reason_key) else 1

## Before the root is freed for a fresh menu: drop the connection.
func close() -> void:
	root._snapshot_pending = false
	if root._networking != null:
		root._networking.disconnect_all()
