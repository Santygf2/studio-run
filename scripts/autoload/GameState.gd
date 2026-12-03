extends Node

## Global progression and collection state. Registered as the `GameState` autoload.

const SAVE_VERSION := 1
const MAX_LEVEL := 10
const BASE_SLOTS := 5
const MAX_SLOTS := 6
const COLLECTION_TOTAL := 20
const HALF_COLLECTION := 10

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

const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")

var level: int = 1
var xp: int = 0
var total_score: int = 0
var runs_completed: int = 0
var onboarding_completed: bool = false
var pieces_collected: Array[String] = []
var unlocked_coupons: Array[String] = []

var _pieces_by_id: Dictionary = {}
var _studios_by_id: Dictionary = {}


func _ready() -> void:
	load_state()


func load_state() -> void:
	_reset_in_memory()
	_ensure_catalogs_loaded()
	var data: Dictionary = SaveManagerScript.load_state()
	if data.is_empty():
		return

	xp = maxi(0, int(data.get("xp", 0)))
	level = _level_from_xp(xp)
	total_score = maxi(0, int(data.get("totalScore", 0)))
	runs_completed = maxi(0, int(data.get("runsCompleted", 0)))
	onboarding_completed = bool(data.get("onboardingCompleted", false))
	pieces_collected = _string_array(data.get("piecesCollected", []))
	unlocked_coupons = _string_array(data.get("unlockedCoupons", []))
	_reconcile_coupons()


func save_state() -> bool:
	return SaveManagerScript.save_state(to_dict())


func reset_progress(persist: bool = false) -> void:
	_reset_in_memory()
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


func apply_run_result(score: int, collected_pieces: Array = []) -> Dictionary:
	var previous_level := level
	total_score = maxi(0, total_score + maxi(0, score))
	runs_completed += 1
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


func _ensure_catalogs_loaded() -> void:
	if _pieces_by_id.is_empty():
		for item: Variant in _read_json_array(PIECES_PATH):
			if item is Dictionary:
				_pieces_by_id[str(item.get("id", ""))] = item
	if _studios_by_id.is_empty():
		for item: Variant in _read_json_array(STUDIOS_PATH):
			if item is Dictionary:
				_studios_by_id[str(item.get("id", ""))] = item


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
