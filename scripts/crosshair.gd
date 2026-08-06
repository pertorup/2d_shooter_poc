extends Control
## Mira del jugador local.
##
## Es puramente visual y local: no se replica, no entra en la simulación y no
## afecta al disparo. Se dibuja de dos formas distintas, según cómo se apunte:
##
##   [b]en el puntero[/b]  apuntando libremente con el mouse. El cursor **es** la
##                         mira, así que la mira va donde está el cursor y el
##                         cursor del sistema se esconde.
##   [b]en órbita[/b]      apuntando por barrido, con teclas o con el mouse. No hay
##                         ningún punto elegido por el jugador —solo una dirección—
##                         así que se dibuja a una distancia fija del personaje
##                         sobre esa dirección.
##
## Va en espacio de pantalla y no como nodo del mundo a propósito: con la cámara
## suavizada, un nodo colgado del personaje quedaría rezagado un cuadro respecto
## de la transform de la cámara.

## A qué distancia del personaje se dibuja, en píxeles de mundo.
const DISTANCE: float = 96.0

const RADIUS: float = 7.0
const THICKNESS: float = 2.0
const CENTER_DOT: float = 1.5

@export var color: Color = Color(1, 1, 1, 0.9)
@export var shadow: Color = Color(0, 0, 0, 0.5)

## Personaje propio, buscado una vez y recordado. El nodo aparece cuando el
## servidor lo spawnea, que es después de que esta mira ya existe.
var _player: Player = null


func _ready() -> void:
	# Ocupa toda la pantalla, así que tiene que dejar pasar el mouse: si lo
	# filtrara, taparía los botones del menú.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(_delta: float) -> void:
	queue_redraw()


## El personaje propio, o null si todavía no hay. Se re-busca cada vez que se
## perdió: al morir se respawnea el mismo nodo, pero al reconectar es otro.
func _local_player() -> Player:
	if _player != null and is_instance_valid(_player) and not _player.is_queued_for_deletion():
		return _player

	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null:
		return null

	_player = players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return _player


## Si la mira es el cursor. Se pregunta por cuadro porque se puede cambiar en vivo
## desde el panel.
func _follows_pointer() -> bool:
	return Controls.aim_device == Controls.DEVICE_MOUSE and Tuning.aim_mouse_free > 0.5


func _draw() -> void:
	var p := get_local_mouse_position()

	if not _follows_pointer():
		var player := _local_player()
		if player == null:
			return

		# Se cuelga del dibujo y no del cuerpo simulado: Visuals es lo que absorbe las
		# correcciones de red, y la mira tiene que acompañar lo que el jugador ve.
		var origin: Node2D = player.get_node_or_null("Visuals")
		var from: Vector2 = origin.global_position if origin != null else player.global_position

		var target := from + player.input.aim * DISTANCE
		p = get_viewport().get_canvas_transform() * target - global_position

	# El contorno oscuro es lo que la hace visible tanto sobre el fondo como
	# sobre una plataforma clara.
	draw_arc(p, RADIUS, 0.0, TAU, 32, shadow, THICKNESS + 2.0, true)
	draw_arc(p, RADIUS, 0.0, TAU, 32, color, THICKNESS, true)
	draw_circle(p, CENTER_DOT, color)
