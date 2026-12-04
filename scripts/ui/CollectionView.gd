class_name CollectionView
extends Control

## Collection grid: all 20 pieces, silhouettes for locked ones and
## "Ver en tienda" for owned pieces with a productSlug (Fase 4 bridge signal).

signal view_in_store(product_slug: String)
signal back_requested

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const PIECES_PATH := "res://data/pieces.json"
const COLLECTION_TOTAL := 20

var _game_state: Node = null
var _pieces: Array = []

var _grid: GridContainer
var _progress_label: Label
var _feedback_label: Label
var _item_count := 0
var _unlocked_count := 0


func configure(game_state: Node) -> void:
	_game_state = game_state


func _ready() -> void:
	_pieces = _read_json_array(PIECES_PATH)
	_build()


func get_view_id() -> String:
	return "collection"


func get_item_count() -> int:
	return _item_count


func get_unlocked_count() -> int:
	return _unlocked_count


func get_progress_text() -> String:
	return _progress_label.text if _progress_label != null else ""


func grid_columns() -> int:
	return _grid.columns if _grid != null else 0


func press_back() -> void:
	back_requested.emit()


func trigger_view_in_store(piece_id: String) -> bool:
	var piece: Dictionary = {}
	if _game_state != null and _game_state.has_method("get_piece"):
		piece = _game_state.get_piece(piece_id)
	if piece.is_empty():
		return false
	if not _is_collected(piece_id):
		return false
	var slug := str(piece.get("productSlug", ""))
	if slug.is_empty():
		return false
	_emit_store(slug)
	return true


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)

	var back_button := ThemeFactoryScript.make_button("VOLVER", "ghost")
	back_button.add_theme_font_size_override("font_size", 13)
	back_button.custom_minimum_size = Vector2(100, ThemeFactoryScript.BUTTON_MIN_HEIGHT)
	back_button.pressed.connect(press_back)
	header.add_child(back_button)

	var title := ThemeFactoryScript.make_label("COLECCIÓN", 22, ThemeFactoryScript.ACCENT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_child(title)

	_progress_label = ThemeFactoryScript.make_label("0 / 20", 18, ThemeFactoryScript.TEXT)
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_progress_label.custom_minimum_size = Vector2(100, 0)
	header.add_child(_progress_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	_grid = GridContainer.new()
	_grid.columns = 2
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 12)
	_grid.add_theme_constant_override("v_separation", 12)
	scroll.add_child(_grid)

	_item_count = 0
	_unlocked_count = 0
	for piece: Variant in _pieces:
		if not piece is Dictionary:
			continue
		_grid.add_child(_build_item(piece))
		_item_count += 1

	_feedback_label = ThemeFactoryScript.make_label("", 13, ThemeFactoryScript.MUTED)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_feedback_label)

	_progress_label.text = "%d / %d" % [_unlocked_count, COLLECTION_TOTAL]


func _build_item(piece: Dictionary) -> PanelContainer:
	var piece_id := str(piece.get("id", ""))
	var collected := _is_collected(piece_id)
	var rarity := str(piece.get("rarity", "COMMON")).to_upper()

	if collected:
		_unlocked_count += 1

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0, 150)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD if collected else ThemeFactoryScript.SILHOUETTE,
			ThemeFactoryScript.rarity_color(rarity) if collected else ThemeFactoryScript.BORDER,
			2,
			14,
			10
		)
	)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	if not collected:
		var silhouette := ThemeFactoryScript.make_label("???", 28, ThemeFactoryScript.MUTED)
		silhouette.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		silhouette.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		silhouette.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(silhouette)
		var locked := ThemeFactoryScript.make_label(
			"BLOQUEADA",
			11,
			ThemeFactoryScript.MUTED
		)
		locked.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(locked)
		return panel

	var name_label := ThemeFactoryScript.make_label(
		str(piece.get("name", piece_id)),
		15,
		ThemeFactoryScript.TEXT
	)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(name_label)

	var meta := ThemeFactoryScript.make_label(
		"%s · %s" % [
			str(piece.get("genre", "")).to_upper(),
			str(piece.get("layer", "")).to_upper(),
		],
		11,
		ThemeFactoryScript.MUTED
	)
	box.add_child(meta)

	var rarity_label := ThemeFactoryScript.make_label(
		rarity,
		11,
		ThemeFactoryScript.rarity_color(rarity)
	)
	box.add_child(rarity_label)

	var slug := str(piece.get("productSlug", ""))
	if not slug.is_empty():
		var store_button := ThemeFactoryScript.make_button("VER EN TIENDA", "secondary")
		store_button.add_theme_font_size_override("font_size", 12)
		store_button.pressed.connect(_on_store_pressed.bind(slug))
		box.add_child(store_button)

	return panel


func _is_collected(piece_id: String) -> bool:
	if _game_state == null or not _game_state.has_method("is_piece_collected"):
		return false
	return _game_state.is_piece_collected(piece_id)


func _on_store_pressed(slug: String) -> void:
	_emit_store(slug)


func _emit_store(slug: String) -> void:
	if _feedback_label != null:
		_feedback_label.text = "Ver en tienda · Disponible en Fase 4"
	view_in_store.emit(slug)


func _read_json_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		push_error("CollectionView: missing %s." % path)
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("CollectionView: cannot read %s." % path)
		return []
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Array:
		return parsed
	return []
