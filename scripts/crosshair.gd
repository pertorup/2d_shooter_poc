extends Control
## Mira del jugador local.
##
## Es puramente visual y local: no se replica, no entra en la simulación y no
## afecta al disparo. La dirección del tiro la sigue calculando player_input a
## partir de la posición del mouse en el mundo; esto solo la dibuja.
##
## Va en espacio de pantalla y no como nodo del mundo a propósito: con la cámara
## suavizada, un nodo en el mundo quedaría rezagado respecto del mouse mientras
## la cámara alcanza al jugador.

const RADIUS: float = 7.0
const THICKNESS: float = 2.0
const CENTER_DOT: float = 1.5

@export var color: Color = Color(1, 1, 1, 0.9)
@export var shadow: Color = Color(0, 0, 0, 0.5)


func _ready() -> void:
	# Ocupa toda la pantalla, así que tiene que dejar pasar el mouse: si lo
	# filtrara, taparía los botones del menú.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var p := get_local_mouse_position()

	# El contorno oscuro es lo que la hace visible tanto sobre el fondo como
	# sobre una plataforma clara.
	draw_arc(p, RADIUS, 0.0, TAU, 32, shadow, THICKNESS + 2.0, true)
	draw_arc(p, RADIUS, 0.0, TAU, 32, color, THICKNESS, true)
	draw_circle(p, CENTER_DOT, color)
