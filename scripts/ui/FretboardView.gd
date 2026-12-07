class_name FretboardView
extends Control

## Studio Run: Overdrive 3D Edition — panoramic 1280x720 live stage.
##
## A real `Node3D` concert set (Camera3D, amp stacks, sweeping volumetric
## lasers, neon grid, additive halos and `CPUParticles3D`) lives inside a
## full-screen SubViewport. The HUD is a vector overlay drawn with `_draw()`:
## the oversized protagonist guitar, CROWD METER, SCORE x multiplier, live
## `VectorStar` ratings, four touch pads, the giant combo counter and the
## Guitar-Flash-style vertical progress / Overdrive bars.
##
## Judgement, chords, sustains, Overdrive x8 and scoring are unchanged from the
## Guitar Flash edition, so the run result contract stays compatible.

signal finished(result: Dictionary)
signal restart_requested
signal setlist_requested

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const SeedRngScript = preload("res://scripts/core/SeedRng.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const VectorStarScript = preload("res://scripts/ui/VectorStar.gd")
const FretboardStage3DScript = preload("res://scripts/game/FretboardStage3D.gd")
const Stage3DScene = preload("res://scenes/Stage3D.tscn")

const PIECES_PATH := "res://data/pieces.json"
const BEATMAP_FORMAT := "res://data/beatmaps/%s_%s_%s.json"
const LEGACY_BEATMAP_FORMAT := "res://data/beatmaps/%s_%s.json"

const SECTION_NAMES := ["VERSO", "CORO", "SOLO", "ENCORE"]
const MAX_CYCLES := 5

const VIEW_WIDTH := 1280.0
const VIEW_HEIGHT := 720.0
const LEFT_PANEL_RECT := Rect2(12.0, 12.0, 300.0, 696.0)
const RIGHT_PANEL_RECT := Rect2(1000.0, 12.0, 268.0, 696.0)
const TOUCH_TOP := 566.0
const LANE_COUNT := 4

const BASE_NOTE_SCORE := 120.0
## Sustains are holdable from 0.35 s; while the key stays down the run adds a
## scoring tick every 100 ms and keeps the tail lit red-hot.
const SUSTAIN_MIN_SECONDS := 0.35
const SUSTAIN_TICK_SECONDS := 0.10
const SUSTAIN_TICK_SCORE := 22.0
const SUSTAIN_COMPLETE_BONUS := 80
const CHORD_BONUS := 60
const CROWD_PERFECT := 1.6
const CROWD_GOOD := 0.8
const MISS_DRAIN := 5.8
const EMPTY_DRAIN := 6.5
const TAIL_DRAIN := 3.5

## 3 · 2 · 1 · ¡ROCK! gate before the first note reaches the receptors.
const COUNTDOWN_SECONDS := 2.4
const ROCK_FLASH_SECONDS := 0.55

const OVERDRIVE_MAX := 100.0
const OVERDRIVE_HITS_TO_FILL := 50.0
const OVERDRIVE_SECONDS := 8.0
const OVERDRIVE_MULTIPLIER := 8
const OVERDRIVE_MISS_PENALTY := 25.0
const OVERDRIVE_READY_MISS_GRACE := 3
const THREE_STAR_MIN_ACCURACY := 0.96
const END_DELAY_SECONDS := 5.0

const FALLBACK_PAD_CENTERS := [452.0, 588.0, 724.0, 860.0]

var _game_state: Node = null
var _audio: Node = null
var _piece: Dictionary = {}
var _song: Dictionary = {}
var _difficulty := "normal"
## Duration master: "full" (default, up to 300 s) or "short" (65 s climax).
var _mode := "full"
var _pieces_catalog: Array = []

var _beatmap: Dictionary = {}
var _notes: Array = []
var _loop_duration := 20.0
var _run_duration := 40.0
var _bpm := 96.0
var _beat_period := 0.625
var _run_seed := 1

var _run_time := 0.0
var _run_started := false
var _finished := false
var _paused := false
var _countdown_active := false
var _countdown_remaining := 0.0
var _rock_flash := 0.0
## Real gameplay follows the AudioDirector clock; tests switch to a manual
## clock so they can advance the run without waiting 65 real seconds.
var _manual_clock := false
var _spectrum_bands: Array = [0.0, 0.0, 0.0, 0.0]
var _spectrum_energy := 0.0

var _score := 0
var _combo := 0
var _max_combo := 0
var _perfect := 0
var _good := 0
var _miss := 0
var _miss_streak := 0
var _chords := 0
var _crowd := 50.0

var _overdrive_energy := 0.0
var _overdrive_ready_misses := 0
var _overdrive_active := false
var _overdrive_timer := 0.0
var _overdrive_thunder_timer := 0.0
var _ending_delay := -1.0
var _overdrive_bonus_coins := 0
var _overdrive_extra_coins := 0
var _overdrive_extra_xp := 0

var _current_section := "VERSO"
var _max_section_rank := 0

var _held_lanes: Array = [false, false, false, false]
var _active_sustains: Array = [null, null, null, null]
var _pointer_lanes: Dictionary = {}

var _floating_texts: Array = []
var _hit_flash: Array = [0.0, 0.0, 0.0, 0.0]
var _pulse_time := 0.0
var _visual_rng := RandomNumberGenerator.new()
var _pad_centers: Array = FALLBACK_PAD_CENTERS.duplicate()

## Held-sustain bookkeeping (+tick every 100 ms while the key stays down).
var _sustain_timers: Array = [0.0, 0.0, 0.0, 0.0]
var _sustain_score := 0
var _sustain_ticks := 0
var _sustain_notes := 0
var _early_releases := 0

var _shake_strength := 0.0
var _shake_time := 0.0

var _stage: Node3D = null
var _stage_container: SubViewportContainer = null
var _stage_viewport: SubViewport = null

var _score_label: Label
var _combo_label: Label
var _crowd_label: Label
var _section_label: Label
var _time_label: Label
var _title_label: Label
var _stars_caption: Label
var _banner: Label
var _overdrive_button: Button
var _pause_button: Button
var _instrument_image: TextureRect
var _instrument_base_position := Vector2(16.0, 86.0)
var _live_stars: Array = []
var _banner_tween: Tween
var _pause_overlay: Control
var _pause_continue_button: Button
var _countdown_label: Label
var _countdown_tween: Tween


func configure(
	game_state: Node,
	audio: Node,
	piece: Dictionary,
	song: Dictionary,
	difficulty: String = "normal",
	mode: String = "full"
) -> void:
	_game_state = game_state
	_audio = audio
	_piece = piece.duplicate(true)
	_song = song.duplicate(true)
	_difficulty = difficulty
	_mode = "short" if mode == "short" else "full"


func _ready() -> void:
	if _game_state == null:
		_game_state = get_node_or_null("/root/GameState")
	if _audio == null:
		_audio = get_node_or_null("/root/AudioDirector")
	_pieces_catalog = _read_json_array(PIECES_PATH)
	_visual_rng.randomize()
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_stage()
	_build_hud()
	set_process(true)
	queue_redraw()


func get_view_id() -> String:
	return "fretboard"


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func start_run() -> bool:
	if _run_started:
		return true
	var song_id := str(_song.get("songId", ""))
	var path := BEATMAP_FORMAT % [song_id, _mode, _difficulty]
	if not FileAccess.file_exists(path):
		# Legacy single-master charts remain playable while they migrate.
		path = LEGACY_BEATMAP_FORMAT % [song_id, _difficulty]
	var parsed: Variant = _read_json(path)
	if not parsed is Dictionary:
		push_error("FretboardView: missing beatmap %s." % path)
		return false
	_beatmap = parsed
	_bpm = maxf(1.0, float(_beatmap.get("bpm", 96)))
	_loop_duration = maxf(1.0, float(_beatmap.get("loopDuration", 20.0)))
	if bool(_beatmap.get("fullSong", false)) or bool(_song.get("fullSong", false)):
		# Real-master song (full or short): one chart, natural stop at 100%.
		_run_duration = maxf(
			_loop_duration,
			float(_beatmap.get("duration", _song.get(
				_mode + "Duration", _song.get("duration", _loop_duration)
			)))
		)
	else:
		_run_duration = _loop_duration * 2.0
	_beat_period = 60.0 / _bpm
	_run_seed = 1 + int(Time.get_ticks_usec() % 1000000)
	_build_chart()
	_reset_run_state()
	_run_started = true
	if _stage != null:
		if _stage.has_method("set_bpm"):
			_stage.set_bpm(_bpm)
		if _stage.has_method("set_chart"):
			_stage.set_chart(_notes)
		if _stage.has_method("set_menu_mode"):
			_stage.set_menu_mode(false)
		if _stage.has_method("set_celebration"):
			_stage.set_celebration(-1)
	if _audio != null and _audio.has_method("start_song"):
		if not bool(_audio.start_song(song_id, _mode)):
			push_warning("FretboardView: AudioDirector.start_song failed.")
	# The clock and the music stay frozen behind the 3-2-1-ROCK gate so the
	# player can place both hands before the first gem reaches the receptors.
	_begin_countdown()
	_update_hud()
	queue_redraw()
	return true


func is_run_active() -> bool:
	return _run_started and not _finished


## True while the chart accepts hits (not paused and past the countdown).
func is_playable() -> bool:
	return is_run_active() and not _paused and not _countdown_active


func is_paused() -> bool:
	return _paused


func is_countdown_active() -> bool:
	return _countdown_active


func get_countdown_remaining() -> float:
	return _countdown_remaining


## Current big overlay glyph: "3", "2", "1", "¡ROCK!" or "".
func get_countdown_text() -> String:
	if _countdown_active:
		if _countdown_remaining > 1.8:
			return "3"
		if _countdown_remaining > 1.2:
			return "2"
		if _countdown_remaining > 0.6:
			return "1"
		return "¡ROCK!"
	if _rock_flash > 0.0:
		return "¡ROCK!"
	return ""


func is_pause_menu_visible() -> bool:
	return _pause_overlay != null and _pause_overlay.visible


func get_sustain_score() -> int:
	return _sustain_score


func get_sustain_ticks() -> int:
	return _sustain_ticks


func get_sustain_notes() -> int:
	return _sustain_notes


func get_early_release_count() -> int:
	return _early_releases


func get_run_time() -> float:
	return _run_time


func get_score() -> int:
	return _score


func get_combo() -> int:
	return _combo


func get_max_combo() -> int:
	return _max_combo


func get_crowd() -> float:
	return _crowd


func get_survival_time() -> float:
	return _run_time


func get_song_id() -> String:
	return str(_song.get("songId", ""))


func get_song_title() -> String:
	return str(_song.get("title", get_song_id()))


func get_difficulty() -> String:
	return _difficulty


## Duration master of this run: "full" (up to 300 s) or "short" (65 s).
func get_mode() -> String:
	return _mode


func get_run_duration() -> float:
	return _run_duration


func get_progress_ratio() -> float:
	if _run_duration <= 0.0:
		return 0.0
	return clampf(_run_time / _run_duration, 0.0, 1.0)


func get_total_notes() -> int:
	return _notes.size()


func get_section() -> String:
	return _current_section


func get_max_section() -> String:
	return SECTION_NAMES[clampi(_max_section_rank, 0, SECTION_NAMES.size() - 1)]


func get_counts() -> Dictionary:
	return {
		"perfect": _perfect,
		"good": _good,
		"miss": _miss,
		"maxCombo": _max_combo,
		"chords": _chords,
	}


func get_beatmap() -> Dictionary:
	return _beatmap


func get_audio() -> Node:
	return _audio


func get_stage() -> Node3D:
	return _stage


func get_stage_viewport() -> SubViewport:
	return _stage_viewport


func get_live_star_nodes() -> Array:
	return _live_stars


func get_pad_center(lane: int) -> float:
	if lane < 0 or lane >= _pad_centers.size():
		return 0.0
	return float(_pad_centers[lane])


func get_overdrive_energy() -> float:
	return _overdrive_energy


func get_overdrive_ratio() -> float:
	return clampf(_overdrive_energy / OVERDRIVE_MAX, 0.0, 1.0)


func is_overdrive_ready() -> bool:
	return _overdrive_energy >= OVERDRIVE_MAX - 0.001 and not _overdrive_active


func is_overdrive_active() -> bool:
	return _overdrive_active


func get_multiplier() -> int:
	return OVERDRIVE_MULTIPLIER if _overdrive_active else _combo_multiplier_int()


func get_live_stars() -> int:
	var stars := 0
	if _game_state != null and _game_state.has_method("compute_stars"):
		stars = int(_game_state.compute_stars(
			_score, get_song_id(), _difficulty, _mode
		))
	else:
		var thresholds := _star_thresholds()
		for index in range(thresholds.size()):
			if float(_score) >= float(thresholds[index]):
				stars = index + 1
	stars = clampi(stars, 0, 3)
	if stars >= 3:
		var hits := _perfect + _good
		var total_judged := hits + _miss
		if total_judged > 0 and (float(hits) / float(total_judged)) < THREE_STAR_MIN_ACCURACY:
			stars = 2
	return stars


## Fills the Overdrive meter. Public for UI/tests; hits add small amounts.
func add_overdrive_energy(amount: float) -> void:
	if _overdrive_active:
		return
	var was_ready := is_overdrive_ready()
	_overdrive_energy = clampf(_overdrive_energy + amount, 0.0, OVERDRIVE_MAX)
	if not was_ready and is_overdrive_ready():
		_overdrive_ready_misses = 0
	_update_hud()
	queue_redraw()


func fill_overdrive_for_test() -> void:
	add_overdrive_energy(OVERDRIVE_MAX)


## Activates Overdrive if the meter is full. Returns true on activation.
func activate_overdrive() -> bool:
	if _overdrive_active or _overdrive_energy < OVERDRIVE_MAX - 0.001:
		return false
	_overdrive_active = true
	_overdrive_timer = OVERDRIVE_SECONDS
	_overdrive_thunder_timer = 1.65
	_overdrive_energy = OVERDRIVE_MAX
	_overdrive_bonus_coins += 250
	_crowd = clampf(_crowd + 15.0, 0.0, 100.0)
	_trigger_shake(14.0)
	_spawn_banner("¡OVERDRIVE x8! +250 COINS")
	if _stage != null and _stage.has_method("set_overdrive"):
		_stage.set_overdrive(true)
	if _stage != null and _stage.has_method("trigger_sky_lightning"):
		_stage.trigger_sky_lightning(true)
	if _audio != null and _audio.has_method("set_overdrive"):
		_audio.set_overdrive(true)
	if _audio != null and _audio.has_method("play_thunder_sfx"):
		_audio.play_thunder_sfx(true)
	_update_hud()
	queue_redraw()
	return true


# ---------------------------------------------------------------------------
# Judgement entry points
# ---------------------------------------------------------------------------

func press_lane(lane: int) -> void:
	if not is_playable() or lane < 0 or lane >= LANE_COUNT:
		return
	if bool(_held_lanes[lane]):
		return
	_held_lanes[lane] = true
	var index := _find_hit_candidate(lane, _good_window())
	if index < 0:
		_register_empty_press(lane)
		return
	var delta := absf(float(_notes[index]["time"]) - _run_time)
	var judgment := "PERFECT" if delta <= _perfect_window() else "GOOD"
	_apply_hit(index, judgment)


func release_lane(lane: int) -> void:
	if lane < 0 or lane >= LANE_COUNT:
		return
	_held_lanes[lane] = false
	var note: Variant = _active_sustains[lane]
	if note == null:
		if _stage != null and _stage.has_method("set_sustain_lane"):
			_stage.set_sustain_lane(lane, false)
		return
	var end_time := float(note["time"]) + float(note["duration"])
	if _run_time < end_time - 0.06:
		# Released early: the tail extinguishes and stops paying ticks, but the
		# run is not punished with a MISS (Guitar Flash held-note rule).
		_active_sustains[lane] = null
		_sustain_timers[lane] = 0.0
		_early_releases += 1
		_spawn_floating_text("SUSTAIN OFF", lane, ThemeFactoryScript.MUTED)
	else:
		var bonus := SUSTAIN_COMPLETE_BONUS * get_multiplier()
		_score += bonus
		_sustain_score += bonus
		_active_sustains[lane] = null
		_sustain_timers[lane] = 0.0
		if _audio != null and _audio.has_method("set_instrument_active"):
			_audio.set_instrument_active(true)
	_update_hud()
	queue_redraw()


## Test/debug helper: hits the nearest unjudged note in `lane` with a forced
## judgment, ignoring timing so tests can exercise every score branch.
func simulate_hit(lane: int, judgment: String = "PERFECT") -> Dictionary:
	if not is_playable():
		return {"ok": false, "reason": "not_running"}
	var index := _find_nearest_note(lane, false)
	if index < 0:
		return {"ok": false, "reason": "no_note"}
	var forced := judgment.to_upper()
	if forced != "PERFECT" and forced != "GOOD":
		forced = "PERFECT"
	_held_lanes[lane] = float(_notes[index].get("duration", 0.0)) >= SUSTAIN_MIN_SECONDS
	return _apply_hit(index, forced)


## Hits two notes that share the same timestamp (a real double chord).
func simulate_chord(lane_a: int, lane_b: int) -> Dictionary:
	if not is_playable():
		return {"ok": false, "reason": "not_running"}
	if lane_a == lane_b:
		return {"ok": false, "reason": "same_lane"}
	var pair: Variant = _find_chord_pair(lane_a, lane_b)
	if not pair is Array:
		return {"ok": false, "reason": "no_chord"}
	_held_lanes[lane_a] = true
	_held_lanes[lane_b] = true
	var first: Dictionary = _apply_hit(int(pair[0]), "PERFECT")
	var second: Dictionary = _apply_hit(int(pair[1]), "PERFECT")
	return {
		"ok": bool(first.get("ok", false)) and bool(second.get("ok", false)),
		"chord": true,
		"lanes": [lane_a, lane_b],
		"score": _score,
		"combo": _combo,
		"chords": _chords,
	}


## Hits the nearest sustain note and holds it for `seconds`.
func simulate_sustain(lane: int, seconds: float = 1.1) -> Dictionary:
	if not is_playable():
		return {"ok": false, "reason": "not_running"}
	var index := _find_nearest_note(lane, true)
	if index < 0:
		return {"ok": false, "reason": "no_sustain"}
	var note: Dictionary = _notes[index]
	_held_lanes[lane] = true
	var hit := _apply_hit(index, "PERFECT")
	var hold := maxf(0.05, seconds)
	advance_time_for_test(hold)
	if _active_sustains[lane] != null:
		var end_time := float(note["time"]) + float(note["duration"])
		advance_time_for_test(maxf(0.0, end_time - _run_time) + 0.06)
	release_lane(lane)
	hit["sustain"] = true
	hit["duration"] = float(note["duration"])
	hit["sustainTicks"] = _sustain_ticks
	return hit


## Presses the nearest sustain, holds it `seconds` and releases before the
## tail ends. Used to verify that releasing extinguishes the FX and stops the
## +tick score.
func simulate_early_release(lane: int, seconds: float = 0.35) -> Dictionary:
	if not is_playable():
		return {"ok": false, "reason": "not_running"}
	var index := _find_nearest_note(lane, true)
	if index < 0:
		return {"ok": false, "reason": "no_sustain"}
	var note: Dictionary = _notes[index]
	_held_lanes[lane] = true
	var hit := _apply_hit(index, "PERFECT")
	var ticks_before := _sustain_ticks
	var score_before := _score
	advance_time_for_test(maxf(0.05, seconds))
	release_lane(lane)
	hit["sustain"] = true
	hit["earlyRelease"] = true
	hit["ticksGained"] = _sustain_ticks - ticks_before
	hit["scoreGained"] = _score - score_before
	hit["earlyReleases"] = _early_releases
	hit["sustain"] = true
	hit["duration"] = float(note["duration"])
	return hit


## Test/debug helper: forces a miss without looking for a note.
func simulate_empty_press(lane: int) -> Dictionary:
	if not is_playable():
		return {"ok": false, "reason": "not_running"}
	_held_lanes[lane] = true
	_register_empty_press(lane)
	_held_lanes[lane] = false
	return {"ok": true, "miss": true, "lane": lane, "crowd": _crowd}


## Advances the clock without punishing skipped notes. Used by tests to reach
## the end of a song instantly; real gameplay always uses _process(). Any
## pending countdown time is consumed first so callers cannot skip the gate.
func advance_time_for_test(seconds: float) -> float:
	if not is_run_active() or _paused:
		return _run_time
	_manual_clock = true
	var remaining := maxf(0.0, seconds)
	if _countdown_active:
		var consumed := minf(remaining, _countdown_remaining)
		advance_countdown_for_test(consumed)
		remaining -= consumed
	if remaining <= 0.0:
		return _run_time
	var previous := _run_time
	_run_time += remaining
	_tick_sustains(previous, _run_time)
	_tick_overdrive(remaining)
	_mark_notes_passed(_run_time)
	_update_section()
	_update_hud()
	queue_redraw()
	if _run_time >= _run_duration:
		finish_run("complete")
	return _run_time


## Drives the 3-2-1-ROCK overlay deterministically in headless tests.
func advance_countdown_for_test(seconds: float) -> float:
	if not _countdown_active:
		_rock_flash = maxf(0.0, _rock_flash - maxf(0.0, seconds))
		return _countdown_remaining
	_countdown_remaining = maxf(0.0, _countdown_remaining - maxf(0.0, seconds))
	_update_countdown_label()
	if _countdown_remaining <= 0.0:
		_finish_countdown()
	return _countdown_remaining


## Skips the gate entirely (headless tests and instant replays).
func skip_countdown_for_test() -> void:
	if _countdown_active:
		_countdown_remaining = 0.0
		_finish_countdown()


## P / Escape / pause button: opens the holographic pause menu.
func pause_game() -> bool:
	if not is_run_active() or _paused:
		return false
	_paused = true
	_countdown_active = false
	for lane in range(LANE_COUNT):
		_held_lanes[lane] = false
		_active_sustains[lane] = null
		_sustain_timers[lane] = 0.0
		if _stage != null and _stage.has_method("set_sustain_lane"):
			_stage.set_sustain_lane(lane, false)
	if _audio != null and _audio.has_method("pause_song"):
		_audio.pause_song()
	_show_pause_menu(true)
	_update_hud()
	queue_redraw()
	return true


## CONTINUAR: hides the menu and replays the 3-2-1-ROCK gate before notes move.
func resume_game() -> bool:
	if not _paused:
		return false
	_paused = false
	_show_pause_menu(false)
	_begin_countdown()
	_update_hud()
	queue_redraw()
	return true


## Back-to-setlist shortcut used by the pause menu.
func press_exit() -> void:
	if _paused:
		_paused = false
		_show_pause_menu(false)
	if _audio != null and _audio.has_method("stop_all"):
		_audio.stop_all()
	setlist_requested.emit()


## Restart shortcut used by the pause menu.
func press_restart() -> void:
	if _paused:
		_paused = false
		_show_pause_menu(false)
	if _audio != null and _audio.has_method("stop_all"):
		_audio.stop_all()
	restart_requested.emit()


func press_continue() -> void:
	resume_game()


## Discreet HUD button: toggles pause / resume instead of ending the run.
func press_pause() -> void:
	if _paused:
		resume_game()
	else:
		pause_game()


func _begin_countdown() -> void:
	_countdown_active = true
	_countdown_remaining = COUNTDOWN_SECONDS
	_rock_flash = 0.0
	if _audio != null and _audio.has_method("pause_song"):
		_audio.pause_song()
	_update_countdown_label()


func _finish_countdown() -> void:
	_countdown_active = false
	_countdown_remaining = 0.0
	_rock_flash = ROCK_FLASH_SECONDS
	if _audio != null and _audio.has_method("resume_song"):
		_audio.resume_song()
	_update_countdown_label()


func _update_countdown_label() -> void:
	if _countdown_label == null:
		return
	var text := get_countdown_text()
	# Only rebuild the tween when the glyph actually changes (3 -> 2 -> 1 ...).
	if _countdown_label.text == text \
			and _countdown_label.visible == not text.is_empty():
		return
	_countdown_label.text = text
	_countdown_label.visible = not text.is_empty()
	if not text.is_empty() and _countdown_tween != null and _countdown_tween.is_valid():
		_countdown_tween.kill()
	if not text.is_empty():
		_countdown_label.scale = Vector2(1.55, 1.55)
		_countdown_label.modulate.a = 1.0
		_countdown_tween = create_tween()
		_countdown_tween.set_parallel(true)
		_countdown_tween.tween_property(_countdown_label, "scale", Vector2.ONE, 0.22) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_countdown_tween.tween_property(_countdown_label, "modulate:a", 0.35, 0.22)


func _show_pause_menu(visible: bool) -> void:
	if _pause_overlay != null and is_instance_valid(_pause_overlay):
		_pause_overlay.visible = visible


func finish_run(reason: String = "finished") -> void:
	if _finished:
		return
	_finished = true
	_run_started = false
	_paused = false
	_countdown_active = false
	_overdrive_active = false
	_show_pause_menu(false)
	if _stage != null and _stage.has_method("set_overdrive"):
		_stage.set_overdrive(false)
	if _audio != null and _audio.has_method("stop_all"):
		_audio.stop_all()

	var stars := get_live_stars()
	var run_result: Dictionary = {}
	if _game_state != null and _game_state.has_method("record_song_result"):
		run_result = _game_state.record_song_result(
			get_song_id(), _difficulty, _score, stars, _mode,
			_overdrive_bonus_coins + _overdrive_extra_coins,
			_overdrive_extra_xp
		)
		stars = int(run_result.get("stars", stars))

	var result := {
		"reason": reason,
		"score": _score,
		"survivalTime": _run_time,
		"duration": _run_duration,
		"section": _current_section,
		"maxSection": SECTION_NAMES[_max_section_rank],
		"perfect": _perfect,
		"good": _good,
		"miss": _miss,
		"maxCombo": _max_combo,
		"chords": _chords,
		"crowd": _crowd,
		"sustainBonus": _sustain_score,
		"sustainTicks": _sustain_ticks,
		"sustainNotes": _sustain_notes,
		"earlyReleases": _early_releases,
		"stars": stars,
		"songId": get_song_id(),
		"songTitle": get_song_title(),
		"difficulty": _difficulty,
		"mode": _mode,
		"xpGained": int(run_result.get("xpGained", 0)),
		"coinsGained": int(run_result.get("coinsGained", 0)),
		"overdriveBonusCoins": _overdrive_bonus_coins,
		"level": int(run_result.get(
			"level", _game_state.level if _game_state != null else 1
		)),
		"leveledUp": bool(run_result.get("leveledUp", false)),
		"newPieces": run_result.get("newPieces", []),
		"newCoupons": run_result.get("newCoupons", []),
		"pieceId": str(_piece.get("id", "")),
		"pieceName": str(_piece.get("name", "")),
		"seed": _run_seed,
		"productSlug": str(_piece.get("productSlug", "")),
		"totalScore": int(run_result.get(
			"totalScore", _game_state.total_score if _game_state != null else _score
		)),
	}
	finished.emit(result)


# ---------------------------------------------------------------------------
# Chart
# ---------------------------------------------------------------------------

func _build_chart() -> void:
	_notes.clear()
	var base_notes: Variant = _beatmap.get("notes", [])
	if not base_notes is Array:
		return
	var full_song := bool(_beatmap.get("fullSong", false))
	var cycle_count := 1 if full_song else mini(
		MAX_CYCLES, int(ceil(_run_duration / _loop_duration)) + 1
	)
	for cycle in range(cycle_count):
		var offset := float(cycle) * _loop_duration
		for item: Variant in base_notes:
			if not item is Dictionary:
				continue
			var note: Dictionary = item
			var note_time := offset + float(note.get("time", 0.0))
			if note_time > _run_duration - 0.05:
				continue
			_notes.append({
				"time": note_time,
				"lane": clampi(int(note.get("lane", 0)), 0, LANE_COUNT - 1),
				"duration": maxf(0.0, float(note.get("duration", 0.0))),
				"judged": false,
				"hit": false,
				"cycle": cycle,
			})
	_notes.sort_custom(func(a, b): return float(a["time"]) < float(b["time"]))


func _reset_run_state() -> void:
	_run_time = 0.0
	_finished = false
	_paused = false
	_countdown_active = false
	_countdown_remaining = 0.0
	_rock_flash = 0.0
	_score = 0
	_combo = 0
	_max_combo = 0
	_perfect = 0
	_good = 0
	_miss = 0
	_miss_streak = 0
	_chords = 0
	_crowd = 50.0
	_overdrive_energy = 0.0
	_overdrive_ready_misses = 0
	_overdrive_active = false
	_overdrive_timer = 0.0
	_overdrive_thunder_timer = 0.0
	_ending_delay = -1.0
	_overdrive_bonus_coins = 0
	_overdrive_extra_coins = 0
	_overdrive_extra_xp = 0
	_current_section = "VERSO"
	_max_section_rank = 0
	_held_lanes = [false, false, false, false]
	_active_sustains = [null, null, null, null]
	_pointer_lanes.clear()
	_floating_texts.clear()
	_hit_flash = [0.0, 0.0, 0.0, 0.0]
	_shake_strength = 0.0
	_shake_time = 0.0
	_sustain_timers = [0.0, 0.0, 0.0, 0.0]
	_sustain_score = 0
	_sustain_ticks = 0
	_sustain_notes = 0
	_early_releases = 0


# ---------------------------------------------------------------------------
# Judgement and scoring
# ---------------------------------------------------------------------------

func _perfect_window() -> float:
	if _game_state != null:
		return float(_game_state.get_hit_window_ms(str(_piece.get("id", "")))["perfect_ms"]) / 1000.0
	return 0.065


func _good_window() -> float:
	if _game_state != null:
		return float(_game_state.get_hit_window_ms(str(_piece.get("id", "")))["good_ms"]) / 1000.0
	return 0.135


func _precision_damage() -> float:
	if _game_state != null:
		return float(_game_state.get_precision_damage_multiplier(str(_piece.get("id", ""))))
	return 1.0


func _combo_multiplier_int() -> int:
	if _combo >= 50:
		return 4
	if _combo >= 25:
		return 3
	if _combo >= 10:
		return 2
	return 1


func _score_multiplier() -> float:
	var style := 1.0
	if _game_state != null:
		style = float(_game_state.get_style_multiplier(str(_piece.get("id", ""))))
	var song_mult := float(_song.get("scoreMultiplier", 1.0))
	return style * song_mult * float(get_multiplier())


func _apply_hit(index: int, judgment: String) -> Dictionary:
	if index < 0 or index >= _notes.size():
		return {"ok": false, "reason": "bad_note"}
	var note: Dictionary = _notes[index]
	if bool(note.get("judged", false)):
		return {"ok": false, "reason": "already_judged"}
	note["judged"] = true
	note["hit"] = true
	var lane := int(note.get("lane", 0))

	var chord_partner := _count_judged_chord_partner(note)
	var score_before := _score
	if judgment == "PERFECT":
		_perfect += 1
		var perfect_bonus := 1.0
		if _game_state != null:
			perfect_bonus = float(_game_state.get_perfect_bonus(str(_piece.get("id", ""))))
		_score += int(round(BASE_NOTE_SCORE * perfect_bonus * _score_multiplier()))
		_crowd = minf(100.0, _crowd + CROWD_PERFECT)
	else:
		_good += 1
		_score += int(round(BASE_NOTE_SCORE * 0.6 * _score_multiplier()))
		_crowd = minf(100.0, _crowd + CROWD_GOOD)

	if chord_partner > 0:
		_chords += 1
		_score += int(round(CHORD_BONUS * _score_multiplier()))
		_spawn_floating_text("CHORD x2!", lane, ThemeFactoryScript.OVERDRIVE_CYAN)
		_trigger_shake(7.0)
		_spawn_hit_effects(lane, "CHORD")

	if _overdrive_active:
		var hit_score := maxi(0, _score - score_before)
		_overdrive_extra_coins += maxi(1, int(round(float(hit_score) / 300.0)))
		_overdrive_extra_xp += maxi(1, int(round(float(hit_score) / 10.0)))

	_miss_streak = 0
	_combo += 1
	_max_combo = maxi(_max_combo, _combo)
	if _combo > 0 and _combo % 50 == 0:
		if _audio != null and _audio.has_method("play_thunder_sfx"):
			_audio.play_thunder_sfx(false)
		if _stage != null and _stage.has_method("trigger_sky_lightning"):
			_stage.trigger_sky_lightning(false)
		_spawn_floating_text("¡TRUENO %d!" % _combo, lane, ThemeFactoryScript.OVERDRIVE_GOLD)
	_hit_flash[lane] = 1.0
	_spawn_hit_effects(lane, judgment)
	if not _overdrive_active:
		_overdrive_energy = minf(
			OVERDRIVE_MAX,
			_overdrive_energy + OVERDRIVE_MAX / OVERDRIVE_HITS_TO_FILL
		)
	if _audio != null and _audio.has_method("set_instrument_active"):
		_audio.set_instrument_active(true)

	var duration := float(note.get("duration", 0.0))
	if duration >= SUSTAIN_MIN_SECONDS:
		_active_sustains[lane] = note
		_sustain_timers[lane] = 0.0
		_sustain_notes += 1

	_update_hud()
	queue_redraw()
	return {
		"ok": true,
		"judgment": judgment,
		"lane": lane,
		"score": _score,
		"combo": _combo,
		"crowd": _crowd,
		"chord": chord_partner > 0,
		"overdrive": _overdrive_energy,
	}


## Returns 1 when this note belongs to a chord whose other lane was already
## hit at the same timestamp, else 0.
func _count_judged_chord_partner(note: Dictionary) -> int:
	var time_value := float(note.get("time", 0.0))
	var lane := int(note.get("lane", 0))
	for other: Variant in _notes:
		if not other is Dictionary:
			continue
		var candidate: Dictionary = other
		if is_same(candidate, note):
			continue
		if int(candidate.get("lane", -1)) == lane:
			continue
		if absf(float(candidate.get("time", 0.0)) - time_value) > 0.055:
			continue
		if bool(candidate.get("judged", false)) and bool(candidate.get("hit", false)):
			return 1
	return 0


func _apply_overdrive_miss_penalty() -> void:
	if _overdrive_active:
		return
	if is_overdrive_ready():
		_overdrive_ready_misses += 1
		if _overdrive_ready_misses < OVERDRIVE_READY_MISS_GRACE:
			return
		_overdrive_ready_misses = 0
	_overdrive_energy = maxf(0.0, _overdrive_energy - OVERDRIVE_MISS_PENALTY)


func _miss_streak_drain(base_drain: float) -> float:
	_miss_streak += 1
	var streak_mult := 1.0 + minf(float(_miss_streak - 1) * 0.25, 1.50)
	return base_drain * streak_mult * _precision_damage()


func _register_empty_press(lane: int) -> void:
	_miss += 1
	_combo = 0
	_crowd = maxf(0.0, _crowd - _miss_streak_drain(EMPTY_DRAIN))
	_apply_overdrive_miss_penalty()
	_hit_flash[lane] = 0.6
	_spawn_floating_text("MISS", lane, ThemeFactoryScript.DANGER)
	if _stage != null and _stage.has_method("trigger_miss"):
		_stage.trigger_miss(lane)
	if _audio != null and _audio.has_method("play_miss_sfx"):
		_audio.play_miss_sfx()
	if _audio != null and _audio.has_method("set_instrument_active"):
		_audio.set_instrument_active(false)
	_update_hud()
	queue_redraw()
	if _crowd <= 0.0:
		finish_run("crowd")


func _register_miss(lane: int, text: String) -> void:
	_miss += 1
	_combo = 0
	_crowd = maxf(0.0, _crowd - _miss_streak_drain(MISS_DRAIN))
	_apply_overdrive_miss_penalty()
	_hit_flash[lane] = 0.6
	_spawn_floating_text(text, lane, ThemeFactoryScript.DANGER)
	if _stage != null and _stage.has_method("trigger_miss"):
		_stage.trigger_miss(lane)
	if _audio != null and _audio.has_method("play_miss_sfx"):
		_audio.play_miss_sfx()
	if _audio != null and _audio.has_method("set_instrument_active"):
		_audio.set_instrument_active(false)
	_update_hud()
	queue_redraw()
	if _crowd <= 0.0:
		finish_run("crowd")


func _register_tail_miss(lane: int) -> void:
	_miss += 1
	_combo = 0
	_crowd = maxf(0.0, _crowd - TAIL_DRAIN * _precision_damage())
	_hit_flash[lane] = 0.6
	_spawn_floating_text("MISS", lane, ThemeFactoryScript.DANGER)
	if _stage != null and _stage.has_method("trigger_miss"):
		_stage.trigger_miss(lane)
	if _audio != null and _audio.has_method("play_miss_sfx"):
		_audio.play_miss_sfx()
	if _audio != null and _audio.has_method("set_instrument_active"):
		_audio.set_instrument_active(false)
	_update_hud()
	queue_redraw()
	if _crowd <= 0.0:
		finish_run("crowd")


func _find_hit_candidate(lane: int, window: float) -> int:
	var best := -1
	var best_delta := INF
	for i in range(_notes.size()):
		var note: Dictionary = _notes[i]
		if bool(note.get("judged", false)) or int(note.get("lane", -1)) != lane:
			continue
		var delta := absf(float(note.get("time", 0.0)) - _run_time)
		if delta <= window and delta < best_delta:
			best = i
			best_delta = delta
	return best


func _find_nearest_note(lane: int, sustain_only: bool) -> int:
	var best := -1
	var best_delta := INF
	for i in range(_notes.size()):
		var note: Dictionary = _notes[i]
		if bool(note.get("judged", false)) or int(note.get("lane", -1)) != lane:
			continue
		if sustain_only and float(note.get("duration", 0.0)) < SUSTAIN_MIN_SECONDS:
			continue
		var delta := absf(float(note.get("time", 0.0)) - _run_time)
		if delta < best_delta:
			best = i
			best_delta = delta
	return best


func _find_chord_pair(lane_a: int, lane_b: int) -> Variant:
	var best_a := -1
	var best_b := -1
	var best_delta := INF
	for i in range(_notes.size()):
		var first: Dictionary = _notes[i]
		if bool(first.get("judged", false)) or int(first.get("lane", -1)) != lane_a:
			continue
		for j in range(_notes.size()):
			if i == j:
				continue
			var second: Dictionary = _notes[j]
			if bool(second.get("judged", false)) or int(second.get("lane", -1)) != lane_b:
				continue
			var delta := absf(
				float(first.get("time", 0.0)) - float(second.get("time", 0.0))
			)
			if delta <= 0.06 and delta < best_delta:
				best_delta = delta
				best_a = i
				best_b = j
	return [best_a, best_b] if best_a >= 0 and best_b >= 0 else null


# ---------------------------------------------------------------------------
# Clock, sustains, misses and Overdrive
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_update_floating_texts(delta)
	_animate_instrument(delta)
	_update_shake(delta)
	_update_pad_centers()
	_update_spectrum()
	_update_stage(delta)
	if _rock_flash > 0.0:
		_rock_flash = maxf(0.0, _rock_flash - delta)
		if _rock_flash <= 0.0:
			_update_countdown_label()
	if not _run_started or _finished:
		queue_redraw()
		return
	if _paused:
		queue_redraw()
		return
	if _countdown_active:
		_countdown_remaining = maxf(0.0, _countdown_remaining - delta)
		_update_countdown_label()
		queue_redraw()
		if _countdown_remaining <= 0.0:
			_finish_countdown()
		return

	if _ending_delay >= 0.0:
		_ending_delay -= delta
		_update_hud()
		queue_redraw()
		if _ending_delay <= 0.0:
			_ending_delay = -1.0
			finish_run("complete")
		return

	var previous := _run_time
	if not _manual_clock and _audio != null and _audio.has_method("get_song_time") \
			and _audio.has_method("is_track_running") and bool(_audio.is_track_running()):
		var audio_time := float(_audio.get_song_time())
		# Follow the audible master so the chart and the music never drift.
		_run_time = clampf(audio_time, 0.0, _run_duration)
	else:
		_run_time += delta
	_tick_sustains(previous, _run_time)
	_tick_overdrive(delta)
	_auto_miss(_run_time)
	if _finished:
		queue_redraw()
		return
	_update_section()
	_update_hud()
	queue_redraw()
	if _run_time >= _run_duration:
		if _manual_clock:
			finish_run("complete")
		else:
			_ending_delay = END_DELAY_SECONDS
			_spawn_banner("¡CANCIÓN COMPLETADA!")


func _tick_overdrive(delta: float) -> void:
	if not _overdrive_active:
		return
	_overdrive_timer = maxf(0.0, _overdrive_timer - delta)
	_overdrive_thunder_timer -= delta
	if _overdrive_thunder_timer <= 0.0 and _overdrive_timer > 0.4:
		_overdrive_thunder_timer = 1.85
		if _stage != null and _stage.has_method("trigger_sky_lightning"):
			_stage.trigger_sky_lightning(true)
	_overdrive_energy = OVERDRIVE_MAX * (_overdrive_timer / OVERDRIVE_SECONDS)
	if _overdrive_timer <= 0.0:
		_overdrive_active = false
		_overdrive_energy = 0.0
		if _stage != null and _stage.has_method("set_overdrive"):
			_stage.set_overdrive(false)
		if _audio != null and _audio.has_method("set_overdrive"):
			_audio.set_overdrive(false)
		_spawn_banner("OVERDRIVE OFF")
		_update_hud()


func _tick_sustains(from_time: float, to_time: float) -> void:
	for lane in range(LANE_COUNT):
		var note: Variant = _active_sustains[lane]
		if note == null:
			if _stage != null and _stage.has_method("set_sustain_lane"):
				_stage.set_sustain_lane(lane, false)
			continue
		var end_time := float(note["time"]) + float(note["duration"])
		var held := bool(_held_lanes[lane])
		if _stage != null and _stage.has_method("set_sustain_lane"):
			_stage.set_sustain_lane(lane, held and to_time <= end_time + 0.05)
		if held and from_time < end_time:
			var active_seconds := minf(to_time, end_time) - maxf(from_time,
				float(note.get("time", 0.0)))
			if active_seconds > 0.0:
				_sustain_timers[lane] = float(_sustain_timers[lane]) + active_seconds
				var ticks := int(floor(float(_sustain_timers[lane])
					/ SUSTAIN_TICK_SECONDS))
				if ticks > 0:
					_sustain_timers[lane] = float(_sustain_timers[lane]) \
						- float(ticks) * SUSTAIN_TICK_SECONDS
					var gained := int(round(
						SUSTAIN_TICK_SCORE * float(ticks) * _score_multiplier()
					))
					_score += gained
					_sustain_score += gained
					_sustain_ticks += ticks
				if _audio != null and _audio.has_method("set_instrument_active"):
					_audio.set_instrument_active(true)
		if to_time >= end_time - 0.001:
			var bonus := SUSTAIN_COMPLETE_BONUS * get_multiplier()
			_score += bonus
			_sustain_score += bonus
			_active_sustains[lane] = null
			_sustain_timers[lane] = 0.0
			if _stage != null and _stage.has_method("set_sustain_lane"):
				_stage.set_sustain_lane(lane, false)
			if _audio != null and _audio.has_method("set_instrument_active"):
				_audio.set_instrument_active(true)


func _auto_miss(now: float) -> void:
	var window := _good_window()
	for item: Variant in _notes:
		if _finished:
			return
		var note: Dictionary = item
		if bool(note.get("judged", false)):
			continue
		if float(note.get("time", 0.0)) + window >= now:
			continue
		if _active_sustains[int(note.get("lane", 0))] == note:
			continue
		note["judged"] = true
		_register_miss(int(note.get("lane", 0)), "MISS")


func _mark_notes_passed(now: float) -> void:
	var window := _good_window()
	for item: Variant in _notes:
		var note: Dictionary = item
		if bool(note.get("judged", false)):
			continue
		if float(note.get("time", 0.0)) + window < now:
			note["judged"] = true


func _update_section() -> void:
	var ratio := get_progress_ratio()
	var rank := 0
	if ratio >= 0.75:
		rank = 3
	elif ratio >= 0.50:
		rank = 2
	elif ratio >= 0.25:
		rank = 1
	_current_section = SECTION_NAMES[rank]
	if rank > _max_section_rank:
		_max_section_rank = rank


# ---------------------------------------------------------------------------
# Build — 3D stage + panoramic HUD
# ---------------------------------------------------------------------------

func _build_stage() -> void:
	_stage_viewport = SubViewport.new()
	_stage_viewport.name = "StageViewport"
	_stage_viewport.size = Vector2i(int(VIEW_WIDTH), int(VIEW_HEIGHT))
	_stage_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_stage_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_stage_viewport.scaling_3d_scale = 0.9

	_stage = Stage3DScene.instantiate() as Node3D
	if _stage == null:
		_stage = FretboardStage3DScript.new()
	_stage.name = "FretboardStage3D"
	if _stage.has_method("configure"):
		_stage.configure(_piece, _song, _difficulty)
	_stage_viewport.add_child(_stage)

	_stage_container = SubViewportContainer.new()
	_stage_container.name = "StageContainer"
	# Keep the render target at the authored 1280x720 resolution; the whole UI
	# is scaled by the project stretch mode.
	_stage_container.stretch = false
	_stage_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Draw the 3D world behind this Control's own vector HUD.
	_stage_container.show_behind_parent = true
	_stage_container.add_child(_stage_viewport)
	add_child(_stage_container)


func _build_hud() -> void:
	_title_label = _hud_label("", Vector2(24, 18), Vector2(276, 56), 17,
		ThemeFactoryScript.TEXT, HORIZONTAL_ALIGNMENT_LEFT)
	_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_crowd_label = _hud_label("CROWD METER", Vector2(30, 424), Vector2(260, 20), 12,
		ThemeFactoryScript.MUTED, HORIZONTAL_ALIGNMENT_LEFT)
	_score_label = _hud_label("0", Vector2(30, 486), Vector2(264, 50), 38,
		ThemeFactoryScript.GOLD, HORIZONTAL_ALIGNMENT_LEFT)
	_combo_label = _hud_label("COMBO 0 · x1", Vector2(30, 540), Vector2(264, 26), 18,
		ThemeFactoryScript.NEON_CYAN, HORIZONTAL_ALIGNMENT_LEFT)
	_stars_caption = _hud_label("ESTRELLAS", Vector2(30, 574), Vector2(120, 18), 11,
		ThemeFactoryScript.MUTED, HORIZONTAL_ALIGNMENT_LEFT)

	_section_label = _hud_label("VERSO", Vector2(1012, 14), Vector2(134, 28), 16,
		ThemeFactoryScript.GOLD, HORIZONTAL_ALIGNMENT_LEFT)
	_time_label = _hud_label("00:00 / 00:00", Vector2(1012, 640), Vector2(240, 22), 12,
		ThemeFactoryScript.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)

	_pause_button = ThemeFactoryScript.make_button("PAUSA (P)", "ghost")
	_pause_button.position = Vector2(1140, 14)
	_pause_button.size = Vector2(116, 30)
	_pause_button.custom_minimum_size = Vector2(116, 30)
	_pause_button.add_theme_font_size_override("font_size", 10)
	_pause_button.tooltip_text = "Pausa / continuar (P o Escape)"
	_pause_button.pressed.connect(_on_pause_pressed)
	add_child(_pause_button)

	_overdrive_button = ThemeFactoryScript.make_button("OVERDRIVE", "primary")
	_overdrive_button.position = Vector2(1014, 574)
	_overdrive_button.size = Vector2(240, 56)
	_overdrive_button.custom_minimum_size = Vector2(240, 56)
	_overdrive_button.add_theme_font_size_override("font_size", 15)
	_overdrive_button.tooltip_text = "Activa Overdrive / Star Power (Espacio)"
	_overdrive_button.pressed.connect(activate_overdrive)
	_overdrive_button.visible = false
	add_child(_overdrive_button)

	_banner = _hud_label("", Vector2(340, 84), Vector2(600, 54), 26,
		ThemeFactoryScript.GOLD, HORIZONTAL_ALIGNMENT_CENTER)
	_banner.add_theme_constant_override("outline_size", 6)
	_banner.add_theme_color_override("font_outline_color", ThemeFactoryScript.BG)
	_banner.visible = false

	_live_stars.clear()
	for index in range(3):
		var star := VectorStarScript.new(38.0, false)
		star.position = Vector2(30.0 + float(index) * 44.0, 596.0)
		star.size = Vector2(40, 40)
		add_child(star)
		_live_stars.append(star)

	_build_pause_overlay()
	_build_countdown_label()
	_update_hud()


func _build_pause_overlay() -> void:
	_pause_overlay = Control.new()
	_pause_overlay.name = "PauseOverlay"
	_pause_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_overlay.visible = false
	add_child(_pause_overlay)

	var dim := ColorRect.new()
	dim.color = Color(ThemeFactoryScript.BG, 0.72)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_overlay.add_child(dim)

	var card := PanelContainer.new()
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.anchor_top = 0.5
	card.anchor_bottom = 0.5
	card.offset_left = -260.0
	card.offset_right = 260.0
	card.offset_top = -200.0
	card.offset_bottom = 200.0
	card.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.CARD, 0.94), ThemeFactoryScript.NEON_CYAN,
			3, 22, 22
		)
	)
	_pause_overlay.add_child(card)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	card.add_child(box)

	var title := ThemeFactoryScript.make_label("PAUSA", 40, ThemeFactoryScript.NEON_CYAN)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_constant_override("outline_size", 8)
	title.add_theme_color_override("font_outline_color", Color(ThemeFactoryScript.BG, 0.9))
	box.add_child(title)

	var hint := ThemeFactoryScript.make_label(
		"Reloj y música congelados · P o Escape para volver", 11,
		ThemeFactoryScript.MUTED
	)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)

	var keys := ThemeFactoryScript.make_label("A   S   J   K", 22,
		ThemeFactoryScript.GOLD)
	keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(keys)

	_pause_continue_button = ThemeFactoryScript.make_button("CONTINUAR (P)", "primary")
	_pause_continue_button.add_theme_font_size_override("font_size", 18)
	_pause_continue_button.custom_minimum_size = Vector2(0, 54)
	_pause_continue_button.pressed.connect(press_continue)
	box.add_child(_pause_continue_button)

	var restart := ThemeFactoryScript.make_button("REINICIAR", "secondary")
	restart.add_theme_font_size_override("font_size", 15)
	restart.custom_minimum_size = Vector2(0, 46)
	restart.pressed.connect(press_restart)
	box.add_child(restart)

	var glow_btn := ThemeFactoryScript.make_button(_glow_button_text(), "secondary")
	glow_btn.add_theme_font_size_override("font_size", 14)
	glow_btn.custom_minimum_size = Vector2(0, 44)
	glow_btn.pressed.connect(func() -> void:
		var next := not (_game_state != null and _game_state.has_method("is_ultra_neon_glow") and bool(_game_state.is_ultra_neon_glow()))
		if _game_state != null and _game_state.has_method("set_ultra_neon_glow"):
			_game_state.set_ultra_neon_glow(next)
		if _stage != null and _stage.has_method("set_ultra_glow"):
			_stage.set_ultra_glow(next)
		glow_btn.text = _glow_button_text()
	)
	box.add_child(glow_btn)

	var exit_button := ThemeFactoryScript.make_button("SALIR AL SETLIST", "ghost")
	exit_button.add_theme_font_size_override("font_size", 15)
	exit_button.custom_minimum_size = Vector2(0, 46)
	exit_button.pressed.connect(press_exit)
	box.add_child(exit_button)


func _build_countdown_label() -> void:
	_countdown_label = ThemeFactoryScript.make_label("", 132, ThemeFactoryScript.GOLD)
	_countdown_label.name = "CountdownLabel"
	_countdown_label.anchor_left = 0.0
	_countdown_label.anchor_right = 1.0
	_countdown_label.anchor_top = 0.30
	_countdown_label.anchor_bottom = 0.70
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_countdown_label.pivot_offset = Vector2(640.0, 180.0)
	_countdown_label.add_theme_constant_override("outline_size", 18)
	_countdown_label.add_theme_color_override(
		"font_outline_color", Color(ThemeFactoryScript.BG, 0.95)
	)
	_countdown_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_countdown_label.visible = false
	add_child(_countdown_label)


func _hud_label(
	text: String,
	position_value: Vector2,
	size_value: Vector2,
	font_size: int,
	color: Color,
	alignment: int
) -> Label:
	var label := ThemeFactoryScript.make_label(text, font_size, color)
	label.position = position_value
	label.size = size_value
	label.horizontal_alignment = alignment
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	add_child(label)
	return label


func _update_hud() -> void:
	if _score_label == null:
		return
	var genre := str(_song.get("genreTag", ""))
	var artist := str(_song.get("artist", ""))
	_title_label.text = "%s\n%s%s · %s" % [
		get_song_title(),
		(artist + " · ") if not artist.is_empty() else "",
		genre if not genre.is_empty() else "ROCK",
		_difficulty.to_upper(),
	]
	_score_label.text = "%d" % _score
	_combo_label.text = "COMBO %d · x%d" % [_combo, get_multiplier()]
	_crowd_label.text = "CROWD METER · %d%%" % int(round(_crowd))
	_section_label.text = _current_section
	_time_label.text = "%s / %s" % [
		_format_time(_run_time), _format_time(_run_duration),
	]
	var stars := get_live_stars()
	for index in range(_live_stars.size()):
		_live_stars[index].set_filled(index < stars)
	if _overdrive_button != null:
		var visible := is_overdrive_ready() or _overdrive_active
		_overdrive_button.visible = visible
		if _overdrive_active:
			_overdrive_button.text = "OVERDRIVE x8 · %.1fs" % _overdrive_timer
			_overdrive_button.disabled = true
		elif is_overdrive_ready():
			_overdrive_button.text = "OVERDRIVE · ESPACIO"
			_overdrive_button.disabled = false


func _format_time(seconds: float) -> String:
	var total := maxi(0, int(seconds))
	return "%02d:%02d" % [int(total / 60.0), total % 60]


func _on_pause_pressed() -> void:
	press_pause()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_pointer_down(touch.position, touch.index)
		else:
			_pointer_up(touch.index)
		accept_event()
	elif event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT:
			if mouse.pressed:
				_pointer_down(mouse.position, -1)
			else:
				_pointer_up(-1)
			accept_event()


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var key := event as InputEventKey
	if key.pressed and not key.echo:
		if InputMap.has_action("pause_game") and key.is_action_pressed("pause_game"):
			press_pause()
			get_viewport().set_input_as_handled()
			return
		if key.physical_keycode == KEY_SPACE or key.keycode == KEY_SPACE:
			if activate_overdrive():
				get_viewport().set_input_as_handled()
				return
		if InputMap.has_action("overdrive") and key.is_action_pressed("overdrive"):
			if activate_overdrive():
				get_viewport().set_input_as_handled()
				return
	for lane in range(LANE_COUNT):
		var action := "lane_%d" % lane
		if not InputMap.has_action(action):
			continue
		if key.is_action_pressed(action) and not key.echo:
			press_lane(lane)
			get_viewport().set_input_as_handled()
			return
		if key.is_action_released(action):
			release_lane(lane)
			get_viewport().set_input_as_handled()
			return


func _pointer_down(position_value: Vector2, pointer_id: int) -> void:
	if position_value.y < TOUCH_TOP - 20.0:
		return
	var lane := _lane_for_x(position_value.x)
	_pointer_lanes[pointer_id] = lane
	press_lane(lane)


func _pointer_up(pointer_id: int) -> void:
	if not _pointer_lanes.has(pointer_id):
		return
	var lane := int(_pointer_lanes[pointer_id])
	_pointer_lanes.erase(pointer_id)
	release_lane(lane)


func _lane_for_x(x: float) -> int:
	var best_lane := 0
	var best_distance := INF
	for lane in range(_pad_centers.size()):
		var distance := absf(x - float(_pad_centers[lane]))
		if distance < best_distance:
			best_distance = distance
			best_lane = lane
	return best_lane


func _update_pad_centers() -> void:
	if _stage == null or not _stage.has_method("get_camera"):
		return
	var camera: Camera3D = _stage.get_camera()
	if camera == null:
		return
	var centers: Array = []
	for lane in range(LANE_COUNT):
		var world := Vector3(
			[-1.65, -0.55, 0.55, 1.65][lane], 0.34, 2.4
		)
		var screen := camera.unproject_position(world)
		centers.append(clampf(screen.x, 360.0, 960.0))
	centers.sort()
	var valid := true
	for index in range(1, centers.size()):
		if float(centers[index]) <= float(centers[index - 1]) + 1.0:
			valid = false
	if not valid:
		centers = FALLBACK_PAD_CENTERS.duplicate()
	_pad_centers = centers


# ---------------------------------------------------------------------------
# Visuals
# ---------------------------------------------------------------------------

func _update_spectrum() -> void:
	if _audio != null and _audio.has_method("get_spectrum_bands"):
		_spectrum_bands = _audio.get_spectrum_bands()
	else:
		_spectrum_bands = [0.0, 0.0, 0.0, 0.0]
	var total := 0.0
	for value: Variant in _spectrum_bands:
		total += float(value)
	_spectrum_energy = clampf(total / 4.0, 0.0, 1.0)


func get_spectrum_bands() -> Array:
	return _spectrum_bands


func _update_stage(delta: float) -> void:
	if _stage == null or not _stage.has_method("update_state"):
		return
	_stage.update_state(delta, {
		"run_time": _run_time,
		"active_sustains": _active_sustains,
		"overdrive": _overdrive_active,
		"held_lanes": _held_lanes,
		"lane_flash": _hit_flash,
		"shake": _shake_strength * 0.018,
		"spectrum": _spectrum_bands,
		"spectrum_energy": _spectrum_energy,
	})


func _animate_instrument(delta: float) -> void:
	_pulse_time += delta
	if _instrument_image == null:
		return
	var beat := _pulse_time * (TAU * _bpm / 60.0) * 0.5
	var pulse := sin(beat)
	_instrument_image.scale = Vector2.ONE * (1.0 + 0.035 * pulse)
	_instrument_image.rotation = deg_to_rad(-9.0 + 4.0 * pulse)
	_instrument_image.position = _instrument_base_position + Vector2(0, 6.0 * pulse)


func _trigger_shake(amount: float) -> void:
	_shake_strength = maxf(_shake_strength, amount)
	_shake_time += 0.13
	if _stage != null and _stage.has_method("shake"):
		_stage.shake(amount * 0.02)


func _update_shake(delta: float) -> void:
	_shake_strength = maxf(0.0, _shake_strength - delta * 42.0)
	if _shake_strength <= 0.01:
		_shake_strength = 0.0


func _spawn_hit_effects(lane: int, judgment: String) -> void:
	var color: Color = ThemeFactoryScript.LANE_COLORS[lane] if lane < 4 else ThemeFactoryScript.ACCENT
	if _stage != null and _stage.has_method("trigger_hit"):
		_stage.trigger_hit(lane, judgment)
	_spawn_floating_text(
		"PERFECT!" if judgment == "PERFECT" else ("CHORD!" if judgment == "CHORD" else "GOOD"),
		lane,
		color
	)


func _spawn_floating_text(text: String, lane: int, color: Color) -> void:
	_floating_texts.append({
		"text": text,
		"pos": Vector2(float(_pad_centers[clampi(lane, 0, 3)]), TOUCH_TOP - 44.0),
		"life": 0.8,
		"max": 0.8,
		"color": color,
	})


func _spawn_banner(text: String) -> void:
	_show_banner(text)


func _update_floating_texts(delta: float) -> void:
	for i in range(_floating_texts.size() - 1, -1, -1):
		var item: Dictionary = _floating_texts[i]
		item["life"] = float(item["life"]) - delta
		if float(item["life"]) <= 0.0:
			_floating_texts.remove_at(i)
			continue
		item["pos"] = (item["pos"] as Vector2) + Vector2(0, -55.0 * delta)
	for lane in range(LANE_COUNT):
		_hit_flash[lane] = maxf(0.0, float(_hit_flash[lane]) - delta * 3.2)


func _show_banner(text: String) -> void:
	if _banner == null:
		return
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner.text = text
	_banner.modulate.a = 1.0
	_banner.visible = true
	_banner_tween = create_tween()
	_banner_tween.tween_interval(1.5)
	_banner_tween.tween_property(_banner, "modulate:a", 0.0, 0.4)
	_banner_tween.tween_callback(_hide_banner)


func _hide_banner() -> void:
	if _banner != null:
		_banner.visible = false


func _draw() -> void:
	_draw_left_panel()
	_draw_right_panel()
	_draw_spectrum()
	_draw_combo_background()
	# The four flat 2D pads are gone: the chrome receptors, neon cores, metal
	# A/S/J/K plates and spark jets live in the 3D stage now.
	_draw_floating_texts()


func _draw_left_panel() -> void:
	var panel := LEFT_PANEL_RECT
	draw_rect(panel, Color(ThemeFactoryScript.BG, 0.34), true)
	draw_rect(panel, Color(ThemeFactoryScript.NEON_CYAN, 0.40), false, 1.5)
	# Score card.
	var card := Rect2(24, 416, 276, 284)
	draw_rect(card, Color(ThemeFactoryScript.BG, 0.58), true)
	draw_rect(card, Color(ThemeFactoryScript.NEON_CYAN, 0.35), false, 1.5)
	# Crowd meter.
	var crowd_rect := Rect2(30, 446, 264, 16)
	draw_rect(crowd_rect, Color(0.0, 0.0, 0.0, 0.62), true)
	var ratio := clampf(_crowd / 100.0, 0.0, 1.0)
	var fill := Color("#00FF66")
	if _crowd < 30.0:
		fill = ThemeFactoryScript.DANGER
	elif _crowd < 60.0:
		fill = ThemeFactoryScript.AMBER
	if ratio > 0.0:
		draw_rect(Rect2(crowd_rect.position,
			Vector2(crowd_rect.size.x * ratio, crowd_rect.size.y)), fill, true)
		draw_rect(Rect2(crowd_rect.position,
			Vector2(crowd_rect.size.x * ratio, 4.0)),
			Color(fill, 0.55), true)
	draw_rect(crowd_rect, Color(1, 1, 1, 0.22), false, 1.0)
	# Score separator.
	draw_line(Vector2(30, 478), Vector2(294, 478),
		Color(ThemeFactoryScript.NEON_CYAN, 0.35), 1.0)
	# Star caption underline.
	draw_line(Vector2(30, 592), Vector2(162, 592),
		Color(ThemeFactoryScript.GOLD, 0.30), 1.0)


func _draw_right_panel() -> void:
	var panel := RIGHT_PANEL_RECT
	draw_rect(panel, Color(ThemeFactoryScript.BG, 0.34), true)
	draw_rect(panel, Color(ThemeFactoryScript.NEON_CYAN, 0.40), false, 1.5)

	# Guitar-Flash vertical song progress.
	var progress_rect := Rect2(1024, 54, 30, 486)
	draw_rect(progress_rect, Color(0.0, 0.0, 0.0, 0.62), true)
	var ratio := get_progress_ratio()
	var fill_height := progress_rect.size.y * ratio
	if fill_height > 0.0:
		draw_rect(Rect2(
			Vector2(progress_rect.position.x, progress_rect.position.y
				+ progress_rect.size.y - fill_height),
			Vector2(progress_rect.size.x, fill_height)
		), ThemeFactoryScript.GOLD, true)
	draw_rect(progress_rect, Color(1, 1, 1, 0.20), false, 1.0)
	# Section markers and labels.
	for index in range(SECTION_NAMES.size()):
		var section_ratio := 1.0 - float(index) / float(SECTION_NAMES.size())
		var marker_y := progress_rect.position.y + progress_rect.size.y * section_ratio
		if index == 0:
			marker_y = progress_rect.position.y + progress_rect.size.y - 1.0
		draw_line(
			Vector2(progress_rect.position.x - 4.0, marker_y),
			Vector2(progress_rect.position.x + progress_rect.size.x + 4.0, marker_y),
			Color(1, 1, 1, 0.28), 1.0
		)
		var label_y := marker_y - 14.0
		var is_current: bool = str(SECTION_NAMES[index]) == _current_section
		_draw_text(SECTION_NAMES[index], Vector2(1100, label_y + 14.0),
			Color(ThemeFactoryScript.GOLD if is_current else ThemeFactoryScript.MUTED),
			11 if not is_current else 13)

	# Overdrive vertical meter.
	var od_rect := Rect2(1066, 54, 26, 486)
	draw_rect(od_rect, Color(0.0, 0.0, 0.0, 0.62), true)
	var od_ratio := get_overdrive_ratio()
	var od_fill := od_rect.size.y * od_ratio
	if od_fill > 0.0:
		var od_color := ThemeFactoryScript.NEON_CYAN
		if _overdrive_active or is_overdrive_ready():
			od_color = ThemeFactoryScript.OVERDRIVE_GOLD
		draw_rect(Rect2(
			Vector2(od_rect.position.x, od_rect.position.y
				+ od_rect.size.y - od_fill),
			Vector2(od_rect.size.x, od_fill)
		), od_color, true)
	draw_rect(od_rect, Color(1, 1, 1, 0.20), false, 1.0)
	if is_overdrive_ready() and not _overdrive_active:
		var glow := 0.35 + 0.35 * sin(_pulse_time * 9.0)
		draw_rect(od_rect.grow(5.0), Color(ThemeFactoryScript.OVERDRIVE_GOLD, glow), false, 2.0)
	_draw_text("OD %d%%" % int(round(od_ratio * 100.0)), Vector2(1066, 556),
		ThemeFactoryScript.NEON_CYAN, 10)

	_draw_text("VERSO · CORO · SOLO · ENCORE", Vector2(1014, 664),
		ThemeFactoryScript.MUTED, 9)
	draw_line(Vector2(1014, 632), Vector2(1254, 632),
		Color(ThemeFactoryScript.NEON_CYAN, 0.30), 1.0)


## Real-time spectrometer: 48 bars driven by the Master bus analyser.
func _draw_spectrum() -> void:
	if _spectrum_bands.size() < 4:
		return
	var bars := 48
	var origin := Vector2(338.0, 20.0)
	var width := 604.0
	var max_height := 30.0
	var step := width / float(bars)
	var colors: Array = ThemeFactoryScript.LANE_COLORS
	for index in range(bars):
		var position := float(index) / float(bars - 1)
		var band_position := position * 3.0
		var band_index := clampi(int(band_position), 0, 3)
		var next_index := clampi(band_index + 1, 0, 3)
		var blend := band_position - float(band_index)
		var level := lerpf(
			float(_spectrum_bands[band_index]),
			float(_spectrum_bands[next_index]),
			blend
		)
		# Keep the display alive during quiet passages.
		level = maxf(level, 0.05 + 0.14 * sin(_pulse_time * 2.2 + position * 8.0) ** 2)
		var height := maxf(2.0, max_height * clampf(level, 0.0, 1.0))
		var color: Color = colors[band_index]
		var rect := Rect2(
			origin.x + float(index) * step,
			origin.y + max_height - height,
			maxf(2.0, step - 2.0),
			height
		)
		draw_rect(rect, Color(color, 0.35 + 0.55 * level), true)
		draw_rect(rect, Color(1.0, 1.0, 1.0, 0.18 + 0.30 * level), false, 1.0)
	_draw_text("LIVE SPECTRUM", Vector2(338.0, 14.0),
		Color(ThemeFactoryScript.MUTED, 0.9), 9)


func _draw_text(text: String, position_value: Vector2, color: Color,
		font_size: int = 12) -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	draw_string(font, position_value, text, HORIZONTAL_ALIGNMENT_LEFT,
		-1.0, font_size, color)


func _draw_combo_background() -> void:
	if _combo < 5:
		return
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var text := "%dx" % _combo
	var beat_pulse := 0.5 + 0.5 * sin(_pulse_time * TAU * _bpm / 60.0)
	var color := Color(
		ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive_active else ThemeFactoryScript.NEON_CYAN,
		0.12 + 0.12 * beat_pulse
	)
	var font_size := 188 + int(round(10.0 * beat_pulse))
	draw_string_outline(font, Vector2(330, 520), text,
		HORIZONTAL_ALIGNMENT_CENTER, 620.0, font_size, 12,
		Color(ThemeFactoryScript.BG, 0.22))
	draw_string(font, Vector2(330, 520), text,
		HORIZONTAL_ALIGNMENT_CENTER, 620.0, font_size, color)


func _draw_floating_texts() -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	for item: Variant in _floating_texts:
		var text_item: Dictionary = item
		var ratio := clampf(float(text_item["life"]) / float(text_item["max"]), 0.0, 1.0)
		var color: Color = text_item["color"]
		var pos: Vector2 = text_item["pos"]
		draw_string(font, pos - Vector2(110, 0), str(text_item["text"]),
			HORIZONTAL_ALIGNMENT_CENTER, 220.0, 24,
			Color(color, ratio))


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _glow_button_text() -> String:
	var ultra := _game_state != null and _game_state.has_method("is_ultra_neon_glow") and bool(_game_state.is_ultra_neon_glow())
	return "BRILLO NEÓN: ULTRA" if ultra else "BRILLO NEÓN: NORMAL"


func _star_thresholds() -> Array:
	if _game_state != null and _game_state.has_method("get_star_thresholds"):
		return _game_state.get_star_thresholds(get_song_id(), _difficulty, _mode)
	return [16000.0, 34000.0, 58000.0]


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed


func _read_json_array(path: String) -> Array:
	var parsed: Variant = _read_json(path)
	if parsed is Array:
		return parsed
	push_error("FretboardView: missing catalog %s." % path)
	return []
