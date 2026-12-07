class_name HangarView
extends Control

## Overdrive 3D Edition — Vibrant AAA Arcade Hub (1280x720).
##
## Designed to be energetic, colorful, and immediately playable:
##   * Slim 52px Top Telemetry Bar (Level/XP, Coins, Guitars, Coupons).
##   * Open 3D Concert Stage behind sleek rounded 3D-bevel cards (no wireframe clutter).
##   * Bottom 58px Arcade Dock: [ JUGAR ] | [ GUITARRAS 3D ] | [ PERFIL & PREMIOS ].

signal play_requested(song_id: String, difficulty: String, piece_id: String,
	mode: String)
signal open_store_requested(product_slug: String)

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const VectorStarScript = preload("res://scripts/ui/VectorStar.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const Stage3DScene = preload("res://scenes/Stage3D.tscn")
const VIEW_WIDTH := 1280.0
const VIEW_HEIGHT := 720.0
const PIECES_PATH := "res://data/pieces.json"
const STAT_ORDER := ["style", "sound", "ease", "precision"]
const DIFFICULTY_ORDER := ["easy", "normal", "hard", "expert"]
const DIFFICULTY_LABELS := {
	"easy": "FÁCIL",
	"normal": "NORMAL",
	"hard": "DIFÍCIL",
	"expert": "EXPERTO",
}
const DIFFICULTY_COLORS := {
	"easy": "#00F56B",
	"normal": "#00E5FF",
	"hard": "#FF8A00",
	"expert": "#FF0055",
}
const MODE_ORDER := ["full", "short"]
const MODE_SHORT_LABELS := {
	"full": "MODO COMPLETO",
	"short": "MODO RÁPIDO",
}

const COUPON_DESCRIPTIONS := {
	"STUDIO-RARE-10": "10% de descuento en una guitarra RARE",
	"STUDIO-LEGEND-15": "15% de descuento en una guitarra LEGENDARY",
	"STUDIO-HALF-20": "20% de descuento al coleccionar 5/10 guitarras",
}

const GENRE_COLORS := {
	"Classic Rock": "#FF8A00",
	"Hard Rock": "#FF0055",
	"Heavy Metal": "#B026FF",
	"Thrash Metal": "#00E5FF",
	"Speed Metal": "#FFD600",
	"Arena Rock": "#00F56B",
}

var _game_state: Node = null
var _audio: Node = null
var _pieces: Array = []
var _songs: Array = []

var _selected_piece_id := ""
var _preview_piece_id := ""
var _selected_song_id := ""
var _selected_difficulty := "normal"
var _selected_mode := "full"
var _active_tab := "setlist"

# Top HUD bar
var _level_label: Label
var _xp_label: Label
var _xp_bar: ProgressBar
var _coins_label: Label
var _collection_label: Label
var _glow_toggle_button: Button
var _coupon_button: Button

# Bottom Dock tabs
var _tab_buttons: Dictionary = {}

# Tab containers
var _play_tab_root: Control
var _armory_tab_root: Control
var _profile_tab_root: Control

# Tab 1: JUGAR (Setlist)
var _setlist_box: VBoxContainer
var _setlist_scroll: ScrollContainer
var _song_star_rows: Dictionary = {}
var _song_play_buttons: Dictionary = {}
var _song_difficulty_buttons: Dictionary = {}
var _song_panels: Dictionary = {}
var _setlist_header: Label
var _selected_song_title: Label
var _selected_song_meta: Label
var _selected_song_guitar: Label
var _big_play_button: Button
var _mode_buttons: Dictionary = {}
var _global_difficulty_buttons: Dictionary = {}

# Tab 2: GUITARRAS 3D (Open 3D Showroom)
var _showcase_name: Label
var _showcase_meta: Label
var _showcase_rarity: Label
var _showcase_summary: Label
var _buy_piece_button: Button
var _stats_coins: Label
var _stat_effect_labels: Dictionary = {}
var _stat_blocks: Dictionary = {}
var _stat_buttons: Dictionary = {}
var _carousel: HBoxContainer
var _carousel_count: Label

# Tab 3: PERFIL & PREMIOS
var _profile_rank_label: Label
var _profile_stats_label: Label
var _profile_coupons_box: VBoxContainer

var _feedback_label: Label
var _coupon_modal: PanelContainer
var _coupon_list: VBoxContainer
var _notified_coupons: Array[String] = []

## Living 3D concert & armory stage behind the HUD.
var _stage: Node3D = null
var _stage_viewport: SubViewport = null
var _stage_container: SubViewportContainer = null


func configure(game_state: Node, audio: Node = null) -> void:
	_game_state = game_state
	_audio = audio


func _ready() -> void:
	if _game_state == null:
		_game_state = get_node_or_null("/root/GameState")
	if _audio == null:
		_audio = get_node_or_null("/root/AudioDirector")
	_pieces = _read_json_array(PIECES_PATH)
	_songs = _read_json_array("res://data/songs.json")
	_ensure_selection()
	_snapshot_notified_coupons()
	_build_stage_background()
	_build()
	_set_tab(_active_tab)
	refresh()
	set_process(true)


func get_view_id() -> String:
	return "hangar"


func get_stage() -> Node3D:
	return _stage


func get_stage_viewport() -> SubViewport:
	return _stage_viewport


# ---------------------------------------------------------------------------
# Public API — hangar / armory
# ---------------------------------------------------------------------------

func get_selected_piece_id() -> String:
	return _selected_piece_id


func get_selected_piece() -> Dictionary:
	if _game_state == null or _selected_piece_id.is_empty():
		return {}
	return _game_state.get_piece(_selected_piece_id)


func get_piece_count() -> int:
	return _pieces.size()


func get_piece_card_count() -> int:
	return _carousel.get_child_count() if _carousel != null else 0


func get_stat_level(stat_name: String) -> int:
	if _game_state == null or _selected_piece_id.is_empty():
		return 1
	return int(_game_state.get_piece_stat_level(_selected_piece_id, stat_name))


func get_upgrade_cost(stat_name: String) -> int:
	if _game_state == null or _selected_piece_id.is_empty():
		return 0
	return int(_game_state.get_upgrade_cost(get_stat_level(stat_name)))


func get_coupon_count() -> int:
	if _game_state == null:
		return 0
	return _game_state.unlocked_coupons.size()


func get_collection_text() -> String:
	return _collection_label.text if _collection_label != null else ""


func get_coins_text() -> String:
	return _coins_label.text if _coins_label != null else ""


func select_piece(piece_id: String) -> bool:
	if not _is_piece_unlocked(piece_id):
		return false
	_selected_piece_id = piece_id
	_preview_piece_id = piece_id
	refresh()
	return true


func _on_piece_card_pressed(piece_id: String) -> void:
	if _is_piece_unlocked(piece_id):
		select_piece(piece_id)
		return
	_preview_piece_id = piece_id
	_refresh_showcase()
	_rebuild_carousel()


func _on_buy_piece_pressed() -> void:
	if _game_state == null:
		return
	var target_id := _preview_piece_id if not _preview_piece_id.is_empty() else _selected_piece_id
	if target_id.is_empty():
		return
	if _is_piece_unlocked(target_id):
		select_piece(target_id)
		return
	var result: Dictionary = _game_state.buy_piece(target_id, true)
	if bool(result.get("ok", false)):
		_selected_piece_id = target_id
		_preview_piece_id = target_id
		var piece: Dictionary = _game_state.get_piece(target_id)
		if _feedback_label != null:
			_feedback_label.text = "¡Guitarra desbloqueada: %s!" % str(piece.get("name", target_id))
		refresh()
	else:
		var cost := int(result.get("cost", 0))
		if _feedback_label != null:
			_feedback_label.text = "Necesitas %d Coins para comprar esta guitarra." % cost


func upgrade_stat(stat_name: String) -> Dictionary:
	if _game_state == null or _selected_piece_id.is_empty():
		return {"ok": false, "reason": "no_selection"}
	if not STAT_ORDER.has(stat_name):
		return {"ok": false, "reason": "invalid_stat"}
	var result: Dictionary = _game_state.upgrade_piece_stat(
		_selected_piece_id, stat_name, true
	)
	refresh()
	return result


func press_store() -> bool:
	var piece := get_selected_piece()
	var slug := str(piece.get("productSlug", ""))
	if slug.is_empty():
		return false
	var bridge: Variant = _get_web_bridge()
	if bridge != null and bridge.has_method("open_product"):
		bridge.open_product(slug)
	open_store_requested.emit(slug)
	return true


func open_coupons() -> void:
	_populate_coupons()
	if _coupon_modal != null:
		_coupon_modal.visible = true


func close_coupons() -> void:
	if _coupon_modal != null:
		_coupon_modal.visible = false


func is_coupon_panel_visible() -> bool:
	return _coupon_modal != null and _coupon_modal.visible


# ---------------------------------------------------------------------------
# Public API — setlist & tabs
# ---------------------------------------------------------------------------

func get_song_count() -> int:
	return _songs.size()


func get_song_card_count() -> int:
	return _setlist_box.get_child_count() if _setlist_box != null else 0


func get_selected_song_id() -> String:
	return _selected_song_id


func get_selected_difficulty() -> String:
	return _selected_difficulty


func get_selected_mode() -> String:
	return _selected_mode


func get_mode_button_count() -> int:
	return _mode_buttons.size()


func get_mode_button_text(mode: String) -> String:
	var button: Button = _mode_buttons.get(mode)
	return button.text if button != null else ""


func get_global_difficulty_button_count() -> int:
	return _global_difficulty_buttons.size()


func get_song_visual_glow(song_id: String) -> float:
	var panel: PanelContainer = _song_panels.get(song_id)
	if panel == null:
		return 0.0
	return float(panel.get_meta("neon_glow", 0.0))


func set_song_mode(mode: String) -> bool:
	if not MODE_ORDER.has(mode):
		return false
	_selected_mode = mode
	refresh()
	return true


func get_song(song_id: String) -> Dictionary:
	if _game_state != null:
		return _game_state.get_song(song_id)
	for item: Variant in _songs:
		if item is Dictionary and str((item as Dictionary).get("songId", "")) == song_id:
			return (item as Dictionary).duplicate(true)
	return {}


func get_song_stars(song_id: String, difficulty: String = "") -> int:
	if _game_state == null:
		return 0
	if difficulty.is_empty():
		return int(_game_state.get_best_song_stars(song_id))
	return int(_game_state.get_song_stars(song_id, difficulty))


func get_song_stars_text(song_id: String) -> String:
	return "%d/3" % get_song_stars(song_id)


func get_song_star_nodes(song_id: String) -> Array:
	var nodes: Variant = _song_star_rows.get(song_id, [])
	return nodes if nodes is Array else []


func select_song(song_id: String) -> bool:
	var song: Dictionary = get_song(song_id)
	if song.is_empty():
		return false
	_selected_song_id = song_id
	var available: Array = song.get("difficulties", [])
	if not available.has(_selected_difficulty):
		_selected_difficulty = str(song.get(
			"defaultDifficulty", available[0] if not available.is_empty() else "normal"
		))
	var modes: Variant = song.get("modes", ["full"])
	if modes is Array and not (modes as Array).is_empty() \
			and not (modes as Array).has(_selected_mode):
		_selected_mode = str(song.get("defaultMode", "full"))
	refresh()
	return true


func set_song_difficulty(song_id: String, difficulty: String) -> bool:
	var song: Dictionary = get_song(song_id)
	if song.is_empty():
		return false
	var available: Array = song.get("difficulties", [])
	if not available.has(difficulty):
		return false
	_selected_song_id = song_id
	_selected_difficulty = difficulty
	refresh()
	return true


func show_hangar_tab() -> void:
	_set_tab("hangar")


func show_setlist_tab() -> void:
	_set_tab("setlist")


func show_profile_tab() -> void:
	_set_tab("profile")


func get_active_tab() -> String:
	return _active_tab


func request_play() -> bool:
	if _game_state == null or _selected_piece_id.is_empty():
		return false
	if not _is_piece_unlocked(_selected_piece_id):
		return false
	var song: Dictionary = get_song(_selected_song_id)
	if song.is_empty():
		return false
	var available: Array = song.get("difficulties", [])
	if not available.has(_selected_difficulty):
		return false
	var modes: Variant = song.get("modes", ["full"])
	if modes is Array and not (modes as Array).is_empty() \
			and not (modes as Array).has(_selected_mode):
		_selected_mode = str(song.get("defaultMode", "full"))
	play_requested.emit(
		_selected_song_id, _selected_difficulty, _selected_piece_id, _selected_mode
	)
	return true


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------

func refresh() -> void:
	if _game_state == null:
		return
	_ensure_selection()

	_level_label.text = "NIVEL %d" % int(_game_state.level)
	if int(_game_state.level) >= GameStateScript.MAX_LEVEL:
		_xp_label.text = "XP MÁX"
		_xp_bar.value = 100.0
	else:
		var next_xp := int(GameStateScript.XP_THRESHOLDS[int(_game_state.level)])
		_xp_label.text = "%d/%d" % [int(_game_state.xp), next_xp]
		_xp_bar.value = float(_game_state.level_progress_ratio()) * 100.0

	_coins_label.text = "COINS %d" % int(_game_state.coins)
	_collection_label.text = "%d/%d GUITARRAS" % [
		_game_state.pieces_collected.size(), GameStateScript.COLLECTION_TOTAL,
	]
	_coupon_button.text = "CUPONES (%d)" % get_coupon_count()
	_refresh_glow_toggle()
	_notify_new_coupons()

	_refresh_showcase()
	_refresh_stats()
	_rebuild_carousel()
	_refresh_setlist()
	_refresh_selectors()
	_refresh_big_play()
	_refresh_profile_tab()

	if _coupon_modal != null and _coupon_modal.visible:
		_populate_coupons()


# ---------------------------------------------------------------------------
# Living 3D background
# ---------------------------------------------------------------------------

func _build_stage_background() -> void:
	_stage_viewport = SubViewport.new()
	_stage_viewport.name = "HangarStageViewport"
	_stage_viewport.size = Vector2i(int(VIEW_WIDTH), int(VIEW_HEIGHT))
	_stage_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_stage_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_stage_viewport.scaling_3d_scale = 0.75 if OS.has_feature("web") else 1.0
	_stage_viewport.transparent_bg = false

	_stage = Stage3DScene.instantiate() as Node3D
	if _stage == null:
		return
	_stage.name = "HangarStage3D"
	var selected := get_selected_piece()
	var song: Dictionary = _songs[0] if not _songs.is_empty() else {}
	if _stage.has_method("configure") and not selected.is_empty():
		_stage.configure(selected, song, "normal")
	_stage_viewport.add_child(_stage)

	_stage_container = SubViewportContainer.new()
	_stage_container.name = "HangarStageContainer"
	_stage_container.stretch = false
	_stage_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage_container.show_behind_parent = true
	_stage_container.modulate = Color(1.0, 1.0, 1.0, 1.0)
	_stage_container.add_child(_stage_viewport)
	add_child(_stage_container)

	if _stage.has_method("enter_menu"):
		_stage.enter_menu()
	elif _stage.has_method("set_menu_mode"):
		_stage.set_menu_mode(true)


func _process(delta: float) -> void:
	if _stage == null or not is_instance_valid(_stage):
		return
	var piece := _get_preview_piece()
	if piece.is_empty():
		piece = get_selected_piece()
	if _stage.has_method("update_menu"):
		_stage.update_menu(delta, piece)
	elif _stage.has_method("update_state"):
		_stage.update_state(delta, {
			"run_time": 0.0,
			"active_sustains": [],
			"overdrive": false,
			"held_lanes": [false, false, false, false],
			"lane_flash": [0.0, 0.0, 0.0, 0.0],
			"shake": 0.0,
			"spectrum": [0.24, 0.16, 0.12, 0.08],
			"spectrum_energy": 0.16,
		})


# ---------------------------------------------------------------------------
# UI construction — Vibrant Arcade Style
# ---------------------------------------------------------------------------

func _build() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)
	margin.add_child(root)

	root.add_child(_build_top_bar())

	var tab_stack := Control.new()
	tab_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_stack.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(tab_stack)

	_play_tab_root = _build_play_tab()
	_armory_tab_root = _build_armory_tab()
	_profile_tab_root = _build_profile_tab()

	tab_stack.add_child(_play_tab_root)
	tab_stack.add_child(_armory_tab_root)
	tab_stack.add_child(_profile_tab_root)

	_feedback_label = ThemeFactoryScript.make_label("", 12, ThemeFactoryScript.GOLD)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_label.custom_minimum_size = Vector2(0, 14)
	root.add_child(_feedback_label)

	root.add_child(_build_bottom_dock())

	_build_coupon_modal()


func _build_top_bar() -> Control:
	var bar := PanelContainer.new()
	bar.custom_minimum_size = Vector2(0, 48)
	bar.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	bar.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FD9"), Color("#00E5FF"), 2, 16, 8))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	bar.add_child(row)

	var brand := ThemeFactoryScript.make_label("STUDIO RUN · OVERDRIVE 3D", 16, ThemeFactoryScript.GOLD)
	brand.custom_minimum_size = Vector2(240, 0)
	row.add_child(brand)

	_level_label = ThemeFactoryScript.make_label("NIVEL 1", 13, ThemeFactoryScript.TEXT)
	_level_label.custom_minimum_size = Vector2(68, 0)
	row.add_child(_level_label)

	_xp_bar = _make_xp_bar(Color("#FF007F"))
	_xp_bar.custom_minimum_size = Vector2(110, 10)
	_xp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_xp_bar)

	_xp_label = ThemeFactoryScript.make_label("0/150", 11, ThemeFactoryScript.MUTED)
	_xp_label.custom_minimum_size = Vector2(72, 0)
	row.add_child(_xp_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	_coins_label = ThemeFactoryScript.make_label("COINS 0", 15, ThemeFactoryScript.GOLD)
	_coins_label.custom_minimum_size = Vector2(115, 0)
	_coins_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_coins_label)

	_collection_label = ThemeFactoryScript.make_label("1/10 GUITARRAS", 13, ThemeFactoryScript.NEON_CYAN)
	_collection_label.custom_minimum_size = Vector2(130, 0)
	_collection_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_collection_label)

	_glow_toggle_button = _make_pill_button("NEÓN: NORMAL", Color("#14223D"), Color("#00E5FF"), ThemeFactoryScript.TEXT, 11)
	_glow_toggle_button.custom_minimum_size = Vector2(118, 34)
	_glow_toggle_button.pressed.connect(_on_toggle_glow_pressed)
	row.add_child(_glow_toggle_button)

	_coupon_button = _make_pill_button("CUPONES (0)", Color("#2A1B4E"), Color("#B026FF"), ThemeFactoryScript.TEXT, 12)
	_coupon_button.custom_minimum_size = Vector2(124, 34)
	_coupon_button.pressed.connect(open_coupons)
	row.add_child(_coupon_button)

	return bar


func _build_bottom_dock() -> Control:
	var dock := PanelContainer.new()
	dock.custom_minimum_size = Vector2(0, 56)
	dock.size_flags_vertical = Control.SIZE_SHRINK_END
	dock.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FE6"), Color("#273459"), 1, 18, 6))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	dock.add_child(row)

	var tabs := [
		{"id": "setlist", "label": "JUGAR"},
		{"id": "hangar", "label": "GUITARRAS 3D"},
		{"id": "profile", "label": "PERFIL & PREMIOS"},
	]
	for t: Dictionary in tabs:
		var tid := str(t["id"])
		var btn := _make_pill_button(str(t["label"]), Color("#141D38"), Color("#2E4070"), ThemeFactoryScript.TEXT, 15)
		btn.custom_minimum_size = Vector2(210, 42)
		btn.pressed.connect(func() -> void: _set_tab(tid))
		row.add_child(btn)
		_tab_buttons[tid] = btn

	return dock


# ---------------------------------------------------------------------------
# Tab 1: [ JUGAR ] — Open 3D Stage + Juicy Launch Dock + Vibrant Setlist
# ---------------------------------------------------------------------------

func _build_play_tab() -> Control:
	var root := HBoxContainer.new()
	root.name = "PlayTab"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 18)

	# Left half: Open 3D stage on top + Compact Juicy Launch Dock at bottom
	var left_col := VBoxContainer.new()
	left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_col.add_theme_constant_override("separation", 8)
	left_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(left_col)

	var stage_window := Control.new()
	stage_window.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_window.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_col.add_child(stage_window)

	var launch_card := PanelContainer.new()
	launch_card.size_flags_vertical = Control.SIZE_SHRINK_END
	launch_card.add_theme_stylebox_override("panel", _arcade_panel(Color("#0A1024E0"), Color("#00E5FF"), 2, 20, 14))
	left_col.add_child(launch_card)

	var lbox := VBoxContainer.new()
	lbox.add_theme_constant_override("separation", 8)
	launch_card.add_child(lbox)

	# Stacked vertically with explicit min height (never collapses or wraps vertically!)
	_selected_song_title = _make_single_line_label("Smoke on the Water", 22, ThemeFactoryScript.TEXT, 28)
	lbox.add_child(_selected_song_title)

	_selected_song_meta = _make_single_line_label("Deep Purple · Classic Rock · 112 BPM", 13, ThemeFactoryScript.NEON_CYAN, 20)
	lbox.add_child(_selected_song_meta)

	_selected_song_guitar = _make_single_line_label("Guitarra: Classic Butterscotch Tele", 12, ThemeFactoryScript.GOLD, 18)
	lbox.add_child(_selected_song_guitar)

	# Mode selector
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	lbox.add_child(mode_row)
	_mode_buttons.clear()
	for mode: String in MODE_ORDER:
		var mbtn := _make_pill_button(MODE_SHORT_LABELS[mode], Color("#151F3D"), Color("#2C3E70"), ThemeFactoryScript.TEXT, 12)
		mbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mbtn.custom_minimum_size = Vector2(0, 36)
		mbtn.pressed.connect(func() -> void: set_song_mode(mode))
		mode_row.add_child(mbtn)
		_mode_buttons[mode] = mbtn

	# Difficulty selector (4 vibrant color-coded pills)
	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 6)
	lbox.add_child(diff_row)
	_global_difficulty_buttons.clear()
	for diff: String in DIFFICULTY_ORDER:
		var dbtn := _make_pill_button(DIFFICULTY_LABELS[diff], Color("#151F3D"), Color(DIFFICULTY_COLORS[diff]), ThemeFactoryScript.TEXT, 12)
		dbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		dbtn.custom_minimum_size = Vector2(0, 38)
		dbtn.pressed.connect(func() -> void: set_song_difficulty(_selected_song_id, diff))
		diff_row.add_child(dbtn)
		_global_difficulty_buttons[diff] = dbtn

	# Giant 3D-Bevel Neon Green Play Button
	_big_play_button = _make_pill_button("¡TOCAR AHORA!", Color("#00F56B"), Color("#009944"), Color("#03040A"), 22)
	_big_play_button.custom_minimum_size = Vector2(0, 58)
	_big_play_button.pressed.connect(request_play)
	lbox.add_child(_big_play_button)

	# Right half: Vibrant Setlist Cards
	var list_panel := PanelContainer.new()
	list_panel.custom_minimum_size = Vector2(540, 0)
	list_panel.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FD4"), Color("#FF007F"), 2, 20, 12))
	root.add_child(list_panel)

	var list_col := VBoxContainer.new()
	list_col.add_theme_constant_override("separation", 8)
	list_panel.add_child(list_col)

	_setlist_header = ThemeFactoryScript.make_label("ELIGE TU CANCIÓN · 6 ÉXITOS", 15, ThemeFactoryScript.GOLD)
	list_col.add_child(_setlist_header)

	_setlist_scroll = ScrollContainer.new()
	_setlist_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_setlist_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_col.add_child(_setlist_scroll)

	_setlist_box = VBoxContainer.new()
	_setlist_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setlist_box.add_theme_constant_override("separation", 8)
	_setlist_scroll.add_child(_setlist_box)

	_build_song_cards()
	return root


func _build_song_cards() -> void:
	_song_star_rows.clear()
	_song_play_buttons.clear()
	_song_difficulty_buttons.clear()
	_song_panels.clear()

	for song_item: Variant in _songs:
		if not song_item is Dictionary:
			continue
		var song: Dictionary = song_item
		var song_id := str(song.get("songId", ""))
		var genre := str(song.get("genre", "Rock"))
		var genre_color := Color(str(GENRE_COLORS.get(genre, "#00E5FF")))

		var card := PanelContainer.new()
		card.set_meta("neon_glow", 0.0)
		card.add_theme_stylebox_override("panel", _arcade_panel(Color("#101833E6"), genre_color, 2, 14, 10))
		card.mouse_entered.connect(func() -> void: card.set_meta("neon_glow", 1.0))
		card.mouse_exited.connect(func() -> void: card.set_meta("neon_glow", 0.0))
		_setlist_box.add_child(card)
		_song_panels[song_id] = card

		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 10)
		card.add_child(hbox)

		var cover := ColorRect.new()
		cover.custom_minimum_size = Vector2(10, 50)
		cover.color = genre_color
		hbox.add_child(cover)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 3)
		hbox.add_child(info)

		var top_line := HBoxContainer.new()
		top_line.add_theme_constant_override("separation", 8)
		info.add_child(top_line)

		var s_title := _make_single_line_label(str(song.get("title", song_id)), 15, ThemeFactoryScript.TEXT, 22)
		s_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top_line.add_child(s_title)

		# Fixed min width so genre NEVER wraps 1 letter per line!
		var g_tag := _make_single_line_label(genre.to_upper(), 10, genre_color, 18)
		g_tag.custom_minimum_size = Vector2(105, 18)
		g_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		top_line.add_child(g_tag)

		var bottom_line := HBoxContainer.new()
		bottom_line.add_theme_constant_override("separation", 6)
		info.add_child(bottom_line)

		var s_sub := _make_single_line_label(
			"%s · %d BPM" % [str(song.get("artist", "Artista")), int(song.get("bpm", 120))],
			11,
			ThemeFactoryScript.MUTED,
			18
		)
		s_sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bottom_line.add_child(s_sub)

		var star_row := HBoxContainer.new()
		star_row.add_theme_constant_override("separation", 3)
		bottom_line.add_child(star_row)
		var star_nodes: Array = []
		for _i in range(3):
			var star := VectorStarScript.new(16.0, false)
			star_row.add_child(star)
			star_nodes.append(star)
		_song_star_rows[song_id] = star_nodes

		var select_btn := _make_pill_button("ELEGIR", Color("#1C294D"), Color("#3D5596"), ThemeFactoryScript.TEXT, 12)
		select_btn.custom_minimum_size = Vector2(90, 44)
		select_btn.pressed.connect(func() -> void: select_song(song_id))
		hbox.add_child(select_btn)
		_song_play_buttons[song_id] = select_btn


# ---------------------------------------------------------------------------
# Tab 2: [ GUITARRAS 3D ] — Center 3D Guitar + Floating HUDs + Bottom Strip
# ---------------------------------------------------------------------------

func _build_armory_tab() -> Control:
	var root := VBoxContainer.new()
	root.name = "ArmoryTab"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)

	var upper := HBoxContainer.new()
	upper.size_flags_vertical = Control.SIZE_EXPAND_FILL
	upper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(upper)

	# Floating Top-Left Stats
	var stats_panel := PanelContainer.new()
	stats_panel.custom_minimum_size = Vector2(315, 0)
	stats_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	stats_panel.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FB8"), Color("#00E5FF88"), 1, 16, 12))
	upper.add_child(stats_panel)

	var scol := VBoxContainer.new()
	scol.add_theme_constant_override("separation", 8)
	stats_panel.add_child(scol)

	var stats_hdr := HBoxContainer.new()
	scol.add_child(stats_hdr)
	var stats_lbl := ThemeFactoryScript.make_label("MEJORAS", 13, ThemeFactoryScript.NEON_CYAN)
	stats_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats_hdr.add_child(stats_lbl)
	_stats_coins = ThemeFactoryScript.make_label("COINS 0", 12, ThemeFactoryScript.GOLD)
	_stats_coins.custom_minimum_size = Vector2(96, 0)
	_stats_coins.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	stats_hdr.add_child(_stats_coins)

	for stat_name: String in STAT_ORDER:
		var srow := HBoxContainer.new()
		srow.add_theme_constant_override("separation", 6)
		scol.add_child(srow)

		var slabel := ThemeFactoryScript.make_label(
			str(ThemeFactoryScript.STAT_LABELS.get(stat_name, stat_name.to_upper())),
			11,
			ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.TEXT)
		)
		slabel.custom_minimum_size = Vector2(88, 0)
		srow.add_child(slabel)

		var blocks_box := HBoxContainer.new()
		blocks_box.add_theme_constant_override("separation", 2)
		blocks_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		srow.add_child(blocks_box)
		var blocks: Array = []
		for _b in range(10):
			var seg := ColorRect.new()
			seg.custom_minimum_size = Vector2(10, 14)
			seg.color = Color("#1A2236")
			blocks_box.add_child(seg)
			blocks.append(seg)
		_stat_blocks[stat_name] = blocks

		var eff := ThemeFactoryScript.make_label("Lv1", 11, ThemeFactoryScript.MUTED)
		eff.custom_minimum_size = Vector2(28, 0)
		srow.add_child(eff)
		_stat_effect_labels[stat_name] = eff

		var ubtn := _make_pill_button("+", Color("#00D65B"), Color("#008A3A"), Color("#03040A"), 11)
		ubtn.custom_minimum_size = Vector2(56, 28)
		ubtn.pressed.connect(func() -> void: upgrade_stat(stat_name))
		srow.add_child(ubtn)
		_stat_buttons[stat_name] = ubtn

	# Center open window for the giant rotating 3D GLB guitar
	var center_space := Control.new()
	center_space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center_space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	upper.add_child(center_space)

	# Floating Top-Right Guitar Card
	var info_panel := PanelContainer.new()
	info_panel.custom_minimum_size = Vector2(335, 0)
	info_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	info_panel.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FB8"), Color("#FFD60088"), 1, 16, 12))
	upper.add_child(info_panel)

	var icol := VBoxContainer.new()
	icol.add_theme_constant_override("separation", 6)
	info_panel.add_child(icol)

	_showcase_rarity = ThemeFactoryScript.make_label("LEGENDARY · 3D", 11, ThemeFactoryScript.GOLD)
	icol.add_child(_showcase_rarity)

	_showcase_name = _make_single_line_label("Guitarra", 20, ThemeFactoryScript.TEXT, 26)
	icol.add_child(_showcase_name)

	_showcase_meta = _make_single_line_label("Marca · Acabado", 12, ThemeFactoryScript.NEON_CYAN, 18)
	icol.add_child(_showcase_meta)

	_showcase_summary = ThemeFactoryScript.make_label("", 11, ThemeFactoryScript.MUTED)
	_showcase_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	icol.add_child(_showcase_summary)

	_buy_piece_button = _make_pill_button("EQUIPADA", Color("#FFD600"), Color("#B89600"), Color("#03040A"), 14)
	_buy_piece_button.custom_minimum_size = Vector2(0, 46)
	_buy_piece_button.pressed.connect(_on_buy_piece_pressed)
	icol.add_child(_buy_piece_button)

	# Bottom 10-guitar horizontal selector strip
	var carousel_panel := PanelContainer.new()
	carousel_panel.custom_minimum_size = Vector2(0, 114)
	carousel_panel.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FD4"), Color("#FF007F88"), 1, 16, 8))
	root.add_child(carousel_panel)

	var c_col := VBoxContainer.new()
	c_col.add_theme_constant_override("separation", 4)
	carousel_panel.add_child(c_col)

	var c_hdr := HBoxContainer.new()
	c_col.add_child(c_hdr)
	var c_title := ThemeFactoryScript.make_label("ELIGE TU GUITARRA 3D", 12, ThemeFactoryScript.NEON_CYAN)
	c_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c_hdr.add_child(c_title)
	_carousel_count = ThemeFactoryScript.make_label("1/10", 12, ThemeFactoryScript.GOLD)
	_carousel_count.custom_minimum_size = Vector2(60, 0)
	_carousel_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	c_hdr.add_child(_carousel_count)

	var c_scroll := ScrollContainer.new()
	c_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	c_col.add_child(c_scroll)

	_carousel = HBoxContainer.new()
	_carousel.add_theme_constant_override("separation", 8)
	c_scroll.add_child(_carousel)

	return root


# ---------------------------------------------------------------------------
# Tab 3: [ PERFIL & PREMIOS ]
# ---------------------------------------------------------------------------

func _build_profile_tab() -> Control:
	var root := HBoxContainer.new()
	root.name = "ProfileTab"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 16)

	var left := PanelContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FD4"), Color("#00E5FF"), 2, 18, 16))
	root.add_child(left)

	var lcol := VBoxContainer.new()
	lcol.add_theme_constant_override("separation", 12)
	left.add_child(lcol)

	lcol.add_child(ThemeFactoryScript.make_label("PERFIL DE MÚSICO", 18, ThemeFactoryScript.NEON_CYAN))
	_profile_rank_label = ThemeFactoryScript.make_label("NIVEL 1 · PROMESA DEL ROCK", 18, ThemeFactoryScript.GOLD)
	lcol.add_child(_profile_rank_label)

	_profile_stats_label = ThemeFactoryScript.make_label("", 13, ThemeFactoryScript.TEXT)
	_profile_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lcol.add_child(_profile_stats_label)

	var supa_card := PanelContainer.new()
	supa_card.add_theme_stylebox_override("panel", _arcade_panel(Color("#0E1730E6"), Color("#FFD600"), 1, 14, 12))
	lcol.add_child(supa_card)

	var supa_box := VBoxContainer.new()
	supa_box.add_theme_constant_override("separation", 6)
	supa_card.add_child(supa_box)
	supa_box.add_child(ThemeFactoryScript.make_label("SINCRONIZACIÓN SUPABASE (ESQUEMA MANSION)", 12, ThemeFactoryScript.GOLD))
	var supa_desc := ThemeFactoryScript.make_label(
		"Modo Invitado activo (guardado local). Próximamente podrás iniciar sesión con tu cuenta de Mansión Instrumental.",
		11,
		ThemeFactoryScript.MUTED
	)
	supa_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	supa_box.add_child(supa_desc)

	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FD4"), Color("#FF007F"), 2, 18, 16))
	root.add_child(right)

	var rcol := VBoxContainer.new()
	rcol.add_theme_constant_override("separation", 10)
	right.add_child(rcol)

	rcol.add_child(ThemeFactoryScript.make_label("CUPONES MANSIÓN INSTRUMENTAL", 18, ThemeFactoryScript.GOLD))
	_profile_coupons_box = VBoxContainer.new()
	_profile_coupons_box.add_theme_constant_override("separation", 8)
	rcol.add_child(_profile_coupons_box)

	return root


func _build_coupon_modal() -> void:
	_coupon_modal = PanelContainer.new()
	_coupon_modal.visible = false
	_coupon_modal.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_coupon_modal.custom_minimum_size = Vector2(520, 320)
	_coupon_modal.add_theme_stylebox_override("panel", _arcade_panel(Color("#080D1FF5"), Color("#FFD600"), 2, 20, 20))
	add_child(_coupon_modal)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	_coupon_modal.add_child(col)

	col.add_child(ThemeFactoryScript.make_label("CUPONES TIENDA · MANSIÓN INSTRUMENTAL", 16, ThemeFactoryScript.GOLD))
	_coupon_list = VBoxContainer.new()
	_coupon_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_coupon_list.add_theme_constant_override("separation", 8)
	col.add_child(_coupon_list)

	var close_btn := _make_pill_button("CERRAR", Color("#182447"), Color("#00E5FF"), ThemeFactoryScript.TEXT, 14)
	close_btn.custom_minimum_size = Vector2(0, 42)
	close_btn.pressed.connect(close_coupons)
	col.add_child(close_btn)


# ---------------------------------------------------------------------------
# Tab switching & refreshes
# ---------------------------------------------------------------------------

func _set_tab(tab: String) -> void:
	_active_tab = tab
	if _play_tab_root != null:
		_play_tab_root.visible = (tab == "setlist")
	if _armory_tab_root != null:
		_armory_tab_root.visible = (tab == "hangar")
	if _profile_tab_root != null:
		_profile_tab_root.visible = (tab == "profile")

	for tid: String in _tab_buttons.keys():
		var btn: Button = _tab_buttons[tid]
		var active := (tid == tab)
		var bg := Color("#00E5FF") if active else Color("#141D38")
		var bdr := Color("#0088AA") if active else Color("#2E4070")
		var fg := Color("#03040A") if active else ThemeFactoryScript.TEXT
		_apply_pill_style(btn, bg, bdr, fg)

	if _stage != null and is_instance_valid(_stage):
		if tab == "hangar" and _stage.has_method("enter_armory"):
			_stage.enter_armory()
		elif _stage.has_method("enter_menu"):
			_stage.enter_menu()


func _refresh_showcase() -> void:
	var piece := _get_preview_piece()
	if piece.is_empty():
		piece = get_selected_piece()
	if piece.is_empty():
		return
	var piece_id := str(piece.get("id", ""))
	var rarity := str(piece.get("rarity", "COMMON")).to_upper()
	var rarity_color: Color = ThemeFactoryScript.rarity_color(rarity)

	if _showcase_rarity != null:
		_showcase_rarity.text = "%s · MODELO 3D" % rarity
		_showcase_rarity.add_theme_color_override("font_color", rarity_color)
	if _showcase_name != null:
		_showcase_name.text = str(piece.get("name", piece_id))
	if _showcase_meta != null:
		_showcase_meta.text = "%s · %s" % [str(piece.get("brand", "")), str(piece.get("woodFinish", ""))]
	if _showcase_summary != null:
		_showcase_summary.text = str(piece.get("summary", ""))

	if _buy_piece_button != null:
		if _is_piece_unlocked(piece_id):
			if piece_id == _selected_piece_id:
				_buy_piece_button.text = "EQUIPADA"
				_buy_piece_button.disabled = true
			else:
				_buy_piece_button.text = "EQUIPAR GUITARRA"
				_buy_piece_button.disabled = false
		else:
			var price := int(piece.get("priceCoins", 0))
			_buy_piece_button.text = "COMPRAR (%d COINS)" % price
			_buy_piece_button.disabled = false


func _refresh_stats() -> void:
	if _game_state == null:
		return
	if _stats_coins != null:
		_stats_coins.text = "COINS %d" % int(_game_state.coins)
	for stat_name: String in STAT_ORDER:
		var lv := get_stat_level(stat_name)
		var blocks: Array = _stat_blocks.get(stat_name, [])
		var col: Color = ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.NEON_CYAN)
		for idx in range(blocks.size()):
			var seg := blocks[idx] as ColorRect
			if seg != null:
				seg.color = col if idx < lv else Color("#1A2236")
		var eff: Label = _stat_effect_labels.get(stat_name)
		if eff != null:
			eff.text = "Lv%d" % lv
		var btn: Button = _stat_buttons.get(stat_name)
		if btn != null:
			if lv >= 10:
				btn.text = "MÁX"
				btn.disabled = true
			else:
				var cost := get_upgrade_cost(stat_name)
				btn.text = "+%d" % cost
				btn.disabled = int(_game_state.coins) < cost


func _rebuild_carousel() -> void:
	if _carousel == null:
		return
	for child: Node in _carousel.get_children():
		_carousel.remove_child(child)
		child.queue_free()

	var unlocked_count := 0
	for item: Variant in _pieces:
		if not item is Dictionary:
			continue
		var piece: Dictionary = item
		var pid := str(piece.get("id", ""))
		var unlocked := _is_piece_unlocked(pid)
		if unlocked:
			unlocked_count += 1
		var is_selected := (pid == _selected_piece_id)
		var is_preview := (pid == _preview_piece_id)
		var rarity := str(piece.get("rarity", "COMMON")).to_upper()
		var rcol: Color = ThemeFactoryScript.rarity_color(rarity)
		var pcol := Color(str(piece.get("color", "#00E5FF")))

		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(170, 72)
		var border := ThemeFactoryScript.GOLD if is_selected else (ThemeFactoryScript.NEON_CYAN if is_preview else rcol)
		card.add_theme_stylebox_override("panel", _arcade_panel(
			Color("#101833E6") if unlocked else Color("#080B18B8"),
			border,
			2 if (is_selected or is_preview) else 1,
			12,
			6
		))
		_carousel.add_child(card)

		var vbox := VBoxContainer.new()
		vbox.add_theme_constant_override("separation", 3)
		card.add_child(vbox)

		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(0, 5)
		swatch.color = pcol
		vbox.add_child(swatch)

		var cname := _make_single_line_label(str(piece.get("name", pid)), 11, ThemeFactoryScript.TEXT if unlocked else ThemeFactoryScript.MUTED, 18)
		vbox.add_child(cname)

		var price := int(piece.get("priceCoins", 0))
		var status_text := "EQUIPADA" if is_selected else ("USAR" if unlocked else "%d COINS" % price)
		var cbtn := _make_pill_button(
			status_text,
			Color("#FFD600") if is_selected else Color("#182447"),
			Color("#B89600") if is_selected else border,
			Color("#03040A") if is_selected else ThemeFactoryScript.TEXT,
			10
		)
		cbtn.custom_minimum_size = Vector2(0, 28)
		cbtn.pressed.connect(func() -> void: _on_piece_card_pressed(pid))
		vbox.add_child(cbtn)

	if _carousel_count != null:
		_carousel_count.text = "%d/%d" % [unlocked_count, _pieces.size()]


func _refresh_setlist() -> void:
	for song_item: Variant in _songs:
		if not song_item is Dictionary:
			continue
		var song: Dictionary = song_item
		var song_id := str(song.get("songId", ""))
		var is_sel := (song_id == _selected_song_id)

		var stars := get_song_stars(song_id, _selected_difficulty)
		var star_nodes: Array = _song_star_rows.get(song_id, [])
		for i in range(star_nodes.size()):
			var snode: Variant = star_nodes[i]
			if snode != null and snode.has_method("set_filled"):
				snode.set_filled(i < stars)

		var btn: Button = _song_play_buttons.get(song_id)
		if btn != null:
			btn.text = "ELEGIDA" if is_sel else "ELEGIR"
			_apply_pill_style(
				btn,
				Color("#FFD600") if is_sel else Color("#1C294D"),
				Color("#B89600") if is_sel else Color("#3D5596"),
				Color("#03040A") if is_sel else ThemeFactoryScript.TEXT
			)

	var sel_song := get_song(_selected_song_id)
	if _selected_song_title != null:
		_selected_song_title.text = str(sel_song.get("title", "Selecciona una canción"))
	if _selected_song_meta != null:
		_selected_song_meta.text = "%s · %s · %d BPM" % [
			str(sel_song.get("artist", "")),
			str(sel_song.get("genre", "")),
			int(sel_song.get("bpm", 120)),
		]
	var sel_piece := get_selected_piece()
	if _selected_song_guitar != null:
		_selected_song_guitar.text = "Guitarra: %s" % str(sel_piece.get("name", ""))


func _refresh_selectors() -> void:
	for mode: String in _mode_buttons.keys():
		var mbtn: Button = _mode_buttons[mode]
		var active := (mode == _selected_mode)
		_apply_pill_style(
			mbtn,
			Color("#00E5FF") if active else Color("#151F3D"),
			Color("#0088AA") if active else Color("#2C3E70"),
			Color("#03040A") if active else ThemeFactoryScript.TEXT
		)
	for diff: String in _global_difficulty_buttons.keys():
		var dbtn: Button = _global_difficulty_buttons[diff]
		var active := (diff == _selected_difficulty)
		var dcol := Color(DIFFICULTY_COLORS[diff])
		_apply_pill_style(
			dbtn,
			dcol if active else Color("#151F3D"),
			dcol.darkened(0.35) if active else dcol,
			Color("#03040A") if active else ThemeFactoryScript.TEXT
		)


func _refresh_big_play() -> void:
	if _big_play_button == null:
		return
	var song := get_song(_selected_song_id)
	_big_play_button.disabled = song.is_empty() or _selected_piece_id.is_empty()


func _refresh_profile_tab() -> void:
	if _game_state == null:
		return
	if _profile_rank_label != null:
		var lv := int(_game_state.level)
		var rank := "LEYENDA DEL ESTADIO" if lv >= 8 else ("GUITARRISTA PRO" if lv >= 4 else "PROMESA DEL ROCK")
		_profile_rank_label.text = "NIVEL %d · %s" % [lv, rank]
	if _profile_stats_label != null:
		_profile_stats_label.text = (
			"XP acumulada: %d\n" % int(_game_state.xp)
			+ "Coins disponibles: %d\n" % int(_game_state.coins)
			+ "Partidas completadas: %d\n" % int(_game_state.runs_completed)
			+ "Puntaje histórico total: %d\n" % int(_game_state.total_score)
			+ "Guitarras en Armería 3D: %d / %d" % [_game_state.pieces_collected.size(), GameStateScript.COLLECTION_TOTAL]
		)
	if _profile_coupons_box != null:
		for c: Node in _profile_coupons_box.get_children():
			_profile_coupons_box.remove_child(c)
			c.queue_free()
		for code: String in COUPON_DESCRIPTIONS.keys():
			var unlocked: bool = _game_state.unlocked_coupons.has(code)
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _arcade_panel(
				Color("#101833E6") if unlocked else Color("#080B18B8"),
				ThemeFactoryScript.GOLD if unlocked else Color("#2B3550"),
				2 if unlocked else 1,
				14,
				10
			))
			var row := HBoxContainer.new()
			card.add_child(row)
			var info := VBoxContainer.new()
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(info)
			info.add_child(ThemeFactoryScript.make_label(
				code if unlocked else "CUPÓN BLOQUEADO",
				14,
				ThemeFactoryScript.GOLD if unlocked else ThemeFactoryScript.MUTED
			))
			info.add_child(ThemeFactoryScript.make_label(COUPON_DESCRIPTIONS[code], 11, ThemeFactoryScript.TEXT))
			var status := ThemeFactoryScript.make_label(
				"ACTIVO" if unlocked else "BLOQUEADO",
				11,
				Color("#00F56B") if unlocked else ThemeFactoryScript.MUTED
			)
			row.add_child(status)
			_profile_coupons_box.add_child(card)


func _populate_coupons() -> void:
	if _coupon_list == null or _game_state == null:
		return
	for c: Node in _coupon_list.get_children():
		_coupon_list.remove_child(c)
		c.queue_free()
	for code: String in COUPON_DESCRIPTIONS.keys():
		var unlocked: bool = _game_state.unlocked_coupons.has(code)
		var lbl := ThemeFactoryScript.make_label(
			"%s — %s (%s)" % [code, COUPON_DESCRIPTIONS[code], "DESBLOQUEADO" if unlocked else "BLOQUEADO"],
			13,
			ThemeFactoryScript.GOLD if unlocked else ThemeFactoryScript.MUTED
		)
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_coupon_list.add_child(lbl)


# ---------------------------------------------------------------------------
# Helpers & Arcade Styling
# ---------------------------------------------------------------------------

func _make_single_line_label(text: String, font_size: int, color: Color, min_height: int) -> Label:
	var lbl := ThemeFactoryScript.make_label(text, font_size, color)
	lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	lbl.clip_text = true
	lbl.custom_minimum_size = Vector2(0, min_height)
	return lbl


func _arcade_panel(bg: Color, border: Color, bw: int, radius: int, margin: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(radius)
	s.shadow_size = 8
	s.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	s.content_margin_left = float(margin)
	s.content_margin_right = float(margin)
	s.content_margin_top = float(margin)
	s.content_margin_bottom = float(margin)
	return s


func _make_pill_button(text: String, bg: Color, bevel: Color, fg: Color, font_size: int) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.add_theme_font_size_override("font_size", font_size)
	_apply_pill_style(btn, bg, bevel, fg)
	return btn


func _apply_pill_style(btn: Button, bg: Color, bevel: Color, fg: Color) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.border_color = bevel
	normal.border_width_left = 2
	normal.border_width_right = 2
	normal.border_width_top = 2
	normal.border_width_bottom = 5
	normal.set_corner_radius_all(14)
	normal.shadow_size = 5
	normal.shadow_color = Color(0.0, 0.0, 0.0, 0.45)

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.12)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = bg.darkened(0.08)
	pressed.border_width_bottom = 2

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg)
	btn.add_theme_color_override("font_pressed_color", fg)


func _on_toggle_glow_pressed() -> void:
	var next := not (_game_state != null and _game_state.has_method("is_ultra_neon_glow") and bool(_game_state.is_ultra_neon_glow()))
	if _game_state != null and _game_state.has_method("set_ultra_neon_glow"):
		_game_state.set_ultra_neon_glow(next)
	if _stage != null and is_instance_valid(_stage) and _stage.has_method("set_ultra_glow"):
		_stage.set_ultra_glow(next)
	_refresh_glow_toggle()


func _refresh_glow_toggle() -> void:
	if _glow_toggle_button == null:
		return
	var ultra := _game_state != null and _game_state.has_method("is_ultra_neon_glow") and bool(_game_state.is_ultra_neon_glow())
	_glow_toggle_button.text = "NEÓN: ULTRA" if ultra else "NEÓN: NORMAL"
	_apply_pill_style(
		_glow_toggle_button,
		Color("#FF007F") if ultra else Color("#14223D"),
		Color("#99004D") if ultra else Color("#00E5FF"),
		ThemeFactoryScript.TEXT
	)


func _ensure_selection() -> void:
	if _game_state != null:
		if _selected_piece_id.is_empty() or not _is_piece_unlocked(_selected_piece_id):
			if not _game_state.pieces_collected.is_empty():
				_selected_piece_id = str(_game_state.pieces_collected[0])
		if _preview_piece_id.is_empty():
			_preview_piece_id = _selected_piece_id
	if _selected_song_id.is_empty() and not _songs.is_empty():
		var first: Variant = _songs[0]
		if first is Dictionary:
			_selected_song_id = str((first as Dictionary).get("songId", ""))


func _is_piece_unlocked(piece_id: String) -> bool:
	if _game_state == null or piece_id.is_empty():
		return false
	return bool(_game_state.is_piece_collected(piece_id))


func _get_preview_piece() -> Dictionary:
	var pid := _preview_piece_id if not _preview_piece_id.is_empty() else _selected_piece_id
	if _game_state != null and not pid.is_empty():
		return _game_state.get_piece(pid)
	return {}


func _snapshot_notified_coupons() -> void:
	if _game_state == null:
		return
	_notified_coupons.clear()
	for code: String in _game_state.unlocked_coupons:
		_notified_coupons.append(code)


func _notify_new_coupons() -> void:
	if _game_state == null:
		return
	var bridge: Variant = _get_web_bridge()
	for code: String in _game_state.unlocked_coupons:
		if not _notified_coupons.has(code):
			_notified_coupons.append(code)
			if bridge != null and bridge.has_method("notify_coupon_unlocked"):
				bridge.notify_coupon_unlocked(code)


func _get_web_bridge() -> Variant:
	return get_node_or_null("/root/WebBridge")


func _make_xp_bar(fill_color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 100.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("#101628")
	bg.set_corner_radius_all(5)
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_color
	fill.set_corner_radius_all(5)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	return bar


func _read_json_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Array else []
