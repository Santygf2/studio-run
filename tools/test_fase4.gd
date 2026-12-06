extends SceneTree

## Headless verification for Fase 4.
## Run: godot --headless --script res://tools/test_fase4.gd
## Exit code 0 = all checks passed, 1 = failures.
##
## Covers:
## * ReplayCodec encode/decode roundtrip, Base64URL alphabet and defensive
##   handling of malformed tokens.
## * The WebBridge autoload registration and its three message payloads.
## * Instantiating scenes/Main.tscn with HangarView + PostRunView wired to
##   WebBridge (store, replay share and automatic coupon notification).

const ReplayCodecScript = preload("res://scripts/core/ReplayCodec.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const Stage3DScene = preload("res://scenes/Stage3D.tscn")
const SONGS_PATH := "res://data/songs.json"
const REAL_SONG_IDS := [
	"smoke_on_the_water", "back_in_black", "sweet_child",
	"hotel_california", "master_of_puppets", "through_the_fire",
]
const DIFFICULTIES := ["easy", "normal", "hard", "expert"]
const MODES := ["full", "short"]

const SAVE_PATH := "user://save.json"
const STARTER_PIECE_ID := "squier_tele_butterscotch"

var _checks := 0
var _failures: Array[String] = []
var _had_save := false
var _save_backup := ""


func _initialize() -> void:
	_backup_existing_save()
	_run()


func _run() -> void:
	print("== Studio Run - Fase 4 tests ==")
	# Let the SceneTree finish its first cycle so autoloads are visible.
	await process_frame
	await process_frame

	_test_replay_codec()
	_test_real_song_content()
	await _test_stage3d_scene()
	var bridge: Variant = _test_web_bridge_autoload()
	var game_state := _ensure_game_state()
	game_state.reset_progress(false)

	var main := _instantiate_main()
	if main == null:
		_finish()
		return
	await process_frame
	await process_frame

	_test_hangar_bridge(main, bridge)
	await _test_postrun_bridge(main, bridge, game_state)

	await _cleanup_main(main)
	_finish()


# ---------------------------------------------------------------------------
# ReplayCodec
# ---------------------------------------------------------------------------

func _test_replay_codec() -> void:
	print("\n[ReplayCodec] encode / decode roundtrip")
	var source := {
		"v": 1,
		"songId": "classic_rock",
		"difficulty": "hard",
		"pieceId": STARTER_PIECE_ID,
		"score": 54321,
		"stars": 3,
		"maxCombo": 187,
		"seed": 987654321,
	}
	var token := ReplayCodecScript.encode_replay(source)
	_check(not token.is_empty(), "encode_replay returns a token")
	_check(not token.contains("+"), "token is Base64URL: no '+'")
	_check(not token.contains("/"), "token is Base64URL: no '/'")
	_check(not token.contains("="), "token has no '=' padding")

	var decoded := ReplayCodecScript.decode_replay(token)
	_eq(int(decoded.get("v", 0)), 1, "roundtrip v")
	_eq(str(decoded.get("songId", "")), "classic_rock", "roundtrip songId")
	_eq(str(decoded.get("difficulty", "")), "hard", "roundtrip difficulty")
	_eq(str(decoded.get("pieceId", "")), STARTER_PIECE_ID, "roundtrip pieceId")
	_eq(int(decoded.get("score", 0)), 54321, "roundtrip score")
	_eq(int(decoded.get("stars", 0)), 3, "roundtrip stars")
	_eq(int(decoded.get("maxCombo", 0)), 187, "roundtrip maxCombo")
	_eq(int(decoded.get("seed", 0)), 987654321, "roundtrip seed")

	# A full query string is accepted as well.
	var from_query := ReplayCodecScript.decode_replay("?replay=%s&utm=x" % token)
	_eq(str(from_query.get("songId", "")), "classic_rock", "query string form decodes")

	print("\n[ReplayCodec] defensive validation")
	_eq(ReplayCodecScript.decode_replay("").size(), 0, "empty token -> {}")
	_eq(ReplayCodecScript.decode_replay("!!!!").size(), 0, "invalid chars -> {}")
	_eq(ReplayCodecScript.decode_replay("a").size(), 0, "length 1 -> {}")
	_eq(ReplayCodecScript.decode_replay(_token_from_json("not json")).size(), 0,
		"non-JSON payload -> {}")
	_eq(ReplayCodecScript.decode_replay(
		_token_from_json('{"v":2,"songId":"classic_rock"}')).size(), 0,
		"unsupported version -> {}")
	_eq(ReplayCodecScript.decode_replay(
		_token_from_json('{"v":1,"difficulty":"normal"}')).size(), 0,
		"missing songId -> {}")
	_eq(ReplayCodecScript.decode_replay(_token_from_json("[1,2,3]")).size(), 0,
		"JSON array -> {}")

	var sanitized := ReplayCodecScript.decode_replay(_token_from_json(
		'{"v":1,"songId":"classic_rock","score":"123","stars":9,"maxCombo":-5}'
	))
	_eq(int(sanitized.get("score", -1)), 123, "numeric string score coerced")
	_eq(int(sanitized.get("stars", -1)), 3, "stars clamped to 3")
	_eq(int(sanitized.get("maxCombo", -1)), 0, "negative maxCombo clamped to 0")


# ---------------------------------------------------------------------------
# Real-song content + Stage3D
# ---------------------------------------------------------------------------

func _test_real_song_content() -> void:
	print("\n[content] six real songs and 48 onset beatmaps")
	_check(FileAccess.file_exists(SONGS_PATH), "songs.json exists")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SONGS_PATH))
	_check(parsed is Array, "songs.json is an array")
	if not parsed is Array:
		return
	var songs: Array = parsed
	_eq(songs.size(), 6, "six real song entries")
	for item: Variant in songs:
		if not item is Dictionary:
			_fail("song entry is not an object")
			continue
		var song: Dictionary = item
		var song_id := str(song.get("songId", ""))
		_check(REAL_SONG_IDS.has(song_id), "%s is a real song id" % song_id)
		_check(not str(song.get("artist", "")).is_empty(),
			"%s has a real artist" % song_id)
		_check(float(song.get("fullDuration", 0.0)) > 30.0
			and float(song.get("fullDuration", 0.0)) <= 300.05,
			"%s full master is <= 300 s" % song_id)
		_check(float(song.get("shortDuration", 0.0)) > 30.0
			and float(song.get("shortDuration", 0.0)) <= 65.5,
			"%s short master is ~65 s" % song_id)
		for mode: String in MODES:
			var audio_path := str(song.get(
				mode + "AudioPath", song.get("audioPath", "")
			))
			_check(FileAccess.file_exists(audio_path),
				"%s %s OGG exists" % [song_id, mode])
			for difficulty: String in DIFFICULTIES:
				var beatmap := "res://data/beatmaps/%s_%s_%s.json" % [
					song_id, mode, difficulty,
				]
				_check(FileAccess.file_exists(beatmap),
					"%s %s %s beatmap exists" % [song_id, mode, difficulty])


func _test_stage3d_scene() -> void:
	print("\n[Stage3D] scene mounted with HDR glow and GPU particles")
	_check(ResourceLoader.exists("res://scenes/Stage3D.tscn"),
		"scenes/Stage3D.tscn exists")
	_check(ResourceLoader.exists("res://scripts/3d/Stage3DController.gd"),
		"scripts/3d/Stage3DController.gd exists")
	var stage: Node3D = Stage3DScene.instantiate() as Node3D
	_check(stage != null, "Stage3D scene instantiates")
	if stage == null:
		return
	var piece: Dictionary = {}
	var parsed_pieces: Variant = JSON.parse_string(
		FileAccess.get_file_as_string("res://data/pieces.json")
	)
	if parsed_pieces is Array and not (parsed_pieces as Array).is_empty():
		piece = (parsed_pieces as Array)[0] as Dictionary
	var song: Dictionary = {}
	var parsed_songs: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(SONGS_PATH)
	)
	if parsed_songs is Array and not (parsed_songs as Array).is_empty():
		song = (parsed_songs as Array)[0] as Dictionary
	stage.configure(piece, song, "normal")
	root.add_child(stage)
	await process_frame
	_check(stage.is_built(), "stage builds its geometry")
	_check(stage.has_camera(), "stage exposes a Camera3D")
	_eq(stage.get_receptor_count(), 4, "four receptors")
	_eq(stage.get_receptor_key_label(0), "A", "first receptor is A")
	_eq(stage.get_receptor_key_label(1), "S", "second receptor is S")
	_eq(stage.get_receptor_key_label(2), "J", "third receptor is J")
	_eq(stage.get_receptor_key_label(3), "K", "fourth receptor is K")
	_eq(stage.get_receptor_label_count(), 4, "four illuminated key plates")
	_check(stage.get_sustain_fx_count() >= 8, "sustain jets + arcs are mounted")
	_check(stage.get_spotlight_count() >= 4, "cinematic spotlights are mounted")
	_check(stage.get_gpu_particle_count() >= 5, "GPUParticles3D are mounted")
	_check(stage.get_showcase_node() != null, "3D guitar showcase is mounted")
	var environment: Environment = stage.get_environment()
	_check(environment != null, "WorldEnvironment exists")
	if environment != null:
		_check(environment.glow_enabled, "HDR glow is enabled")
		_check(environment.fog_enabled, "neon fog is enabled")
	stage.set_menu_mode(true)
	_check(stage.is_menu_mode(), "menu mode is available for the Hangar")
	stage.set_celebration(2)
	_check(stage.is_celebration_active(), "PostRun celebration mode is available")
	_eq(stage.get_celebration_stars(), 2, "celebration keeps the earned stars")
	stage.set_celebration(-1)
	stage.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# WebBridge autoload
# ---------------------------------------------------------------------------

func _test_web_bridge_autoload() -> Variant:
	print("\n[WebBridge] autoload and payloads")
	_check(InputMap.has_action("pause_game"), "P / Escape pause action is registered")
	_check(InputMap.has_action("lane_0") and InputMap.has_action("lane_3"),
		"two-handed lane actions are registered")
	_check(ProjectSettings.has_setting("autoload/WebBridge"),
		"project.godot registers the WebBridge autoload")
	var bridge: Variant = root.get_node_or_null("WebBridge")
	_check(bridge != null, "WebBridge node exists at /root/WebBridge")
	if bridge == null:
		return null
	for method_name: String in ["open_product", "notify_coupon", "share_replay"]:
		_check(bridge.has_method(method_name), "WebBridge.%s exists" % method_name)

	bridge.clear_last_message()
	var product: Dictionary = bridge.open_product("fender-player-strat")
	_eq(str(product.get("type", "")), "STUDIO_RUN_OPEN_PRODUCT", "open_product type")
	_eq(str(product.get("slug", "")), "fender-player-strat", "open_product slug")
	_eq(str(bridge.get_last_message().get("type", "")), "STUDIO_RUN_OPEN_PRODUCT",
		"open_product recorded as last message")

	var coupon: Dictionary = bridge.notify_coupon("STUDIO-LEGEND-15")
	_eq(str(coupon.get("type", "")), "STUDIO_RUN_COUPON_UNLOCKED", "notify_coupon type")
	_eq(str(coupon.get("code", "")), "STUDIO-LEGEND-15", "notify_coupon code")

	var token := ReplayCodecScript.encode_replay({
		"songId": "classic_rock",
		"difficulty": "normal",
		"pieceId": STARTER_PIECE_ID,
		"score": 10,
		"stars": 1,
		"maxCombo": 3,
		"seed": 7,
	})
	var share: Dictionary = bridge.share_replay(token)
	_eq(str(share.get("type", "")), "STUDIO_RUN_SHARE_REPLAY", "share_replay type")
	_eq(str(share.get("replayParam", "")), token, "share_replay token")
	_check(str(share.get("url", "")).contains("?replay=" + token),
		"share_replay builds the ?replay= URL")
	return bridge


# ---------------------------------------------------------------------------
# Main / HangarView / PostRunView
# ---------------------------------------------------------------------------

func _test_hangar_bridge(main: Variant, bridge: Variant) -> void:
	print("\n[HangarView] VER EN TIENDA -> WebBridge.open_product")
	var hangar: Variant = main.get_current_view()
	_check(hangar != null, "Main shows a view")
	_eq(main.get_current_view_name(), "hangar", "Main starts on the Hangar")
	if hangar == null:
		return
	if bridge != null:
		bridge.clear_last_message()
	var pressed: bool = hangar.press_store()
	_check(pressed, "Hangar press_store succeeds for the starter guitar")
	if bridge == null:
		return
	var message: Dictionary = bridge.get_last_message()
	_eq(str(message.get("type", "")), "STUDIO_RUN_OPEN_PRODUCT",
		"Hangar emits STUDIO_RUN_OPEN_PRODUCT")
	_eq(str(message.get("slug", "")), "squier-classic-vibe-60s-telecaster",
		"Hangar sends the selected productSlug")


func _test_postrun_bridge(main: Variant, bridge: Variant, game_state: Variant) -> void:
	print("\n[PostRunView] coupons, store and replay share")
	var result := {
		"reason": "complete",
		"score": 42000,
		"survivalTime": 30.0,
		"duration": 30.0,
		"section": 3,
		"maxSection": "SOLO",
		"perfect": 60,
		"good": 5,
		"miss": 0,
		"maxCombo": 88,
		"chords": 3,
		"crowd": 85.0,
		"stars": 2,
		"songId": "classic_rock",
		"songTitle": "Classic Rock Riff",
		"difficulty": "normal",
		"xpGained": 420,
		"coinsGained": 210,
		"level": int(game_state.level),
		"leveledUp": false,
		"newPieces": [],
		"newCoupons": ["STUDIO-RARE-10", "NOT-A-COUPON"],
		"pieceId": STARTER_PIECE_ID,
		"pieceName": "Squier Classic Vibe '60s Telecaster",
		"productSlug": "squier-classic-vibe-60s-telecaster",
		"totalScore": 42000,
		"seed": 123456789,
	}
	if bridge != null:
		bridge.clear_last_message()
	main._on_run_finished(result)
	await process_frame

	var post: Variant = main.get_current_view()
	_check(post != null, "PostRunView is instantiated")
	_eq(main.get_current_view_name(), "post_run", "Main switches to PostRun")
	if post == null:
		return

	_eq(post.get_rank(), "A", "two stars stamp an A rank")
	_check(post.get_rank_label() != null, "giant rank label exists")
	_check(post.get_stage() != null, "PostRun celebrates on the 3D stage")
	if post.get_stage() != null:
		_eq(int(post.get_stage().get_celebration_stars()), 2,
			"celebration stage receives the stars")
	_eq(post.get_precision_bar_count(), 4,
		"PERFECT / GOOD / SUSTAIN / COMBO bars are rendered")

	if bridge != null:
		var coupon_message: Dictionary = bridge.get_last_message()
		_eq(str(coupon_message.get("type", "")), "STUDIO_RUN_COUPON_UNLOCKED",
			"PostRun notifies the new coupon automatically")
		_eq(str(coupon_message.get("code", "")), "STUDIO-RARE-10",
			"PostRun sends the unlocked coupon code")
		bridge.clear_last_message()

	var store_pressed: bool = post.press_store()
	_check(store_pressed, "PostRun press_store succeeds")
	_eq(post.get_store_slug(), "squier-classic-vibe-60s-telecaster",
		"PostRun resolves the played guitar productSlug")
	if bridge != null:
		var store_message: Dictionary = bridge.get_last_message()
		_eq(str(store_message.get("type", "")), "STUDIO_RUN_OPEN_PRODUCT",
			"PostRun emits STUDIO_RUN_OPEN_PRODUCT")
		_eq(str(store_message.get("slug", "")), "squier-classic-vibe-60s-telecaster",
			"PostRun sends the productSlug")
		bridge.clear_last_message()

	post.trigger_share()
	var token := str(post.get_last_share_token())
	_check(not token.is_empty(), "trigger_share builds a replay token")
	_check(post.get_feedback_text().contains("Link copiado"),
		"share shows immediate visual feedback")

	if bridge != null:
		var share_message: Dictionary = bridge.get_last_message()
		_eq(str(share_message.get("type", "")), "STUDIO_RUN_SHARE_REPLAY",
			"PostRun emits STUDIO_RUN_SHARE_REPLAY")
		_eq(str(share_message.get("replayParam", "")), token,
			"PostRun sends the encoded token")

	var decoded := ReplayCodecScript.decode_replay(token)
	_eq(str(decoded.get("songId", "")), "classic_rock", "replay songId")
	_eq(str(decoded.get("difficulty", "")), "normal", "replay difficulty")
	_eq(str(decoded.get("pieceId", "")), STARTER_PIECE_ID, "replay pieceId")
	_eq(int(decoded.get("score", 0)), 42000, "replay score")
	_eq(int(decoded.get("stars", 0)), 2, "replay stars")
	_eq(int(decoded.get("maxCombo", 0)), 88, "replay maxCombo")
	_eq(int(decoded.get("seed", 0)), 123456789, "replay seed")


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _token_from_json(text: String) -> String:
	var encoded := Marshalls.raw_to_base64(text.to_utf8_buffer())
	return encoded.replace("+", "-").replace("/", "_").replace("=", "")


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
# Save backup / restore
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
