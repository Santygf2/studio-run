extends SceneTree

## Headless verification for Fase 3C.
## Run: godot --headless --script res://tools/test_fase3c.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Instantiates scenes/Main.tscn, upgrades a Hangar stat, starts a live
## Fretboard run, simulates PERFECT/GOOD/sustain/empty-press (with the audio
## stem mute), crosses the 30 s checkpoint and finishes into PostRunView.

const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")

const SAVE_PATH := "user://save.json"
const PIECE_ID := "rock_roadshow_drums"
const STUDIO_ID := "garage"

var _checks := 0
var _failures: Array[String] = []
var _had_save := false
var _save_backup := ""


func _initialize() -> void:
	_backup_existing_save()
	_run()


func _run() -> void:
	print("== Studio Run - Fase 3C tests ==")
	await process_frame
	await process_frame

	_test_input_map()
	var game_state := _ensure_game_state()
	game_state.reset_progress(false)
	game_state.add_coins(2000, false)

	var main := _instantiate_main()
	if main == null:
		_finish()
		return
	await process_frame
	await process_frame

	_test_hangar(main, game_state)
	await _test_fretboard(main, game_state)

	await _cleanup_main(main)
	_finish()


# ---------------------------------------------------------------------------
# Input / Hangar
# ---------------------------------------------------------------------------

func _test_input_map() -> void:
	print("\n[input] lane_0..lane_3 -> A S D F")
	var expected := [KEY_A, KEY_S, KEY_D, KEY_F]
	for lane in range(4):
		var action := "lane_%d" % lane
		_check(InputMap.has_action(action), "%s action exists" % action)
		var events := InputMap.action_get_events(action)
		_check(not events.is_empty(), "%s has a key event" % action)
		if events.is_empty():
			continue
		var event: Variant = events[0]
		_check(event is InputEventKey, "%s uses InputEventKey" % action)
		if event is InputEventKey:
			_eq(
				int((event as InputEventKey).physical_keycode),
				int(expected[lane]),
				"%s physical keycode" % action
			)


func _test_hangar(main: Variant, game_state: Variant) -> void:
	print("\n[HangarView] showcase, stats, carousel and studios")
	var hangar: Variant = main.get_current_view()
	_check(hangar != null, "current view exists")
	if hangar == null:
		return
	_eq(hangar.get_view_id(), "hangar", "app starts in the Hangar")
	_eq(hangar.get_piece_card_count(), 20, "carousel renders 20 instruments")

	_check(hangar.select_piece(PIECE_ID), "unlocked piece is selectable")
	_eq(hangar.get_selected_piece_id(), PIECE_ID, "selected piece id")
	_check(not hangar.select_piece("jazz_zildjian_rhythm"),
		"level-locked piece is rejected")

	var level_before: int = game_state.get_piece_stat_level(PIECE_ID, "style")
	var coins_before := int(game_state.coins)
	var cost: int = hangar.get_upgrade_cost("style")
	_check(cost > 0, "stat upgrade has a cost (%d)" % cost)
	var upgrade: Dictionary = hangar.upgrade_stat("style")
	_check(bool(upgrade.get("ok", false)), "style upgrade succeeds")
	_eq(
		game_state.get_piece_stat_level(PIECE_ID, "style"),
		level_before + 1,
		"style level incremented"
	)
	_eq(int(game_state.coins), coins_before - cost, "coins deducted")

	_check(hangar.select_studio("garage"), "garage studio selectable")
	_check(not hangar.select_studio("studio_pro"),
		"studio_pro stays locked at level 1")

	hangar.open_coupons()
	_check(hangar.is_coupon_panel_visible(), "coupons popup opens")
	hangar.close_coupons()
	_check(not hangar.is_coupon_panel_visible(), "coupons popup closes")

	_check(hangar.get_collection_text().contains("/20"), "collection header shows X/20")
	_check(hangar.get_coins_text().contains("COINS"), "coins header is visible")
	_check(hangar.press_store(), "Hangar store button emits its signal")
	_check(main.get_last_toast().contains("Ver en tienda"),
		"Hangar store signal reaches the Fase 4 bridge")

	_check(hangar.request_play(), "TOCAR EN VIVO emits play_requested")


func _test_fretboard(main: Variant, game_state: Variant) -> void:
	print("\n[FretboardView] live run, judgement, sustain, mute and checkpoint")
	var fretboard: Variant = main.get_current_view()
	_check(fretboard != null, "run view exists")
	if fretboard == null:
		return
	_eq(fretboard.get_view_id(), "fretboard", "play starts the FretboardView")
	_check(fretboard.is_run_active(), "run is active")
	_approx(fretboard.get_crowd(), 50.0, 0.001, "Crowd Meter starts at 50%")
	_eq(fretboard.get_section(), "VERSO", "run starts in VERSO")
	_eq(int(fretboard.get_score()), 0, "score starts at 0")
	_eq(int(fretboard.get_beatmap().get("bpm", 0)), 96, "rock beatmap BPM")
	_approx(float(fretboard.get_beatmap().get("loopDuration", 0.0)), 20.0, 0.001,
		"rock loop duration")

	var audio: Variant = main.get_audio()
	_check(audio != null, "AudioDirector resolved")
	if audio != null:
		_check(audio.is_track_running(), "dual track is running")
		_eq(str(audio.get_track_genre()), "rock", "track genre is rock")
		_eq(str(audio.get_track_instrument()), "drums", "track stem is drums")

	var perfect: Dictionary = fretboard.simulate_hit(0, "PERFECT")
	_check(bool(perfect.get("ok", false)), "PERFECT note registered")
	var good: Dictionary = fretboard.simulate_hit(2, "GOOD")
	_check(bool(good.get("ok", false)), "GOOD note registered")
	var sustain: Dictionary = fretboard.simulate_sustain(3, 1.1)
	_check(bool(sustain.get("ok", false)), "sustain hit registered")
	_check(bool(sustain.get("sustain", false)), "sustain flag returned")

	var counts: Dictionary = fretboard.get_counts()
	_check(int(counts.get("perfect", 0)) >= 2, "PERFECT counter advanced")
	_eq(int(counts.get("good", 0)), 1, "GOOD counter advanced")
	_check(int(counts.get("maxCombo", 0)) >= 3, "combo advanced")
	_check(fretboard.get_score() > 0, "score is positive")

	var crowd_before_miss: float = fretboard.get_crowd()
	fretboard.simulate_empty_press(3)
	_check(fretboard.get_crowd() < crowd_before_miss, "miss drains Crowd Meter")
	_check(int(fretboard.get_counts().get("miss", 0)) >= 1, "MISS counter advanced")
	if audio != null:
		_check(not audio.is_instrument_active(),
			"miss mutes the instrument stem (no stop)")
		_check(audio.is_track_running(), "audio loop keeps running after a miss")

	var recovered: Dictionary = fretboard.simulate_hit(0, "PERFECT")
	_check(bool(recovered.get("ok", false)), "hit after miss registered")
	if audio != null:
		_check(audio.is_instrument_active(), "hit restores the instrument stem")

	var coins_before_checkpoint := int(game_state.coins)
	fretboard.advance_time_for_test(30.0)
	_check(fretboard.get_checkpoints_reached() >= 1, "30 s checkpoint reached")
	_check(int(game_state.coins) > coins_before_checkpoint,
		"checkpoint grants coins")
	_eq(fretboard.get_section(), "CORO", "section advances to CORO")
	_check(fretboard.is_checkpoint_banner_visible(),
		"checkpoint banner is shown")
	_check(fretboard.get_survival_time() >= 30.0, "survival time crossed 30 s")

	var final_score := int(fretboard.get_score())
	var final_counts: Dictionary = fretboard.get_counts()
	fretboard.press_pause()
	await process_frame

	_eq(main.get_current_view_name(), "post_run", "run closes into PostRunView")
	var post: Variant = main.get_current_view()
	_check(post != null, "PostRunView exists")
	if post == null:
		return
	_eq(post.get_score(), final_score, "PostRun shows the final score")
	_check(post.get_summary_text().contains("PERFECT"),
		"PostRun summary includes hit counts")

	var result: Dictionary = main.get_last_result()
	_eq(int(result.get("score", -1)), final_score, "result score")
	_check(int(result.get("perfect", 0)) == int(final_counts.get("perfect", -1)),
		"result PERFECT count")
	_check(int(result.get("good", 0)) == int(final_counts.get("good", -1)),
		"result GOOD count")
	_check(int(result.get("miss", 0)) >= 1, "result MISS count")
	_check(int(result.get("maxCombo", 0)) >= 3, "result max combo")
	_check(float(result.get("survivalTime", 0.0)) >= 30.0, "result survival time")
	_eq(str(result.get("maxSection", "")), "CORO", "result max section")
	_check(int(result.get("xpGained", 0)) > 0, "result XP gained")
	_check(int(result.get("coinsGained", 0)) > 0, "result coins gained")
	_check(result.get("newPieces") is Array, "result new pieces array")
	_check(result.get("newCoupons") is Array, "result new coupons array")
	_eq(str(result.get("studioId", "")), "garage", "result studio id")
	_eq(str(result.get("pieceId", "")), PIECE_ID, "result piece id")

	_check(post.press_store(), "PostRun store button emits its signal")
	_check(main.get_last_toast().contains("Ver en tienda"),
		"PostRun store signal reaches the Fase 4 bridge")
	post.trigger_share()
	_check(main.get_last_toast().contains("Compartir Replay"),
		"share replay is a clean Fase 4 stub")

	post.press_hangar()
	await process_frame
	_eq(main.get_current_view_name(), "hangar", "PostRun returns to the Hangar")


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
# Save backup / restore (the test upgrades stats and finishes a real run)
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
# Assertions
# ---------------------------------------------------------------------------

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
