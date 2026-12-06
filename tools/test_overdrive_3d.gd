extends SceneTree

## Headless verification for Studio Run: Overdrive 3D.
## Run: godot --headless --script res://tools/test_overdrive_3d.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Focused on the 3D/audio jump: Stage3D scene graph, HDR glow + fog, guitar
## showcase, GPU particles, live spectrum, full/short master contract,
## vector-only stars and the untouched Replay/WebBridge contracts. The full
## gameplay flow lives in tools/test_guitar_flash.gd.

const Stage3DScene = preload("res://scenes/Stage3D.tscn")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")
const ReplayCodecScript = preload("res://scripts/core/ReplayCodec.gd")
const VectorStarScript = preload("res://scripts/ui/VectorStar.gd")
const SONG_ID := "smoke_on_the_water"
const SONGS_PATH := "res://data/songs.json"
const PIECES_PATH := "res://data/pieces.json"
const REAL_SONG_IDS := [
	"smoke_on_the_water", "back_in_black", "sweet_child",
	"hotel_california", "master_of_puppets", "through_the_fire",
]
const DIFFICULTIES := ["easy", "normal", "hard", "expert"]
const MODES := ["full", "short"]

var _checks := 0
var _failures: Array[String] = []


func _initialize() -> void:
	_run()


func _run() -> void:
	print("== Studio Run: Overdrive 3D tests ==")
	await process_frame
	await process_frame

	_test_project_and_data()
	_test_vector_only_ui()
	await _test_stage3d()
	_test_audio_contract()
	_test_replay_and_web_bridge()
	await _test_hangar_stage()
	_finish()


# ---------------------------------------------------------------------------
# Project + data
# ---------------------------------------------------------------------------

func _test_project_and_data() -> void:
	print("\n[project] renderer, viewport, six real songs, 48 beatmaps")
	_eq(str(ProjectSettings.get_setting("application/config/name")),
		"Studio Run: Overdrive 3D", "Overdrive 3D project name")
	_eq(int(ProjectSettings.get_setting("display/window/size/viewport_width")), 1280,
		"viewport width 1280")
	_eq(int(ProjectSettings.get_setting("display/window/size/viewport_height")), 720,
		"viewport height 720")
	_eq(str(ProjectSettings.get_setting("display/window/stretch/mode")),
		"canvas_items", "canvas_items stretch")
	_eq(str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
		"gl_compatibility", "gl_compatibility / WebGL2 renderer")
	# Two-handed lane keys + P/Escape pause.
	var expected_keys := [KEY_A, KEY_S, KEY_J, KEY_K]
	for lane in range(4):
		var events := InputMap.action_get_events("lane_%d" % lane)
		_check(not events.is_empty(), "lane_%d action exists" % lane)
		if not events.is_empty():
			_eq(int((events[0] as InputEventKey).physical_keycode),
				int(expected_keys[lane]), "lane_%d is %s" % [
					lane, ["A", "S", "J", "K"][lane],
				])
	_check(InputMap.has_action("pause_game"), "pause_game action exists")
	var pause_has_p := false
	for event: Variant in InputMap.action_get_events("pause_game"):
		if event is InputEventKey \
				and int((event as InputEventKey).physical_keycode) == int(KEY_P):
			pause_has_p = true
	_check(pause_has_p, "P pauses / resumes the run")

	var songs: Variant = _read_json(SONGS_PATH)
	_check(songs is Array, "songs.json is an array")
	if songs is Array:
		_eq((songs as Array).size(), 6, "six real songs")
		for item: Variant in songs:
			if not item is Dictionary:
				continue
			var song: Dictionary = item
			var song_id := str(song.get("songId", ""))
			_check(REAL_SONG_IDS.has(song_id), "%s is a real song" % song_id)
			_check(float(song.get("bpm", 0.0)) > 60.0, "%s has detected BPM" % song_id)
			_check(float(song.get("fullDuration", 0.0)) > 30.0
				and float(song.get("fullDuration", 0.0)) <= 300.05,
				"%s full master is <= 300 s" % song_id)
			_check(float(song.get("shortDuration", 0.0)) > 30.0
				and float(song.get("shortDuration", 0.0)) <= 65.5,
				"%s short master is ~65 s" % song_id)
			for mode: String in MODES:
				for difficulty: String in DIFFICULTIES:
					_check(FileAccess.file_exists(
						"res://data/beatmaps/%s_%s_%s.json" % [
							song_id, mode, difficulty,
						]),
						"%s_%s_%s beatmap exists" % [
							song_id, mode, difficulty,
						])

	var pieces: Variant = _read_json(PIECES_PATH)
	if pieces is Array:
		_eq((pieces as Array).size(), 10, "ten exotic electric guitars")
		for item: Variant in pieces:
			if item is Dictionary:
				var p: Dictionary = item
				_check(not str(p.get("shape", "")).is_empty(),
					"%s has vector shape" % str(p.get("id", "")))
				_check(p.has("priceCoins"),
					"%s has priceCoins" % str(p.get("id", "")))
				_check(not str(p.get("perk", "")).is_empty(),
					"%s has perk field" % str(p.get("id", "")))


func _test_vector_only_ui() -> void:
	print("\n[ui] vector stars · zero Unicode star glyphs")
	var star := VectorStarScript.new(64.0, true)
	_check(star.is_filled(), "VectorStar starts filled")
	star.set_filled(false)
	_check(not star.is_filled(), "VectorStar can be emptied")
	star.set_filled(true)
	star.play_pop(0.0)
	_check(star.custom_minimum_size == Vector2(64, 64), "VectorStar has a size")
	star.free()

	var offenders: Array[String] = []
	for path: String in _script_files("res://scripts"):
		var text := FileAccess.get_file_as_string(path)
		if text.contains("★") or text.contains("☆"):
			offenders.append(path)
	_check(offenders.is_empty(),
		"no Unicode star glyphs in scripts (%s)" % ", ".join(offenders))


# ---------------------------------------------------------------------------
# Stage3D
# ---------------------------------------------------------------------------

func _test_stage3d() -> void:
	print("\n[Stage3D] HDR glow, fog, showcase, lasers, GPU sparks and pillars")
	var stage: Node3D = Stage3DScene.instantiate() as Node3D
	_check(stage != null, "scenes/Stage3D.tscn instantiates")
	if stage == null:
		return
	var pieces: Variant = _read_json(PIECES_PATH)
	var piece: Dictionary = {}
	if pieces is Array and not (pieces as Array).is_empty():
		piece = (pieces as Array)[0] as Dictionary
	var songs: Variant = _read_json(SONGS_PATH)
	var song: Dictionary = {}
	if songs is Array and not (songs as Array).is_empty():
		song = (songs as Array)[0] as Dictionary
	stage.configure(piece, song, "expert")
	root.add_child(stage)
	await process_frame

	_check(stage.is_built(), "stage builds")
	_check(stage.has_camera(), "Camera3D exists")
	_eq(stage.get_receptor_count(), 4, "four receptors")
	for lane in range(4):
		_eq(stage.get_receptor_key_label(lane), ["A", "S", "J", "K"][lane],
			"receptor %d shows its A/S/J/K plate" % lane)
	_eq(stage.get_receptor_label_count(), 4, "four chrome key plates")
	_eq(stage.get_receptor_core_count(), 4, "four neon receptor cores")
	_check(stage.get_sustain_fx_count() >= 8, "held sustains own spark jets + arcs")
	_check(stage.get_note_pool_size() >= 32, "3D note pool exists")
	_check(stage.get_amp_cone_count() >= 12, "amp cones exist")
	_check(stage.get_laser_count() >= 4, "lasers exist")
	_check(stage.get_spotlight_count() >= 4, "volumetric spotlights exist")
	_check(stage.get_showcase_ray_count() >= 4, "holographic pedestal rays exist")
	_eq(stage.get_receptor_pillar_count(), 4, "light pillars exist")
	_check(stage.get_showcase_node() != null, "guitar showcase exists")
	_check(stage.get_showcase_piece_id() == str(piece.get("id", "")),
		"showcase uses the equipped guitar")
	_check(stage.get_gpu_particle_count() >= 5, "GPUParticles3D mounted")

	var environment: Environment = stage.get_environment()
	_check(environment != null, "WorldEnvironment exists")
	if environment != null:
		_check(environment.glow_enabled, "glow/bloom enabled")
		_check(environment.glow_intensity >= 1.0, "glow is intense")
		_check(environment.fog_enabled, "neon fog enabled")
		_eq(int(environment.fog_mode), int(Environment.FOG_MODE_EXPONENTIAL),
			"fog is exponential for GLES3/WebGL2")
		_eq(environment.background_color, Color("#03040A"),
			"deep cyber-stadium background")
	stage.set_showcase_piece(piece)
	stage.update_state(0.016, {
		"run_time": 2.5,
		"active_sustains": [],
		"overdrive": false,
		"held_lanes": [true, false, false, false],
		"lane_flash": [1.0, 0.0, 0.0, 0.0],
		"shake": 0.4,
		"spectrum": [0.8, 0.5, 0.3, 0.1],
		"spectrum_energy": 0.4,
	})
	_eq(stage.get_spectrum_bands().size(), 4, "four spectrum bands reach the stage")
	stage.set_overdrive(true)
	var colors: Dictionary = stage.get_stage_colors()
	_eq((colors.get("rail") as Color), Color("#FFD600"), "rails turn gold")
	_eq((colors.get("plasma") as Color), Color("#FFD600"), "plasma turns gold")
	_check(stage.get_camera().fov >= 0.0, "camera is usable")
	stage.trigger_hit(0, "CHORD")
	stage.trigger_hit(1, "PERFECT")
	stage.set_overdrive(false)
	stage.set_sustain_lane(2, true)
	_check(stage.is_sustain_lane_active(2), "held sustain activates lane FX")
	stage.set_sustain_lane(2, false)
	stage.set_menu_mode(true)
	_check(stage.is_menu_mode(), "Hangar menu mode")
	var camera_before: Vector3 = stage.get_camera().position
	stage.update_state(0.4, {
		"run_time": 0.0,
		"spectrum": [0.2, 0.1, 0.1, 0.05],
		"spectrum_energy": 0.1,
	})
	_check(camera_before.distance_to(stage.get_camera().position) > 0.01,
		"menu camera orbits the concert set")
	stage.set_celebration(3)
	_check(stage.is_celebration_active(), "PostRun celebration mode")
	_eq(stage.get_celebration_stars(), 3, "PostRun celebration stars")
	_check(stage.get_celebration_emitter_count() >= 2,
		"golden fireworks emitters mounted")
	if environment != null:
		_check(environment.background_color == Color("#1A1204"),
			"starred celebration arena is gold")
	stage.set_celebration(0)
	if environment != null:
		_check(environment.background_color == Color("#04081A"),
			"failed run celebration arena is cold blue")
	stage.set_celebration(-1)
	stage.set_menu_mode(false)
	stage.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# Audio contract
# ---------------------------------------------------------------------------

func _test_audio_contract() -> void:
	print("\n[audio] full/short masters · playback type · overdrive · spectrum")
	var audio: Variant = root.get_node_or_null("AudioDirector")
	if audio == null:
		audio = AudioDirectorScript.new()
		audio.name = "AudioDirectorTest"
		root.add_child(audio)
	var full_duration := 65.0
	var short_duration := 65.0
	var songs: Variant = _read_json(SONGS_PATH)
	if songs is Array:
		for item: Variant in songs:
			if item is Dictionary and str((item as Dictionary).get("songId", "")) == SONG_ID:
				full_duration = float((item as Dictionary).get("fullDuration", 65.0))
				short_duration = float((item as Dictionary).get("shortDuration", 65.0))
	_check(audio.has_method("start_song"), "AudioDirector.start_song exists")
	var started: bool = audio.start_song(SONG_ID)
	_check(started, "real full song starts")
	if not started:
		return
	_check(audio.is_track_running(), "track is running")
	_eq(str(audio.get_song_id()), SONG_ID, "song id")
	_check(audio.is_single_track(), "single-master mode")
	_eq(str(audio.get_song_mode()), "full", "full mode is the default")
	_approx(float(audio.get_song_duration()), full_duration, 0.05,
		"full duration")
	var backing: AudioStreamPlayer = audio.get_backing_player() as AudioStreamPlayer
	_check(backing != null, "backing player exists")
	if backing != null:
		var expected := (
			AudioServer.PLAYBACK_TYPE_DEFAULT
			if OS.has_feature("web")
			else AudioServer.PLAYBACK_TYPE_STREAM
		)
		_check(backing.playback_type == expected, "platform playback type")
		_check(backing.stream is AudioStreamOggVorbis, "master is Ogg Vorbis")
		if backing.stream is AudioStreamOggVorbis:
			_check(not (backing.stream as AudioStreamOggVorbis).loop,
				"master loop is disabled")
	_check(audio.has_method("is_single_track"), "single-master API")
	_check(audio.has_method("get_spectrum_bands"), "spectrum API")
	_eq(audio.get_spectrum_bands().size(), 4, "four spectrum bands")
	audio.set_overdrive(true)
	_approx(float(audio.get_overdrive_boost_db()), 2.5, 0.001,
		"overdrive boost is +2.5 dB")
	if backing != null:
		_approx(backing.volume_db, 2.5, 0.06, "master gets the boost")
	audio.set_overdrive(false)
	_check(audio.start_song(SONG_ID, "short"), "short master starts")
	_eq(str(audio.get_song_mode()), "short", "short mode selected")
	_approx(float(audio.get_song_duration()), short_duration, 0.05,
		"short duration")
	audio.stop_all()
	_check(not audio.is_track_running(), "stop_all stops the master")


# ---------------------------------------------------------------------------
# Replay / WebBridge contracts
# ---------------------------------------------------------------------------

func _test_replay_and_web_bridge() -> void:
	print("\n[contracts] ReplayCodec + WebBridge remain untouched")
	var token := ReplayCodecScript.encode_replay({
		"v": 1,
		"songId": SONG_ID,
		"difficulty": "expert",
		"pieceId": "squier_tele_butterscotch",
		"score": 123456,
		"stars": 3,
		"maxCombo": 321,
		"seed": 42,
	})
	_check(not token.is_empty(), "replay token encodes")
	var decoded := ReplayCodecScript.decode_replay(token)
	_eq(str(decoded.get("songId", "")), SONG_ID, "replay song id roundtrips")
	_eq(int(decoded.get("stars", 0)), 3, "replay stars roundtrip")
	_eq(ReplayCodecScript.decode_replay("!!!!").size(), 0,
		"invalid replay token is rejected")

	var bridge: Variant = root.get_node_or_null("WebBridge")
	_check(bridge != null, "WebBridge autoload exists")
	if bridge != null:
		bridge.clear_last_message()
		var product: Dictionary = bridge.open_product("fender-player-ii-stratocaster")
		_eq(str(product.get("type", "")), "STUDIO_RUN_OPEN_PRODUCT",
			"WebBridge product payload")
		var coupon: Dictionary = bridge.notify_coupon("STUDIO-HALF-20")
		_eq(str(coupon.get("code", "")), "STUDIO-HALF-20",
			"real coupon passes through WebBridge")


# ---------------------------------------------------------------------------
# Hangar stage backdrop
# ---------------------------------------------------------------------------

func _test_hangar_stage() -> void:
	print("\n[Hangar] living Stage3D backdrop in menu mode")
	var packed: PackedScene = load("res://scenes/Main.tscn")
	_check(packed != null, "Main.tscn loads")
	if packed == null:
		return
	var main: Node = packed.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	var hangar: Variant = main.get_current_view()
	_check(hangar != null, "Hangar is the first view")
	if hangar != null and hangar.get_view_id() == "hangar":
		_check(hangar.get_stage() != null, "Hangar mounts Stage3D")
		if hangar.get_stage() != null:
			_check(hangar.get_stage().is_menu_mode(), "backdrop runs in menu mode")
		_eq(hangar.get_song_count(), 6, "Hangar lists six real songs")
	if main.has_method("get_audio"):
		var audio: Variant = main.get_audio()
		if audio != null and audio.has_method("stop_all"):
			audio.stop_all()
	main.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _script_files(root_path: String) -> Array[String]:
	var result: Array[String] = []
	var directory := DirAccess.open(root_path)
	if directory == null:
		return result
	directory.list_dir_begin()
	var name := directory.get_next()
	while not name.is_empty():
		var full := root_path.path_join(name)
		if directory.current_is_dir():
			result.append_array(_script_files(full))
		elif name.ends_with(".gd"):
			result.append(full)
		name = directory.get_next()
	directory.list_dir_end()
	return result


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		_fail("missing file %s" % path)
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _finish() -> void:
	print("")
	if _failures.is_empty():
		print("PASS: %d checks" % _checks)
		quit(0)
	else:
		print("FAIL: %d/%d checks failed" % [_failures.size(), _checks])
		for failure: String in _failures:
			print("  - ", failure)
		quit(1)


func _eq(actual: Variant, expected: Variant, label: String) -> void:
	_check(actual == expected,
		"%s (expected %s, got %s)" % [label, str(expected), str(actual)])


func _approx(actual: float, expected: float, tolerance: float,
		label: String) -> void:
	_check(absf(actual - expected) <= tolerance,
		"%s (expected %.6f +/- %.6f, got %.6f)" % [
			label, expected, tolerance, actual,
		])


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_fail(label)


func _fail(label: String) -> void:
	_failures.append(label)
	print("  FAIL: ", label)
