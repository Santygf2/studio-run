extends Control

## Studio Run: Guitar Flash Edition — orchestrator.
## Starts in the Hangar/Setlist, launches the 2.5D fretboard for a song and
## closes the loop in PostRunView. All transitions use a short Tween fade.

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")
const GameStateScript = preload("res://scripts/autoload/GameState.gd")
const AudioDirectorScript = preload("res://scripts/autoload/AudioDirector.gd")
const HangarViewScript = preload("res://scripts/ui/HangarView.gd")
const FretboardViewScript = preload("res://scripts/ui/FretboardView.gd")
const PostRunViewScript = preload("res://scripts/ui/PostRunView.gd")

const TRANSITION_SECONDS := 0.18

var _game_state: Node = null
var _audio: Node = null
var _view_host: Control = null
var _current_view: Control = null

var _last_result: Dictionary = {}
var _last_piece_id := ""
var _last_song_id := ""
var _last_difficulty := "normal"
var _last_mode := "full"
var _last_toast := ""

var _transition_tween: Tween
var _toast_overlay: Control
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_tween: Tween


func _ready() -> void:
	# Rhythm judgement is tuned for a stable 60 FPS (also the Web target).
	Engine.max_fps = 60
	_game_state = _resolve_game_state()
	_audio = _resolve_audio()
	_build_shell()
	_show_hangar()


# ---------------------------------------------------------------------------
# Public API (also used by tools/test_guitar_flash.gd)
# ---------------------------------------------------------------------------

func get_current_view() -> Control:
	return _current_view


func get_current_view_name() -> String:
	if _current_view == null or not is_instance_valid(_current_view):
		return ""
	if _current_view.has_method("get_view_id"):
		return str(_current_view.get_view_id())
	return ""


func get_last_result() -> Dictionary:
	return _last_result


func get_last_toast() -> String:
	return _last_toast


func get_last_song_id() -> String:
	return _last_song_id


func get_last_difficulty() -> String:
	return _last_difficulty


func get_last_mode() -> String:
	return _last_mode


func get_last_piece_id() -> String:
	return _last_piece_id


func get_game_state() -> Node:
	return _game_state


func get_audio() -> Node:
	return _audio


func show_hangar() -> void:
	_show_hangar(false)


func show_setlist() -> void:
	_show_hangar(true)


## Launches a live run for a song + difficulty + guitar in the requested
## duration mode ("full" by default, or the 65 s "short" climax).
func start_live(song_id: String, difficulty: String, piece_id: String,
		mode: String = "full") -> bool:
	if _game_state == null:
		return false
	var song: Dictionary = _game_state.get_song(song_id)
	if song.is_empty():
		return false
	if not _game_state.is_song_unlocked(song_id):
		return false
	var available: Array = song.get("difficulties", [])
	if not available.has(difficulty):
		return false
	var modes: Variant = song.get("modes", ["full"])
	var resolved_mode := "short" if mode == "short" else "full"
	if modes is Array and not (modes as Array).is_empty() \
			and not (modes as Array).has(resolved_mode):
		resolved_mode = str(song.get("defaultMode", "full"))
	if resolved_mode != "short":
		resolved_mode = "full"
	var piece: Dictionary = _game_state.get_piece(piece_id)
	if piece.is_empty():
		return false

	_stop_audio()
	_last_piece_id = piece_id
	_last_song_id = song_id
	_last_difficulty = difficulty
	_last_mode = resolved_mode

	var view := FretboardViewScript.new()
	view.configure(_game_state, _audio, piece, song, difficulty, resolved_mode)
	view.finished.connect(_on_run_finished)
	view.restart_requested.connect(_on_retry)
	view.setlist_requested.connect(show_setlist)
	_swap_view(view)
	var started: bool = view.start_run()
	if not started:
		_show_toast("No se pudo cargar el beatmap de esta canción.")
		_show_hangar(true)
	return started


# ---------------------------------------------------------------------------
# Shell
# ---------------------------------------------------------------------------

func _resolve_game_state() -> Node:
	var existing := get_node_or_null("/root/GameState")
	if existing != null:
		return existing
	var created := GameStateScript.new()
	created.name = "GameState"
	get_tree().root.add_child(created)
	return created


func _resolve_audio() -> Node:
	var existing := get_node_or_null("/root/AudioDirector")
	if existing != null:
		return existing
	var created := AudioDirectorScript.new()
	created.name = "AudioDirector"
	get_tree().root.add_child(created)
	return created


func _build_shell() -> void:
	theme = ThemeFactoryScript.make_theme()

	var background := ColorRect.new()
	background.color = ThemeFactoryScript.BG
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	_view_host = Control.new()
	_view_host.name = "ViewHost"
	_view_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view_host.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_view_host)

	_build_toast()


func _build_toast() -> void:
	_toast_overlay = Control.new()
	_toast_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_toast_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast_overlay)

	_toast_panel = PanelContainer.new()
	_toast_panel.anchor_left = 0.5
	_toast_panel.anchor_right = 0.5
	_toast_panel.anchor_top = 1.0
	_toast_panel.anchor_bottom = 1.0
	_toast_panel.offset_left = -310.0
	_toast_panel.offset_right = 310.0
	_toast_panel.offset_top = -122.0
	_toast_panel.offset_bottom = -58.0
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.add_theme_stylebox_override(
		"panel",
		ThemeFactoryScript.panel_style(
			ThemeFactoryScript.CARD, ThemeFactoryScript.ACCENT, 2, 14, 12
		)
	)
	_toast_panel.visible = false
	_toast_overlay.add_child(_toast_panel)

	_toast_label = ThemeFactoryScript.make_label("", 13, ThemeFactoryScript.TEXT)
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_toast_panel.add_child(_toast_label)


func _swap_view(view: Control) -> void:
	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _current_view != null and is_instance_valid(_current_view):
		_current_view.queue_free()
	_current_view = view
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.modulate.a = 0.0
	_view_host.add_child(view)
	_transition_tween = create_tween()
	_transition_tween.tween_property(view, "modulate:a", 1.0, TRANSITION_SECONDS)


# ---------------------------------------------------------------------------
# Flow
# ---------------------------------------------------------------------------

func _show_hangar(open_setlist: bool = false) -> void:
	_stop_audio()
	var view := HangarViewScript.new()
	view.configure(_game_state, _audio)
	view.play_requested.connect(_on_play_requested)
	view.open_store_requested.connect(_on_open_store_requested)
	_swap_view(view)
	if open_setlist and view.has_method("show_setlist_tab"):
		view.show_setlist_tab()


func _on_play_requested(song_id: String, difficulty: String, piece_id: String,
		mode: String = "full") -> void:
	start_live(song_id, difficulty, piece_id, mode)


func _on_run_finished(result: Dictionary) -> void:
	_last_result = result
	if not str(result.get("pieceId", "")).is_empty():
		_last_piece_id = str(result.get("pieceId", ""))
	if not str(result.get("songId", "")).is_empty():
		_last_song_id = str(result.get("songId", ""))
	if not str(result.get("difficulty", "")).is_empty():
		_last_difficulty = str(result.get("difficulty", ""))
	if not str(result.get("mode", "")).is_empty():
		_last_mode = str(result.get("mode", ""))

	var view := PostRunViewScript.new()
	view.configure(result, _game_state, _audio)
	view.play_again.connect(_on_retry)
	view.hangar_requested.connect(show_hangar)
	view.setlist_requested.connect(show_setlist)
	view.open_store_requested.connect(_on_open_store_requested)
	view.share_requested.connect(_on_share_requested)
	_swap_view(view)


func _on_retry() -> void:
	start_live(_last_song_id, _last_difficulty, _last_piece_id, _last_mode)


func _on_open_store_requested(slug: String) -> void:
	# The view already forwarded the request to WebBridge (postMessage / desktop).
	_show_toast("Abriendo ficha de tienda · %s" % slug)


func _on_share_requested() -> void:
	_show_toast("Replay listo para compartir")


func _stop_audio() -> void:
	if _audio != null and _audio.has_method("stop_all"):
		_audio.stop_all()


# ---------------------------------------------------------------------------
# Toast
# ---------------------------------------------------------------------------

func _show_toast(text: String) -> void:
	_last_toast = text
	if _toast_panel == null:
		return
	_toast_label.text = text
	_toast_panel.visible = true
	_toast_panel.modulate.a = 0.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_property(_toast_panel, "modulate:a", 1.0, 0.15)
	_toast_tween.tween_interval(2.2)
	_toast_tween.tween_property(_toast_panel, "modulate:a", 0.0, 0.2)
	_toast_tween.tween_callback(_hide_toast)


func _hide_toast() -> void:
	if _toast_panel != null and is_instance_valid(_toast_panel):
		_toast_panel.visible = false
