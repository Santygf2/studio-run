extends Node

## Audio engine for Studio Run: Guitar Flash Edition.
##
## The rhythm game plays a locked pair of loops per song:
## ``backing_<songId>.ogg`` (drums + bass + rhythm guitar) and
## ``lead_<songId>.ogg`` (distorted solo guitar). Both start at position 0 on
## the same clock so they stay sample-accurate through the whole run.
##
## Web exports (WebGL 2, single-threaded) do not decode OGG Vorbis through
## Godot at all: the same six master files are served as static assets at
## ``/studio-run/audio/songs/<songId>.ogg`` and played by a native
## ``HTMLAudioElement`` driven through ``JavaScriptBridge``. The browser
## decodes on its own threads, ``currentTime`` gives millisecond-accurate
## sync, and the Master-bus ``AudioEffectSpectrumAnalyzer`` is skipped so the
## FFT never touches the main thread. The four speaker bands are synthesised
## from the song clock and BPM instead (see `get_spectrum_bands`).
##
## Desktop keeps the authored path 100% intact: ``AudioStreamPlayer`` with
## ``PLAYBACK_TYPE_STREAM`` plus the real ``AudioEffectSpectrumAnalyzer``.
##
## Overdrive / Star Power calls `set_overdrive(true)` for a subtle presence
## boost; it never restarts or desynchronises playback.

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
const MISS_SFX_VOLUME_DB := -9.0

## Guitar Flash Edition: one backing + one lead loop per song.
const SONG_BACKING_FORMAT := "res://assets/audio/songs/backing_%s.ogg"
const SONG_LEAD_FORMAT := "res://assets/audio/songs/lead_%s.ogg"
const OVERDRIVE_BOOST_DB := 2.5

## ---- Web single-threaded audio (HTMLAudioElement) -------------------------
## The six masters are also published as plain static files next to the Web
## export, so the browser can stream/decode them without Godot's audio thread.
## Godot's OGG streaming and the SpectrumAnalyzer FFT stay disabled in Web.
const WEB_SONGS_BASE_URL := "/studio-run/audio/songs/"
const WEB_SFX_BASE_URL := "/studio-run/audio/sfx/"
## Element volume: Overdrive lifts the master from 0.90 to 1.00 (≈ +0.9 dB
## of presence) without ever clipping or restarting the element.
const WEB_SONG_VOLUME := 0.9
const WEB_OVERDRIVE_VOLUME := 1.0

## Installs `window.__studioRunAudioApi` once. All calls return plain
## primitives so `JavaScriptBridge.eval` stays cheap. `state()` returns
## "currentTime|ended|playing", everything else is fire-and-forget.
const WEB_AUDIO_API_SCRIPT := """(function () {
  if (window.__studioRunAudioApi) { return; }
  var BASE = '/studio-run/audio/songs/';
  function buildUrl(stem) {
    var s = String(stem || '');
    if (s.indexOf('://') !== -1 || s.charAt(0) === '/') { return s; }
    return BASE + s + '.ogg';
  }
  function ensureAudio() {
    var audio = window.__studioRunAudio;
    if (!audio) {
      audio = new Audio();
      audio.preload = 'auto';
      audio.volume = 1.0;
      audio.addEventListener('ended', function () {
        window.__studioRunAudioEnded = true;
      });
      window.__studioRunAudio = audio;
    }
    return audio;
  }
  function tryPlay() {
    var audio = ensureAudio();
    try {
      var promise = audio.play();
      if (promise && typeof promise.catch === 'function') {
        promise.catch(function () {});
      }
      return true;
    } catch (e) {
      return false;
    }
  }
  var unlockInstalled = false;
  function installUnlock() {
    if (unlockInstalled) { return; }
    unlockInstalled = true;
    var events = ['pointerdown', 'keydown', 'touchstart', 'mousedown'];
    var handler = function () {
      var audio = window.__studioRunAudio;
      if (audio && audio.paused && !audio.ended && !window.__studioRunAudioPaused && audio.getAttribute('src')) {
        try {
          var promise = audio.play();
          if (promise && typeof promise.catch === 'function') {
            promise.catch(function () {});
          }
        } catch (e) {}
      }
    };
    for (var i = 0; i < events.length; i++) {
      window.addEventListener(events[i], handler, { passive: true });
    }
  }
  window.__studioRunAudioPaused = false;
  window.__studioRunSfxPool = {};
  window.__studioRunActiveSfx = null;
  window.__studioRunAudioApi = {
    start: function (stem) {
      var audio = ensureAudio();
      window.__studioRunAudioEnded = false;
      window.__studioRunAudioPaused = false;
      try { audio.pause(); } catch (e) {}
      audio.src = buildUrl(stem);
      audio.preload = 'auto';
      audio.volume = 1.0;
      try { audio.currentTime = 0; } catch (e) {}
      try { audio.load(); } catch (e) {}
      tryPlay();
      installUnlock();
      return true;
    },
    pause: function () {
      window.__studioRunAudioPaused = true;
      var audio = window.__studioRunAudio;
      if (audio) { try { audio.pause(); } catch (e) {} }
    },
    resume: function () {
      window.__studioRunAudioPaused = false;
      var audio = window.__studioRunAudio;
      if (audio && audio.paused && !audio.ended) { tryPlay(); }
    },
    stop: function () {
      window.__studioRunAudioPaused = false;
      var audio = window.__studioRunAudio;
      window.__studioRunAudioEnded = false;
      if (audio) {
        try { audio.pause(); audio.currentTime = 0; } catch (e) {}
      }
    },
    playSfx: function (url, volume) {
      try {
        var v = Number(volume);
        if (!isFinite(v)) { v = 1.0; }
        v = Math.max(0, Math.min(1, v));
        if (window.__studioRunActiveSfx) {
          try {
            window.__studioRunActiveSfx.pause();
            window.__studioRunActiveSfx.currentTime = 0;
          } catch (e) {}
        }
        var pool = window.__studioRunSfxPool || (window.__studioRunSfxPool = {});
        var sfx = pool[url];
        if (!sfx) {
          sfx = new Audio(url);
          sfx.preload = 'auto';
          pool[url] = sfx;
        }
        sfx.volume = v;
        try { sfx.currentTime = 0; } catch (e) {}
        window.__studioRunActiveSfx = sfx;
        var p = sfx.play();
        if (p && typeof p.catch === 'function') { p.catch(function () {}); }
        return true;
      } catch (e) {
        return false;
      }
    },
    stopSfx: function () {
      if (window.__studioRunActiveSfx) {
        try {
          window.__studioRunActiveSfx.pause();
          window.__studioRunActiveSfx.currentTime = 0;
        } catch (e) {}
      }
    },
    setVolume: function (value) {
      var audio = window.__studioRunAudio;
      if (audio) {
        var v = Number(value);
        if (!isFinite(v)) { v = 1.0; }
        audio.volume = Math.max(0, Math.min(1, v));
      }
    },
    state: function () {
      var audio = window.__studioRunAudio;
      if (!audio) { return '0|0|0'; }
      var t = Number(audio.currentTime || 0);
      var ended = (audio.ended || window.__studioRunAudioEnded) ? 1 : 0;
      var playing = (!audio.paused && !audio.ended && audio.readyState >= 2) ? 1 : 0;
      return String(t) + '|' + String(ended) + '|' + String(playing);
    },
    currentTime: function () {
      var audio = window.__studioRunAudio;
      return audio ? Number(audio.currentTime || 0) : 0;
    }
  };
})();"""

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
var _miss_sfx_player: AudioStreamPlayer
var _thunder_sfx_player: AudioStreamPlayer
var _thunder_strike_stream: AudioStream
var _thunder_overdrive_stream: AudioStream
var _miss_sfx_stream: AudioStreamWAV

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
## Selected master: "full" (default, up to 300 s) or "short" (65 s climax).
var _song_mode := "full"
var _overdrive_active := false
## Overdrive 3D: the six real songs are one complete 65 s master, not a pair
## of loops. `_single_track` changes the clock and the overdrive gain path.
var _single_track := false
var _song_duration := 0.0
var _song_bpm := 96.0

## Web-native playback state. `_web_position` is refreshed once per frame from
## `HTMLAudioElement.currentTime`; the rest of the game reads it for free.
var _web_api_ready := false
var _web_position := 0.0
var _web_playing := false
var _web_ended := false
var _paused := false
var _pause_started_usec := 0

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
	_ensure_web_audio_api()
	_ensure_spectrum()
	set_process(true)


func _process(delta: float) -> void:
	if _running:
		_master_pos = _clock_position()
	if _track_running and OS.has_feature("web"):
		_update_web_audio_state()
	_update_instrument_volume(delta)


# ---------------------------------------------------------------------------
# Guitar Flash Edition public API — song playback
# ---------------------------------------------------------------------------

## Starts the song for `song_id` in `mode` ("full" by default, or "short").
##
## Overdrive 3D songs publish two complete masters per track —
## ``<songId>_full.ogg`` (up to 300 s) and ``<songId>_short.ogg`` (65 s
## climax) — both flagged `fullSong = true`. The legacy two-loop pair still
## works if `leadPath` points at an existing stream, which keeps old beatmaps
## playable.
func start_song(song_id: String, mode: String = "full") -> bool:
	_ensure_ready()
	_ensure_master_bus_audible()
	_stop_track()

	var song: Dictionary = _songs_by_id.get(song_id, {})
	if song.is_empty():
		push_error("AudioDirector.start_song: unknown song '%s'." % song_id)
		return false
	var resolved_mode := _resolve_song_mode(song, mode)
	# songs.json may point at any external .ogg (drop-in replacement) without
	# touching code; the per-mode convention is only the fallback.
	var mode_path := str(song.get(
		resolved_mode + "AudioPath",
		"res://assets/audio/songs/%s_%s.ogg" % [song_id, resolved_mode]
	))
	var backing_path := mode_path
	if not ResourceLoader.exists(backing_path):
		backing_path = str(song.get(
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
	_song_mode = resolved_mode
	_song_bpm = maxf(1.0, float(song.get("bpm", DEFAULT_GENRE_BPM.get(
		str(song.get("genreTag", song.get("genre", "rock"))),
		DEFAULT_GENRE_BPM["rock"]
	))))
	# Web single-threaded: the browser owns decoding and playback. No
	# AudioStreamPlayer, no OGG parsing, no FFT on the main thread.
	if OS.has_feature("web"):
		return _start_web_song(song_id, song, resolved_mode)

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
		resolved_mode + "Duration",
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


## Web branch of `start_song`: hands the master to a native HTMLAudioElement.
## The Godot players stay silent (and unloaded) so no OGG decode or buffer
## mixing ever runs on the main thread.
func _start_web_song(song_id: String, song: Dictionary, mode: String) -> bool:
	_ensure_web_audio_api()
	_song_id = song_id
	_song_mode = mode
	_track_genre = str(song.get("genreTag", song.get("genre", "rock")))
	_track_instrument = "master"
	_single_track = true
	_song_duration = maxf(1.0, float(song.get(
		mode + "Duration",
		float(song.get("duration", song.get("loopDuration", 65.0)))
	)))
	_loop_duration = maxf(1.0, float(song.get(
		mode + "Duration",
		float(song.get("loopDuration", _song_duration))
	)))
	_instrument_active = true
	_overdrive_active = false
	_instrument_volume_db = INSTRUMENT_ACTIVE_DB
	_web_position = 0.0
	_web_playing = false
	_web_ended = false
	_paused = false
	_track_start_usec = Time.get_ticks_usec()
	_track_running = true

	# Keep the desktop API (and tests) consistent, but never feed them a
	# stream: the element below is the only audible source in Web.
	if _valid_player(_backing_player):
		_backing_player.stop()
		_backing_player.stream = null
		_backing_player.volume_db = _active_backing_db()
	if _valid_player(_instrument_player):
		_instrument_player.stop()
		_instrument_player.stream = null

	_web_call("start", [
		WEB_SONGS_BASE_URL + _web_song_stem(song_id, song, mode) + ".ogg",
	])
	_web_apply_volume()
	return true


## Resolves a requested mode against the song's published masters. Unknown
## modes and songs without that mode fall back to `defaultMode` (full).
func _resolve_song_mode(song: Dictionary, requested: String) -> String:
	var mode := requested.to_lower()
	if mode != "full" and mode != "short":
		mode = "full"
	var available: Variant = song.get("modes", [])
	if available is Array and not (available as Array).is_empty() \
			and not (available as Array).has(mode):
		mode = str(song.get("defaultMode", "full"))
	if mode != "short":
		mode = "full"
	return mode


## Publishes a standalone master under the element's static URL. songs.json
## keeps `res://` paths for Desktop; only the file name is reused in Web.
func _web_song_stem(song_id: String, song: Dictionary, mode: String) -> String:
	var path := str(song.get(
		mode + "AudioPath",
		song.get("audioPath", song.get("backingPath", ""))
	))
	var file := path.get_file()
	if file.to_lower().ends_with(".ogg"):
		return file.get_basename()
	return "%s_%s" % [song_id, mode]


## Enables/disables the Overdrive presence boost without touching the clock.
## On a single-master song the whole mix gets +2.5 dB; on the legacy loop pair
## only the lead player is boosted. In Web the element volume goes 0.90 -> 1.00.
func set_overdrive(enabled: bool) -> void:
	_overdrive_active = enabled
	if OS.has_feature("web"):
		_web_apply_volume()
		return
	if _single_track and _valid_player(_backing_player):
		_backing_player.volume_db = _active_backing_db()
	if not _valid_player(_instrument_player):
		return
	_instrument_volume_db = _active_instrument_db()
	_instrument_player.volume_db = _instrument_volume_db


# ---------------------------------------------------------------------------
# Playback transport — shared by Desktop and Web
# ---------------------------------------------------------------------------

## Pauses the current song on the browser element (Web) or the stream players
## (Desktop). Does nothing when no song is running.
func pause_song() -> void:
	if not _track_running or _paused:
		return
	_paused = true
	_pause_started_usec = Time.get_ticks_usec()
	if OS.has_feature("web"):
		_web_call("pause")
		return
	for player: Variant in [_backing_player, _instrument_player]:
		if _valid_player(player):
			(player as AudioStreamPlayer).stream_paused = true


## Resumes a paused song without losing the sync position.
func resume_song() -> void:
	if not _track_running or not _paused:
		return
	_paused = false
	if OS.has_feature("web"):
		_web_call("resume")
		return
	for player: Variant in [_backing_player, _instrument_player]:
		if _valid_player(player):
			(player as AudioStreamPlayer).stream_paused = false
	# Desktop playback is clock-driven: shift the origin by the pause length
	# so the chart resumes on the same beat as the audio.
	_track_start_usec += Time.get_ticks_usec() - _pause_started_usec


## Stops the current song and releases the clock.
func stop_song() -> void:
	_stop_track()


## Position of the audible playback head, in seconds.
## Web reads `HTMLAudioElement.currentTime`; Desktop reads the stream player.
func get_playback_position_sec() -> float:
	if not _track_running:
		return 0.0
	if OS.has_feature("web"):
		return minf(_web_position, maxf(_song_duration, _loop_duration))
	if _valid_player(_backing_player) and _backing_player.playing \
			and _backing_player.stream != null:
		var position := _backing_player.get_playback_position()
		if _single_track:
			return minf(position, maxf(_song_duration, _loop_duration))
		return fposmod(position, _loop_duration)
	return get_song_time()


## True once the master reached its end (`ended` event on Web, exhausted
## stream on Desktop).
func is_song_finished() -> bool:
	if not _track_running:
		return false
	if OS.has_feature("web"):
		return _web_ended
	if _valid_player(_backing_player):
		return not _backing_player.playing \
			and get_song_time() >= _song_duration - 0.1
	return false


func is_song_paused() -> bool:
	return _paused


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
##
## Web: synthesised from the song clock and BPM (zero FFT cost) so the 24
## speakers and 48 spectrum bars keep pulsing with the beat.
## Desktop: real magnitudes from the Master-bus SpectrumAnalyzer.
## Returns zeros when no song is running.
func get_spectrum_bands() -> Array:
	if OS.has_feature("web"):
		return _web_spectrum_bands()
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
	# WebGL 2 runs single-threaded here; a 1024-point FFT on the main thread
	# would cause micro-stutter. The synthesised pulse replaces it.
	if OS.has_feature("web"):
		_spectrum_attempted = true
		_spectrum_instance = null
		return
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


## Web-only spectrum: deterministic, allocation-free and FFT-free. A decaying
## beat envelope from the song clock feeds the four bands with the emphasis
## a real rock mix has (bass on the kick, highs on eighth-note transients).
func _web_spectrum_bands() -> Array:
	var result: Array = [0.0, 0.0, 0.0, 0.0]
	if not _track_running:
		return result
	var bpm := maxf(1.0, _song_bpm)
	var beat := 60.0 / bpm
	var position := maxf(0.0, get_song_time())
	var beat_phase := fposmod(position, beat) / beat
	var bar_phase := fposmod(position, beat * 4.0) / (beat * 4.0)
	var eighth_phase := fposmod(position, beat * 0.5) / (beat * 0.5)
	var kick := pow(1.0 - beat_phase, 3.2)
	var backbeat := pow(1.0 - bar_phase, 2.4)
	var tick := pow(1.0 - eighth_phase, 5.0)
	var sway := 0.5 + 0.5 * sin(position * (bpm / 60.0) * PI * 0.5)
	var drive := 1.18 if _overdrive_active else 1.0
	result[0] = clampf((0.16 + 0.60 * kick + 0.20 * backbeat) * drive, 0.0, 1.0)
	result[1] = clampf((0.14 + 0.38 * kick + 0.26 * tick + 0.12 * sway) * drive, 0.0, 1.0)
	result[2] = clampf((0.12 + 0.30 * tick + 0.20 * sway + 0.12 * backbeat) * drive, 0.0, 1.0)
	result[3] = clampf((0.10 + 0.24 * tick + 0.16 * sway + 0.10 * kick) * drive, 0.0, 1.0)
	return result


func is_overdrive_active() -> bool:
	return _overdrive_active


func get_overdrive_boost_db() -> float:
	return OVERDRIVE_BOOST_DB if _overdrive_active else 0.0


func get_song_id() -> String:
	return _song_id


## Current duration mode: "full" (up to 300 s) or "short" (65 s climax).
func get_song_mode() -> String:
	return _song_mode


# ---------------------------------------------------------------------------
# Fase 3B public API — dual-track rhythm playback (legacy)
# ---------------------------------------------------------------------------

## Starts the genre backing bed and the focused instrument stem on the same
## clock (both at position 0.0). Returns false when either stream is missing.
func start_track(genre: String, instrument_category: String) -> bool:
	_ensure_ready()
	_ensure_master_bus_audible()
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
	_song_bpm = float(_genre_bpm(genre))
	_loop_duration = _loop_duration_for_bpm(_genre_bpm(genre))
	# Every new song starts with the instrument audible.
	_instrument_active = true
	_web_position = 0.0
	_web_playing = false
	_web_ended = false
	_paused = false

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
##
## Web follows `HTMLAudioElement.currentTime` so the chart and the browser
## mix stay sample-accurate. Until the element has data (buffering, autoplay
## still blocked) the internal clock keeps the run moving; once the browser
## starts, the chart snaps to the real playback head.
func get_song_time() -> float:
	if not _track_running or _loop_duration <= 0.0:
		return 0.0
	if OS.has_feature("web"):
		if _web_playing or _paused:
			return _wrap_song_time(_web_position)
		if _web_position > 0.0:
			return _wrap_song_time(_web_position)
		return _internal_song_time()
	return _internal_song_time()


func _wrap_song_time(seconds: float) -> float:
	var position := maxf(0.0, seconds)
	if _single_track:
		return minf(position, maxf(_song_duration, _loop_duration))
	return fposmod(position, _loop_duration)


## Wall-clock fallback used on Desktop and while the Web element buffers.
func _internal_song_time() -> float:
	var elapsed := float(Time.get_ticks_usec() - _track_start_usec) / 1_000_000.0
	if _paused:
		# Desktop pause: freeze the chart at the moment pause was pressed.
		elapsed -= float(Time.get_ticks_usec() - _pause_started_usec) / 1_000_000.0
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
	_ensure_master_bus_audible()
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
	if _miss_sfx_player != null:
		_miss_sfx_player.stop()
	if _thunder_sfx_player != null:
		_thunder_sfx_player.stop()
	if OS.has_feature("web"):
		_web_call("stopSfx")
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


## Plays a short, soft muted-string thud at -9 dB on a miss or empty tap.
func play_miss_sfx() -> void:
	_ensure_ready()
	if _miss_sfx_player == null:
		return
	if _miss_sfx_stream == null:
		_miss_sfx_stream = _build_miss_sfx_stream()
	_miss_sfx_player.stream = _miss_sfx_stream
	_miss_sfx_player.volume_db = MISS_SFX_VOLUME_DB
	_miss_sfx_player.stop()
	_miss_sfx_player.play(0.0)


func get_miss_sfx_player() -> AudioStreamPlayer:
	return _miss_sfx_player


func play_thunder_sfx(intense: bool = false) -> void:
	_ensure_ready()
	if OS.has_feature("web"):
		var pick_idx := (randi() % 3) + 1
		var url := "%sthunder_%d.wav" % [WEB_SFX_BASE_URL, pick_idx]
		var vol := 1.0 if intense else 0.85
		_web_call("playSfx", [url, vol])
		return
	if _thunder_sfx_player == null:
		return
	# Prefer real recorded thunder clips if dropped into assets/audio/sfx/thunder_1..3 (.ogg/.wav).
	var real_candidates: Array[String] = []
	for idx in range(1, 5):
		for ext in ["ogg", "wav"]:
			var p := "res://assets/audio/sfx/thunder_%d.%s" % [idx, ext]
			if ResourceLoader.exists(p):
				real_candidates.append(p)
	var stream: AudioStream = null
	if not real_candidates.is_empty():
		var pick := real_candidates[randi() % real_candidates.size()]
		stream = load(pick) as AudioStream
	else:
		if _thunder_strike_stream == null and ResourceLoader.exists("res://assets/audio/sfx/thunder_strike.wav"):
			_thunder_strike_stream = load("res://assets/audio/sfx/thunder_strike.wav") as AudioStream
		if _thunder_overdrive_stream == null and ResourceLoader.exists("res://assets/audio/sfx/thunder_overdrive.wav"):
			_thunder_overdrive_stream = load("res://assets/audio/sfx/thunder_overdrive.wav") as AudioStream
		stream = _thunder_overdrive_stream if (intense and _thunder_overdrive_stream != null) else _thunder_strike_stream
	if stream == null:
		return
	_thunder_sfx_player.stream = stream
	_thunder_sfx_player.volume_db = 2.0 if intense else 0.5
	_thunder_sfx_player.pitch_scale = randf_range(0.94, 1.06)
	_thunder_sfx_player.stop()
	_thunder_sfx_player.play(0.0)


func _build_miss_sfx_stream() -> AudioStreamWAV:
	var sample_rate := 22050
	var duration := 0.11
	var count := int(sample_rate * duration)
	var data := PackedByteArray()
	data.resize(count * 2)
	for i in range(count):
		var t := float(i) / float(sample_rate)
		var env := exp(-t * 38.0) * minf(1.0, t / 0.004)
		var tone := (
			sin(TAU * 112.0 * t) * 0.55
			+ sin(TAU * 168.0 * t) * 0.25
			+ sin(TAU * 83.0 * t) * 0.20
		)
		var sample := clampi(int(round(tone * env * 22000.0)), -32767, 32767)
		data.encode_s16(i * 2, sample)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = data
	return wav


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
	if _miss_sfx_player == null:
		_miss_sfx_player = _create_player()
	if _thunder_sfx_player == null:
		_thunder_sfx_player = _create_player()


func _ensure_track_players() -> void:
	if not _valid_player(_backing_player):
		_backing_player = _create_track_player("BackingPlayer")
	if not _valid_player(_instrument_player):
		_instrument_player = _create_track_player("InstrumentPlayer")


func _valid_player(player: Variant) -> bool:
	# Variant avoids a typed-parameter error when `player` is already freed
	# (e.g. a tool/test frees AudioDirector's children directly).
	return player != null and is_instance_valid(player) and player is AudioStreamPlayer


## Browsers can leave the context muted (tab switch, previous run, autoplay
## policy). Every song starts on an unmuted Master bus at unity gain.
func _ensure_master_bus_audible() -> void:
	var master := AudioServer.get_bus_index(&"Master")
	if master < 0:
		return
	AudioServer.set_bus_mute(master, false)
	AudioServer.set_bus_volume_db(master, 0.0)


## Default playback on Web (resolves to Stream through
## audio/general/default_playback_type, so the whole 65 s WebAudio master is
## played instead of the short sample buffer). Desktop drivers need Stream
## playback too, otherwise the OGG tracks stay silent.
func _create_track_player(player_name: String) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = player_name
	if OS.has_feature("web"):
		player.playback_type = AudioServer.PLAYBACK_TYPE_DEFAULT
	else:
		player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	player.max_polyphony = 1
	player.bus = &"Master"
	add_child(player)
	return player


# ---------------------------------------------------------------------------
# Web native audio internals
# ---------------------------------------------------------------------------

## Installs the JS façade once per page load. Guarded so Desktop builds never
## touch `JavaScriptBridge`.
func _ensure_web_audio_api() -> void:
	if _web_api_ready or not OS.has_feature("web"):
		return
	_web_api_ready = true
	JavaScriptBridge.eval(WEB_AUDIO_API_SCRIPT, true)


## Fire-and-forget call into the JS façade, e.g. `_web_call("pause")`.
func _web_call(method: String, args: Array = []) -> void:
	if not OS.has_feature("web"):
		return
	_ensure_web_audio_api()
	var encoded: PackedStringArray = []
	for value: Variant in args:
		encoded.append(JSON.stringify(value))
	JavaScriptBridge.eval(
		"window.__studioRunAudioApi.%s(%s);" % [method, ", ".join(encoded)],
		true
	)


## Overdrive presence on the element: 0.90 -> 1.00, no restart, no clock jump.
func _web_apply_volume() -> void:
	var volume := WEB_OVERDRIVE_VOLUME if _overdrive_active else WEB_SONG_VOLUME
	_web_call("setVolume", [snappedf(volume, 0.001)])


## Reads "currentTime|ended|playing" once per frame. One tiny JS call per frame
## keeps every GDScript consumer (chart, stage, HUD) free of bridge overhead.
func _update_web_audio_state() -> void:
	var raw: Variant = JavaScriptBridge.eval(
		"(function(){return window.__studioRunAudioApi"
		+ " ? window.__studioRunAudioApi.state() : '0|0|0';})()",
		true
	)
	if raw == null:
		return
	var parts := str(raw).split("|")
	if parts.size() < 3:
		return
	_web_position = maxf(0.0, str(parts[0]).to_float())
	_web_ended = str(parts[1]).strip_edges() == "1"
	_web_playing = str(parts[2]).strip_edges() == "1"


func _stop_track() -> void:
	if OS.has_feature("web"):
		_web_call("stop")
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
	_song_mode = "full"
	_overdrive_active = false
	_single_track = false
	_song_duration = 0.0
	_web_position = 0.0
	_web_playing = false
	_web_ended = false
	_paused = false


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
	# Web exports use Default playback (Stream via project settings) so long
	# OGG tracks play in full; desktop drivers also need Stream playback,
	# otherwise the .ogg stems stay silent on Linux, Windows and macOS.
	if OS.has_feature("web"):
		player.playback_type = AudioServer.PLAYBACK_TYPE_DEFAULT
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
