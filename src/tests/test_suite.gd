extends "res://src/tests/test_support.gd"
## Self-contained automated test suite: the runner.
##
## The tests live in `suites/<system>_tests.gd` (one file per system, each extending
## `test_support.gd`, which holds the shared helpers, fixtures and assertions). This node loads
## every suite file, runs each one's `register()` (a list of `_run_test` calls) and adds up the
## results. Summary is printed to the Godot output log.
##
## Run from game_root by instantiating this node and calling run().
##
## `-- --test-filter=<substring>` runs only the tests whose registered name contains the
## substring; the unregistered-test audit and the orphan check still run.

## Every suite file, in run order. A new `suites/*_tests.gd` is listed here (the audit below
## fails the run when one exists on disk but is missing from this list).
const SUITES: Array[String] = [
	"res://src/tests/suites/bounded_state_tests.gd",
	"res://src/tests/suites/dig_brush_tests.gd",
	"res://src/tests/suites/backup_tests.gd",
	"res://src/tests/suites/backup_review_tests.gd",   # #930
	"res://src/tests/suites/unreadable_world_tests.gd",
	"res://src/tests/suites/profile_host_tests.gd",
	"res://src/tests/suites/friends_list_tests.gd",
	"res://src/tests/suites/character_look_tests.gd",
	"res://src/tests/suites/boulders_tests.gd",
	"res://src/tests/suites/roads_tests.gd",
	"res://src/tests/suites/ground_cover_tests.gd",
	"res://src/tests/suites/ground_shaping_tests.gd",
	"res://src/tests/suites/camera_clearance_tests.gd",
	"res://src/tests/suites/surface_probe_tests.gd",
	"res://src/tests/suites/equipment_trait_tests.gd",
	"res://src/tests/suites/gear_tier_tests.gd",
	"res://src/tests/suites/window_shortcut_tests.gd",
	"res://src/tests/suites/interact_key_tests.gd",
	"res://src/tests/suites/character_window_tests.gd",
	"res://src/tests/suites/title_tests.gd",
	"res://src/tests/suites/packet_codec_tests.gd",
	"res://src/tests/suites/menu_tests.gd",
	"res://src/tests/suites/menu_character_tests.gd",
	"res://src/tests/suites/one_world_tests.gd",
	"res://src/tests/suites/smooth_ground_tests.gd",
	"res://src/tests/suites/terrain_material_tests.gd",
	"res://src/tests/suites/text_focus_tests.gd",
	"res://src/tests/suites/pause_menu_tests.gd",
	"res://src/tests/suites/window_focus_tests.gd",
	"res://src/tests/suites/window_rules_tests.gd",   # Phase 328
	"res://src/tests/suites/chest_window_tests.gd",   # Phase 365
	"res://src/tests/suites/options_tests.gd",
	"res://src/tests/suites/pointer_tests.gd",
	"res://src/tests/suites/debt_burn_iv_tests.gd",
	"res://src/tests/suites/item_details_tests.gd",
	"res://src/tests/suites/work_skills_tests.gd",
	"res://src/tests/suites/combat_xp_tests.gd",
	"res://src/tests/suites/gathering_skills_tests.gd",
	"res://src/tests/suites/stone_tools_tests.gd",
	"res://src/tests/suites/newcomer_grounds_tests.gd",
	"res://src/tests/suites/loose_item_visual_tests.gd",
	"res://src/tests/suites/loose_biome_tests.gd",
	"res://src/tests/suites/terrain_tests.gd",
	"res://src/tests/suites/hydrology_tests.gd",
	"res://src/tests/suites/bed_tests.gd",
	"res://src/tests/suites/mount_tests.gd",
	"res://src/tests/suites/vehicle_tests.gd",   # Phase 234
	"res://src/tests/suites/vehicle_net_tests.gd",
	"res://src/tests/suites/jump_input_tests.gd",
	"res://src/tests/suites/structure_tests.gd",
	"res://src/tests/suites/structure_limits_tests.gd",
	"res://src/tests/suites/build_piece_tests.gd",
	"res://src/tests/suites/build_ghost_tests.gd",
	"res://src/tests/suites/chest_tests.gd",
	"res://src/tests/suites/fishing_tests.gd",
	"res://src/tests/suites/farming_tests.gd",   # Phase 338
	"res://src/tests/suites/consumable_tests.gd",   # Phase 341
	"res://src/tests/suites/writing_tests.gd",
	"res://src/tests/suites/barber_tests.gd",
	"res://src/tests/suites/creature_exact_tests.gd",
	"res://src/tests/suites/tutorial_runtime_tests.gd",
	"res://src/tests/suites/tutorial_chest_tests.gd",
	"res://src/tests/suites/work_bar_tests.gd",
	"res://src/tests/suites/terrain_stream_tests.gd",
	"res://src/tests/suites/terrain_lod_tests.gd",
	"res://src/tests/suites/terrain_csg_tests.gd",
	"res://src/tests/suites/planet_bake_tests.gd",
	"res://src/tests/suites/bake_boot_tests.gd",
	"res://src/tests/suites/bake_transfer_tests.gd",
	"res://src/tests/suites/lod_rings_tests.gd",
	"res://src/tests/suites/chunk_cache_tests.gd",
	"res://src/tests/suites/chunk_disk_cache_tests.gd",
	"res://src/tests/suites/voxel_ray_tests.gd",
	"res://src/tests/suites/horizon_tests.gd",
	"res://src/tests/suites/bands_tests.gd",
	"res://src/tests/suites/voxel_tests.gd",
	"res://src/tests/suites/persistence_tests.gd",
	"res://src/tests/suites/networking_tests.gd",
	"res://src/tests/suites/party_name_tests.gd",
	"res://src/tests/suites/ui_tests.gd",
	"res://src/tests/suites/animation_tests.gd",
	"res://src/tests/suites/body_layer_tests.gd",
	"res://src/tests/suites/fight_readout_tests.gd",
	"res://src/tests/suites/work_anim_tests.gd",
	"res://src/tests/suites/work_mark_tests.gd",
	"res://src/tests/suites/death_tests.gd",
	"res://src/tests/suites/combat_net_tests.gd",
	"res://src/tests/suites/loot_net_tests.gd",
	"res://src/tests/suites/pickup_visual_tests.gd",
	"res://src/tests/suites/gathered_tests.gd",
	"res://src/tests/suites/gesture_tests.gd",
	"res://src/tests/suites/held_item_tests.gd",
	"res://src/tests/suites/remote_body_tests.gd",
	"res://src/tests/suites/remote_motion_tests.gd",
	"res://src/tests/suites/harvest_tests.gd",
	"res://src/tests/suites/attribute_tests.gd",
	"res://src/tests/suites/creation_tests.gd",
	"res://src/tests/suites/tutorial_tests.gd",
	"res://src/tests/suites/creation_runtime_tests.gd",
	"res://src/tests/suites/character_roster_tests.gd",
	"res://src/tests/suites/carcass_tests.gd",
	"res://src/tests/suites/character_tests.gd",
	"res://src/tests/suites/creature_tests.gd",
	"res://src/tests/suites/creature_path_tests.gd",
	"res://src/tests/suites/creature_body_tests.gd",
	"res://src/tests/suites/creature_ground_tests.gd",
	"res://src/tests/suites/settle_tests.gd",
	"res://src/tests/suites/economy_tests.gd",
	"res://src/tests/suites/trade_request_tests.gd",
	"res://src/tests/suites/player_menu_tests.gd",
	"res://src/tests/suites/settlement_tests.gd",
	"res://src/tests/suites/settlement_project_tests.gd",
	"res://src/tests/suites/settlement_specialty_tests.gd",
	"res://src/tests/suites/clan_tests.gd",
	"res://src/tests/suites/world_tests.gd",
	"res://src/tests/suites/runner_tests.gd",
	"res://src/tests/suites/stress_tests.gd",
	"res://src/tests/suites/crowd_tests.gd",
	"res://src/tests/suites/native_tests.gd",
	"res://src/tests/suites/admin_tests.gd",
	"res://src/tests/suites/flight_tests.gd",
	"res://src/tests/suites/content_locale_tests.gd",
	"res://src/tests/suites/tech_tree_tests.gd",           # Phase 270
	"res://src/tests/suites/skill_wheel_tests.gd",         # Phase 271
	"res://src/tests/suites/skill_focus_tests.gd",         # Phase 272
	"res://src/tests/suites/xp_sign_tests.gd",             # Phase 373
	"res://src/tests/suites/station_placement_tests.gd",   # Phase 268
	"res://src/tests/suites/crafting_window_tests.gd",   # Phase 269
	"res://src/tests/suites/predicted_edit_tests.gd",   # Phase 263
	"res://src/tests/suites/dig_refusal_tests.gd",   # Phase 325
	"res://src/tests/suites/audio_tests.gd",   # Phase 275
	"res://src/tests/suites/sound_wiring_tests.gd",   # Phase 276
	"res://src/tests/suites/tree_model_tests.gd",   # Phase 283
	"res://src/tests/suites/discovery_tests.gd",   # Phase 297
	"res://src/tests/suites/registry_tests.gd",   # Phase 298
	"res://src/tests/suites/registry_signing_tests.gd",   # Phase 299
	"res://src/tests/suites/host_tls_tests.gd",   # Phase 323
	"res://src/tests/suites/join_key_tests.gd",   # Phase 228
	"res://src/tests/suites/motion_guard_tests.gd",   # Phase 385
	"res://src/tests/suites/key_backup_tests.gd",   # Phase 337
	"res://src/tests/suites/character_import_tests.gd",   # Phase 230
	"res://src/tests/suites/disconnect_save_tests.gd",   # Phase 386
	"res://src/tests/suites/moderation_tests.gd",   # Phase 344
]
## A suite file may not outgrow this (Phase 133): split it by system instead.
const MAX_SUITE_LINES := 3000
## Phase 154 — no non-test `.gd` under `src/` is longer than this. Files named here are exempt;
## the list is empty and stays that way (split the file instead).
const MAX_SOURCE_LINES := 1500
const SOURCE_LINE_ALLOW_LIST: Array = []
## Phase 257 — a file within this many lines of the cap says, in its first `HEADER_LINES` lines, which split is planned.
const SPLIT_MARGIN := 50
const HEADER_LINES := 40
const SPLIT_MARKER := "Planned split:"
const SUITE_DIR := "res://src/tests/suites"
const FILTER_ARG := "--test-filter="

## The filter value in a user-arg list, or "" when absent.
static func filter_from_args(args: PackedStringArray) -> String:
	for a in args:
		if a.begins_with(FILTER_ARG):
			return a.substr(FILTER_ARG.length())
	return ""

## Names of `_test_*` methods defined on `suite` but never passed to `_run_test`.
static func unregistered_tests(suite: Object, registered: Dictionary) -> Array:
	var out: Array = []
	for m in suite.get_method_list():
		var method_name: String = str(m.get("name", ""))
		if method_name.begins_with("_test_") and not registered.has(method_name):
			out.append(method_name)
	return out

## Every `.gd` file under `dir` (recursive, `src/tests` excluded when `skip_tests`) with more than
## `cap` lines and not in `allow`, as "path (lines)" strings.
static func oversized_source_files(dir: String, cap: int, allow: Array, skip_tests: bool = true) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".gd") or allow.has(f):
			continue
		var lines := FileAccess.get_file_as_string(dir.path_join(f)).trim_suffix("\n").split("\n").size()
		if lines > cap:
			out.append("%s (%d)" % [dir.path_join(f), lines])
	for d in DirAccess.get_directories_at(dir):
		if skip_tests and d == "tests":
			continue
		out.append_array(oversized_source_files(dir.path_join(d), cap, allow, skip_tests))
	return out

## Phase 257 — the names and headroom audit. Lists, as "path (reason)", every non-test `.gd` under `dir` whose
## name matches `_part_<n>` or ends in a digit (a file is named for its responsibility, not its slice number), and
## every one within `margin` lines of `cap` whose first `HEADER_LINES` lines lack `SPLIT_MARKER` (a file that
## close to the cap must say which split is planned for it).
static func misnamed_source_files(dir: String, cap: int, margin: int = SPLIT_MARGIN, skip_tests: bool = true) -> Array:
	var out: Array = []
	var digit_end := RegEx.create_from_string("[0-9]$")
	var part_name := RegEx.create_from_string("_part_[0-9]+")
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".gd"):
			continue
		var path := dir.path_join(f)
		var stem := f.trim_suffix(".gd")
		if part_name.search(stem) != null or digit_end.search(stem) != null:
			out.append("%s (named by number, name it for what it does)" % path)
			continue
		var text := FileAccess.get_file_as_string(path)
		var all_lines := text.trim_suffix("\n").split("\n")
		var header := "\n".join(all_lines.slice(0, HEADER_LINES))
		if all_lines.size() > cap - margin and not header.contains(SPLIT_MARKER):
			out.append("%s (%d lines, within %d of the cap: its header must say `%s`)" % [path, all_lines.size(), margin, SPLIT_MARKER])
	for d in DirAccess.get_directories_at(dir):
		if skip_tests and d == "tests":
			continue
		out.append_array(misnamed_source_files(dir.path_join(d), cap, margin, skip_tests))
	return out

## `.gd` files in the suite directory that `SUITES` does not list.
static func unlisted_suite_files() -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(SUITE_DIR):
		if f.ends_with("_tests.gd") and not SUITES.has(SUITE_DIR.path_join(f)):
			out.append(f)
	return out

## The failure line for a filter that matched nothing, or "" when the run is fine.
static func empty_filter_error(filter: String, ran: int, registered: int) -> String:
	if filter != "" and ran == 0:
		return "--test-filter=%s matched none of the %d registered tests" % [filter, registered]
	return ""

func run() -> void:
	print("\n╔══════════════════════════════════════╗")
	print("║       Project Nihon — Test Suite     ║")
	print("╚══════════════════════════════════════╝\n")
	Diag.quiet = true
	pin_legacy_world()   # Phase 238: the suite runs on a pre-238 world unless a test asks for the new planet
	# Phase 131 — the suite reads English text and must not see the developer's saved language.
	LocaleSettingsScript.settings_path = "user://test_settings_suite.json"
	TranslationServer.set_locale("en")
	# Phase 363 — most tests dig soil and fell trees by hand to test something else than tools; the tests of the
	# tools-only rule turn it back on for their own slices.
	preload("res://src/terrain/voxel_edit.gd").shovel_only_default = false
	TreeSlice.axe_only_default = false
	var filter := filter_from_args(OS.get_cmdline_user_args())
	if filter != "":
		print("Test filter: '%s'" % filter)

	var suites: Array = []
	for path in SUITES:
		var suite: Node = (load(path) as GDScript).new()
		suite.name = path.get_file().get_basename()
		suite.test_filter = filter
		add_child(suite)
		suites.append(suite)
		suite.register()

	# Self-check: the _run_test lists are manual, so a test function can be written but
	# forgotten from its list. Fail loudly instead of silently dropping it: any _test_* method in
	# any suite file that is not registered fails the run. Same for a suite file not in SUITES.
	for suite in suites:
		for method_name in unregistered_tests(suite, suite._registered_names):
			push_error("TestSuite: '%s' (%s) is defined but never registered — add it to the _run_test list" % [method_name, suite.name])
			_fail += 1
	for f in unlisted_suite_files():
		push_error("TestSuite: suites/%s is not listed in SUITES" % f)
		_fail += 1

	var ran := 0
	var registered := 0
	for suite in suites:
		ran += suite._ran
		registered += suite._registered
	var empty_error := empty_filter_error(filter, ran, registered)
	if empty_error != "":
		push_error("TestSuite: " + empty_error)
		_fail += 1

	# Phase 84 — the LAST check. Nothing here waits a frame (`--quit` ends the boot before one
	# lands), so every test frees what it made with `free()`, and a `queue_free` the code under
	# test made is freed by the test too. A node left parentless shows up in the engine's count.
	_assert_no_orphan_nodes()

	for suite in suites:
		_pass += suite._pass
		_fail += suite._fail
	Diag.quiet = false
	var total := _pass + _fail
	print("\n────────────────────────────────────────")
	print("Tests: %d registered, %d run%s" % [registered, ran, "" if filter == "" else " (filter '%s')" % filter])
	print("Results: %d/%d passed  (%d failed)" % [_pass, total, _fail])
	if _fail == 0:
		print("All tests passed ✓")
	else:
		push_error("TestSuite: %d test(s) FAILED" % _fail)
	print("────────────────────────────────────────\n")

	# Every test slice is torn down with .free() (immediate, not queue_free's
	# end-of-frame deferral) right after its assertions, so it is gone — and
	# disconnected from the shared GameBus — before the next test runs. Without
	# that, dozens of freed-in-name-only slices would stay alive and connected
	# through the whole suite and into game_root's world boot, re-running saves,
	# loads, crafts and chunk builds against production emissions.
	for suite in suites:
		remove_child(suite)
		suite.free()
