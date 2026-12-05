extends Node

## Audio engine for Studio Run: Guitar Flash Edition.
##
## The rhythm game plays a locked pair of loops per song:
## ``backing_<songId>.ogg`` (drums + bass + rhythm guitar) and
## ``lead_<songId>.ogg`` (distorted solo guitar). Both start at position 0 on
## the same clock so they stay sample-accurate through the whole run.
##
## Web single-threaded exports use Sample mode (`PLAYBACK_TYPE_SAMPLE`);
## Linux/Windows/macOS use Stream mode (`PLAYBACK_TYPE_STREAM`) because their
## audio drivers do not play sample-mode OGG streams reliably.
##
## Overdrive / Star Power calls `set_overdrive(true)` for a subtle +2.5 dB
## presence boost on the lead only; it never restarts or desynchronises it.

signal layers_synced(summary: Dictionary)

const PIECES_PATH := "res://data/pieces.json"
const STUDIOS_PATH := "res://data/studios.json"
const SONGS_PATH := "res://data/songs.json"
const NOISE_STREAM_PATH := "res://assets/audio/sfx/studio_noise.ogg"
const SFX_COMMON_PATH := "res://assets/audio/sfx/select_common.ogg"
const SFX_RARE_PATH := "res://assets/audio/sfx/select_rare.ogg"
const SFX_LEGENDARY_PATH := "res://assets/audio/sfx/select_legendary.ogg"

const LOOP_LENGTH := 12.0
const BROKEN_BUS_NAME := "BrokenFX"
const PREVIEW_SECONDS := 2.0
const PREVIEW_DUCK_DB := -14.0
const PREVIEW_VOLUME_DB := -2.0
const NOISE_GAIN := 0.55
const SFX_VOLUME_DB := -6.0

## Guitar Flash Edition: one backing + one lead loop per song.
const SONG_BACKING_FORMAT := "res://assets/audio/songs/backing_%s.ogg"
const SONG_LEAD_FORMAT := "res://assets/audio/songs/lead_%s.ogg"
const OVERDRIVE_BOOST_DB := 2.5

## Legacy Fase 3B paths (kept for the old layer-mixer API).
const BACKING_PATH_FORMAT := "res://assets/audio/backing/backing_%s.ogg"
const INSTRUMENT_STEM_FORMAT := "res://assets/audio/stems/%s/%s.ogg"
const TRACK_BARS := 8
const TRACK_BEATS_PER_BAR := 4
const BACKING_VOLUME_DB := 0.0
const INSTRUMENT_ACTIVE_DB := 0.0
const INSTRUMENT_MUTED_DB := -40.0
## dB per second used by set_instrument_active() to avoid clicks.
const INSTRUMENT_RAMP_DB_PER_SEC := 420.0
const DEFAULT_GENRE_BPM := {
	"rock": 96,
	"jazz": 112,
	"electronic": 128,
}

## Per-layer gain staging. Stems are peak-normalised, so these keep a
## five-layer mix below clipping without hiding any layer.
const LAYER_VOLUME_DB := {
	"bass": -10.0,
	"rhythm": -10.5,
	"lead": -12.0,
	"arpeggio": -12.5,
	"fx": -14.0,
}
## Extra attenuation for the second/third piece on the same layer so the
## first one is never silenced.
const DUP_VOLUME_STEP_DB := 2.0
const DUP_FIRST_ATTENUATION_DB := 1.5
const DUP_PITCH_OFFSETS := [1.0, 1.0025, 0.9975]

var _pieces_by_id: Dictionary = {}
var _players: Dictionary = {}  # piece_id -> AudioStreamPlayer
var _broken_bus_index := -1

var _noise_player: AudioStreamPlayer
var _preview_player: AudioStreamPlayer
var _sfx_player: AudioStreamPlayer

var _backing_player: AudioStreamPlayer
var _instrument_player: AudioStreamPlayer
var _track_genre := ""
var _track_instrument := ""
var _track_running := false
var _track_start_usec := 0
var _loop_duration := 0.0
var _instrument_active := true
var _instrument_volume_db := INSTRUMENT_ACTIVE_DB
var _studios_by_genre: Dictionary = {}  # genre -> bpm
var _songs_by_id: Dictionary = {}
var _song_id := ""
var _overdrive_active := false
## Overdrive 3D: the six real songs are one complete 65 s master, not a pair
## of loops. `_single_track` changes the clock and the overdrive gain path.
var _single_track := false
var _song_duration := 0.0

var _running := false
var _clock_start_usec := 0
var _master_pos := 0.0
var _volume_factor := 1.0

var _preview_token := 0
var _preview_active := false
var _preview_saved_db: Dictionary = {}  # AudioStreamPlayer -> float

## Live spectrum analyser attached to the Master bus. Stage3D reads the four
## band magnitudes every frame to make the subwoofers throb with the mix.
var _spectrum_instance: Variant = null
var _spectrum_effect_index := -1
var _spectrum_attempted := false
const SPECTRUM_BANDS := [
	Vector2(30.0, 160.0),
	Vector2(160.0, 500.0),
	Vector2(500.0, 1800.0),
	Vector2(1800.0, 9000.0),
]


func _ready() -> void:
	_ensure_ready()
	_ensure_spectrum()
	set_process(true)


func _process(delta: float) -> void:
	if _running:
		_master_pos = _clock_position()
	_update_instrument_volume(delta)


# ---------------------------------------------------------------------------
# Guitar Flash Edition public API — song playback
# ---------------------------------------------------------------------------

## Starts the song for `song_id`.
##
## Overdrive 3D songs are a single complete master (`audioPath` /
## `backingPath`, `fullSong = true`). The legacy two-loop pair still works if
## `leadPath` points at an existing stream, which keeps old beatmaps playable.
func start_song(song_id: String) -> bool:
	_ensure_ready()
	_stop_track()

	var song: Dictionary = _songs_by_id.get(song_id, {})
	if song.is_empty():
		push_error("AudioDirector.start_song: unknown song '%s'." % song_id)
		return false
	# songs.json may point at any external .ogg (drop-in replacement) without
	# touching code; the conventional path is only the fallback.
	var backing_path := str(song.get(
		"audioPath",
		song.get("backingPath", SONG_BACKING_FORMAT % song_id)
	))
	var lead_path := str(song.get("leadPath", ""))
	var wants_full_song := bool(song.get("fullSong", false))
	if lead_path == backing_path:
		lead_path = ""
	var has_lead := (
		not wants_full_song
		and not lead_path.is_empty()
		and ResourceLoader.exists(lead_path)
	)
	var backing_stream := _load_stream(backing_path, not wants_full_song)
	var lead_stream: AudioStream = null
	if has_lead:
		lead_stream = _load_stream(lead_path, true)
		if lead_stream == null:
			has_lead = false
	if backing_stream == null:
		push_error("AudioDirector.start_song: missing audio for %s." % song_id)
		return false

	_song_id = song_id
	_track_genre = str(song.get("genreTag", song.get("genre", "rock")))
	_track_instrument = "lead" if has_lead else "master"
	_single_track = not has_lead
	_song_duration = backing_stream.get_length()
	_loop_duration = maxf(1.0, float(song.get(
		"loopDuration",
		float(song.get("duration", _song_duration))
	)))
	_instrument_active = true
	_overdrive_active = false

	_backing_player.stream = backing_stream
	_backing_player.volume_db = _active_backing_db()
	_backing_player.play(0.0)

	_instrument_volume_db = _active_instrument_db()
	if has_lead:
		_instrument_player.stream = lead_stream
		_instrument_player.volume_db = _instrument_volume_db
		_instrument_player.play(0.0)
	else:
		_instrument_player.stream = null

	_track_start_usec = Time.get_ticks_usec()
	_track_running = true
	_ensure_spectrum()
	return true


## Enables/disables the Overdrive presence boost without touching the clock.
## On a single-master song the whole mix gets +2.5 dB; on the legacy loop pair
## only the lead player is boosted.
func set_overdrive(enabled: bool) -> void:
	_overdrive_active = enabled
	if _single_track and _valid_player(_backing_player):
		_backing_player.volume_db = _active_backing_db()
	if not _valid_player(_instrument_player):
		return
	_instrument_volume_db = _active_instrument_db()
	_instrument_player.volume_db = _instrument_volume_db


## True when the current song is one complete 65 s master.
func is_single_track() -> bool:
	return _single_track


## Audible length of the current song in seconds.
func get_song_duration() -> float:
	if _song_duration > 0.0:
		return _song_duration
	return _loop_duration


# ---------------------------------------------------------------------------
# Live spectrum (Stage3D subwoofers, lasers and VU meter)
# ---------------------------------------------------------------------------

## Four normalised 0..1 magnitudes: bass, low-mid, mid-high, highs.
## Returns zeros when audio is not running or the analyser is unavailable
## (for example in a headless test run).
func get_spectrum_bands() -> Array:
	if _spectrum_instance == null:
		_ensure_spectrum()
	var result: Array = [0.0, 0.0, 0.0, 0.0]
	if _spectrum_instance == null or not is_instance_valid(_spectrum_instance) 			or not _track_running:
		return result
	for index in range(SPECTRUM_BANDS.size()):
		var band: Vector2 = SPECTRUM_BANDS[index]
		var magnitude: Vector2 = _spectrum_instance.get_magnitude_for_frequency_range(
			band.x,
			band.y,
			AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_AVERAGE
		)
		var linear := maxf(float(magnitude.x), float(magnitude.y))
		var db := linear_to_db(maxf(linear, 0.00001))
		result[index] = clampf((db + 58.0) / 58.0, 0.0, 1.0)
	return result


## Convenience scalar used by the HUD VU meter.
func get_spectrum_energy() -> float:
	var bands := get_spectrum_bands()
	var total := 0.0
	for value: Variant in bands:
		total += float(value)
	return clampf(total / maxf(1.0, float(bands.size())), 0.0, 1.0)


func has_spectrum_analyser() -> bool:
	return _spectrum_instance != null


func _ensure_spectrum() -> void:
	if _spectrum_instance != null or _spectrum_attempted:
		return
	_spectrum_attempted = true
	var master := AudioServer.get_bus_index(&"Master")
	if master < 0:
		return
	var effect_index := -1
	for index in range(AudioServer.get_bus_effect_count(master)):
		var effect := AudioServer.get_bus_effect(master, index)
		if effect is AudioEffectSpectrumAnalyzer:
			effect_index = index
			break
	if effect_index < 0:
		var analyser := AudioEffectSpectrumAnalyzer.new()
		analyser.buffer_length = 0.08
		analyser.fft_size = AudioEffectSpectrumAnalyzer.FFT_SIZE_1024
		AudioServer.add_bus_effect(master, analyser)
		effect_index = AudioServer.get_bus_effect_count(master) - 1
	_spectrum_effect_index = effect_index
	var instance: Variant = AudioServer.get_bus_effect_instance(master, effect_index)
	if instance is AudioEffectSpectrumAnalyzerInstance and is_instance_valid(instance):
		_spectrum_instance = instance
	else:
		_spectrum_instance = null


func is_overdrive_active() -> bool:
	return _overdrive_active


func get_overdrive_boost_db() -> float:
	return OVERDRIVE_BOOST_DB if _overdrive_active else 0.0


func get_song_id() -> String:
	return _song_id


# ---------------------------------------------------------------------------
# Fase 3B public API — dual-track rhythm playback (legacy)
# ---------------------------------------------------------------------------

## Starts the genre backing bed and the focused instrument stem on the same
## clock (both at position 0.0). Returns false when either stream is missing.
func start_track(genre: String, instrument_category: String) -> bool:
	_ensure_ready()
	_stop_track()

	var backing_stream := _load_loop_stream(BACKING_PATH_FORMAT % genre)
	var instrument_stream := _load_loop_stream(
		INSTRUMENT_STEM_FORMAT % [genre, instrument_category]
	)
	if backing_stream == null or instrument_stream == null:
		push_error("AudioDirector.start_track: missing audio for %s/%s." % [
			genre, instrument_category,
		])
		return false

	_track_genre = genre
	_track_instrument = instrument_category
	_loop_duration = _loop_duration_for_bpm(_genre_bpm(genre))
	# Every new song starts with the instrument audible.
	_instrument_active = true

	_backing_player.stream = backing_stream
	_backing_player.volume_db = BACKING_VOLUME_DB
	_backing_player.play(0.0)

	_instrument_volume_db = INSTRUMENT_ACTIVE_DB if _instrument_active else INSTRUMENT_MUTED_DB
	_instrument_player.stream = instrument_stream
	_instrument_player.volume_db = _instrument_volume_db
	_instrument_player.play(0.0)

	_track_start_usec = Time.get_ticks_usec()
	_track_running = true
	return true


## Cross-fades the instrument stem without stopping or restarting the loop.
## `active = true` restores 0.0 dB; `false` fades down to -40.0 dB.
func set_instrument_active(active: bool) -> void:
	_instrument_active = active
	if _single_track:
		return  # The real master has no separate lead stem to duck.
	if not _valid_player(_instrument_player):
		return
	if not _instrument_player.playing and _track_running:
		_instrument_player.play(get_song_time())
	_instrument_player.volume_db = _active_instrument_db() if active else INSTRUMENT_MUTED_DB


## Position in the current song, in seconds. Full-song masters never wrap;
## legacy loop pairs still report 0..loopDuration.
func get_song_time() -> float:
	if not _track_running or _loop_duration <= 0.0:
		return 0.0
	var elapsed := float(Time.get_ticks_usec() - _track_start_usec) / 1_000_000.0
	var audible := maxf(0.0, elapsed - AudioServer.get_output_latency())
	if _single_track:
		return minf(audible, maxf(_song_duration, _loop_duration))
	return fposmod(audible, _loop_duration)


## Duration of the active loop in seconds (0.0 before the first start_track).
func get_loop_duration() -> float:
	return _loop_duration


func is_track_running() -> bool:
	return _track_running


func is_instrument_active() -> bool:
	return _instrument_active


func get_instrument_volume_db() -> float:
	return _instrument_volume_db


func get_track_genre() -> String:
	return _track_genre


func get_track_instrument() -> String:
	return _track_instrument


func get_backing_player() -> AudioStreamPlayer:
	return _backing_player


func get_instrument_player() -> AudioStreamPlayer:
	return _instrument_player


# ---------------------------------------------------------------------------
# Fase 2 public API — legacy layer mixer (kept for the old tests/tools)
# ---------------------------------------------------------------------------

## Starts the 12 s master clock and the ambient noise loop.
func start_run_audio() -> void:
	_ensure_ready()
	_cancel_preview()
	_running = true
	_clock_start_usec = Time.get_ticks_usec()
	_master_pos = 0.0
	for piece_id: String in _players.keys():
		var player: AudioStreamPlayer = _players[piece_id]
		if player.stream != null:
			player.play(0.0)
	if _noise_player != null and _noise_player.stream != null:
		_noise_player.play(0.0)
	_update_noise_volume()


## Stops every stem, the ambient noise and the preview/SFX players.
func stop_all() -> void:
	_cancel_preview()
	_stop_track()
	for player: AudioStreamPlayer in _players.values():
		player.stop()
	if _noise_player != null:
		_noise_player.stop()
	if _sfx_player != null:
		_sfx_player.stop()
	_running = false
	_master_pos = 0.0
	_volume_factor = 1.0
	_preview_token += 1


## Synchronises the active layer set with `selected_pieces`.
##
## `selected_pieces` accepts piece dictionaries (as produced by data/pieces.json
## and SeedRng, optionally with `isBroken`) or piece id strings.
## `volume_factor` is the score volume factor: ambient noise is inversely
## proportional to it and fully muted at `volume_factor >= 1.0`.
func sync_layers(selected_pieces: Array, volume_factor: float) -> Dictionary:
	_ensure_ready()
	_cancel_preview()
	_volume_factor = clampf(volume_factor, 0.0, 1.0)

	var resolved: Dictionary = {}
	var order: Array[String] = []
	for item: Variant in selected_pieces:
		var piece: Dictionary = _resolve_piece(item)
		if piece.is_empty():
			continue
		var piece_id := str(piece.get("id", ""))
		if piece_id.is_empty() or resolved.has(piece_id):
			continue
		resolved[piece_id] = piece
		order.append(piece_id)

	if not _running and not order.is_empty():
		start_run_audio()

	var layer_totals: Dictionary = {}
	for piece_id: String in order:
		var layer := _layer_of(resolved[piece_id])
		layer_totals[layer] = int(layer_totals.get(layer, 0)) + 1

	# Drop players that are no longer part of the set.
	for piece_id: String in _players.keys():
		if not resolved.has(piece_id):
			var stale: AudioStreamPlayer = _players[piece_id]
			stale.stop()
			stale.queue_free()
			_players.erase(piece_id)

	var start_position := get_master_position()
	var layer_seen: Dictionary = {}
	var duplicate_count := 0
	var broken_count := 0

	for piece_id: String in order:
		var piece: Dictionary = resolved[piece_id]
		var layer := _layer_of(piece)
		var index := int(layer_seen.get(layer, 0))
		layer_seen[layer] = index + 1
		var total := int(layer_totals[layer])
		var is_broken := bool(piece.get("isBroken", false))

		var volume_db := float(LAYER_VOLUME_DB.get(layer, -12.0))
		if bool(piece.get("isStrongVolume", false)):
			volume_db += 1.5
		var pitch := 1.0
		if total >= 2:
			if index > 0:
				duplicate_count += 1
			volume_db -= DUP_FIRST_ATTENUATION_DB + DUP_VOLUME_STEP_DB * float(index)
			if index > 0:
				pitch = float(DUP_PITCH_OFFSETS[index % DUP_PITCH_OFFSETS.size()])
		if is_broken:
			broken_count += 1
			volume_db -= 2.0

		var player: AudioStreamPlayer = _players.get(piece_id)
		if player == null:
			var stream := _load_loop_stream(str(piece.get("stemPath", "")))
			if stream == null:
				continue
			player = _create_player()
			player.stream = stream
			_players[piece_id] = player

		player.bus = BROKEN_BUS_NAME if is_broken else &"Master"
		player.volume_db = volume_db
		player.pitch_scale = pitch
		if not player.playing:
			player.play(start_position)

	_update_noise_volume()

	var summary := {
		"active": _players.size(),
		"duplicates": duplicate_count,
		"broken": broken_count,
		"volume_factor": _volume_factor,
		"noise_db": _noise_player.volume_db if _noise_player != null else -80.0,
		"master_position": get_master_position(),
	}
	layers_synced.emit(summary)
	return summary


## Plays 2.0 s of one stem while briefly ducking the active mix.
func preview_piece(piece_id: String) -> void:
	_ensure_ready()
	var piece: Dictionary = _resolve_piece(piece_id)
	if piece.is_empty():
		push_warning("AudioDirector.preview_piece: unknown piece '%s'." % piece_id)
		return
	var stream := _load_loop_stream(str(piece.get("stemPath", "")))
	if stream == null:
		return

	_cancel_preview()
	var token := _preview_token
	_preview_active = true
	_preview_saved_db.clear()
	for player: AudioStreamPlayer in _players.values():
		if player.playing:
			_preview_saved_db[player] = player.volume_db
			player.volume_db = player.volume_db + PREVIEW_DUCK_DB

	_preview_player.stream = stream
	_preview_player.volume_db = PREVIEW_VOLUME_DB
	_preview_player.play(0.0)

	var tree := get_tree()
	if tree == null:
		# Unit-test / tooling path: no timer available, do not leave the mix ducked.
		_finish_preview()
		return

	await tree.create_timer(PREVIEW_SECONDS).timeout
	if token != _preview_token:
		return  # A newer preview or sync_layers() superseded this one.
	_finish_preview()


## Plays the selection SFX matching the piece rarity.
func play_select_sfx(rarity: String) -> void:
	_ensure_ready()
	var key := rarity.to_upper()
	var path := SFX_COMMON_PATH
	if key == "RARE":
		path = SFX_RARE_PATH
	elif key == "LEGENDARY":
		path = SFX_LEGENDARY_PATH
	var stream: AudioStream = load(path)
	if stream == null:
		return
	_sfx_player.stream = stream
	_sfx_player.volume_db = SFX_VOLUME_DB
	_sfx_player.stop()
	_sfx_player.play(0.0)


# ---------------------------------------------------------------------------
# Getters (UI / tests)
# ---------------------------------------------------------------------------

## Current loop position in seconds, 0.0 .. 12.0.
func get_master_position() -> float:
	if not _running:
		return fposmod(_master_pos, LOOP_LENGTH)
	return fposmod(_clock_position(), LOOP_LENGTH)


func is_running() -> bool:
	return _running


func get_active_piece_ids() -> Array[String]:
	var result: Array[String] = []
	for piece_id: String in _players.keys():
		result.append(piece_id)
	return result


func get_stem_player(piece_id: String) -> AudioStreamPlayer:
	return _players.get(piece_id)


func get_noise_player() -> AudioStreamPlayer:
	return _noise_player


func get_preview_player() -> AudioStreamPlayer:
	return _preview_player


func get_sfx_player() -> AudioStreamPlayer:
	return _sfx_player


func get_broken_bus_index() -> int:
	return _broken_bus_index


func is_preview_active() -> bool:
	return _preview_active


func get_volume_factor() -> float:
	return _volume_factor


func get_layer_volume_db(layer: String) -> float:
	return float(LAYER_VOLUME_DB.get(layer, -12.0))


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

func _ensure_ready() -> void:
	if _pieces_by_id.is_empty():
		_ensure_catalog()
	if _studios_by_genre.is_empty():
		_ensure_studios()
	if _songs_by_id.is_empty():
		_ensure_songs()
	if _broken_bus_index < 0:
		_ensure_broken_bus()
	if _noise_player == null or _preview_player == null or _sfx_player == null:
		_ensure_aux_players()
	if not _valid_player(_backing_player) or not _valid_player(_instrument_player):
		_ensure_track_players()


func _ensure_catalog() -> void:
	_pieces_by_id.clear()
	var file := FileAccess.open(PIECES_PATH, FileAccess.READ)
	if file == null:
		push_error("AudioDirector: cannot open %s." % PIECES_PATH)
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Array:
		push_error("AudioDirector: %s must contain a JSON array." % PIECES_PATH)
		return
	for entry: Variant in parsed:
		if not entry is Dictionary:
			continue
		var piece: Dictionary = entry
		var piece_id := str(piece.get("id", ""))
		if piece_id.is_empty():
			continue
		if not piece.has("audioLayer"):
			piece["audioLayer"] = str(piece.get("layer", "rhythm"))
		if not piece.has("stemPath"):
			piece["stemPath"] = "res://assets/audio/stems/%s/%s.ogg" % [
				str(piece.get("genre", "rock")), piece_id,
			]
		_pieces_by_id[piece_id] = piece


func _ensure_broken_bus() -> void:
	var index := AudioServer.get_bus_index(BROKEN_BUS_NAME)
	if index == -1:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BROKEN_BUS_NAME)
		AudioServer.set_bus_send(index, &"Master")
		AudioServer.set_bus_volume_db(index, -2.0)
		var distortion := AudioEffectDistortion.new()
		distortion.mode = AudioEffectDistortion.MODE_OVERDRIVE
		distortion.drive = 0.32
		distortion.pre_gain = -2.0
		distortion.post_gain = -4.0
		distortion.keep_hf_hz = 5000.0
		AudioServer.add_bus_effect(index, distortion)
	_broken_bus_index = index


func _ensure_aux_players() -> void:
	if _noise_player == null:
		_noise_player = _create_player()
		_noise_player.stream = _load_loop_stream(NOISE_STREAM_PATH)
		_noise_player.volume_db = -80.0
	if _preview_player == null:
		_preview_player = _create_player()
	if _sfx_player == null:
		_sfx_player = _create_player()


func _ensure_track_players() -> void:
	if not _valid_player(_backing_player):
		_backing_player = _create_track_player("BackingPlayer")
	if not _valid_player(_instrument_player):
		_instrument_player = _create_track_player("InstrumentPlayer")


func _valid_player(player: Variant) -> bool:
	# Variant avoids a typed-parameter error when `player` is already freed
	# (e.g. a tool/test frees AudioDirector's children directly).
	return player != null and is_instance_valid(player) and player is AudioStreamPlayer


## Sample mode only on Web (single-threaded export requirement). Desktop
## drivers need Stream playback, otherwise the OGG tracks stay silent.
func _create_track_player(player_name: String) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = player_name
	if OS.has_feature("web"):
		player.playback_type = AudioServer.PLAYBACK_TYPE_SAMPLE
	else:
		player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	player.max_polyphony = 1
	player.bus = &"Master"
	add_child(player)
	return player


func _stop_track() -> void:
	if _valid_player(_backing_player):
		_backing_player.stop()
		_backing_player.stream = null
		_backing_player.volume_db = BACKING_VOLUME_DB
	if _valid_player(_instrument_player):
		_instrument_player.stop()
		_instrument_player.stream = null
	_track_running = false
	_track_start_usec = 0
	_song_id = ""
	_overdrive_active = false
	_single_track = false
	_song_duration = 0.0


func _active_instrument_db() -> float:
	return INSTRUMENT_ACTIVE_DB + (
		OVERDRIVE_BOOST_DB if _overdrive_active else 0.0
	)


func _active_backing_db() -> float:
	var boost := (
		OVERDRIVE_BOOST_DB if _overdrive_active and _single_track else 0.0
	)
	return BACKING_VOLUME_DB + boost


func _update_instrument_volume(delta: float) -> void:
	if _single_track or not _valid_player(_instrument_player):
		return
	var target := _active_instrument_db() if _instrument_active else INSTRUMENT_MUTED_DB
	if is_equal_approx(_instrument_volume_db, target):
		return
	_instrument_volume_db = move_toward(
		_instrument_volume_db,
		target,
		INSTRUMENT_RAMP_DB_PER_SEC * delta
	)
	_instrument_player.volume_db = _instrument_volume_db


func _ensure_songs() -> void:
	_songs_by_id.clear()
	if not FileAccess.file_exists(SONGS_PATH):
		push_error("AudioDirector: missing %s." % SONGS_PATH)
		return
	var file := FileAccess.open(SONGS_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Array:
		return
	for entry: Variant in parsed:
		if not entry is Dictionary:
			continue
		var song: Dictionary = entry
		var song_id := str(song.get("songId", ""))
		if song_id.is_empty():
			continue
		_songs_by_id[song_id] = song


func _ensure_studios() -> void:
	_studios_by_genre.clear()
	if FileAccess.file_exists(STUDIOS_PATH):
		var file := FileAccess.open(STUDIOS_PATH, FileAccess.READ)
		if file != null:
			var parsed: Variant = JSON.parse_string(file.get_as_text())
			file.close()
			if parsed is Array:
				for entry: Variant in parsed:
					if not entry is Dictionary:
						continue
					var genre := str((entry as Dictionary).get("genre", ""))
					if genre.is_empty():
						continue
					_studios_by_genre[genre] = int((entry as Dictionary).get("bpm", 0))
	for genre: String in DEFAULT_GENRE_BPM.keys():
		if int(_studios_by_genre.get(genre, 0)) <= 0:
			_studios_by_genre[genre] = int(DEFAULT_GENRE_BPM[genre])


func _genre_bpm(genre: String) -> int:
	var bpm := int(_studios_by_genre.get(genre, 0))
	if bpm <= 0:
		bpm = int(DEFAULT_GENRE_BPM.get(genre, 96))
	return bpm


func _loop_duration_for_bpm(bpm: int) -> float:
	var safe_bpm := maxi(1, bpm)
	return float(TRACK_BARS * TRACK_BEATS_PER_BAR) * 60.0 / float(safe_bpm)


func _create_player() -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = "StemPlayer"
	# Web exports are single-threaded and require Sample mode. Desktop drivers
	# need Stream playback, otherwise the .ogg stems stay silent on Linux,
	# Windows and macOS.
	if OS.has_feature("web"):
		player.playback_type = AudioServer.PLAYBACK_TYPE_SAMPLE
	else:
		player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	player.max_polyphony = 1
	player.bus = &"Master"
	add_child(player)
	return player


func _load_loop_stream(path: String) -> AudioStream:
	return _load_stream(path, true)


## Loads an OGG and forces the loop flag. Full-song masters must be loaded with
## `loop = false`, otherwise a 65 s chart would keep sounding past 100%.
func _load_stream(path: String, loop: bool = true) -> AudioStream:
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("AudioDirector: missing audio stream '%s'." % path)
		return null
	var stream: AudioStream = load(path)
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = loop
	return stream


func _resolve_piece(item: Variant) -> Dictionary:
	if item is String:
		var found: Dictionary = _pieces_by_id.get(item, {})
		return found
	if not item is Dictionary:
		return {}
	var supplied: Dictionary = item
	var piece_id := str(supplied.get("id", ""))
	var base: Dictionary = _pieces_by_id.get(piece_id, {}).duplicate(true)
	# Runtime fields (isBroken, etc.) win, but catalog fields fill the gaps.
	for key: Variant in supplied.keys():
		base[key] = supplied[key]
	if base.is_empty():
		return {}
	if not base.has("audioLayer"):
		base["audioLayer"] = str(base.get("layer", "rhythm"))
	if not base.has("stemPath"):
		base["stemPath"] = "res://assets/audio/stems/%s/%s.ogg" % [
			str(base.get("genre", "rock")), piece_id,
		]
	return base


func _layer_of(piece: Dictionary) -> String:
	return str(piece.get("audioLayer", piece.get("layer", "rhythm")))


func _clock_position() -> float:
	var elapsed := float(Time.get_ticks_usec() - _clock_start_usec) / 1_000_000.0
	# Compensate output latency so a newly started player lands on the same
	# audible beat as the players that are already running.
	var audible := maxf(0.0, elapsed - AudioServer.get_output_latency())
	return audible


func _update_noise_volume() -> void:
	if _noise_player == null:
		return
	var gain := clampf(1.0 - _volume_factor, 0.0, 1.0)
	if gain <= 0.001:
		_noise_player.volume_db = -80.0
		_noise_player.stop()
		return
	_noise_player.volume_db = linear_to_db(gain * NOISE_GAIN)
	if _running and not _noise_player.playing and _noise_player.stream != null:
		_noise_player.play(get_master_position())


func _cancel_preview() -> void:
	_preview_token += 1
	if _preview_active:
		_finish_preview()
	if _preview_player != null:
		_preview_player.stop()


func _finish_preview() -> void:
	for player: Variant in _preview_saved_db.keys():
		if is_instance_valid(player):
			(player as AudioStreamPlayer).volume_db = float(_preview_saved_db[player])
	_preview_saved_db.clear()
	_preview_active = false
	if _preview_player != null:
		_preview_player.stop()
