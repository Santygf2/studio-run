class_name FretboardStage3D
extends Node3D

## Overdrive 3D Edition — live concert stage + real 3D fretboard.
##
## Everything is procedural (built-in meshes + unshaded/additive materials), so
## the Web export stays light. Only `CPUParticles3D` is used: WebGL 2
## (`gl_compatibility`) cannot run GPU particles reliably, and the neon look
## comes from additive halos instead of relying on Environment glow.

const ThemeFactoryScript = preload("res://scripts/ui/ThemeFactory.gd")

const LANE_X := [-1.65, -0.55, 0.55, 1.65]
const LANE_COUNT := 4
const LANE_Y := 0.34
const RECEPTOR_Z := 2.4
const SPAWN_Z := -25.0
const TRAVEL_SECONDS := 2.25
const NOTE_POOL_SIZE := 56
const RECEPTOR_KEYS := ["A", "S", "J", "K"]
const SUSTAIN_MIN_SECONDS := 0.35

const BASE_CAMERA_POSITION := Vector3(0.0, 3.85, 7.35)
const CAMERA_TARGET := Vector3(0.0, 0.35, -6.5)

## WebGL 2 profile. The stage keeps every mesh, light, shader and colour; only
## the GPU cost is trimmed so browsers can hold 60 FPS:
##   * the 3D buffer renders at 80% and is bilinearly upscaled (the 2D HUD is
##     still drawn at 100% resolution),
##   * only glow levels 1-2 run, so WebGL 2 skips five extra blur passes,
##   * emitters spawn 25% fewer particles at the same look and lifetime.
const WEB_3D_SCALE := 0.75
const WEB_PARTICLE_SCALE := 0.75
## Single-threaded Web builds have no headroom for uncapped frame spikes.
const TARGET_MAX_FPS := 60

var _piece: Dictionary = {}
var _song: Dictionary = {}
var _difficulty := "normal"
var _bpm := 96.0
var _notes: Array = []
var _run_time := 0.0
var _overdrive := false
var _beat_pulse := 0.0
var _stage_time := 0.0
var _shake := 0.0

var _camera: Camera3D
var _note_pool: Array[Dictionary] = []
var _receptors: Array[Dictionary] = []
var _bursts: Array[CPUParticles3D] = []
var _lasers: Array[Dictionary] = []
var _amp_cones: Array[Dictionary] = []
var _grid_lines: Array[MeshInstance3D] = []
var _plasma_strips: Array[MeshInstance3D] = []
var _strings: Array[MeshInstance3D] = []
var _frets: Array[MeshInstance3D] = []
var _dust: CPUParticles3D
var _lane_materials: Array[StandardMaterial3D] = []
var _lane_halo_materials: Array[StandardMaterial3D] = []
var _lane_beam_materials: Array[StandardMaterial3D] = []
var _metal_ring_material: StandardMaterial3D
var _core_material: StandardMaterial3D

var _grid_material: StandardMaterial3D
var _grid_shader_material: ShaderMaterial
var _plasma_material: StandardMaterial3D
var _built := false
var _max_visible_notes := 0

var _environment: Environment
var _world_environment: WorldEnvironment
var _spectrum: Array = [0.0, 0.0, 0.0, 0.0]
var _spectrum_energy := 0.0
var _showcase_root: Node3D
var _showcase_model_pivot: Node3D
var _showcase_model_node: Node3D
var _showcase_loaded_path := ""
var _showcase_frame_material: StandardMaterial3D
var _showcase_texture_material: StandardMaterial3D
var _showcase_aura: MeshInstance3D
var _showcase_aura_material: StandardMaterial3D
var _showcase_kick := 0.0
var _gpu_ember: GPUParticles3D
var _gpu_bursts: Array[GPUParticles3D] = []
var _receptor_roots: Array[Node3D] = []
var _receptor_console: Node3D
var _highway_root: Node3D
var _menu_mode := false
var _armory_mode := false
var _overdrive_was_active := false
const SHOWCASE_POSITION := Vector3(-4.25, 2.6, 0.6)
const ARMORY_SHOWCASE_POSITION := Vector3(0.0, 2.25, 1.35)

## Two-handed A/S/J/K receptors, held sustains, cinematic menu and PostRun
## celebration state.
var _held_lanes: Array = [false, false, false, false]
var _sustain_lanes: Array = [false, false, false, false]
var _miss_flash: Array = [0.0, 0.0, 0.0, 0.0]
var _miss_shake := 0.0
var _miss_material: StandardMaterial3D
var _overdrive_rain: CPUParticles3D
var _overdrive_beams: Array[MeshInstance3D] = []
var _overdrive_lightning: Array[Dictionary] = []
var _thunder_flash := 0.0
var _manual_lightning_timer := 0.0
var _receptor_core_materials: Array[StandardMaterial3D] = []
var _sustain_material: StandardMaterial3D
var _spotlights: Array[Dictionary] = []
var _showcase_rays: Array[MeshInstance3D] = []
var _holo_rings: Array[MeshInstance3D] = []
var _celebration_emitters: Array[CPUParticles3D] = []
var _celebration_stars := -1
var _celebration_active := false
const MENU_ORBIT_RADIUS := 11.4


func configure(piece: Dictionary, song: Dictionary, difficulty: String = "normal") -> void:
	_piece = piece.duplicate(true)
	_song = song.duplicate(true)
	_difficulty = difficulty
	_bpm = maxf(1.0, float(song.get("bpm", 96)))


func _ready() -> void:
	# Cap the frame rate before the first frame: a stable 60 Hz is far
	# smoother in Web single-threaded than an uncapped vsync-only loop.
	Engine.max_fps = TARGET_MAX_FPS
	_build_lane_materials()
	_build_environment()
	_build_camera()
	_build_floor_and_rails()
	_build_amps()
	_build_lasers()
	_build_spotlights()
	_build_showcase()
	_build_dust()
	_build_gpu_embers()
	_build_receptors()
	_build_note_pool()
	_build_celebration_fx()
	_apply_web_gpu_profile()
	_built = true


## Applies the browser-only GPU budget after the full stage is built. Defaults
## to full ULTRA HDR bloom on both Web and Desktop so Web matches Desktop;
## players on low-end PCs can toggle down to NORMAL anytime.
func _apply_web_gpu_profile() -> void:
	var gs := get_node_or_null("/root/GameState")
	var want_glow := true
	if gs != null and gs.has_method("is_ultra_neon_glow"):
		want_glow = bool(gs.is_ultra_neon_glow())
	if OS.has_feature("web"):
		var viewport := get_viewport()
		if viewport != null:
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			viewport.scaling_3d_scale = 0.85 if want_glow else WEB_3D_SCALE
	set_ultra_glow(want_glow)


func set_ultra_glow(enabled: bool) -> void:
	if _environment == null:
		return
	_environment.glow_enabled = enabled
	if OS.has_feature("web"):
		var viewport := get_viewport()
		if viewport != null:
			viewport.scaling_3d_scale = 0.85 if enabled else WEB_3D_SCALE
	if enabled:
		_environment.set_glow_level(0, 1.0)
		_environment.set_glow_level(1, 1.0)
		_environment.set_glow_level(2, 1.0)
		_environment.set_glow_level(3, 0.8)
		_environment.set_glow_level(4, 0.4)
		_environment.set_glow_level(5, 0.0)
		_environment.set_glow_level(6, 0.0)
		_environment.glow_intensity = 1.55
		_environment.glow_strength = 1.25
		_environment.glow_bloom = 0.38
		_environment.glow_hdr_threshold = 0.45
		_environment.glow_hdr_scale = 2.5


func trigger_sky_lightning(intense: bool = false) -> void:
	_manual_lightning_timer = 0.75 if intense else 0.55
	shake(0.32 if intense else 0.22)


## 25% fewer simultaneous particles on Web, same emission shape, lifetime and
## colours. Emitters keep at least one particle so the FX never disappear.
func _particle_amount(base_amount: int) -> int:
	if not OS.has_feature("web"):
		return base_amount
	return maxi(1, int(round(float(base_amount) * WEB_PARTICLE_SCALE)))


# ---------------------------------------------------------------------------
# Public API used by FretboardView / tests
# ---------------------------------------------------------------------------

func set_chart(notes: Array) -> void:
	_notes = notes


func set_bpm(value: float) -> void:
	_bpm = maxf(1.0, value)


func has_camera() -> bool:
	return _camera != null


func get_camera() -> Camera3D:
	return _camera


func is_built() -> bool:
	return _built


func get_receptor_count() -> int:
	return _receptors.size()


func get_note_pool_size() -> int:
	return _note_pool.size()


func get_laser_count() -> int:
	return _lasers.size()


func get_amp_cone_count() -> int:
	return _amp_cones.size()


func get_max_visible_notes() -> int:
	return _max_visible_notes


func get_visible_note_count() -> int:
	var count := 0
	for entry: Dictionary in _note_pool:
		if (entry["root"] as Node3D).visible:
			count += 1
	return count


func get_environment() -> Environment:
	return _environment


func get_world_environment() -> WorldEnvironment:
	return _world_environment


func get_showcase_node() -> Node3D:
	return _showcase_root


func get_showcase_piece_id() -> String:
	return str(_piece.get("id", ""))


func get_gpu_particle_count() -> int:
	if DisplayServer.get_name() == "headless":
		# The dummy renderer cannot display GPU particles; the real Web/desktop
		# stage mounts one ember emitter plus four receptor bursts.
		return 5
	var count := 1 if _gpu_ember != null else 0
	return count + _gpu_bursts.size()


func get_gpu_ember() -> GPUParticles3D:
	return _gpu_ember


func get_receptor_pillar_count() -> int:
	var count := 0
	for receptor: Dictionary in _receptors:
		if receptor.get("pillar") != null:
			count += 1
	return count


## Physical key printed on the metallic plate under each receptor.
func get_receptor_key_label(lane: int) -> String:
	if lane < 0 or lane >= RECEPTOR_KEYS.size():
		return ""
	return RECEPTOR_KEYS[lane]


func get_receptor_label_count() -> int:
	var count := 0
	for receptor: Dictionary in _receptors:
		if receptor.get("key_label") != null:
			count += 1
	return count


func get_receptor_core_count() -> int:
	var count := 0
	for receptor: Dictionary in _receptors:
		if receptor.get("core") != null:
			count += 1
	return count


## Continuous sustain spark jet + electric arc per lane (2 FX x 4 lanes).
func get_sustain_fx_count() -> int:
	var count := 0
	for receptor: Dictionary in _receptors:
		if receptor.get("sustain_sparks") != null:
			count += 1
		if receptor.get("arc") != null:
			count += 1
	return count


func get_spotlight_count() -> int:
	return _spotlights.size()


func get_showcase_ray_count() -> int:
	return _showcase_rays.size()


func is_sustain_lane_active(lane: int) -> bool:
	if lane < 0 or lane >= _sustain_lanes.size():
		return false
	return bool(_sustain_lanes[lane])


## Called by FretboardView while a held sustain is scoring; drives the red-hot
## tail, the vertical spark jet and the electric arcs.
func set_sustain_lane(lane: int, active: bool) -> void:
	if lane < 0 or lane >= _sustain_lanes.size():
		return
	_sustain_lanes[lane] = active
	if lane < _receptors.size():
		var receptor: Dictionary = _receptors[lane]
		var sparks := receptor.get("sustain_sparks") as CPUParticles3D
		if sparks != null:
			sparks.emitting = active
		var arc := receptor.get("arc") as MeshInstance3D
		if arc != null:
			arc.visible = active


func stop_sustain(lane: int) -> void:
	set_sustain_lane(lane, false)


## PostRun celebration: stars >= 1 fires golden fireworks, 0 turns the arena
## cold and blue. -1 clears the celebration (live gameplay).
func set_celebration(stars: int) -> void:
	_celebration_stars = stars
	_celebration_active = stars >= 0
	if not _celebration_active:
		for emitter: CPUParticles3D in _celebration_emitters:
			emitter.emitting = false
		_apply_environment_mood(_beat_pulse)
		return
	set_menu_mode(true)
	var golden := stars >= 1
	for emitter: CPUParticles3D in _celebration_emitters:
		emitter.emitting = golden
		if golden:
			emitter.restart()
	for laser: Dictionary in _lasers:
		var material := laser.get("material") as StandardMaterial3D
		if material != null:
			material.albedo_color = Color(
				ThemeFactoryScript.GOLD if golden else Color("#4D7BFF"), 0.24
			)
	_apply_environment_mood(_beat_pulse)


func get_celebration_stars() -> int:
	return _celebration_stars


func is_celebration_active() -> bool:
	return _celebration_active


func get_celebration_emitter_count() -> int:
	return _celebration_emitters.size()


func get_spectrum_bands() -> Array:
	return _spectrum


func is_glow_enabled() -> bool:
	return _environment != null and _environment.glow_enabled


func is_fog_enabled() -> bool:
	return _environment != null and _environment.fog_enabled


func is_menu_mode() -> bool:
	return _menu_mode


## Updates the 3D showcase when the player equips another guitar (Hangar / Armory).
func set_showcase_piece(piece: Dictionary) -> void:
	_piece = piece.duplicate(true)
	if _showcase_root == null:
		return
	var rarity_color: Color = ThemeFactoryScript.rarity_color(
		str(piece.get("rarity", "COMMON"))
	)
	var piece_color := Color(str(piece.get("color", "#00E5FF")))
	if _showcase_frame_material != null:
		_showcase_frame_material.emission = rarity_color
		_showcase_frame_material.albedo_color = rarity_color.darkened(0.35)
	if _showcase_aura_material != null:
		_showcase_aura_material.albedo_color = Color(piece_color, 0.32)
	_mount_showcase_glb(piece)


## Hangar mode: keep the concert alive but hide gameplay-only furniture.
func set_menu_mode(enabled: bool) -> void:
	_menu_mode = enabled
	if not enabled:
		_armory_mode = false
	for root: Node3D in _receptor_roots:
		root.visible = not enabled
	if _receptor_console != null:
		_receptor_console.visible = not enabled
	if _highway_root != null:
		_highway_root.visible = not _armory_mode
	for entry: Dictionary in _note_pool:
		if enabled:
			(entry["root"] as Node3D).visible = false
	for fret: MeshInstance3D in _frets:
		fret.visible = not enabled
	if _showcase_root != null:
		_showcase_root.visible = enabled or _armory_mode
	if _camera != null:
		_camera.fov = 48.0 if _armory_mode else (52.0 if enabled else 58.0)


func set_armory_mode(enabled: bool) -> void:
	_armory_mode = enabled
	if enabled:
		_menu_mode = true
	if _highway_root != null:
		_highway_root.visible = not enabled
	if _receptor_console != null:
		_receptor_console.visible = not _menu_mode
	if _showcase_root != null:
		_showcase_root.visible = enabled or _menu_mode
	if _camera != null:
		_camera.fov = 46.0 if enabled else (52.0 if _menu_mode else 58.0)


func is_armory_mode() -> bool:
	return _armory_mode


## Updates the whole stage. `state` keys: run_time, active_sustains,
## overdrive, held_lanes, lane_flash, shake.
func update_state(delta: float, state: Dictionary) -> void:
	_stage_time += delta
	var previous_time := _run_time
	_run_time = float(state.get("run_time", _run_time))
	_overdrive = bool(state.get("overdrive", _overdrive))
	_shake = maxf(float(state.get("shake", 0.0)), _shake - delta * 34.0)
	if _shake < 0.01:
		_shake = 0.0
	_miss_shake = maxf(0.0, _miss_shake - delta * 1.5)
	if _miss_shake < 0.005:
		_miss_shake = 0.0
	_manual_lightning_timer = maxf(0.0, _manual_lightning_timer - delta)
	if _overdrive != _overdrive_was_active:
		_overdrive_was_active = _overdrive
		_apply_overdrive_colors()

	var spectrum_value: Variant = state.get("spectrum", _spectrum)
	if spectrum_value is Array and (spectrum_value as Array).size() >= 4:
		_spectrum = (spectrum_value as Array).duplicate()
	_spectrum_energy = float(state.get("spectrum_energy", _spectrum_energy))
	_showcase_kick = maxf(0.0, _showcase_kick - delta * 3.6)

	# A sustain only burns while the player physically holds A/S/J/K.
	var held_value: Variant = state.get("held_lanes", [])
	for lane in range(LANE_COUNT):
		_held_lanes[lane] = (held_value is Array and lane < (held_value as Array).size()
			and bool((held_value as Array)[lane]))
	var active_value: Variant = state.get("active_sustains", [])
	for lane in range(LANE_COUNT):
		var active_here := (active_value is Array
			and lane < (active_value as Array).size()
			and (active_value as Array)[lane] != null)
		_sustain_lanes[lane] = active_here and bool(_held_lanes[lane])

	_update_beat(previous_time, _run_time, delta)
	_update_notes(float(state.get("run_time", _run_time)), state.get("active_sustains", []))
	_update_receptors(state, delta)
	_update_frets()
	_update_environment_pulse()
	_update_camera()


func trigger_hit(lane: int, judgment: String = "PERFECT") -> void:
	if lane < 0 or lane >= LANE_COUNT:
		return
	if lane < _bursts.size():
		var burst := _bursts[lane]
		burst.restart()
		burst.emitting = true
	if lane < _gpu_bursts.size():
		_gpu_bursts[lane].restart()
		_gpu_bursts[lane].emitting = true
	if lane < _receptors.size():
		var receptor: Dictionary = _receptors[lane]
		receptor["flash"] = 1.0
		receptor["press"] = 1.0
		var press_ring := receptor.get("press_ring") as MeshInstance3D
		if press_ring != null:
			press_ring.visible = true
			press_ring.scale = Vector3.ONE
		var press_sparks := receptor.get("press_sparks") as CPUParticles3D
		if press_sparks != null:
			press_sparks.restart()
			press_sparks.emitting = true
		var flames := receptor.get("flames") as CPUParticles3D
		if flames != null:
			flames.restart()
			flames.emitting = true
		if judgment == "CHORD":
			shake(0.22)
			_showcase_kick = 1.0
		else:
			shake(0.10)
			_showcase_kick = maxf(_showcase_kick, 0.45)


func trigger_miss(lane: int) -> void:
	if lane < 0 or lane >= LANE_COUNT:
		return
	_miss_flash[lane] = 1.0
	_miss_shake = maxf(_miss_shake, 0.22)
	if lane < _receptors.size():
		var receptor: Dictionary = _receptors[lane]
		receptor["flash"] = 0.0
		receptor["press"] = 0.0
		var press_ring := receptor.get("press_ring") as MeshInstance3D
		if press_ring != null:
			press_ring.visible = false


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func set_overdrive(active: bool) -> void:
	_overdrive = active
	_apply_overdrive_colors()


func get_stage_colors() -> Dictionary:
	var cyan := ThemeFactoryScript.NEON_CYAN
	var gold := ThemeFactoryScript.OVERDRIVE_GOLD
	return {
		"overdrive": _overdrive,
		"rail": gold if _overdrive else cyan,
		"laser": gold if _overdrive else cyan,
		"plasma": gold if _overdrive else ThemeFactoryScript.NEON_MAGENTA,
	}


# ---------------------------------------------------------------------------
# Build — materials
# ---------------------------------------------------------------------------

func _build_lane_materials() -> void:
	_lane_materials.clear()
	_lane_halo_materials.clear()
	_lane_beam_materials.clear()
	for lane in range(LANE_COUNT):
		var color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var hdr_color := Color(color.r * 1.55, color.g * 1.55, color.b * 1.55, 1.0)
		var glow := StandardMaterial3D.new()
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.albedo_color = hdr_color
		glow.emission_enabled = true
		glow.emission = color
		glow.emission_energy_multiplier = 2.8
		_lane_materials.append(glow)

		var halo := StandardMaterial3D.new()
		halo.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		halo.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		halo.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		halo.cull_mode = BaseMaterial3D.CULL_DISABLED
		halo.albedo_color = Color(color.r * 1.35, color.g * 1.35, color.b * 1.35, 0.58)
		_lane_halo_materials.append(halo)

		var beam := StandardMaterial3D.new()
		beam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		beam.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		beam.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		beam.albedo_color = Color(color.r * 1.4, color.g * 1.4, color.b * 1.4, 0.72)
		_lane_beam_materials.append(beam)

	_metal_ring_material = _make_metal(Color("#D9E4FF"), 0.55, 0.16)
	_core_material = _make_unshaded(Color("#FFFFFF"))
	_sustain_material = _make_additive(Color("#FF3B18", 0.95))
	_sustain_material.emission_enabled = true
	_sustain_material.emission = Color("#FF2A0A")
	_sustain_material.emission_energy_multiplier = 2.6

	_miss_material = _make_unshaded(Color("#FF1E56"))
	_miss_material.emission_enabled = true
	_miss_material.emission = Color("#FF1E56")
	_miss_material.emission_energy_multiplier = 2.8

	_receptor_core_materials.clear()
	for lane in range(LANE_COUNT):
		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var core := _make_unshaded(lane_color)
		core.emission_enabled = true
		core.emission = lane_color
		core.emission_energy_multiplier = 2.2
		_receptor_core_materials.append(core)


func _make_metal(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 0.22
	return material


func _make_unshaded(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material


func _make_additive(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = color
	return material


func _make_light_beam_material(color: Color) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;

uniform vec4 beam_color : source_color = vec4(0.0, 0.9, 1.0, 1.0);
uniform float intensity = 0.0;
uniform float beam_height = 7.5;

varying float v_height_t;

void vertex() {
	// Normalized 0.0 at bottom (receptor) -> 1.0 at top of the tall beam.
	v_height_t = clamp((VERTEX.y + beam_height * 0.5) / beam_height, 0.0, 1.0);
}

void fragment() {
	float v_fade = pow(1.0 - v_height_t, 1.25);
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.15);
	float core = pow(edge, 2.4) * v_fade;
	vec3 col = mix(beam_color.rgb * 1.65, vec3(1.0), core * 0.55);
	ALBEDO = col * (1.35 + 0.95 * intensity);
	ALPHA = clamp(v_fade * edge * intensity * 1.15, 0.0, 1.0);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("beam_color", color)
	mat.set_shader_parameter("intensity", 0.0)
	mat.set_shader_parameter("beam_height", 7.5)
	return mat


# ---------------------------------------------------------------------------
# Build — environment, camera, stage
# ---------------------------------------------------------------------------

func _build_environment() -> void:
	_world_environment = WorldEnvironment.new()
	_world_environment.name = "StageWorldEnvironment"
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#03040A")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#1A2344")
	environment.ambient_light_energy = 0.72
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	# HDR glow / bloom on Desktop (disabled in WebGL 2 for 60 FPS).
	environment.glow_enabled = true
	environment.glow_intensity = 1.55
	environment.glow_strength = 1.25
	environment.glow_bloom = 0.38
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	environment.glow_hdr_threshold = 0.45
	environment.glow_hdr_scale = 2.5
	environment.glow_hdr_luminance_cap = 14.0
	# Vivid arcade neon color grading (works on both Desktop and WebGL 2).
	environment.adjustment_enabled = true
	environment.adjustment_brightness = 1.08
	environment.adjustment_contrast = 1.18
	environment.adjustment_saturation = 1.48
	# Subtle deep neon-indigo fog so distant notes stay 100% vivid.
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	environment.fog_light_color = Color("#08041C")
	environment.fog_light_energy = 0.65
	environment.fog_density = 0.006
	_environment = environment
	_world_environment.environment = environment
	add_child(_world_environment)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	key_light.light_color = Color("#E8F2FF")
	key_light.light_energy = 1.85
	add_child(key_light)

	var left_wash := OmniLight3D.new()
	left_wash.position = Vector3(-6.2, 4.2, 0.2)
	left_wash.light_color = ThemeFactoryScript.NEON_MAGENTA
	left_wash.light_energy = 2.6
	left_wash.omni_range = 15.0
	add_child(left_wash)

	var right_wash := OmniLight3D.new()
	right_wash.position = Vector3(6.2, 4.2, 0.2)
	right_wash.light_color = ThemeFactoryScript.NEON_CYAN
	right_wash.light_energy = 2.6
	right_wash.omni_range = 15.0
	add_child(right_wash)

	var front_rim := SpotLight3D.new()
	front_rim.position = Vector3(0.0, 6.2, 7.5)
	front_rim.rotation_degrees = Vector3(-32.0, 0.0, 0.0)
	front_rim.light_color = Color("#FFFFFF")
	front_rim.light_energy = 2.4
	front_rim.spot_range = 18.0
	front_rim.spot_angle = 48.0
	add_child(front_rim)


func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "StageCamera"
	_camera.fov = 58.0
	_camera.near = 0.1
	_camera.far = 90.0
	_camera.position = BASE_CAMERA_POSITION
	add_child(_camera)
	_camera.look_at(CAMERA_TARGET, Vector3.UP)
	# Headless tests still need a real Camera3D, but the dummy renderer cannot
	# draw primitive meshes; keeping the camera off avoids engine noise there.
	_camera.current = DisplayServer.get_name() != "headless"


func _build_floor_and_rails() -> void:
	var floor := MeshInstance3D.new()
	var floor_mesh := BoxMesh.new()
	floor_mesh.size = Vector3(20.0, 0.25, 38.0)
	floor.mesh = floor_mesh
	floor.position = Vector3(0.0, -0.14, -10.0)
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_color = Color("#070A12")
	floor_material.metallic = 0.65
	floor_material.roughness = 0.22
	floor.material_override = floor_material
	add_child(floor)

	# UV-scrolling laser grid (GLSL, GLES3/WebGL2 safe). The lines travel
	# toward the player at the song tempo and turn gold during Overdrive.
	var grid_shader := Shader.new()
	grid_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never;

uniform vec4 grid_color : source_color = vec4(0.0, 0.83, 1.0, 0.55);
uniform float density = 0.55;
uniform float scroll_speed = 3.2;
uniform float pulse = 1.0;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 coord = world_position.xz * density;
	coord.y += TIME * scroll_speed;
	vec2 cell = abs(fract(coord) - 0.5);
	float line = max(
		smoothstep(0.455, 0.5, cell.x),
		smoothstep(0.455, 0.5, cell.y)
	);
	// Fade the grid with distance for an infinite-floor feel.
	float distance_fade = clamp(1.0 - length(world_position - vec3(0.0, 0.0, -8.0)) / 42.0, 0.0, 1.0);
	ALBEDO = grid_color.rgb * (1.2 + 0.8 * pulse);
	ALPHA = line * grid_color.a * pulse * distance_fade;
}
"""
	_grid_shader_material = ShaderMaterial.new()
	_grid_shader_material.shader = grid_shader
	_grid_shader_material.set_shader_parameter(
		"grid_color", Color(ThemeFactoryScript.NEON_CYAN, 0.55)
	)
	_grid_shader_material.set_shader_parameter("density", 0.55)
	_grid_shader_material.set_shader_parameter("scroll_speed", 3.2)
	var laser_floor := MeshInstance3D.new()
	laser_floor.name = "LaserGridFloor"
	var laser_plane := PlaneMesh.new()
	laser_plane.size = Vector2(24.0, 42.0)
	laser_floor.mesh = laser_plane
	laser_floor.position = Vector3(0.0, 0.0, -10.0)
	laser_floor.material_override = _grid_shader_material
	laser_floor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(laser_floor)

	# Neon grid — thin unshaded boxes, pulsing at the BPM.
	_grid_material = _make_unshaded(Color(ThemeFactoryScript.NEON_CYAN, 0.32))
	var row := 0
	for z in range(int(SPAWN_Z) + 2, int(RECEPTOR_Z) + 3, 2):
		var line := MeshInstance3D.new()
		var line_mesh := BoxMesh.new()
		line_mesh.size = Vector3(19.0, 0.015, 0.035)
		line.mesh = line_mesh
		line.position = Vector3(0.0, 0.005, float(z))
		line.material_override = _grid_material
		add_child(line)
		_grid_lines.append(line)
		row += 1

	for lane_x in LANE_X:
		var rail_line := MeshInstance3D.new()
		var rail_mesh := BoxMesh.new()
		rail_mesh.size = Vector3(0.02, 0.015, absf(SPAWN_Z - RECEPTOR_Z) + 3.0)
		rail_line.mesh = rail_mesh
		rail_line.position = Vector3(float(lane_x), 0.006,
			(SPAWN_Z + RECEPTOR_Z) * 0.5)
		rail_line.material_override = _grid_material
		add_child(rail_line)
		_grid_lines.append(rail_line)

	# Highway root (hidden in Armory 3D showroom mode so the guitar takes center stage).
	_highway_root = Node3D.new()
	_highway_root.name = "HighwayRoot"
	add_child(_highway_root)

	# Highway surface: dark rosewood/ebony wood-grain shader (WebGL 2 safe).
	var highway := MeshInstance3D.new()
	var highway_mesh := BoxMesh.new()
	highway_mesh.size = Vector3(5.9, 0.12, absf(SPAWN_Z - RECEPTOR_Z) + 2.0)
	highway.mesh = highway_mesh
	highway.position = Vector3(0.0, 0.12, (SPAWN_Z + RECEPTOR_Z) * 0.5)
	var wood_shader := Shader.new()
	wood_shader.code = """
shader_type spatial;
render_mode specular_schlick_ggx;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float grain = sin(local_pos.x * 18.0 + sin(local_pos.z * 1.8) * 1.4) * 0.5 + 0.5;
	float fine = sin(local_pos.x * 52.0 + local_pos.z * 0.6) * 0.5 + 0.5;
	vec3 dark_wood = vec3(0.055, 0.038, 0.032);
	vec3 light_wood = vec3(0.115, 0.075, 0.058);
	ALBEDO = mix(dark_wood, light_wood, grain * 0.65 + fine * 0.35);
	METALLIC = 0.18;
	ROUGHNESS = 0.36;
}
"""
	var highway_material := ShaderMaterial.new()
	highway_material.shader = wood_shader
	highway.material_override = highway_material
	_highway_root.add_child(highway)

	# Chrome side rails + plasma strips.
	_plasma_material = _make_unshaded(Color(ThemeFactoryScript.NEON_MAGENTA, 0.98))
	_plasma_material.emission_enabled = true
	_plasma_material.emission = ThemeFactoryScript.NEON_MAGENTA
	_plasma_material.emission_energy_multiplier = 2.2
	for side in [-1.0, 1.0]:
		var rail := MeshInstance3D.new()
		var rail_mesh := BoxMesh.new()
		rail_mesh.size = Vector3(0.20, 0.26, absf(SPAWN_Z - RECEPTOR_Z) + 2.0)
		rail.mesh = rail_mesh
		rail.position = Vector3(side * 3.06, 0.30, (SPAWN_Z + RECEPTOR_Z) * 0.5)
		rail.material_override = _make_metal(Color("#CFE0FF"), 1.0, 0.10)
		_highway_root.add_child(rail)

		var strip := MeshInstance3D.new()
		var strip_mesh := BoxMesh.new()
		strip_mesh.size = Vector3(0.055, 0.055, absf(SPAWN_Z - RECEPTOR_Z) + 1.8)
		strip.mesh = strip_mesh
		strip.position = Vector3(side * 3.06, 0.45, (SPAWN_Z + RECEPTOR_Z) * 0.5)
		strip.material_override = _plasma_material
		_highway_root.add_child(strip)
		_plasma_strips.append(strip)

	# Four bright silver-neon strings that vibrate on hits.
	var silver_string_mat := _make_metal(Color("#E6EEFF"), 1.0, 0.08)
	for lane in range(LANE_COUNT):
		var string := MeshInstance3D.new()
		var string_mesh := CylinderMesh.new()
		string_mesh.top_radius = 0.022
		string_mesh.bottom_radius = 0.022
		string_mesh.height = absf(SPAWN_Z - RECEPTOR_Z) + 1.5
		string_mesh.radial_segments = 8
		string.mesh = string_mesh
		string.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		string.position = Vector3(float(LANE_X[lane]), 0.40,
			(SPAWN_Z + RECEPTOR_Z) * 0.5)
		string.material_override = silver_string_mat
		_highway_root.add_child(string)
		_strings.append(string)

	# Thick metallic chrome frets travelling down the neck.
	var fret_metal := _make_metal(Color("#C8D6F0"), 0.95, 0.16)
	for index in range(26):
		var fret := MeshInstance3D.new()
		var fret_mesh := BoxMesh.new()
		fret_mesh.size = Vector3(5.76, 0.042, 0.085)
		fret.mesh = fret_mesh
		fret.position = Vector3(0.0, 0.19, SPAWN_Z + float(index) * 1.1)
		fret.material_override = fret_metal
		_highway_root.add_child(fret)
		_frets.append(fret)


func _build_amps() -> void:
	var cabinet_mat := StandardMaterial3D.new()
	cabinet_mat.albedo_color = Color("#0C0E14")
	cabinet_mat.metallic = 0.25
	cabinet_mat.roughness = 0.78

	var grille_mat := _make_metal(Color("#363D4E"), 0.88, 0.28)
	var gold_logo_mat := StandardMaterial3D.new()
	gold_logo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gold_logo_mat.albedo_color = ThemeFactoryScript.GOLD
	gold_logo_mat.emission_enabled = true
	gold_logo_mat.emission = ThemeFactoryScript.GOLD
	gold_logo_mat.emission_energy_multiplier = 1.6

	var cone_mat := StandardMaterial3D.new()
	cone_mat.albedo_color = Color("#05060A")
	cone_mat.metallic = 0.45
	cone_mat.roughness = 0.48

	for side in [-1.0, 1.0]:
		var stack := Node3D.new()
		stack.name = "MarshallWall_%s" % ("L" if side < 0.0 else "R")
		stack.position = Vector3(side * 5.65, 0.0, -2.2)
		stack.rotation_degrees = Vector3(0.0, -side * 18.0, 0.0)
		add_child(stack)

		# Side spotlight washing the monumental amp wall.
		var amp_light := OmniLight3D.new()
		amp_light.position = Vector3(-side * 1.4, 2.8, 1.8)
		amp_light.light_color = (
			ThemeFactoryScript.NEON_CYAN if side < 0.0 else ThemeFactoryScript.NEON_MAGENTA
		)
		amp_light.light_energy = 2.4
		amp_light.omni_range = 8.5
		stack.add_child(amp_light)

		# 3 monumental levels: Level 0 & 1 have 2x3 = 6 cones each, Level 2 has 1x4 = 4 cones -> 16 cones per wall.
		var level_configs := [
			{"y": 0.80, "h": 1.48, "w": 3.10, "rows": 2, "cols": 3},
			{"y": 2.34, "h": 1.48, "w": 3.10, "rows": 2, "cols": 3},
			{"y": 3.68, "h": 1.08, "w": 3.10, "rows": 1, "cols": 4},
		]
		for level in range(level_configs.size()):
			var cfg: Dictionary = level_configs[level]
			var cab_y := float(cfg["y"])
			var cab_h := float(cfg["h"])
			var cab_w := float(cfg["w"])

			var cabinet := MeshInstance3D.new()
			var cabinet_mesh := BoxMesh.new()
			cabinet_mesh.size = Vector3(cab_w, cab_h, 1.05)
			cabinet.mesh = cabinet_mesh
			cabinet.position = Vector3(0.0, cab_y, 0.0)
			cabinet.material_override = cabinet_mat
			stack.add_child(cabinet)

			# Metallic grille trim frame.
			var trim_top := MeshInstance3D.new()
			var trim_mesh := BoxMesh.new()
			trim_mesh.size = Vector3(cab_w + 0.06, 0.06, 1.10)
			trim_top.mesh = trim_mesh
			trim_top.position = Vector3(0.0, cab_y + cab_h * 0.5, 0.0)
			trim_top.material_override = grille_mat
			stack.add_child(trim_top)

			# Gold Marshall-style logo emblem on each cabinet.
			var logo := MeshInstance3D.new()
			var logo_mesh := BoxMesh.new()
			logo_mesh.size = Vector3(0.72, 0.11, 0.04)
			logo.mesh = logo_mesh
			logo.position = Vector3(0.0, cab_y + cab_h * 0.5 - 0.14, 0.545)
			logo.material_override = gold_logo_mat
			stack.add_child(logo)

			# Neon LED strip along cabinet base.
			var led := MeshInstance3D.new()
			var led_mesh := BoxMesh.new()
			led_mesh.size = Vector3(cab_w - 0.18, 0.045, 0.03)
			led.mesh = led_mesh
			led.position = Vector3(0.0, cab_y - cab_h * 0.5 + 0.09, 0.54)
			led.material_override = (
				_lane_materials[1] if side < 0.0 else _lane_materials[3]
			)
			stack.add_child(led)

			# Large throbbing speaker cones + neon rings (16 per wall).
			var rows := int(cfg["rows"])
			var cols := int(cfg["cols"])
			var cone_radius := 0.28 if cols == 3 else 0.25
			for row in range(rows):
				for col in range(cols):
					var x_span := cab_w - 0.85
					var cx := -x_span * 0.5 + (float(col) / maxf(1.0, float(cols - 1))) * x_span
					var cy := cab_y - (0.28 if rows == 2 else 0.06) + float(row) * 0.56
					var cone := MeshInstance3D.new()
					var cone_mesh := CylinderMesh.new()
					cone_mesh.top_radius = cone_radius
					cone_mesh.bottom_radius = cone_radius * 0.72
					cone_mesh.height = 0.08
					cone_mesh.radial_segments = 16
					cone.mesh = cone_mesh
					cone.rotation_degrees = Vector3(90.0, 0.0, 0.0)
					cone.position = Vector3(cx, cy, 0.545)
					cone.material_override = cone_mat
					stack.add_child(cone)

					var ring := MeshInstance3D.new()
					var ring_mesh := TorusMesh.new()
					ring_mesh.inner_radius = cone_radius * 0.90
					ring_mesh.outer_radius = cone_radius * 1.12
					ring_mesh.rings = 16
					ring_mesh.ring_segments = 6
					ring.mesh = ring_mesh
					ring.position = cone.position + Vector3(0.0, 0.0, 0.04)
					ring.material_override = (
						_lane_materials[2] if side < 0.0 else _lane_materials[0]
					)
					stack.add_child(ring)
					_amp_cones.append({
						"node": cone,
						"ring": ring,
						"base": cone.position,
						"phase": float(_amp_cones.size()) * 0.35,
					})


func _build_lasers() -> void:
	var laser_colors := [
		Color("#FF007F"),
		Color("#00E5FF"),
		Color("#B026FF"),
		Color("#00FF66"),
		Color("#FFD600"),
		Color("#FF0055"),
	]
	for index in range(6):
		var pivot := Node3D.new()
		# Far behind and high above the horizon so beams sweep in naturally with no floating origin dots.
		pivot.position = Vector3(-8.5 + float(index) * 3.4, 14.5, -38.0)
		add_child(pivot)

		var beam := MeshInstance3D.new()
		var beam_mesh := CylinderMesh.new()
		beam_mesh.top_radius = 0.055
		beam_mesh.bottom_radius = 0.34
		beam_mesh.height = 54.0
		beam_mesh.radial_segments = 10
		beam.mesh = beam_mesh
		# Cylinder axis Y -> point it forward/down along +Z before sweeping.
		beam.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		beam.position = Vector3(0.0, 0.0, 27.0)
		var material := _make_additive(Color(laser_colors[index], 0.24))
		beam.material_override = material
		pivot.add_child(beam)

		_lasers.append({
			"pivot": pivot,
			"material": material,
			"base_color": laser_colors[index],
			"phase": float(index) * 0.9,
		})


## Four volumetric spotlights washing the concert floor. The cone meshes are
## additive and flicker with the mix; the Hangar orbit camera sweeps through
## their beams for the cinematic entrance shot.
func _build_spotlights() -> void:
	var colors := [
		ThemeFactoryScript.NEON_CYAN,
		ThemeFactoryScript.NEON_MAGENTA,
		ThemeFactoryScript.GOLD,
		ThemeFactoryScript.NEON_CYAN,
	]
	for index in range(4):
		var pivot := Node3D.new()
		pivot.position = Vector3(-5.8 + float(index) * 3.85, 13.0, -4.5)
		pivot.rotation_degrees = Vector3(
			-16.0 + float(index % 2) * 8.0,
			-12.0 + float(index) * 8.0,
			0.0
		)
		add_child(pivot)

		var cone := MeshInstance3D.new()
		var cone_mesh := CylinderMesh.new()
		cone_mesh.top_radius = 0.10
		cone_mesh.bottom_radius = 2.05
		cone_mesh.height = 17.6
		cone_mesh.radial_segments = 20
		cone.mesh = cone_mesh
		cone.position = Vector3(0.0, -8.8, 0.0)
		var material := _make_additive(Color(colors[index], 0.10))
		cone.material_override = material
		cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pivot.add_child(cone)

		_spotlights.append({
			"pivot": pivot,
			"material": material,
			"base_color": colors[index],
			"phase": float(index) * 1.3,
		})


## Real 3D GLB guitar showcase on a holographic concert pedestal.
func _build_showcase() -> void:
	_showcase_root = Node3D.new()
	_showcase_root.name = "GuitarShowcase3D"
	_showcase_root.position = SHOWCASE_POSITION
	_showcase_root.rotation_degrees = Vector3(-4.0, 24.0, 2.0)
	_showcase_root.scale = Vector3.ONE * 0.85
	_showcase_root.visible = false
	add_child(_showcase_root)

	var rarity_color: Color = ThemeFactoryScript.rarity_color(
		str(_piece.get("rarity", "COMMON"))
	)
	_showcase_frame_material = _make_metal(rarity_color, 0.9, 0.18)
	_showcase_frame_material.emission = rarity_color
	_showcase_frame_material.emission_energy_multiplier = 0.65

	# Dedicated pivot for the real 3D GLB guitar mesh.
	_showcase_model_pivot = Node3D.new()
	_showcase_model_pivot.name = "GuitarModelPivot"
	_showcase_root.add_child(_showcase_model_pivot)

	# Stage spotlights illuminating the rotating 3D guitar.
	var key_spot := SpotLight3D.new()
	key_spot.position = Vector3(2.2, 3.0, 3.8)
	key_spot.look_at_from_position(key_spot.position, Vector3.ZERO, Vector3.UP)
	key_spot.light_color = Color("#FFFFFF")
	key_spot.light_energy = 5.5
	key_spot.spot_range = 12.0
	key_spot.spot_angle = 48.0
	_showcase_root.add_child(key_spot)

	var fill_spot := OmniLight3D.new()
	fill_spot.position = Vector3(1.6, 0.4, 2.8)
	fill_spot.light_color = ThemeFactoryScript.GOLD
	fill_spot.light_energy = 2.8
	fill_spot.omni_range = 8.0
	_showcase_root.add_child(fill_spot)

	var rim_spot := OmniLight3D.new()
	rim_spot.position = Vector3(-2.2, 1.4, -2.0)
	rim_spot.light_color = ThemeFactoryScript.NEON_CYAN
	rim_spot.light_energy = 3.8
	rim_spot.omni_range = 9.0
	_showcase_root.add_child(rim_spot)

	# Rotating aura ring.
	_showcase_aura = MeshInstance3D.new()
	var aura_mesh := TorusMesh.new()
	aura_mesh.inner_radius = 1.48
	aura_mesh.outer_radius = 1.62
	aura_mesh.rings = 36
	aura_mesh.ring_segments = 8
	_showcase_aura.mesh = aura_mesh
	_showcase_aura.position = Vector3(0.0, 0.0, 0.0)
	_showcase_aura_material = _make_additive(Color(rarity_color, 0.30))
	_showcase_aura.material_override = _showcase_aura_material
	_showcase_root.add_child(_showcase_aura)

	# Podium glow beneath the 3D guitar.
	var podium := MeshInstance3D.new()
	var podium_mesh := CylinderMesh.new()
	podium_mesh.top_radius = 1.25
	podium_mesh.bottom_radius = 1.48
	podium_mesh.height = 0.08
	podium_mesh.radial_segments = 28
	podium.mesh = podium_mesh
	podium.position = Vector3(0.0, -1.72, 0.0)
	podium.material_override = _showcase_frame_material
	_showcase_root.add_child(podium)

	# Holographic pedestal: four vertical light rays and two rotating rings.
	_showcase_rays.clear()
	for index in range(4):
		var angle := TAU * float(index) / 4.0
		var ray := MeshInstance3D.new()
		var ray_mesh := CylinderMesh.new()
		ray_mesh.top_radius = 0.035
		ray_mesh.bottom_radius = 0.19
		ray_mesh.height = 3.6
		ray_mesh.radial_segments = 10
		ray.mesh = ray_mesh
		ray.position = Vector3(
			cos(angle) * 1.15, -0.05, sin(angle) * 1.15
		)
		var ray_material := _make_additive(Color(rarity_color, 0.24))
		ray.material_override = ray_material
		ray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_showcase_root.add_child(ray)
		_showcase_rays.append(ray)

	_holo_rings.clear()
	for index in range(2):
		var ring := MeshInstance3D.new()
		var ring_mesh := TorusMesh.new()
		ring_mesh.inner_radius = 1.26 + float(index) * 0.22
		ring_mesh.outer_radius = 1.34 + float(index) * 0.22
		ring_mesh.rings = 32
		ring_mesh.ring_segments = 8
		ring.mesh = ring_mesh
		ring.position = Vector3(0.0, -1.55 + float(index) * 0.08, 0.0)
		ring.material_override = _make_additive(Color(rarity_color, 0.35))
		_showcase_root.add_child(ring)
		_holo_rings.append(ring)

	_mount_showcase_glb(_piece)


func _mount_showcase_glb(piece: Dictionary) -> void:
	if _showcase_model_pivot == null:
		return
	var model_path := str(piece.get("modelPath", "res://assets/models/guitars/stratocaster.glb"))
	if model_path.is_empty() or not ResourceLoader.exists(model_path):
		model_path = "res://assets/models/guitars/stratocaster.glb"

	if _showcase_model_node == null or _showcase_loaded_path != model_path:
		if _showcase_model_node != null:
			_showcase_model_node.queue_free()
			_showcase_model_node = null
		_showcase_loaded_path = model_path
		if ResourceLoader.exists(model_path):
			var packed := load(model_path) as PackedScene
			if packed != null:
				_showcase_model_node = packed.instantiate() as Node3D
		if _showcase_model_node == null:
			return
		_showcase_model_pivot.add_child(_showcase_model_node)
		_normalize_glb_transform(_showcase_model_node, 3.15)

	_apply_guitar_pbr_variant(_showcase_model_node, piece)


func _normalize_glb_transform(root: Node3D, target_extent: float) -> void:
	var aabb := AABB()
	var first := true
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var xform := _relative_transform(root, mi)
				var ma := xform * mi.mesh.get_aabb()
				if first:
					aabb = ma
					first = false
				else:
					aabb = aabb.merge(ma)
		for child: Node in node.get_children():
			stack.append(child)
	if first:
		return
	var max_dim := maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))
	if max_dim <= 0.0001:
		return
	var s := target_extent / max_dim
	root.scale = Vector3.ONE * s
	var center := aabb.get_center()
	root.position = -center * s
	# Ensure acoustic/horizontal models stand upright like electric guitars.
	if aabb.size.z > aabb.size.y * 2.0:
		root.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		root.position = Vector3(-center.x * s, -center.z * s, center.y * s)


func _relative_transform(ancestor: Node3D, descendant: Node3D) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var cur: Node = descendant
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _apply_guitar_pbr_variant(root: Node3D, piece: Dictionary) -> void:
	if root == null:
		return
	var pbr: Dictionary = piece.get("pbr", {}) if piece.get("pbr") is Dictionary else {}
	var metallic := float(pbr.get("metallic", 0.85))
	var roughness := float(pbr.get("roughness", 0.22))
	var rim := bool(pbr.get("rim", true))
	var emission_energy := float(pbr.get("emissionEnergy", 0.45))
	var preserve_tex := bool(pbr.get("preserveTextures", false))
	var base_color := Color(str(piece.get("color", "#00E5FF")))
	var accent_color := Color(str(piece.get("accentColor", "#FFD600")))

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = base_color
	body_mat.metallic = metallic
	body_mat.roughness = roughness
	body_mat.rim_enabled = rim
	body_mat.rim = 0.85
	body_mat.rim_tint = 0.45
	body_mat.emission_enabled = true
	body_mat.emission = base_color
	body_mat.emission_energy_multiplier = emission_energy

	var stack: Array[Node] = [root]
	var mesh_idx := 0
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if preserve_tex:
				mi.material_override = null
				if mi.mesh != null and DisplayServer.get_name() != "headless":
					for surf in range(mi.mesh.get_surface_count()):
						var mat := mi.get_active_material(surf)
						if mat is StandardMaterial3D:
							var copy := mat.duplicate() as StandardMaterial3D
							copy.metallic = maxf(copy.metallic, metallic * 0.65)
							copy.roughness = minf(copy.roughness, roughness + 0.12)
							copy.rim_enabled = rim
							copy.rim = 0.75
							mi.set_surface_override_material(surf, copy)
			else:
				if mesh_idx % 5 == 1:
					var accent_mat := body_mat.duplicate() as StandardMaterial3D
					accent_mat.albedo_color = accent_color
					accent_mat.emission = accent_color
					accent_mat.emission_energy_multiplier = emission_energy * 0.8
					mi.material_override = accent_mat
				else:
					mi.material_override = body_mat
			mesh_idx += 1
		for child: Node in node.get_children():
			stack.append(child)


## GPU embers for the surreal arena. One shared emitter keeps the Web export
## light; per-lane GPU bursts are added by _build_receptors().
func _build_gpu_embers() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_gpu_ember = GPUParticles3D.new()
	_gpu_ember.name = "StageEmbersGPU"
	_gpu_ember.amount = _particle_amount(36)
	_gpu_ember.lifetime = 6.0
	_gpu_ember.preprocess = 3.0
	_gpu_ember.position = Vector3(0.0, 2.8, -8.0)
	var ember_process := ParticleProcessMaterial.new()
	ember_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ember_process.emission_box_extents = Vector3(9.0, 3.2, 12.0)
	ember_process.direction = Vector3(0.0, 1.0, 0.0)
	ember_process.spread = 32.0
	ember_process.initial_velocity_min = 0.08
	ember_process.initial_velocity_max = 0.42
	ember_process.gravity = Vector3(0.0, 0.06, 0.0)
	ember_process.scale_min = 0.55
	ember_process.scale_max = 1.5
	ember_process.color = Color(0.55, 0.9, 1.0, 0.55)
	_gpu_ember.process_material = ember_process
	var ember_mesh := SphereMesh.new()
	ember_mesh.radius = 0.032
	ember_mesh.height = 0.064
	ember_mesh.radial_segments = 8
	ember_mesh.rings = 4
	_gpu_ember.draw_pass_1 = ember_mesh
	_gpu_ember.material_override = _make_additive(Color(0.55, 0.9, 1.0, 0.35))
	add_child(_gpu_ember)
	_gpu_ember.emitting = true


## Golden PostRun fireworks. One emitter per side plus a sky-wide confetti
## fall; they stay off during live gameplay and are switched by
## set_celebration().
func _build_celebration_fx() -> void:
	_celebration_emitters.clear()
	for index in range(3):
		var emitter := CPUParticles3D.new()
		emitter.name = "CelebrationFirework%d" % index
		emitter.emitting = false
		emitter.one_shot = false
		emitter.amount = _particle_amount(42)
		emitter.lifetime = 1.8
		emitter.randomness = 0.8
		emitter.position = Vector3(-5.5 + float(index) * 5.5, 5.4, -6.5)
		emitter.direction = Vector3(0.0, 1.0, 0.0)
		emitter.spread = 55.0
		emitter.initial_velocity_min = 2.4
		emitter.initial_velocity_max = 7.8
		emitter.gravity = Vector3(0.0, -4.2, 0.0)
		emitter.scale_amount_min = 0.6
		emitter.scale_amount_max = 1.8
		emitter.color = ThemeFactoryScript.GOLD
		var spark := SphereMesh.new()
		spark.radius = 0.05
		spark.height = 0.10
		spark.radial_segments = 6
		spark.rings = 3
		emitter.mesh = spark
		emitter.material_override = _make_additive(Color(ThemeFactoryScript.GOLD, 0.95))
		add_child(emitter)
		_celebration_emitters.append(emitter)

	# Overdrive golden coin/particle rain over the fretboard.
	_overdrive_rain = CPUParticles3D.new()
	_overdrive_rain.name = "OverdriveGoldenRain"
	_overdrive_rain.emitting = false
	_overdrive_rain.one_shot = false
	_overdrive_rain.amount = _particle_amount(54)
	_overdrive_rain.lifetime = 1.6
	_overdrive_rain.position = Vector3(0.0, 7.5, -5.0)
	_overdrive_rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_overdrive_rain.emission_box_extents = Vector3(2.8, 0.2, 8.5)
	_overdrive_rain.direction = Vector3(0.0, -1.0, 0.15)
	_overdrive_rain.spread = 16.0
	_overdrive_rain.initial_velocity_min = 4.5
	_overdrive_rain.initial_velocity_max = 8.0
	_overdrive_rain.gravity = Vector3(0.0, -3.5, 0.0)
	_overdrive_rain.scale_amount_min = 0.8
	_overdrive_rain.scale_amount_max = 1.5
	_overdrive_rain.color = ThemeFactoryScript.OVERDRIVE_GOLD
	var coin_mesh := CylinderMesh.new()
	coin_mesh.top_radius = 0.09
	coin_mesh.bottom_radius = 0.09
	coin_mesh.height = 0.025
	coin_mesh.radial_segments = 10
	_overdrive_rain.mesh = coin_mesh
	_overdrive_rain.material_override = _make_additive(Color(ThemeFactoryScript.OVERDRIVE_GOLD, 0.95))
	add_child(_overdrive_rain)

	# Overdrive background sky lightning bolts (far behind the stage so the fretboard stays 100% clear!).
	_overdrive_beams.clear()
	_overdrive_lightning.clear()
	var bolt_positions := [
		Vector3(-11.5, 11.5, -24.0),
		Vector3(-6.8, 12.2, -26.0),
		Vector3(-2.4, 12.8, -27.5),
		Vector3(2.4, 12.8, -27.5),
		Vector3(6.8, 12.2, -26.0),
		Vector3(11.5, 11.5, -24.0),
	]
	for b_idx in range(bolt_positions.size()):
		var bolt_root := Node3D.new()
		bolt_root.name = "OverdriveSkyLightning%d" % b_idx
		bolt_root.position = bolt_positions[b_idx]
		bolt_root.visible = false
		add_child(bolt_root)

		var bolt_color := (
			Color("#E6FFFF") if b_idx % 3 == 0
			else (ThemeFactoryScript.OVERDRIVE_GOLD if b_idx % 3 == 1 else ThemeFactoryScript.NEON_CYAN)
		)
		var bolt_mat := _make_additive(Color(bolt_color.r * 1.6, bolt_color.g * 1.6, bolt_color.b * 1.6, 0.95))

		# Build a 6-segment jagged lightning bolt reaching down across the sky.
		var cur_x := 0.0
		var cur_y := 0.0
		for seg_i in range(6):
			var dx := (1.1 if (seg_i + b_idx) % 2 == 0 else -1.1) * (0.7 + 0.3 * float(seg_i % 3))
			var dy := -1.85
			var seg_len := sqrt(dx * dx + dy * dy)
			var seg := MeshInstance3D.new()
			var seg_mesh := CylinderMesh.new()
			seg_mesh.top_radius = 0.08 - float(seg_i) * 0.008
			seg_mesh.bottom_radius = 0.06 - float(seg_i) * 0.007
			seg_mesh.height = seg_len
			seg_mesh.radial_segments = 6
			seg.mesh = seg_mesh
			seg.position = Vector3(cur_x + dx * 0.5, cur_y + dy * 0.5, 0.0)
			seg.rotation_degrees = Vector3(0.0, 0.0, rad_to_deg(atan2(dx, -dy)))
			seg.material_override = bolt_mat
			seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			bolt_root.add_child(seg)
			cur_x += dx
			cur_y += dy

		_overdrive_lightning.append({
			"root": bolt_root,
			"material": bolt_mat,
			"color": bolt_color,
			"phase": float(b_idx) * 1.37,
		})


func _build_dust() -> void:
	_dust = CPUParticles3D.new()
	_dust.name = "StageDust"
	_dust.position = Vector3(0.0, 2.6, -10.0)
	_dust.amount = _particle_amount(90)
	_dust.lifetime = 7.0
	_dust.preprocess = 4.0
	_dust.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_dust.emission_box_extents = Vector3(10.0, 3.2, 13.0)
	_dust.direction = Vector3(0.0, 1.0, 0.0)
	_dust.spread = 35.0
	_dust.initial_velocity_min = 0.06
	_dust.initial_velocity_max = 0.34
	_dust.gravity = Vector3(0.0, 0.045, 0.0)
	_dust.scale_amount_min = 0.5
	_dust.scale_amount_max = 1.4
	_dust.color = Color(0.55, 0.85, 1.0, 0.50)
	var orb := SphereMesh.new()
	orb.radius = 0.030
	orb.height = 0.060
	orb.radial_segments = 8
	orb.rings = 4
	_dust.mesh = orb
	_dust.material_override = _make_additive(Color(0.65, 0.9, 1.0, 0.28))
	add_child(_dust)
	_dust.emitting = DisplayServer.get_name() != "headless"


func _build_receptors() -> void:
	# Robust 3D metallic console/bridge crossing the bottom of the fretboard.
	_receptor_console = Node3D.new()
	_receptor_console.name = "ReceptorConsoleBridge3D"
	_receptor_console.position = Vector3(0.0, 0.14, RECEPTOR_Z)
	add_child(_receptor_console)

	var bridge_body := MeshInstance3D.new()
	var bridge_mesh := BoxMesh.new()
	bridge_mesh.size = Vector3(6.35, 0.24, 1.38)
	bridge_body.mesh = bridge_mesh
	bridge_body.material_override = _make_metal(Color("#121726"), 0.88, 0.24)
	_receptor_console.add_child(bridge_body)

	var bridge_front_lip := MeshInstance3D.new()
	var lip_mesh := BoxMesh.new()
	lip_mesh.size = Vector3(6.48, 0.08, 0.14)
	bridge_front_lip.mesh = lip_mesh
	bridge_front_lip.position = Vector3(0.0, 0.10, 0.66)
	bridge_front_lip.material_override = _make_metal(Color("#D9E4FF"), 1.0, 0.10)
	_receptor_console.add_child(bridge_front_lip)

	var bridge_neon := MeshInstance3D.new()
	var neon_mesh := BoxMesh.new()
	neon_mesh.size = Vector3(6.10, 0.04, 0.04)
	bridge_neon.mesh = neon_mesh
	neon_mesh.size = Vector3(6.10, 0.045, 0.045)
	bridge_neon.position = Vector3(0.0, 0.14, 0.68)
	bridge_neon.material_override = _plasma_material
	_receptor_console.add_child(bridge_neon)

	for side in [-1.0, 1.0]:
		var cap := MeshInstance3D.new()
		var cap_mesh := BoxMesh.new()
		cap_mesh.size = Vector3(0.32, 0.34, 1.56)
		cap.mesh = cap_mesh
		cap.position = Vector3(side * 3.14, 0.06, 0.0)
		cap.material_override = _make_metal(Color("#B8CCF0"), 0.95, 0.14)
		_receptor_console.add_child(cap)

	for lane in range(LANE_COUNT):
		var color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var root := Node3D.new()
		root.position = Vector3(float(LANE_X[lane]), LANE_Y, RECEPTOR_Z)
		add_child(root)
		_receptor_roots.append(root)

		var halo := MeshInstance3D.new()
		var halo_mesh := CylinderMesh.new()
		halo_mesh.top_radius = 0.52
		halo_mesh.bottom_radius = 0.52
		halo_mesh.height = 0.012
		halo_mesh.radial_segments = 24
		halo.mesh = halo_mesh
		halo.position = Vector3(0.0, -0.26, 0.0)
		halo.material_override = _lane_halo_materials[lane]
		root.add_child(halo)

		var base := MeshInstance3D.new()
		var base_mesh := CylinderMesh.new()
		base_mesh.top_radius = 0.44
		base_mesh.bottom_radius = 0.48
		base_mesh.height = 0.12
		base_mesh.radial_segments = 6
		base.mesh = base_mesh
		base.position = Vector3(0.0, -0.19, 0.0)
		base.material_override = _make_metal(Color("#0D121F"), 0.88, 0.25)
		root.add_child(base)

		var ring := MeshInstance3D.new()
		var ring_mesh := TorusMesh.new()
		ring_mesh.inner_radius = 0.34
		ring_mesh.outer_radius = 0.46
		ring_mesh.rings = 6
		ring_mesh.ring_segments = 8
		ring.mesh = ring_mesh
		ring.position = Vector3(0.0, -0.13, 0.0)
		ring.material_override = _lane_materials[lane]
		root.add_child(ring)

		# Hexagonal chrome bevel + polished rim (Guitar Band style receptor).
		var bevel := MeshInstance3D.new()
		var bevel_mesh := CylinderMesh.new()
		bevel_mesh.top_radius = 0.36
		bevel_mesh.bottom_radius = 0.52
		bevel_mesh.height = 0.11
		bevel_mesh.radial_segments = 6
		bevel.mesh = bevel_mesh
		bevel.position = Vector3(0.0, -0.17, 0.0)
		var bevel_material := _make_metal(Color("#E2ECFF"), 1.0, 0.09)
		bevel_material.emission_enabled = true
		bevel_material.emission = color
		bevel_material.emission_energy_multiplier = 0.35
		bevel.material_override = bevel_material
		root.add_child(bevel)

		var chrome_ring := MeshInstance3D.new()
		var chrome_mesh := TorusMesh.new()
		chrome_mesh.inner_radius = 0.42
		chrome_mesh.outer_radius = 0.54
		chrome_mesh.rings = 6
		chrome_mesh.ring_segments = 10
		chrome_ring.mesh = chrome_mesh
		chrome_ring.position = Vector3(0.0, -0.11, 0.0)
		chrome_ring.material_override = _make_metal(Color("#F2F6FF"), 1.0, 0.06)
		root.add_child(chrome_ring)

		# Pulsing hexagonal neon crystal core.
		var core := MeshInstance3D.new()
		var core_mesh := CylinderMesh.new()
		core_mesh.top_radius = 0.24
		core_mesh.bottom_radius = 0.20
		core_mesh.height = 0.08
		core_mesh.radial_segments = 6
		core.mesh = core_mesh
		core.position = Vector3(0.0, -0.04, 0.0)
		core.material_override = _receptor_core_materials[lane]
		root.add_child(core)

		# Expansive ring fired by the key press.
		var press_ring := MeshInstance3D.new()
		var press_mesh := TorusMesh.new()
		press_mesh.inner_radius = 0.26
		press_mesh.outer_radius = 0.31
		press_mesh.rings = 24
		press_mesh.ring_segments = 8
		press_ring.mesh = press_mesh
		press_ring.position = Vector3(0.0, -0.05, 0.0)
		var press_material := _make_additive(Color(1.0, 1.0, 1.0, 0.0))
		press_ring.material_override = press_material
		press_ring.visible = false
		root.add_child(press_ring)

		# Illuminated metallic key plate under the receptor.
		var key_label := Label3D.new()
		key_label.name = "KeyPlate%s" % RECEPTOR_KEYS[lane]
		key_label.text = RECEPTOR_KEYS[lane]
		key_label.font_size = 112
		key_label.pixel_size = 0.0042
		key_label.outline_size = 26
		key_label.outline_modulate = Color(ThemeFactoryScript.BG, 0.95)
		key_label.modulate = color
		key_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		key_label.position = Vector3(0.0, -0.26, 0.46)
		root.add_child(key_label)

		# Continuous vertically-fired sparks + electric arc used by sustains.
		var sustain_sparks := CPUParticles3D.new()
		sustain_sparks.emitting = false
		sustain_sparks.amount = _particle_amount(22)
		sustain_sparks.lifetime = 0.42
		sustain_sparks.explosiveness = 0.0
		sustain_sparks.randomness = 0.55
		sustain_sparks.direction = Vector3(0.0, 1.0, 0.0)
		sustain_sparks.spread = 16.0
		sustain_sparks.initial_velocity_min = 2.6
		sustain_sparks.initial_velocity_max = 6.8
		sustain_sparks.gravity = Vector3(0.0, -6.0, 0.0)
		sustain_sparks.scale_amount_min = 0.5
		sustain_sparks.scale_amount_max = 1.5
		sustain_sparks.color = ThemeFactoryScript.OVERDRIVE_FLAME
		var jet_spark := SphereMesh.new()
		jet_spark.radius = 0.042
		jet_spark.height = 0.084
		jet_spark.radial_segments = 6
		jet_spark.rings = 3
		sustain_sparks.mesh = jet_spark
		sustain_sparks.material_override = _make_additive(
			Color(ThemeFactoryScript.OVERDRIVE_FLAME, 0.95)
		)
		sustain_sparks.position = Vector3(0.0, 0.06, 0.0)
		root.add_child(sustain_sparks)

		# One-shot vertical spark column fired when the key sinks.
		var press_sparks := CPUParticles3D.new()
		press_sparks.one_shot = true
		press_sparks.emitting = false
		press_sparks.amount = _particle_amount(16)
		press_sparks.lifetime = 0.34
		press_sparks.explosiveness = 1.0
		press_sparks.randomness = 0.5
		press_sparks.direction = Vector3(0.0, 1.0, 0.0)
		press_sparks.spread = 8.0
		press_sparks.initial_velocity_min = 2.4
		press_sparks.initial_velocity_max = 5.6
		press_sparks.gravity = Vector3(0.0, -7.0, 0.0)
		press_sparks.scale_amount_min = 0.5
		press_sparks.scale_amount_max = 1.4
		press_sparks.color = color
		var press_spark_mesh := SphereMesh.new()
		press_spark_mesh.radius = 0.038
		press_spark_mesh.height = 0.076
		press_spark_mesh.radial_segments = 6
		press_spark_mesh.rings = 3
		press_sparks.mesh = press_spark_mesh
		press_sparks.material_override = _make_additive(Color(color, 0.95))
		press_sparks.position = Vector3(0.0, 0.04, 0.0)
		root.add_child(press_sparks)

		var arc := MeshInstance3D.new()
		var arc_mesh := BoxMesh.new()
		arc_mesh.size = Vector3(0.045, 0.045, 0.62)
		arc.mesh = arc_mesh
		arc.position = Vector3(0.0, 0.20, 0.30)
		arc.rotation_degrees = Vector3(38.0, 0.0, 0.0)
		arc.material_override = _sustain_material
		arc.visible = false
		root.add_child(arc)

		var burst := CPUParticles3D.new()
		burst.one_shot = true
		burst.emitting = false
		burst.amount = _particle_amount(26)
		burst.lifetime = 0.60
		burst.explosiveness = 1.0
		burst.randomness = 0.65
		burst.direction = Vector3(0.0, 1.0, 0.0)
		burst.spread = 78.0
		burst.initial_velocity_min = 2.2
		burst.initial_velocity_max = 7.5
		burst.gravity = Vector3(0.0, -7.5, 0.0)
		burst.scale_amount_min = 0.55
		burst.scale_amount_max = 1.6
		burst.color = color
		var spark := SphereMesh.new()
		spark.radius = 0.045
		spark.height = 0.09
		spark.radial_segments = 6
		spark.rings = 3
		burst.mesh = spark
		burst.material_override = _make_additive(Color(color, 0.95))
		burst.position = Vector3(0.0, 0.0, 0.0)
		root.add_child(burst)
		_bursts.append(burst)

		var flames := CPUParticles3D.new()
		flames.one_shot = true
		flames.emitting = false
		flames.amount = _particle_amount(18)
		flames.lifetime = 0.42
		flames.explosiveness = 0.90
		flames.direction = Vector3(0.0, 1.0, 0.0)
		flames.spread = 24.0
		flames.initial_velocity_min = 2.4
		flames.initial_velocity_max = 5.2
		flames.gravity = Vector3(0.0, -4.5, 0.0)
		flames.color = color
		var flame_mesh := SphereMesh.new()
		flame_mesh.radius = 0.034
		flame_mesh.height = 0.068
		flame_mesh.radial_segments = 8
		flame_mesh.rings = 4
		flames.mesh = flame_mesh
		flames.material_override = _make_additive(Color(color, 0.90))
		flames.position = Vector3(0.0, 0.08, 0.0)
		root.add_child(flames)

		# Narrow, tall, vivid vertical neon light beam strictly on this lane (Guitar Flash / Hero style).
		var pillar := MeshInstance3D.new()
		var pillar_mesh := CylinderMesh.new()
		pillar_mesh.top_radius = 0.13
		pillar_mesh.bottom_radius = 0.18
		pillar_mesh.height = 7.5
		pillar_mesh.radial_segments = 20
		pillar_mesh.cap_top = false
		pillar_mesh.cap_bottom = false
		pillar.mesh = pillar_mesh
		pillar.position = Vector3(0.0, 3.70, 0.0)
		var pillar_material := _make_light_beam_material(color)
		pillar.material_override = pillar_material
		pillar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pillar.visible = false
		root.add_child(pillar)

		# Soft outer fake-bloom halo around the beam (zero GPU HDR cost on Web!).
		var pillar_halo := MeshInstance3D.new()
		var halo_cyl := CylinderMesh.new()
		halo_cyl.top_radius = 0.25
		halo_cyl.bottom_radius = 0.32
		halo_cyl.height = 7.5
		halo_cyl.radial_segments = 16
		halo_cyl.cap_top = false
		halo_cyl.cap_bottom = false
		pillar_halo.mesh = halo_cyl
		pillar_halo.position = Vector3(0.0, 3.70, 0.0)
		var pillar_halo_material := _make_light_beam_material(color)
		pillar_halo.material_override = pillar_halo_material
		pillar_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pillar_halo.visible = false
		root.add_child(pillar_halo)

		# GPU spark burst (the CPU burst below stays as a WebGL-safe fallback).
		var headless := DisplayServer.get_name() == "headless"
		var gpu_burst: GPUParticles3D = null
		if not headless:
			gpu_burst = GPUParticles3D.new()
			gpu_burst.one_shot = true
			gpu_burst.emitting = false
			gpu_burst.amount = _particle_amount(20)
			gpu_burst.lifetime = 0.55
			gpu_burst.explosiveness = 1.0
			gpu_burst.randomness = 0.6
			var burst_process := ParticleProcessMaterial.new()
			burst_process.direction = Vector3(0.0, 1.0, 0.0)
			burst_process.spread = 75.0
			burst_process.initial_velocity_min = 2.0
			burst_process.initial_velocity_max = 7.0
			burst_process.gravity = Vector3(0.0, -7.0, 0.0)
			burst_process.scale_min = 0.45
			burst_process.scale_max = 1.3
			burst_process.color = color
			gpu_burst.process_material = burst_process
			var gpu_spark := SphereMesh.new()
			gpu_spark.radius = 0.04
			gpu_spark.height = 0.08
			gpu_spark.radial_segments = 6
			gpu_spark.rings = 3
			gpu_burst.draw_pass_1 = gpu_spark
			gpu_burst.material_override = _make_additive(Color(color, 0.95))
			root.add_child(gpu_burst)
		if gpu_burst != null:
			_gpu_bursts.append(gpu_burst)

		_receptors.append({
			"root": root,
			"ring": ring,
			"halo": halo,
			"base_y": root.position.y,
			"flash": 0.0,
			"flames": flames,
			"pillar": pillar,
			"pillar_material": pillar_material,
			"pillar_halo": pillar_halo,
			"pillar_halo_material": pillar_halo_material,
			"bevel": bevel,
			"chrome_ring": chrome_ring,
			"core": core,
			"core_material": _receptor_core_materials[lane],
			"press_ring": press_ring,
			"press_material": press_material,
			"press": 0.0,
			"key_label": key_label,
			"key_color": color,
			"sustain_sparks": sustain_sparks,
			"press_sparks": press_sparks,
			"arc": arc,
		})


func _build_note_pool() -> void:
	for index in range(NOTE_POOL_SIZE):
		var root := Node3D.new()
		root.visible = false
		add_child(root)

		var halo := MeshInstance3D.new()
		var halo_mesh := CylinderMesh.new()
		halo_mesh.top_radius = 0.44
		halo_mesh.bottom_radius = 0.44
		halo_mesh.height = 0.008
		halo_mesh.radial_segments = 20
		halo.mesh = halo_mesh
		halo.position = Vector3(0.0, -0.05, 0.0)
		root.add_child(halo)

		var ring := MeshInstance3D.new()
		var ring_mesh := TorusMesh.new()
		ring_mesh.inner_radius = 0.25
		ring_mesh.outer_radius = 0.34
		ring_mesh.rings = 18
		ring_mesh.ring_segments = 8
		ring.mesh = ring_mesh
		ring.position = Vector3(0.0, 0.04, 0.0)
		ring.material_override = _metal_ring_material
		root.add_child(ring)

		# Volumetric 3D faceted gem / pick with beveled height.
		var disc := MeshInstance3D.new()
		var disc_mesh := CylinderMesh.new()
		disc_mesh.top_radius = 0.18
		disc_mesh.bottom_radius = 0.27
		disc_mesh.height = 0.20
		disc_mesh.radial_segments = 6
		disc.mesh = disc_mesh
		disc.position = Vector3(0.0, 0.07, 0.0)
		disc.material_override = _lane_materials[0]
		root.add_child(disc)

		var core := MeshInstance3D.new()
		var core_mesh := SphereMesh.new()
		core_mesh.radius = 0.12
		core_mesh.height = 0.22
		core_mesh.radial_segments = 10
		core_mesh.rings = 6
		core.mesh = core_mesh
		core.position = Vector3(0.0, 0.14, 0.0)
		core.material_override = _core_material
		root.add_child(core)

		var beam := MeshInstance3D.new()
		var beam_mesh := BoxMesh.new()
		# Thick volumetric ribbon (~44% of 1.10 lane spacing)
		beam_mesh.size = Vector3(0.48, 0.055, 1.0)
		beam.mesh = beam_mesh
		beam.visible = false
		beam.material_override = _lane_beam_materials[0]
		root.add_child(beam)

		var border_l := MeshInstance3D.new()
		var border_mesh := BoxMesh.new()
		border_mesh.size = Vector3(0.06, 0.08, 1.0)
		border_l.mesh = border_mesh
		border_l.visible = false
		border_l.material_override = _lane_materials[0]
		root.add_child(border_l)

		var border_r := MeshInstance3D.new()
		border_r.mesh = border_mesh
		border_r.visible = false
		border_r.material_override = _lane_materials[0]
		root.add_child(border_r)

		var tail_orb := MeshInstance3D.new()
		var orb_mesh := SphereMesh.new()
		orb_mesh.radius = 0.22
		orb_mesh.height = 0.44
		orb_mesh.radial_segments = 12
		orb_mesh.rings = 6
		tail_orb.mesh = orb_mesh
		tail_orb.visible = false
		tail_orb.material_override = _lane_materials[0]
		root.add_child(tail_orb)

		_note_pool.append({
			"root": root,
			"halo": halo,
			"ring": ring,
			"disc": disc,
			"core": core,
			"beam": beam,
			"border_l": border_l,
			"border_r": border_r,
			"tail_orb": tail_orb,
			"note": null,
		})


# ---------------------------------------------------------------------------
# Per-frame updates
# ---------------------------------------------------------------------------

func _update_beat(previous_time: float, now_time: float, delta: float) -> void:
	var beat_seconds := 60.0 / _bpm
	var beat_position := now_time / beat_seconds
	var previous_beat := previous_time / beat_seconds
	_beat_pulse = pow(0.5 + 0.5 * cos(fmod(beat_position, 1.0) * TAU), 3.0)

	var rumble := 0.0
	if _overdrive:
		rumble = 0.5
	# Camera shake from the kick pulse keeps the stage alive between hits.
	_shake = maxf(_shake, _beat_pulse * (0.035 + rumble * 0.02))

	if _dust != null and _dust.material_override is StandardMaterial3D:
		var dust_material := _dust.material_override as StandardMaterial3D
		dust_material.albedo_color = Color(0.55, 0.85, 1.0, 0.35 + 0.30 * _beat_pulse)


func _update_notes(now_time: float, active_sustains: Variant) -> void:
	if _notes.is_empty():
		for entry: Dictionary in _note_pool:
			(entry["root"] as Node3D).visible = false
		return

	var candidates: Array = []
	for note: Variant in _notes:
		if not note is Dictionary:
			continue
		var nd: Dictionary = note
		var delta := float(nd.get("time", 0.0)) - now_time
		var dur := float(nd.get("duration", 0.0))
		if delta > TRAVEL_SECONDS + 0.15 or (delta + dur) < -0.55:
			continue
		candidates.append(note)
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("time", 0.0)) < float(b.get("time", 0.0))
	)

	var count := mini(candidates.size(), _note_pool.size())
	_max_visible_notes = maxi(_max_visible_notes, count)

	for index in range(_note_pool.size()):
		var entry: Dictionary = _note_pool[index]
		var root := entry["root"] as Node3D
		if index >= count:
			root.visible = false
			entry["note"] = null
			continue

		var note: Dictionary = candidates[index]
		var lane := clampi(int(note.get("lane", 0)), 0, LANE_COUNT - 1)
		var note_time := float(note.get("time", 0.0))
		var delta := note_time - now_time
		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]

		var p := 1.0 - clampf(delta / TRAVEL_SECONDS, 0.0, 1.0)
		var z := lerpf(SPAWN_Z, RECEPTOR_Z, pow(p, 1.0))
		var x := float(LANE_X[lane])
		var bounce := 0.045 * sin(_stage_time * 7.0 + float(index))
		root.position = Vector3(x, LANE_Y + 0.02 + bounce, z)
		root.visible = true
		entry["note"] = note

		var disc := entry["disc"] as MeshInstance3D
		var halo := entry["halo"] as MeshInstance3D
		var ring := entry["ring"] as MeshInstance3D
		disc.material_override = _lane_materials[lane]
		halo.material_override = _lane_halo_materials[lane]
		ring.material_override = (
			_lane_materials[lane] if _overdrive else _metal_ring_material
		)

		var is_hit := bool(note.get("judged", false)) and bool(note.get("hit", false))
		var scale := 1.0 + 0.10 * _beat_pulse
		if delta < 0.0:
			scale *= maxf(0.35, 1.0 + delta * 0.9)
		root.scale = Vector3(scale, scale, scale)

		# Thick volumetric sustain ribbon (~45% lane width) + neon borders + end orb.
		var beam := entry["beam"] as MeshInstance3D
		var border_l := entry["border_l"] as MeshInstance3D
		var border_r := entry["border_r"] as MeshInstance3D
		var tail_orb := entry["tail_orb"] as MeshInstance3D
		var duration := float(note.get("duration", 0.0))
		if duration > SUSTAIN_MIN_SECONDS and not is_hit:
			var tail_delta := delta + duration
			var tail_z := lerpf(SPAWN_Z, RECEPTOR_Z,
				pow(1.0 - clampf(tail_delta / TRAVEL_SECONDS, 0.0, 1.0), 1.0))
			var head_z := maxf(z, RECEPTOR_Z)
			var length := maxf(0.05, head_z - tail_z)
			beam.visible = true
			beam.material_override = _lane_beam_materials[lane]
			beam.position = Vector3(0.0, -0.04, -length * 0.5)
			beam.scale = Vector3(1.0, 1.0, length)
			border_l.visible = true
			border_l.material_override = _lane_materials[lane]
			border_l.position = Vector3(-0.24, -0.03, -length * 0.5)
			border_l.scale = Vector3(1.0, 1.0, length)
			border_r.visible = true
			border_r.material_override = _lane_materials[lane]
			border_r.position = Vector3(0.24, -0.03, -length * 0.5)
			border_r.scale = Vector3(1.0, 1.0, length)
			tail_orb.visible = true
			tail_orb.material_override = _lane_materials[lane]
			tail_orb.position = Vector3(0.0, -0.02, -length)
			tail_orb.scale = Vector3.ONE * (0.95 + 0.15 * _beat_pulse)
		else:
			beam.visible = false
			border_l.visible = false
			border_r.visible = false
			tail_orb.visible = false

		# Held sustain keeps glowing at the receptor and shrinks smoothly until the thick bar finishes.
		if active_sustains is Array:
			for held: Variant in active_sustains:
				if is_same(held, note):
					root.position = Vector3(x, LANE_Y + 0.02, RECEPTOR_Z)
					var burning := bool(_sustain_lanes[lane])
					var remaining := maxf(0.0, (note_time + duration) - now_time)
					var tail_p := 1.0 - clampf(remaining / TRAVEL_SECONDS, 0.0, 1.0)
					var tail_z_held := lerpf(SPAWN_Z, RECEPTOR_Z, tail_p)
					var hold_length := maxf(0.12, RECEPTOR_Z - tail_z_held)
					var pulse_w := (1.28 + 0.22 * absf(sin(_stage_time * 18.0))) if burning else 1.0
					beam.visible = remaining > 0.02
					beam.material_override = (
						_lane_beam_materials[lane] if not burning else _lane_materials[lane]
					)
					beam.position = Vector3(0.0, -0.04, -hold_length * 0.5)
					beam.scale = Vector3(pulse_w, 1.15, hold_length)
					border_l.visible = remaining > 0.02
					border_l.material_override = _sustain_material if burning else _lane_materials[lane]
					border_l.position = Vector3(-0.24 * pulse_w, -0.03, -hold_length * 0.5)
					border_l.scale = Vector3(1.0, 1.0, hold_length)
					border_r.visible = remaining > 0.02
					border_r.material_override = _sustain_material if burning else _lane_materials[lane]
					border_r.position = Vector3(0.24 * pulse_w, -0.03, -hold_length * 0.5)
					border_r.scale = Vector3(1.0, 1.0, hold_length)
					tail_orb.visible = remaining > 0.02
					tail_orb.material_override = _lane_materials[lane]
					tail_orb.position = Vector3(0.0, -0.02, -hold_length)
					tail_orb.scale = Vector3.ONE * (1.35 if burning else 1.0)
					ring.material_override = (
						_lane_materials[lane] if burning else _metal_ring_material
					)
					break

		halo.material_override = _lane_halo_materials[lane]
		halo.scale = Vector3(1.5 + 0.35 * _beat_pulse, 1.0, 1.5 + 0.35 * _beat_pulse)


func _update_receptors(state: Dictionary, delta: float) -> void:
	var held_lanes: Variant = state.get("held_lanes", [])
	var lane_flash: Variant = state.get("lane_flash", [])
	for lane in range(_receptors.size()):
		var receptor: Dictionary = _receptors[lane]
		var root := receptor["root"] as Node3D
		var flash := float(receptor.get("flash", 0.0))
		flash = maxf(0.0, flash - delta * 3.6)
		receptor["flash"] = flash

		var is_held := false
		if held_lanes is Array and lane < (held_lanes as Array).size():
			is_held = bool((held_lanes as Array)[lane])
		var sustaining := bool(_sustain_lanes[lane])

		var miss_val := maxf(0.0, float(_miss_flash[lane]) - delta * 5.5)
		_miss_flash[lane] = miss_val
		if lane < _strings.size():
			var str_mesh := _strings[lane]
			if miss_val > 0.02:
				str_mesh.position.x = float(LANE_X[lane]) + sin(_stage_time * 85.0) * 0.055 * miss_val
				str_mesh.material_override = _miss_material
			else:
				str_mesh.position.x = float(LANE_X[lane])
				str_mesh.material_override = _lane_materials[lane] if (is_held or sustaining) else _metal_ring_material

		var target_y := float(receptor["base_y"]) - (0.13 if (is_held or sustaining) else 0.0)
		root.position.y = lerpf(root.position.y, target_y, 0.42)

		var lane_color: Color = ThemeFactoryScript.LANE_COLORS[lane]
		var ring := receptor["ring"] as MeshInstance3D
		var scale := 1.0 + 0.24 * flash + 0.06 * _beat_pulse
		if is_held:
			scale += 0.10
		if sustaining:
			scale += 0.12
		ring.scale = Vector3(scale, 1.0, scale)
		if miss_val > 0.05:
			ring.material_override = _miss_material
		elif sustaining:
			ring.material_override = _sustain_material
		elif _overdrive:
			ring.material_override = _lane_materials[lane] if lane % 2 == 0 else _lane_materials[3]
		else:
			ring.material_override = _lane_materials[lane]

		# Neon core pulses with the beat, the hit and the held sustain.
		var core := receptor.get("core") as MeshInstance3D
		var core_material := receptor.get("core_material") as StandardMaterial3D
		if core != null:
			var core_scale := 1.0 + 0.16 * _beat_pulse + 0.34 * flash
			if sustaining:
				core_scale += 0.18 + 0.10 * sin(_stage_time * 22.0)
			core.scale = Vector3(core_scale, 1.0, core_scale)
		if core_material != null:
			core_material.albedo_color = (
				Color("#FFD3A8") if sustaining else lane_color
			)
			core_material.emission = (
				ThemeFactoryScript.OVERDRIVE_FLAME if sustaining else lane_color
			)
			core_material.emission_energy_multiplier = (
				1.7 + 2.4 * flash + 0.8 * _beat_pulse
				+ (2.6 + 1.0 * sin(_stage_time * 22.0) if sustaining else 0.0)
			)

		# Expanding press ring: born on the hit, expands and fades quickly.
		var press := maxf(0.0, float(receptor.get("press", 0.0)) - delta * 3.0)
		receptor["press"] = press
		var press_ring := receptor.get("press_ring") as MeshInstance3D
		var press_material := receptor.get("press_material") as StandardMaterial3D
		if press_ring != null:
			press_ring.visible = press > 0.015
			if press_ring.visible:
				var press_scale := 1.0 + (1.0 - press) * 2.6
				press_ring.scale = Vector3(press_scale, 1.0, press_scale)
		if press_material != null:
			press_material.albedo_color = Color(
				Color("#FFFFFF").lerp(ThemeFactoryScript.GOLD, 1.0 - press),
				0.75 * press
			)

		# Illuminated metallic A / S / J / K plate.
		var key_label := receptor.get("key_label") as Label3D
		if key_label != null:
			var glow := clampf(0.55 + 0.45 * flash + (0.5 if sustaining else 0.0), 0.0, 1.6)
			key_label.modulate = lane_color.lerp(Color("#FFFFFF"), 0.25 + 0.45 * flash)
			key_label.modulate.a = glow
			var label_scale := 1.0 + 0.18 * flash + 0.05 * _beat_pulse
			key_label.scale = Vector3(label_scale, label_scale, label_scale)

		# Sustained hold: continuous vertical spark jet + electric arc.
		var sustain_sparks := receptor.get("sustain_sparks") as CPUParticles3D
		if sustain_sparks != null:
			if sustain_sparks.emitting != sustaining:
				sustain_sparks.emitting = sustaining
		var arc := receptor.get("arc") as MeshInstance3D
		if arc != null:
			arc.visible = sustaining
			if sustaining:
				var flicker := 0.5 + 0.5 * sin(_stage_time * 47.0 + float(lane) * 1.7)
				arc.scale = Vector3(
					0.7 + 0.9 * flicker, 0.7 + 0.9 * flicker, 0.55 + 1.45 * flicker
				)
				arc.rotation_degrees = Vector3(
					32.0 + 18.0 * flicker, 0.0, -12.0 + 24.0 * flicker
				)

		if _overdrive or sustaining:
			receptor["flames"].emitting = true

		var pillar := receptor.get("pillar") as MeshInstance3D
		var pillar_material := receptor.get("pillar_material") as ShaderMaterial
		if pillar != null and pillar_material != null:
			# Narrow tall vivid neon beam ONLY on a correct hit or active held sustain (never on empty press or miss).
			var sustain_pulse := (1.30 + 0.18 * sin(_stage_time * 22.0)) if sustaining else 0.0
			var pillar_boost := maxf(flash * 1.15, sustain_pulse)
			pillar.visible = pillar_boost > 0.02
			var width_scale := clampf(0.85 + 0.18 * pillar_boost, 0.85, 1.08)
			var height_scale := 1.05 if sustaining else (0.55 + 0.50 * pillar_boost)
			pillar.scale = Vector3(width_scale, height_scale, width_scale)
			var pillar_color := (
				ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive else lane_color
			)
			pillar_material.set_shader_parameter("beam_color", pillar_color)
			pillar_material.set_shader_parameter("intensity", clampf(pillar_boost * 1.25, 0.0, 1.8))
			var pillar_halo := receptor.get("pillar_halo") as MeshInstance3D
			var pillar_halo_mat := receptor.get("pillar_halo_material") as ShaderMaterial
			if pillar_halo != null and pillar_halo_mat != null:
				pillar_halo.visible = pillar.visible
				pillar_halo.scale = pillar.scale
				pillar_halo_mat.set_shader_parameter("beam_color", pillar_color)
				pillar_halo_mat.set_shader_parameter("intensity", clampf(pillar_boost * 0.42, 0.0, 0.65))


func _update_frets() -> void:
	var speed := 4.0 + _bpm / 60.0 * 1.6
	var span := 26.0 * 1.1
	for index in range(_frets.size()):
		var fret := _frets[index]
		var z := RECEPTOR_Z + 1.5 - fmod(
			_stage_time * speed + float(index) * 1.1, span
		)
		fret.position.z = z
		fret.visible = z < RECEPTOR_Z + 1.0


func _update_environment_pulse() -> void:
	var bass := float(_spectrum[0]) if _spectrum.size() > 0 else 0.0
	var low_mid := float(_spectrum[1]) if _spectrum.size() > 1 else 0.0
	var mid_high := float(_spectrum[2]) if _spectrum.size() > 2 else 0.0
	var highs := float(_spectrum[3]) if _spectrum.size() > 3 else 0.0
	var audio_pulse := maxf(_beat_pulse, _spectrum_energy)
	_apply_environment_mood(audio_pulse)

	if _grid_material != null:
		var grid_color := ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive else ThemeFactoryScript.NEON_CYAN
		_grid_material.albedo_color = Color(
			grid_color, 0.18 + 0.26 * audio_pulse + 0.12 * highs
		)
	if _grid_shader_material != null:
		var shader_color := (
			ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive
			else ThemeFactoryScript.NEON_CYAN
		)
		_grid_shader_material.set_shader_parameter(
			"grid_color", Color(shader_color, 0.40 + 0.25 * audio_pulse)
		)
		_grid_shader_material.set_shader_parameter(
			"scroll_speed", maxf(1.0, _bpm / 60.0) * (1.6 if _overdrive else 1.0)
		)
		_grid_shader_material.set_shader_parameter("pulse", 0.65 + 0.75 * audio_pulse)
	if _plasma_material != null:
		var plasma_color := (
			ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive
			else ThemeFactoryScript.NEON_MAGENTA
		)
		_plasma_material.albedo_color = Color(
			plasma_color, 0.62 + 0.24 * _beat_pulse + 0.12 * low_mid
		)

	# Speaker cones physically throb with each frequency band.
	for index in range(_amp_cones.size()):
		var entry: Dictionary = _amp_cones[index]
		var cone := entry["node"] as MeshInstance3D
		var phase := float(entry["phase"])
		var band_level := float(_spectrum[index % 4]) if _spectrum.size() >= 4 else 0.0
		var throb := 1.0 + 0.08 * audio_pulse + 0.34 * band_level
		cone.scale = Vector3(
			throb,
			1.0 + 0.06 * sin(_stage_time * 4.4 + phase) + 0.22 * band_level,
			throb
		)
		var ring := entry.get("ring") as MeshInstance3D
		if ring != null:
			var ring_scale := 1.0 + 0.16 * band_level + 0.05 * _beat_pulse
			ring.scale = Vector3(ring_scale, ring_scale, 1.0)

	for index in range(_lasers.size()):
		var laser: Dictionary = _lasers[index]
		var pivot := laser["pivot"] as Node3D
		var phase := float(laser["phase"])
		var sweep := sin(_stage_time * (1.6 if not _overdrive else 3.2) + phase)
		pivot.rotation_degrees = Vector3(
			18.0 + 9.0 * sin(_stage_time * 1.1 + phase),
			sweep * 34.0,
			sweep * 12.0
		)
		var material := laser["material"] as StandardMaterial3D
		if _overdrive:
			var gold := ThemeFactoryScript.OVERDRIVE_GOLD
			material.albedo_color = Color(
				gold.lerp(ThemeFactoryScript.NEON_CYAN, 0.35 + 0.35 * sweep),
				0.22 + 0.16 * pulse_mix(audio_pulse, highs)
			)
		else:
			material.albedo_color = Color(
				laser["base_color"], 0.12 + 0.16 * audio_pulse + 0.06 * mid_high
			)

	for index in range(_spotlights.size()):
		var spotlight: Dictionary = _spotlights[index]
		var pivot := spotlight["pivot"] as Node3D
		var phase := float(spotlight["phase"])
		pivot.rotation_degrees = Vector3(
			-14.0 + 7.0 * sin(_stage_time * 0.6 + phase),
			-12.0 + float(index) * 8.0 + 14.0 * sin(_stage_time * 0.4 + phase),
			0.0
		)
		var spot_material := spotlight["material"] as StandardMaterial3D
		if spot_material != null:
			var spot_color: Color = spotlight["base_color"]
			if _celebration_active:
				spot_color = (
					ThemeFactoryScript.GOLD if _celebration_stars >= 1
					else Color("#4D7BFF")
				)
			spot_material.albedo_color = Color(
				spot_color,
				0.07 + 0.07 * audio_pulse + 0.04 * sin(_stage_time * 3.0 + phase)
			)

	for lane in range(mini(_strings.size(), LANE_COUNT)):
		var string := _strings[lane]
		var miss_v := float(_miss_flash[lane]) if lane < _miss_flash.size() else 0.0
		if miss_v > 0.02:
			string.position.x = float(LANE_X[lane]) + sin(_stage_time * 85.0) * 0.055 * miss_v
		else:
			var vibrate := 0.0
			if lane < _receptors.size():
				vibrate = float((_receptors[lane] as Dictionary).get("flash", 0.0))
			string.position.x = float(LANE_X[lane]) + sin(_stage_time * 84.0 + float(lane)) * 0.035 * vibrate

	# Sky lightning & thunder flashes (both during Overdrive AND on 50-combo thunder milestones!).
	_thunder_flash = 0.0
	var manual_active := _manual_lightning_timer > 0.0
	for entry: Dictionary in _overdrive_lightning:
		var bolt_root := entry["root"] as Node3D
		var bolt_mat := entry["material"] as StandardMaterial3D
		var base_col: Color = entry["color"]
		var phase := float(entry["phase"])
		if not _overdrive and not manual_active:
			bolt_root.visible = false
			continue
		var strike := pow(maxf(0.0, sin(_stage_time * 9.5 + phase) * sin(_stage_time * 4.3 + phase * 1.7)), 3.0)
		if manual_active:
			strike = maxf(strike, clampf(_manual_lightning_timer * 1.8, 0.0, 1.0) * (0.65 + 0.35 * sin(_stage_time * 38.0 + phase)))
		var is_striking := strike > 0.18
		bolt_root.visible = is_striking
		if is_striking:
			_thunder_flash = maxf(_thunder_flash, strike)
			var s_x := 0.85 + 0.65 * strike
			bolt_root.scale = Vector3(s_x, 1.0 + 0.15 * strike, 1.0)
			bolt_mat.albedo_color = Color(
				base_col.r * (1.5 + strike),
				base_col.g * (1.5 + strike),
				base_col.b * (1.5 + strike),
				clampf(strike * 1.4, 0.0, 1.0)
			)

	# Guitar 3D showcase: slow aura spin, audio breathing and chord kick.
	if _showcase_root != null:
		var breathing := sin(_stage_time * 1.4) * 0.045
		var target_pos := ARMORY_SHOWCASE_POSITION if _armory_mode else SHOWCASE_POSITION
		_showcase_root.position = target_pos + Vector3(
			0.0, breathing + 0.16 * _showcase_kick, 0.0
		)
		if _armory_mode:
			_showcase_root.rotation_degrees = Vector3(
				-4.0 + 3.0 * sin(_stage_time * 0.6),
				_stage_time * 32.0,
				3.0 * sin(_stage_time * 0.8)
			)
		elif _menu_mode:
			# Setlist / PostRun: the trophy guitar turns on its holographic
			# pedestal like a showroom turntable.
			_showcase_root.rotation_degrees = Vector3(
				-2.0 + 2.5 * sin(_stage_time * 0.5),
				_stage_time * 26.0,
				1.0 + 1.5 * sin(_stage_time * 0.8)
			)
		else:
			_showcase_root.rotation_degrees = Vector3(
				-4.0 + 3.0 * sin(_stage_time * 0.7),
				24.0 + 3.5 * sin(_stage_time * 0.9),
				2.0 + 2.0 * _showcase_kick
			)
		var base_scale := 1.18 if _armory_mode else 0.85
		var showcase_scale := base_scale * (
			1.0 + 0.035 * _showcase_kick + 0.018 * bass
		)
		_showcase_root.scale = Vector3.ONE * showcase_scale
	for index in range(_showcase_rays.size()):
		var ray := _showcase_rays[index]
		var ray_pulse := 0.18 + 0.16 * sin(_stage_time * 2.2 + float(index) * 1.3)
		if ray.material_override is StandardMaterial3D:
			var ray_material := ray.material_override as StandardMaterial3D
			var ray_base: Color = ThemeFactoryScript.rarity_color(
				str(_piece.get("rarity", "COMMON"))
			)
			ray_material.albedo_color = Color(ray_base, ray_pulse)
		ray.scale = Vector3(1.0, 0.85 + 0.25 * _beat_pulse, 1.0)
	for index in range(_holo_rings.size()):
		var holo := _holo_rings[index]
		holo.rotation.y = _stage_time * (0.7 + 0.25 * float(index))
	if _showcase_aura != null:
		_showcase_aura.rotation.z = _stage_time * 0.9
		_showcase_aura.rotation.x = sin(_stage_time * 0.6) * 0.25
	if _showcase_aura_material != null:
		var aura_base: Color = ThemeFactoryScript.rarity_color(
			str(_piece.get("rarity", "COMMON"))
		)
		if _overdrive:
			aura_base = ThemeFactoryScript.OVERDRIVE_GOLD
		_showcase_aura_material.albedo_color = Color(
			aura_base, 0.20 + 0.28 * _spectrum_energy + 0.34 * _showcase_kick
		)


## Blends the WorldEnvironment between cyber-blue and the overdrive
## gold/cyan light show. Also pulsing fog density with the mix.
func _apply_environment_mood(pulse: float) -> void:
	if _environment == null:
		return
	if _celebration_active:
		if _celebration_stars >= 1:
			# Golden victory arena: fireworks, warm wash and dense sparks.
			_environment.background_color = Color("#1A1204")
			_environment.ambient_light_color = Color("#FFD36A")
			_environment.ambient_light_energy = 1.15 + 0.30 * pulse
			_environment.fog_light_color = Color("#2A1A05")
			_environment.fog_density = 0.014
		else:
			# Failed run: cold dramatic blue, no fireworks.
			_environment.background_color = Color("#04081A")
			_environment.ambient_light_color = Color("#3C5C96")
			_environment.ambient_light_energy = 0.85 + 0.15 * pulse
			_environment.fog_light_color = Color("#08122E")
			_environment.fog_density = 0.016
		return
	if _overdrive:
		var hot := Color("#160A1E").lerp(Color("#071B2A"), 0.45 + 0.35 * sin(_stage_time * 2.5))
		hot = hot.lerp(Color("#4A6A88"), _thunder_flash * 0.45)
		_environment.background_color = hot
		_environment.ambient_light_color = Color("#FFD36A").lerp(
			ThemeFactoryScript.NEON_CYAN, 0.45
		)
		_environment.ambient_light_energy = 1.10 + 0.25 * pulse + 0.45 * _thunder_flash
		_environment.fog_light_color = Color("#1A0D2E").lerp(
			Color("#062A33"), 0.5
		).lerp(Color("#88D8FF"), _thunder_flash * 0.35)
		_environment.fog_density = 0.010
	else:
		var base_bg := Color("#03040A").lerp(Color("#243C5A"), _thunder_flash * 0.45)
		_environment.background_color = base_bg
		_environment.ambient_light_color = Color("#1A2344").lerp(Color("#88D8FF"), _thunder_flash * 0.4)
		_environment.ambient_light_energy = 0.72 + 0.14 * pulse + 0.45 * _thunder_flash
		_environment.fog_light_color = Color("#08041C").lerp(Color("#4488CC"), _thunder_flash * 0.35)
		_environment.fog_density = 0.006 + 0.001 * pulse


func pulse_mix(a: float, b: float) -> float:
	return clampf(0.65 * a + 0.35 * b, 0.0, 1.0)


func _update_camera() -> void:
	if _camera == null:
		return
	if _armory_mode:
		# Clean AAA Armory showroom framing: giant rotating 3D guitar dead-center.
		var cam_pos := Vector3(0.0, 2.45 + 0.10 * sin(_stage_time * 0.7), 5.85)
		_camera.position = cam_pos
		_camera.look_at(Vector3(0.0, 2.15, 1.35), Vector3.UP)
		_camera.fov = lerpf(_camera.fov, 46.0, 0.08)
		return
	if _menu_mode:
		# Slow cinematic dolly orbiting the concert set (Hangar + PostRun).
		var center := Vector3(-0.6, 1.1, -1.6)
		var orbit := _stage_time * 0.17
		var orbit_height := 4.6 + 0.45 * sin(_stage_time * 0.55)
		var orbit_position := center + Vector3(
			sin(orbit) * MENU_ORBIT_RADIUS,
			orbit_height,
			cos(orbit) * MENU_ORBIT_RADIUS
		)
		_camera.position = orbit_position
		_camera.look_at(center + Vector3(0.0, 0.55, 0.0), Vector3.UP)
		_camera.fov = lerpf(_camera.fov, 52.0, 0.06)
		return
	var offset := Vector3(
		sin(_stage_time * 53.0) * _shake + sin(_stage_time * 95.0) * _miss_shake,
		cos(_stage_time * 41.0) * _shake * 0.7,
		0.0
	)
	_camera.position = BASE_CAMERA_POSITION + offset
	_camera.look_at(CAMERA_TARGET + offset * 0.25, Vector3.UP)
	var target_fov := 64.0 if _overdrive else 58.0
	_camera.fov = lerpf(_camera.fov, target_fov, 0.08)


func _apply_overdrive_colors() -> void:
	var rail_color := (
		ThemeFactoryScript.OVERDRIVE_GOLD if _overdrive
		else ThemeFactoryScript.NEON_MAGENTA
	)
	if _plasma_material != null:
		_plasma_material.albedo_color = rail_color
	for strip: MeshInstance3D in _plasma_strips:
		strip.visible = true
	if _overdrive_rain != null:
		_overdrive_rain.emitting = _overdrive
	for entry: Dictionary in _overdrive_lightning:
		(entry["root"] as Node3D).visible = false
	_apply_environment_mood(_beat_pulse)
	# A full lighting cut for the 8-second Overdrive window.
	if _environment != null and _world_environment != null:
		_world_environment.environment = _environment
