class_name HangarView
extends Control

## Guitar Flash Edition — Hangar + Setlist.
##
## Two clear sections:
##   * 🎸 HANGAR DE GUITARRAS — real electric-guitar gallery, four RPG stat
##     bars, store link and coupons.
##   * 🎵 SETLIST — six rock songs with per-song difficulty selector, best star
##     record and a big TOCAR button.

signal play_requested(song_id: String, difficulty: String, piece_id: String)
signal open_store_requested(product_slug: String)

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const PIECES_PATH := "res://data/pieces.json"
const STAT_ORDER := ["style", "sound", "ease", "precision"]
const DIFFICULTY_ORDER := ["easy", "normal", "hard", "expert"]
const DIFFICULTY_LABELS := {
	"easy": "FÁCIL",
	"normal": "NORMAL",
	"hard": "DIFÍCIL",
	"expert": "EXPERTO",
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

var _root: VBoxContainer
var _level_label: Label
var _xp_label: Label
var _xp_bar: ProgressBar
var _coins_label: Label
var _collection_label: Label
var _coupon_button: Button

var _hangar_tab: Button
var _setlist_tab: Button
var _hangar_page: VBoxContainer
var _setlist_page: VBoxContainer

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
var _song_star_labels: Dictionary = {}
var _song_play_buttons: Dictionary = {}
var _song_unlock_buttons: Dictionary = {}
var _song_difficulty_buttons: Dictionary = {}
var _song_panels: Dictionary = {}

var _feedback_label: Label
var _coupon_modal: PanelContainer
var _coupon_list: VBoxContainer
var _notified_coupons: Array[String] = []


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
	# Coupons already owned when the Hangar opens must not be re-notified.
	_snapshot_notified_coupons()
	_build()
	refresh()


func get_view_id() -> String:
	return "hangar"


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
	if _song_star_labels.has(song_id):
		return (_song_star_labels[song_id] as Label).text
	return _stars_text(get_song_stars(song_id))


## Selects a song (locked songs can be inspected; TOCAR stays disabled).
func select_song(song_id: String) -> bool:
	var song: Dictionary = get_song(song_id)
	if song.is_empty():
		return false
	_selected_song_id = song_id
	var available: Array = song.get("difficulties", [])
	if not available.has(_selected_difficulty):
		_selected_difficulty = str(song.get("defaultDifficulty", available[0] if not available.is_empty() else "normal"))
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
	_set_tab(false)


func show_setlist_tab() -> void:
	_set_tab(true)


func get_active_tab() -> String:
	return "setlist" if _setlist_page != null and _setlist_page.visible else "hangar"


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
	play_requested.emit(_selected_song_id, _selected_difficulty, _selected_piece_id)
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
	_collection_label.text = "COLECCIÓN %d/%d" % [
		_game_state.pieces_collected.size(), GameStateScript.COLLECTION_TOTAL,
	]
	_coupon_button.text = "CUPONES (%d)" % get_coupon_count()
	_notify_new_coupons()

	_refresh_showcase()
	_refresh_stats()
	_rebuild_carousel()
	_refresh_setlist()

	if _coupon_modal != null and _coupon_modal.visible:
		_populate_coupons()


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	scroll.add_child(margin)

	_root = VBoxContainer.new()
	_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_root.add_theme_constant_override("separation", 10)
	margin.add_child(_root)

	_build_header()
	_build_tabs()
	_build_hangar_page()
	_build_setlist_page()
	_build_coupon_modal()
	_set_tab(false)


func _build_header() -> void:
	var panel := _panel(ThemeFactoryScript.BORDER)
	_root.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var title_row := HBoxContainer.new()
	box.add_child(title_row)
	var title := ThemeFactoryScript.make_label("STUDIO RUN · GUITAR FLASH", 22, ThemeFactoryScript.ACCENT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_level_label = ThemeFactoryScript.make_label("NIVEL 1", 17, ThemeFactoryScript.TEXT)
	_level_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_level_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_level_label.custom_minimum_size = Vector2(96, 0)
	_level_label.size_flags_horizontal = Control.SIZE_SHRINK_END
	title_row.add_child(_level_label)

	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 12)
	box.add_child(info_row)
	_coins_label = ThemeFactoryScript.make_label("COINS 0", 15, ThemeFactoryScript.ACCENT)
	_coins_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_coins_label.custom_minimum_size = Vector2(110, 0)
	info_row.add_child(_coins_label)
	_collection_label = ThemeFactoryScript.make_label("COLECCIÓN 0/12", 14, ThemeFactoryScript.MUTED)
	_collection_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_collection_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_row.add_child(_collection_label)
	_coupon_button = ThemeFactoryScript.make_button("CUPONES (0)", "ghost")
	_coupon_button.add_theme_font_size_override("font_size", 13)
	_coupon_button.custom_minimum_size = Vector2(132, 40)
	_coupon_button.pressed.connect(open_coupons)
	info_row.add_child(_coupon_button)

	_xp_label = ThemeFactoryScript.make_label("XP 0 / 100", 11, ThemeFactoryScript.MUTED)
	box.add_child(_xp_label)
	_xp_bar = ThemeFactoryScript.make_progress(ThemeFactoryScript.ACCENT, 10)
	box.add_child(_xp_bar)


func _build_tabs() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_root.add_child(row)
	_hangar_tab = ThemeFactoryScript.make_button("🎸 HANGAR DE GUITARRAS", "secondary")
	_hangar_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hangar_tab.add_theme_font_size_override("font_size", 14)
	_hangar_tab.custom_minimum_size = Vector2(0, 52)
	_hangar_tab.pressed.connect(show_hangar_tab)
	row.add_child(_hangar_tab)
	_setlist_tab = ThemeFactoryScript.make_button("🎵 SETLIST (6)", "secondary")
	_setlist_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setlist_tab.add_theme_font_size_override("font_size", 14)
	_setlist_tab.custom_minimum_size = Vector2(0, 52)
	_setlist_tab.pressed.connect(show_setlist_tab)
	row.add_child(_setlist_tab)


func _build_hangar_page() -> void:
	_hangar_page = VBoxContainer.new()
	_hangar_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hangar_page.add_theme_constant_override("separation", 10)
	_root.add_child(_hangar_page)
	_build_showcase()
	_build_stats()
	_build_carousel()
	_build_actions()


func _build_showcase() -> void:
	var panel := _panel(ThemeFactoryScript.ACCENT)
	_hangar_page.add_child(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	panel.add_child(row)

	_showcase_image = TextureRect.new()
	_showcase_image.custom_minimum_size = Vector2(168, 168)
	_showcase_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_showcase_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_showcase_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_showcase_image)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 5)
	row.add_child(info)

	_showcase_name = ThemeFactoryScript.make_label("—", 18, ThemeFactoryScript.TEXT)
	info.add_child(_showcase_name)
	_showcase_meta = ThemeFactoryScript.make_label("", 12, ThemeFactoryScript.MUTED)
	_showcase_meta.autowrap_mode = TextServer.AUTOWRAP_OFF
	info.add_child(_showcase_meta)
	_showcase_rarity = ThemeFactoryScript.make_badge("COMMON", ThemeFactoryScript.MUTED)
	info.add_child(_showcase_rarity)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	info.add_child(spacer)
	_store_button = ThemeFactoryScript.make_button("VER EN TIENDA", "secondary")
	_store_button.add_theme_font_size_override("font_size", 13)
	_store_button.custom_minimum_size = Vector2(0, 44)
	_store_button.pressed.connect(press_store)
	info.add_child(_store_button)


func _build_stats() -> void:
	var panel := _panel(ThemeFactoryScript.BORDER)
	_hangar_page.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var title_row := HBoxContainer.new()
	box.add_child(title_row)
	var title := ThemeFactoryScript.make_label("4 BARRAS RPG", 13, ThemeFactoryScript.MUTED)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_stats_coins = ThemeFactoryScript.make_label("COINS 0", 12, ThemeFactoryScript.ACCENT)
	_stats_coins.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats_coins.autowrap_mode = TextServer.AUTOWRAP_OFF
	_stats_coins.custom_minimum_size = Vector2(110, 0)
	_stats_coins.size_flags_horizontal = Control.SIZE_SHRINK_END
	title_row.add_child(_stats_coins)

	for stat_name: String in STAT_ORDER:
		box.add_child(_build_stat_row(stat_name))


func _build_stat_row(stat_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 0)
	row.add_child(info)

	var color: Color = ThemeFactoryScript.STAT_COLORS.get(stat_name, ThemeFactoryScript.TEXT)
	var name_label := ThemeFactoryScript.make_label(
		str(ThemeFactoryScript.STAT_LABELS.get(stat_name, stat_name.to_upper())),
		12,
		color
	)
	info.add_child(name_label)
	var effect := ThemeFactoryScript.make_label("", 10, ThemeFactoryScript.MUTED)
	info.add_child(effect)
	_stat_effect_labels[stat_name] = effect

	var segments := HBoxContainer.new()
	segments.add_theme_constant_override("separation", 3)
	segments.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(segments)
	var blocks: Array[ColorRect] = []
	for _i in range(GameStateScript.STAT_MAX):
		var block := ThemeFactoryScript.make_stat_block(false, color)
		segments.add_child(block)
		blocks.append(block)
	_stat_blocks[stat_name] = blocks

	var plus := ThemeFactoryScript.make_button("+0", "secondary")
	plus.add_theme_font_size_override("font_size", 12)
	plus.custom_minimum_size = Vector2(78, 40)
	plus.pressed.connect(_on_upgrade_pressed.bind(stat_name))
	row.add_child(plus)
	_stat_buttons[stat_name] = plus
	return row


func _build_carousel() -> void:
	var title_row := HBoxContainer.new()
	_hangar_page.add_child(title_row)
	var title := ThemeFactoryScript.make_label("GALERÍA DE GUITARRAS ELÉCTRICAS", 13, ThemeFactoryScript.MUTED)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_carousel_count = ThemeFactoryScript.make_label("0/12", 12, ThemeFactoryScript.MUTED)
	_carousel_count.autowrap_mode = TextServer.AUTOWRAP_OFF
	_carousel_count.custom_minimum_size = Vector2(60, 0)
	_carousel_count.size_flags_horizontal = Control.SIZE_SHRINK_END
	title_row.add_child(_carousel_count)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 146)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_hangar_page.add_child(scroll)

	_carousel = HBoxContainer.new()
	_carousel.add_theme_constant_override("separation", 8)
	scroll.add_child(_carousel)


func _build_actions() -> void:
	_feedback_label = ThemeFactoryScript.make_label("", 12, ThemeFactoryScript.MUTED)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hangar_page.add_child(_feedback_label)


func _build_setlist_page() -> void:
	_setlist_page = VBoxContainer.new()
	_setlist_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setlist_page.add_theme_constant_override("separation", 10)
	_root.add_child(_setlist_page)

	var intro := ThemeFactoryScript.make_label(
		"6 CANCIONES ROCK · ELIGE DIFICULTAD · GANA ESTRELLAS Y GUITARRAS",
		13,
		ThemeFactoryScript.MUTED
	)
	intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_setlist_page.add_child(intro)

	_setlist_box = VBoxContainer.new()
	_setlist_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setlist_box.add_theme_constant_override("separation", 10)
	_setlist_page.add_child(_setlist_box)


func _build_coupon_modal() -> void:
	_coupon_modal = PanelContainer.new()
	_coupon_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_coupon_modal.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.BG, ThemeFactoryScript.ACCENT, 2, 18, 18
		)
	)
	_coupon_modal.visible = false
	_coupon_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_coupon_modal)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_coupon_modal.add_child(box)

	var title := ThemeFactoryScript.make_label("CUPONES DESBLOQUEADOS", 22, ThemeFactoryScript.ACCENT)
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
			return "Bonus PERFECT x%.2f" % (1.0 + steps * 0.15)
		"ease":
			return "PERFECT ±%d ms · GOOD ±%d ms" % [
				65 + steps * 5, 135 + steps * 8,
			]
		"precision":
			return "Daño al fallar x%.2f" % maxf(0.4, 1.0 - steps * 0.06)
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
		ThemeFactoryScript.ACCENT if selected
		else ThemeFactoryScript.rarity_color(rarity) if unlocked
		else ThemeFactoryScript.BORDER
	)

	var card := Button.new()
	card.custom_minimum_size = Vector2(94, 126)
	card.tooltip_text = str(piece.get("name", piece_id))
	card.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD if unlocked else ThemeFactoryScript.SILHOUETTE,
			border, 3 if selected else 2, 12, 5
		)
	)
	card.add_theme_stylebox_override(
		"hover",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, border, 3 if selected else 2, 12, 5
		)
	)
	card.add_theme_stylebox_override(
		"pressed",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.SILHOUETTE, ThemeFactoryScript.ACCENT, 3, 12, 5
		)
	)
	card.pressed.connect(select_piece.bind(piece_id))

	var content := VBoxContainer.new()
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 5
	content.offset_top = 5
	content.offset_right = -5
	content.offset_bottom = -5
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 2)
	card.add_child(content)

	var texture := TextureRect.new()
	texture.custom_minimum_size = Vector2(0, 58)
	texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var image_path := str(piece.get("imagePath", ""))
	if ResourceLoader.exists(image_path):
		texture.texture = load(image_path) as Texture2D
	texture.modulate = Color(1, 1, 1, 1) if unlocked else Color(0.12, 0.12, 0.14, 0.55)
	content.add_child(texture)

	var name_label := ThemeFactoryScript.make_label(
		str(piece.get("name", piece_id)),
		8,
		ThemeFactoryScript.TEXT if unlocked else ThemeFactoryScript.MUTED
	)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.clip_text = true
	content.add_child(name_label)

	var footer := ThemeFactoryScript.make_label(
		rarity if unlocked else "BLOQ · NV %d" % int(piece.get("unlockLevel", 1)),
		8,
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
	_song_star_labels.clear()
	_song_play_buttons.clear()
	_song_unlock_buttons.clear()
	_song_difficulty_buttons.clear()
	_song_panels.clear()

	for item: Variant in _songs:
		if not item is Dictionary:
			continue
		_setlist_box.add_child(_build_song_card(item))
	_refresh_tab_style()


func _build_song_card(song: Dictionary) -> PanelContainer:
	var song_id := str(song.get("songId", ""))
	var available: Array = song.get("difficulties", [])
	var unlocked: bool = _game_state.is_song_unlocked(song_id)
	var selected := song_id == _selected_song_id
	var accent := Color.from_string(str(song.get("color", "#F59E0B")), ThemeFactoryScript.ACCENT)
	var border := accent if selected else ThemeFactoryScript.BORDER
	if not unlocked:
		border = ThemeFactoryScript.BORDER

	var panel := _panel(border, 3 if selected else 2)
	panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, border, 3 if selected else 2, 14, 12
		)
	)
	panel.gui_input.connect(_on_song_panel_input.bind(song_id))
	_song_panels[song_id] = panel

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var title_row := HBoxContainer.new()
	box.add_child(title_row)
	var title := ThemeFactoryScript.make_label(
		str(song.get("title", song_id)), 18,
		accent if unlocked else ThemeFactoryScript.MUTED
	)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_row.add_child(title)
	var stars := ThemeFactoryScript.make_label(
		_stars_text(_game_state.get_best_song_stars(song_id)), 16,
		ThemeFactoryScript.OVERDRIVE_GOLD
	)
	stars.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	stars.autowrap_mode = TextServer.AUTOWRAP_OFF
	stars.custom_minimum_size = Vector2(96, 0)
	title_row.add_child(stars)
	_song_star_labels[song_id] = stars

	var meta := ThemeFactoryScript.make_label(
		"%s · %d BPM · NV %d%s" % [
			str(song.get("subtitle", "")),
			int(song.get("bpm", 0)),
			int(song.get("unlockLevel", 1)),
			"" if unlocked else " · BLOQUEADA",
		],
		11,
		ThemeFactoryScript.MUTED
	)
	meta.autowrap_mode = TextServer.AUTOWRAP_OFF
	meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	box.add_child(meta)

	var difficulty_row := HBoxContainer.new()
	difficulty_row.add_theme_constant_override("separation", 5)
	box.add_child(difficulty_row)
	var per_song_buttons: Dictionary = {}
	for difficulty: String in DIFFICULTY_ORDER:
		var available_here := available.has(difficulty)
		var button := ThemeFactoryScript.make_button(
			str(DIFFICULTY_LABELS.get(difficulty, difficulty.to_upper())),
			"secondary"
		)
		button.add_theme_font_size_override("font_size", 10)
		button.custom_minimum_size = Vector2(0, 36)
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
				Color(accent, 0.16) if selected_difficulty else ThemeFactoryScript.CARD,
				accent if selected_difficulty else ThemeFactoryScript.BORDER,
				2 if selected_difficulty else 1,
				10, 4
			)
		)
		difficulty_row.add_child(button)
		per_song_buttons[difficulty] = button
	_song_difficulty_buttons[song_id] = per_song_buttons

	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 8)
	box.add_child(action_row)

	var play := ThemeFactoryScript.make_button("TOCAR", "primary")
	play.add_theme_font_size_override("font_size", 16)
	play.custom_minimum_size = Vector2(0, 48)
	play.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play.disabled = not unlocked
	play.pressed.connect(_on_song_play_pressed.bind(song_id))
	action_row.add_child(play)
	_song_play_buttons[song_id] = play

	var unlock := ThemeFactoryScript.make_button(
		"DESBLOQUEAR · %d COINS" % int(song.get("unlockCost", 0)),
		"secondary"
	)
	unlock.add_theme_font_size_override("font_size", 10)
	unlock.custom_minimum_size = Vector2(0, 40)
	unlock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var needs_coins: bool = (
		int(song.get("unlockCost", 0)) > 0
		and not _game_state.unlocked_songs.has(song_id)
	)
	unlock.visible = needs_coins
	unlock.disabled = not needs_coins or int(_game_state.level) < int(song.get("unlockLevel", 1))
	unlock.pressed.connect(_on_song_unlock_pressed.bind(song_id))
	action_row.add_child(unlock)
	_song_unlock_buttons[song_id] = unlock

	return panel


func _stars_text(stars: int) -> String:
	var filled := clampi(stars, 0, 3)
	var parts: Array[String] = []
	for index in range(3):
		parts.append("★" if index < filled else "☆")
	return " ".join(parts)


func _refresh_tab_style() -> void:
	if _hangar_tab == null or _setlist_tab == null:
		return
	var setlist_active := _setlist_page != null and _setlist_page.visible
	_hangar_tab.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD if setlist_active else Color(ThemeFactoryScript.ACCENT, 0.18),
			ThemeFactoryScript.BORDER if setlist_active else ThemeFactoryScript.ACCENT,
			2, 12, 6
		)
	)
	_setlist_tab.add_theme_stylebox_override(
		"normal",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD if not setlist_active else Color(ThemeFactoryScript.ACCENT, 0.18),
			ThemeFactoryScript.BORDER if not setlist_active else ThemeFactoryScript.ACCENT,
			2, 12, 6
		)
	)


func _set_tab(setlist: bool) -> void:
	if _hangar_page == null or _setlist_page == null:
		return
	_hangar_page.visible = not setlist
	_setlist_page.visible = setlist
	_refresh_tab_style()


func _on_song_panel_input(event: InputEvent, song_id: String) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			select_song(song_id)


func _on_song_play_pressed(song_id: String) -> void:
	select_song(song_id)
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


## Emits `STUDIO_RUN_COUPON_UNLOCKED` for coupons that appeared after the
## Hangar opened (e.g. a run finished while this view was cached).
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


func _is_piece_unlocked(piece_id: String) -> bool:
	if _game_state == null:
		return false
	var piece: Dictionary = _game_state.get_piece(piece_id)
	if piece.is_empty():
		return false
	if _game_state.is_piece_collected(piece_id):
		return true
	return int(piece.get("unlockLevel", 1)) <= int(_game_state.level)


func _panel(border_color: Color, border_width: int = 2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, border_color, border_width, 14, 12
		)
	)
	return panel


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
		var panel := _panel(ThemeFactoryScript.ACCENT, 1)
		_coupon_list.add_child(panel)
		var box := VBoxContainer.new()
		panel.add_child(box)
		box.add_child(ThemeFactoryScript.make_label(code_text, 16, ThemeFactoryScript.ACCENT))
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
