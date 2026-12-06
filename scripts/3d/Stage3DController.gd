class_name Stage3DController
extends FretboardStage3D

## Scene-mounted controller for the Overdrive 3D concert stage.
##
## All procedural geometry lives in FretboardStage3D (kept as a class so the
## old tools/tests can preload it directly). This controller adds the small
## scene-oriented API used by HangarView and FretboardView:
##
##   * menu mode: keeps the arena animated but hides the highway furniture
##   * live showcase updates when the player equips another guitar
##   * a stable stage id for headless smoke tests


func get_stage_id() -> String:
	return "stage3d"


## Called by the Hangar once per frame. The audience is not playing, so the
## stage uses its own ambient clock and the selected guitar as the hero prop.
func update_menu(delta: float, piece: Dictionary = {}) -> void:
	if not piece.is_empty() and str(piece.get("id", "")) != get_showcase_piece_id():
		set_showcase_piece(piece)
	update_state(delta, {
		"run_time": 0.0,
		"active_sustains": [],
		"overdrive": false,
		"held_lanes": [false, false, false, false],
		"lane_flash": [0.0, 0.0, 0.0, 0.0],
		"shake": 0.0,
		"spectrum": [0.18, 0.12, 0.08, 0.05],
		"spectrum_energy": 0.1,
	})


func enter_menu() -> void:
	set_armory_mode(false)
	set_menu_mode(true)


func enter_armory() -> void:
	set_armory_mode(true)


func enter_gameplay() -> void:
	set_armory_mode(false)
	set_menu_mode(false)
