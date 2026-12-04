class_name ThemeFactory
extends RefCounted

## "Mansión Instrumental" visual language for Studio Run.
## Everything is code-built so the project never depends on external assets.

const BG := Color("#0F1115")
const CARD := Color("#181B20")
const BORDER := Color("#262B34")
const TEXT := Color("#F3F4F6")
const MUTED := Color("#9CA3AF")
const ACCENT := Color("#F59E0B")
const DANGER := Color("#EF4444")
const SILHOUETTE := Color("#0B0D10")

const RARITY_COLORS := {
	"COMMON": Color("#6B7280"),
	"UNCOMMON": Color("#3B82F6"),
	"RARE": Color("#A855F7"),
	"LEGENDARY": Color("#F59E0B"),
}

## Guitar Flash Edition neon lane palette and keyboard labels.
const LANE_COLORS := [
	Color("#FF2A55"),  # Rojo neón
	Color("#00E676"),  # Verde neón
	Color("#00B0FF"),  # Azul neón
	Color("#FFD600"),  # Amarillo neón
]
const LANE_KEYS := ["A", "S", "D", "F"]
const OVERDRIVE_GOLD := Color("#FFC400")
const OVERDRIVE_CYAN := Color("#00E5FF")
const OVERDRIVE_FLAME := Color("#FF6D00")
const STAT_COLORS := {
	"style": Color("#F59E0B"),
	"sound": Color("#3B82F6"),
	"ease": Color("#22C55E"),
	"precision": Color("#A855F7"),
}
const STAT_LABELS := {
	"style": "STYLE",
	"sound": "SOUND",
	"ease": "EASE TO PLAY",
	"precision": "PRECISION",
}

const BUTTON_MIN_HEIGHT := 56


static func rarity_color(rarity: String) -> Color:
	var color: Color = RARITY_COLORS.get(rarity.to_upper(), BORDER)
	return color


static func panel_style(
	bg_color: Color = CARD,
	border_color: Color = BORDER,
	border_width: int = 2,
	radius: int = 18,
	margin: int = 16
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg_color
	style.border_color = border_color
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(margin)
	style.content_margin_right = float(margin)
	style.content_margin_top = float(margin)
	style.content_margin_bottom = float(margin)
	return style


static func button_style(variant: String = "secondary") -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(14)
	style.set_border_width_all(2)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	match variant:
		"primary":
			style.bg_color = ACCENT
			style.border_color = ACCENT
		"danger":
			style.bg_color = DANGER
			style.border_color = DANGER
		"ghost":
			style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
			style.border_color = BORDER
		_:
			style.bg_color = CARD
			style.border_color = BORDER
	return style


static func _variant_of(style: StyleBoxFlat, amount: float) -> StyleBoxFlat:
	var copy := style.duplicate() as StyleBoxFlat
	copy.bg_color = style.bg_color.lightened(amount)
	return copy


static func make_button(text: String, variant: String = "secondary") -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, BUTTON_MIN_HEIGHT)
	button.add_theme_font_size_override("font_size", 20)

	var normal := button_style(variant)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", _variant_of(normal, 0.08))
	button.add_theme_stylebox_override("pressed", _variant_of(normal, -0.08))
	button.add_theme_stylebox_override("disabled", panel_style(BG, BORDER, 2, 14, 12))

	var font_color := Color("#111111") if variant == "primary" else TEXT
	button.add_theme_color_override("font_color", font_color)
	button.add_theme_color_override("font_hover_color", font_color)
	button.add_theme_color_override("font_pressed_color", font_color)
	button.add_theme_color_override("font_disabled_color", MUTED)
	return button


static func make_label(
	text: String = "",
	font_size: int = 20,
	color: Color = TEXT
) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


static func make_progress(fill_color: Color = ACCENT, height: int = 14) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, height)
	var radius := maxi(1, int(height * 0.5))
	bar.add_theme_stylebox_override(
		"background",
		panel_style(SILHOUETTE, BORDER, 1, radius, 0)
	)
	bar.add_theme_stylebox_override(
		"fill",
		panel_style(fill_color, fill_color, 0, radius, 0)
	)
	return bar


## One block of the 10-segment RPG stat bar.
static func make_stat_block(filled: bool, color: Color) -> ColorRect:
	var block := ColorRect.new()
	block.custom_minimum_size = Vector2(14, 18)
	block.color = color if filled else SILHOUETTE
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return block


## Small bordered rarity badge used by the Hangar showcase and cards.
static func make_badge(text: String, color: Color) -> Label:
	var badge := make_label(text, 11, color)
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.custom_minimum_size = Vector2(0, 22)
	var style := panel_style(Color(color, 0.12), color, 1, 11, 4)
	badge.add_theme_stylebox_override("normal", style)
	return badge


static func make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = 20

	theme.set_color("font_color", "Label", TEXT)
	theme.set_font_size("font_size", "Label", 20)
	theme.set_font_size("font_size", "Button", 20)

	theme.set_stylebox("panel", "PanelContainer", panel_style(CARD, BORDER, 2, 18, 16))
	theme.set_stylebox("panel", "Panel", panel_style(CARD, BORDER, 2, 18, 16))
	theme.set_stylebox("normal", "Button", button_style("secondary"))
	theme.set_stylebox("hover", "Button", _variant_of(button_style("secondary"), 0.08))
	theme.set_stylebox("pressed", "Button", _variant_of(button_style("secondary"), -0.08))
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", TEXT)
	theme.set_color("font_pressed_color", "Button", TEXT)
	theme.set_color("font_disabled_color", "Button", MUTED)

	theme.set_constant("separation", "VBoxContainer", 10)
	theme.set_constant("separation", "HBoxContainer", 10)
	theme.set_constant("h_separation", "GridContainer", 12)
	theme.set_constant("v_separation", "GridContainer", 12)
	return theme
