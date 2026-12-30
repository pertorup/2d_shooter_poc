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

## Con joystick va más lejos: es la única referencia del ángulo, y cuanto más lejos, más fino
## se lee.
const PAD_DISTANCE: float = 170.0

const RADIUS: float = 7.0
const THICKNESS: float = 2.0
const CENTER_DOT: float = 1.5

@export var color: Color = Color(1, 1, 1, 0.9)
@export var shadow: Color = Color(0, 0, 0, 0.5)

## Cuántos píxeles se abre el anillo por cada grado de cono del arma.
##
## [b]La mira tiene que mostrar el cono o el bloom no se puede administrar.[/b] Un
## sistema de dispersión que no se ve se siente como que el juego falla tiros por
## su cuenta; mostrándolo, cerrar el cono antes de tirar pasa a ser una decisión
## del jugador. No es una medida exacta —el cono es angular y esto son píxeles de
## pantalla— pero sí es monótona, que es lo que hace falta para leerla de reojo.
@export var degrees_to_pixels: float = 2.6

## Cuánto se abre el anillo mientras se recarga, en píxeles, y cuánto se apaga.
##
## [b]Es la única señal honesta de que el arma no está lista.[/b] El contador de
## balas ya dice cuántas hay y el personaje ya baja el arma, pero las dos cosas
## están afuera del punto donde el jugador tiene los ojos: en un tiroteo se mira la
## mira. Abrirla es además la forma correcta de decirlo, porque es el mismo lenguaje
## que ya usa para el cono — anillo grande, tiro que no es confiable.
const RELOAD_OPEN: float = 10.0
const RELOAD_FADE: float = 0.45

## Con cuánta rapidez se abre y se cierra, en unidades por segundo. Abre más rápido
## de lo que cierra, igual que la pose del rig y por el mismo motivo: bajar el arma
## es una decisión y volver a la mira es un acomodarse. Con los dos iguales, la mira
## se cerraba antes de que el personaje terminara de levantar el arma y quedaba
## diciendo que estaba listo cuando todavía no.
const RELOAD_ATTACK: float = 14.0
const RELOAD_RELEASE: float = 6.0

## Cuánto pesa la apertura por recarga ahora mismo, en [0, 1].
##
## Se integra por cuadro en vez de leerse del estado directo porque el estado es un
## booleano: sin suavizar, la mira pega un salto de 10 px al empezar y otro al
## terminar, y eso se lee como un parpadeo y no como el arma volviendo a la mira.
var _reload_open: float = 0.0

## Personaje propio, buscado una vez y recordado. El nodo aparece cuando el
## servidor lo spawnea, que es después de que esta mira ya existe.
var _player: Player = null


func _ready() -> void:
	# Ocupa toda la pantalla, así que tiene que dejar pasar el mouse: si lo
	# filtrara, taparía los botones del menú.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(delta: float) -> void:
	var player := _local_player()
	var reloading := player != null and player.weapon.reload_active()
	_reload_open = move_toward(
		_reload_open,
		1.0 if reloading else 0.0,
		delta * (RELOAD_ATTACK if reloading else RELOAD_RELEASE)
	)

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
	return (
		not Controls.pad_in_use
		and Controls.aim_device == Controls.DEVICE_MOUSE
		and Tuning.aim_mouse_free > 0.5
	)


func _draw() -> void:
	var player := _local_player()
	var p := get_local_mouse_position()

	if not _follows_pointer():
		if player == null:
			return

		# Se cuelga del dibujo y no del cuerpo simulado: Visuals es lo que absorbe las
		# correcciones de red, y la mira tiene que acompañar lo que el jugador ve.
		var origin: Node2D = player.get_node_or_null("Visuals")
		var from: Vector2 = origin.global_position if origin != null else player.global_position

		var target := from + player.input.aim * (PAD_DISTANCE if Controls.pad_in_use else DISTANCE)
		p = get_viewport().get_canvas_transform() * target - global_position

	# El anillo se abre con el cono del arma: dispersión propia + bloom acumulado +
	# lo que suma estar corriendo. Con el lanzacohetes queda clavado en el radio
	# mínimo, que es exactamente lo que informa —ese tiro sale donde se apunta.
	var radius := RADIUS
	if player != null:
		radius += player.weapon.cone_degrees() * degrees_to_pixels

	# Recargando se abre y se apaga. Se suma al cono en vez de reemplazarlo porque
	# las dos cosas son verdad a la vez: el arma tiene el cono que tiene y además no
	# está lista.
	radius += RELOAD_OPEN * _reload_open
	var fade := 1.0 - RELOAD_FADE * _reload_open
	var ring := Color(color, color.a * fade)

	# El contorno oscuro es lo que la hace visible tanto sobre el fondo como
	# sobre una plataforma clara.
	draw_arc(p, radius, 0.0, TAU, 32, Color(shadow, shadow.a * fade), THICKNESS + 2.0, true)
	draw_arc(p, radius, 0.0, TAU, 32, ring, THICKNESS, true)
	draw_circle(p, CENTER_DOT, ring)
