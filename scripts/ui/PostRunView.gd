class_name PostRunView
extends Control

## Overdrive 3D Edition — panoramic post-run celebration (1280x720).
##
## Three large animated `VectorStar` ratings (no Unicode glyphs), total score,
## full breakdown, new electric guitar / coupon card and clean next actions.
## Replay encoding + WebBridge contract are unchanged.

signal play_again
signal hangar_requested
signal setlist_requested
signal open_store_requested(product_slug: String)
signal share_requested

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const VectorStarScript = preload("res://scripts/ui/VectorStar.gd")
const ReplayCodecScript = preload("res://scripts/core/ReplayCodec.gd")
const COUPON_CODES := ["STUDIO-RARE-10", "STUDIO-LEGEND-15", "STUDIO-HALF-20"]
const DIFFICULTY_LABELS := {
	"easy": "FÁCIL",
	"normal": "NORMAL",
	"hard": "DIFÍCIL",
	"expert": "EXPERTO",
}

var _result: Dictionary = {}
var _game_state: Node = null
var _audio: Node = null

var _feedback_label: Label
var _store_button: Button
var _summary_text := ""
var _star_nodes: Array = []
var _score_value_label: Label
var _spark_texture: Texture2D
var _unlock_modal: Control
var _store_slug := ""
var _last_share_token := ""


func configure(result: Dictionary, game_state: Node, audio: Node = null) -> void:
	_result = result.duplicate(true)
	_game_state = game_state
	_audio = audio


func _ready() -> void:
	_build()
	_notify_new_coupons()
	_animate_stars()
	_animate_score()
	call_deferred("_maybe_show_unlock_modal")


func get_view_id() -> String:
	return "post_run"


func get_score() -> int:
	return int(_result.get("score", 0))


func get_stars() -> int:
	return int(_result.get("stars", 0))


func get_star_nodes() -> Array:
	return _star_nodes


func get_result() -> Dictionary:
	return _result.duplicate(true)


func get_summary_text() -> String:
	return _summary_text


func is_unlock_modal_visible() -> bool:
	return _unlock_modal != null and _unlock_modal.visible


func close_unlock_modal() -> void:
	if _unlock_modal != null:
		_unlock_modal.visible = false


func press_play_again() -> void:
	play_again.emit()


func press_hangar() -> void:
	hangar_requested.emit()


func press_setlist() -> void:
	setlist_requested.emit()


func press_store() -> bool:
	if _store_slug.is_empty():
		if _feedback_label != null:
			_feedback_label.text = "Esta guitarra no tiene enlace de tienda."
		return false
	var bridge: Variant = _get_web_bridge()
	if bridge != null and bridge.has_method("open_product"):
		bridge.open_product(_store_slug)
	open_store_requested.emit(_store_slug)
	return true


## Encodes this run as a Base64URL replay token, copies it and notifies the
## embedding page (Web) with `STUDIO_RUN_SHARE_REPLAY`.
func trigger_share() -> void:
	var token := ReplayCodecScript.encode_replay(_build_replay_payload())
	_last_share_token = token
	var bridge: Variant = _get_web_bridge()
	if bridge != null and bridge.has_method("share_replay"):
		bridge.share_replay(token)
	if _feedback_label != null:
		_feedback_label.text = "¡Link copiado / listo para compartir!"
	share_requested.emit()


func get_last_share_token() -> String:
	return _last_share_token


func get_feedback_text() -> String:
	return _feedback_label.text if _feedback_label != null else ""


func get_store_slug() -> String:
	return _store_slug


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)

	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 16)
	margin.add_child(split)

	var left := PanelContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.08
	left.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.BG, 0.78), ThemeFactoryScript.GOLD, 2, 18, 16
		)
	)
	split.add_child(left)

	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	right.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.BG, 0.78), ThemeFactoryScript.NEON_CYAN, 2, 18, 16
		)
	)
	split.add_child(right)

	_build_left(left)
	_build_right(right)
	_build_unlock_modal()

	_summary_text = "%s · %s · STARS %d · Score %d · PERFECT %d · GOOD %d · MISS %d · Combo %d" % [
		str(_result.get("songTitle", "Canción")),
		str(_result.get("difficulty", "normal")).to_upper(),
		get_stars(),
		get_score(),
		int(_result.get("perfect", 0)),
		int(_result.get("good", 0)),
		int(_result.get("miss", 0)),
		int(_result.get("maxCombo", 0)),
	]


func _build_left(panel: PanelContainer) -> void:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	panel.add_child(root)

	var title := ThemeFactoryScript.make_label(
		"¡SET COMPLETADO!" if str(_result.get("reason", "")) == "complete" else "RUN TERMINADA",
		28,
		ThemeFactoryScript.GOLD
	)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(title)

	var subtitle := ThemeFactoryScript.make_label(
		"%s · %s" % [
			str(_result.get("songTitle", "Canción")),
			str(DIFFICULTY_LABELS.get(str(_result.get("difficulty", "")), "NORMAL")),
		],
		14,
		ThemeFactoryScript.MUTED
	)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_OFF
	subtitle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	root.add_child(subtitle)

	# Three large animated vector stars.
	var stars_row := HBoxContainer.new()
	stars_row.alignment = BoxContainer.ALIGNMENT_CENTER
	stars_row.add_theme_constant_override("separation", 22)
	root.add_child(stars_row)
	_star_nodes.clear()
	var stars := get_stars()
	for index in range(3):
		var cell := Control.new()
		cell.custom_minimum_size = Vector2(108, 108)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.clip_contents = false
		stars_row.add_child(cell)
		var star := VectorStarScript.new(104.0, index < stars)
		star.position = Vector2(2, -150)
		star.custom_minimum_size = Vector2(108, 108)
		star.size = Vector2(108, 108)
		star.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(star)
		_star_nodes.append(star)

	var stars_caption := ThemeFactoryScript.make_label(
		"%d / 3 ESTRELLAS" % stars, 12, ThemeFactoryScript.MUTED
	)
	stars_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(stars_caption)

	var score_caption := ThemeFactoryScript.make_label("PUNTAJE TOTAL", 11,
		ThemeFactoryScript.MUTED)
	score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(score_caption)
	var score_value := ThemeFactoryScript.make_label("%d" % get_score(), 44,
		ThemeFactoryScript.GOLD)
	score_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_score_value_label = score_value
	root.add_child(score_value)
	var reason_label := ThemeFactoryScript.make_label(
		_reason_text(str(_result.get("reason", "finished"))), 11,
		ThemeFactoryScript.MUTED
	)
	reason_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(reason_label)

	var hits_panel := PanelContainer.new()
	hits_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, Color(ThemeFactoryScript.NEON_CYAN, 0.45),
			1, 12, 10
		)
	)
	root.add_child(hits_panel)
	var hits_box := VBoxContainer.new()
	hits_box.add_theme_constant_override("separation", 3)
	hits_panel.add_child(hits_box)
	hits_box.add_child(ThemeFactoryScript.make_label(
		"DESGLOSE DE PUNTUACIÓN", 10, ThemeFactoryScript.MUTED
	))
	_add_row(hits_box, "PERFECT", str(int(_result.get("perfect", 0))), Color("#00FF66"))
	_add_row(hits_box, "GOOD", str(int(_result.get("good", 0))), ThemeFactoryScript.AMBER)
	_add_row(hits_box, "MISS", str(int(_result.get("miss", 0))), ThemeFactoryScript.DANGER)
	_add_row(hits_box, "Acordes dobles", str(int(_result.get("chords", 0))),
		ThemeFactoryScript.NEON_CYAN)
	_add_row(hits_box, "Max Combo", str(int(_result.get("maxCombo", 0))), ThemeFactoryScript.TEXT)
	_add_row(hits_box, "Crowd Meter", "%d%%" % int(round(float(_result.get("crowd", 0.0)))),
		ThemeFactoryScript.TEXT)


func _build_right(panel: PanelContainer) -> void:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	panel.add_child(root)

	var rewards_title := ThemeFactoryScript.make_label("RECOMPENSAS", 18,
		ThemeFactoryScript.NEON_CYAN)
	rewards_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(rewards_title)

	var rewards_panel := PanelContainer.new()
	rewards_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, Color(ThemeFactoryScript.GOLD, 0.45), 1, 12, 10
		)
	)
	root.add_child(rewards_panel)
	var rewards_box := VBoxContainer.new()
	rewards_box.add_theme_constant_override("separation", 4)
	rewards_panel.add_child(rewards_box)
	_add_row(rewards_box, "XP ganada", "+%d" % int(_result.get("xpGained", 0)),
		ThemeFactoryScript.GOLD)
	_add_row(rewards_box, "Coins ganadas", "+%d" % int(_result.get("coinsGained", 0)),
		ThemeFactoryScript.GOLD)
	_add_row(rewards_box, "Nivel", str(int(_result.get("level", 1))),
		ThemeFactoryScript.TEXT)
	_add_row(rewards_box, "Nueva guitarra", _new_pieces_text(),
		ThemeFactoryScript.NEON_CYAN, true)
	_add_row(rewards_box, "Cupones", _coupons_text(), ThemeFactoryScript.AMBER, true)

	# New guitar / coupon celebration card.
	var unlock_card := PanelContainer.new()
	unlock_card.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			Color(ThemeFactoryScript.NEON_MAGENTA, 0.10),
			ThemeFactoryScript.NEON_MAGENTA, 1, 12, 10
		)
	)
	root.add_child(unlock_card)
	var unlock_box := VBoxContainer.new()
	unlock_box.add_theme_constant_override("separation", 4)
	unlock_card.add_child(unlock_box)
	var unlock_title := ThemeFactoryScript.make_label(
		"NUEVA GUITARRA DESBLOQUEADA" if not _new_pieces().is_empty() else "SIN DESBLOQUEOS",
		12,
		ThemeFactoryScript.NEON_MAGENTA if not _new_pieces().is_empty()
		else ThemeFactoryScript.MUTED
	)
	unlock_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	unlock_box.add_child(unlock_title)
	if not _new_pieces().is_empty():
		var piece := _piece_data(str(_new_pieces()[0]))
		var image := TextureRect.new()
		image.custom_minimum_size = Vector2(0, 150)
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var image_path := str(piece.get("imagePath", ""))
		if ResourceLoader.exists(image_path):
			image.texture = load(image_path) as Texture2D
		unlock_box.add_child(image)
		var piece_name := ThemeFactoryScript.make_label(
			str(piece.get("name", "Guitarra eléctrica")), 13, ThemeFactoryScript.TEXT
		)
		piece_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		piece_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		unlock_box.add_child(piece_name)
	else:
		var empty := ThemeFactoryScript.make_label(
			"Consigue 1 estrella para desbloquear la guitarra de esta canción.",
			11,
			ThemeFactoryScript.MUTED
		)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		unlock_box.add_child(empty)

	var coupon_text := _coupons_text()
	if coupon_text != "Sin cupón nuevo":
		var coupon_label := ThemeFactoryScript.make_label(
			"CUPÓN DESBLOQUEADO: %s" % coupon_text, 12, ThemeFactoryScript.AMBER
		)
		coupon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		coupon_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		root.add_child(coupon_label)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	root.add_child(grid)

	var retry := ThemeFactoryScript.make_button("REPETIR", "primary")
	retry.add_theme_font_size_override("font_size", 15)
	retry.custom_minimum_size = Vector2(0, 50)
	retry.pressed.connect(press_play_again)
	grid.add_child(retry)

	var setlist := ThemeFactoryScript.make_button("SETLIST", "secondary")
	setlist.add_theme_font_size_override("font_size", 14)
	setlist.custom_minimum_size = Vector2(0, 50)
	setlist.pressed.connect(press_setlist)
	grid.add_child(setlist)

	var hangar := ThemeFactoryScript.make_button("HANGAR", "secondary")
	hangar.add_theme_font_size_override("font_size", 14)
	hangar.custom_minimum_size = Vector2(0, 50)
	hangar.pressed.connect(press_hangar)
	grid.add_child(hangar)

	_store_button = ThemeFactoryScript.make_button("VER GUITARRA EN TIENDA", "secondary")
	_store_button.add_theme_font_size_override("font_size", 11)
	_store_button.custom_minimum_size = Vector2(0, 50)
	_store_button.pressed.connect(press_store)
	grid.add_child(_store_button)

	var share := ThemeFactoryScript.make_button("COMPARTIR REPLAY", "secondary")
	share.add_theme_font_size_override("font_size", 12)
	share.custom_minimum_size = Vector2(0, 46)
	share.pressed.connect(trigger_share)
	grid.add_child(share)

	_feedback_label = ThemeFactoryScript.make_label("", 11, ThemeFactoryScript.MUTED)
	_feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	root.add_child(_feedback_label)

	_store_slug = _resolve_store_slug()
	_store_button.disabled = _store_slug.is_empty()


func _build_unlock_modal() -> void:
	_unlock_modal = Control.new()
	_unlock_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_unlock_modal.visible = false
	_unlock_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_unlock_modal)

	var dim := ColorRect.new()
	dim.color = Color(ThemeFactoryScript.BG, 0.82)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_modal.add_child(dim)

	var card := PanelContainer.new()
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.anchor_top = 0.5
	card.anchor_bottom = 0.5
	card.offset_left = -330.0
	card.offset_right = 330.0
	card.offset_top = -300.0
	card.offset_bottom = 300.0
	card.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.BG, ThemeFactoryScript.GOLD, 3, 18, 22
		)
	)
	_unlock_modal.add_child(card)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	card.add_child(box)

	var title := ThemeFactoryScript.make_label(
		"¡NUEVA GUITARRA ELÉCTRICA!" if not _new_pieces().is_empty() else "¡NUEVO NIVEL!",
		24,
		ThemeFactoryScript.GOLD
	)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	if not _new_pieces().is_empty():
		var piece := _piece_data(str(_new_pieces()[0]))
		var image := TextureRect.new()
		image.custom_minimum_size = Vector2(0, 300)
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var image_path := str(piece.get("imagePath", ""))
		if ResourceLoader.exists(image_path):
			image.texture = load(image_path) as Texture2D
		box.add_child(image)

		var name_label := ThemeFactoryScript.make_label(
			str(piece.get("name", "Guitarra eléctrica")), 18, ThemeFactoryScript.TEXT
		)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(name_label)
		var rarity := str(piece.get("rarity", "COMMON")).to_upper()
		var rarity_label := ThemeFactoryScript.make_label(
			rarity, 14, ThemeFactoryScript.rarity_color(rarity)
		)
		rarity_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(rarity_label)

	var coupon_text := _coupons_text()
	if not coupon_text.is_empty() and coupon_text != "Sin cupón nuevo":
		var coupon_label := ThemeFactoryScript.make_label(
			"CUPÓN DESBLOQUEADO: %s" % coupon_text, 14, ThemeFactoryScript.AMBER
		)
		coupon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(coupon_label)

	var store := ThemeFactoryScript.make_button("VER EN TIENDA", "primary")
	store.add_theme_font_size_override("font_size", 16)
	store.disabled = _store_slug.is_empty()
	store.pressed.connect(press_store)
	box.add_child(store)

	var close := ThemeFactoryScript.make_button("SEGUIR", "secondary")
	close.pressed.connect(close_unlock_modal)
	box.add_child(close)


func _maybe_show_unlock_modal() -> void:
	if _unlock_modal == null:
		return
	var has_new_piece := not _new_pieces().is_empty()
	var leveled_up := bool(_result.get("leveledUp", false))
	_unlock_modal.visible = has_new_piece or leveled_up


func _animate_stars() -> void:
	var stars := get_stars()
	for index in range(_star_nodes.size()):
		var star: Variant = _star_nodes[index]
		if star == null:
			continue
		star.set_filled(index < stars)
		if index >= stars:
			star.position = Vector2(2, 0)
			star.modulate.a = 1.0
			continue
		# The star drops from above and slams into the medal slot.
		star.position = Vector2(2, -170)
		star.scale = Vector2(1.25, 1.25)
		star.modulate.a = 0.0
		var tween := create_tween()
		tween.tween_interval(0.12 * float(index))
		tween.set_parallel(true)
		tween.tween_property(star, "position", Vector2(2, 0), 0.42) \
			.set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
		tween.tween_property(star, "scale", Vector2.ONE, 0.42) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tween.tween_property(star, "modulate:a", 1.0, 0.16)
		tween.set_parallel(false)
		tween.tween_callback(_spawn_star_impact.bind(star))


func _animate_score() -> void:
	if _score_value_label == null:
		return
	var target := float(get_score())
	_score_value_label.text = "0"
	var tween := create_tween()
	tween.tween_method(
		func(value: float) -> void:
			_score_value_label.text = "%d" % int(round(value)),
		0.0, target, 0.95
	).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## Incandescent impact burst under a filled star.
func _spawn_star_impact(star: Control) -> void:
	if star == null or not is_instance_valid(star):
		return
	if star.has_method("play_pop"):
		star.play_pop(0.0)
	var parent := star.get_parent()
	if parent == null:
		return
	var particles := CPUParticles2D.new()
	particles.amount = 22
	particles.lifetime = 0.55
	particles.one_shot = true
	particles.explosiveness = 1.0
	particles.randomness = 0.55
	particles.direction = Vector2(0.0, -1.0)
	particles.spread = 180.0
	particles.initial_velocity_min = 70.0
	particles.initial_velocity_max = 230.0
	particles.gravity = Vector2(0.0, 420.0)
	particles.scale_amount_min = 0.6
	particles.scale_amount_max = 1.5
	particles.color = ThemeFactoryScript.GOLD
	particles.texture = _impact_texture()
	particles.position = star.position + star.size * 0.5
	parent.add_child(particles)
	particles.emitting = true
	var cleanup := create_tween()
	cleanup.tween_interval(1.2)
	cleanup.tween_callback(particles.queue_free)


func _impact_texture() -> Texture2D:
	if _spark_texture != null:
		return _spark_texture
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([
		Color(1.0, 0.95, 0.65, 1.0),
		Color(1.0, 1.0, 1.0, 0.0),
	])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 16
	texture.height = 16
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	_spark_texture = texture
	return _spark_texture


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _add_row(parent: VBoxContainer, label_text: String, value_text: String,
		color: Color, long_value: bool = false) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var label := ThemeFactoryScript.make_label(label_text, 12, ThemeFactoryScript.MUTED)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	var value := ThemeFactoryScript.make_label(value_text, 12, color)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.size_flags_horizontal = Control.SIZE_SHRINK_END
	if long_value:
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.custom_minimum_size = Vector2(220, 0)
	else:
		value.autowrap_mode = TextServer.AUTOWRAP_OFF
		value.custom_minimum_size = Vector2(110, 0)
	row.add_child(value)


func _reason_text(reason: String) -> String:
	match reason:
		"crowd":
			return "El público perdió la fe…"
		"pause":
			return "Run terminada por el jugador"
		"test":
			return "Run de prueba"
		"complete":
			return "¡Canción completada al 100%!"
	return "Run terminada"


func _new_pieces() -> Array:
	var pieces: Variant = _result.get("newPieces", [])
	return pieces if pieces is Array else []


func _piece_data(piece_id: String) -> Dictionary:
	if _game_state != null and _game_state.has_method("get_piece"):
		return _game_state.get_piece(piece_id)
	return {}


func _new_pieces_text() -> String:
	var new_pieces := _new_pieces()
	if new_pieces.is_empty():
		return "Ninguna"
	var names: Array[String] = []
	for piece_id: Variant in new_pieces:
		var piece := _piece_data(str(piece_id))
		names.append(str(piece.get("name", str(piece_id))))
	return ", ".join(names)


func _coupons_text() -> String:
	var coupons: Variant = _result.get("newCoupons", [])
	if not coupons is Array or (coupons as Array).is_empty():
		return "Sin cupón nuevo"
	var codes: Array[String] = []
	for code: Variant in coupons:
		codes.append(str(code))
	return ", ".join(codes)


func _resolve_store_slug() -> String:
	var new_pieces := _new_pieces()
	if not new_pieces.is_empty():
		var piece := _piece_data(str(new_pieces[0]))
		var slug := str(piece.get("productSlug", ""))
		if not slug.is_empty():
			return slug
	return str(_result.get("productSlug", ""))


func _get_web_bridge() -> Variant:
	return get_node_or_null("/root/WebBridge")


## Replay schema shared with mansion_instrumental (see docs/FASE-4.md).
func _build_replay_payload() -> Dictionary:
	return {
		"v": 1,
		"songId": str(_result.get("songId", "")),
		"difficulty": str(_result.get("difficulty", "normal")),
		"pieceId": str(_result.get("pieceId", "")),
		"score": get_score(),
		"stars": get_stars(),
		"maxCombo": int(_result.get("maxCombo", 0)),
		"seed": int(_result.get("seed", 0)),
	}


## Tells the shop that a new discount coupon was unlocked by this run.
func _notify_new_coupons() -> void:
	var coupons: Variant = _result.get("newCoupons", [])
	if not coupons is Array:
		return
	var bridge: Variant = _get_web_bridge()
	if bridge == null or not bridge.has_method("notify_coupon"):
		return
	for code: Variant in coupons:
		var code_text := str(code)
		if COUPON_CODES.has(code_text):
			bridge.notify_coupon(code_text)
