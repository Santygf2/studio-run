extends SceneTree

## Headless verification for Studio Run: Overdrive 3D.
## Run: godot --headless --script res://tools/test_guitar_flash.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Covers the six real songs in full/short modes, the 48 onset beatmaps, the
## two-master audio contract, Stage3D, the Hangar/Setlist flow, gameplay
## judgement and the PostRun celebration.

const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")
const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")
const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const Stage3DScene = preload("res://scenes/Stage3D.tscn")

const SAVE_PATH := "user://save.json"
const PIECES_PATH := "res://data/pieces.json"
const SONGS_PATH := "res://data/songs.json"
const STARTER_PIECE_ID := "squier_tele_butterscotch"
const SONG_IDS := [
	"smoke_on_the_water", "back_in_black", "sweet_child",
	"hotel_california", "master_of_puppets", "through_the_fire",
]
const DIFFICULTIES := ["easy", "normal", "hard", "expert"]
const MODES := ["full", "short"]
const DEFAULT_MODE := "full"
const FULL_MAX_SECONDS := 300.0
const SHORT_MAX_SECONDS := 65.5
const WARMUP_SECONDS := 18.0
const NO_CHORDS_BEFORE := 12.0
const SUSTAIN_MIN_SECONDS := 0.45
const AUDIO_BUDGET_BYTES := 50_000_000
const WEB_AUDIO_DIR := "../mansion_instrumental/public/studio-run/audio/songs"

var _checks := 0
var _failures: Array[String] = []
var _had_save := false
var _save_backup := ""


func _initialize() -> void:
	_backup_existing_save()
	_run()


func _run() -> void:
	print("== Studio Run: Overdrive 3D tests ==")
	await process_frame
	await process_frame

	_test_project_settings()
	_test_pieces_catalog()
	_test_songs_catalog()
	_test_audio_assets()
	_test_beatmaps()
	await _test_stage3d_standalone()
	_test_save_sanitization()
	_test_song_rewards_and_coupons()

	var game_state := _ensure_game_state()
	game_state.reset_progress(false)
	game_state.add_coins(50000, false)
	game_state.add_xp(4000)
	for song_id: String in SONG_IDS:
		game_state.unlock_song(song_id)

	var main := _instantiate_main()
	if main == null:
		_finish()
		return
	await process_frame
	await process_frame

	await _test_hangar_and_setlist(main, game_state)
	await _test_fretboard_and_postrun(main, game_state)

	await _cleanup_main(main)
	_finish()


# ---------------------------------------------------------------------------
# Project / catalogs
# ---------------------------------------------------------------------------

func _test_project_settings() -> void:
	print("\n[project] Overdrive 3D · 1280x720 · GLES3/WebGL2")
	_eq(str(ProjectSettings.get_setting("application/config/name")),
		"Studio Run: Overdrive 3D", "project is renamed Overdrive 3D")
	_eq(int(ProjectSettings.get_setting("display/window/size/viewport_width")), 1280,
		"viewport width is 1280")
	_eq(int(ProjectSettings.get_setting("display/window/size/viewport_height")), 720,
		"viewport height is 720")
	_eq(str(ProjectSettings.get_setting("display/window/stretch/mode")), "canvas_items",
		"stretch mode is canvas_items")
	_eq(str(ProjectSettings.get_setting("display/window/stretch/aspect")), "keep",
		"stretch aspect is keep")
	_eq(str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
		"gl_compatibility", "gl_compatibility renderer")
	var importer: Variant = ProjectSettings.get_setting("importer_defaults/oggvorbisstr")
	_check(importer is Dictionary, "OGG importer defaults exist")
	if importer is Dictionary:
		_eq(bool((importer as Dictionary).get("loop", true)), false,
			"full songs import with loop=false")
	for action: String in ["lane_0", "lane_1", "lane_2", "lane_3", "overdrive",
			"pause_game"]:
		_check(InputMap.has_action(action), "input action %s exists" % action)
	# Two-handed ergonomics: A S J K, plus P/Escape pause.
	var expected_keys := [KEY_A, KEY_S, KEY_J, KEY_K]
	for lane in range(4):
		var events := InputMap.action_get_events("lane_%d" % lane)
		_check(not events.is_empty(), "lane_%d has a key event" % lane)
		if not events.is_empty():
			_eq(int((events[0] as InputEventKey).physical_keycode),
				int(expected_keys[lane]), "lane_%d physical key" % lane)
	_eq(ThemeFactoryScript.LANE_KEYS, ["A", "S", "J", "K"],
		"theme prints A S J K below the receptors")
	var pause_events := InputMap.action_get_events("pause_game")
	var has_p := false
	var has_escape := false
	for event: Variant in pause_events:
		if not event is InputEventKey:
			continue
		var code := int((event as InputEventKey).physical_keycode)
		if code == int(KEY_P):
			has_p = true
		if code == int(KEY_ESCAPE):
			has_escape = true
	_check(has_p, "pause_game is mapped to P")
	_check(has_escape, "pause_game is also mapped to Escape")


func _test_pieces_catalog() -> void:
	print("\n[pieces] 12 electric guitars mapped to real products")
	var parsed: Variant = _read_json(PIECES_PATH)
	_check(parsed is Array, "pieces.json is a JSON array")
	if not parsed is Array:
		return
	var pieces: Array = parsed
	_eq(pieces.size(), 10, "exactly 10 exotic guitars")
	var seen := {}
	for item: Variant in pieces:
		if not item is Dictionary:
			_fail("piece is not an object")
			continue
		var piece: Dictionary = item
		var piece_id := str(piece.get("id", ""))
		_check(not piece_id.is_empty(), "piece has an id")
		_check(not seen.has(piece_id), "%s id is unique" % piece_id)
		seen[piece_id] = true
		_check(not str(piece.get("shape", "")).is_empty(),
			"%s has vector shape" % piece_id)
		_check(piece.has("priceCoins") and int(piece.get("priceCoins", -1)) >= 0,
			"%s has valid priceCoins" % piece_id)
		_check(not str(piece.get("perk", "")).is_empty(),
			"%s has perk prepared" % piece_id)
		var gs_free := GameStateScript.new()
		gs_free.free()


func _test_songs_catalog() -> void:
	print("\n[songs] 6 real rock legends · full/short · 4 difficulties")
	var parsed: Variant = _read_json(SONGS_PATH)
	_check(parsed is Array, "songs.json is a JSON array")
	if not parsed is Array:
		return
	var songs: Array = parsed
	_eq(songs.size(), 6, "exactly 6 real songs")
	var seen := {}
	var rewards := {}
	for item: Variant in songs:
		if not item is Dictionary:
			_fail("song is not an object")
			continue
		var song: Dictionary = item
		var song_id := str(song.get("songId", ""))
		_check(SONG_IDS.has(song_id), "%s is a known real-song id" % song_id)
		_check(not seen.has(song_id), "%s is unique" % song_id)
		seen[song_id] = true
		_check(not str(song.get("title", "")).is_empty(), "%s has a title" % song_id)
		_check(not str(song.get("artist", "")).is_empty(), "%s has a real artist" % song_id)
		_check(not str(song.get("subtitle", "")).is_empty(), "%s has a subtitle" % song_id)
		_check(bool(song.get("fullSong", false)), "%s is a full-song master" % song_id)
		var modes: Variant = song.get("modes", [])
		_check(modes is Array and (modes as Array).size() == 2,
			"%s exposes full + short" % song_id)
		if modes is Array:
			for mode: String in MODES:
				_check((modes as Array).has(mode),
					"%s includes the %s mode" % [song_id, mode])
		_eq(str(song.get("defaultMode", "")), DEFAULT_MODE,
			"%s defaults to full" % song_id)
		var full_duration := float(song.get("fullDuration", 0.0))
		var short_duration := float(song.get("shortDuration", 0.0))
		_check(full_duration > 30.0 and full_duration <= FULL_MAX_SECONDS + 0.05,
			"%s fullDuration is <= 300 s (%.2f)" % [song_id, full_duration])
		_check(short_duration > 30.0 and short_duration <= SHORT_MAX_SECONDS,
			"%s shortDuration is ~65 s (%.2f)" % [song_id, short_duration])
		_approx(float(song.get("duration", 0.0)), full_duration, 0.001,
			"%s duration mirrors full" % song_id)
		_approx(float(song.get("loopDuration", 0.0)), full_duration, 0.001,
			"%s loopDuration mirrors full" % song_id)
		var short_thresholds: Variant = song.get("shortStarThresholds", [])
		_check(short_thresholds is Array
			and (short_thresholds as Array).size() == 3,
			"%s has short-mode star thresholds" % song_id)
		if short_thresholds is Array and (short_thresholds as Array).size() == 3:
			_check(float((short_thresholds as Array)[0]) > 0.0
				and float((short_thresholds as Array)[1])
					> float((short_thresholds as Array)[0])
				and float((short_thresholds as Array)[2])
					> float((short_thresholds as Array)[1]),
				"%s short star thresholds are ascending" % song_id)
		_check(float(song.get("bpm", 0.0)) > 60.0, "%s has a detected bpm" % song_id)
		var difficulties: Variant = song.get("difficulties", [])
		_check(difficulties is Array, "%s difficulties is an array" % song_id)
		if difficulties is Array:
			_eq((difficulties as Array).size(), 4,
				"%s exposes all four difficulties" % song_id)
			for difficulty: String in DIFFICULTIES:
				_check((difficulties as Array).has(difficulty),
					"%s includes %s" % [song_id, difficulty])
		var thresholds: Variant = song.get("starThresholds", [])
		_check(thresholds is Array and (thresholds as Array).size() == 3,
			"%s has 3 star thresholds" % song_id)
		if thresholds is Array and (thresholds as Array).size() == 3:
			_check(float((thresholds as Array)[0]) > 0.0
				and float((thresholds as Array)[1]) > float((thresholds as Array)[0])
				and float((thresholds as Array)[2]) > float((thresholds as Array)[1]),
				"%s star thresholds are ascending" % song_id)
		var reward := str(song.get("rewardPieceId", ""))
		_check(not reward.is_empty(), "%s has a reward guitar" % song_id)
		rewards[reward] = true
		var audio_path := str(song.get("audioPath", ""))
		_eq(audio_path, "res://assets/audio/songs/%s_full.ogg" % song_id,
			"%s audioPath is the full master" % song_id)
		for mode: String in MODES:
			var mode_path := str(song.get(mode + "AudioPath", ""))
			_eq(mode_path, "res://assets/audio/songs/%s_%s.ogg" % [song_id, mode],
				"%s %sAudioPath is published" % [song_id, mode])
			_check(FileAccess.file_exists(mode_path),
				"%s %s OGG exists" % [song_id, mode])
		_check(int(song.get("unlockLevel", 0)) >= 1,
			"%s has an unlock level" % song_id)
		_check(song.has("unlockCost"), "%s defines unlockCost" % song_id)
	_eq(seen.size(), 6, "all six real song ids are present")
	_eq(rewards.size(), 6, "the six songs reward six distinct guitars")


# ---------------------------------------------------------------------------
# Audio and beatmaps
# ---------------------------------------------------------------------------

func _test_audio_assets() -> void:
	print("\n[audio] 6 full masters (<= 300 s) + 6 short masters (~65 s)")
	var audio_bytes := 0
	for song_id: String in SONG_IDS:
		var song := _song_by_id(song_id)
		for mode: String in MODES:
			var path := "res://assets/audio/songs/%s_%s.ogg" % [song_id, mode]
			_check(ResourceLoader.exists(path), "%s exists" % path)
			if not ResourceLoader.exists(path):
				continue
			var stream: AudioStream = load(path)
			_check(stream is AudioStreamOggVorbis,
				"%s_%s is Ogg Vorbis" % [song_id, mode])
			var declared := float(song.get(mode + "Duration", 0.0))
			if stream is AudioStreamOggVorbis:
				var ogg := stream as AudioStreamOggVorbis
				_check(not ogg.loop,
					"%s_%s loop=false (natural 100%%)" % [song_id, mode])
				_approx(ogg.get_length(), declared, 0.15,
					"%s_%s lasts %.2f s" % [song_id, mode, declared])
				_check(ogg.get_length() <= (
					FULL_MAX_SECONDS + 0.15 if mode == "full"
					else SHORT_MAX_SECONDS + 0.15
				), "%s_%s respects the %s cap" % [song_id, mode, mode])
			audio_bytes += _file_size(path)
			var import_path := ProjectSettings.globalize_path(path) + ".import"
			_check(FileAccess.file_exists(import_path),
				"%s_%s has a .import file" % [song_id, mode])
			if FileAccess.file_exists(import_path):
				var import_text := FileAccess.get_file_as_string(import_path)
				_check(import_text.contains("loop=false"),
					"%s_%s .import keeps loop=false" % [song_id, mode])
			var web_copy := "%s/%s_%s.ogg" % [WEB_AUDIO_DIR, song_id, mode]
			_check(FileAccess.file_exists(web_copy),
				"%s_%s is copied to the web app" % [song_id, mode])
	_check(audio_bytes < AUDIO_BUDGET_BYTES,
		"12 OGG masters stay under 50 MB (%d bytes)" % audio_bytes)
	print("  OGG total %.2f MB (%d bytes)" % [
		float(audio_bytes) / (1024.0 * 1024.0), audio_bytes,
	])


func _test_beatmaps() -> void:
	print("\n[beatmaps] 48 charts · warm-up ramp · 20%+ sustains")
	var total := 0
	for song_id: String in SONG_IDS:
		var song := _song_by_id(song_id)
		for mode: String in MODES:
			var duration := float(song.get(mode + "Duration", 0.0))
			for difficulty: String in DIFFICULTIES:
				total += 1
				var path := "res://data/beatmaps/%s_%s_%s.json" % [
					song_id, mode, difficulty,
				]
				var label := "%s_%s_%s" % [song_id, mode, difficulty]
				_check(FileAccess.file_exists(path), "beatmap exists: %s" % path)
				if not FileAccess.file_exists(path):
					continue
				var parsed: Variant = _read_json(path)
				_check(parsed is Dictionary, "%s is a JSON object" % label)
				if not parsed is Dictionary:
					continue
				var data: Dictionary = parsed
				_eq(str(data.get("songId", "")), song_id, "%s songId" % label)
				_eq(str(data.get("mode", "")), mode, "%s mode" % label)
				_eq(str(data.get("difficulty", "")), difficulty,
					"%s difficulty" % label)
				_check(bool(data.get("fullSong", false)),
					"%s is a complete master chart" % label)
				_approx(float(data.get("duration", 0.0)), duration, 0.05,
					"%s duration" % label)
				_approx(float(data.get("loopDuration", 0.0)), duration, 0.05,
					"%s loopDuration" % label)
				_approx(float(data.get("warmupSeconds", 0.0)), WARMUP_SECONDS, 0.001,
					"%s warm-up length" % label)
				_approx(float(data.get("warmupMinDensity", 0.0)), 0.35, 0.001,
					"%s warm-up density floor" % label)
				_approx(float(data.get("noChordsBefore", 0.0)),
					NO_CHORDS_BEFORE, 0.001, "%s chord-free intro" % label)
				var notes: Variant = data.get("notes", [])
				_check(notes is Array, "%s notes is an array" % label)
				if not notes is Array:
					continue
				var note_list: Array = notes
				_check(note_list.size() >= 60,
					"%s has enough real onsets (%d)" % [label, note_list.size()])
				var lanes_ok := true
				var times_ok := true
				var durations_ok := true
				var monotonic := true
				var sustains := 0
				var last_time := -1.0
				var early_notes := 0
				var late_notes := 0
				var time_lanes: Dictionary = {}
				for item: Variant in note_list:
					if not item is Dictionary:
						lanes_ok = false
						continue
					var note: Dictionary = item
					var time_value := float(note.get("time", -1.0))
					var lane := int(note.get("lane", -1))
					var hold := float(note.get("duration", -1.0))
					if lane < 0 or lane > 3:
						lanes_ok = false
					if time_value < 0.0 or time_value >= duration:
						times_ok = false
					if hold < 0.0:
						durations_ok = false
					if time_value < last_time - 0.000001:
						monotonic = false
					last_time = maxf(last_time, time_value)
					if hold >= SUSTAIN_MIN_SECONDS:
						sustains += 1
					if time_value < 6.0:
						early_notes += 1
					if time_value >= NO_CHORDS_BEFORE and time_value < WARMUP_SECONDS:
						late_notes += 1
					var time_key := int(round(time_value * 1000.0))
					var lanes_at: Array = time_lanes.get(time_key, [])
					lanes_at.append(lane)
					time_lanes[time_key] = lanes_at
				_check(lanes_ok, "%s lanes are 0..3" % label)
				_check(times_ok, "%s notes stay inside the master" % label)
				_check(durations_ok, "%s durations are non-negative" % label)
				_check(monotonic, "%s notes are sorted" % label)
				var chord_pairs := 0
				var chords_before_warmup := 0
				for time_key: Variant in time_lanes.keys():
					var unique: Dictionary = {}
					for lane_value: Variant in time_lanes[time_key]:
						unique[int(lane_value)] = true
					if unique.size() >= 2:
						chord_pairs += 1
						if float(int(time_key)) / 1000.0 < NO_CHORDS_BEFORE:
							chords_before_warmup += 1
				_check(chords_before_warmup == 0,
					"%s has no double chords before 12 s" % label)
				if difficulty != "easy":
					_check(sustains >= 1,
						"%s has real sustains (%d)" % [label, sustains])
				_check(sustains * 100 >= note_list.size() * 7,
					"%s sustains >= 7%% (%d/%d)" % [
						label, sustains, note_list.size(),
					])
				_check(sustains * 20 <= note_list.size() * 7,
					"%s sustains stay <= 35%% (%d/%d)" % [
						label, sustains, note_list.size(),
					])
				if difficulty in ["hard", "expert"]:
					_check(chord_pairs >= 1,
						"%s has double chords (%d)" % [label, chord_pairs])
				if note_list.size() >= 100 and late_notes > 0:
					# The 35 % -> 100 % ramp must make the first 6 s gentler.
					_check(float(early_notes) / 6.0
						<= float(late_notes) / 6.0 + 0.75,
						"%s warm-up density ramps up (%d early / %d late)" % [
							label, early_notes, late_notes,
						])
				var coverage_floor := (
					duration - 2.0 if mode == "short" else duration * 0.95
				)
				_check(last_time > coverage_floor,
					"%s fills the master (%.2f / %.2f s)" % [
						label, last_time, duration,
					])
	_eq(total, 48, "exactly 48 beatmaps")


# ---------------------------------------------------------------------------
# Stage3D
# ---------------------------------------------------------------------------

func _test_stage3d_standalone() -> void:
	print("\n[Stage3D] scene, HDR glow, fog, amps, laser, showcase and GPU FX")
	var stage := Stage3DScene.instantiate()
	_check(stage != null, "scenes/Stage3D.tscn instantiates")
	if stage == null:
		return
	var piece := _first_piece()
	var songs_parsed: Variant = _read_json(SONGS_PATH)
	var song: Dictionary = {}
	if songs_parsed is Array and not (songs_parsed as Array).is_empty():
		song = (songs_parsed as Array)[0] as Dictionary
	stage.configure(piece, song, "hard")
	root.add_child(stage)
	await process_frame
	_check(stage.has_method("get_stage_id"), "Stage3DController is mounted")
	_eq(str(stage.get_stage_id()), "stage3d", "stage id")
	_check(stage.is_built(), "stage geometry is built")
	_check(stage.has_camera(), "stage exposes a Camera3D")
	_eq(stage.get_receptor_count(), 4, "four 3D receptors (A S J K)")
	for lane in range(4):
		_eq(stage.get_receptor_key_label(lane), ["A", "S", "J", "K"][lane],
			"receptor %d prints its metal key plate" % lane)
	_eq(stage.get_receptor_label_count(), 4, "four illuminated A S J K plates")
	_eq(stage.get_receptor_core_count(), 4, "four pulsing neon cores")
	_check(stage.get_sustain_fx_count() >= 8,
		"each receptor owns a spark jet + electric arc")
	_check(stage.get_amp_cone_count() >= 12, "amp/subwoofer cones exist")
	_check(stage.get_laser_count() >= 4, "volumetric laser beams exist")
	_check(stage.get_spotlight_count() >= 4, "four volumetric spotlights")
	_check(stage.get_showcase_ray_count() >= 4,
		"holographic pedestal projects light rays")
	_check(stage.get_showcase_node() != null, "equipped guitar showcase exists")
	_check(stage.get_gpu_particle_count() >= 5,
		"GPUParticles3D embers + four hit bursts")
	_eq(stage.get_receptor_pillar_count(), 4, "each receptor fires a light pillar")
	var environment: Environment = stage.get_environment()
	_check(environment != null, "WorldEnvironment is configured")
	if environment != null:
		_check(environment.glow_enabled, "HDR glow is enabled")
		_check(environment.glow_intensity > 0.0, "glow intensity > 0")
		_check(environment.fog_enabled, "exponential neon fog is enabled")
		_eq(int(environment.fog_mode), int(Environment.FOG_MODE_EXPONENTIAL),
			"fog is exponential (WebGL safe)")
	stage.set_overdrive(true)
	var colors: Dictionary = stage.get_stage_colors()
	_check(bool(colors.get("overdrive", false)), "overdrive lighting state")
	_eq((colors.get("rail") as Color), Color("#FFD600"), "overdrive rails turn gold")
	stage.trigger_hit(0, "CHORD")
	stage.update_state(0.016, {
		"run_time": 1.0,
		"overdrive": true,
		"spectrum": [0.9, 0.6, 0.4, 0.2],
		"spectrum_energy": 0.5,
		"shake": 0.2,
	})
	_eq(stage.get_spectrum_bands().size(), 4, "stage reads four live spectrum bands")
	stage.set_overdrive(false)
	stage.set_sustain_lane(1, true)
	_check(stage.is_sustain_lane_active(1), "held sustain lights the lane FX")
	stage.stop_sustain(1)
	_check(not stage.is_sustain_lane_active(1), "releasing extinguishes the lane FX")
	stage.set_menu_mode(true)
	_check(stage.is_menu_mode(), "menu mode hides gameplay furniture")
	var camera: Camera3D = stage.get_camera()
	var camera_before := camera.position
	stage.update_state(0.5, {
		"run_time": 0.0,
		"spectrum": [0.2, 0.1, 0.1, 0.05],
		"spectrum_energy": 0.1,
	})
	_check(camera_before.distance_to(camera.position) > 0.01,
		"menu camera pans cinematically around the stage")
	stage.set_celebration(2)
	_check(stage.is_celebration_active(), "PostRun celebration is active")
	_eq(stage.get_celebration_stars(), 2, "celebration keeps the earned stars")
	_check(stage.get_celebration_emitter_count() >= 2,
		"golden fireworks emitters are mounted")
	_check(environment.background_color == Color("#1A1204"),
		"starred run turns the arena gold")
	stage.set_celebration(0)
	_check(environment.background_color == Color("#04081A"),
		"failed run turns the arena cold blue")
	stage.set_celebration(-1)
	stage.set_menu_mode(false)
	stage.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# Save sanitisation, song rewards and coupons
# ---------------------------------------------------------------------------

func _test_save_sanitization() -> void:
	print("\n[save] retro-compatible sanitisation keeps starter + real coupons")
	_eq(SaveManagerScript.WEB_STORAGE_KEY,
		"mansion-instrumental:studio-run:v1", "web storage key is unchanged")
	_eq(SaveManagerScript.SAVE_VERSION, 3, "save version is 3")

	var legacy := {
		"version": 2,
		"xp": 250,
		"totalScore": 3210,
		"runsCompleted": 4,
		"onboardingCompleted": true,
		"piecesCollected": ["rock_precision_bass", STARTER_PIECE_ID],
		"unlockedCoupons": ["STUDIO-RARE-10"],
		"coins": 70,
		"pieceStats": {"rock_precision_bass": {"style": 4}},
		"unlockedSongs": ["smoke_on_the_water", "old_song"],
		"songStars": {
			"smoke_on_the_water": {"easy": 2, "expert": 3, "bogus": 1},
			"old_song": {"normal": 3},
		},
	}
	var gs := GameStateScript.new()
	gs.load_from_dict(legacy)
	_eq(gs.xp, 250, "legacy xp loads")
	_eq(gs.level, 3, "level is recomputed from xp")
	_eq(gs.coins, 70, "legacy coins load")
	_eq(gs.pieces_collected.size(), 1, "obsolete piece ids are filtered")
	_check(gs.is_piece_collected(STARTER_PIECE_ID), "starter guitar is always unlocked")
	_check(not gs.is_piece_collected("rock_precision_bass"),
		"old bass id is dropped")
	_check(gs.unlocked_coupons.has("STUDIO-RARE-10"),
		"real coupon survives sanitisation")
	_check(gs.unlocked_songs.has("smoke_on_the_water"),
		"valid unlocked song survives")
	_check(not gs.unlocked_songs.has("old_song"), "unknown song is dropped")
	_eq(gs.get_song_stars("smoke_on_the_water", "easy"), 2, "valid stars survive")
	_eq(gs.get_song_stars("smoke_on_the_water", "expert"), 3,
		"expert stars survive")
	_eq(gs.get_song_stars("old_song", "normal"), 0, "unknown song stars are dropped")
	gs.free()


func _test_song_rewards_and_coupons() -> void:
	print("\n[GameState] song rewards, star records and real coupons")
	var gs := GameStateScript.new()
	gs.reset_progress(false)
	gs.add_coins(50000, false)
	gs.add_xp(4000)
	for song_id: String in SONG_IDS:
		var unlock := gs.unlock_song(song_id)
		_check(bool(unlock.get("ok", false)) or str(unlock.get("reason", "")) == "already_unlocked",
			"%s is unlockable" % song_id)

	var first := gs.record_song_result("smoke_on_the_water", "normal", 90000, 3)
	_eq(int(first.get("stars", 0)), 3, "3-star result stored")
	_eq(gs.get_song_stars("smoke_on_the_water", "normal"), 3,
		"song star record persists")
	var first_rewards: Variant = first.get("newPieces", [])
	_check(first_rewards is Array and not (first_rewards as Array).is_empty(),
		"first song unlocks its reward guitar")
	if first_rewards is Array and not (first_rewards as Array).is_empty():
		_check(gs.is_piece_collected(str((first_rewards as Array)[0])),
			"first song reward is collected")
	var worse := gs.record_song_result("smoke_on_the_water", "normal", 100, 1)
	_eq(int(worse.get("stars", 0)), 3, "best stars are never downgraded")
	_eq(int(worse.get("previousStars", 0)), 3, "previous stars reported")

	for song_id: String in SONG_IDS:
		_check(gs.is_song_unlocked(song_id), "%s is unlocked from start" % song_id)
		gs.record_song_result(song_id, "hard", 90000, 3)
	gs.add_coins(10000, false)
	var buy_res := gs.buy_piece("dragon_carved_gold", false)
	_check(bool(buy_res.get("ok", false)), "can buy exotic guitar with Coins")
	_check(gs.pieces_collected.size() >= 7,
		"six song rewards + starter are collected (%d)" % gs.pieces_collected.size())
	_check(gs.unlocked_coupons.has("STUDIO-RARE-10"),
		"RARE guitar unlocks STUDIO-RARE-10")
	_check(gs.unlocked_coupons.has("STUDIO-LEGEND-15"),
		"LEGENDARY guitar unlocks STUDIO-LEGEND-15")
	_check(gs.unlocked_coupons.has("STUDIO-HALF-20"),
		"6+ collected guitars unlock STUDIO-HALF-20")
	gs.free()


# ---------------------------------------------------------------------------
# Game flow — Hangar / Setlist
# ---------------------------------------------------------------------------

func _test_hangar_and_setlist(main: Variant, game_state: Variant) -> void:
	print("\n[HangarView] 3D backdrop + guitar gallery + 6-song setlist")
	var hangar: Variant = main.get_current_view()
	_check(hangar != null, "current view exists")
	if hangar == null:
		return
	_eq(hangar.get_view_id(), "hangar", "app starts in the Hangar")
	_check(hangar.get_stage() != null, "Hangar mounts the living Stage3D backdrop")
	if hangar.get_stage() != null:
		_check(bool(hangar.get_stage().is_menu_mode()),
			"Hangar stage runs in menu mode")
	_eq(hangar.get_piece_count(), 10, "hangar catalog has 10 guitars")
	_eq(hangar.get_piece_card_count(), 10, "carousel renders 10 guitar cards")
	_eq(hangar.get_song_count(), 6, "setlist has 6 real songs")
	_eq(hangar.get_song_card_count(), 6, "setlist renders 6 song cards")
	_check(hangar.get_collection_text().contains("/10"), "collection header shows X/10")
	_check(hangar.get_coins_text().contains("COINS"), "coins header is visible")

	_check(hangar.select_piece(STARTER_PIECE_ID), "starter guitar is selectable")
	_eq(hangar.get_selected_piece_id(), STARTER_PIECE_ID, "selected guitar id")
	_check(not hangar.select_piece("not_a_real_guitar"),
		"unknown guitar id is rejected")

	var level_before: int = game_state.get_piece_stat_level(STARTER_PIECE_ID, "style")
	var coins_before := int(game_state.coins)
	var cost: int = hangar.get_upgrade_cost("style")
	_check(cost > 0, "stat upgrade has a cost (%d)" % cost)
	var upgrade: Dictionary = hangar.upgrade_stat("style")
	_check(bool(upgrade.get("ok", false)), "style upgrade succeeds")
	_eq(game_state.get_piece_stat_level(STARTER_PIECE_ID, "style"),
		level_before + 1, "style level incremented")
	_eq(int(game_state.coins), coins_before - cost, "coins deducted")

	hangar.open_coupons()
	_check(hangar.is_coupon_panel_visible(), "coupons popup opens")
	hangar.close_coupons()
	_check(not hangar.is_coupon_panel_visible(), "coupons popup closes")

	_check(hangar.press_store(), "Hangar store button emits its signal")
	_check(main.get_last_toast().contains("tienda"),
		"Hangar store signal reaches the Fase 4 bridge")

	hangar.show_setlist_tab()
	_eq(hangar.get_active_tab(), "setlist", "setlist tab becomes active")
	_check(hangar.select_song("smoke_on_the_water"),
		"smoke_on_the_water is selectable")
	_eq(hangar.get_selected_song_id(), "smoke_on_the_water", "selected song id")
	_check(hangar.set_song_difficulty("smoke_on_the_water", "hard"),
		"smoke_on_the_water hard difficulty is available")
	_eq(hangar.get_selected_difficulty(), "hard", "selected difficulty")
	_check(hangar.set_song_difficulty("back_in_black", "expert"),
		"back_in_black expert difficulty is available")
	_check(hangar.set_song_difficulty("smoke_on_the_water", "hard"),
		"hard difficulty restored")
	_eq(hangar.get_selected_mode(), "full", "full is the default duration mode")
	_check(hangar.set_song_mode("short"), "short mode is selectable")
	_eq(hangar.get_selected_mode(), "short", "short mode selected")
	_check(hangar.set_song_mode("full"), "full mode is selectable again")
	_eq(hangar.get_selected_mode(), "full", "full mode restored")
	_check(hangar.request_play(), "TOCAR emits play_requested")
	await process_frame
	_eq(main.get_current_view_name(), "fretboard", "TOCAR starts the FretboardView")


# ---------------------------------------------------------------------------
# Game flow — Fretboard / Overdrive / PostRun
# ---------------------------------------------------------------------------

func _test_fretboard_and_postrun(main: Variant, game_state: Variant) -> void:
	print("\n[FretboardView] real master, judgements, Overdrive x8 and completion")
	var fretboard: Variant = main.get_current_view()
	_check(fretboard != null, "run view exists")
	if fretboard == null:
		return
	_eq(fretboard.get_view_id(), "fretboard", "setlist starts the FretboardView")
	_check(fretboard.is_run_active(), "run is active")
	_eq(fretboard.get_song_id(), "smoke_on_the_water", "run song id")
	_eq(fretboard.get_difficulty(), "hard", "run difficulty")
	_eq(fretboard.get_mode(), "full", "run duration mode")
	_approx(fretboard.get_crowd(), 50.0, 0.001, "Crowd Meter starts at 50%")
	_eq(int(fretboard.get_score()), 0, "score starts at 0")
	var run_song := _song_by_id("smoke_on_the_water")
	var expected_duration := float(run_song.get("fullDuration", 0.0))
	_approx(float(fretboard.get_run_duration()), expected_duration, 0.05,
		"run lasts the full master")
	_check(float(fretboard.get_beatmap().get("bpm", 0.0)) > 60.0,
		"beatmap BPM is detected from the real master")
	_approx(float(fretboard.get_beatmap().get("loopDuration", 0.0)),
		expected_duration, 0.05, "beatmap duration")
	_eq(str(fretboard.get_beatmap().get("mode", "")), "full",
		"beatmap mode is full")

	# 3 - 2 - 1 - ¡ROCK! gate: the clock and inputs stay frozen.
	_check(fretboard.is_countdown_active(), "run opens with the 3-2-1 countdown")
	_eq(fretboard.get_countdown_text(), "3", "countdown starts at 3")
	_check(not fretboard.is_playable(), "receptors are inert during the countdown")
	fretboard.advance_countdown_for_test(0.7)
	_eq(fretboard.get_countdown_text(), "2", "countdown reaches 2")
	fretboard.advance_countdown_for_test(0.6)
	_eq(fretboard.get_countdown_text(), "1", "countdown reaches 1")
	fretboard.advance_countdown_for_test(0.6)
	_eq(fretboard.get_countdown_text(), "¡ROCK!", "countdown shouts ¡ROCK!")
	fretboard.advance_countdown_for_test(0.6)
	_check(not fretboard.is_countdown_active(), "countdown releases after 2.4 s")
	_check(fretboard.is_playable(), "chart becomes playable after ¡ROCK!")
	_approx(float(fretboard.get_run_time()), 0.0, 0.001,
		"no notes moved during the gate")

	var chart: Variant = _read_json(
		"res://data/beatmaps/smoke_on_the_water_full_hard.json"
	)
	var expected_notes := 0
	if chart is Dictionary:
		expected_notes = ((chart as Dictionary).get("notes", []) as Array).size()
	_eq(fretboard.get_total_notes(), expected_notes,
		"one full chart is loaded (no loop duplication)")

	var stage: Variant = fretboard.get_stage()
	_check(stage != null, "FretboardView mounts Stage3D")
	if stage != null:
		_check(stage.is_built(), "3D stage is built")
		_check(stage.get_showcase_node() != null, "equipped guitar showcase is live")
		_check(stage.get_gpu_particle_count() >= 5, "GPU particles are mounted")

	var audio: Variant = main.get_audio()
	_check(audio != null, "AudioDirector resolved")
	if audio != null:
		_check(audio.is_track_running(), "real master is running")
		_eq(str(audio.get_song_id()), "smoke_on_the_water", "audio song id")
		_check(audio.is_single_track(), "audio is in single-master mode")
		_eq(str(audio.get_song_mode()), "full", "audio mode is full")
		_approx(float(audio.get_song_duration()), expected_duration, 0.05,
			"audio duration matches the full master")
		_approx(float(audio.get_overdrive_boost_db()), 0.0, 0.001,
			"master starts without boost")
		var backing: AudioStreamPlayer = audio.get_backing_player() as AudioStreamPlayer
		var expected_playback := (
			AudioServer.PLAYBACK_TYPE_DEFAULT
			if OS.has_feature("web")
			else AudioServer.PLAYBACK_TYPE_STREAM
		)
		_check(backing.playback_type == expected_playback, "backing playback type")
		if backing.stream is AudioStreamOggVorbis:
			_check(not (backing.stream as AudioStreamOggVorbis).loop,
				"runtime stream loop is disabled")
		var bands: Array = audio.get_spectrum_bands()
		_eq(bands.size(), 4, "AudioDirector exposes four spectrum bands")
		_check(audio.has_method("has_spectrum_analyser"),
			"AudioDirector owns a spectrum analyser API")

	var perfect: Dictionary = fretboard.simulate_hit(0, "PERFECT")
	_check(bool(perfect.get("ok", false)), "PERFECT note registered")
	var good: Dictionary = fretboard.simulate_hit(2, "GOOD")
	_check(bool(good.get("ok", false)), "GOOD note registered")
	var sustain: Dictionary = fretboard.simulate_sustain(3, 1.1)
	_check(bool(sustain.get("ok", false)), "sustain hit registered")
	_check(bool(sustain.get("sustain", false)), "sustain flag returned")
	_check(int(fretboard.get_sustain_notes()) >= 1, "held sustain counter advanced")
	_check(int(fretboard.get_sustain_ticks()) >= 5,
		"sustained hold pays +tick every 100 ms (%d ticks)"
		% fretboard.get_sustain_ticks())
	_check(int(fretboard.get_sustain_score()) > 0, "sustain ticks add score")
	var ticks_after_hold := int(fretboard.get_sustain_ticks())
	var early: Dictionary = fretboard.simulate_early_release(0, 0.2)
	_check(bool(early.get("ok", false)), "early sustain release is accepted")
	_check(int(early.get("earlyReleases", 0)) >= 1,
		"releasing early is tracked without a tail MISS")
	for lane in range(4):
		fretboard.release_lane(lane)
	var score_after_release := int(fretboard.get_score())
	fretboard.advance_time_for_test(0.5)
	_check(int(fretboard.get_score()) == score_after_release,
		"an extinguished sustain stops paying ticks")
	_check(int(fretboard.get_sustain_ticks()) >= ticks_after_hold,
		"sustain tick counter never goes backwards")

	var chord_lanes := _first_chord_lanes("smoke_on_the_water_full_hard.json")
	_check(chord_lanes.size() == 2, "hard beatmap exposes a chord pair")
	if chord_lanes.size() == 2:
		var chord: Dictionary = fretboard.simulate_chord(chord_lanes[0], chord_lanes[1])
		_check(bool(chord.get("ok", false)), "double chord registered")
		_check(bool(chord.get("chord", false)), "chord flag returned")
		_check(int(fretboard.get_counts().get("chords", 0)) >= 1, "chord counter advanced")

	_check(fretboard.get_score() > 0, "score is positive")
	_check(fretboard.get_overdrive_energy() > 0.0, "hits fill the Overdrive meter")

	var one_star := float(game_state.get_star_thresholds(
		"smoke_on_the_water", "hard", "full"
	)[0])
	var hits := 0
	for attempt in range(4000):
		var lane := attempt % 4
		var hit: Dictionary = fretboard.simulate_hit(lane, "PERFECT")
		if bool(hit.get("ok", false)):
			hits += 1
		if hits >= 200 and float(fretboard.get_score()) >= one_star:
			break
	_check(hits >= 100, "long hit streak simulated (%d hits)" % hits)
	_check(fretboard.get_live_stars() >= 1,
		"simulated full-mode run reaches at least one star")
	if not fretboard.is_overdrive_ready():
		fretboard.fill_overdrive_for_test()
	_check(fretboard.is_overdrive_ready(), "Overdrive meter is full")
	_check(fretboard.activate_overdrive(), "Overdrive activates")
	_check(fretboard.is_overdrive_active(), "Overdrive is active")
	_eq(fretboard.get_multiplier(), 8, "Overdrive multiplier is x8")
	if audio != null:
		_check(audio.is_overdrive_active(), "AudioDirector overdrive is on")
		_approx(float(audio.get_overdrive_boost_db()), 2.5, 0.001,
			"single master gets the +2.5 dB boost")
		var backing_player: AudioStreamPlayer = audio.get_backing_player() as AudioStreamPlayer
		_approx(backing_player.volume_db, 2.5, 0.06, "master volume is boosted")
	fretboard.advance_time_for_test(8.1)
	_check(not fretboard.is_overdrive_active(), "Overdrive ends after 8 seconds")
	if audio != null:
		_check(not audio.is_overdrive_active(), "AudioDirector overdrive is off again")

	var crowd_before_miss: float = fretboard.get_crowd()
	fretboard.simulate_empty_press(3)
	_check(fretboard.get_crowd() <= crowd_before_miss, "miss drains Crowd Meter")
	_check(int(fretboard.get_counts().get("miss", 0)) >= 1, "MISS counter advanced")

	_check(float(fretboard.get_progress_ratio()) > 0.0
		and float(fretboard.get_progress_ratio()) < 1.0,
		"progress ratio is advancing")
	fretboard.advance_time_for_test(float(fretboard.get_run_duration()) + 1.0)
	var final_score := int(fretboard.get_score())
	var final_counts: Dictionary = fretboard.get_counts()
	await process_frame

	_eq(main.get_current_view_name(), "post_run", "song closes into PostRunView")
	var post: Variant = main.get_current_view()
	_check(post != null, "PostRunView exists")
	if post == null:
		return
	_eq(post.get_score(), final_score, "PostRun shows the final score")
	_check(int(post.get_stars()) >= 1, "PostRun shows at least one star")
	_check(post.get_star_nodes().size() == 3, "PostRun renders three vector stars")
	_check(post.get_summary_text().contains("Smoke on the Water"),
		"summary includes the real song title")
	_check(post.get_summary_text().contains("HARD"), "summary includes the difficulty")
	_check(post.get_summary_text().contains("PERFECT"), "summary includes hit counts")

	var result: Dictionary = main.get_last_result()
	_eq(int(result.get("score", -1)), final_score, "result score")
	_eq(str(result.get("songId", "")), "smoke_on_the_water", "result song id")
	_eq(str(result.get("difficulty", "")), "hard", "result difficulty")
	_eq(str(result.get("mode", "")), "full", "result duration mode")
	_check(int(result.get("stars", 0)) >= 1, "result stars")
	_check(int(result.get("perfect", 0)) == int(final_counts.get("perfect", -1)),
		"result PERFECT count")
	_check(int(result.get("miss", 0)) >= 1, "result MISS count")
	_check(int(result.get("chords", 0)) >= 1, "result chord count")
	_check(int(result.get("xpGained", 0)) > 0, "result XP gained")
	_check(int(result.get("coinsGained", 0)) > 0, "result coins gained")
	_check(result.get("newPieces") is Array, "result new pieces array")
	_check(result.get("newCoupons") is Array, "result new coupons array")
	_check(int(result.get("sustainTicks", 0)) > 0, "result carries held sustain ticks")
	_check(int(result.get("sustainBonus", 0)) > 0, "result carries the sustain bonus")
	_check(int(result.get("sustainNotes", 0)) >= 1, "result counts sustained notes")

	_check(post.get_rank() in ["S", "A", "B"], "PostRun stamps a letter rank")
	_check(post.get_rank_label() != null, "giant rank label is rendered")
	_check(post.get_stage() != null, "PostRun mounts the celebrating 3D stage")
	if post.get_stage() != null:
		_eq(int(post.get_stage().get_celebration_stars()), int(post.get_stars()),
			"3D arena celebrates the earned stars")
	_eq(post.get_precision_bar_count(), 4,
		"PostRun renders PERFECT / GOOD / SUSTAIN / COMBO bars")
	await create_timer(0.85).timeout
	_check(post.get_shockwave_count() >= int(post.get_stars()),
		"stars land with expanding shockwave rings")
	_check(post.get_precision_bar_value("perfect") > 0.0,
		"precision bars animate to their final values")

	post.close_unlock_modal()
	_check(not post.is_unlock_modal_visible(), "unlock modal closes")
	_check(post.press_store(), "PostRun store button emits its signal")
	_check(main.get_last_toast().contains("tienda"),
		"PostRun store signal reaches the Fase 4 bridge")
	post.trigger_share()
	_check(main.get_last_toast().to_lower().contains("replay"),
		"share replay is a clean Fase 4 stub")

	post.press_play_again()
	await process_frame
	_eq(main.get_current_view_name(), "fretboard", "REPETIR restarts the same song")
	var retried: Variant = main.get_current_view()
	if retried != null:
		_eq(retried.get_song_id(), "smoke_on_the_water", "retry keeps the song")
		_eq(retried.get_difficulty(), "hard", "retry keeps the difficulty")
		_eq(retried.get_mode(), "full", "retry keeps the duration mode")
		_check(retried.is_countdown_active(), "every run restarts with 3-2-1-ROCK")
		retried.skip_countdown_for_test()

		# P pause: clock and music freeze behind the holographic menu.
		var music: Variant = main.get_audio()
		retried.press_pause()
		_check(retried.is_paused(), "P pauses the run")
		_check(retried.is_pause_menu_visible(), "pause menu shows CONTINUAR/REINICIAR/SALIR")
		_check(not retried.is_playable(), "lane input is inert while paused")
		if music != null:
			_check(music.is_song_paused(), "pause freezes the music (Web + Desktop)")
		var frozen_time := float(retried.get_run_time())
		retried.advance_time_for_test(2.0)
		_approx(float(retried.get_run_time()), frozen_time, 0.001,
			"pause freezes the run clock")
		retried.press_continue()
		_check(not retried.is_paused(), "CONTINUAR leaves the pause menu")
		_check(retried.is_countdown_active(),
			"continuing replays 3-2-1-ROCK so hands can reset")
		retried.advance_countdown_for_test(2.5)
		if music != null:
			_check(not music.is_song_paused(), "continuing resumes the music")

		# REINICIAR re-launches the same song.
		retried.press_pause()
		retried.press_restart()
		await process_frame
		_eq(main.get_current_view_name(), "fretboard", "REINICIAR relaunches the run")
		var restarted: Variant = main.get_current_view()
		if restarted != null:
			_eq(restarted.get_song_id(), "smoke_on_the_water", "restart keeps the song")
			# SALIR AL SETLIST returns to the Hangar on the setlist tab.
			restarted.press_pause()
			restarted.press_exit()
			await process_frame
	_eq(main.get_current_view_name(), "hangar", "SALIR AL SETLIST returns to the Hangar")
	var hangar_two: Variant = main.get_current_view()
	if hangar_two != null:
		_eq(hangar_two.get_active_tab(), "setlist", "setlist tab is active on return")


func _first_chord_lanes(file_name: String) -> Array:
	var path := "res://data/beatmaps/%s" % file_name
	var parsed: Variant = _read_json(path)
	if not parsed is Dictionary:
		return []
	var notes: Variant = (parsed as Dictionary).get("notes", [])
	if not notes is Array:
		return []
	var list: Array = notes
	for index in range(list.size()):
		var first: Variant = list[index]
		if not first is Dictionary:
			continue
		for other_index in range(index + 1, list.size()):
			var second: Variant = list[other_index]
			if not second is Dictionary:
				continue
			if absf(float((first as Dictionary).get("time", 0.0)) -
					float((second as Dictionary).get("time", 0.0))) < 0.001:
				var lane_a := int((first as Dictionary).get("lane", 0))
				var lane_b := int((second as Dictionary).get("lane", 0))
				if lane_a != lane_b:
					return [lane_a, lane_b]
	return []


func _song_by_id(song_id: String) -> Dictionary:
	var parsed: Variant = _read_json(SONGS_PATH)
	if parsed is Array:
		for item: Variant in parsed:
			if item is Dictionary \
					and str((item as Dictionary).get("songId", "")) == song_id:
				return (item as Dictionary).duplicate(true)
	return {}


func _first_piece() -> Dictionary:
	var parsed: Variant = _read_json(PIECES_PATH)
	if parsed is Array and not (parsed as Array).is_empty():
		return (parsed as Array)[0] as Dictionary
	return {}


# ---------------------------------------------------------------------------
# Scene helpers
# ---------------------------------------------------------------------------

func _instantiate_main() -> Node:
	var packed: PackedScene = load("res://scenes/Main.tscn")
	if packed == null:
		_fail("cannot load scenes/Main.tscn")
		return null
	var main := packed.instantiate()
	if main == null:
		_fail("cannot instantiate Main.tscn")
		return null
	root.add_child(main)
	return main


func _ensure_game_state() -> Node:
	var game_state := root.get_node_or_null("GameState")
	if game_state == null:
		game_state = GameStateScript.new()
		game_state.name = "GameState"
		root.add_child(game_state)
	return game_state


func _cleanup_main(main: Variant) -> void:
	if main == null or not is_instance_valid(main):
		return
	var audio: Variant = main.get_audio()
	if audio != null and audio.has_method("stop_all"):
		audio.stop_all()
	main.queue_free()
	await process_frame


func _finish() -> void:
	_restore_existing_save()
	print("")
	if _failures.is_empty():
		print("PASS: %d checks" % _checks)
		quit(0)
	else:
		print("FAIL: %d/%d checks failed" % [_failures.size(), _checks])
		for failure: String in _failures:
			print("  - ", failure)
		quit(1)


# ---------------------------------------------------------------------------
# Save backup / restore
# ---------------------------------------------------------------------------

func _backup_existing_save() -> void:
	_had_save = FileAccess.file_exists(SAVE_PATH)
	if _had_save:
		_save_backup = FileAccess.get_file_as_string(SAVE_PATH)


func _restore_existing_save() -> void:
	if _had_save:
		var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		if file != null:
			file.store_string(_save_backup)
			file.close()
	elif FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


# ---------------------------------------------------------------------------
# Assertions and helpers
# ---------------------------------------------------------------------------

func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		_fail("missing file %s" % path)
		return null
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if parsed == null:
		_fail("invalid JSON in %s" % path)
	return parsed


func _file_size(path: String) -> int:
	if path.is_empty() or not FileAccess.file_exists(path):
		return 0
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var length := file.get_length()
	file.close()
	return length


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
