class_name HangarView
extends Control

## Overdrive 3D Edition — panoramic 1280x720 Hangar + Setlist.
##
## Left half: luminous podium with the oversized electric guitar, quick
## selector, four 10-segment RPG bars with [+] upgrades, store link and coupons.
## Right half: scrollable 12-song multi-genre setlist with genre tag, BPM,
## difficulty buttons, vector star records and a big neon [TOCAR EN VIVO].
## No Unicode stars/emoji are used anywhere: ratings are `VectorStar` nodes.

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
const MODE_ORDER := ["full", "short"]
const MODE_LABELS := {
	"full": "MODO COMPLETO (Hasta 5 min)",
	"short": "MODO RÁPIDO (~1 min)",
}
const MODE_SHORT_LABELS := {
	"full": "COMPLETO",
	"short": "RÁPIDO",
}

const COUPON_DESCRIPTIONS := {
	"STUDIO-RARE-10": "10% en una pieza RARE",
	"STUDIO-LEGEND-15": "15% en una pieza LEGENDARY",
	"STUDIO-HALF-20": "20% con 6/12 guitarras coleccionadas",
}

var _game_state: Node = null
var _audio: Node = null
var _pieces: Array = []
var _songs: Array = []

var _selected_piece_id := ""
var _selected_song_id := ""
var _selected_difficulty := "normal"
var _selected_mode := "full"
var _active_tab := "hangar"

var _level_label: Label
var _xp_label: Label
var _xp_bar: ProgressBar
var _coins_label: Label
var _collection_label: Label
var _coupon_button: Button

var _showcase_image: TextureRect
var _showcase_name: Label
var _showcase_meta: Label
var _showcase_rarity: Label
var _store_button: Button

var _stats_coins: Label
var _stat_effect_labels: Dictionary = {}
var _stat_blocks: Dictionary = {}
var _stat_buttons: Dictionary = {}

var _carousel: HBoxContainer
var _carousel_count: Label

var _setlist_box: VBoxContainer
var _setlist_scroll: ScrollContainer
var _song_star_rows: Dictionary = {}
var _song_play_buttons: Dictionary = {}
var _song_unlock_buttons: Dictionary = {}
var _song_difficulty_buttons: Dictionary = {}
var _song_panels: Dictionary = {}
var _setlist_header: Label
var _big_play_button: Button
var _mode_buttons: Dictionary = {}
var _global_difficulty_buttons: Dictionary = {}
var _play_pulse_tween: Tween

var _feedback_label: Label
var _coupon_modal: PanelContainer
var _coupon_list: VBoxContainer
var _notified_coupons: Array[String] = []

## Living 3D concert behind the glass panels.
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
	refresh()
	set_process(true)


func get_view_id() -> String:
	return "hangar"


func get_stage() -> Node3D:
	return _stage


func get_stage_viewport() -> SubViewport:
	return _stage_viewport


# ---------------------------------------------------------------------------
# Public API — hangar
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
	refresh()
	return true


## Upgrades one of the four RPG stats for the selected guitar. Persists.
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
	_coupon_modal.visible = true


func close_coupons() -> void:
	_coupon_modal.visible = false


func is_coupon_panel_visible() -> bool:
	return _coupon_modal != null and _coupon_modal.visible


# ---------------------------------------------------------------------------
# Public API — setlist
# ---------------------------------------------------------------------------

func get_song_count() -> int:
	return _songs.size()


func get_song_card_count() -> int:
	return _setlist_box.get_child_count() if _setlist_box != null else 0


func get_selected_song_id() -> String:
	return _selected_song_id


func get_selected_difficulty() -> String:
	return _selected_difficulty


## Duration master selected for the next run: "full" (default) or "short".
func get_selected_mode() -> String:
	return _selected_mode


func get_mode_button_count() -> int:
	return _mode_buttons.size()


func get_mode_button_text(mode: String) -> String:
	var button: Button = _mode_buttons.get(mode)
	return button.text if button != null else ""


func get_global_difficulty_button_count() -> int:
	return _global_difficulty_buttons.size()


## Song cards expose a neon hover state (vinyl/poster shelf).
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


## VectorStar nodes used for the song record (used by headless tests).
func get_song_star_nodes(song_id: String) -> Array:
	var nodes: Variant = _song_star_rows.get(song_id, [])
	return nodes if nodes is Array else []


## Selects a song (locked songs can be inspected; TOCAR stays disabled).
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


func get_active_tab() -> String:
	return _active_tab


## Emits the play request for the selected guitar + song + difficulty.
func request_play() -> bool:
	if _game_state == null or _selected_piece_id.is_empty():
		return false
	if not _is_piece_unlocked(_selected_piece_id):
		return false
	var song: Dictionary = get_song(_selected_song_id)
	if song.is_empty():
		return false
	if not _game_state.is_song_unlocked(_selected_song_id):
		if _feedback_label != null:
			_feedback_label.text = "Canción bloqueada. Nivel %d o desbloquéala con coins." % int(song.get("unlockLevel", 1))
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
		_xp_label.text = "XP MÁXIMA"
		_xp_bar.value = 100.0
	else:
		var next_xp := int(GameStateScript.XP_THRESHOLDS[int(_game_state.level)])
		_xp_label.text = "XP %d / %d" % [int(_game_state.xp), next_xp]
		_xp_bar.value = float(_game_state.level_progress_ratio()) * 100.0

	_coins_label.text = "COINS %d" % int(_game_state.coins)
	if _setlist_header != null:
		_setlist_header.text = "SETLIST · %d CANCIONES" % _songs.size()
	_collection_label.text = "COLECCIÓN %d/%d" % [
		_game_state.pieces_collected.size(), GameStateScript.COLLECTION_TOTAL,
	]
	_coupon_button.text = "CUPONES (%d)" % get_coupon_count()
	_notify_new_coupons()

	_refresh_showcase()
	_refresh_stats()
	_rebuild_carousel()
	_refresh_setlist()
	_refresh_selectors()
	_refresh_big_play()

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
	_stage_viewport.scaling_3d_scale = 0.72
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
	_stage_container.modulate = Color(0.68, 0.72, 0.86, 1.0)
	_stage_container.add_child(_stage_viewport)
	add_child(_stage_container)

	if _stage.has_method("enter_menu"):
		_stage.enter_menu()
	elif _stage.has_method("set_menu_mode"):
		_stage.set_menu_mode(true)


func _process(delta: float) -> void:
	if _stage == null or not is_instance_valid(_stage):
		return
	var selected := get_selected_piece()
	if _stage.has_method("update_menu"):
		_stage.update_menu(delta, selected)
	elif _stage.has_method("update_state"):
		_stage.update_state(delta, {
			"run_time": 0.0,
			"overdrive": false,
			"spectrum": [0.15, 0.1, 0.08, 0.05],
		})


# ---------------------------------------------------------------------------
# Build — split screen
# ---------------------------------------------------------------------------

func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)

	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 14)
	margin.add_child(split)

	var left := PanelContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.0
	left.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.BG, 0.78), ThemeFactoryScript.NEON_CYAN, 2, 18, 14
		)
	)
	split.add_child(left)

	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	right.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.BG, 0.78), ThemeFactoryScript.NEON_MAGENTA, 2, 18, 14
		)
	)
	split.add_child(right)

	_build_left(left)
	_build_right(right)
	_build_coupon_modal()
	_set_tab("hangar")


func _build_left(panel: PanelContainer) -> void:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	panel.add_child(scroll)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)
	scroll.add_child(root)

	# Header ---------------------------------------------------------------
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	root.add_child(header)
	var title := ThemeFactoryScript.make_label("STUDIO RUN · OVERDRIVE 3D", 18,
		ThemeFactoryScript.GOLD)
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_level_label = ThemeFactoryScript.make_label("NIVEL 1", 14, ThemeFactoryScript.TEXT)
	_level_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_level_label.custom_minimum_size = Vector2(84, 0)
	header.add_child(_level_label)
	_coins_label = ThemeFactoryScript.make_label("COINS 0", 13, ThemeFactoryScript.GOLD)
	_coins_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_coins_label.custom_minimum_size = Vector2(96, 0)
	header.add_child(_coins_label)

	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 8)
	root.add_child(info_row)
	_collection_label = ThemeFactoryScript.make_label("COLECCIÓN 0/12", 11,
		ThemeFactoryScript.MUTED)
	_collection_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_collection_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_row.add_child(_collection_label)
	_xp_label = ThemeFactoryScript.make_label("XP 0 / 100", 10, ThemeFactoryScript.MUTED)
	_xp_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	info_row.add_child(_xp_label)
	_coupon_button = ThemeFactoryScript.make_button("CUPONES (0)", "ghost")
	_coupon_button.add_theme_font_size_override("font_size", 11)
	_coupon_button.custom_minimum_size = Vector2(110, 30)
	_coupon_button.pressed.connect(open_coupons)
	info_row.add_child(_coupon_button)

	_xp_bar = ThemeFactoryScript.make_progress(ThemeFactoryScript.NEON_CYAN, 7)
	root.add_child(_xp_bar)

	# Podium ---------------------------------------------------------------
	var podium := PanelContainer.new()
	podium.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.NEON_MAGENTA, 0.08),
			Color(ThemeFactoryScript.NEON_MAGENTA, 0.55), 2, 16, 8
		)
	)
	root.add_child(podium)

	var podium_row := HBoxContainer.new()
	podium_row.add_theme_constant_override("separation", 10)
	podium.add_child(podium_row)

	_showcase_image = TextureRect.new()
	_showcase_image.custom_minimum_size = Vector2(300, 214)
	_showcase_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_showcase_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_showcase_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	podium_row.add_child(_showcase_image)

	var showcase_info := VBoxContainer.new()
	showcase_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	showcase_info.add_theme_constant_override("separation", 6)
	podium_row.add_child(showcase_info)

	_showcase_name = ThemeFactoryScript.make_label("—", 15, ThemeFactoryScript.TEXT)
	_showcase_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	showcase_info.add_child(_showcase_name)
	_showcase_meta = ThemeFactoryScript.make_label("", 10, ThemeFactoryScript.MUTED)
	_showcase_meta.autowrap_mode = TextServer.AUTOWRAP_OFF
	_showcase_meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	showcase_info.add_child(_showcase_meta)
	_showcase_rarity = ThemeFactoryScript.make_badge("COMMON", ThemeFactoryScript.MUTED)
	showcase_info.add_child(_showcase_rarity)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	showcase_info.add_child(spacer)
	_store_button = ThemeFactoryScript.make_button("VER EN TIENDA", "secondary")
	_store_button.add_theme_font_size_override("font_size", 12)
	_store_button.custom_minimum_size = Vector2(0, 38)
	_store_button.pressed.connect(press_store)
	showcase_info.add_child(_store_button)

	# Quick guitar selector ------------------------------------------------
	var selector_row := HBoxContainer.new()
	root.add_child(selector_row)
	var selector_title := ThemeFactoryScript.make_label("MIS GUITARRAS", 10,
		ThemeFactoryScript.MUTED)
	selector_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	selector_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selector_row.add_child(selector_title)
	_carousel_count = ThemeFactoryScript.make_label("0/12", 10, ThemeFactoryScript.MUTED)
	_carousel_count.autowrap_mode = TextServer.AUTOWRAP_OFF
	selector_row.add_child(_carousel_count)

	var carousel_scroll := ScrollContainer.new()
	carousel_scroll.custom_minimum_size = Vector2(0, 92)
	carousel_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	carousel_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(carousel_scroll)
	_carousel = HBoxContainer.new()
	_carousel.add_theme_constant_override("separation", 6)
	carousel_scroll.add_child(_carousel)

	# RPG stats ------------------------------------------------------------
	var stats_panel := PanelContainer.new()
	stats_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.CARD), Color(ThemeFactoryScript.NEON_CYAN, 0.45),
			1, 14, 8
		)
	)
	root.add_child(stats_panel)
	var stats_box := VBoxContainer.new()
	stats_box.add_theme_constant_override("separation", 3)
	stats_panel.add_child(stats_box)
	var stats_title_row := HBoxContainer.new()
	stats_box.add_child(stats_title_row)
	var stats_title := ThemeFactoryScript.make_label("RPG · 4 BARRAS DE 10", 10,
		ThemeFactoryScript.MUTED)
	stats_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	stats_title_row.add_child(stats_title)
	_stats_coins = ThemeFactoryScript.make_label("COINS 0", 10, ThemeFactoryScript.GOLD)
	_stats_coins.autowrap_mode = TextServer.AUTOWRAP_OFF
	stats_title_row.add_child(_stats_coins)
	for stat_name: String in STAT_ORDER:
		stats_box.add_child(_build_stat_row(stat_name))

	_feedback_label = ThemeFactoryScript.make_label("", 11, ThemeFactoryScript.MUTED)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	root.add_child(_feedback_label)


func _build_stat_row(stat_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var name_label := ThemeFactoryScript.make_label(
		str(ThemeFactoryScript.STAT_LABELS.get(stat_name, stat_name.to_upper())),
		10,
		ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.TEXT)
	)
	name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	name_label.custom_minimum_size = Vector2(86, 0)
	row.add_child(name_label)

	var segments := HBoxContainer.new()
	segments.add_theme_constant_override("separation", 2)
	segments.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	segments.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(segments)
	var color: Color = ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.TEXT)
	var blocks: Array[ColorRect] = []
	for _i in range(GameStateScript.STAT_MAX):
		var block := ThemeFactoryScript.make_stat_block(false, color)
		block.custom_minimum_size = Vector2(12, 14)
		segments.add_child(block)
		blocks.append(block)
	_stat_blocks[stat_name] = blocks

	var effect := ThemeFactoryScript.make_label("", 9, ThemeFactoryScript.MUTED)
	effect.autowrap_mode = TextServer.AUTOWRAP_OFF
	effect.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	effect.custom_minimum_size = Vector2(124, 0)
	effect.size_flags_horizontal = Control.SIZE_SHRINK_END
	_stat_effect_labels[stat_name] = effect
	row.add_child(effect)

	var plus := ThemeFactoryScript.make_button("+0", "secondary")
	plus.add_theme_font_size_override("font_size", 10)
	plus.custom_minimum_size = Vector2(58, 28)
	plus.pressed.connect(_on_upgrade_pressed.bind(stat_name))
	row.add_child(plus)
	_stat_buttons[stat_name] = plus
	return row


func _build_right(panel: PanelContainer) -> void:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	panel.add_child(root)

	var header_row := HBoxContainer.new()
	root.add_child(header_row)
	_setlist_header = ThemeFactoryScript.make_label("SETLIST · 12 CANCIONES",
		17, ThemeFactoryScript.NEON_CYAN)
	_setlist_header.autowrap_mode = TextServer.AUTOWRAP_OFF
	_setlist_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_child(_setlist_header)
	var genre_hint := ThemeFactoryScript.make_label("MULTI-GÉNERO", 10,
		ThemeFactoryScript.MUTED)
	genre_hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	header_row.add_child(genre_hint)

	# Duration master selector (top of the setlist): full 5 min vs 1 min rush.
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	root.add_child(mode_row)
	_mode_buttons.clear()
	for mode: String in MODE_ORDER:
		var mode_button := ThemeFactoryScript.make_button(
			str(MODE_LABELS.get(mode, mode.to_upper())), "ghost"
		)
		mode_button.add_theme_font_size_override("font_size", 12)
		mode_button.custom_minimum_size = Vector2(0, 38)
		mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mode_button.tooltip_text = (
			"Canción completa con intro, solos y outro"
			if mode == "full" else "Clímax de ~1 minuto para sesiones rápidas"
		)
		mode_button.pressed.connect(set_song_mode.bind(mode))
		mode_row.add_child(mode_button)
		_mode_buttons[mode] = mode_button

	# Difficulty selector for the selected song.
	var difficulty_row := HBoxContainer.new()
	difficulty_row.add_theme_constant_override("separation", 6)
	root.add_child(difficulty_row)
	var difficulty_caption := ThemeFactoryScript.make_label("DIFICULTAD", 10,
		ThemeFactoryScript.MUTED)
	difficulty_caption.autowrap_mode = TextServer.AUTOWRAP_OFF
	difficulty_caption.custom_minimum_size = Vector2(78, 0)
	difficulty_row.add_child(difficulty_caption)
	_global_difficulty_buttons.clear()
	for difficulty: String in DIFFICULTY_ORDER:
		var button := ThemeFactoryScript.make_button(
			str(DIFFICULTY_LABELS.get(difficulty, difficulty.to_upper())), "ghost"
		)
		button.add_theme_font_size_override("font_size", 11)
		button.custom_minimum_size = Vector2(0, 34)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_on_global_difficulty_pressed.bind(difficulty))
		difficulty_row.add_child(button)
		_global_difficulty_buttons[difficulty] = button

	_setlist_scroll = ScrollContainer.new()
	_setlist_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_setlist_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_setlist_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	root.add_child(_setlist_scroll)

	_setlist_box = VBoxContainer.new()
	_setlist_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setlist_box.add_theme_constant_override("separation", 7)
	_setlist_scroll.add_child(_setlist_box)

	_big_play_button = ThemeFactoryScript.make_button("TOCAR EN VIVO", "primary")
	_big_play_button.add_theme_font_size_override("font_size", 20)
	_big_play_button.custom_minimum_size = Vector2(0, 60)
	_big_play_button.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.GOLD, ThemeFactoryScript.NEON_CYAN, 3, 16, 10
		)
	)
	_big_play_button.pressed.connect(_on_big_play_pressed)
	root.add_child(_big_play_button)


func _build_coupon_modal() -> void:
	_coupon_modal = PanelContainer.new()
	_coupon_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_coupon_modal.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.BG, ThemeFactoryScript.NEON_CYAN, 2, 18, 18
		)
	)
	_coupon_modal.visible = false
	_coupon_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_coupon_modal)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_coupon_modal.add_child(box)

	var title := ThemeFactoryScript.make_label("CUPONES DESBLOQUEADOS", 22,
		ThemeFactoryScript.GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)

	_coupon_list = VBoxContainer.new()
	_coupon_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_coupon_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_coupon_list)

	var close := ThemeFactoryScript.make_button("CERRAR", "secondary")
	close.pressed.connect(close_coupons)
	box.add_child(close)


# ---------------------------------------------------------------------------
# Refresh — hangar
# ---------------------------------------------------------------------------

func _refresh_showcase() -> void:
	var piece := get_selected_piece()
	if piece.is_empty():
		_showcase_name.text = "Sin guitarra"
		_showcase_meta.text = ""
		_showcase_rarity.text = "—"
		_showcase_image.texture = null
		_store_button.disabled = true
		return

	var image_path := str(piece.get("imagePath", ""))
	_showcase_image.texture = (
		load(image_path) as Texture2D if ResourceLoader.exists(image_path) else null
	)
	_showcase_name.text = str(piece.get("name", _selected_piece_id))
	_showcase_meta.text = "GUITARRA ELÉCTRICA · NV %d" % int(piece.get("unlockLevel", 1))
	var rarity := str(piece.get("rarity", "COMMON")).to_upper()
	_showcase_rarity.text = rarity
	var rarity_color: Color = ThemeFactoryScript.rarity_color(rarity)
	_showcase_rarity.add_theme_color_override("font_color", rarity_color)
	_showcase_rarity.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(Color(rarity_color, 0.12), rarity_color, 1, 11, 4)
	)
	_store_button.disabled = str(piece.get("productSlug", "")).is_empty()
	if _stage != null and is_instance_valid(_stage) \
			and _stage.has_method("set_showcase_piece"):
		_stage.set_showcase_piece(piece)


func _refresh_stats() -> void:
	if _stats_coins != null:
		_stats_coins.text = "COINS %d" % int(_game_state.coins)
	for stat_name: String in STAT_ORDER:
		var level := get_stat_level(stat_name)
		var color: Color = ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.TEXT)
		var blocks: Array = _stat_blocks.get(stat_name, [])
		for i in range(blocks.size()):
			(blocks[i] as ColorRect).color = (
				color if i < level else ThemeFactoryScript.SILHOUETTE
			)
			(blocks[i] as ColorRect).modulate = (
				Color(1, 1, 1, 1) if i < level else Color(1, 1, 1, 0.85)
			)
		var effect_label: Label = _stat_effect_labels.get(stat_name)
		if effect_label != null:
			effect_label.text = _stat_effect_text(stat_name, level)
		var plus: Button = _stat_buttons.get(stat_name)
		if plus != null:
			if level >= GameStateScript.STAT_MAX:
				plus.text = "MAX"
				plus.disabled = true
			else:
				var cost := int(_game_state.get_upgrade_cost(level))
				plus.text = "+%d" % cost
				plus.disabled = int(_game_state.coins) < cost


func _stat_effect_text(stat_name: String, level: int) -> String:
	var steps := level - GameStateScript.STAT_MIN
	match stat_name:
		"style":
			return "Puntos x%.2f" % (1.0 + steps * 0.12)
		"sound":
			return "PERFECT x%.2f" % (1.0 + steps * 0.15)
		"ease":
			return "±%d ms" % (65 + steps * 5)
		"precision":
			return "Daño x%.2f" % maxf(0.4, 1.0 - steps * 0.06)
	return ""


func _rebuild_carousel() -> void:
	if _carousel == null:
		return
	_clear(_carousel)
	var unlocked_count := 0
	for item: Variant in _pieces:
		if not item is Dictionary:
			continue
		var piece: Dictionary = item
		var piece_id := str(piece.get("id", ""))
		var unlocked := _is_piece_unlocked(piece_id)
		if unlocked:
			unlocked_count += 1
		_carousel.add_child(_build_piece_card(piece, unlocked))
	_carousel_count.text = "%d/%d" % [unlocked_count, _pieces.size()]


func _build_piece_card(piece: Dictionary, unlocked: bool) -> Button:
	var piece_id := str(piece.get("id", ""))
	var rarity := str(piece.get("rarity", "COMMON")).to_upper()
	var selected := piece_id == _selected_piece_id
	var border: Color = (
		ThemeFactoryScript.GOLD if selected
		else ThemeFactoryScript.rarity_color(rarity) if unlocked
		else ThemeFactoryScript.BORDER
	)

	var card := Button.new()
	card.custom_minimum_size = Vector2(68, 86)
	card.tooltip_text = str(piece.get("name", piece_id))
	card.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD if unlocked else ThemeFactoryScript.SILHOUETTE,
			border, 3 if selected else 1, 10, 3
		)
	)
	card.add_theme_stylebox_override(
		"hover",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, border, 2, 10, 3
		)
	)
	card.add_theme_stylebox_override(
		"pressed",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.SILHOUETTE, ThemeFactoryScript.GOLD, 2, 10, 3
		)
	)
	card.pressed.connect(select_piece.bind(piece_id))

	var content := VBoxContainer.new()
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 3
	content.offset_top = 3
	content.offset_right = -3
	content.offset_bottom = -3
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 1)
	card.add_child(content)

	var texture := TextureRect.new()
	texture.custom_minimum_size = Vector2(0, 54)
	texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var image_path := str(piece.get("imagePath", ""))
	if ResourceLoader.exists(image_path):
		texture.texture = load(image_path) as Texture2D
	texture.modulate = Color(1, 1, 1, 1) if unlocked else Color(0.12, 0.12, 0.14, 0.55)
	content.add_child(texture)

	var footer := ThemeFactoryScript.make_label(
		rarity if unlocked else "NV%d" % int(piece.get("unlockLevel", 1)),
		7,
		ThemeFactoryScript.rarity_color(rarity) if unlocked else ThemeFactoryScript.MUTED
	)
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.autowrap_mode = TextServer.AUTOWRAP_OFF
	footer.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	content.add_child(footer)
	return card


# ---------------------------------------------------------------------------
# Refresh — setlist
# ---------------------------------------------------------------------------

func _refresh_setlist() -> void:
	if _setlist_box == null or _game_state == null:
		return
	_clear(_setlist_box)
	_song_star_rows.clear()
	_song_play_buttons.clear()
	_song_unlock_buttons.clear()
	_song_difficulty_buttons.clear()
	_song_panels.clear()

	for item: Variant in _songs:
		if not item is Dictionary:
			continue
		_setlist_box.add_child(_build_song_card(item))


func _build_song_card(song: Dictionary) -> PanelContainer:
	var song_id := str(song.get("songId", ""))
	var available: Array = song.get("difficulties", [])
	var unlocked: bool = _game_state.is_song_unlocked(song_id)
	var selected := song_id == _selected_song_id
	var accent := Color.from_string(str(song.get("color", "#F59E0B")), ThemeFactoryScript.ACCENT)
	var border := accent if selected else Color(ThemeFactoryScript.BORDER, 0.35)
	if not unlocked:
		border = Color(ThemeFactoryScript.BORDER, 0.20)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.CARD), border, 3 if selected else 1, 12, 8
		)
	)
	panel.gui_input.connect(_on_song_panel_input.bind(song_id))
	panel.mouse_entered.connect(_on_song_panel_hover.bind(song_id, true))
	panel.mouse_exited.connect(_on_song_panel_hover.bind(song_id, false))
	panel.set_meta("neon_glow", 1.0 if selected else 0.0)
	_song_panels[song_id] = panel

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	box.add_child(title_row)
	var title := ThemeFactoryScript.make_label(
		str(song.get("title", song_id)), 14,
		accent if unlocked else ThemeFactoryScript.MUTED
	)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_row.add_child(title)

	var genre := ThemeFactoryScript.make_badge(
		str(song.get("genreTag", "ROCK")), accent
	)
	genre.add_theme_font_size_override("font_size", 8)
	genre.custom_minimum_size = Vector2(96, 18)
	title_row.add_child(genre)

	var star_row := HBoxContainer.new()
	star_row.add_theme_constant_override("separation", 2)
	star_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_row.add_child(star_row)
	var record: int = int(_game_state.get_best_song_stars(song_id))
	var star_nodes: Array = []
	for index in range(3):
		var star := VectorStarScript.new(18.0, index < record)
		star.custom_minimum_size = Vector2(20, 20)
		star.size = Vector2(20, 20)
		star_row.add_child(star)
		star_nodes.append(star)
	_song_star_rows[song_id] = star_nodes

	var meta := ThemeFactoryScript.make_label(
		"%d BPM · NV %d%s" % [
			int(song.get("bpm", 0)),
			int(song.get("unlockLevel", 1)),
			"" if unlocked else " · BLOQUEADA",
		],
		9,
		ThemeFactoryScript.MUTED
	)
	meta.autowrap_mode = TextServer.AUTOWRAP_OFF
	meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(meta)

	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 4)
	box.add_child(action_row)

	var difficulty_row := HBoxContainer.new()
	difficulty_row.add_theme_constant_override("separation", 3)
	difficulty_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_child(difficulty_row)
	var per_song_buttons: Dictionary = {}
	for difficulty: String in DIFFICULTY_ORDER:
		var available_here := available.has(difficulty)
		var button := ThemeFactoryScript.make_button(
			str(DIFFICULTY_LABELS.get(difficulty, difficulty.to_upper())),
			"ghost"
		)
		button.add_theme_font_size_override("font_size", 9)
		button.custom_minimum_size = Vector2(0, 26)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.disabled = not available_here
		button.set_meta("difficulty", difficulty)
		if available_here:
			button.pressed.connect(set_song_difficulty.bind(song_id, difficulty))
		var selected_difficulty := (
			song_id == _selected_song_id and _selected_difficulty == difficulty
		)
		button.add_theme_stylebox_override(
			"normal",
			ThemeFactoryScript.panel_style(
				Color(accent, 0.22) if selected_difficulty else Color(0, 0, 0, 0),
				accent if selected_difficulty else Color(ThemeFactoryScript.BORDER, 0.28),
				2 if selected_difficulty else 1,
				8, 2
			)
		)
		difficulty_row.add_child(button)
		per_song_buttons[difficulty] = button
	_song_difficulty_buttons[song_id] = per_song_buttons

	var play := ThemeFactoryScript.make_button("TOCAR", "primary")
	play.add_theme_font_size_override("font_size", 11)
	play.custom_minimum_size = Vector2(80, 28)
	play.disabled = not unlocked
	play.pressed.connect(_on_song_play_pressed.bind(song_id))
	action_row.add_child(play)
	_song_play_buttons[song_id] = play

	if int(song.get("unlockCost", 0)) > 0 and not _game_state.unlocked_songs.has(song_id):
		var unlock := ThemeFactoryScript.make_button(
			"%d c" % int(song.get("unlockCost", 0)), "secondary"
		)
		unlock.add_theme_font_size_override("font_size", 9)
		unlock.custom_minimum_size = Vector2(58, 28)
		unlock.disabled = int(_game_state.level) < int(song.get("unlockLevel", 1))
		unlock.pressed.connect(_on_song_unlock_pressed.bind(song_id))
		action_row.add_child(unlock)
		_song_unlock_buttons[song_id] = unlock

	return panel


## Repaints the top mode / difficulty selectors and the song cards without
## rebuilding the whole list.
func _refresh_selectors() -> void:
	for mode: String in MODE_ORDER:
		var button: Button = _mode_buttons.get(mode)
		if button == null:
			continue
		var selected := _selected_mode == mode
		button.add_theme_stylebox_override(
			"normal",
			ThemeFactoryScript.panel_style(
				Color(ThemeFactoryScript.NEON_CYAN, 0.24 if selected else 0.0),
				ThemeFactoryScript.NEON_CYAN if selected
				else Color(ThemeFactoryScript.BORDER, 0.30),
				2 if selected else 1, 12, 6
			)
		)
		button.add_theme_color_override(
			"font_color",
			ThemeFactoryScript.GOLD if selected else ThemeFactoryScript.TEXT
		)
	var song := get_song(_selected_song_id)
	var available: Array = song.get("difficulties", [])
	for difficulty: String in DIFFICULTY_ORDER:
		var button: Button = _global_difficulty_buttons.get(difficulty)
		if button == null:
			continue
		var is_available := available.has(difficulty)
		var selected := _selected_difficulty == difficulty
		button.disabled = not is_available
		var accent := Color.from_string(
			str(song.get("color", "#F59E0B")), ThemeFactoryScript.ACCENT
		)
		button.add_theme_stylebox_override(
			"normal",
			ThemeFactoryScript.panel_style(
				Color(accent, 0.22 if selected else 0.0),
				accent if selected else Color(ThemeFactoryScript.BORDER, 0.30),
				2 if selected else 1, 10, 5
			)
		)
		button.add_theme_color_override(
			"font_color",
			accent if selected else ThemeFactoryScript.TEXT
		)


func _refresh_big_play() -> void:
	if _big_play_button == null or _game_state == null:
		return
	var song := get_song(_selected_song_id)
	var unlocked: bool = not song.is_empty() and bool(_game_state.is_song_unlocked(_selected_song_id))
	var label := "¡TOCAR AHORA!"
	if not song.is_empty():
		label += " · %s · %s" % [
			str(DIFFICULTY_LABELS.get(_selected_difficulty, "NORMAL")),
			str(MODE_SHORT_LABELS.get(_selected_mode, "COMPLETO")),
		]
	_big_play_button.text = label
	_big_play_button.disabled = not unlocked
	_big_play_button.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.GOLD if unlocked else ThemeFactoryScript.SILHOUETTE,
			ThemeFactoryScript.NEON_CYAN if unlocked else ThemeFactoryScript.MUTED,
			3, 16, 10
		)
	)
	if unlocked and (_play_pulse_tween == null or not _play_pulse_tween.is_valid()):
		_start_play_pulse()


func _start_play_pulse() -> void:
	if _big_play_button == null:
		return
	if _play_pulse_tween != null and _play_pulse_tween.is_valid():
		_play_pulse_tween.kill()
	_big_play_button.pivot_offset = Vector2(0, 0)
	_play_pulse_tween = create_tween().set_loops()
	_play_pulse_tween.tween_property(
		_big_play_button, "modulate", Color(1.0, 1.0, 1.0, 1.0), 0.55
	)
	_play_pulse_tween.tween_property(
		_big_play_button, "modulate", Color(1.16, 1.10, 0.55, 1.0), 0.55
	)


func _set_tab(tab: String) -> void:
	_active_tab = tab
	if _setlist_header != null:
		_setlist_header.add_theme_color_override(
			"font_color",
			ThemeFactoryScript.GOLD if tab == "setlist" else ThemeFactoryScript.NEON_CYAN
		)
	if tab == "setlist" and _setlist_scroll != null:
		_setlist_scroll.scroll_vertical = 0


## Neon glow when the pointer crosses a vinyl/poster song card.
func _on_song_panel_hover(song_id: String, hovered: bool) -> void:
	var panel: PanelContainer = _song_panels.get(song_id)
	if panel == null or not is_instance_valid(panel):
		return
	var song := get_song(song_id)
	var accent := Color.from_string(
		str(song.get("color", "#F59E0B")), ThemeFactoryScript.ACCENT
	)
	var selected := song_id == _selected_song_id
	var glow := 1.0 if (hovered or selected) else 0.0
	panel.set_meta("neon_glow", glow)
	var border := accent if (hovered or selected) \
		else Color(ThemeFactoryScript.BORDER, 0.35)
	var bg := ThemeFactoryScript.CARD
	if hovered:
		bg = ThemeFactoryScript.CARD.lightened(0.10)
		border = accent.lightened(0.25)
	panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(bg, 0.92), border, 3 if (hovered or selected) else 1, 12, 8
		)
	)
	panel.modulate = Color(1.10, 1.06, 0.92, 1.0) if hovered else Color.WHITE


func _on_global_difficulty_pressed(difficulty: String) -> void:
	if _selected_song_id.is_empty():
		return
	set_song_difficulty(_selected_song_id, difficulty)


func _on_song_panel_input(event: InputEvent, song_id: String) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			select_song(song_id)


func _on_song_play_pressed(song_id: String) -> void:
	select_song(song_id)
	request_play()


func _on_big_play_pressed() -> void:
	show_setlist_tab()
	request_play()


func _on_song_unlock_pressed(song_id: String) -> void:
	if _game_state == null:
		return
	var result: Dictionary = _game_state.unlock_song(song_id)
	if bool(result.get("ok", false)):
		_feedback_label.text = "Canción desbloqueada · -%d coins" % int(result.get("cost", 0))
		refresh()
	else:
		_feedback_label.text = "No se pudo desbloquear: %s" % str(result.get("reason", ""))


# ---------------------------------------------------------------------------
# WebBridge / coupons
# ---------------------------------------------------------------------------

func _get_web_bridge() -> Variant:
	return get_node_or_null("/root/WebBridge")


func _snapshot_notified_coupons() -> void:
	_notified_coupons.clear()
	if _game_state == null:
		return
	for code: Variant in _game_state.unlocked_coupons:
		_notified_coupons.append(str(code))


func _notify_new_coupons() -> void:
	if _game_state == null:
		return
	var bridge: Variant = _get_web_bridge()
	for code: Variant in _game_state.unlocked_coupons:
		var code_text := str(code)
		if _notified_coupons.has(code_text):
			continue
		_notified_coupons.append(code_text)
		if bridge != null and bridge.has_method("notify_coupon"):
			bridge.notify_coupon(code_text)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _ensure_selection() -> void:
	if _game_state == null:
		return
	if _pieces.is_empty():
		return

	if _selected_piece_id.is_empty() or not _is_piece_unlocked(_selected_piece_id):
		_selected_piece_id = ""
		for item: Variant in _pieces:
			if item is Dictionary and _is_piece_unlocked(str(item.get("id", ""))):
				_selected_piece_id = str(item.get("id", ""))
				break
		if _selected_piece_id.is_empty():
			_selected_piece_id = str((_pieces[0] as Dictionary).get("id", ""))

	if _selected_song_id.is_empty() or get_song(_selected_song_id).is_empty():
		for item: Variant in _songs:
			if not item is Dictionary:
				continue
			var song_id := str((item as Dictionary).get("songId", ""))
			if _game_state.is_song_unlocked(song_id):
				_selected_song_id = song_id
				break
		if _selected_song_id.is_empty() and not _songs.is_empty():
			_selected_song_id = str((_songs[0] as Dictionary).get("songId", ""))
		var song := get_song(_selected_song_id)
		var available: Array = song.get("difficulties", [])
		if not available.has(_selected_difficulty):
			_selected_difficulty = str(song.get(
				"defaultDifficulty",
				available[0] if not available.is_empty() else "normal"
			))
		var modes: Variant = song.get("modes", ["full"])
		if modes is Array and not (modes as Array).is_empty() \
				and not (modes as Array).has(_selected_mode):
			_selected_mode = str(song.get("defaultMode", "full"))


func _is_piece_unlocked(piece_id: String) -> bool:
	if _game_state == null:
		return false
	var piece: Dictionary = _game_state.get_piece(piece_id)
	if piece.is_empty():
		return false
	if _game_state.is_piece_collected(piece_id):
		return true
	return int(piece.get("unlockLevel", 1)) <= int(_game_state.level)


func _on_upgrade_pressed(stat_name: String) -> void:
	var result := upgrade_stat(stat_name)
	if _feedback_label == null:
		return
	if bool(result.get("ok", false)):
		_feedback_label.text = "%s mejorado a nivel %d · -%d coins" % [
			str(ThemeFactoryScript.STAT_LABELS.get(stat_name, stat_name)),
			int(result.get("level", 1)),
			int(result.get("cost", 0)),
		]
	elif str(result.get("reason", "")) == "insufficient_coins":
		_feedback_label.text = "Faltan coins para esta mejora."
	elif str(result.get("reason", "")) == "max_level":
		_feedback_label.text = "Ese atributo ya está al máximo."


func _populate_coupons() -> void:
	if _coupon_list == null or _game_state == null:
		return
	_clear(_coupon_list)
	var coupons: Array = _game_state.unlocked_coupons
	if coupons.is_empty():
		var empty := ThemeFactoryScript.make_label(
			"Aún no hay cupones.\nConsigue guitarras RARE o LEGENDARY en las runs.",
			14,
			ThemeFactoryScript.MUTED
		)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_coupon_list.add_child(empty)
		return
	for code: Variant in coupons:
		var code_text := str(code)
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override(
			"panel",
			ThemeFactoryScript.panel_style(
				ThemeFactoryScript.CARD, ThemeFactoryScript.GOLD, 1, 12, 10
			)
		)
		_coupon_list.add_child(panel)
		var box := VBoxContainer.new()
		panel.add_child(box)
		box.add_child(ThemeFactoryScript.make_label(code_text, 16, ThemeFactoryScript.GOLD))
		box.add_child(
			ThemeFactoryScript.make_label(
				str(COUPON_DESCRIPTIONS.get(code_text, "Cupón de tienda")),
				12,
				ThemeFactoryScript.MUTED
			)
		)


func _read_json_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		push_error("HangarView: missing %s." % path)
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("HangarView: cannot read %s." % path)
		return []
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Array:
		return parsed
	push_error("HangarView: %s must contain a JSON array." % path)
	return []


func _clear(node: Node) -> void:
	for child: Node in node.get_children():
		node.remove_child(child)
		child.queue_free()
