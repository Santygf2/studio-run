extends Node

## Global progression and collection state. Registered as the `GameState` autoload.
##
## Guitar Flash Edition: the collection is made of 12 electric guitars and the
## progression is driven by the 6-song setlist. The original save key, the
## three real coupons and the RPG stats are preserved. Version-2/3 saves are
## sanitised on load: obsolete piece ids are dropped and the starter guitar is
## always unlocked.

const SAVE_VERSION := 3
const MAX_LEVEL := 10
const BASE_SLOTS := 5
const MAX_SLOTS := 6
const COLLECTION_TOTAL := 10
const HALF_COLLECTION := 5

const STARTER_PIECE_ID := "squier_tele_butterscotch"

## Fase 3B RPG stats. Every piece starts at level 1 and can reach level 10.
const STAT_NAMES := ["style", "sound", "ease", "precision"]
const STAT_MIN := 1
const STAT_MAX := 10
const STAT_DEFAULTS := {"style": 1, "sound": 1, "ease": 1, "precision": 1}

const COINS_PER_SCORE := 20.0
const UPGRADE_BASE_COST := 40
const UPGRADE_COST_STEP := 25

## Cumulative XP required to reach each level (index 0 = level 1).
const XP_THRESHOLDS := [0, 100, 250, 450, 700, 1000, 1400, 1900, 2500, 3200]

const GENRE_UNLOCK_LEVELS := {
	"rock": 1,
	"jazz": 5,
	"electronic": 8,
}
const STUDIO_REQUIRED_LEVEL := {
	"garage": 1,
	"club": 1,
	"studio_pro": 5,
}

const COUPON_RARE := "STUDIO-RARE-10"
const COUPON_LEGENDARY := "STUDIO-LEGEND-15"
const COUPON_HALF := "STUDIO-HALF-20"

const STUDIOS_PATH := "res://data/studios.json"
const PIECES_PATH := "res://data/pieces.json"
const SONGS_PATH := "res://data/songs.json"

## Difficulty score multipliers used by the star thresholds.
const DIFFICULTY_STAR_FACTOR := {
	"easy": 0.55,
	"normal": 1.0,
	"hard": 1.4,
	"expert": 1.9,
}

const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")

var level: int = 1
var xp: int = 0
var total_score: int = 0
var runs_completed: int = 0
var onboarding_completed: bool = false
var pieces_collected: Array[String] = []
var unlocked_coupons: Array[String] = []
var coins: int = 0
## piece_id -> {"style": int, "sound": int, "ease": int, "precision": int}
var piece_stats: Dictionary = {}
## Songs unlocked with coins (unlockCost > 0).
var unlocked_songs: Array[String] = []
## song_id -> { difficulty: best_stars (0..3) }
var song_stars: Dictionary = {}
## Graphics toggle: real HDR glow (default true on both Desktop & Web so Web matches Desktop; toggleable to Normal for low-end PCs).
var ultra_neon_glow: bool = true


func is_ultra_neon_glow() -> bool:
	return ultra_neon_glow


func set_ultra_neon_glow(enabled: bool) -> void:
	ultra_neon_glow = enabled

var _pieces_by_id: Dictionary = {}
var _studios_by_id: Dictionary = {}
var _songs_by_id: Dictionary = {}
var _song_order: Array[String] = []


func _ready() -> void:
	load_state()


func load_state() -> void:
	_reset_in_memory()
	_ensure_catalogs_loaded()
	var data: Dictionary = SaveManagerScript.load_state()
	if data.is_empty():
		_ensure_starter_piece()
		return
	load_from_dict(data)


## Applies a save payload in memory (no disk access). Missing fields fall back
## to their defaults so old saves remain playable.
func load_from_dict(data: Dictionary) -> void:
	_ensure_catalogs_loaded()
	if data.is_empty():
		_ensure_starter_piece()
		return
	xp = maxi(0, int(data.get("xp", 0)))
	level = _level_from_xp(xp)
	total_score = maxi(0, int(data.get("totalScore", 0)))
	runs_completed = maxi(0, int(data.get("runsCompleted", 0)))
	onboarding_completed = bool(data.get("onboardingCompleted", false))
	pieces_collected = _sanitize_piece_ids(data.get("piecesCollected", []))
	unlocked_coupons = _string_array(data.get("unlockedCoupons", []))
	coins = maxi(0, int(data.get("coins", 0)))
	piece_stats = _sanitize_piece_stats(data.get("pieceStats", {}))
	unlocked_songs = _sanitize_unlocked_songs(data.get("unlockedSongs", []))
	song_stars = _sanitize_song_stars(data.get("songStars", {}))
	_ensure_starter_piece()
	_reconcile_coupons()


func save_state() -> bool:
	return SaveManagerScript.save_state(to_dict())


func reset_progress(persist: bool = false) -> void:
	_reset_in_memory()
	_ensure_catalogs_loaded()
	_ensure_starter_piece()
	if persist:
		save_state()


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"level": level,
		"xp": xp,
		"totalScore": total_score,
		"runsCompleted": runs_completed,
		"onboardingCompleted": onboarding_completed,
		"piecesCollected": Array(pieces_collected),
		"unlockedCoupons": Array(unlocked_coupons),
		"coins": coins,
		"pieceStats": piece_stats.duplicate(true),
		"unlockedSongs": Array(unlocked_songs),
		"songStars": song_stars.duplicate(true),
	}


func add_xp(amount: int) -> int:
	xp = maxi(0, xp + maxi(0, amount))
	level = _level_from_xp(xp)
	return level


func xp_to_next_level() -> int:
	if level >= MAX_LEVEL:
		return 0
	return int(XP_THRESHOLDS[level]) - xp


func level_progress_ratio() -> float:
	if level >= MAX_LEVEL:
		return 1.0
	var floor_xp := int(XP_THRESHOLDS[level - 1])
	var next_xp := int(XP_THRESHOLDS[level])
	if next_xp <= floor_xp:
		return 1.0
	return clampf(float(xp - floor_xp) / float(next_xp - floor_xp), 0.0, 1.0)


func is_genre_unlocked(genre: String) -> bool:
	return level >= int(GENRE_UNLOCK_LEVELS.get(genre, 999))


func get_unlocked_genres() -> Array[String]:
	var result: Array[String] = []
	for genre: String in GENRE_UNLOCK_LEVELS.keys():
		if is_genre_unlocked(genre):
			result.append(genre)
	return result


func get_max_slots() -> int:
	return MAX_SLOTS if level >= MAX_LEVEL else BASE_SLOTS


func is_piece_collected(piece_id: String) -> bool:
	return pieces_collected.has(piece_id)


func is_studio_unlocked(studio_id: String) -> bool:
	_ensure_catalogs_loaded()
	if level < int(STUDIO_REQUIRED_LEVEL.get(studio_id, 1)):
		return false
	var studio: Dictionary = _studios_by_id.get(studio_id, {})
	if studio.is_empty():
		return false
	return total_score >= int(studio.get("unlockTotalScore", 0))


func get_studio_missing_score(studio_id: String) -> int:
	_ensure_catalogs_loaded()
	var studio: Dictionary = _studios_by_id.get(studio_id, {})
	if studio.is_empty():
		return 0
	var missing := int(studio.get("unlockTotalScore", 0)) - total_score
	return maxi(0, missing)


func get_studio(studio_id: String) -> Dictionary:
	_ensure_catalogs_loaded()
	return (_studios_by_id.get(studio_id, {}) as Dictionary).duplicate(true)


func get_piece(piece_id: String) -> Dictionary:
	_ensure_catalogs_loaded()
	return (_pieces_by_id.get(piece_id, {}) as Dictionary).duplicate(true)


func get_pieces() -> Array:
	_ensure_catalogs_loaded()
	var result: Array = []
	for piece: Variant in _read_json_array(PIECES_PATH):
		if piece is Dictionary:
			result.append((piece as Dictionary).duplicate(true))
	return result


func buy_piece(piece_id: String, persist: bool = true) -> Dictionary:
	_ensure_catalogs_loaded()
	var result := {
		"ok": false,
		"reason": "",
		"pieceId": piece_id,
		"coins": coins,
		"cost": 0,
		"coupons": [],
	}
	var piece: Dictionary = _pieces_by_id.get(piece_id, {})
	if piece.is_empty():
		result["reason"] = "unknown_piece"
		return result
	if pieces_collected.has(piece_id):
		result["ok"] = true
		result["reason"] = "already_owned"
		return result
	var cost := maxi(0, int(piece.get("priceCoins", 0)))
	result["cost"] = cost
	if coins < cost:
		result["reason"] = "insufficient_coins"
		return result
	coins -= cost
	var collect := collect_piece(piece, persist)
	result["ok"] = true
	result["reason"] = "purchased"
	result["coins"] = coins
	result["coupons"] = collect.get("coupons", [])
	return result


func collect_piece(piece: Dictionary, persist: bool = true) -> Dictionary:
	var is_new := false
	var piece_id := str(piece.get("id", ""))
	if not piece_id.is_empty() and not pieces_collected.has(piece_id):
		pieces_collected.append(piece_id)
		is_new = true

	var newly_unlocked := _check_coupon_unlocks(str(piece.get("rarity", "")).to_upper())
	if persist:
		save_state()

	return {
		"isNew": is_new,
		"coupons": newly_unlocked,
		"totalCollected": pieces_collected.size(),
	}


# ---------------------------------------------------------------------------
# Setlist: songs, star records and song rewards
# ---------------------------------------------------------------------------

func get_songs() -> Array:
	_ensure_catalogs_loaded()
	var result: Array = []
	for song_id: String in _song_order:
		var song: Dictionary = _songs_by_id.get(song_id, {})
		if not song.is_empty():
			result.append(song.duplicate(true))
	return result


func get_song(song_id: String) -> Dictionary:
	_ensure_catalogs_loaded()
	return (_songs_by_id.get(song_id, {}) as Dictionary).duplicate(true)


func get_song_ids() -> Array[String]:
	_ensure_catalogs_loaded()
	return _song_order.duplicate()


func is_song_unlocked(song_id: String) -> bool:
	_ensure_catalogs_loaded()
	return not (_songs_by_id.get(song_id, {}) as Dictionary).is_empty()


## Buys a coin-locked song. Returns `{ok, reason, coins, songId}`.
func unlock_song(song_id: String) -> Dictionary:
	_ensure_catalogs_loaded()
	var result := {
		"ok": false,
		"reason": "",
		"songId": song_id,
		"coins": coins,
		"cost": 0,
	}
	var song: Dictionary = _songs_by_id.get(song_id, {})
	if song.is_empty():
		result["reason"] = "unknown_song"
		return result
	if unlocked_songs.has(song_id) or int(song.get("unlockCost", 0)) <= 0:
		result["ok"] = true
		result["reason"] = "already_unlocked"
		return result
	if level < int(song.get("unlockLevel", 1)):
		result["reason"] = "level"
		return result
	var cost := int(song.get("unlockCost", 0))
	result["cost"] = cost
	if coins < cost:
		result["reason"] = "insufficient_coins"
		return result
	coins -= cost
	unlocked_songs.append(song_id)
	save_state()
	result["ok"] = true
	result["reason"] = "unlocked"
	result["coins"] = coins
	return result


func get_song_stars(song_id: String, difficulty: String) -> int:
	var per_song: Variant = song_stars.get(song_id, {})
	if not per_song is Dictionary:
		return 0
	return clampi(int((per_song as Dictionary).get(difficulty, 0)), 0, 3)


func get_best_song_stars(song_id: String) -> int:
	var per_song: Variant = song_stars.get(song_id, {})
	if not per_song is Dictionary:
		return 0
	var best := 0
	for value: Variant in (per_song as Dictionary).values():
		best = maxi(best, clampi(int(value), 0, 3))
	return best


## Published duration modes for a song. Falls back to full-only for legacy data.
func get_song_modes(song_id: String) -> Array[String]:
	var song: Dictionary = get_song(song_id)
	var raw: Variant = song.get("modes", ["full"])
	var result: Array[String] = []
	if raw is Array:
		for value: Variant in raw:
			result.append(str(value))
	if result.is_empty():
		result.append("full")
	return result


func get_default_mode(song_id: String) -> String:
	var song: Dictionary = get_song(song_id)
	var mode := str(song.get("defaultMode", "full"))
	return "short" if mode == "short" else "full"


## Audible length of a song for `mode` ("full" by default).
func get_song_duration(song_id: String, mode: String = "full") -> float:
	var song: Dictionary = get_song(song_id)
	if mode == "short":
		return maxf(0.0, float(song.get(
			"shortDuration", song.get("duration", 65.0)
		)))
	return maxf(0.0, float(song.get(
		"fullDuration", song.get("duration", 65.0)
	)))


## Per-song thresholds scaled by difficulty and duration mode.
## Returns [1 star, 2 stars, 3 stars].
func get_star_thresholds(song_id: String, difficulty: String,
		mode: String = "full") -> Array:
	var song: Dictionary = get_song(song_id)
	var raw: Variant = song.get("starThresholds", [16000, 34000, 58000])
	if mode == "short" and song.has("shortStarThresholds"):
		raw = song.get("shortStarThresholds")
	var factor := float(DIFFICULTY_STAR_FACTOR.get(difficulty, 1.0))
	var result: Array = []
	var tier_scales := [1.0, 1.35, 2.85]
	if raw is Array:
		for idx in range((raw as Array).size()):
			var t_scale := float(tier_scales[idx]) if idx < tier_scales.size() else 2.85
			result.append(float((raw as Array)[idx]) * factor * t_scale)
	if result.is_empty():
		result = [16000.0 * factor, 34000.0 * factor * 1.35, 58000.0 * factor * 2.85]
	return result


func compute_stars(score: int, song_id: String, difficulty: String,
		mode: String = "full") -> int:
	var thresholds: Array = get_star_thresholds(song_id, difficulty, mode)
	var stars := 0
	for index in range(thresholds.size()):
		if score >= int(round(float(thresholds[index]))):
			stars = index + 1
	return clampi(stars, 0, 3)


## Applies a finished song: score, coins, XP, best stars and the reward guitar.
## `mode` records which duration master was played ("full" by default).
func record_song_result(song_id: String, difficulty: String,
		score: int, stars: int, mode: String = "full",
		extra_coins: int = 0, extra_xp: int = 0) -> Dictionary:
	var previous_level := level
	var per_song: Variant = song_stars.get(song_id, {})
	if not per_song is Dictionary:
		per_song = {}
	var previous_stars := clampi(int((per_song as Dictionary).get(difficulty, 0)), 0, 3)
	var final_stars := clampi(maxi(stars, previous_stars), 0, 3)
	(per_song as Dictionary)[difficulty] = final_stars
	song_stars[song_id] = per_song

	total_score = maxi(0, total_score + maxi(0, score))
	runs_completed += 1
	var coins_gained := maxi(0, int(round(float(score) / COINS_PER_SCORE)) + maxi(0, extra_coins))
	coins += coins_gained
	var xp_gained := maxi(0, int(round(float(score) / 10.0)) + maxi(0, extra_xp))
	add_xp(xp_gained)

	var new_pieces: Array[String] = []
	var new_coupons: Array[String] = []
	if final_stars >= 1:
		var song: Dictionary = get_song(song_id)
		var reward_id := str(song.get("rewardPieceId", ""))
		if not reward_id.is_empty() and not pieces_collected.has(reward_id):
			var piece: Dictionary = get_piece(reward_id)
			if not piece.is_empty():
				var collect := collect_piece(piece, false)
				if bool(collect.get("isNew", false)):
					new_pieces.append(reward_id)
				for code: Variant in collect.get("coupons", []):
					var code_text := str(code)
					if not new_coupons.has(code_text):
						new_coupons.append(code_text)

	save_state()
	return {
		"songId": song_id,
		"difficulty": difficulty,
		"mode": mode,
		"score": score,
		"stars": final_stars,
		"previousStars": previous_stars,
		"isNewBest": final_stars > previous_stars,
		"xpGained": xp_gained,
		"coinsGained": coins_gained,
		"coins": coins,
		"level": level,
		"leveledUp": level > previous_level,
		"newPieces": new_pieces,
		"newCoupons": new_coupons,
		"totalScore": total_score,
	}


# ---------------------------------------------------------------------------
# Fase 3B — coins and piece stat upgrades
# ---------------------------------------------------------------------------

## Adds coins (earned by playing or granted by the UI) and returns the balance.
func add_coins(amount: int, persist: bool = false) -> int:
	coins = maxi(0, coins + amount)
	if persist:
		save_state()
	return coins


## Cost to move a stat from `current_level` to `current_level + 1`.
## Level 10 returns 0 because the stat is already maxed.
func get_upgrade_cost(current_level: int) -> int:
	var level_clamped := clampi(current_level, STAT_MIN, STAT_MAX)
	if level_clamped >= STAT_MAX:
		return 0
	return UPGRADE_BASE_COST + (level_clamped - STAT_MIN) * UPGRADE_COST_STEP


## Read-only snapshot of a piece's four stats (always a fresh dictionary).
func get_piece_stats(piece_id: String) -> Dictionary:
	var stored: Variant = piece_stats.get(piece_id, {})
	var result := STAT_DEFAULTS.duplicate(true)
	if stored is Dictionary:
		for stat_name: String in STAT_NAMES:
			result[stat_name] = clampi(
				int((stored as Dictionary).get(stat_name, STAT_MIN)),
				STAT_MIN,
				STAT_MAX
			)
	return result


func get_piece_stat_level(piece_id: String, stat_name: String) -> int:
	if not STAT_NAMES.has(stat_name):
		return STAT_MIN
	return int(get_piece_stats(piece_id).get(stat_name, STAT_MIN))


## Upgrades one stat if the player can afford it.
##
## Returns a result dictionary: `ok`, `reason`, `pieceId`, `stat`, `level`,
## `cost`, `coins` and `previousLevel`. `persist=false` keeps tests/UI previews
## from touching the save file.
func upgrade_piece_stat(piece_id: String, stat_name: String,
		persist: bool = true) -> Dictionary:
	var result := {
		"ok": false,
		"reason": "",
		"pieceId": piece_id,
		"stat": stat_name,
		"level": STAT_MIN,
		"previousLevel": STAT_MIN,
		"cost": 0,
		"coins": coins,
	}
	if piece_id.is_empty() or not STAT_NAMES.has(stat_name):
		result["reason"] = "invalid_stat"
		return result

	var current_level := get_piece_stat_level(piece_id, stat_name)
	var cost := get_upgrade_cost(current_level)
	result["level"] = current_level
	result["previousLevel"] = current_level
	result["cost"] = cost

	if current_level >= STAT_MAX:
		result["reason"] = "max_level"
		return result
	if coins < cost:
		result["reason"] = "insufficient_coins"
		return result

	coins -= cost
	var stats := get_piece_stats(piece_id)
	stats[stat_name] = current_level + 1
	piece_stats[piece_id] = stats
	if persist:
		save_state()

	result["ok"] = true
	result["reason"] = "upgraded"
	result["level"] = current_level + 1
	result["coins"] = coins
	return result


# ---------------------------------------------------------------------------
# Fase 3B — RPG modifiers consumed by the rhythm game
# ---------------------------------------------------------------------------

## Style: point multiplier.
func get_style_multiplier(piece_id: String) -> float:
	var style := get_piece_stat_level(piece_id, "style")
	return 1.0 + float(style - STAT_MIN) * 0.12


## Sound: extra bonus applied to PERFECT hits.
func get_perfect_bonus(piece_id: String) -> float:
	var sound := get_piece_stat_level(piece_id, "sound")
	return 1.0 + float(sound - STAT_MIN) * 0.15


## Ease to Play: hit windows in milliseconds.
func get_hit_window_ms(piece_id: String) -> Dictionary:
	var ease_level := get_piece_stat_level(piece_id, "ease")
	return {
		"perfect_ms": 65.0 + float(ease_level - STAT_MIN) * 5.0,
		"good_ms": 135.0 + float(ease_level - STAT_MIN) * 8.0,
	}


## Precision: multiplier applied to Crowd Meter damage on a miss
## (floored at 0.4 so a maxed piece still takes 40% of the damage).
func get_precision_damage_multiplier(piece_id: String) -> float:
	var precision := get_piece_stat_level(piece_id, "precision")
	return maxf(0.4, 1.0 - float(precision - STAT_MIN) * 0.06)


## Convenience aggregate used by the run scene and tests.
func get_stat_modifiers(piece_id: String) -> Dictionary:
	var windows := get_hit_window_ms(piece_id)
	return {
		"styleMultiplier": get_style_multiplier(piece_id),
		"perfectBonus": get_perfect_bonus(piece_id),
		"perfectWindowMs": float(windows["perfect_ms"]),
		"goodWindowMs": float(windows["good_ms"]),
		"missDamageMultiplier": get_precision_damage_multiplier(piece_id),
	}


func apply_run_result(score: int, collected_pieces: Array = []) -> Dictionary:
	var previous_level := level
	total_score = maxi(0, total_score + maxi(0, score))
	runs_completed += 1
	var coins_gained := maxi(0, int(round(float(score) / COINS_PER_SCORE)))
	coins += coins_gained
	var xp_gained := maxi(0, int(round(float(score) / 10.0)))
	add_xp(xp_gained)

	var new_coupons: Array[String] = []
	var new_pieces: Array[String] = []
	for item: Variant in collected_pieces:
		if not item is Dictionary:
			continue
		var result := collect_piece(item, false)
		if bool(result["isNew"]):
			new_pieces.append(str(item.get("id", "")))
		for code: String in result["coupons"]:
			if not new_coupons.has(code):
				new_coupons.append(code)

	save_state()
	return {
		"xpGained": xp_gained,
		"coinsGained": coins_gained,
		"coins": coins,
		"level": level,
		"leveledUp": level > previous_level,
		"newPieces": new_pieces,
		"newCoupons": new_coupons,
		"totalScore": total_score,
	}


func _reset_in_memory() -> void:
	level = 1
	xp = 0
	total_score = 0
	runs_completed = 0
	onboarding_completed = false
	pieces_collected.clear()
	unlocked_coupons.clear()
	coins = 0
	piece_stats.clear()
	unlocked_songs.clear()
	song_stars.clear()


func _level_from_xp(value: int) -> int:
	var result := 1
	for i in range(1, XP_THRESHOLDS.size()):
		if value >= int(XP_THRESHOLDS[i]):
			result = i + 1
	return clampi(result, 1, MAX_LEVEL)


func _check_coupon_unlocks(rarity: String) -> Array[String]:
	var newly: Array[String] = []
	if rarity == "RARE" and _unlock_coupon(COUPON_RARE):
		newly.append(COUPON_RARE)
	if rarity == "LEGENDARY" and _unlock_coupon(COUPON_LEGENDARY):
		newly.append(COUPON_LEGENDARY)
	if pieces_collected.size() >= HALF_COLLECTION and _unlock_coupon(COUPON_HALF):
		newly.append(COUPON_HALF)
	return newly


func _unlock_coupon(code: String) -> bool:
	if unlocked_coupons.has(code):
		return false
	unlocked_coupons.append(code)
	return true


func _reconcile_coupons() -> void:
	# Keeps coupons consistent for saves created before a coupon rule existed.
	for piece_id: String in pieces_collected:
		var piece: Dictionary = _pieces_by_id.get(piece_id, {})
		var rarity := str(piece.get("rarity", "")).to_upper()
		if rarity == "RARE":
			_unlock_coupon(COUPON_RARE)
		elif rarity == "LEGENDARY":
			_unlock_coupon(COUPON_LEGENDARY)
	if pieces_collected.size() >= HALF_COLLECTION:
		_unlock_coupon(COUPON_HALF)


func _ensure_starter_piece() -> void:
	if not _pieces_by_id.has(STARTER_PIECE_ID):
		return
	if not pieces_collected.has(STARTER_PIECE_ID):
		pieces_collected.append(STARTER_PIECE_ID)


func _ensure_catalogs_loaded() -> void:
	if _pieces_by_id.is_empty():
		for item: Variant in _read_json_array(PIECES_PATH):
			if item is Dictionary:
				_pieces_by_id[str(item.get("id", ""))] = item
	if _studios_by_id.is_empty():
		for item: Variant in _read_json_array(STUDIOS_PATH):
			if item is Dictionary:
				_studios_by_id[str(item.get("id", ""))] = item
	if _songs_by_id.is_empty():
		_song_order.clear()
		for item: Variant in _read_json_array(SONGS_PATH):
			if not item is Dictionary:
				continue
			var song: Dictionary = item
			var song_id := str(song.get("songId", ""))
			if song_id.is_empty():
				continue
			_songs_by_id[song_id] = song
			_song_order.append(song_id)


func _read_json_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		push_error("GameState: missing data file %s." % path)
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("GameState: cannot read %s." % path)
		return []
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Array:
		return parsed
	push_error("GameState: %s must contain a JSON array." % path)
	return []


func _string_array(value: Variant) -> Array[String]:
	var result: Array[String] = []
	if value is Array:
		for item: Variant in value:
			result.append(str(item))
	return result


## Clamps and normalises the `pieceStats` payload read from disk.
func _sanitize_piece_stats(value: Variant) -> Dictionary:
	var result: Dictionary = {}
	if not value is Dictionary:
		return result
	for piece_id: Variant in (value as Dictionary).keys():
		var raw: Variant = (value as Dictionary)[piece_id]
		if not raw is Dictionary:
			continue
		var stats := STAT_DEFAULTS.duplicate(true)
		for stat_name: String in STAT_NAMES:
			stats[stat_name] = clampi(
				int((raw as Dictionary).get(stat_name, STAT_MIN)),
				STAT_MIN,
				STAT_MAX
			)
		result[str(piece_id)] = stats
	return result


## Drops obsolete ids from old saves and guarantees the starter guitar.
func _sanitize_piece_ids(value: Variant) -> Array[String]:
	var result: Array[String] = []
	if value is Array:
		for item: Variant in value:
			var piece_id := str(item)
			if _pieces_by_id.has(piece_id) and not result.has(piece_id):
				result.append(piece_id)
	if _pieces_by_id.has(STARTER_PIECE_ID) and not result.has(STARTER_PIECE_ID):
		result.append(STARTER_PIECE_ID)
	return result


func _sanitize_unlocked_songs(value: Variant) -> Array[String]:
	var result: Array[String] = []
	if value is Array:
		for item: Variant in value:
			var song_id := str(item)
			if _songs_by_id.has(song_id) and not result.has(song_id):
				result.append(song_id)
	return result


func _sanitize_song_stars(value: Variant) -> Dictionary:
	var result: Dictionary = {}
	if not value is Dictionary:
		return result
	for song_id: Variant in (value as Dictionary).keys():
		var song_id_text := str(song_id)
		if not _songs_by_id.has(song_id_text):
			continue
		var raw: Variant = (value as Dictionary)[song_id]
		if not raw is Dictionary:
			continue
		var song: Dictionary = _songs_by_id[song_id_text]
		var difficulties: Variant = song.get("difficulties", [])
		var per_song: Dictionary = {}
		for difficulty: Variant in (raw as Dictionary).keys():
			var difficulty_text := str(difficulty)
			if not difficulties is Array or not (difficulties as Array).has(difficulty_text):
				continue
			per_song[difficulty_text] = clampi(
				int((raw as Dictionary)[difficulty]), 0, 3
			)
		if not per_song.is_empty():
			result[song_id_text] = per_song
	return result
