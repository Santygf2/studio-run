extends SceneTree

## Headless verification for Studio Run: Overdrive 3D.
## Run: godot --headless --script res://tools/test_overdrive_3d.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Focused on the 3D/audio jump: Stage3D scene graph, HDR glow + fog, guitar
## showcase, GPU particles, live spectrum, single 65 s master contract,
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
	print("\n[project] renderer, viewport, six real songs, 24 beatmaps")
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
			_approx(float(song.get("duration", 0.0)), 65.0, 0.001,
				"%s is 65 s" % song_id)
			for difficulty: String in DIFFICULTIES:
				_check(FileAccess.file_exists(
					"res://data/beatmaps/%s_%s.json" % [song_id, difficulty]),
					"%s_%s beatmap exists" % [song_id, difficulty])

	var pieces: Variant = _read_json(PIECES_PATH)
	if pieces is Array:
		_eq((pieces as Array).size(), 12, "twelve electric guitars")
		for item: Variant in pieces:
			if item is Dictionary:
				_check(FileAccess.file_exists(
					str((item as Dictionary).get("imagePath", ""))),
					"%s product image exists" % str((item as Dictionary).get("id", "")))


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
	_check(stage.get_note_pool_size() >= 32, "3D note pool exists")
	_check(stage.get_amp_cone_count() >= 12, "amp cones exist")
	_check(stage.get_laser_count() >= 4, "lasers exist")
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
		_eq(environment.background_color, Color("#060812"),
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
	_eq((colors.get("rail") as Color), Color("#FFE600"), "rails turn gold")
	_eq((colors.get("plasma") as Color), Color("#FFE600"), "plasma turns gold")
	_check(stage.get_camera().fov >= 0.0, "camera is usable")
	stage.trigger_hit(0, "CHORD")
	stage.trigger_hit(1, "PERFECT")
	stage.set_overdrive(false)
	stage.set_menu_mode(true)
	_check(stage.is_menu_mode(), "Hangar menu mode")
	stage.set_menu_mode(false)
	stage.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# Audio contract
# ---------------------------------------------------------------------------

func _test_audio_contract() -> void:
	print("\n[audio] single 65 s master · playback type · overdrive · spectrum")
	var audio: Variant = root.get_node_or_null("AudioDirector")
	if audio == null:
		audio = AudioDirectorScript.new()
		audio.name = "AudioDirectorTest"
		root.add_child(audio)
	_check(audio.has_method("start_song"), "AudioDirector.start_song exists")
	var started: bool = audio.start_song(SONG_ID)
	_check(started, "real song starts")
	if not started:
		return
	_check(audio.is_track_running(), "track is running")
	_eq(str(audio.get_song_id()), SONG_ID, "song id")
	_check(audio.is_single_track(), "single-master mode")
	_approx(float(audio.get_song_duration()), 65.0, 0.05, "65 s duration")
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
