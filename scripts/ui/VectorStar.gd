class_name VectorStar
extends Control

## Unicode-free five-point star drawn entirely with `_draw()`.
##
## Web exports (Safari/Chrome/Linux) do not ship a glyph for U+2605/U+2606 in
## the fallback font, so every rating star in Studio Run: Overdrive 3D Edition
## is a vector polygon. Filled stars are gold with a layered halo; empty stars
## keep a muted metallic outline.

const GOLD := Color("#FFD600")
const GOLD_HOT := Color("#FFE99A")
const METAL := Color("#3A4763")
const METAL_DARK := Color("#1A2234")

var filled := true:
	set(value):
		filled = value
		queue_redraw()

var star_color := GOLD
var glow_strength := 1.0:
	set(value):
		glow_strength = value
		queue_redraw()

var _pulse_time := 0.0
var _pop_scale := 1.0
var _pop_tween: Tween


func _init(star_size: float = 64.0, is_filled: bool = true) -> void:
	custom_minimum_size = Vector2(star_size, star_size)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	filled = is_filled
	set_process(false)


func _ready() -> void:
	pivot_offset = size * 0.5
	resized.connect(func() -> void: pivot_offset = size * 0.5)
	queue_redraw()


func set_filled(value: bool) -> void:
	filled = value


func is_filled() -> bool:
	return filled


## Springy entrance used by PostRunView. `delay` staggers the three stars.
func play_pop(delay: float = 0.0) -> void:
	_pulse_time = 0.0
	set_process(true)
	scale = Vector2(0.15, 0.15)
	modulate.a = 0.0
	if _pop_tween != null and _pop_tween.is_valid():
		_pop_tween.kill()
	_pop_tween = create_tween()
	_pop_tween.tween_interval(maxf(0.0, delay))
	_pop_tween.set_parallel(true)
	_pop_tween.tween_property(self, "scale", Vector2.ONE, 0.38) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_pop_tween.tween_property(self, "modulate:a", 1.0, 0.20)


func _process(delta: float) -> void:
	_pulse_time += delta
	if _pulse_time > 3.0:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var outer := minf(size.x, size.y) * 0.46
	var pop := 1.0 + 0.035 * sin(_pulse_time * 9.0)
	var radius := outer * pop
	var points := _star_points(center, radius, radius * 0.42)
	var closed := points.duplicate()
	closed.append(points[0])

	if filled:
		# Layered additive halo (works even without Environment glow).
		var halo := Color(star_color, 0.10 * glow_strength)
		draw_circle(center, radius * 1.30, halo)
		draw_colored_polygon(
			_star_points(center, radius * 1.14, radius * 0.48),
			Color(star_color, 0.16 * glow_strength)
		)
		draw_colored_polygon(points, star_color)
		# Inner bevel: a smaller, hotter polygon gives the star volume.
		draw_colored_polygon(
			_star_points(center, radius * 0.62, radius * 0.26),
			Color(GOLD_HOT, 0.55)
		)
		draw_polyline(closed, Color(1.0, 1.0, 1.0, 0.55), 2.0, true)
	else:
		draw_colored_polygon(points, Color(METAL_DARK, 0.55))
		draw_polyline(closed, METAL, 2.4, true)
		draw_polyline(
			_star_points(center, radius * 0.88, radius * 0.37),
			Color(METAL, 0.40), 1.2, true
		)


## Ten alternating outer/inner vertices, first point at 12 o'clock.
static func _star_points(center: Vector2, outer: float, inner: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in range(10):
		var radius := outer if i % 2 == 0 else inner
		var angle := -PI * 0.5 + float(i) * PI / 5.0
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return points
