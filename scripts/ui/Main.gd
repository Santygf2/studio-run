extends Control

## Minimal Fase 3B shell. HangarView and FretboardView 2.5D arrive in the next
## prompt; for now the project must boot cleanly without the old card UI.

const PLACEHOLDER_TEXT := "Studio Run: Fretboard Rush Ready"


func _ready() -> void:
	var label := Label.new()
	label.text = PLACEHOLDER_TEXT
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 28)
	label.add_theme_color_override("font_color", Color("#F59E0B"))
	add_child(label)
