extends Node2D
class_name Bullet
## Proyectil. Cada peer lo dibuja viajando, pero solo el servidor decide a quién
## le pega, y lo hace contra el mundo tal como lo veía el tirador.
##
## El escenario es estático y se consulta con un raycast normal. Los jugadores,
## en cambio, se testean a mano contra su caja de colisión en el tick
## compensado: es la única forma de resolver el impacto contra dónde estaban
## entonces y no dónde están ahora.

## Velocidad, daño y alcance son del arma que la disparó, no globales: es lo que
## hace que cambiar de arma cambie el juego. El arma las copia acá al crearla,
## así la bala sigue valiendo lo mismo aunque el tirador cambie de arma en pleno
## vuelo.
var speed: float = 900.0
var damage: int = 20
var max_range: float = 900.0

## Red de seguridad por si algo dejara la bala quieta: sin esto no se liberaría
## nunca, porque la distancia recorrida dejaría de crecer.
const LIFETIME_TICKS: int = 120

## Capa de física del escenario. Los jugadores viven en otra capa justamente
## para poder excluirlos de este raycast.
const WORLD_LAYER: int = 1

## Nodo que disparó. Solo lo usa el servidor: para no pegarle al tirador y para
## saber a quién acreditarle el daño.
var shooter: Node2D = null

## Tick del mundo contra el que se resuelven los impactos. Para las balas de un
## cliente arranca en el pasado (lo que ese cliente tenía en pantalla al
## disparar) y avanza un tick por cada tick simulado hasta alcanzar el presente.
var compensation_tick: int = 0

const Smoothing := preload("res://scripts/correction_smoothing.gd")

var _age_ticks: int = 0

## Desfasaje con el que se **dibuja** la bala, sin tocar dónde está.
##
## El personaje que dispara no se dibuja en su posición simulada: se dibuja
## corrido por el disimulo de correcciones (ver correction_smoothing.gd). La
## bala, en cambio, nace en la posición simulada, porque es la que vale para
## resolver impactos. Sin esto las dos cosas no coinciden y la bala aparece
## despegada del caño — hasta 300 px cuando hay una corrección grande, que es lo
## que se ve como "las balas salen de cualquier lado".
##
## Se arranca con el mismo desfasaje que tiene el tirador y se decae igual, así
## la bala sale exactamente del caño dibujado y converge a su trayectoria real
## en los mismos ~200 ms que el personaje. La simulación nunca se entera: esto
## solo mueve el nodo hijo que se ve.
var visual_offset: Vector2 = Vector2.ZERO

@onready var _visual: ColorRect = $Visual

## Distancia recorrida, para cortar la bala por alcance y no solo por tiempo.
var _traveled: float = 0.0


func _ready() -> void:
	# Sin interpolar, la bala salta 15 px por tick y a 900 px/s eso se ve como un
	# parpadeo entrecortado, porque los ticks de red no caen alineados con los
	# frames de la pantalla.
	var interpolator: TickInterpolator = $TickInterpolator
	interpolator.root = self
	interpolator.properties = [":position"]
	interpolator.process_settings()

	NetworkTime.on_tick.connect(simulate_tick)

	# El offset se aplica en coordenadas globales, así que hay que sacarle la
	# rotación de la bala: el nodo Visual cuelga de una bala que está girada
	# hacia donde viaja.
	_visual_origin = _visual.position
	_apply_visual_offset()


func _process(delta: float) -> void:
	if visual_offset.is_zero_approx():
		return

	visual_offset = Smoothing.decay(visual_offset, delta)
	_apply_visual_offset()


func _apply_visual_offset() -> void:
	if _visual == null:
		return

	_visual.position = _visual_origin + visual_offset.rotated(-global_rotation)


## Dónde tiene que quedar el dibujo cuando no hay desfasaje. Se lee de la escena
## en vez de escribirlo acá para no duplicar el encuadre del rectángulo.
##
## El rectángulo está anclado **por la punta**: va de -16 a 0 en X, así que su
## borde delantero cae justo en la posición de la bala. Centrado —como estaba—
## la mitad del dibujo quedaba siempre 8 px por delante, y al morir contra una
## pared esos 8 px se veían del otro lado. Sumados al RTT que tardaba el despawn,
## eran los "atraviesa un poco".
##
## Además queda mejor: un trazador que arrastra atrás se lee como velocidad, uno
## centrado se lee como un objeto flotando.
var _visual_origin: Vector2 = Vector2.ZERO


## Avanza un tick de simulación. Se llama por señal en el tick normal, y a mano
## desde el arma para recuperar los ticks perdidos por latencia.
func simulate_tick(delta: float, _tick: int) -> void:
	# La dirección es el eje X propio, así que alcanza con sincronizar la
	# transform para que todos los peers la manden al mismo lado.
	var from := global_position
	var to := from + global_transform.x * speed * delta

	if _resolve_hit(from, to):
		return

	global_position = to
	compensation_tick += 1

	# Todos los peers simulan la bala igual, así que acumulan la misma distancia
	# y la descartan en el mismo tick: no hace falta avisar por red.
	_traveled += from.distance_to(to)
	_fade_out()

	_age_ticks += 1
	if _traveled >= max_range:
		_note_death("alcance")
		queue_free()
	elif _age_ticks >= LIFETIME_TICKS:
		_note_death("vejez")
		queue_free()


## Fracción del alcance a partir de la cual la bala empieza a apagarse.
const FADE_FROM: float = 0.75


## La mayoría de las balas mueren por alcance, no por chocar contra algo. Sin
## esto se apagan de un cuadro al otro en pleno aire y parece un error del
## juego; apagándose gradualmente se lee como que el tiro se quedó sin fuerza,
## que es lo que efectivamente pasó.
func _fade_out() -> void:
	if _visual == null or max_range <= 0.0:
		return

	var spent := _traveled / max_range
	if spent < FADE_FROM:
		return

	_visual.modulate.a = clampf(1.0 - (spent - FADE_FROM) / (1.0 - FADE_FROM), 0.0, 1.0)


## Contabiliza cómo terminan las balas (flag --diag). Sirve para distinguir una
## bala que se agotó por alcance de una que desapareció por otra cosa, que a ojo
## se ven igual.
static var _deaths: Dictionary = {}
static var _last_report_tick: int = 0


func _note_death(cause: String) -> void:
	if not OS.get_cmdline_user_args().has("--diag") or not multiplayer.is_server():
		return

	_deaths[cause] = _deaths.get(cause, 0) + 1

	if NetworkTime.tick - _last_report_tick < 600:
		return

	_last_report_tick = NetworkTime.tick
	var parts := PackedStringArray()
	for key in _deaths:
		parts.append("%s=%d" % [key, _deaths[key]])
	print("[balas] ", " ".join(parts))


## Devuelve true si la bala terminó su recorrido en este tramo.
##
## [b]El escenario lo resuelve cada peer por su cuenta; a los jugadores, solo el
## servidor.[/b] La diferencia no es de confianza sino de qué información hace
## falta: el escenario es estático e idéntico en todas las máquinas, así que
## todos llegan a la misma conclusión sin consultar a nadie —el mismo argumento
## por el que el alcance máximo tampoco se avisa por red—. Dónde estaba un
## jugador en el tick del disparo, en cambio, solo lo sabe el servidor.
##
## Antes esto era `if multiplayer.is_server() and _resolve_hit(...)`, o sea que
## la bala del cliente **seguía volando hasta que llegaba el RPC de despawn**: un
## RTT entero. A 50 ms y 900-1500 px/s son 45 a 75 px de bala metida adentro de
## la plataforma antes de desaparecer, que es lo que se veía como que atraviesa.
func _resolve_hit(from: Vector2, to: Vector2) -> bool:
	var world_hit := _cast_world(from, to)

	# Si hay pared, ningún jugador más lejos que ella puede recibir el tiro.
	var reach := 1.0
	if not world_hit.is_empty():
		var span := from.distance_to(to)
		reach = from.distance_to(world_hit["position"]) / span if span > 0.0 else 0.0

	if multiplayer.is_server():
		var hit := _first_player_hit(from, to, reach)
		if not hit.is_empty():
			var headshot: bool = hit["headshot"]
			var dealt := damage
			if headshot:
				dealt = roundi(damage * Tuning.headshot_multiplier)

			hit["player"].take_damage(dealt, shooter, headshot)
			_note_death("headshot" if headshot else "impacto")
			_despawn_everywhere()
			return true

	if not world_hit.is_empty():
		# Morir **en** la superficie y no donde arrancó el tramo: sin esto el
		# último cuadro dibuja la bala hasta 15 px antes de la pared y se lee como
		# que el tiro se quedó corto.
		global_position = world_hit["position"]

		if multiplayer.is_server():
			_note_death("pared")
			# El aviso se manda igual aunque los clientes ya la hayan descartado
			# solos: es idempotente, y cubre el caso de una bala cuyo origen
			# difiera lo suficiente como para no haber chocado del mismo lado.
			_despawn_everywhere()
		else:
			queue_free()

		return true

	return false


func _cast_world(from: Vector2, to: Vector2) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.collision_mask = WORLD_LAYER

	# Sin esto, un rayo que **arranca adentro** de la geometría no reporta nada:
	# intersect_ray solo ve superficies que entran, y desde adentro no entra a
	# ninguna. La bala salía por el otro lado como si la pared no existiera.
	#
	# Pasaba disparando hacia abajo parado sobre una plataforma: el caño mide 34
	# px y el cuerpo 24 de centro a pies, así que la bala nacía 10 px por debajo
	# de la superficie — adentro de una plataforma de 24 px de espesor.
	query.hit_from_inside = true

	return get_world_2d().direct_space_state.intersect_ray(query)


## Jugador más cercano cuyo hitbox rebobinado cruza el tramo, sin pasarse de
## [param reach] (la fracción del tramo donde está la pared, si hay).
##
## Devuelve `{player, headshot}` o un diccionario vacío si no le pega a nadie.
##
## La cabeza se prueba aparte y no compite por cercanía: está contenida dentro
## del cuerpo, así que entrar al cuerpo siempre pasa antes o al mismo tiempo. Lo
## que interesa es si el segmento **atraviesa** la cabeza en algún punto, no si
## la toca primero.
func _first_player_hit(from: Vector2, to: Vector2, reach: float) -> Dictionary:
	var result := {}
	var closest_entry := reach

	for node in get_tree().current_scene.get_node("Players").get_children():
		var player := node as Player
		if player == null or player == shooter:
			continue

		var entry := _segment_rect_entry(from, to, player.hitbox_at_tick(compensation_tick))
		if entry < 0.0 or entry > closest_entry:
			continue

		closest_entry = entry
		var head := _segment_rect_entry(from, to, player.head_hitbox_at_tick(compensation_tick))
		result = {"player": player, "headshot": head >= 0.0 and head <= reach}

	return result


## Recorte de segmento contra rectángulo (Liang-Barsky). Devuelve en qué
## fracción del segmento entra al rectángulo, o -1 si no lo toca.
static func _segment_rect_entry(from: Vector2, to: Vector2, rect: Rect2) -> float:
	var delta := to - from
	var t_enter := 0.0
	var t_exit := 1.0

	for axis in 2:
		var origin: float = from[axis]
		var step: float = delta[axis]
		var low: float = rect.position[axis]
		var high: float = rect.end[axis]

		if is_zero_approx(step):
			# Paralelo a este eje: o está dentro de la franja, o no cruza nunca.
			if origin < low or origin > high:
				return -1.0
			continue

		var t_low := (low - origin) / step
		var t_high := (high - origin) / step
		if t_low > t_high:
			var swap := t_low
			t_low = t_high
			t_high = swap

		t_enter = maxf(t_enter, t_low)
		t_exit = minf(t_exit, t_high)
		if t_enter > t_exit:
			return -1.0

	return t_enter


## El aviso va por el contenedor y no por la bala: en el peer que recibe, esa
## bala puede haber expirado ya, y un RPC a un nodo que no existe es un error.
func _despawn_everywhere() -> void:
	get_tree().current_scene.despawn_projectile.rpc(name)
