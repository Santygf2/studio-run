class_name PostRunView
extends Control

## Post-Run / Ensayo General: plays the final 12 s loop and shows the exact
## score breakdown, progression rewards and the next actions.
## Share is a Fase 4 stub: it emits a signal and shows local feedback.

signal play_again
signal collection_requested
signal home_requested
signal share_requested

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")

var _result: Dictionary = {}
var _game_state: Node = null
var _audio: Node = null

var _feedback_label: Label


func configure(result: Dictionary, game_state: Node, audio: Node) -> void:
	_result = result
	_game_state = game_state
	_audio = audio


func _ready() -> void:
	_build()
	_play_final_mix()


func get_view_id() -> String:
	return "post_run"


func get_score() -> int:
	return int(_result.get("score", 0))


func trigger_share() -> void:
	_on_share_pressed()


func press_collection() -> void:
	collection_requested.emit()


func press_home() -> void:
	home_requested.emit()


func press_play_again() -> void:
	play_again.emit()


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	var title := ThemeFactoryScript.make_label("ENSAYO GENERAL", 26, ThemeFactoryScript.ACCENT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(title)

	var studio_name := str(_result.get("studioName", _result.get("studioId", "")))
	var subtitle := ThemeFactoryScript.make_label(
		"Mezcla final · %s · 12 s" % studio_name,
		13,
		ThemeFactoryScript.MUTED
	)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(subtitle)

	# -- Score --------------------------------------------------------------
	var score_panel := PanelContainer.new()
	score_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD,
			ThemeFactoryScript.ACCENT,
			2,
			18,
			14
		)
	)
	root.add_child(score_panel)
	var score_box := VBoxContainer.new()
	score_panel.add_child(score_box)
	var score_caption := ThemeFactoryScript.make_label("TOTAL", 13, ThemeFactoryScript.MUTED)
	score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_box.add_child(score_caption)
	var score_value := ThemeFactoryScript.make_label(
		"%d pts" % get_score(),
		36,
		ThemeFactoryScript.ACCENT
	)
	score_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_box.add_child(score_value)

	# -- Breakdown ----------------------------------------------------------
	var breakdown_panel := PanelContainer.new()
	breakdown_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD,
			ThemeFactoryScript.BORDER,
			2,
			16,
			12
		)
	)
	root.add_child(breakdown_panel)

	var breakdown_box := VBoxContainer.new()
	breakdown_box.add_theme_constant_override("separation", 4)
	breakdown_panel.add_child(breakdown_box)

	var breakdown: Dictionary = _result.get("breakdown", {})
	_add_row(
		breakdown_box,
		"Base",
		"%d" % int(round(float(breakdown.get("base", 0.0)))),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		breakdown_box,
		"Fusión",
		"+%d%%" % int(round(float(breakdown.get("fusionBonus", 0.0)) * 100.0)),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		breakdown_box,
		"Rareza",
		"+%d%%" % int(round(float(breakdown.get("rarityBonus", 0.0)) * 100.0)),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		breakdown_box,
		"Ruido",
		"%d%% volumen" % int(round(float(breakdown.get("volumeFactor", 1.0)) * 100.0)),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		breakdown_box,
		"Penalización",
		"-%d" % int(breakdown.get("coherencePenalty", 0)),
		ThemeFactoryScript.DANGER
	)
	_add_row(
		breakdown_box,
		"Total",
		"%d pts" % int(breakdown.get("total", 0)),
		ThemeFactoryScript.ACCENT
	)

	# -- Rewards ------------------------------------------------------------
	var rewards_panel := PanelContainer.new()
	rewards_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD,
			ThemeFactoryScript.BORDER,
			2,
			16,
			12
		)
	)
	root.add_child(rewards_panel)

	var rewards_box := VBoxContainer.new()
	rewards_box.add_theme_constant_override("separation", 4)
	rewards_panel.add_child(rewards_box)

	_add_row(
		rewards_box,
		"XP ganada",
		"+%d" % int(_result.get("xpGained", 0)),
		ThemeFactoryScript.ACCENT
	)
	_add_row(
		rewards_box,
		"Nivel",
		str(int(_result.get("level", 1))),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		rewards_box,
		"Puntaje acumulado",
		str(int(_result.get("totalScore", 0))),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		rewards_box,
		"Piezas nuevas",
		_new_pieces_text(),
		ThemeFactoryScript.TEXT
	)
	_add_row(
		rewards_box,
		"Cupón",
		_coupons_text(),
		ThemeFactoryScript.ACCENT
	)

	# -- Actions ------------------------------------------------------------
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	root.add_child(grid)

	var another := ThemeFactoryScript.make_button("OTRA RUN", "primary")
	another.pressed.connect(press_play_again)
	grid.add_child(another)

	var share := ThemeFactoryScript.make_button("COMPARTIR CANCIÓN", "secondary")
	share.add_theme_font_size_override("font_size", 15)
	share.pressed.connect(_on_share_pressed)
	grid.add_child(share)

	var collection := ThemeFactoryScript.make_button("COLECCIÓN", "secondary")
	collection.pressed.connect(press_collection)
	grid.add_child(collection)

	var home := ThemeFactoryScript.make_button("INICIO", "secondary")
	home.pressed.connect(press_home)
	grid.add_child(home)

	_feedback_label = ThemeFactoryScript.make_label("", 13, ThemeFactoryScript.MUTED)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_feedback_label)


func _add_row(parent: VBoxContainer, label_text: String, value_text: String, color: Color) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := ThemeFactoryScript.make_label(label_text, 14, ThemeFactoryScript.MUTED)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var value := ThemeFactoryScript.make_label(value_text, 14, color)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)


func _new_pieces_text() -> String:
	var new_pieces: Array = _result.get("newPieces", [])
	if new_pieces.is_empty():
		return "Ninguna"
	var names: Array[String] = []
	for piece_id: Variant in new_pieces:
		var piece: Dictionary = {}
		if _game_state != null and _game_state.has_method("get_piece"):
			piece = _game_state.get_piece(str(piece_id))
		names.append(str(piece.get("name", piece_id)))
	return ", ".join(names)


func _coupons_text() -> String:
	var coupons: Array = _result.get("newCoupons", [])
	if coupons.is_empty():
		return "Sin cupón nuevo"
	var codes: Array[String] = []
	for code: Variant in coupons:
		codes.append(str(code))
	return ", ".join(codes)


func _play_final_mix() -> void:
	if _audio == null or not _audio.has_method("sync_layers"):
		return
	if _audio.has_method("stop_all"):
		_audio.stop_all()
	var selected: Array = _result.get("selectedPieces", [])
	_audio.sync_layers(selected, float(_result.get("volumeFactor", 1.0)))


func _on_share_pressed() -> void:
	if _feedback_label != null:
		_feedback_label.text = "Compartir Canción · Disponible en Fase 4"
	share_requested.emit()
