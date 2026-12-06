class_name Shockwave
extends Control

## Expanding neon ring used by the PostRun star impacts. Purely vector-drawn,
## so it costs nothing on Web and needs no textures.

var color := Color("#FFE600")
var progress := 0.0
var max_radius := 96.0
var ring_width := 4.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func play(duration: float = 0.62) -> void:
	progress = 0.0
	var tween := create_tween()
	tween.tween_method(
		func(value: float) -> void:
			progress = value
			queue_redraw(),
		0.0, 1.0, maxf(0.05, duration)
	).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(queue_free)


func get_progress() -> float:
	return progress


func _draw() -> void:
	var radius := max_radius * progress
	if radius <= 0.5:
		return
	var alpha := clampf(1.0 - progress, 0.0, 1.0)
	var center := size * 0.5
	draw_arc(center, radius, 0.0, TAU, 48, Color(color, alpha * 0.85),
		maxf(0.5, ring_width * (1.0 - 0.6 * progress)), true)
	draw_arc(center, radius * 0.72, 0.0, TAU, 40,
		Color(color, alpha * 0.35), maxf(0.5, ring_width * 0.5), true)
