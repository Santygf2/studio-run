extends SceneTree

## Headless verification for Fase 1.
## Run: godot --headless --script res://tools/test_fase1.gd
## Exit code 0 = all checks passed, 1 = failures.

const SeedRngScript = preload("res://scripts/core/SeedRng.gd")
const ScoreCalculatorScript = preload("res://scripts/core/ScoreCalculator.gd")
const SaveManagerScript = preload("res://scripts/core/SaveManager.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")

const PIECES_PATH := "res://data/pieces.json"
const STUDIOS_PATH := "res://data/studios.json"

const SAVE_PATH := "user://save.json"

var _checks := 0
var _failures: Array[String] = []
var _had_save := false
var _save_backup := ""


func _init() -> void:
	_backup_existing_save()
	print("== Studio Run - Fase 1 tests ==")
	var rng_probe = SeedRngScript.new(1)
	_check(rng_probe != null, "SeedRng.gd compiles")
	var score_probe = ScoreCalculatorScript.new()
	_check(score_probe != null, "ScoreCalculator.gd compiles")
	var save_probe = SaveManagerScript.new()
	_check(save_probe != null, "SaveManager.gd compiles")
	_test_data_integrity()
	_test_seed_rng()
	_test_score_calculator()
	_test_save_manager()
	_test_game_state()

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


func _test_data_integrity() -> void:
	print("\n[data] studios.json / pieces.json")
	var studios: Variant = _read_json(STUDIOS_PATH)
	var pieces: Variant = _read_json(PIECES_PATH)

	_check(studios is Array, "studios.json is a JSON array")
	_check(pieces is Array, "pieces.json is a JSON array")
	if not studios is Array or not pieces is Array:
		return

	_eq(studios.size(), 3, "exactly 3 studios")
	_eq(pieces.size(), 20, "exactly 20 pieces")

	var studio_ids: Array[String] = []
	for studio: Variant in studios:
		_check(studio is Dictionary, "studio entry is an object")
		if not studio is Dictionary:
			continue
		for field: String in ["id", "name", "rooms", "cardsPerRoom", "unlockTotalScore", "enableBrokenPieces", "enableMixRoom", "noiseStartRoom"]:
			_check(studio.has(field), "studio has field '%s'" % field)
		studio_ids.append(str(studio.get("id", "")))
	_eq(studio_ids, ["garage", "club", "studio_pro"], "studio ids and order")

	var expected_studios := {
		"garage": [3, 3, 0, false, false, 4],
		"club": [4, 3, 250, true, false, 4],
		"studio_pro": [5, 4, 800, true, true, 4],
	}
	for studio: Variant in studios:
		if not studio is Dictionary:
			continue
		var expected: Array = expected_studios.get(str(studio.get("id", "")), [])
		if expected.is_empty():
			continue
		_eq(int(studio["rooms"]), expected[0], "%s rooms" % studio["id"])
		_eq(int(studio["cardsPerRoom"]), expected[1], "%s cardsPerRoom" % studio["id"])
		_eq(int(studio["unlockTotalScore"]), expected[2], "%s unlockTotalScore" % studio["id"])
		_eq(bool(studio["enableBrokenPieces"]), expected[3], "%s enableBrokenPieces" % studio["id"])
		_eq(bool(studio["enableMixRoom"]), expected[4], "%s enableMixRoom" % studio["id"])
		_eq(int(studio["noiseStartRoom"]), expected[5], "%s noiseStartRoom" % studio["id"])

	var ids := {}
	var genres := {}
	var layers := {}
	var rarities := {}
	var levels := {}
	var slugs := {}
	var rarity_scores := {"COMMON": 10, "UNCOMMON": 25, "RARE": 50, "LEGENDARY": 100}
	var required_fields := ["id", "name", "genre", "layer", "rarity", "baseScore", "isStrongVolume", "unlockLevel", "productSlug"]

	for piece: Variant in pieces:
		_check(piece is Dictionary, "piece entry is an object")
		if not piece is Dictionary:
			continue
		for field: String in required_fields:
			_check(piece.has(field), "piece has field '%s'" % field)
		if not piece.has_all(required_fields):
			continue

		var piece_id := str(piece["id"])
		_check(not ids.has(piece_id), "piece id unique: %s" % piece_id)
		ids[piece_id] = true

		var genre := str(piece["genre"])
		var layer := str(piece["layer"])
		var rarity := str(piece["rarity"])
		var level := int(piece["unlockLevel"])
		var slug := str(piece["productSlug"])
		genres[genre] = true
		layers[layer] = true
		rarities[rarity] = true
		levels[level] = true

		_check(["rock", "jazz", "electronic"].has(genre), "%s genre is valid" % piece_id)
		_check(["bass", "rhythm", "lead", "arpeggio", "fx"].has(layer), "%s layer is valid" % piece_id)
		_check(rarity_scores.has(rarity), "%s rarity is valid" % piece_id)
		_check(level >= 1 and level <= 10, "%s unlockLevel in 1..10" % piece_id)
		_check(typeof(piece["isStrongVolume"]) == TYPE_BOOL, "%s isStrongVolume is bool" % piece_id)
		_eq(int(piece["baseScore"]), int(rarity_scores.get(rarity, -1)), "%s baseScore matches rarity" % piece_id)
		_check(not slug.is_empty(), "%s productSlug is not empty" % piece_id)
		_check(not slugs.has(slug), "%s productSlug is unique" % piece_id)
		_check(slug == slug.to_lower() and not slug.contains(" "), "%s productSlug is a slug" % piece_id)
		slugs[slug] = true

	_eq(genres.size(), 3, "all 3 genres used")
	_eq(layers.size(), 5, "all 5 layers used")
	_eq(rarities.size(), 4, "all 4 rarities used")
	var sorted_levels: Array = levels.keys()
	sorted_levels.sort()
	_eq(sorted_levels, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], "unlockLevel covers 1..10")


func _test_seed_rng() -> void:
	print("\n[SeedRng] determinism and card generation")
	var pieces: Variant = _read_json(PIECES_PATH)
	if not pieces is Array:
		return

	var genres := ["rock", "jazz", "electronic"]
	var cards_a := SeedRngScript.new(424242).generate_room_cards(pieces, 3, 2, 10, genres, 0.0)
	var cards_b := SeedRngScript.new(424242).generate_room_cards(pieces, 3, 2, 10, genres, 0.0)
	var cards_c := SeedRngScript.new(987654).generate_room_cards(pieces, 3, 2, 10, genres, 0.0)
	var ids_a := _card_ids(cards_a)
	var ids_b := _card_ids(cards_b)
	var ids_c := _card_ids(cards_c)

	_eq(ids_a, ids_b, "same seed produces the same cards")
	_eq(JSON.stringify(cards_a), JSON.stringify(cards_b), "same seed produces identical card data")
	_check(ids_a != ids_c, "different seeds produce a different card set")

	_eq(cards_a.size(), 3, "room card count respected")
	var unique := {}
	for card: Dictionary in cards_a:
		unique[str(card["id"])] = true
		_check(genres.has(str(card["genre"])), "card genre is unlocked: %s" % card["id"])
		_check(int(card["unlockLevel"]) <= 10, "card respects player level: %s" % card["id"])
		_check(card.has("isBroken"), "card includes isBroken")
	_eq(unique.size(), 3, "cards are unique within a room")

	var level_one_cards := SeedRngScript.new(7).generate_room_cards(pieces, 3, 1, 1, ["rock"], 0.0)
	_eq(level_one_cards.size(), 3, "level 1 rock room has 3 eligible cards")
	for card: Dictionary in level_one_cards:
		_eq(str(card["genre"]), "rock", "level 1 card is rock: %s" % card["id"])
		_check(int(card["unlockLevel"]) <= 1, "level 1 card respects unlockLevel: %s" % card["id"])

	var broken_cards := SeedRngScript.new(99).generate_room_cards(pieces, 3, 1, 10, genres, 1.0)
	var all_broken := true
	for card: Dictionary in broken_cards:
		all_broken = all_broken and bool(card["isBroken"])
	_check(all_broken, "broken chance 1.0 marks every card broken")

	var room_1 := SeedRngScript.new(424242).generate_room_cards(pieces, 3, 1, 10, genres, 0.0)
	var room_2 := SeedRngScript.new(424242).generate_room_cards(pieces, 3, 2, 10, genres, 0.0)
	_check(_card_ids(room_1) != _card_ids(room_2), "different rooms derive different card sequences")


func _test_score_calculator() -> void:
	print("\n[ScoreCalculator] formula cases")
	var garage := {"rooms": 3, "noiseStartRoom": 4}
	var studio_5 := {"rooms": 5, "noiseStartRoom": 4}

	var normal := [
		_piece("rock", "COMMON", 10),
		_piece("rock", "COMMON", 10),
		_piece("rock", "COMMON", 10),
	]
	var result: Dictionary = ScoreCalculatorScript.calculate(normal, garage, 1)
	_eq(result["total"], 30, "only normal pieces: 30")
	_approx(result["fusionBonus"], 0.0, "no fusion bonus with one genre")
	_approx(result["rarityBonus"], 0.0, "no rarity bonus with commons")
	_approx(result["volumeFactor"], 1.0, "rooms 1-3 use volume factor 1.0")
	_eq(result["coherencePenalty"], 0, "no penalty without broken pieces")

	var fusion := [
		_piece("rock", "COMMON", 10),
		_piece("electronic", "COMMON", 10),
	]
	result = ScoreCalculatorScript.calculate(fusion, garage, 1)
	_approx(result["fusionBonus"], 0.20, "fusion bonus with 2 genres")
	_eq(result["total"], 24, "fusion: 20 * 1.20 = 24")

	var rarity := [
		_piece("rock", "COMMON", 10),
		_piece("rock", "RARE", 50),
	]
	result = ScoreCalculatorScript.calculate(rarity, garage, 1)
	_approx(result["rarityBonus"], 0.10, "RARE adds 10%")
	_eq(result["total"], 66, "RARE: 60 * 1.10 = 66")

	var legendary := [
		_piece("rock", "COMMON", 10),
		_piece("rock", "RARE", 50),
		_piece("rock", "LEGENDARY", 100),
	]
	result = ScoreCalculatorScript.calculate(legendary, garage, 1)
	_approx(result["rarityBonus"], 0.35, "RARE + LEGENDARY add 35%")
	_eq(result["total"], 216, "rarity: 160 * 1.35 = 216")

	var broken_inside := [
		_piece("rock", "COMMON", 10),
		_piece("rock", "RARE", 50, true),
	]
	result = ScoreCalculatorScript.calculate(broken_inside, garage, 1)
	_approx(result["base"], 85.0, "broken piece contributes base * 1.5")
	_eq(result["coherencePenalty"], 0, "broken piece inside dominant genre has no penalty")
	_eq(result["total"], 94, "broken inside: round(85 * 1.10) = 94")

	var broken_outside := [
		_piece("rock", "COMMON", 10),
		_piece("jazz", "RARE", 50, true),
	]
	result = ScoreCalculatorScript.calculate(broken_outside, garage, 1)
	_eq(result["dominantGenre"], "rock", "dominant genre detected")
	_eq(result["coherencePenalty"], 5, "broken piece outside dominant genre costs 5")
	_eq(result["total"], 107, "broken outside: round(85 * 1.20 * 1.10 - 5) = 107")

	for strong_count in range(3):
		var selected: Array = []
		for _i in range(3):
			selected.append(_piece("rock", "COMMON", 10, false, _i < strong_count))
		result = ScoreCalculatorScript.calculate(selected, studio_5, 4)
		var expected_factor := 0.6 + 0.2 * strong_count
		_approx(result["volumeFactor"], expected_factor, "room 4+ volumeFactor with %d strong" % strong_count)
		_eq(result["total"], int(round(30.0 * expected_factor)), "room 4+ total with %d strong" % strong_count)

	result = ScoreCalculatorScript.calculate(normal, studio_5, 3)
	_approx(result["volumeFactor"], 1.0, "room 3 keeps volume factor 1.0 in a 5-room studio")
	result = ScoreCalculatorScript.calculate(normal, garage, 4)
	_approx(result["volumeFactor"], 1.0, "garage has no room 4 noise")

	var no_strong := [
		_piece("rock", "COMMON", 10),
		_piece("rock", "COMMON", 10),
	]
	result = ScoreCalculatorScript.calculate(no_strong, studio_5, 5)
	_approx(result["volumeFactor"], 0.6, "0 strong in room 4+ floors volume at 0.6")


func _test_save_manager() -> void:
	print("\n[SaveManager] persistence")
	_eq(SaveManagerScript.SAVE_PATH, "user://save.json", "native save path is user://save.json")
	_eq(SaveManagerScript.WEB_STORAGE_KEY, "mansion-instrumental:studio-run:v1", "web localStorage key is correct")
	SaveManagerScript.delete_save()
	var probe := {"probe": 42, "nested": {"ok": true}}
	_check(SaveManagerScript.save_state(probe), "save_state writes native save")
	_check(FileAccess.file_exists("user://save.json"), "user://save.json exists")
	var loaded: Dictionary = SaveManagerScript.load_state()
	_eq(int(loaded.get("probe", -1)), 42, "load_state reads saved value")
	_check(bool(loaded.get("nested", {}).get("ok", false)), "load_state preserves nested data")
	_eq(int(loaded.get("version", 0)), 1, "save payload includes version")


func _test_game_state() -> void:
	print("\n[GameState] levels, unlocks, coupons, save/load")
	var gs = GameStateScript.new()
	if gs == null:
		_fail("GameState.gd does not compile")
		return
	SaveManagerScript.delete_save()
	gs.reset_progress(false)

	_eq(gs.level, 1, "starts at level 1")
	_eq(gs.get_unlocked_genres(), ["rock"], "level 1 unlocks rock only")
	_eq(gs.get_max_slots(), 5, "level 1 max slots is 5")
	_check(gs.is_studio_unlocked("garage"), "garage always unlocked")
	_check(not gs.is_studio_unlocked("club"), "club locked without score")
	_check(not gs.is_studio_unlocked("studio_pro"), "studio_pro locked at level 1")

	for target_level in range(2, 11):
		var needed: int = int(GameStateScript.XP_THRESHOLDS[target_level - 1]) - gs.xp
		gs.add_xp(needed)
		_eq(gs.level, target_level, "reaches level %d" % target_level)
		if target_level == 4:
			_check(not gs.is_genre_unlocked("jazz"), "jazz locked at level 4")
			_check(not gs.is_genre_unlocked("electronic"), "electronic locked at level 4")
		if target_level == 5:
			_check(gs.is_genre_unlocked("jazz"), "jazz unlocked at level 5")
			_check(not gs.is_genre_unlocked("electronic"), "electronic still locked at level 5")
			gs.total_score = 800
			_check(gs.is_studio_unlocked("studio_pro"), "studio_pro unlocks at level 5 with score")
			gs.total_score = 0
		if target_level == 8:
			_check(gs.is_genre_unlocked("electronic"), "electronic unlocked at level 8")
		if target_level == 9:
			_eq(gs.get_max_slots(), 5, "max slots stays 5 at level 9")
		if target_level == 10:
			_eq(gs.get_max_slots(), 6, "level 10 unlocks max slots 6")

	gs.reset_progress(false)
	gs.total_score = 250
	_check(gs.is_studio_unlocked("club"), "club unlocks at 250 total score")
	gs.total_score = 249
	_check(not gs.is_studio_unlocked("club"), "club stays locked at 249")

	gs.reset_progress(false)
	var rare_result: Dictionary = gs.collect_piece({"id": "probe_rare", "rarity": "RARE"}, false)
	_check(rare_result["coupons"].has("STUDIO-RARE-10"), "first RARE unlocks STUDIO-RARE-10")
	var legend_result: Dictionary = gs.collect_piece({"id": "probe_legend", "rarity": "LEGENDARY"}, false)
	_check(legend_result["coupons"].has("STUDIO-LEGEND-15"), "first LEGENDARY unlocks STUDIO-LEGEND-15")
	_check(not gs.collect_piece({"id": "probe_legend", "rarity": "LEGENDARY"}, false)["coupons"].has("STUDIO-LEGEND-15"), "coupon is not granted twice")

	var half_unlocked := false
	for i in range(8):
		var result: Dictionary = gs.collect_piece({"id": "probe_common_%d" % i, "rarity": "COMMON"}, false)
		if result["coupons"].has("STUDIO-HALF-20"):
			half_unlocked = true
	_check(half_unlocked, "10/20 collected unlocks STUDIO-HALF-20")
	_eq(gs.pieces_collected.size(), 10, "10 probe pieces collected")

	gs.onboarding_completed = true
	gs.total_score = 4321
	gs.add_xp(1500)
	_check(gs.save_state(), "GameState.save_state succeeds")
	var reloaded = GameStateScript.new()
	reloaded.load_state()
	_eq(reloaded.level, gs.level, "save/load preserves level")
	_eq(reloaded.xp, gs.xp, "save/load preserves xp")
	_eq(reloaded.total_score, 4321, "save/load preserves total score")
	_eq(reloaded.pieces_collected.size(), 10, "save/load preserves collection")
	_check(reloaded.onboarding_completed, "save/load preserves onboarding flag")
	_check(reloaded.unlocked_coupons.has("STUDIO-RARE-10"), "save/load preserves coupon")
	_check(reloaded.unlocked_coupons.has("STUDIO-LEGEND-15"), "save/load preserves legendary coupon")
	_check(reloaded.unlocked_coupons.has("STUDIO-HALF-20"), "save/load preserves half coupon")

	var autoload_value := str(ProjectSettings.get_setting("autoload/GameState", ""))
	_eq(autoload_value, "*res://scripts/autoload/GameState.gd", "GameState autoload registered in project.godot")

	gs.free()
	reloaded.free()
	SaveManagerScript.delete_save()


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
	else:
		SaveManagerScript.delete_save()


func _piece(genre: String, rarity: String, base_score: int, broken: bool = false, strong: bool = false) -> Dictionary:
	return {
		"id": "test_%s_%s_%d_%s_%s" % [genre, rarity, base_score, broken, strong],
		"genre": genre,
		"layer": "rhythm",
		"rarity": rarity,
		"baseScore": base_score,
		"isBroken": broken,
		"isStrongVolume": strong,
	}


func _card_ids(cards: Array) -> Array[String]:
	var result: Array[String] = []
	for card: Dictionary in cards:
		result.append(str(card["id"]))
	return result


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


func _approx(actual: float, expected: float, label: String) -> void:
	_check(is_equal_approx(actual, expected), "%s (expected %.2f, got %.2f)" % [label, expected, actual])


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_fail(label)


func _fail(label: String) -> void:
	_failures.append(label)
	print("  FAIL: ", label)
