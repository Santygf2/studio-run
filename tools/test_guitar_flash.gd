extends SceneTree

## Headless verification for Studio Run: Overdrive 3D.
## Run: godot --headless --script res://tools/test_guitar_flash.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Covers the six real 65 s songs, the 24 onset beatmaps, the single-master
## audio contract, Stage3D, the Hangar/Setlist flow, gameplay judgement and
## the PostRun celebration.

const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")
const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")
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
const AUDIO_BUDGET_BYTES := 5_000_000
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
	for action: String in ["lane_0", "lane_1", "lane_2", "lane_3", "overdrive"]:
		_check(InputMap.has_action(action), "input action %s exists" % action)


func _test_pieces_catalog() -> void:
	print("\n[pieces] 12 electric guitars mapped to real products")
	var parsed: Variant = _read_json(PIECES_PATH)
	_check(parsed is Array, "pieces.json is a JSON array")
	if not parsed is Array:
		return
	var pieces: Array = parsed
	_eq(pieces.size(), 12, "exactly 12 guitars")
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
		_eq(str(piece.get("instrumentCategory", "")), "guitar",
			"%s is a guitar" % piece_id)
		_check(not str(piece.get("productSlug", "")).is_empty(),
			"%s has a real productSlug" % piece_id)
		var image_path := str(piece.get("imagePath", ""))
		_check(FileAccess.file_exists(image_path),
			"%s thumbnail exists" % piece_id)
		var stem_path := str(piece.get("stemPath", ""))
		_check(stem_path.begins_with("res://assets/audio/songs/")
			and FileAccess.file_exists(stem_path),
			"%s preview stem exists" % piece_id)


func _test_songs_catalog() -> void:
	print("\n[songs] 6 real rock legends · 65 s · 4 difficulties")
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
		_approx(float(song.get("duration", 0.0)), 65.0, 0.001,
			"%s duration is 65 s" % song_id)
		_approx(float(song.get("loopDuration", 0.0)), 65.0, 0.001,
			"%s loopDuration mirrors 65 s" % song_id)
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
		_eq(audio_path, "res://assets/audio/songs/%s.ogg" % song_id,
			"%s audioPath is the real OGG" % song_id)
		_check(int(song.get("unlockLevel", 0)) >= 1,
			"%s has an unlock level" % song_id)
		_check(song.has("unlockCost"), "%s defines unlockCost" % song_id)
	_eq(seen.size(), 6, "all six real song ids are present")
	_eq(rewards.size(), 6, "the six songs reward six distinct guitars")


# ---------------------------------------------------------------------------
# Audio and beatmaps
# ---------------------------------------------------------------------------

func _test_audio_assets() -> void:
	print("\n[audio] six 65 s full masters · loop=false · < 5 MB")
	var audio_bytes := 0
	for song_id: String in SONG_IDS:
		var path := "res://assets/audio/songs/%s.ogg" % song_id
		_check(ResourceLoader.exists(path), "%s exists" % path)
		if not ResourceLoader.exists(path):
			continue
		var stream: AudioStream = load(path)
		_check(stream is AudioStreamOggVorbis, "%s is Ogg Vorbis" % song_id)
		if stream is AudioStreamOggVorbis:
			var ogg := stream as AudioStreamOggVorbis
			_check(not ogg.loop, "%s loop=false (natural 100%% end)" % song_id)
			_approx(ogg.get_length(), 65.0, 0.05, "%s lasts 65 s" % song_id)
		audio_bytes += _file_size(path)
		var import_path := ProjectSettings.globalize_path(path) + ".import"
		_check(FileAccess.file_exists(import_path), "%s has a .import file" % song_id)
		if FileAccess.file_exists(import_path):
			var import_text := FileAccess.get_file_as_string(import_path)
			_check(import_text.contains("loop=false"),
				"%s .import keeps loop=false" % song_id)
		var web_copy := "%s/%s.ogg" % [WEB_AUDIO_DIR, song_id]
		_check(FileAccess.file_exists(web_copy), "%s is copied to the web app" % song_id)
	_check(audio_bytes < AUDIO_BUDGET_BYTES,
		"six OGG masters stay under 5 MB (%d bytes)" % audio_bytes)
	print("  OGG total %.2f MB (%d bytes)" % [
		float(audio_bytes) / (1024.0 * 1024.0), audio_bytes,
	])


func _test_beatmaps() -> void:
	print("\n[beatmaps] 24 onset charts synchronized to the real masters")
	var total := 0
	for song_id: String in SONG_IDS:
		for difficulty: String in DIFFICULTIES:
			total += 1
			var path := "res://data/beatmaps/%s_%s.json" % [song_id, difficulty]
			var label := "%s_%s" % [song_id, difficulty]
			_check(FileAccess.file_exists(path), "beatmap exists: %s" % path)
			if not FileAccess.file_exists(path):
				continue
			var parsed: Variant = _read_json(path)
			_check(parsed is Dictionary, "%s is a JSON object" % label)
			if not parsed is Dictionary:
				continue
			var data: Dictionary = parsed
			_eq(str(data.get("songId", "")), song_id, "%s songId" % label)
			_eq(str(data.get("difficulty", "")), difficulty, "%s difficulty" % label)
			_check(bool(data.get("fullSong", false)), "%s is a full-song chart" % label)
			_approx(float(data.get("loopDuration", 0.0)), 65.0, 0.001,
				"%s loopDuration" % label)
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
			var chord_pairs := 0
			var last_time := -1.0
			for index in range(note_list.size()):
				var item: Variant = note_list[index]
				if not item is Dictionary:
					lanes_ok = false
					continue
				var note: Dictionary = item
				var time_value := float(note.get("time", -1.0))
				var lane := int(note.get("lane", -1))
				var duration := float(note.get("duration", -1.0))
				if lane < 0 or lane > 3:
					lanes_ok = false
				if time_value < 0.0 or time_value >= 65.0:
					times_ok = false
				if duration < 0.0:
					durations_ok = false
				if time_value < last_time - 0.000001:
					monotonic = false
				last_time = maxf(last_time, time_value)
				if duration >= 0.45:
					sustains += 1
				for other_index in range(index + 1, note_list.size()):
					var other: Variant = note_list[other_index]
					if not other is Dictionary:
						continue
					var other_note: Dictionary = other
					if absf(float(other_note.get("time", 0.0)) - time_value) < 0.001:
						if int(other_note.get("lane", -1)) != lane:
							chord_pairs += 1
			_check(lanes_ok, "%s lanes are 0..3" % label)
			_check(times_ok, "%s notes stay inside the 65 s master" % label)
			_check(durations_ok, "%s durations are non-negative" % label)
			_check(monotonic, "%s notes are sorted" % label)
			if difficulty != "easy":
				_check(sustains >= 1, "%s has real sustains (%d)" % [label, sustains])
			if difficulty in ["hard", "expert"]:
				_check(chord_pairs >= 1, "%s has double chords (%d)" % [label, chord_pairs])
			_check(last_time > 63.5, "%s fills the 65 s song (%.2f s)" % [label, last_time])
	_eq(total, 24, "exactly 24 beatmaps")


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
	_eq(stage.get_receptor_count(), 4, "four 3D receptors (A S D F)")
	_check(stage.get_amp_cone_count() >= 12, "amp/subwoofer cones exist")
	_check(stage.get_laser_count() >= 4, "volumetric laser beams exist")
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
	_eq((colors.get("rail") as Color), Color("#FFE600"), "overdrive rails turn gold")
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
	stage.set_menu_mode(true)
	_check(stage.is_menu_mode(), "menu mode hides gameplay furniture")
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
		gs.record_song_result(song_id, "hard", 90000, 3)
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
	_eq(hangar.get_piece_count(), 12, "hangar catalog has 12 guitars")
	_eq(hangar.get_piece_card_count(), 12, "carousel renders 12 guitar cards")
	_eq(hangar.get_song_count(), 6, "setlist has 6 real songs")
	_eq(hangar.get_song_card_count(), 6, "setlist renders 6 song cards")
	_check(hangar.get_collection_text().contains("/12"), "collection header shows X/12")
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
	_approx(fretboard.get_crowd(), 50.0, 0.001, "Crowd Meter starts at 50%")
	_eq(int(fretboard.get_score()), 0, "score starts at 0")
	_approx(float(fretboard.get_run_duration()), 65.0, 0.001,
		"run lasts the real 65 s master")
	_approx(float(fretboard.get_beatmap().get("bpm", 0.0)), 117.5, 0.01,
		"beatmap BPM is detected from the real master")
	_approx(float(fretboard.get_beatmap().get("loopDuration", 0.0)), 65.0,
		0.001, "beatmap duration")

	var chart: Variant = _read_json(
		"res://data/beatmaps/smoke_on_the_water_hard.json"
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
		_approx(float(audio.get_song_duration()), 65.0, 0.05,
			"audio duration is 65 s")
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

	var chord_lanes := _first_chord_lanes("smoke_on_the_water_hard.json")
	_check(chord_lanes.size() == 2, "hard beatmap exposes a chord pair")
	if chord_lanes.size() == 2:
		var chord: Dictionary = fretboard.simulate_chord(chord_lanes[0], chord_lanes[1])
		_check(bool(chord.get("ok", false)), "double chord registered")
		_check(bool(chord.get("chord", false)), "chord flag returned")
		_check(int(fretboard.get_counts().get("chords", 0)) >= 1, "chord counter advanced")

	_check(fretboard.get_score() > 0, "score is positive")
	_check(fretboard.get_overdrive_energy() > 0.0, "hits fill the Overdrive meter")

	var hits := 0
	for attempt in range(220):
		var lane := attempt % 4
		var hit: Dictionary = fretboard.simulate_hit(lane, "PERFECT")
		if bool(hit.get("ok", false)):
			hits += 1
		if hits >= 100:
			break
	_check(hits >= 60, "100-hit streak simulated (%d hits)" % hits)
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
	_check(int(result.get("stars", 0)) >= 1, "result stars")
	_check(int(result.get("perfect", 0)) == int(final_counts.get("perfect", -1)),
		"result PERFECT count")
	_check(int(result.get("miss", 0)) >= 1, "result MISS count")
	_check(int(result.get("chords", 0)) >= 1, "result chord count")
	_check(int(result.get("xpGained", 0)) > 0, "result XP gained")
	_check(int(result.get("coinsGained", 0)) > 0, "result coins gained")
	_check(result.get("newPieces") is Array, "result new pieces array")
	_check(result.get("newCoupons") is Array, "result new coupons array")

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
		retried.press_pause()
		await process_frame
	_eq(main.get_current_view_name(), "post_run", "pause returns to PostRunView")
	var post_two: Variant = main.get_current_view()
	if post_two != null:
		post_two.press_setlist()
		await process_frame
	_eq(main.get_current_view_name(), "hangar", "SETLIST returns to the Hangar")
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
