class_name FretboardView
extends Control

## Studio Run: Guitar Flash Edition — 2.5D four-lane fretboard.
##
## Features
## * Four neon lanes (A S D F) with wide touch zones.
## * Real two-lane chords on higher difficulties.
## * Overdrive / Star Power: rachas fill the meter, then SPACE or the big
##   [OVERDRIVE!] button gives x8 scoring for 8 seconds and boosts the lead
##   guitar through AudioDirector.set_overdrive(true).
## * Juice: screen shake, coloured sparks, vibrato sustain beams, a giant
##   translucent combo counter and a live star progress bar.
## * The run ends after two loops of the song (or when the Crowd Meter dies).

signal finished(result: Dictionary)

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const SeedRngScript = preload("res://scripts/core/SeedRng.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")

const PIECES_PATH := "res://data/pieces.json"
const BEATMAP_FORMAT := "res://data/beatmaps/%s_%s.json"

const SECTION_NAMES := ["VERSO", "CORO", "SOLO", "ENCORE"]
const MAX_CYCLES := 5

const TOP_Y := 280.0
const HIT_Y := 1070.0
const TOP_WIDTH := 270.0
const HIT_WIDTH := 640.0
const TOUCH_TOP := 1020.0
const TOUCH_BOTTOM := 1280.0
const LANE_COUNT := 4

const BASE_NOTE_SCORE := 120.0
const SUSTAIN_RATE := 34.0
const SUSTAIN_COMPLETE_BONUS := 80
const CHORD_BONUS := 60
const CROWD_PERFECT := 1.2
const CROWD_GOOD := 0.6
const MISS_DRAIN := 2.5
const EMPTY_DRAIN := 3.0
const TAIL_DRAIN := 2.0

const OVERDRIVE_MAX := 100.0
const OVERDRIVE_HITS_TO_FILL := 15.0
const OVERDRIVE_SECONDS := 8.0
const OVERDRIVE_MULTIPLIER := 8
const OVERDRIVE_MISS_PENALTY := 25.0

var _game_state: Node = null
var _audio: Node = null
var _piece: Dictionary = {}
var _song: Dictionary = {}
var _difficulty := "normal"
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

var _score := 0
var _combo := 0
var _max_combo := 0
var _perfect := 0
var _good := 0
var _miss := 0
var _chords := 0
var _crowd := 50.0

var _overdrive_energy := 0.0
var _overdrive_active := false
var _overdrive_timer := 0.0

var _current_section := "VERSO"
var _max_section_rank := 0

var _held_lanes: Array = [false, false, false, false]
var _active_sustains: Array = [null, null, null, null]
var _pointer_lanes: Dictionary = {}

var _particles: Array = []
var _floating_texts: Array = []
var _hit_flash: Array = [0.0, 0.0, 0.0, 0.0]
var _pulse_time := 0.0
var _visual_rng := RandomNumberGenerator.new()

var _shake_strength := 0.0
var _shake_time := 0.0

var _score_label: Label
var _combo_label: Label
var _crowd_label: Label
var _section_label: Label
var _time_label: Label
var _banner: Label
var _overdrive_button: Button
var _pause_button: Button
var _instrument_image: TextureRect
var _instrument_base_position := Vector2(446, 100)
var _banner_tween: Tween


func configure(
	game_state: Node,
	audio: Node,
	piece: Dictionary,
	song: Dictionary,
	difficulty: String = "normal"
) -> void:
	_game_state = game_state
	_audio = audio
	_piece = piece.duplicate(true)
	_song = song.duplicate(true)
	_difficulty = difficulty


func _ready() -> void:
	if _game_state == null:
		_game_state = get_node_or_null("/root/GameState")
	if _audio == null:
		_audio = get_node_or_null("/root/AudioDirector")
	_pieces_catalog = _read_json_array(PIECES_PATH)
	_visual_rng.randomize()
	mouse_filter = Control.MOUSE_FILTER_STOP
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
	var path := BEATMAP_FORMAT % [song_id, _difficulty]
	var parsed: Variant = _read_json(path)
	if not parsed is Dictionary:
		push_error("FretboardView: missing beatmap %s." % path)
		return false
	_beatmap = parsed
	_bpm = maxf(1.0, float(_beatmap.get("bpm", 96)))
	_loop_duration = maxf(1.0, float(_beatmap.get("loopDuration", 20.0)))
	_run_duration = _loop_duration * 2.0
	_beat_period = 60.0 / _bpm
	_run_seed = 1 + int(Time.get_ticks_usec() % 1000000)
	_build_chart()
	_reset_run_state()
	_run_started = true
	if _audio != null and _audio.has_method("start_song"):
		if not bool(_audio.start_song(song_id)):
			push_warning("FretboardView: AudioDirector.start_song failed.")
	_update_hud()
	queue_redraw()
	return true


func is_run_active() -> bool:
	return _run_started and not _finished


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
	if _game_state != null and _game_state.has_method("compute_stars"):
		return int(_game_state.compute_stars(_score, get_song_id(), _difficulty))
	var thresholds := _star_thresholds()
	var stars := 0
	for index in range(thresholds.size()):
		if float(_score) >= float(thresholds[index]):
			stars = index + 1
	return clampi(stars, 0, 3)


## Fills the Overdrive meter. Public for UI/tests; hits add small amounts.
func add_overdrive_energy(amount: float) -> void:
	if _overdrive_active:
		return
	_overdrive_energy = clampf(_overdrive_energy + amount, 0.0, OVERDRIVE_MAX)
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
	_overdrive_energy = OVERDRIVE_MAX
	_trigger_shake(14.0)
	_spawn_banner("OVERDRIVE x8!")
	if _audio != null and _audio.has_method("set_overdrive"):
		_audio.set_overdrive(true)
	_update_hud()
	queue_redraw()
	return true


# ---------------------------------------------------------------------------
# Judgement entry points
# ---------------------------------------------------------------------------

## Keyboard / touch entry point. Judges the nearest note inside the Ease
## windows; with nothing in range it counts as an empty press (MISS).
func press_lane(lane: int) -> void:
	if not is_run_active() or lane < 0 or lane >= LANE_COUNT:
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
		return
	var end_time := float(note["time"]) + float(note["duration"])
	if _run_time < end_time - 0.10:
		_active_sustains[lane] = null
		_register_tail_miss(lane)
	else:
		_score += SUSTAIN_COMPLETE_BONUS * get_multiplier()
		_active_sustains[lane] = null
		if _audio != null and _audio.has_method("set_instrument_active"):
			_audio.set_instrument_active(true)


## Test/debug helper: hits the nearest unjudged note in `lane` with a forced
## judgment, ignoring timing so tests can exercise every score branch.
func simulate_hit(lane: int, judgment: String = "PERFECT") -> Dictionary:
	if not is_run_active():
		return {"ok": false, "reason": "not_running"}
	var index := _find_nearest_note(lane, false)
	if index < 0:
		return {"ok": false, "reason": "no_note"}
	var forced := judgment.to_upper()
	if forced != "PERFECT" and forced != "GOOD":
		forced = "PERFECT"
	_held_lanes[lane] = float(_notes[index].get("duration", 0.0)) >= 0.45
	return _apply_hit(index, forced)


## Hits two notes that share the same timestamp (a real double chord).
func simulate_chord(lane_a: int, lane_b: int) -> Dictionary:
	if not is_run_active():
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
	if not is_run_active():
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
		if _active_sustains[lane] != null:
			_active_sustains[lane] = null
			_score += SUSTAIN_COMPLETE_BONUS * get_multiplier()
	release_lane(lane)
	hit["sustain"] = true
	hit["duration"] = float(note["duration"])
	return hit


## Test/debug helper: forces a miss without looking for a note.
func simulate_empty_press(lane: int) -> Dictionary:
	if not is_run_active():
		return {"ok": false, "reason": "not_running"}
	_held_lanes[lane] = true
	_register_empty_press(lane)
	_held_lanes[lane] = false
	return {"ok": true, "miss": true, "lane": lane, "crowd": _crowd}


## Advances the clock without punishing skipped notes. Used by tests to reach
## the end of a song instantly; real gameplay always uses _process().
func advance_time_for_test(seconds: float) -> float:
	if not is_run_active():
		return _run_time
	var previous := _run_time
	_run_time += maxf(0.0, seconds)
	_tick_sustains(previous, _run_time)
	_tick_overdrive(maxf(0.0, seconds))
	_mark_notes_passed(_run_time)
	_update_section()
	_update_hud()
	queue_redraw()
	if _run_time >= _run_duration:
		finish_run("complete")
	return _run_time


## Discreet Pause / Terminar button path.
func press_pause() -> void:
	finish_run("pause")


func finish_run(reason: String = "finished") -> void:
	if _finished:
		return
	_finished = true
	_run_started = false
	_overdrive_active = false
	if _audio != null and _audio.has_method("stop_all"):
		_audio.stop_all()

	var stars := get_live_stars()
	var run_result: Dictionary = {}
	if _game_state != null and _game_state.has_method("record_song_result"):
		run_result = _game_state.record_song_result(
			get_song_id(), _difficulty, _score, stars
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
		"stars": stars,
		"songId": get_song_id(),
		"songTitle": get_song_title(),
		"difficulty": _difficulty,
		"xpGained": int(run_result.get("xpGained", 0)),
		"coinsGained": int(run_result.get("coinsGained", 0)),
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
	var cycle_count := mini(MAX_CYCLES, int(ceil(_run_duration / _loop_duration)) + 1)
	for cycle in range(cycle_count):
		var offset := float(cycle) * _loop_duration
		for item: Variant in base_notes:
			if not item is Dictionary:
				continue
			var note: Dictionary = item
			_notes.append({
				"time": offset + float(note.get("time", 0.0)),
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
	_score = 0
	_combo = 0
	_max_combo = 0
	_perfect = 0
	_good = 0
	_miss = 0
	_chords = 0
	_crowd = 50.0
	_overdrive_energy = 0.0
	_overdrive_active = false
	_overdrive_timer = 0.0
	_current_section = "VERSO"
	_max_section_rank = 0
	_held_lanes = [false, false, false, false]
	_active_sustains = [null, null, null, null]
	_pointer_lanes.clear()
	_particles.clear()
	_floating_texts.clear()
	_hit_flash = [0.0, 0.0, 0.0, 0.0]
	_shake_strength = 0.0
	_shake_time = 0.0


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

	_combo += 1
	_max_combo = maxi(_max_combo, _combo)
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
	if duration >= 0.45:
		_active_sustains[lane] = note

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
		if candidate == note:
			continue
		if int(candidate.get("lane", -1)) == lane:
			continue
		if absf(float(candidate.get("time", 0.0)) - time_value) > 0.055:
			continue
		if bool(candidate.get("judged", false)) and bool(candidate.get("hit", false)):
			return 1
	return 0


func _register_empty_press(lane: int) -> void:
	_miss += 1
	_combo = 0
	_crowd = maxf(0.0, _crowd - EMPTY_DRAIN * _precision_damage())
	_overdrive_energy = maxf(0.0, _overdrive_energy - OVERDRIVE_MISS_PENALTY)
	_hit_flash[lane] = 0.6
	_spawn_floating_text("MISS", lane, ThemeFactoryScript.DANGER)
	if _audio != null and _audio.has_method("set_instrument_active"):
		_audio.set_instrument_active(false)
	_update_hud()
	queue_redraw()
	if _crowd <= 0.0:
		finish_run("crowd")


func _register_miss(lane: int, text: String) -> void:
	_miss += 1
	_combo = 0
	_crowd = maxf(0.0, _crowd - MISS_DRAIN * _precision_damage())
	_overdrive_energy = maxf(0.0, _overdrive_energy - OVERDRIVE_MISS_PENALTY)
	_hit_flash[lane] = 0.6
	_spawn_floating_text(text, lane, ThemeFactoryScript.DANGER)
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
		if sustain_only and float(note.get("duration", 0.0)) < 0.45:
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
	_update_particles(delta)
	_update_floating_texts(delta)
	_animate_instrument(delta)
	_update_shake(delta)
	if not _run_started or _finished:
		queue_redraw()
		return

	var previous := _run_time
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
		finish_run("complete")


func _tick_overdrive(delta: float) -> void:
	if not _overdrive_active:
		return
	_overdrive_timer = maxf(0.0, _overdrive_timer - delta)
	_overdrive_energy = OVERDRIVE_MAX * (_overdrive_timer / OVERDRIVE_SECONDS)
	if _overdrive_timer <= 0.0:
		_overdrive_active = false
		_overdrive_energy = 0.0
		if _audio != null and _audio.has_method("set_overdrive"):
			_audio.set_overdrive(false)
		_spawn_banner("OVERDRIVE OFF")
		_update_hud()


func _tick_sustains(from_time: float, to_time: float) -> void:
	for lane in range(LANE_COUNT):
		var note: Variant = _active_sustains[lane]
		if note == null:
			continue
		var end_time := float(note["time"]) + float(note["duration"])
		if from_time < end_time:
			var active_seconds := minf(to_time - from_time, end_time - from_time)
			if active_seconds > 0.0:
				_score += int(round(SUSTAIN_RATE * active_seconds * _score_multiplier()))
				if _audio != null and _audio.has_method("set_instrument_active"):
					_audio.set_instrument_active(true)
				if int(to_time * 4.0) > int(from_time * 4.0):
					_spawn_sustain_sparks(lane)
		if to_time >= end_time - 0.001:
			_score += SUSTAIN_COMPLETE_BONUS * get_multiplier()
			_active_sustains[lane] = null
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
# HUD and input
# ---------------------------------------------------------------------------

func _build_hud() -> void:
	_score_label = _hud_label("SCORE 0", Vector2(20, 8), Vector2(360, 32), 21,
		ThemeFactoryScript.TEXT, HORIZONTAL_ALIGNMENT_LEFT)
	_combo_label = _hud_label("COMBO 0 · x1", Vector2(20, 40), Vector2(360, 28), 16,
		ThemeFactoryScript.ACCENT, HORIZONTAL_ALIGNMENT_LEFT)
	_crowd_label = _hud_label("CROWD 50%", Vector2(20, 68), Vector2(240, 20), 12,
		ThemeFactoryScript.MUTED, HORIZONTAL_ALIGNMENT_LEFT)
	_section_label = _hud_label("VERSO", Vector2(400, 8), Vector2(300, 32), 18,
		ThemeFactoryScript.ACCENT, HORIZONTAL_ALIGNMENT_RIGHT)
	_section_label.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.ACCENT, 0.12),
			ThemeFactoryScript.ACCENT, 1, 10, 4
		)
	)
	_time_label = _hud_label("00:00", Vector2(400, 40), Vector2(300, 24), 13,
		ThemeFactoryScript.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)

	_pause_button = ThemeFactoryScript.make_button("II", "ghost")
	_pause_button.position = Vector2(626, 66)
	_pause_button.size = Vector2(74, 30)
	_pause_button.custom_minimum_size = Vector2(74, 30)
	_pause_button.add_theme_font_size_override("font_size", 13)
	_pause_button.tooltip_text = "Pausa / Terminar"
	_pause_button.pressed.connect(_on_pause_pressed)
	add_child(_pause_button)

	_overdrive_button = ThemeFactoryScript.make_button("OVERDRIVE 0%", "secondary")
	_overdrive_button.position = Vector2(452, 160)
	_overdrive_button.size = Vector2(248, 44)
	_overdrive_button.custom_minimum_size = Vector2(248, 44)
	_overdrive_button.add_theme_font_size_override("font_size", 14)
	_overdrive_button.tooltip_text = "Activa Overdrive / Star Power (Espacio)"
	_overdrive_button.pressed.connect(activate_overdrive)
	add_child(_overdrive_button)

	_banner = _hud_label("", Vector2(40, 300), Vector2(640, 54), 22,
		ThemeFactoryScript.ACCENT, HORIZONTAL_ALIGNMENT_CENTER)
	_banner.add_theme_constant_override("outline_size", 5)
	_banner.add_theme_color_override("font_outline_color", ThemeFactoryScript.BG)
	_banner.visible = false

	_instrument_image = TextureRect.new()
	_instrument_image.position = _instrument_base_position
	_instrument_image.size = Vector2(250, 180)
	_instrument_image.pivot_offset = Vector2(125, 90)
	_instrument_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_instrument_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_instrument_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var image_path := str(_piece.get("imagePath", ""))
	if ResourceLoader.exists(image_path):
		_instrument_image.texture = load(image_path) as Texture2D
	_instrument_image.modulate = Color(1.0, 1.0, 1.0, 0.92)
	add_child(_instrument_image)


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
	_score_label.text = "SCORE %d" % _score
	_combo_label.text = "COMBO %d · x%d" % [_combo, get_multiplier()]
	_crowd_label.text = "CROWD %d%% · %d★" % [int(round(_crowd)), get_live_stars()]
	_section_label.text = _current_section
	_time_label.text = "%s / %s" % [
		_format_time(_run_time), _format_time(_run_duration),
	]
	if _overdrive_button != null:
		if _overdrive_active:
			_overdrive_button.text = "OVERDRIVE x8 · %.1fs" % _overdrive_timer
			_overdrive_button.disabled = true
		elif is_overdrive_ready():
			_overdrive_button.text = "¡OVERDRIVE! · ESPACIO"
			_overdrive_button.disabled = false
		else:
			_overdrive_button.text = "OVERDRIVE %d%%" % int(round(get_overdrive_ratio() * 100.0))
			_overdrive_button.disabled = true
		var border := (
			ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive_active or is_overdrive_ready()
			else ThemeFactoryScript.BORDER
		)
		_overdrive_button.add_theme_stylebox_override(
			"normal",
			ThemeFactoryScript.panel_style(
				Color(ThemeFactoryScript.OVERDRIVE_GOLD, 0.20)
				if _overdrive_active or is_overdrive_ready()
				else ThemeFactoryScript.CARD,
				border, 2, 12, 6
			)
		)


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
	if position_value.y < TOUCH_TOP - 30.0:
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
	if x < 200.0:
		return 0
	if x < 360.0:
		return 1
	if x < 520.0:
		return 2
	return 3


# ---------------------------------------------------------------------------
# Visuals
# ---------------------------------------------------------------------------

func _animate_instrument(delta: float) -> void:
	_pulse_time += delta
	if _instrument_image == null:
		return
	var beat := _pulse_time * (TAU * _bpm / 60.0) * 0.5
	var pulse := sin(beat)
	_instrument_image.scale = Vector2.ONE * (1.0 + 0.025 * pulse)
	_instrument_image.rotation = deg_to_rad(-8.0 + 2.0 * pulse)
	_instrument_image.position = _instrument_base_position + Vector2(0, 4.0 * pulse)


func _trigger_shake(amount: float) -> void:
	_shake_strength = maxf(_shake_strength, amount)
	_shake_time += 0.13


func _update_shake(delta: float) -> void:
	_shake_strength = maxf(0.0, _shake_strength - delta * 42.0)
	if _shake_strength <= 0.01:
		_shake_strength = 0.0


func _shake_offset() -> Vector2:
	if _shake_strength <= 0.0:
		return Vector2.ZERO
	return Vector2(
		sin(_shake_time * 97.0) * _shake_strength,
		cos(_shake_time * 83.0) * _shake_strength
	)


func _spawn_hit_effects(lane: int, judgment: String) -> void:
	var color: Color = ThemeFactoryScript.LANE_COLORS[lane] if lane < 4 else ThemeFactoryScript.ACCENT
	var origin := Vector2(_lane_center_bottom(lane), HIT_Y)
	_visual_rng.seed = hash(Vector2i(lane, int(_run_time * 1000.0)))
	for _i in range(16):
		var angle := _visual_rng.randf_range(-PI, 0.0)
		var speed := _visual_rng.randf_range(120.0, 360.0)
		var life := _visual_rng.randf_range(0.35, 0.75)
		_particles.append({
			"pos": origin + Vector2(_visual_rng.randf_range(-14.0, 14.0), 0.0),
			"vel": Vector2(cos(angle), sin(angle)) * speed,
			"life": life,
			"max": life,
			"color": color,
			"size": _visual_rng.randf_range(3.0, 8.0),
		})
	_spawn_floating_text(
		"PERFECT!" if judgment == "PERFECT" else ("CHORD!" if judgment == "CHORD" else "GOOD"),
		lane,
		color
	)


func _spawn_sustain_sparks(lane: int) -> void:
	if lane < 0 or lane >= LANE_COUNT:
		return
	_hit_flash[lane] = maxf(float(_hit_flash[lane]), 0.35)
	var color: Color = ThemeFactoryScript.LANE_COLORS[lane]
	var origin := Vector2(_lane_center_bottom(lane), HIT_Y)
	_visual_rng.seed = hash(Vector2i(lane, int(_run_time * 250.0)))
	for _i in range(3):
		var angle := _visual_rng.randf_range(-PI * 0.85, -PI * 0.15)
		var speed := _visual_rng.randf_range(70.0, 170.0)
		var life := _visual_rng.randf_range(0.18, 0.36)
		_particles.append({
			"pos": origin + Vector2(_visual_rng.randf_range(-12.0, 12.0), 0.0),
			"vel": Vector2(cos(angle), sin(angle)) * speed,
			"life": life,
			"max": life,
			"color": color,
			"size": _visual_rng.randf_range(2.0, 4.5),
		})


func _spawn_floating_text(text: String, lane: int, color: Color) -> void:
	_floating_texts.append({
		"text": text,
		"pos": Vector2(_lane_center_bottom(lane), HIT_Y - 62.0),
		"life": 0.8,
		"max": 0.8,
		"color": color,
	})


func _spawn_banner(text: String) -> void:
	_show_banner(text)


func _update_particles(delta: float) -> void:
	for i in range(_particles.size() - 1, -1, -1):
		var particle: Dictionary = _particles[i]
		particle["life"] = float(particle["life"]) - delta
		if float(particle["life"]) <= 0.0:
			_particles.remove_at(i)
			continue
		var velocity: Vector2 = particle["vel"]
		velocity.y += 520.0 * delta
		particle["vel"] = velocity
		particle["pos"] = (particle["pos"] as Vector2) + velocity * delta
	for lane in range(LANE_COUNT):
		_hit_flash[lane] = maxf(0.0, float(_hit_flash[lane]) - delta * 3.2)


func _update_floating_texts(delta: float) -> void:
	for i in range(_floating_texts.size() - 1, -1, -1):
		var item: Dictionary = _floating_texts[i]
		item["life"] = float(item["life"]) - delta
		if float(item["life"]) <= 0.0:
			_floating_texts.remove_at(i)
			continue
		item["pos"] = (item["pos"] as Vector2) + Vector2(0, -55.0 * delta)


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


func _lane_center_top(lane: int) -> float:
	return 360.0 - TOP_WIDTH * 0.5 + TOP_WIDTH * (float(lane) + 0.5) / 4.0


func _lane_center_bottom(lane: int) -> float:
	return 360.0 - HIT_WIDTH * 0.5 + HIT_WIDTH * (float(lane) + 0.5) / 4.0


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), ThemeFactoryScript.BG, true)

	# Atmospheric studio glow behind the instrument.
	draw_circle(Vector2(566, 190), 245.0, Color(0.12, 0.08, 0.18, 0.35))
	draw_circle(Vector2(160, 125), 150.0, Color(0.05, 0.08, 0.12, 0.30))
	draw_line(Vector2(0, TOP_Y), Vector2(720, TOP_Y), Color(1, 1, 1, 0.05), 1.0)

	_draw_progress_bar()
	_draw_crowd_bar()
	_draw_overdrive_bar()
	_draw_combo_background()

	var shake := _shake_offset()
	draw_set_transform(shake, 0.0, Vector2.ONE)
	_draw_fretboard()
	_draw_notes()
	_draw_particles()
	_draw_floating_texts()
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_progress_bar() -> void:
	var rect := Rect2(20.0, 96.0, 680.0, 14.0)
	draw_rect(rect, Color(0.0, 0.0, 0.0, 0.55), true)
	var ratio := get_progress_ratio()
	if ratio > 0.0:
		draw_rect(
			Rect2(rect.position, Vector2(rect.size.x * ratio, rect.size.y)),
			ThemeFactoryScript.ACCENT, true
		)
	draw_rect(rect, Color(1, 1, 1, 0.18), false, 1.0)
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var stars := get_live_stars()
	for index in range(3):
		var x := 610.0 + index * 32.0
		var text := "★" if index < stars else "☆"
		draw_string(
			font, Vector2(x, 113.0), text, HORIZONTAL_ALIGNMENT_LEFT,
			28.0, 18, ThemeFactoryScript.OVERDRIVE_GOLD if index < stars else Color(1, 1, 1, 0.30)
		)


func _draw_crowd_bar() -> void:
	var rect := Rect2(20.0, 122.0, 300.0, 12.0)
	draw_rect(rect, Color(0.0, 0.0, 0.0, 0.55), true)
	var ratio := clampf(_crowd / 100.0, 0.0, 1.0)
	var fill_color := Color("#22C55E")
	if _crowd < 30.0:
		fill_color = ThemeFactoryScript.DANGER
	elif _crowd < 60.0:
		fill_color = ThemeFactoryScript.ACCENT
	if ratio > 0.0:
		draw_rect(Rect2(rect.position, Vector2(rect.size.x * ratio, rect.size.y)), fill_color, true)
	draw_rect(rect, Color(1, 1, 1, 0.18), false, 1.0)


func _draw_overdrive_bar() -> void:
	var rect := Rect2(20.0, 144.0, 300.0, 12.0)
	draw_rect(rect, Color(0.0, 0.0, 0.0, 0.55), true)
	var ratio := get_overdrive_ratio()
	var fill := ThemeFactoryScript.OVERDRIVE_CYAN
	if _overdrive_active:
		fill = ThemeFactoryScript.OVERDRIVE_GOLD
	elif is_overdrive_ready():
		fill = ThemeFactoryScript.OVERDRIVE_GOLD
	if ratio > 0.0:
		draw_rect(Rect2(rect.position, Vector2(rect.size.x * ratio, rect.size.y)), fill, true)
	draw_rect(rect, Color(1, 1, 1, 0.20), false, 1.0)


func _draw_combo_background() -> void:
	if _combo < 5:
		return
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var color := Color(ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive_active else ThemeFactoryScript.ACCENT, 0.09)
	draw_string(
		font, Vector2(0, 760), "%dx" % _combo, HORIZONTAL_ALIGNMENT_CENTER,
		720.0, 190, color
	)


func _draw_fretboard() -> void:
	var top_half := TOP_WIDTH * 0.5
	var bottom_half := HIT_WIDTH * 0.5
	var board := PackedVector2Array([
		Vector2(360 - top_half, TOP_Y),
		Vector2(360 + top_half, TOP_Y),
		Vector2(360 + bottom_half, HIT_Y),
		Vector2(360 - bottom_half, HIT_Y),
	])
	draw_colored_polygon(board, Color("#12151B"))

	for lane in range(LANE_COUNT):
		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var top_left := 360.0 - top_half + TOP_WIDTH * float(lane) / 4.0
		var top_right := 360.0 - top_half + TOP_WIDTH * float(lane + 1) / 4.0
		var bottom_left := 360.0 - bottom_half + HIT_WIDTH * float(lane) / 4.0
		var bottom_right := 360.0 - bottom_half + HIT_WIDTH * float(lane + 1) / 4.0
		draw_colored_polygon(PackedVector2Array([
			Vector2(top_left, TOP_Y),
			Vector2(top_right, TOP_Y),
			Vector2(bottom_right, HIT_Y),
			Vector2(bottom_left, HIT_Y),
		]), Color(lane_color, 0.075))

	# Perspective lane separators (gold/cyan during Overdrive).
	var edge_color := Color(1, 1, 1, 0.12)
	if _overdrive_active:
		edge_color = Color(ThemeFactoryScript.OVERDRIVE_GOLD, 0.55)
	for lane_edge in range(5):
		var x_top := 360.0 - top_half + TOP_WIDTH * float(lane_edge) / 4.0
		var x_bottom := 360.0 - bottom_half + HIT_WIDTH * float(lane_edge) / 4.0
		draw_line(Vector2(x_top, TOP_Y), Vector2(x_bottom, HIT_Y), edge_color, 2.0)

	# Animated frets: a line every two beats, moving in perspective.
	var span := 12.0
	var phase := fmod(_run_time / maxf(0.001, _beat_period * 2.0), 1.0)
	for k in range(int(span)):
		var p := clampf((float(k) + phase) / span, 0.0, 1.0)
		var pv := pow(p, 1.85)
		var y := lerpf(TOP_Y, HIT_Y, pv)
		var half := lerpf(top_half, bottom_half, pv)
		var fret_color := Color(1, 1, 1, 0.06 + 0.11 * pv)
		if _overdrive_active:
			fret_color = Color(ThemeFactoryScript.OVERDRIVE_CYAN, 0.12 + 0.20 * pv)
		draw_line(Vector2(360.0 - half, y), Vector2(360.0 + half, y), fret_color, 2.0)

	draw_line(Vector2(40, HIT_Y), Vector2(680, HIT_Y), Color(1, 1, 1, 0.45), 3.0)

	var font := ThemeDB.fallback_font
	for lane in range(LANE_COUNT):
		var center := _lane_center_bottom(lane)
		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var touch_rect := Rect2(center - 90.0, TOUCH_TOP, 180.0,
			TOUCH_BOTTOM - TOUCH_TOP)
		draw_rect(touch_rect, Color(lane_color, 0.035), true)
		draw_rect(touch_rect, Color(lane_color, 0.12), false, 1.0)

		if float(_hit_flash[lane]) > 0.0:
			draw_circle(Vector2(center, HIT_Y), 38.0 + float(_hit_flash[lane]) * 30.0,
				Color(lane_color, 0.30 * float(_hit_flash[lane])))
		draw_circle(Vector2(center, HIT_Y), 38.0, Color(lane_color, 0.18))
		draw_circle(Vector2(center, HIT_Y), 31.0, Color("#0B0D10"))
		draw_arc(Vector2(center, HIT_Y), 34.0, 0.0, TAU, 48, lane_color, 3.0)

		if _overdrive_active:
			# Gold/cyan ring plus little flames on every receptor.
			draw_arc(Vector2(center, HIT_Y), 43.0, 0.0, TAU, 48,
				ThemeFactoryScript.OVERDRIVE_GOLD, 3.0)
			var flicker := 0.65 + 0.35 * sin(_pulse_time * 17.0 + float(lane))
			for flame in range(3):
				var fx := center - 20.0 + float(flame) * 20.0
				var fh := 24.0 + 10.0 * sin(_pulse_time * 13.0 + float(flame) * 1.7)
				draw_colored_polygon(PackedVector2Array([
					Vector2(fx - 7.0, HIT_Y - 36.0),
					Vector2(fx, HIT_Y - 36.0 - fh * flicker),
					Vector2(fx + 7.0, HIT_Y - 36.0),
				]), Color(ThemeFactoryScript.OVERDRIVE_FLAME, 0.72))

		if font != null:
			draw_string(font, Vector2(center - 30.0, 1238.0),
				str(ThemeFactoryScript.LANE_KEYS[lane]),
				HORIZONTAL_ALIGNMENT_CENTER, 60.0, 25, lane_color)


func _draw_notes() -> void:
	var travel := maxf(0.7, _beat_period * 4.0)
	for item: Variant in _notes:
		var note: Dictionary = item
		var lane := int(note.get("lane", 0))
		# A sustain that is currently held keeps its tail visible even though
		# its head has already been judged.
		var is_active_sustain: bool = _active_sustains[lane] == note
		if bool(note.get("judged", false)) and not is_active_sustain:
			continue
		var delta := float(note.get("time", 0.0)) - _run_time
		if delta > travel or (delta < -0.35 and not is_active_sustain):
			continue
		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var p := clampf(1.0 - delta / travel, 0.0, 1.0)
		var pv := pow(p, 1.85)
		var x := lerpf(_lane_center_top(lane), _lane_center_bottom(lane), pv)
		var y := lerpf(TOP_Y, HIT_Y, pv)
		var radius := lerpf(11.0, 27.0, pv)

		var duration := float(note.get("duration", 0.0))
		if duration >= 0.45:
			var end_time := float(note["time"]) + duration
			var end_p := clampf(1.0 - (end_time - _run_time) / travel, 0.0, 1.0)
			var end_pv := pow(end_p, 1.85)
			var end_x := lerpf(_lane_center_top(lane), _lane_center_bottom(lane), end_pv)
			var end_y := lerpf(TOP_Y, HIT_Y, end_pv)
			var tail_w := lerpf(7.0, 17.0, pv)
			var end_w := lerpf(5.0, 13.0, end_pv)
			draw_colored_polygon(PackedVector2Array([
				Vector2(x - tail_w, y),
				Vector2(x + tail_w, y),
				Vector2(end_x + end_w, end_y),
				Vector2(end_x - end_w, end_y),
			]), Color(lane_color, 0.24))
			# Vibrato beam: a bright zig-zag along the sustain body.
			var segments := 7
			var previous := Vector2(x, y)
			for segment in range(1, segments + 1):
				var ratio := float(segment) / float(segments)
				var point := Vector2(
					lerpf(x, end_x, ratio) + sin(ratio * TAU * 3.0 + _pulse_time * 11.0) * 6.0,
					lerpf(y, end_y, ratio)
				)
				draw_line(previous, point, Color(lane_color, 0.55), 2.0)
				previous = point

		draw_circle(Vector2(x, y), radius * 2.05, Color(lane_color, 0.10))
		draw_circle(Vector2(x, y), radius * 1.35, Color(lane_color, 0.28))
		draw_circle(Vector2(x, y), radius, lane_color)
		draw_circle(Vector2(x, y), radius * 0.45, Color(1, 1, 1, 0.96))


func _draw_particles() -> void:
	for item: Variant in _particles:
		var particle: Dictionary = item
		var ratio := clampf(float(particle["life"]) / float(particle["max"]), 0.0, 1.0)
		var color: Color = particle["color"]
		draw_circle(particle["pos"] as Vector2, float(particle["size"]) * ratio,
			Color(color, ratio))


func _draw_floating_texts() -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	for item: Variant in _floating_texts:
		var text_item: Dictionary = item
		var ratio := clampf(float(text_item["life"]) / float(text_item["max"]), 0.0, 1.0)
		var color: Color = text_item["color"]
		var pos: Vector2 = text_item["pos"]
		draw_string(font, pos, str(text_item["text"]),
			HORIZONTAL_ALIGNMENT_CENTER, 220.0, 23,
			Color(color, ratio))


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _star_thresholds() -> Array:
	if _game_state != null and _game_state.has_method("get_star_thresholds"):
		return _game_state.get_star_thresholds(get_song_id(), _difficulty)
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
