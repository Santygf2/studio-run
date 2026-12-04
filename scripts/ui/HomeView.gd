class_name HomeView
extends Control

## Home / Pre-Run: musician level, XP, accumulated score, coupon panel,
## the three studio selector and the two entry actions.

signal play_requested(studio_id: String)
signal collection_requested

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")

const STUDIO_ORDER := ["garage", "club", "studio_pro"]

const COUPON_DESCRIPTIONS := {
	"STUDIO-RARE-10": "10% en una pieza RARE",
	"STUDIO-LEGEND-15": "15% en una pieza LEGENDARY",
	"STUDIO-HALF-20": "20% con 10/20 piezas coleccionadas",
}

var _game_state: Node = null
var _selected_studio := "garage"

var _level_label: Label
var _xp_label: Label
var _xp_bar: ProgressBar
var _score_label: Label
var _coupon_button: Button
var _studio_box: VBoxContainer
var _play_button: Button

var _coupon_modal: PanelContainer
var _coupon_list: VBoxContainer


func configure(game_state: Node) -> void:
	_game_state = game_state


func _ready() -> void:
	_build()
	refresh()


func get_view_id() -> String:
	return "home"


func refresh() -> void:
	if _game_state == null:
		return

	_level_label.text = "NIVEL %d" % int(_game_state.level)
	_xp_bar.value = float(_game_state.level_progress_ratio()) * 100.0
	if int(_game_state.level) >= GameStateScript.MAX_LEVEL:
		_xp_label.text = "XP MÁXIMA"
	else:
		var next_xp := int(GameStateScript.XP_THRESHOLDS[int(_game_state.level)])
		_xp_label.text = "XP %d / %d" % [int(_game_state.xp), next_xp]

	_score_label.text = "Puntaje acumulado: %d" % int(_game_state.total_score)
	_coupon_button.text = "CUPONES (%d)" % _game_state.unlocked_coupons.size()
	if _coupon_modal.visible:
		_populate_coupons()
	_rebuild_studios()
	_update_play_button()


func is_studio_unlocked(studio_id: String) -> bool:
	return _game_state != null and _game_state.is_studio_unlocked(studio_id)


func select_studio(studio_id: String) -> bool:
	_selected_studio = studio_id
	refresh()
	return is_studio_unlocked(studio_id)


func request_play() -> bool:
	if not is_studio_unlocked(_selected_studio):
		return false
	play_requested.emit(_selected_studio)
	return true


func open_coupons() -> void:
	_populate_coupons()
	_coupon_modal.visible = true


func close_coupons() -> void:
	_coupon_modal.visible = false


func is_coupon_panel_visible() -> bool:
	return _coupon_modal.visible


func get_coupon_count() -> int:
	if _game_state == null:
		return 0
	return _game_state.unlocked_coupons.size()


func get_selected_studio() -> String:
	return _selected_studio


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	# -- Header -------------------------------------------------------------
	var header := PanelContainer.new()
	header.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD,
			ThemeFactoryScript.BORDER,
			2,
			18,
			16
		)
	)
	root.add_child(header)

	var header_box := VBoxContainer.new()
	header_box.add_theme_constant_override("separation", 10)
	header.add_child(header_box)

	var title_row := HBoxContainer.new()
	header_box.add_child(title_row)
	var title := ThemeFactoryScript.make_label("STUDIO RUN", 22, ThemeFactoryScript.ACCENT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_level_label = ThemeFactoryScript.make_label("NIVEL 1", 20, ThemeFactoryScript.TEXT)
	_level_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_row.add_child(_level_label)

	_xp_label = ThemeFactoryScript.make_label("XP 0 / 100", 12, ThemeFactoryScript.MUTED)
	header_box.add_child(_xp_label)
	_xp_bar = ThemeFactoryScript.make_progress(ThemeFactoryScript.ACCENT, 14)
	header_box.add_child(_xp_bar)

	_score_label = ThemeFactoryScript.make_label(
		"Puntaje acumulado: 0",
		16,
		ThemeFactoryScript.TEXT
	)
	header_box.add_child(_score_label)

	# -- Coupons ------------------------------------------------------------
	_coupon_button = ThemeFactoryScript.make_button("CUPONES (0)", "ghost")
	_coupon_button.add_theme_font_size_override("font_size", 16)
	_coupon_button.pressed.connect(open_coupons)
	root.add_child(_coupon_button)

	# -- Studios ------------------------------------------------------------
	var studios_title := ThemeFactoryScript.make_label("ESTUDIOS", 14, ThemeFactoryScript.MUTED)
	root.add_child(studios_title)

	_studio_box = VBoxContainer.new()
	_studio_box.add_theme_constant_override("separation", 10)
	root.add_child(_studio_box)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)

	# -- Actions ------------------------------------------------------------
	_play_button = ThemeFactoryScript.make_button("JUGAR", "primary")
	_play_button.add_theme_font_size_override("font_size", 22)
	_play_button.pressed.connect(_on_play_pressed)
	root.add_child(_play_button)

	var collection_button := ThemeFactoryScript.make_button("COLECCIÓN", "secondary")
	collection_button.pressed.connect(_on_collection_pressed)
	root.add_child(collection_button)

	_build_coupon_modal()


func _build_coupon_modal() -> void:
	_coupon_modal = PanelContainer.new()
	_coupon_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_coupon_modal.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.BG,
			ThemeFactoryScript.ACCENT,
			2,
			20,
			20
		)
	)
	_coupon_modal.visible = false
	_coupon_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_coupon_modal)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_coupon_modal.add_child(box)

	var title := ThemeFactoryScript.make_label("CUPONES", 24, ThemeFactoryScript.ACCENT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)

	_coupon_list = VBoxContainer.new()
	_coupon_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_coupon_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_coupon_list)

	var close_button := ThemeFactoryScript.make_button("CERRAR", "secondary")
	close_button.pressed.connect(close_coupons)
	box.add_child(close_button)


func _rebuild_studios() -> void:
	_clear(_studio_box)
	for studio_id: String in STUDIO_ORDER:
		var studio: Dictionary = _game_state.get_studio(studio_id)
		if studio.is_empty():
			continue
		var unlocked := is_studio_unlocked(studio_id)
		var selected := studio_id == _selected_studio

		var panel := PanelContainer.new()
		var border := ThemeFactoryScript.ACCENT if selected else ThemeFactoryScript.BORDER
		panel.add_theme_stylebox_override(
			"panel",
			ThemeFactoryScript.panel_style(
				ThemeFactoryScript.CARD,
				border,
				2 if not selected else 3,
				16,
				12
			)
		)
		_studio_box.add_child(panel)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		panel.add_child(row)

		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 2)
		row.add_child(info)

		var name_label := ThemeFactoryScript.make_label(
			str(studio.get("name", studio_id)).to_upper(),
			17,
			ThemeFactoryScript.TEXT
		)
		info.add_child(name_label)

		var state_label := ThemeFactoryScript.make_label(
			_studio_state_text(studio_id, studio, unlocked),
			12,
			ThemeFactoryScript.MUTED if unlocked else ThemeFactoryScript.DANGER
		)
		info.add_child(state_label)

		var action_text := "SELECCIONADO" if selected else ("ELEGIR" if unlocked else "BLOQUEADO")
		var action_button := ThemeFactoryScript.make_button(
			action_text,
			"primary" if selected else "secondary"
		)
		action_button.add_theme_font_size_override("font_size", 13)
		action_button.custom_minimum_size = Vector2(130, ThemeFactoryScript.BUTTON_MIN_HEIGHT)
		action_button.disabled = not unlocked
		action_button.pressed.connect(_on_studio_pressed.bind(studio_id))
		row.add_child(action_button)


func _studio_state_text(
	studio_id: String,
	studio: Dictionary,
	unlocked: bool
) -> String:
	if unlocked:
		return "Desbloqueado · %d salas" % int(studio.get("rooms", 0))
	var parts: Array[String] = []
	var missing := int(_game_state.get_studio_missing_score(studio_id))
	if missing > 0:
		parts.append("Faltan %d pts" % missing)
	var required_level := int(GameStateScript.STUDIO_REQUIRED_LEVEL.get(studio_id, 1))
	if int(_game_state.level) < required_level:
		parts.append("Nivel %d" % required_level)
	if parts.is_empty():
		parts.append("Bloqueado")
	return "BLOQUEADO · " + " · ".join(parts)


func _update_play_button() -> void:
	var unlocked := is_studio_unlocked(_selected_studio)
	var studio: Dictionary = _game_state.get_studio(_selected_studio)
	var studio_name := str(studio.get("name", _selected_studio)).to_upper()
	_play_button.text = "JUGAR · %s" % studio_name
	_play_button.disabled = not unlocked


func _populate_coupons() -> void:
	_clear(_coupon_list)
	var coupons: Array = _game_state.unlocked_coupons if _game_state != null else []
	if coupons.is_empty():
		var empty := ThemeFactoryScript.make_label(
			"Aún no hay cupones desbloqueados.\nColecciona piezas RARE o LEGENDARY para obtenerlos.",
			15,
			ThemeFactoryScript.MUTED
		)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_coupon_list.add_child(empty)
		return
	for code: Variant in coupons:
		var code_text := str(code)
		var row := PanelContainer.new()
		row.add_theme_stylebox_override(
			"panel",
			ThemeFactoryScript.panel_style(
				ThemeFactoryScript.CARD,
				ThemeFactoryScript.ACCENT,
				1,
				12,
				12
			)
		)
		_coupon_list.add_child(row)

		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		row.add_child(box)
		box.add_child(ThemeFactoryScript.make_label(code_text, 17, ThemeFactoryScript.ACCENT))
		box.add_child(
			ThemeFactoryScript.make_label(
				str(COUPON_DESCRIPTIONS.get(code_text, "Cupón de tienda")),
				13,
				ThemeFactoryScript.MUTED
			)
		)


func _on_studio_pressed(studio_id: String) -> void:
	select_studio(studio_id)


func _on_play_pressed() -> void:
	request_play()


func _on_collection_pressed() -> void:
	collection_requested.emit()


func _clear(node: Node) -> void:
	for child: Node in node.get_children():
		node.remove_child(child)
		child.queue_free()
