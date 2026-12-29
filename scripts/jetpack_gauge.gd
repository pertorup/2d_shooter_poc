extends Control
## Barra de combustible del jetpack.
##
## Se dibuja en vez de escribirse con caracteres: una barra de texto se lee
## contando `=`, y esto hay que mirarlo de reojo en pleno vuelo mientras se
## dispara. La forma y el color tienen que decir cuánto queda sin que haya que
## leer nada.
##
## Solo aparece si el jugador tiene jetpack. Un medidor permanente en cero sería
## ruido: lo que informa es que aparezca.

## El color va del verde al rojo pasando por el amarillo, en degradé continuo con
## el nivel del tanque. Dos tramos y no uno: interpolando verde a rojo directo,
## el medio da un marrón sucio que no se lee como advertencia.
const FULL: Color = Color(0.36, 0.85, 0.44)
const HALF: Color = Color(1.0, 0.82, 0.25)
const EMPTY: Color = Color(0.92, 0.24, 0.20)

const TRACK: Color = Color(0.10, 0.11, 0.14, 0.72)
const BORDER: Color = Color(0.0, 0.0, 0.0, 0.55)
const FONT := preload("res://resources/fuentes/refineria.ttf")
const LABEL: Color = Color(1.0, 1.0, 1.0, 0.85)

## Cuando queda poco, la barra late. Es lo que hace que se note sin mirarla —el
## ojo agarra el movimiento en la periferia, no el color.
const WARN_LEVEL: float = 0.25
const PULSE_SPEED: float = 7.0

var _player: Player = null
var _age: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()


func _process(delta: float) -> void:
	_age += delta

	var player := _local_player()
	if player == null or not player.has_jetpack:
		hide()
		return

	show()
	queue_redraw()


## Color del tanque en [param level]. Verde lleno, amarillo a la mitad, rojo en
## reserva, y todo lo intermedio interpolado.
static func fuel_color(level: float) -> Color:
	var t := clampf(level, 0.0, 1.0)
	if t >= 0.5:
		return HALF.lerp(FULL, (t - 0.5) * 2.0)

	return EMPTY.lerp(HALF, t * 2.0)


func _draw() -> void:
	var player := _local_player()
	if player == null:
		return

	var level: float = player.jetpack_level()
	var box := Rect2(Vector2.ZERO, size)

	# Fondo y contorno: sin ellos la barra vacía desaparece contra el mapa oscuro
	# y no se distingue "sin combustible" de "sin jetpack".
	draw_rect(box, TRACK)
	draw_rect(box, BORDER, false, 2.0)

	var fill := box.grow(-3.0)
	fill.size.x *= clampf(level, 0.0, 1.0)

	var tint := fuel_color(level)
	if level <= WARN_LEVEL and level > 0.0:
		# Latido entre el color y una versión apagada, nunca hasta invisible: una
		# barra que parpadea a nada se lee como un error de dibujo.
		var pulse := 0.72 + 0.28 * sin(_age * PULSE_SPEED)
		tint = tint.darkened(1.0 - pulse)

	if fill.size.x > 0.0:
		draw_rect(fill, tint)

	var font := FONT
	var text := "JETPACK  %d%%" % roundi(level * 100.0)
	draw_string(
		font, Vector2(box.position.x + 8.0, box.position.y + size.y * 0.5 + 7.0),
		text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, LABEL
	)


## El personaje propio, o null si todavía no hay. Se re-busca cada vez que se
## perdió: al morir se reusa el mismo nodo, pero al reconectar es otro.
func _local_player() -> Player:
	if _player != null and is_instance_valid(_player) and not _player.is_queued_for_deletion():
		return _player

	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null:
		return null

	_player = players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return _player
