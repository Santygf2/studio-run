extends SceneTree

## Headless verification for Fase 2 (audio assets + AudioDirector).
## Run: godot --headless --script res://tools/test_fase2.gd
## Exit code 0 = all checks passed, 1 = failures.

const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")

const PIECES_PATH := "res://data/pieces.json"
const STEMS_PREFIX := "res://assets/audio/stems/"
const NOISE_PATH := "res://assets/audio/sfx/studio_noise.ogg"
const SFX_COMMON := "res://assets/audio/sfx/select_common.ogg"
const SFX_RARE := "res://assets/audio/sfx/select_rare.ogg"
const SFX_LEGENDARY := "res://assets/audio/sfx/select_legendary.ogg"
const LOOP_LENGTH := 12.0
const MAX_AUDIO_BYTES := 4 * 1024 * 1024

var _checks := 0
var _failures: Array[String] = []
var _director: Variant
var _manual_director := false
var _pieces: Array = []


func _initialize() -> void:
	_run()


func _run() -> void:
	print("== Studio Run - Fase 2 tests ==")
	# Let the SceneTree finish its first cycle so autoloads are visible.
	await process_frame
	await process_frame
	_install_director()

	_test_data_and_streams()
	_test_broken_bus()
	_test_autoload_registration()
	await _test_sync_layers()
	_test_sfx()

	_cleanup_director()
	await process_frame
	await process_frame

	print("")
	if _failures.is_empty():
		print("PASS: %d checks" % _checks)
		quit(0)
	else:
		print("FAIL: %d/%d checks failed" % [_failures.size(), _checks])
		for failure: String in _failures:
			print("  - ", failure)
		quit(1)


func _install_director() -> void:
	_director = root.get_node_or_null("AudioDirector")
	if _director != null:
		print("  AudioDirector autoload found")
		return
	# `--script` may replace the main loop before autoloads are injected.
	_director = AudioDirectorScript.new()
	_director.name = "AudioDirector"
	root.add_child(_director)
	_manual_director = true
	print("  AudioDirector instantiated manually (autoload not in --script mode)")


func _test_data_and_streams() -> void:
	print("\n[data] pieces.json, 20 stems, loop flags and durations")
	var parsed: Variant = _read_json(PIECES_PATH)
	_check(parsed is Array, "pieces.json is a JSON array")
	if not parsed is Array:
		return
	_pieces = parsed
	_eq(_pieces.size(), 20, "exactly 20 pieces")

	var seen_paths := {}
	var stem_bytes := 0
	var all_length_ok := true
	var all_loop_ok := true
	var all_codec_ok := true

	for piece: Variant in _pieces:
		if not piece is Dictionary:
			_fail("piece entry is not an object")
			continue
		var piece_id := str(piece.get("id", ""))
		var stem_path := str(piece.get("stemPath", ""))
		_check(stem_path.begins_with(STEMS_PREFIX), "%s stemPath under res://assets/audio/stems/" % piece_id)
		_check(not seen_paths.has(stem_path), "%s stemPath is unique" % piece_id)
		seen_paths[stem_path] = true
		_check(ResourceLoader.exists(stem_path), "%s stem exists: %s" % [piece_id, stem_path])

		var stream: AudioStream = load(stem_path)
		if not stream is AudioStreamOggVorbis:
			all_codec_ok = false
			continue
		var ogg := stream as AudioStreamOggVorbis
		if not ogg.loop:
			all_loop_ok = false
			print("    loop=false: ", stem_path)
		if absf(ogg.get_length() - LOOP_LENGTH) > 0.02:
			all_length_ok = false
			print("    length=%.4f: %s" % [ogg.get_length(), stem_path])
		stem_bytes += FileAccess.get_file_as_bytes(stem_path).size()

	_check(all_codec_ok, "all 20 stems are AudioStreamOggVorbis")
	_check(all_loop_ok, "all 20 stems have loop=true")
	_check(all_length_ok, "all 20 stems last 12.000 s (+/- 0.02)")
	_eq(seen_paths.size(), 20, "20 distinct stem paths")
	_check(stem_bytes < MAX_AUDIO_BYTES, "stems < 4 MB (got %.2f MB)" % (stem_bytes / 1048576.0))

	print("\n[data] ambient noise and selection SFX")
	var noise: AudioStream = load(NOISE_PATH)
	_check(noise is AudioStreamOggVorbis, "studio_noise.ogg loads")
	if noise is AudioStreamOggVorbis:
		var noise_ogg := noise as AudioStreamOggVorbis
		_check(noise_ogg.loop, "studio_noise.ogg loop=true")
		_check(absf(noise_ogg.get_length() - LOOP_LENGTH) <= 0.02, "studio_noise.ogg lasts 12.000 s")

	var audio_bytes := stem_bytes
	for sfx_path: String in [NOISE_PATH, SFX_COMMON, SFX_RARE, SFX_LEGENDARY]:
		_check(ResourceLoader.exists(sfx_path), "exists: %s" % sfx_path)
		var sfx: AudioStream = load(sfx_path)
		_check(sfx != null, "loads: %s" % sfx_path)
		if sfx == null:
			continue
		audio_bytes += FileAccess.get_file_as_bytes(sfx_path).size()
		if sfx_path != NOISE_PATH:
			_check(sfx.get_length() < 0.5, "%s shorter than 0.5 s (%.3f)" % [sfx_path, sfx.get_length()])
			_check(sfx.get_length() > 0.05, "%s longer than 0.05 s" % sfx_path)
	_check(audio_bytes < MAX_AUDIO_BYTES, "assets/audio total < 4 MB (got %.2f MB)" % (audio_bytes / 1048576.0))


func _test_broken_bus() -> void:
	print("\n[bus] dynamically created BrokenFX bus")
	var bus_index := AudioServer.get_bus_index("BrokenFX")
	_check(bus_index >= 0, "AudioServer has a 'BrokenFX' bus")
	_eq(_director.get_broken_bus_index(), bus_index, "AudioDirector reports the BrokenFX bus index")
	if bus_index < 0:
		return
	var has_distortion := false
	for effect_index in AudioServer.get_bus_effect_count(bus_index):
		if AudioServer.get_bus_effect(bus_index, effect_index) is AudioEffectDistortion:
			has_distortion = true
	_check(has_distortion, "BrokenFX bus holds an AudioEffectDistortion")


func _test_autoload_registration() -> void:
	print("\n[project.godot] autoload registration")
	_eq(
		str(ProjectSettings.get_setting("autoload/AudioDirector", "")),
		"*res://scripts/autoload/AudioDirector.gd",
		"AudioDirector is registered as an autoload"
	)


func _test_sync_layers() -> void:
	print("\n[AudioDirector] start clock and sync_layers")
	_director.stop_all()
	_director.start_run_audio()
	_check(_director.is_running(), "start_run_audio sets running state")

	var selection: Array = []
	for piece_id: String in [
		"rock_precision_bass",    # bass, rock, strong
		"jazz_cb60_bass",         # bass, jazz (duplicate layer)
		"rock_telecaster_rhythm", # rhythm, rock
		"electronic_mpk_mini",    # rhythm, electronic (duplicate layer)
		"rock_stratocaster_lead", # lead, broken
	]:
		var piece := _find_piece(piece_id)
		_check(not piece.is_empty(), "catalog contains %s" % piece_id)
		selection.append(piece)
	if selection.size() != 5:
		return
	# Mark the lead broken at runtime, the way the run session would.
	var broken_selection: Dictionary = selection[4]
	broken_selection["isBroken"] = true

	var summary: Dictionary = _director.sync_layers(selection, 0.8)
	_eq(int(summary.get("active", -1)), 5, "summary.active == 5")
	_eq(int(summary.get("duplicates", -1)), 2, "summary.duplicates == 2 (one extra per duplicated layer)")
	_eq(int(summary.get("broken", -1)), 1, "summary.broken == 1")
	_eq(_director.get_active_piece_ids().size(), 5, "five active piece players")
	_check(_director.is_running(), "sync_layers keeps the 12 s clock running")

	var expected_playback := (
		AudioServer.PLAYBACK_TYPE_SAMPLE
		if OS.has_feature("web")
		else AudioServer.PLAYBACK_TYPE_STREAM
	)
	var all_playing := true
	var all_expected_mode := true
	for piece_id: String in _director.get_active_piece_ids():
		var player: AudioStreamPlayer = _director.get_stem_player(piece_id)
		if player == null or not player.playing:
			all_playing = false
		if player != null and player.playback_type != expected_playback:
			all_expected_mode = false
	_check(all_playing, "all five stem players are playing")
	_check(
		all_expected_mode,
		"stem players use %s playback" % (
			"PLAYBACK_TYPE_SAMPLE" if OS.has_feature("web") else "PLAYBACK_TYPE_STREAM"
		)
	)

	var precision: AudioStreamPlayer = _director.get_stem_player("rock_precision_bass")
	var jazz_bass: AudioStreamPlayer = _director.get_stem_player("jazz_cb60_bass")
	var broken: AudioStreamPlayer = _director.get_stem_player("rock_stratocaster_lead")
	var rhythm: AudioStreamPlayer = _director.get_stem_player("rock_telecaster_rhythm")
	_check(String(broken.bus) == "BrokenFX", "broken piece routed to BrokenFX")
	_check(String(precision.bus) == "Master", "healthy piece routed to Master")
	_check(String(rhythm.bus) == "Master", "duplicated healthy layer stays on Master")
	_check(jazz_bass.volume_db < precision.volume_db, "duplicate layer is attenuated but not silenced")
	_check(absf(jazz_bass.pitch_scale - 1.0025) < 0.0001, "duplicate layer gets a subtle pitch variation")
	_check(jazz_bass.volume_db > -40.0, "duplicate layer remains audible")

	var pos: float = _director.get_master_position()
	_check(pos >= 0.0 and pos < LOOP_LENGTH, "master position within 0..12 s (%.3f)" % pos)
	var spread := 0.0
	for piece_id: String in _director.get_active_piece_ids():
		var player: AudioStreamPlayer = _director.get_stem_player(piece_id)
		spread = maxf(spread, absf(player.get_playback_position() - precision.get_playback_position()))
	_check(spread <= 0.05, "players share the same loop phase (spread %.4f s)" % spread)

	# Noise is inversely proportional to volume_factor and muted at 1.0.
	var noise_player: AudioStreamPlayer = _director.get_noise_player()
	_check(noise_player != null, "ambient noise player exists")
	_check(noise_player.volume_db > -40.0, "noise audible at volume_factor 0.8")
	summary = _director.sync_layers(selection, 1.0)
	_check(noise_player.volume_db <= -79.0, "noise muted at volume_factor 1.0")
	_check(not noise_player.playing, "noise player stopped at volume_factor 1.0")
	summary = _director.sync_layers(selection, 0.6)
	var expected_noise_db := linear_to_db(0.4 * 0.55)
	_check(absf(noise_player.volume_db - expected_noise_db) < 0.05,
		"noise gain follows (1 - volume_factor) exactly (%.2f dB)" % noise_player.volume_db)

	# Removing a piece stops and releases its player.
	var subset: Array = selection.slice(0, 4)
	summary = _director.sync_layers(subset, 0.6)
	_eq(int(summary.get("active", -1)), 4, "summary.active == 4 after removal")
	_check(_director.get_stem_player("rock_stratocaster_lead") == null, "removed piece player released")
	_check(_director.get_stem_player("rock_precision_bass") != null, "kept piece player survives re-sync")

	# Preview: duck the mix for 2 s, then restore it.
	print("\n[AudioDirector] preview_piece")
	var preview_id := "rock_telecaster_rhythm"
	var target: AudioStreamPlayer = _director.get_stem_player(preview_id)
	var before_db := target.volume_db
	_director.preview_piece(preview_id)
	_check(_director.is_preview_active(), "preview starts")
	var preview_player: AudioStreamPlayer = _director.get_preview_player()
	_check(preview_player != null and preview_player.stream != null, "preview player has a stream")
	_check(target.volume_db < before_db - 10.0, "active mix is ducked during preview")
	await create_timer(2.2).timeout
	_check(not _director.is_preview_active(), "preview ends after ~2 s")
	_check(absf(target.volume_db - before_db) < 0.01, "mix volume restored after preview")
	_check(not preview_player.playing, "preview player stopped")

	# Master clock advances.
	await create_timer(0.15).timeout
	var later: float = _director.get_master_position()
	_check(later > pos or later < 0.5, "master clock advances and wraps inside 0..12 s (%.3f)" % later)


func _test_sfx() -> void:
	print("\n[AudioDirector] selection SFX")
	var sfx_player: AudioStreamPlayer = _director.get_sfx_player()
	_check(sfx_player != null, "SFX player exists")
	for entry: Array in [
		["COMMON", SFX_COMMON],
		["rare", SFX_RARE],
		["LEGENDARY", SFX_LEGENDARY],
	]:
		_director.play_select_sfx(str(entry[0]))
		_check(sfx_player.stream != null, "SFX stream set for %s" % entry[0])
		if sfx_player.stream != null:
			_check(sfx_player.stream.resource_path == str(entry[1]),
				"%s maps to %s" % [entry[0], str(entry[1])])
		_check(sfx_player.playing, "SFX player playing for %s" % entry[0])


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _cleanup_director() -> void:
	if _director == null:
		return
	_director.stop_all()
	for child: Node in _director.get_children():
		if child is AudioStreamPlayer:
			var player := child as AudioStreamPlayer
			player.stop()
			player.stream = null
			player.free()
	if _manual_director:
		_director.free()


func _find_piece(piece_id: String) -> Dictionary:
	for piece: Variant in _pieces:
		if piece is Dictionary and str(piece.get("id", "")) == piece_id:
			var copy: Dictionary = (piece as Dictionary).duplicate(true)
			return copy
	return {}


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		_fail("missing file %s" % path)
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_fail("cannot open %s" % path)
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed == null:
		_fail("invalid JSON in %s" % path)
	return parsed


func _eq(actual: Variant, expected: Variant, label: String) -> void:
	_check(actual == expected, "%s (expected %s, got %s)" % [label, str(expected), str(actual)])


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_fail(label)


func _fail(label: String) -> void:
	_failures.append(label)
	print("  FAIL: ", label)
