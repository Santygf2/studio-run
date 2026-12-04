extends SceneTree

## Headless verification for Fase 3B (rhythm core).
## Run: godot --headless --script res://tools/test_rhythm_core.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Covers:
## * 15 OGG assets (3 backing + 12 stems) with loop=true and exact durations.
## * 12 beatmaps with the same bpm/loopDuration as their genre.
## * pieces.json instrumentCategory + imagePath and existing thumbnails.
## * The four RPG stats, their upgrade costs and modifiers.
## * Version-1 save compatibility and the new save payload.
## * AudioDirector.start_track / set_instrument_active / get_song_time.

const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")
const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")

const PIECES_PATH := "res://data/pieces.json"
const STUDIOS_PATH := "res://data/studios.json"
const GENRES := ["rock", "jazz", "electronic"]
const INSTRUMENTS := ["drums", "bass", "guitar", "keys"]
const VALID_CATEGORIES := ["drums", "bass", "guitar", "keys"]
const EXPECTED_BPM := {"rock": 96, "jazz": 112, "electronic": 128}
const EXPECTED_LOOP := {"rock": 20.0, "jazz": 17.142857, "electronic": 15.0}
const EXPECTED_MULTIPLIER := {"garage": 1.0, "club": 1.35, "studio_pro": 1.75}

var _checks := 0
var _failures: Array[String] = []


func _initialize() -> void:
	_run()


func _run() -> void:
	print("== Studio Run - Fase 3B rhythm core tests ==")
	# Let the SceneTree finish its first cycle so autoloads/resources are ready.
	await process_frame
	await process_frame

	_test_audio_assets()
	_test_beatmaps()
	_test_pieces_catalog()
	_test_studios()
	_test_rpg_stats()
	_test_backward_compatible_save()
	await _test_audio_director()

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
# Audio assets
# ---------------------------------------------------------------------------

func _test_audio_assets() -> void:
	print("\n[audio] 3 backing tracks + 12 instrument stems")
	for genre: String in GENRES:
		var backing := "res://assets/audio/backing/backing_%s.ogg" % genre
		_check_stream(backing, float(EXPECTED_LOOP[genre]), "%s backing" % genre)
		for instrument: String in INSTRUMENTS:
			var stem := "res://assets/audio/stems/%s/%s.ogg" % [genre, instrument]
			_check_stream(stem, float(EXPECTED_LOOP[genre]),
				"%s/%s" % [genre, instrument])


func _check_stream(path: String, expected_duration: float, label: String) -> void:
	_check(ResourceLoader.exists(path), "%s exists: %s" % [label, path])
	if not ResourceLoader.exists(path):
		return
	var stream: AudioStream = load(path)
	_check(stream is AudioStreamOggVorbis, "%s is AudioStreamOggVorbis" % label)
	if not stream is AudioStreamOggVorbis:
		return
	var ogg := stream as AudioStreamOggVorbis
	_check(ogg.loop, "%s has loop=true" % label)
	_approx(ogg.get_length(), expected_duration, 0.03,
		"%s lasts %.6f s" % [label, expected_duration])
	var import_path := ProjectSettings.globalize_path(path) + ".import"
	_check(FileAccess.file_exists(import_path), "%s has a .import file" % label)
	if FileAccess.file_exists(import_path):
		var import_text := FileAccess.get_file_as_string(import_path)
		_check(import_text.contains("loop=true"),
			"%s .import keeps loop=true" % label)


# ---------------------------------------------------------------------------
# Beatmaps
# ---------------------------------------------------------------------------

func _test_beatmaps() -> void:
	print("\n[beatmaps] 12 files synchronized with the OGG loops")
	for genre: String in GENRES:
		for instrument: String in INSTRUMENTS:
			var label := "%s_%s" % [genre, instrument]
			var path := "res://data/beatmaps/%s.json" % label
			_check(FileAccess.file_exists(path), "beatmap exists: %s" % path)
			if not FileAccess.file_exists(path):
				continue
			var parsed: Variant = _read_json(path)
			_check(parsed is Dictionary, "%s is a JSON object" % label)
			if not parsed is Dictionary:
				continue
			var data: Dictionary = parsed
			var expected_loop := float(EXPECTED_LOOP[genre])
			_eq(int(data.get("bpm", -1)), int(EXPECTED_BPM[genre]),
				"%s bpm" % label)
			_approx(float(data.get("loopDuration", 0.0)), expected_loop, 0.001,
				"%s loopDuration" % label)

			var notes: Variant = data.get("notes", [])
			_check(notes is Array, "%s notes is an array" % label)
			if not notes is Array:
				continue
			var note_list: Array = notes
			_check(not note_list.is_empty(), "%s has notes" % label)

			var lanes_ok := true
			var times_ok := true
			var durations_ok := true
			var monotonic := true
			var sustains := 0
			var last_time := -1.0
			for item: Variant in note_list:
				if not item is Dictionary:
					lanes_ok = false
					continue
				var note: Dictionary = item
				var time := float(note.get("time", -1.0))
				var lane := int(note.get("lane", -1))
				var duration := float(note.get("duration", -1.0))
				if lane < 0 or lane > 3:
					lanes_ok = false
				if time < 0.0 or time >= expected_loop + 0.001:
					times_ok = false
				if duration < 0.0:
					durations_ok = false
				if time < last_time - 0.000001:
					monotonic = false
				last_time = maxf(last_time, time)
				if duration >= 0.45:
					sustains += 1

			_check(lanes_ok, "%s lanes are 0..3" % label)
			_check(times_ok, "%s note times stay inside the loop" % label)
			_check(durations_ok, "%s durations are non-negative" % label)
			_check(monotonic, "%s notes are sorted by time" % label)
			_check(sustains >= 1,
				"%s contains sustain notes (>= 0.45 s): %d" % [label, sustains])
			_check(last_time > expected_loop * 0.75,
				"%s fills the loop (last note %.3f s)" % [label, last_time])


# ---------------------------------------------------------------------------
# Catalogs
# ---------------------------------------------------------------------------

func _test_pieces_catalog() -> void:
	print("\n[data] pieces.json categories, thumbnails and legacy stems")
	var parsed: Variant = _read_json(PIECES_PATH)
	_check(parsed is Array, "pieces.json is a JSON array")
	if not parsed is Array:
		return
	var pieces: Array = parsed
	_eq(pieces.size(), 20, "exactly 20 pieces")

	var seen_ids := {}
	var used_images := {}
	var categories := {}
	for item: Variant in pieces:
		if not item is Dictionary:
			_fail("piece entry is not an object")
			continue
		var piece: Dictionary = item
		var piece_id := str(piece.get("id", ""))
		_check(not piece_id.is_empty(), "piece has an id")
		_check(not seen_ids.has(piece_id), "%s id is unique" % piece_id)
		seen_ids[piece_id] = true

		var category := str(piece.get("instrumentCategory", ""))
		_check(VALID_CATEGORIES.has(category),
			"%s instrumentCategory valid (%s)" % [piece_id, category])
		categories[category] = true

		var image_path := str(piece.get("imagePath", ""))
		_eq(image_path, "res://assets/images/pieces/%s.png" % piece_id,
			"%s imagePath" % piece_id)
		_check(FileAccess.file_exists(image_path),
			"%s thumbnail exists" % piece_id)
		used_images[image_path] = true

		# Conservation: the legacy per-piece stem path must still resolve.
		var stem_path := str(piece.get("stemPath", ""))
		_check(ResourceLoader.exists(stem_path),
			"%s legacy stemPath still exists" % piece_id)
		_check(not str(piece.get("productSlug", "")).is_empty(),
			"%s keeps productSlug" % piece_id)

		# Every category maps to a generated rhythm stem of the same genre.
		var genre := str(piece.get("genre", ""))
		var rhythm_stem := "res://assets/audio/stems/%s/%s.ogg" % [genre, category]
		_check(ResourceLoader.exists(rhythm_stem),
			"%s maps to %s" % [piece_id, rhythm_stem])

	_eq(used_images.size(), 20, "20 distinct thumbnails")
	_eq(categories.size(), 4, "all four instrument categories are used")


func _test_studios() -> void:
	print("\n[data] studios.json rhythm parameters")
	var parsed: Variant = _read_json(STUDIOS_PATH)
	_check(parsed is Array, "studios.json is a JSON array")
	if not parsed is Array:
		return
	var studios: Array = parsed
	_eq(studios.size(), 3, "three studios")
	for item: Variant in studios:
		if not item is Dictionary:
			_fail("studio entry is not an object")
			continue
		var studio: Dictionary = item
		var studio_id := str(studio.get("id", ""))
		var genre := str(studio.get("genre", ""))
		_check(GENRES.has(genre), "%s genre is valid (%s)" % [studio_id, genre])
		_eq(int(studio.get("bpm", 0)), int(EXPECTED_BPM.get(genre, -1)),
			"%s bpm" % studio_id)
		_approx(float(studio.get("scoreMultiplier", 0.0)),
			float(EXPECTED_MULTIPLIER.get(studio_id, 0.0)), 0.0001,
			"%s scoreMultiplier" % studio_id)


# ---------------------------------------------------------------------------
# RPG stats
# ---------------------------------------------------------------------------

func _test_rpg_stats() -> void:
	print("\n[GameState] four RPG stats, costs and modifiers")
	var gs := GameStateScript.new()
	gs.reset_progress(false)
	var piece_id := "rock_precision_bass"

	var defaults: Dictionary = gs.get_piece_stats(piece_id)
	for stat_name: String in ["style", "sound", "ease", "precision"]:
		_eq(int(defaults.get(stat_name, 0)), 1, "%s starts at level 1" % stat_name)

	_eq(gs.coins, 0, "fresh GameState has 0 coins")
	_eq(gs.add_coins(1000, false), 1000, "add_coins returns the balance")
	var cost := gs.get_upgrade_cost(1)
	_check(cost > 0, "level-1 upgrade cost is positive (%d)" % cost)
	_eq(gs.get_upgrade_cost(10), 0, "level-10 upgrade cost is 0")
	_check(gs.get_upgrade_cost(9) > cost, "costs grow with the stat level")

	for stat_name: String in ["style", "sound", "ease", "precision"]:
		var coins_before := gs.coins
		var result: Dictionary = gs.upgrade_piece_stat(piece_id, stat_name, false)
		_check(bool(result.get("ok", false)),
			"upgrade %s succeeds" % stat_name)
		_eq(int(result.get("level", -1)), 2, "%s reaches level 2" % stat_name)
		_eq(gs.coins, coins_before - cost, "%s deducts the cost" % stat_name)
		_eq(gs.get_piece_stat_level(piece_id, stat_name), 2,
			"%s is persisted in memory" % stat_name)

	_approx(gs.get_style_multiplier(piece_id), 1.12, 0.0001,
		"style level 2 gives x1.12")
	_approx(gs.get_perfect_bonus(piece_id), 1.15, 0.0001,
		"sound level 2 gives x1.15 on PERFECT")
	var windows: Dictionary = gs.get_hit_window_ms(piece_id)
	_approx(float(windows.get("perfect_ms", 0.0)), 70.0, 0.001,
		"ease level 2 perfect window = 70 ms")
	_approx(float(windows.get("good_ms", 0.0)), 143.0, 0.001,
		"ease level 2 good window = 143 ms")
	_approx(gs.get_precision_damage_multiplier(piece_id), 0.94, 0.0001,
		"precision level 2 takes x0.94 damage")

	var modifiers: Dictionary = gs.get_stat_modifiers(piece_id)
	_approx(float(modifiers.get("styleMultiplier", 0.0)), 1.12, 0.0001,
		"aggregate style multiplier")
	_approx(float(modifiers.get("perfectWindowMs", 0.0)), 70.0, 0.001,
		"aggregate perfect window")

	var invalid: Dictionary = gs.upgrade_piece_stat(piece_id, "charisma", false)
	_check(not bool(invalid.get("ok", true)), "unknown stat is rejected")

	# Max-level clamp: fund the piece and upgrade until `style` reaches 10.
	gs.add_coins(5000, false)
	for _i in range(20):
		gs.upgrade_piece_stat(piece_id, "style", false)
	_eq(gs.get_piece_stat_level(piece_id, "style"), GameStateScript.STAT_MAX,
		"style clamps at level 10")
	var maxed: Dictionary = gs.upgrade_piece_stat(piece_id, "style", false)
	_check(not bool(maxed.get("ok", true)), "upgrading a maxed stat is rejected")

	for _i in range(20):
		gs.upgrade_piece_stat(piece_id, "precision", false)
	_eq(gs.get_piece_stat_level(piece_id, "precision"),
		GameStateScript.STAT_MAX, "precision clamps at level 10")
	_approx(gs.get_precision_damage_multiplier(piece_id), 0.46, 0.0001,
		"precision level 10 takes x0.46 damage (above the 0.4 floor)")

	gs.free()


func _test_backward_compatible_save() -> void:
	print("\n[save] version-1 compatibility and RPG payload")
	_eq(SaveManagerScript.WEB_STORAGE_KEY,
		"mansion-instrumental:studio-run:v1", "web storage key is unchanged")
	_eq(SaveManagerScript.SAVE_VERSION, 2, "save version is now 2")

	var legacy := {
		"version": 1,
		"xp": 250,
		"totalScore": 3210,
		"runsCompleted": 4,
		"onboardingCompleted": true,
		"piecesCollected": ["rock_precision_bass"],
		"unlockedCoupons": [],
	}
	var gs := GameStateScript.new()
	gs.load_from_dict(legacy)
	_eq(gs.xp, 250, "legacy xp loads")
	_eq(gs.level, 3, "level is recomputed from xp")
	_eq(gs.total_score, 3210, "legacy totalScore loads")
	_eq(gs.coins, 0, "legacy save defaults coins to 0")
	_eq(gs.get_piece_stat_level("rock_precision_bass", "style"), 1,
		"legacy save defaults stats to 1")

	var payload: Dictionary = gs.to_dict()
	_check(payload.has("coins"), "new payload includes coins")
	_check(payload.has("pieceStats"), "new payload includes pieceStats")
	_eq(int(payload.get("version", 0)), 2, "new payload version is 2")

	gs.add_coins(200, false)
	var upgrade: Dictionary = gs.upgrade_piece_stat(
		"jazz_sr300e_bass", "sound", false)
	_check(bool(upgrade.get("ok", false)), "upgrade before save round-trip")
	var round_trip: Dictionary = gs.to_dict()
	var reloaded := GameStateScript.new()
	reloaded.load_from_dict(round_trip)
	_eq(reloaded.get_piece_stat_level("jazz_sr300e_bass", "sound"), 2,
		"pieceStats survive a save/load round-trip")
	_approx(reloaded.get_perfect_bonus("jazz_sr300e_bass"), 1.15, 0.0001,
		"reloaded stat drives the modifier")

	# Malformed stats must be clamped, never trusted blindly.
	reloaded.load_from_dict({
		"coins": -50,
		"pieceStats": {
			"rock_ds1_fx": {"style": 99, "sound": -3, "ease": 5},
			"broken": "not a dictionary",
		},
	})
	_eq(reloaded.coins, 0, "negative coins are clamped")
	_eq(reloaded.get_piece_stat_level("rock_ds1_fx", "style"), 10,
		"out-of-range stats clamp to 10")
	_eq(reloaded.get_piece_stat_level("rock_ds1_fx", "sound"), 1,
		"out-of-range stats clamp to 1")
	_check(not reloaded.piece_stats.has("broken"),
		"non-dictionary stat entries are ignored")

	gs.free()
	reloaded.free()


# ---------------------------------------------------------------------------
# AudioDirector dual-track API
# ---------------------------------------------------------------------------

func _test_audio_director() -> void:
	print("\n[AudioDirector] dual-track playback and instrument mute")
	var director := AudioDirectorScript.new()
	director.name = "AudioDirectorTest"
	root.add_child(director)
	await process_frame

	var started: bool = director.start_track("jazz", "bass")
	_check(started, "start_track(jazz, bass) returns true")
	_check(director.is_track_running(), "track reports running")
	_approx(director.get_loop_duration(), 17.142857, 0.001,
		"jazz loop duration is 17.142857 s")

	var backing: AudioStreamPlayer = director.get_backing_player()
	var instrument: AudioStreamPlayer = director.get_instrument_player()
	_check(backing != null, "backing player exists")
	_check(instrument != null, "instrument player exists")
	if backing == null or instrument == null:
		director.free()
		return

	_check(backing.playing, "backing is playing")
	_check(instrument.playing, "instrument stem is playing")
	var expected_playback := (
		AudioServer.PLAYBACK_TYPE_SAMPLE
		if OS.has_feature("web")
		else AudioServer.PLAYBACK_TYPE_STREAM
	)
	_check(backing.playback_type == expected_playback,
		"backing uses %s" % (
			"PLAYBACK_TYPE_SAMPLE" if OS.has_feature("web")
			else "PLAYBACK_TYPE_STREAM"
		))
	_check(instrument.playback_type == expected_playback,
		"instrument uses %s" % (
			"PLAYBACK_TYPE_SAMPLE" if OS.has_feature("web")
			else "PLAYBACK_TYPE_STREAM"
		))
	_approx(backing.volume_db, 0.0, 0.001, "backing starts at 0.0 dB")
	_approx(instrument.volume_db, 0.0, 0.001, "instrument starts at 0.0 dB")
	_check(backing.stream != null
		and backing.stream.resource_path.ends_with("backing_jazz.ogg"),
		"backing stream is backing_jazz.ogg")
	_check(instrument.stream != null
		and instrument.stream.resource_path.ends_with("jazz/bass.ogg"),
		"instrument stream is jazz/bass.ogg")

	var song_time: float = director.get_song_time()
	_check(song_time >= 0.0 and song_time < director.get_loop_duration(),
		"get_song_time inside the loop (%.3f s)" % song_time)

	director.set_instrument_active(false)
	_check(not director.is_instrument_active(), "instrument marked inactive")
	await create_timer(0.30).timeout
	_check(director.get_instrument_volume_db() <= -39.0,
		"instrument fades to -40 dB (%.2f)" % director.get_instrument_volume_db())
	_check(instrument.playing,
		"muted instrument keeps playing (no desync/stop)")
	var later: float = director.get_song_time()
	_check(later > song_time or later < 1.0,
		"song clock advances after a miss (%.3f s)" % later)

	director.set_instrument_active(true)
	await create_timer(0.30).timeout
	_check(absf(director.get_instrument_volume_db()) <= 0.1,
		"instrument returns to 0 dB (%.2f)" % director.get_instrument_volume_db())
	_check(instrument.playing, "instrument still playing after recovery")

	director.stop_all()
	_check(not director.is_track_running(), "stop_all stops the track")
	_check(not backing.playing, "backing stopped")
	_check(not instrument.playing, "instrument stopped")
	backing.stream = null
	instrument.stream = null
	director.queue_free()
	await process_frame
	# Give the audio server a mix cycle to release the stream playbacks before
	# the SceneTree exits (avoids the headless "resources still in use" noise).
	await create_timer(0.2).timeout


# ---------------------------------------------------------------------------
# Helpers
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
