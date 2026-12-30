extends RefCounted
## El aspecto del menú y de la tabla: colores, letra y tema.
##
## Todo en múltiplos de 2 px y la letra en múltiplos de 10, la misma grilla que el arte.

const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const INK := Color("#e8e6df")
const DIM := Color("#8f97a3")
const AMBER := Color("#ffd166")
const GREEN := Color("#7fe08a")
const RED := Color("#ff7b6b")
const PANEL := Color(0.035, 0.05, 0.07, 0.86)
const FIELD := Color(0.09, 0.12, 0.155, 0.95)
const HOVER := Color(0.15, 0.19, 0.235, 0.98)


static func box(fill: Color, edge: Color = Color.TRANSPARENT, left_only: bool = false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = edge
	style.anti_aliasing = false
	if left_only:
		style.border_width_left = 4
	else:
		style.set_border_width_all(2)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


static func theme() -> Theme:
	var look := Theme.new()
	look.default_font = FONT
	look.default_font_size = 20

	look.set_stylebox("normal", "Button", box(FIELD, FIELD, true))
	look.set_stylebox("hover", "Button", box(HOVER, AMBER, true))
	look.set_stylebox("pressed", "Button", box(HOVER, INK, true))
	look.set_stylebox("disabled", "Button", box(Color(FIELD, 0.4), Color.TRANSPARENT, true))
	# El foco va encima del estado normal, así que no puede tapar el texto.
	var focus := box(Color.TRANSPARENT, AMBER)
	focus.draw_center = false
	look.set_stylebox("focus", "Button", focus)
	look.set_color("font_color", "Button", INK)
	look.set_color("font_hover_color", "Button", AMBER)
	look.set_color("font_focus_color", "Button", AMBER)
	look.set_color("font_pressed_color", "Button", INK)
	look.set_color("font_hover_pressed_color", "Button", INK)

	look.set_stylebox("normal", "LineEdit", box(FIELD, HOVER))
	look.set_stylebox("focus", "LineEdit", box(Color.TRANSPARENT, AMBER))
	look.set_color("font_color", "LineEdit", INK)
	look.set_color("font_placeholder_color", "LineEdit", DIM)
	look.set_color("caret_color", "LineEdit", AMBER)
	look.set_color("font_color", "Label", INK)
	return look


## Texto con contorno, para lo que se dibuja sobre el juego. [param at] es la línea de base.
static func write(
	on: CanvasItem, text: String, at: Vector2, color: Color, points: int = 20, bold: bool = false
) -> void:
	var font: Font = BOLD if bold else FONT
	at = at.round()
	on.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, points, 4, Color(0, 0, 0, 0.8))
	on.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, points, color)


static func width(text: String, points: int = 20, bold: bool = false) -> float:
	return (BOLD if bold else FONT).get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
