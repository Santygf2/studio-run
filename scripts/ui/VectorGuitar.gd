class_name VectorGuitar
extends Control

## High-definition vector silhouette renderer for exotic electric guitars.
## Draws aggressive wood cuts, bevels, pickups, neck, frets, headstock and
## strings without external textures or Unicode glyphs.

var guitar_shape: String = "tele"
var body_color: Color = Color("#F5A623")
var accent_color: Color = Color("#1B1B1E")
var rarity: String = "COMMON"
var is_locked: bool = false


func setup(piece: Dictionary, locked: bool = false) -> void:
	guitar_shape = str(piece.get("shape", "tele"))
	body_color = Color(str(piece.get("color", "#F5A623")))
	accent_color = Color(str(piece.get("accentColor", "#1B1B1E")))
	rarity = str(piece.get("rarity", "COMMON")).to_upper()
	is_locked = locked
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 10.0 or h < 10.0:
		return

	var cx := w * 0.5
	var unit := minf(w * 0.85, h * 0.88) / 100.0
	var base := body_color.darkened(0.45) if is_locked else body_color
	var accent := accent_color.darkened(0.35) if is_locked else accent_color
	var rim := base.lightened(0.45)
	if is_locked:
		rim = Color("#5A6580")

	var body_poly := _get_body_polygon(cx, h * 0.64, unit, guitar_shape)
	# Subtle drop shadow
	var shadow_poly := PackedVector2Array()
	for p in body_poly:
		shadow_poly.append(p + Vector2(3.0, 5.0))
	draw_colored_polygon(shadow_poly, Color(0.0, 0.0, 0.0, 0.45))

	# Main wood body + bevel rim
	draw_colored_polygon(body_poly, base)
	var bevel := PackedVector2Array()
	var center := Vector2(cx, h * 0.64)
	for p in body_poly:
		bevel.append(center + (p - center) * 0.82)
	draw_colored_polygon(bevel, base.lightened(0.14))
	draw_polyline(body_poly, rim, 2.0, true)

	# Aggressive wood/graphic accents
	_draw_body_details(cx, h * 0.64, unit, base, accent, rim)

	# Neck(s) & Headstock(s)
	if guitar_shape == "double_neck":
		_draw_neck(cx - 7.5 * unit, h * 0.60, h * 0.12, unit * 0.82, accent, rim, 12)
		_draw_neck(cx + 7.5 * unit, h * 0.60, h * 0.14, unit * 0.82, accent, rim, 6)
		_draw_hardware(cx - 7.5 * unit, h * 0.66, unit * 0.82, accent, rim)
		_draw_hardware(cx + 7.5 * unit, h * 0.66, unit * 0.82, accent, rim)
	else:
		_draw_neck(cx, h * 0.58, h * 0.11, unit, accent, rim, 6)
		_draw_hardware(cx, h * 0.65, unit, accent, rim)


func _get_body_polygon(cx: float, cy: float, u: float, shape: String) -> PackedVector2Array:
	var pts: Array = []
	match shape:
		"flying_v":
			pts = [
				[0, -20], [-14, -4], [-28, 30], [-16, 32], [0, 8], [16, 32], [28, 30], [14, -4]
			]
		"explorer":
			pts = [
				[-4, -20], [-22, -12], [-18, 6], [-30, 26], [-8, 28], [10, 14], [24, 24], [26, 2], [10, -14]
			]
		"warlock":
			pts = [
				[0, -18], [-15, -24], [-10, -6], [-26, 2], [-18, 16], [-28, 32], [-10, 22], [0, 26],
				[10, 22], [28, 32], [18, 16], [26, 2], [10, -6], [15, -24]
			]
		"dean_ml":
			pts = [
				[0, -18], [-20, -22], [-14, -2], [-28, 28], [-12, 30], [0, 14], [12, 30], [28, 28],
				[14, -2], [20, -22]
			]
		"xiphos":
			pts = [
				[0, -18], [-22, -26], [-12, -4], [-26, 30], [-10, 20], [0, 22], [10, 20], [26, 30],
				[12, -4], [22, -26]
			]
		"double_neck":
			pts = [
				[-12, -16], [-24, -22], [-22, -4], [-26, 16], [-14, 26], [14, 26],
				[26, 16], [22, -4], [24, -22], [12, -16]
			]
		"cyber_futura":
			pts = [
				[0, -20], [-18, -16], [-24, 4], [-16, 28], [-4, 22], [4, 22], [16, 28], [24, 4], [18, -16]
			]
		"dragon_gold":
			pts = [
				[0, -20], [-14, -24], [-22, -10], [-28, 6], [-20, 26], [-6, 28], [0, 22],
				[6, 28], [20, 26], [28, 6], [22, -10], [14, -24]
			]
		"les_paul":
			pts = [
				[-4, -18], [-15, -14], [-14, 0], [-22, 14], [-16, 26], [0, 28],
				[16, 26], [22, 14], [14, 0], [16, -12], [6, -16]
			]
		_: # tele
			pts = [
				[-5, -18], [-16, -14], [-14, 2], [-20, 16], [-14, 26], [0, 28],
				[14, 26], [20, 16], [14, 2], [14, -14], [5, -18]
			]

	var poly := PackedVector2Array()
	for pair in pts:
		poly.append(Vector2(cx + float(pair[0]) * u, cy + float(pair[1]) * u))
	return poly


func _draw_body_details(cx: float, cy: float, u: float, base: Color, accent: Color, rim: Color) -> void:
	match guitar_shape:
		"flying_v", "dean_ml":
			draw_polyline(PackedVector2Array([
				Vector2(cx - 18 * u, cy + 20 * u),
				Vector2(cx - 6 * u, cy + 4 * u),
				Vector2(cx, cy + 10 * u),
				Vector2(cx + 18 * u, cy + 20 * u)
			]), accent, 2.5, true)
		"cyber_futura":
			draw_line(Vector2(cx - 16 * u, cy - 6 * u), Vector2(cx - 10 * u, cy + 18 * u), accent, 2.0)
			draw_line(Vector2(cx + 16 * u, cy - 6 * u), Vector2(cx + 10 * u, cy + 18 * u), accent, 2.0)
		"dragon_gold":
			draw_arc(Vector2(cx, cy + 8 * u), 14.0 * u, 0.2, PI - 0.2, 16, accent, 2.5)
		_:
			# Classic flame/stripe accent
			draw_line(Vector2(cx - 12 * u, cy - 4 * u), Vector2(cx - 12 * u, cy + 18 * u), Color(accent, 0.65), 2.0)
			draw_line(Vector2(cx + 12 * u, cy - 4 * u), Vector2(cx + 12 * u, cy + 18 * u), Color(accent, 0.65), 2.0)
	if rarity == "LEGENDARY" and not is_locked:
		draw_circle(Vector2(cx, cy + 22 * u), 2.6 * u, Color("#FFE600", 0.85))


func _draw_neck(nx: float, bottom_y: float, top_y: float, u: float, accent: Color, rim: Color, strings: int) -> void:
	var neck_w := 3.4 * u
	var head_y := top_y + 7.5 * u
	# Fretboard
	draw_rect(Rect2(nx - neck_w * 0.5, head_y, neck_w, bottom_y - head_y), Color("#1A1412"))
	draw_rect(Rect2(nx - neck_w * 0.5, head_y, neck_w, bottom_y - head_y), rim, false, 1.2)
	# Frets
	var fret_count := 10
	for i in range(1, fret_count):
		var fy := lerpf(head_y, bottom_y, float(i) / float(fret_count))
		draw_line(Vector2(nx - neck_w * 0.5, fy), Vector2(nx + neck_w * 0.5, fy), Color("#B8C4D9", 0.7), 1.0)
	# Aggressive headstock
	var head_poly := PackedVector2Array([
		Vector2(nx - neck_w * 0.5, head_y),
		Vector2(nx - 4.2 * u, top_y + 2.0 * u),
		Vector2(nx, top_y - 3.0 * u),
		Vector2(nx + 4.2 * u, top_y + 2.0 * u),
		Vector2(nx + neck_w * 0.5, head_y),
	])
	draw_colored_polygon(head_poly, accent)
	draw_polyline(head_poly, rim, 1.5, true)
	# Strings
	var sc := mini(strings, 6)
	for s in range(sc):
		var sx := lerpf(nx - neck_w * 0.36, nx + neck_w * 0.36, float(s) / maxf(1.0, float(sc - 1)))
		draw_line(Vector2(sx, head_y), Vector2(sx, bottom_y + 12.0 * u), Color("#E6F0FF", 0.55), 1.0)


func _draw_hardware(hx: float, hy: float, u: float, accent: Color, rim: Color) -> void:
	# Humbucker pickups + bridge
	for py in [hy - 5.0 * u, hy + 3.0 * u]:
		draw_rect(Rect2(hx - 4.5 * u, py, 9.0 * u, 3.6 * u), Color("#101218"))
		draw_rect(Rect2(hx - 4.5 * u, py, 9.0 * u, 3.6 * u), rim, false, 1.2)
	draw_rect(Rect2(hx - 5.2 * u, hy + 10.5 * u, 10.4 * u, 2.8 * u), accent)
