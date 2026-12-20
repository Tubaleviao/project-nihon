extends "res://src/tests/test_support.gd"
## Phase 276 — the first sounds wired in. Every wired event fires through the registry (`Sound.trace`, the plans
## `play` resolved; nothing here listens to output): the dig and the tool strike, pickups, a creature's attack on
## the host and on a client, footsteps, the ambience and the music, a button click and the window open/close.
## Each plays on its event's bus, one the volume options set. The footstep surface follows the ground underfoot;
## loops cross-fade; a dedicated server or a headless boot plays nothing and wires nothing. Positions hold under a
## shifted scene origin and a sound past its `maxDistance` is culled; a rider plays no footsteps; a refused loose pick
## is silent; a music file that does not load is retried with a back-off.

const SoundEvents := preload("res://src/audio/sound_events.gd")
const AudioWiring := preload("res://src/audio/audio_wiring.gd")
const GameSettings := preload("res://src/core/game_settings.gd")
const MountSlice := preload("res://src/creature/mount_slice.gd")

func register() -> void:
	_run_test("sound wiring: the dig, the tool strike and pickups fire their events", _test_dig_strike_pickup)
	_run_test("sound wiring: a creature's swing plays its attack at the creature, on the host and on a client", _test_creature_attack)
	_run_test("sound wiring: a footstep, the ambience and the music fire through the registry", _test_footstep_ambience_music)
	_run_test("sound wiring: a button clicks and a window opens and closes through the shared hooks", _test_ui_hooks)
	_run_test("sound wiring: every wired event plays on a bus the volume options set", _test_wired_buses)
	_run_test("sound wiring: the footstep surface follows the ground underfoot", _test_footstep_surface)
	_run_test("sound wiring: footsteps fall once per stride, only on the ground", _test_step_cadence)
	_run_test("sound player: one-shots are capped per event", _test_polyphony_cap)
	_run_test("sound wiring: a loop channel cross-fades and fades out", _test_loop_channels)
	_run_test("sound wiring: a dedicated server or a headless boot plays and wires nothing", _test_server_silent)
	_run_test("sound wiring: under a shifted scene origin the dig, the strike and a swing land at world + offset", _test_shifted_origin)
	_run_test("sound wiring: a 3D sound past its event's maxDistance from the listener is culled", _test_max_distance_cull)
	_run_test("sound wiring: no footsteps while the local player rides a mount", _test_no_steps_mounted)
	_run_test("sound wiring: a loose pick sounds only once the host confirms it", _test_loose_pick_confirmed)
	_run_test("sound wiring: a disabled Sound retries nothing", _test_refresh_disabled)
	_run_test("sound wiring: a music file that does not load backs off, without touching the rng", _test_music_back_off)
	_run_test("sound wiring: a failed ambience load is not retried and clears on a biome change", _test_ambience_failed)
	_run_test("sound wiring: a strike resets the work action to mine", _test_work_action_reset)
	_run_test("sound wiring: #714 a work strike is heard at the worker, the own tool's hit or a dig", _test_work_strike)
	_run_test("sound wiring: Phase 277 a remote player walking fires its footsteps at its feet", _test_remote_footsteps)
	_run_test("sound wiring: Phase 277 a remote player out of range or teleporting fires none", _test_remote_footsteps_skipped)
	_run_test("sound wiring: Phase 277 a step on a slope above the fabric's threshold is stone", _test_slope_surface)
	_run_test("sound wiring: Phase 277 the menu plays its track and cross-fades to and from the world's", _test_menu_music)
	_run_test("sound wiring: Phase 277 a server root hears no remote footsteps", _test_remote_footsteps_server)
	_run_test("sound wiring: Phase 277 a remote step under a shifted scene origin lands at world + offset", _test_remote_footsteps_offset)
	_run_test("sound wiring: Phase 277 a remote rider on a client and a body off the ground make no steps", _test_remote_rider_silent)

## Events this phase wires, by where they are played.
## A player body the suite places by hand (a fixture PlayerSlice has no body: no position, never on the floor).
const STUB_PLAYER_SRC := "extends \"res://src/player/player_slice.gd\"\nvar stub_scene := Vector3.ZERO\nvar stub_vel := Vector3.ZERO\nvar stub_grounded := false\nfunc get_scene_position() -> Vector3:\n\treturn stub_scene\nfunc get_velocity() -> Vector3:\n\treturn stub_vel\nfunc is_grounded() -> bool:\n\treturn stub_grounded\n"
## A GameRoot that can enter the tree without booting a world (its `_ready` and frame callbacks do nothing).
const INERT_ROOT_SRC := "extends \"res://src/core/game_root.gd\"\nfunc _ready() -> void:\n\tpass\nfunc _process(_d: float) -> void:\n\tpass\nfunc _physics_process(_d: float) -> void:\n\tpass\nfunc _exit_tree() -> void:\n\tpass\n"

const WIRED := ["ui.click", "ui.window_open", "ui.window_close", "footstep.grass", "footstep.stone", "footstep.sand",
	"world.dig", "item.StonePick.hit", "world.pickup", "creature.GraywolfPack.attack", "ambience.TemperateForest",
	"music.main_theme"]


func _begin() -> void:
	Sound.stop_all()
	Sound.enabled = true
	Sound.trace.clear()
	Sound.tracing = true


func _end() -> void:
	Sound.tracing = false
	Sound.trace.clear()
	Sound.stop_all()


func _traced() -> Array:
	return Sound.trace.map(func(p: Dictionary) -> String: return str(p["event"]))


## A host-shaped root with the slices the audio wiring reads (no player body: a listener with no position).
func _root() -> Node:
	var gr: Node = (load("res://src/core/game_root.gd") as GDScript).new()
	return gr


func _script(src: String) -> GDScript:
	var g := GDScript.new()
	g.source_code = src
	g.reload()
	return g


func _free_root(gr: Node, nodes: Array = []) -> void:
	gr._audio_wiring.unwire()
	for n in nodes:
		n.free()
	gr.free()


func _test_dig_strike_pickup() -> void:
	_begin()
	var gr := _root()
	var bag := InventorySlice.new()
	add_child(bag)
	gr._inventory = bag
	var hand := _rig_hand(bag)   # Phase 309: the pick in the pack is the one in hand
	gr._audio_wiring.wire(gr)
	var at := Vector3(10, 4, -6)
	GameBus.block_changed.emit("place", at, Vector3.UP, "Stone")
	GameBus.block_changed.emit("settle", at, Vector3.UP, "Sand")
	assert_eq(_traced(), [], "a placement or a settle is not a dig")
	GameBus.block_changed.emit("mine", at, Vector3.UP, "Soil")
	assert_eq(_traced(), ["world.dig"], "a mined block digs")
	assert_eq(Sound.trace[-1]["spatial"], "3d", "the dig is positional")
	assert_eq(Sound.trace[-1]["position"], at, "at the dug block (no rebase: scene = world)")
	Sound.trace.clear()
	GameBus.block_changed.emit("shape", at, Vector3.UP, "fill|sphere|750|250|StoneShovel|0,0,0||Soil")
	assert_eq(_traced(), ["world.dig"], "a fill, flatten or smooth digs too (Phase 301)")
	Sound.trace.clear()
	GameBus.block_mine_requested.emit(at, Vector3.UP, "", {})
	assert_eq(_traced(), [], "bare hands strike with no tool sound")
	bag.add_item("StonePick", 1)
	hand["item"] = "StonePick"
	GameBus.work_started.emit("block:1", 1.0, "mine", "Stone")
	GameBus.block_mine_requested.emit(at, Vector3.UP, "", {})
	assert_eq(_traced(), ["item.StonePick.hit"], "the local player's pick strikes")
	assert_eq(Sound.trace[-1]["position"], at, "at the aimed point")
	var exact := WorldPos.from_world(at.x, at.y, at.z)
	GameBus.block_mine_requested.emit(Vector3.ZERO, Vector3.UP, "", exact)
	assert_true((Sound.trace[-1]["position"] as Vector3).is_equal_approx(at), "an exact aim is placed exactly")
	Sound.trace.clear()
	GameBus.block_mine_requested.emit(at, Vector3.UP, "peer-player-2", {})
	assert_eq(_traced(), [], "a remote actor's mine re-run on the host strikes nothing here")
	GameBus.item_picked_up.emit("Branch", 1)
	GameBus.loose_picked.emit("loose:1", 0.0)   # a host answers inside the request's emit, before this handler runs
	GameBus.loose_pick_requested.emit("loose:1", "")
	GameBus.loose_pick_requested.emit("loose:2", "peer-player-2")
	assert_eq(_traced(), ["world.pickup", "world.pickup"], "a pickup and the local loose pick play; a remote pick does not")
	assert_eq(Sound.trace[-1]["spatial"], "2d", "the own pickup is not positional")
	_free_root(gr, [bag])
	_end()


func _test_creature_attack() -> void:
	_begin()
	var gr := _root()
	var cr := CreatureSlice.new()
	add_child(cr)
	var wolf_at := Vector3(5, 2, 7)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", wolf_at, 10.0)
	gr._creature = cr
	gr._audio_wiring.wire(gr)
	GameBus.combat_hit_resolved.emit("w0", "player", "hit", 3.0)
	assert_eq(_traced(), ["creature.GraywolfPack.attack"], "the host hears the wolf's swing")
	assert_true((Sound.trace[-1]["position"] as Vector3).is_equal_approx(wolf_at), "at the wolf")
	Sound.trace.clear()
	GameBus.combat_hit_resolved.emit("player", "w0", "hit", 3.0)
	GameBus.combat_hit_resolved.emit("nobody", "player", "miss", 0.0)
	assert_eq(_traced(), [], "a player's swing or an unknown attacker plays no creature attack")
	GameBus.combat_hit_synced.emit("c:w0", "p:1", "hit")
	assert_eq(_traced(), [], "a host ignores the client-side copy")
	gr._is_client = true
	GameBus.combat_hit_resolved.emit("w0", "player", "hit", 3.0)
	assert_eq(_traced(), [], "a client does not resolve swings itself")
	GameBus.combat_hit_synced.emit("c:w0", "p:2", "hit")
	GameBus.combat_hit_synced.emit("p:2", "c:w0", "hit")
	assert_eq(_traced(), ["creature.GraywolfPack.attack"], "a client hears the host's creature swing, not a player's")
	_free_root(gr, [cr])
	_end()


func _test_footstep_ambience_music() -> void:
	_begin()
	var gr := _root()
	var terrain := TerrainSlice.new()
	var player := PlayerSlice.new()
	gr._terrain = terrain
	gr._player = player
	gr._audio_wiring.wire(gr)
	var biome := str(terrain.get_biome_at_chunk(player.get_world_pos()["chunk"]))
	var step: Node = gr._audio_wiring.play_footstep()
	var want := AudioWiring.footstep_event(AudioWiring.surface_for("", biome))
	assert_true(want != "", "the biome at the origin (%s) has a footstep" % biome)
	assert_eq(_traced(), [want], "a footstep on %s ground" % biome)
	assert_true(step is AudioStreamPlayer3D, "a footstep is a 3D sound")
	assert_eq(Sound.trace[-1]["position"], player.get_scene_position(), "at the feet")
	Sound.trace.clear()
	gr._audio_wiring.refresh_surroundings()
	var amb := AudioWiring.ambience_for(biome)
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), AudioWiring.MUSIC_EVENT, "the music starts in the world")
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_AMBIENCE), amb, "the ambience is the biome's (%s)" % amb)
	gr._audio_wiring.refresh_surroundings()
	assert_eq(_traced().count(AudioWiring.MUSIC_EVENT), 1, "a second refresh does not restart the music")
	assert_eq(AudioWiring.ambience_for("TemperateForest"), "ambience.TemperateForest", "the temperate forest has its ambience")
	assert_eq(AudioWiring.ambience_for("Desert"), "", "a biome with no ambience row has none (the channel fades out)")
	gr._audio_wiring.unwire()
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), AudioWiring.menu_music(), "unwiring fades the music into the menu track (Phase 277)")
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_AMBIENCE), "", "and the ambience out")
	_free_root(gr, [player, terrain])
	_end()


func _test_ui_hooks() -> void:
	_begin()
	var b := Button.new()
	add_child(b)
	b.pressed.emit()
	assert_eq(_traced(), ["ui.click"], "any button in the tree clicks")
	remove_child(b)
	add_child(b)
	Sound.trace.clear()
	b.pressed.emit()
	assert_eq(_traced(), ["ui.click"], "a re-added button clicks once, not twice")
	b.free()
	var quiet := Button.new()
	quiet.set_meta("no_click_sound", true)
	add_child(quiet)
	Sound.trace.clear()
	quiet.pressed.emit()
	assert_eq(_traced(), [], "a button marked no_click_sound is silent")
	quiet.remove_meta("no_click_sound")
	quiet.pressed.emit()
	assert_eq(_traced(), ["ui.click"], "the meta is read at press time: removed, the button clicks")
	quiet.free()
	var late := Button.new()
	add_child(late)
	late.set_meta("no_click_sound", true)   # set after the button entered the tree
	Sound.trace.clear()
	late.pressed.emit()
	assert_eq(_traced(), [], "a meta set after add_child still silences it")
	late.free()
	var ui := UiSlice.new()
	add_child(ui)
	Sound.trace.clear()
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	assert_eq(_traced(), ["ui.window_open"], "a window opens with one sound, not again while open")
	ui.close_window(UiSlice.WINDOW_INVENTORY)
	ui.close_window(UiSlice.WINDOW_INVENTORY)
	assert_eq(_traced(), ["ui.window_open", "ui.window_close"], "and closes with one")
	Sound.trace.clear()
	ui.open_window(UiSlice.WINDOW_INVENTORY)
	ui.open_window(UiSlice.WINDOW_CRAFTING)
	ui.close_top_window()
	assert_eq(_traced(), ["ui.window_open", "ui.window_open", "ui.window_close", "ui.window_close"], "opening a second window closes the first (Phase 328); Esc closes the top window with a sound")
	ui.free()
	_end()


func _test_wired_buses() -> void:
	var buses: Array = GameSettings.VOLUME_BUSES.values()
	for id in WIRED:
		assert_true(SoundEvents.has_event(id), "%s is in the fabric's table" % id)
		var p := Sound.plan(id, Vector3.ONE)
		assert_eq(p.get("bus", ""), SoundEvents.event(id).get("bus", "?"), "%s plays on its event's bus" % id)
		assert_true(buses.has(p.get("bus", "")), "%s's bus (%s) has a volume option" % [id, p.get("bus", "")])
		assert_true(AudioServer.get_bus_index(str(p.get("bus", ""))) > 0, "%s's bus is in the layout" % id)
		var ev := SoundEvents.event(id)
		assert_eq(p.get("spatial", ""), str(ev.get("spatial", "")), "%s is %s when given a position" % [id, ev.get("spatial", "")])


func _test_footstep_surface() -> void:
	assert_eq(AudioWiring.surface_for("", "TemperateForest"), "grass", "a forest floor is grass")
	assert_eq(AudioWiring.surface_for("", "TwilightGrove"), "grass", "moss sounds like grass")
	assert_eq(AudioWiring.surface_for("", "Desert"), "sand", "a desert is sand")
	assert_eq(AudioWiring.surface_for("", "Tundra"), "sand", "snow crunches like sand")
	assert_eq(AudioWiring.surface_for("", "VoidRift"), "stone", "the rift floor is rock")
	assert_eq(AudioWiring.surface_for("Stone", "TemperateForest"), "stone", "a placed block is stone, whatever the biome")
	assert_eq(AudioWiring.surface_for("Thornwood", "Desert"), "stone", "any placed block")
	for b in GameData.BIOMES:
		var s := AudioWiring.surface_for("", str(b))
		assert_true(AudioWiring.footstep_event(s) != "", "%s's ground has a footstep event (%s)" % [b, s])
	assert_eq(AudioWiring.footstep_event("velvet"), "", "a surface with no event plays nothing")
	var runs := [{ "bottom": -10.0, "top": 2.0, "material": "" }, { "bottom": 2.0, "top": 2.5, "material": "Stone" },
		{ "bottom": 6.0, "top": 7.0, "material": "Thornwood" }]
	assert_eq(AudioWiring.material_underfoot(runs, 2.5), "Stone", "standing on a placed slab")
	assert_eq(AudioWiring.material_underfoot(runs, 2.0), "", "standing on the natural ground beside it")
	assert_eq(AudioWiring.material_underfoot(runs, 7.0), "Thornwood", "on a roof")
	assert_eq(AudioWiring.material_underfoot([], 0.0), "", "no runs, natural ground")


func _test_step_cadence() -> void:
	var stride := AudioWiring.STRIDE_METRES
	var r := AudioWiring.step_due(0.0, 0.0, 0.1, true)
	assert_eq(r, [stride * 0.5, false], "standing still: no step, half a stride to go")
	r = AudioWiring.step_due(1.0, 5.0, 0.1, false)
	assert_eq(r, [stride * 0.5, false], "in the air: no step")
	var steps := 0
	var s := stride * 0.5
	for i in 100:   # 10 s at 4 m/s = 40 m
		var d := AudioWiring.step_due(s, 4.0, 0.1, true)
		s = float(d[0])
		if bool(d[1]):
			steps += 1
	assert_eq(steps, int(floor((40.0 + stride * 0.5) / stride)), "one step per stride walked")
	assert_false(bool(AudioWiring.step_due(0.0, 0.3, 1.0, true)[1]), "creeping below the walking speed is silent")


func _test_loop_channels() -> void:
	_begin()
	var a: Node = Sound.play_loop("probe", "ambience.TemperateForest", 2.0)
	assert_true(a != null, "the loop plays")
	var full := float(SoundEvents.event("ambience.TemperateForest")["volumeDb"])
	assert_eq(float(a.get("volume_db")), Sound.FADE_FLOOR_DB, "it starts at the fade floor")
	Sound.step_fades(1.0)
	assert_true(float(a.get("volume_db")) > Sound.FADE_FLOOR_DB and float(a.get("volume_db")) < full, "half way up")
	Sound.step_fades(1.0)
	assert_true(is_equal_approx(float(a.get("volume_db")), full), "and at the event's volume when the fade ends")
	assert_true(Sound.play_loop("probe", "ambience.TemperateForest", 2.0) == a, "the same event again keeps the player")
	var m: Node = Sound.play_loop("probe", "music.main_theme", 1.0)
	assert_eq(Sound.channel_event("probe"), "music.main_theme", "the channel switched")
	assert_eq(Sound.playing("ambience.TemperateForest").size(), 1, "the old loop is still fading out")
	assert_eq(Sound.fading_count(), 2, "one fades out while the other fades in")
	Sound.step_fades(1.0)
	assert_eq(Sound.playing("ambience.TemperateForest").size(), 0, "the old loop is freed when its fade ends")
	assert_true(is_instance_valid(m) and is_equal_approx(float(m.get("volume_db")), float(SoundEvents.event("music.main_theme")["volumeDb"])), "the new one is up")
	Sound.stop_channel("probe", 0.0)
	assert_eq(Sound.channel_event("probe"), "", "stop_channel empties the channel")
	assert_eq(Sound.playing("music.main_theme").size(), 0, "a zero fade frees at once")
	_end()


func _test_server_silent() -> void:
	_begin()
	assert_false(AudioWiring.sound_allowed(true, false), "a dedicated server plays nothing")
	assert_false(AudioWiring.sound_allowed(false, true), "nor a headless boot")
	assert_true(AudioWiring.sound_allowed(false, false), "a rendered host or client plays")
	AudioWiring.apply_boot_role(true, false)
	assert_false(Sound.enabled, "the server boot turns Sound off")
	assert_true(Sound.play("ui.click") == null and Sound.play_loop("music", "music.main_theme", 0.0) == null, "nothing plays")
	assert_eq(Sound.trace.size(), 0, "and nothing is asked of the registry")
	var gr := _root()
	gr._is_server = true
	var cr := CreatureSlice.new()
	add_child(cr)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", Vector3.ZERO, 10.0)
	gr._creature = cr
	gr._audio_wiring.wire(gr)
	assert_eq(gr._audio_wiring.connection_count(), 0, "a server root wires no sound handler")
	Sound.enabled = true   # even with Sound on, a server root's wiring stays silent
	GameBus.block_changed.emit("mine", Vector3.ZERO, Vector3.UP, "Soil")
	GameBus.combat_hit_resolved.emit("w0", "player", "hit", 1.0)
	gr._audio_wiring.tick(1.0)
	assert_eq(Sound.trace.size(), 0, "a dig, a swing or a tick on a server root plays nothing")
	_free_root(gr, [cr])
	# A booting root (in the tree, as `_build_and_boot` wires it) applies its role when it wires the module; a
	# fixture root (not in the tree) leaves Sound alone. The inert root enters the tree without booting a world.
	var inert := _script(INERT_ROOT_SRC)
	var fixture := _root()
	fixture._is_server = true
	Sound.enabled = true
	fixture._audio_wiring.wire(fixture)
	assert_true(Sound.enabled, "a fixture server root (not in the tree) leaves Sound alone")
	_free_root(fixture)
	var booting: Node = inert.new()
	booting._is_server = true
	add_child(booting)
	booting._audio_wiring.wire(booting)
	assert_false(Sound.enabled, "a booting dedicated server turns Sound off")
	assert_eq(booting._audio_wiring.connection_count(), 0, "and wires no handler")
	booting.free()
	Sound.enabled = true
	var client: Node = inert.new()
	client._is_client = true
	add_child(client)
	client._audio_wiring.wire(client)
	assert_eq(Sound.enabled, DisplayServer.get_name() != "headless", "a booting client plays unless the boot is headless")
	client.free()
	AudioWiring.apply_boot_role(false, false)
	assert_true(Sound.enabled, "a client boot turns it back on")
	_end()


## World positions under a scene origin of chunk (3, -2): each 3D sound lands at world + the player's scene offset.
func _test_shifted_origin() -> void:
	_begin()
	var gr := _root()
	var player = _script(STUB_PLAYER_SRC).new()
	player.shift_scene_to_origin(Vector3.ZERO, Vector2i(3, -2))
	var off: Vector3 = player.scene_offset()
	assert_true(off.x != 0.0 and off.z != 0.0, "the origin is shifted on both axes (%s)" % off)
	var at := Vector3(10, 4, -6)
	player.stub_scene = at + off   # the listener stands at the dig
	var bag := InventorySlice.new()
	add_child(bag)
	bag.add_item("StonePick", 1)
	_rig_hand(bag, "StonePick")   # Phase 309: the pick is in hand
	var cr := CreatureSlice.new()
	add_child(cr)
	var wolf_at := Vector3(5, 2, 7)
	cr.apply_creature_state("w0", "GraywolfPack", "aggressive", wolf_at, 10.0)
	gr._player = player
	gr._inventory = bag
	gr._creature = cr
	gr._audio_wiring.wire(gr)
	GameBus.block_changed.emit("mine", at, Vector3.UP, "Soil")
	assert_eq(_traced(), ["world.dig"], "the dig plays")
	assert_true((Sound.trace[-1]["position"] as Vector3).is_equal_approx(at + off), "at world + offset, not at world")
	Sound.trace.clear()
	GameBus.work_started.emit("block:1", 1.0, "mine", "Stone")
	GameBus.block_mine_requested.emit(at, Vector3.UP, "", {})
	assert_true(_traced() == ["item.StonePick.hit"] and (Sound.trace[-1]["position"] as Vector3).is_equal_approx(at + off),
		"the strike at an aimed point lands at world + offset")
	GameBus.block_mine_requested.emit(Vector3.ZERO, Vector3.UP, "", WorldPos.from_world(at.x, at.y, at.z))
	assert_true((Sound.trace[-1]["position"] as Vector3).is_equal_approx(at + off), "and an exact aim too")
	Sound.trace.clear()
	GameBus.combat_hit_resolved.emit("w0", "player", "hit", 3.0)
	assert_eq(_traced(), ["creature.GraywolfPack.attack"], "the wolf's swing plays")
	assert_true((Sound.trace[-1]["position"] as Vector3).is_equal_approx(wolf_at + off), "at the wolf's world + offset")
	_free_root(gr, [player, bag, cr])
	_end()


func _test_max_distance_cull() -> void:
	_begin()
	var gr := _root()
	var player = _script(STUB_PLAYER_SRC).new()
	player.stub_scene = Vector3(0, 0, 0)
	gr._player = player
	gr._audio_wiring.wire(gr)
	var reach := float(SoundEvents.event("world.dig")["maxDistance"])
	assert_true(reach > 0.0, "the dig has a range")
	assert_true(gr._audio_wiring.play_at("world.dig", Vector3(reach - 0.5, 0, 0)) != null, "just inside the range plays")
	assert_true(gr._audio_wiring.play_at("world.dig", Vector3(reach + 0.5, 0, 0)) == null, "just past it does not")
	GameBus.block_changed.emit("mine", Vector3(0, 0, reach * 2.0), Vector3.UP, "Soil")
	assert_eq(_traced(), ["world.dig"], "a far dig is culled before the registry is asked")
	_free_root(gr, [player])
	_end()


func _test_no_steps_mounted() -> void:
	_begin()
	var gr := _root()
	var player = _script(STUB_PLAYER_SRC).new()
	player.stub_vel = Vector3(8.9, 0, 0)   # a mount's cruise
	player.stub_grounded = true
	var terrain := TerrainSlice.new()   # a biome underfoot, so a step has a surface
	gr._terrain = terrain
	gr._player = player
	var mount := MountSlice.new()
	gr._mount_wiring.slice = mount
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	var steps := func() -> int: return _traced().filter(func(e: String) -> bool: return e.begins_with("footstep.")).size()
	aw.tick(0.5)
	assert_true(steps.call() >= 1, "on foot at that speed, steps fall")
	mount._local_mounted = true
	Sound.trace.clear()
	for i in 20:
		aw.tick(0.5)
	assert_eq(steps.call(), 0, "riding 10 s plays no footstep")
	assert_eq(aw._stride, AudioWiring.STRIDE_METRES * 0.5, "and the stride waits at half a stride")
	mount._local_mounted = false
	aw.tick(0.5)
	assert_true(steps.call() >= 1, "off the mount, steps fall again")
	gr._mount_wiring.slice = null
	_free_root(gr, [player, mount, terrain])
	_end()


func _test_loose_pick_confirmed() -> void:
	_begin()
	var gr := _root()
	gr._audio_wiring.wire(gr)
	GameBus.loose_pick_requested.emit("loose:9", "")
	assert_eq(_traced(), [], "a host's refused pick (no loose_picked) is silent")
	GameBus.loose_picked.emit("loose:9", 0.0)
	assert_eq(_traced(), [], "nor does a later pick by someone else sound here")
	gr._is_client = true
	GameBus.loose_pick_requested.emit("loose:3", "")
	assert_eq(_traced(), [], "a client waits for the host")
	GameBus.loose_picked.emit("loose:3", 0.0)
	assert_eq(_traced(), ["world.pickup"], "and plays the pickup on its confirmation")
	GameBus.loose_picked.emit("loose:3", 0.0)
	GameBus.loose_picked.emit("loose:4", 0.0)
	assert_eq(_traced(), ["world.pickup"], "once; another item taken plays nothing")
	_free_root(gr)
	_end()


func _test_music_back_off() -> void:
	_begin()
	var gr := _root()
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	var keys := SoundEvents.files(AudioWiring.MUSIC_EVENT)
	AssetOverlay.clear_sound_cache()
	for k in keys:
		AssetOverlay._sounds_missing[str(k)] = true   # a bad pack: the music does not load
	var rng_state := Sound.rng.state
	for i in 60:
		aw.refresh_surroundings(1.0)
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), "", "no music plays")
	assert_true(aw._music_attempts <= 6, "a minute of refreshes tries the file a handful of times, not 60 (%d)" % aw._music_attempts)
	assert_eq(Sound.rng.state, rng_state, "a failed try does not advance the rng")
	assert_eq(_traced(), [], "nor asks the registry for a player")
	AssetOverlay.clear_sound_cache()   # the pack is fixed
	for i in int(AudioWiring.MUSIC_RETRY_MAX) + 1:
		aw.refresh_surroundings(1.0)
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), AudioWiring.MUSIC_EVENT, "the music starts once it loads")
	_free_root(gr)
	_end()


func _test_refresh_disabled() -> void:
	_begin()
	var gr := _root()
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	var was: bool = Sound.enabled
	Sound.enabled = false
	for i in 5:
		aw.refresh_surroundings(1.0)
	assert_eq(aw._music_attempts, 0, "a disabled Sound never tries the music")
	Sound.enabled = was
	_free_root(gr)
	_end()


const BIOME_STUB_SRC := "extends \"res://src/terrain/terrain_slice.gd\"\nvar stub_biome := \"TemperateForest\"\nfunc get_biome_at_chunk(_c) -> String:\n\treturn stub_biome\n"


func _test_ambience_failed() -> void:
	_begin()
	var gr := _root()
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var player := PlayerSlice.new()
	gr._terrain = terrain
	gr._player = player
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	var amb := AudioWiring.ambience_for("TemperateForest")
	assert_true(amb != "", "the stub biome has an ambience")
	AssetOverlay.clear_sound_cache()
	for k in SoundEvents.files(amb):
		AssetOverlay._sounds_missing[str(k)] = true   # the ambience does not load
	aw.refresh_surroundings(0.0)
	assert_eq(aw._ambience_failed, amb, "a failed load is remembered")
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_AMBIENCE), "", "nothing plays")
	var tries := _traced().count(amb)
	for i in 5:
		aw.refresh_surroundings(0.0)
	assert_eq(_traced().count(amb), tries, "refreshes in the same biome do not retry it")
	terrain.stub_biome = "Desert"   # no ambience row: the channel's target is empty
	aw.refresh_surroundings(0.0)
	assert_eq(aw._ambience_failed, "", "a biome change clears the failure")
	AssetOverlay.clear_sound_cache()
	terrain.stub_biome = "TemperateForest"
	aw.refresh_surroundings(0.0)
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_AMBIENCE), amb, "back in the biome, with the pack fixed, it plays")
	_free_root(gr, [player, terrain])
	_end()


func _test_work_action_reset() -> void:
	_begin()
	var gr := _root()
	var bag := InventorySlice.new()
	add_child(bag)
	gr._inventory = bag
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	assert_eq(aw._work_action, "mine", "starts as mine")
	GameBus.work_started.emit("block:1", 1.0, "dig", "Soil")
	assert_eq(aw._work_action, "dig", "a dig work answer names the action")
	GameBus.block_mine_requested.emit(Vector3.ZERO, Vector3.UP, "", {})
	assert_eq(aw._work_action, "mine", "the strike resets it")
	GameBus.work_started.emit("block:2", 1.0, "chop", "Wood")
	assert_eq(aw._work_action, "mine", "an action the wiring does not name is ignored")
	_free_root(gr, [bag])
	_end()


func _test_polyphony_cap() -> void:
	Sound.stop_all()
	Sound.enabled = true
	var made := 0
	for i in Sound.MAX_ONE_SHOTS_PER_EVENT + 5:
		if Sound.play("ui.click") != null:
			made += 1
	assert_eq(made, Sound.MAX_ONE_SHOTS_PER_EVENT, "one event stops at its cap")
	Sound.stop_all()
	assert_true(Sound.play("ui.click") != null, "room again once the players are gone")
	Sound.stop_all()


## #714 — `work_strike` (a work clip's impact marker) plays at the striking body: the local player's held tool hit
## for the work, a dig sound for a dig with no tool sound or anyone else's dig, nothing for other kinds.
func _test_work_strike() -> void:
	_begin()
	var gr := _root()
	var ch := CharacterSlice.new()
	add_child(ch)
	gr._character = ch
	gr._registry = PlayerRegistry.new()
	var body := Vector3(4, 3, -2)
	var iid := ch.create_character_from_recipe({"skeleton": "HumanoidSkeleton"}, body)
	ch.set_player_character(iid)
	var bag := InventorySlice.new()
	add_child(bag)
	gr._inventory = bag
	var hand := _rig_hand(bag)   # Phase 309: bare hands until the pick is in hand
	gr._work_anim_wiring.root = gr   # body_position only reads the root
	gr._audio_wiring.wire(gr)
	GameBus.work_strike.emit(1, "mine")
	assert_eq(_traced(), [], "a bare-handed mining strike has no tool sound")
	GameBus.work_strike.emit(1, "dig")
	assert_eq(_traced(), ["world.dig"], "a bare-handed dig strike digs")
	assert_eq(Sound.trace[-1]["position"], body, "at the worker's body")
	Sound.trace.clear()
	bag.add_item("StonePick", 1)
	hand["item"] = "StonePick"
	GameBus.work_strike.emit(1, "mine")
	assert_eq(_traced(), ["item.StonePick.hit"], "the held pick strikes on the beat")
	Sound.trace.clear()
	GameBus.work_strike.emit(1, "dissect")
	GameBus.work_strike.emit(1, "build")
	assert_eq(_traced(), [], "kinds with no event stay silent")
	GameBus.work_strike.emit(7, "dig")
	assert_eq(_traced(), [], "a peer with no body here is not placed")
	_free_root(gr, [bag, ch, gr._registry])
	_end()


# ---------------------------------------------------------------------------
# Phase 277 — sound gaps
# ---------------------------------------------------------------------------

## A root with a forest under every chunk and a listener standing at the origin, its audio wired.
func _remote_root() -> Array:
	var gr := _root()
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var player = _script(STUB_PLAYER_SRC).new()
	gr._terrain = terrain
	gr._player = player
	gr._audio_wiring.wire(gr)
	return [gr, terrain, player]


## Feed the wiring `n` remote updates of `peer`, `step` metres apart along x from `from`.
func _walk_remote(aw, peer: int, from: Vector3, step: float, n: int) -> void:
	for i in n + 1:
		aw._on_remote_player_state(peer, from + Vector3(step * i, 0.0, 0.0))


func _test_remote_footsteps() -> void:
	_begin()
	var parts := _remote_root()
	var aw = parts[0]._audio_wiring
	assert_eq(AudioWiring.surface_for("", "TemperateForest"), "grass", "the stub biome's ground is grass")
	_walk_remote(aw, 7, Vector3(2.0, 0.0, 1.0), 0.4, 8)   # 3.2 m in eight updates
	assert_eq(_traced(), ["footstep.grass", "footstep.grass"], "3.2 m walked on grass: two steps, one per 1.6 m stride")
	for p in Sound.trace:
		assert_eq(p["spatial"], "3d", "a remote step is positional")
		var at: Vector3 = p["position"]
		assert_true(at.z == 1.0 and at.x > 2.0 and at.x <= 5.2, "at the remote player's feet (%s)" % at)
	Sound.trace.clear()
	_walk_remote(aw, 8, Vector3(0.0, 0.0, -3.0), 0.0, 6)
	assert_eq(_traced(), [], "a remote player standing still makes no step")
	assert_eq(aw._remote_steps.size(), 2, "each remote player has its own stride")
	aw._forget_remote(7)
	assert_false(aw._remote_steps.has(7), "a disconnected peer's stride is dropped")
	_free_root(parts[0], [parts[1], parts[2]])
	assert_eq(aw._remote_steps.size(), 0, "unwiring drops every stride")
	_end()


func _test_remote_footsteps_skipped() -> void:
	_begin()
	var parts := _remote_root()
	var aw = parts[0]._audio_wiring
	var reach := AudioWiring.footstep_reach()
	assert_true(reach > 0.0, "footsteps have a range (%s m)" % reach)
	_walk_remote(aw, 3, Vector3(reach + 10.0, 0.0, 0.0), 0.4, 16)
	assert_eq(_traced(), [], "a remote player walking beyond the footstep's maxDistance fires none")
	Sound.trace.clear()
	aw._on_remote_player_state(4, Vector3(1.0, 0.0, 0.0))
	aw._on_remote_player_state(4, Vector3(1.0, 0.0, 15.0))   # one update, 15 m: a teleport
	aw._on_remote_player_state(4, Vector3(1.0, 0.0, 1.0))    # and a correction snap back
	assert_eq(_traced(), [], "a teleport or a snap is not distance walked")
	assert_eq(AudioWiring.remote_step(1.5, Vector3.ZERO, Vector3(AudioWiring.SNAP_METRES + 0.1, 0, 0), true),
		[AudioWiring.STRIDE_METRES * 0.5, false], "a jump past SNAP_METRES resets the stride")
	assert_eq(AudioWiring.remote_step(1.5, Vector3.ZERO, Vector3(0.4, 0, 0), false),
		[AudioWiring.STRIDE_METRES * 0.5, false], "off the ground: no step")
	assert_true(bool(AudioWiring.remote_step(1.5, Vector3.ZERO, Vector3(0.4, 0, 0), true)[1]), "a stride crossed on the ground steps")
	Sound.enabled = false
	_walk_remote(aw, 5, Vector3(1.0, 0.0, 0.0), 0.4, 8)
	assert_false(aw._remote_steps.has(5), "with Sound off nothing is even tracked")
	Sound.enabled = true
	_free_root(parts[0], [parts[1], parts[2]])
	_end()


## A voxel world whose column tops rise `grade` metres per metre along x (a hillside), with no placed blocks.
const SLOPE_VOXEL_SRC := "extends \"res://src/terrain/voxel_slice.gd\"\nvar grade := 0.0\nfunc get_runs_at_tile(_t: Vector2i) -> Array:\n\treturn []\nfunc get_voxel_height_at(w: Vector2) -> float:\n\treturn w.x * grade\nvar edited := false\nfunc has_edit_near(_t: Vector2i, _r: int) -> bool:\n\treturn edited\n"


func _test_slope_surface() -> void:
	var slope: Dictionary = SoundEvents.footsteps().get("slope", {})
	var limit := float(slope.get("maxDegrees", -1.0))
	assert_true(limit >= 0.0 and limit <= 90.0, "the fabric sets the slope threshold (%s°)" % limit)
	assert_eq(str(slope.get("surface", "")), "stone", "and a cliff sounds like rock")
	assert_eq(AudioWiring.surface_for("", "TemperateForest", limit + 1.0), "stone", "a step on a slope above the threshold is stone")
	assert_eq(AudioWiring.surface_for("", "TemperateForest", limit - 1.0), "grass", "one below keeps the biome surface")
	assert_eq(AudioWiring.surface_for("", "Desert", limit + 1.0), "stone", "whatever the biome")
	assert_eq(AudioWiring.surface_for("Thornwood", "Desert", 80.0), "stone", "a placed block keeps the block surface")
	assert_true(is_equal_approx(AudioWiring.slope_degrees(0.0, 2.0, 0.0, 0.0, 1.0), 45.0), "a rise of 1 m per metre is 45°")
	assert_eq(AudioWiring.slope_degrees(3.0, 3.0, 3.0, 3.0, 1.0), 0.0, "flat ground is 0°")
	_begin()
	var gr := _root()
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var voxel: Node = _script(SLOPE_VOXEL_SRC).new()
	gr._terrain = terrain
	gr._voxel = voxel
	voxel.grade = tan(deg_to_rad(limit + 10.0))
	assert_eq(gr._audio_wiring.footstep_event_at(Vector3(4.0, 0.0, 0.0), Vector3.ZERO, Vector2i.ZERO), "footstep.stone", "a cliff in a forest sounds like rock")
	voxel.grade = tan(deg_to_rad(maxf(limit - 10.0, 0.0)))
	assert_eq(gr._audio_wiring.footstep_event_at(Vector3(4.0, 0.0, 0.0), Vector3.ZERO, Vector2i.ZERO), "footstep.grass", "a gentle slope keeps the grass")
	voxel.grade = tan(deg_to_rad(limit + 10.0))
	voxel.edited = true   # a placed block, a pit or a tunnel near the feet: the column tops are not the ground's
	assert_eq(gr._audio_wiring.footstep_event_at(Vector3(4.0, 0.0, 0.0), Vector3.ZERO, Vector2i.ZERO), "footstep.grass", "beside an edit the biome surface is kept")
	gr._voxel = null
	_free_root(gr, [voxel, terrain])
	_end()


func _test_menu_music() -> void:
	_begin()
	var menu_track := AudioWiring.menu_music()
	var world_track := AudioWiring.world_music()
	assert_eq(menu_track, "music.menu", "the fabric names the menu's track")
	assert_eq(world_track, AudioWiring.MUSIC_EVENT, "and the world's")
	var gr := _root()
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var player := PlayerSlice.new()
	gr._terrain = terrain
	gr._player = player
	gr._audio_wiring.start_menu_music()
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), menu_track, "the menu starts its track")
	var on_menu: Node = Sound.playing(menu_track)[0]
	assert_eq((on_menu as AudioStreamPlayer).bus, "Music", "on the Music bus")
	Sound.step_fades(AudioWiring.MUSIC_FADE)
	gr._audio_wiring.wire(gr)   # a world loads
	gr._audio_wiring.refresh_surroundings()
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), world_track, "loading a world switches to the world track")
	assert_eq(Sound.playing(menu_track).size(), 1, "the menu track is still fading out: a cross-fade, not a cut")
	assert_true(Sound.fading_count() >= 2, "one fades out while the other fades in")
	Sound.step_fades(AudioWiring.MUSIC_FADE)
	assert_eq(Sound.playing(menu_track).size(), 0, "the menu track is gone once the fade ends")
	gr._audio_wiring.unwire()   # back to the main menu
	assert_eq(Sound.channel_event(AudioWiring.CHANNEL_MUSIC), menu_track, "leaving to the menu fades back to its track")
	assert_eq(Sound.playing(world_track).size(), 1, "the world track fades out instead of being cut")
	gr._audio_wiring.start_menu_music()   # the fresh menu asks for it again
	assert_eq(Sound.playing(menu_track).size(), 1, "the menu's own start carries on the same player")
	Sound.step_fades(AudioWiring.MUSIC_FADE)
	assert_eq(Sound.playing(world_track).size(), 0, "the world track is freed when its fade ends")
	_free_root(gr, [player, terrain])
	_end()


func _test_remote_footsteps_server() -> void:
	_begin()
	var gr := _root()
	gr._is_server = true
	gr._audio_wiring.wire(gr)
	assert_false(GameBus.remote_player_state.is_connected(gr._audio_wiring._on_remote_player_state), "a server root does not listen for remote steps")
	gr._audio_wiring.unwire()
	assert_eq(Sound.trace.size(), 0, "and leaving a server root starts no menu music")
	gr.free()
	_end()


## A listener whose scene is shifted from the world (a rebased client).
const OFFSET_PLAYER_SRC := "extends \"res://src/player/player_slice.gd\"\nvar stub_scene := Vector3.ZERO\nvar stub_off := Vector3.ZERO\nfunc get_scene_position() -> Vector3:\n\treturn stub_scene\nfunc scene_offset() -> Vector3:\n\treturn stub_off\n"
## Creatures whose positions the suite pins: instance id -> {chunk, local}.
const PINNED_CREATURE_SRC := "extends \"res://src/creature/creature_slice.gd\"\nvar pinned := {}\nfunc get_instance_pos(iid: String) -> Dictionary:\n\treturn pinned.get(iid, {})\n"
## Ground at y = 0 everywhere, no edits (the support sampler is all `_remote_grounded` reads).
const FLAT_VOXEL_SRC := "extends \"res://src/terrain/voxel_slice.gd\"\nfunc get_runs_at_tile(_t: Vector2i) -> Array:\n\treturn []\nfunc get_voxel_height_at(_w: Vector2) -> float:\n\treturn 0.0\nfunc sample_support_height_at(_w: Vector2, _y: float) -> float:\n\treturn 0.0 if _y >= 0.0 else -96.0\nfunc get_column_runs_at(_w: Vector2) -> Array:\n\treturn [{ \"bottom\": -96.0, \"top\": 0.0 }]\nfunc has_edit_near(_t: Vector2i, _r: int) -> bool:\n\treturn false\n"


func _test_remote_footsteps_offset() -> void:
	_begin()
	var gr := _root()
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var player = _script(OFFSET_PLAYER_SRC).new()
	var off := Vector3(-4096.0, 0.0, 2048.0)
	var world := Vector3(4100.0, 0.0, -2045.0)   # a remote player 4 m / 3 m from the listener, in world metres
	player.stub_off = off
	player.stub_scene = Vector3(world.x + off.x - 4.0, 0.0, world.z + off.z - 3.0)
	gr._terrain = terrain
	gr._player = player
	gr._audio_wiring.wire(gr)
	_walk_remote(gr._audio_wiring, 9, world, 0.4, 4)   # 1.6 m: one step
	assert_eq(_traced(), ["footstep.grass"], "a remote step is heard near a rebased listener")
	var at: Vector3 = Sound.trace[0]["position"]
	assert_true(at.distance_to(player.stub_scene) < 8.0, "placed in the listener's scene (world + offset), not at world (%s)" % at)
	assert_true(absf(at.z - (world.z + off.z)) < 0.001, "at the remote's feet + the offset")
	_free_root(gr, [player, terrain])
	_end()


func _test_remote_rider_silent() -> void:
	_begin()
	var gr := _root()
	gr._is_client = true
	var terrain: Node = _script(BIOME_STUB_SRC).new()
	var player = _script(STUB_PLAYER_SRC).new()
	var creature: Node = _script(PINNED_CREATURE_SRC).new()
	var voxel: Node = _script(FLAT_VOXEL_SRC).new()
	gr._terrain = terrain
	gr._player = player
	gr._creature = creature
	gr._voxel = voxel
	gr._audio_wiring.wire(gr)
	var aw = gr._audio_wiring
	# The host says another player (a redacted handle) rides wolf w1, which walks beside the remote body.
	aw._on_mount_changed("ab12", "w1")
	for i in 9:   # the wolf carries its rider: both move together
		var at := Vector3(2.0 + 0.4 * i, 0.0, 1.0)
		creature.pinned["w1"] = WorldPos.from_world(at.x, at.y, at.z)
		aw._on_remote_player_state(6, at)
	assert_eq(_traced(), [], "a remote rider on a client makes no human steps")
	aw._on_mount_changed("ab12", "")
	assert_true(aw._client_mounts.is_empty(), "a dismount forgets the mount")
	_walk_remote(aw, 7, Vector3(2.0, 0.0, 1.0), 0.4, 8)
	assert_eq(_traced().size(), 2, "on foot again, the same walk steps")
	Sound.trace.clear()
	_walk_remote(aw, 11, Vector3(2.0, 1.5, 4.0), 0.4, 8)   # 1.5 m above the ground: flying, jumping, falling
	assert_eq(_traced(), [], "a body off the ground makes no steps")
	_walk_remote(aw, 12, Vector3(2.0, -0.5, 4.0), 0.4, 8)   # inside this machine's ground: the host's is lower
	assert_eq(_traced().size(), 2, "a body standing in ground this machine has not seen dug still steps")
	gr._voxel = null
	gr._creature = null
	_free_root(gr, [player, terrain, creature, voxel])
	_end()
