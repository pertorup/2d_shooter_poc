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

## Explosión al impactar. Radio 0 es un proyectil normal, que son casi todos.
##
## Vienen del arma por el mismo motivo que el daño: si el tirador cambia de arma
## mientras el cohete vuela, el cohete tiene que explotar como el cohete que era.
var explosion_radius: float = 0.0
var explosion_damage: int = 0

## Con cuántos perdigones salió este disparo. Solo decide qué muerte se ve.
var pellets: int = 1

## Un golpe de arma de mano: en vez de volar, pega una vez en un arco y se termina.
##
## [b]Viaja como un disparo a propósito.[/b] Así hereda la predicción, la validación del
## servidor y la compensación de lag sin una segunda versión de las tres. Rango 0 es un
## proyectil normal.
var melee_range: float = 0.0
var melee_arc: float = 0.0

## Una llamarada: atraviesa a la gente, se abre al avanzar y prende lo que toca. Es cuánto
## mide al final de su alcance; en 0 es un proyectil normal. Viaja como un disparo por lo
## mismo que un golpe.
var flame_radius: float = 0.0

## Del cuerpo a la boca del caño.
var barrel: float = 0.0

## A quiénes y a qué tachos ya quemó esta llamarada: una sola vez a cada uno.
var _burned: Array = []

const Blast := preload("res://scripts/blast.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")

## Techo de vida, en ticks. Red de seguridad por si algo dejara la bala quieta:
## sin esto no se liberaría nunca, porque la distancia recorrida dejaría de
## crecer y el corte por alcance no llegaría jamás.
##
## [b]Sale de la velocidad y el alcance del arma, no es una constante.[/b] Ver
## `Weapons.lifetime_ticks`: con un número fijo, un proyectil lento moría de
## viejo **antes** de agotar su alcance, y morir de viejo no explota ni hace
## daño. Es lo que se veía como que el cohete desaparecía en el aire.
var lifetime_ticks: int = Weapons.STUCK_LIFETIME_TICKS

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


## Por delante de todo lo que hay suelto en el mapa (cofres, tachos, armas del piso) y por
## detrás del arma y el brazo del que tira: a igual número gana el que está después en el árbol.
const DRAW_Z: int = 5


func _ready() -> void:
	z_index = DRAW_Z
	# Sin interpolar, la bala salta 15 px por tick y a 900 px/s eso se ve como un
	# parpadeo entrecortado, porque los ticks de red no caen alineados con los
	# frames de la pantalla.
	var interpolator: TickInterpolator = $TickInterpolator
	interpolator.root = self
	interpolator.properties = [":position"]
	interpolator.process_settings()

	# El arma ya escribió velocidad y alcance antes de meter la bala al árbol, así
	# que acá el techo ya se puede calcular. Sale de esos dos y no de un número
	# fijo: ver la declaración de lifetime_ticks.
	lifetime_ticks = Weapons.lifetime_ticks(speed, max_range, NetworkTime.ticktime)

	NetworkTime.on_tick.connect(simulate_tick)
	if melee_range > 0.0:
		_visual.hide()
	if flame_radius > 0.0:
		# Lo que se ve es el chorro entero: fuego/chorro.gd.
		_visual.hide()
		return

	# El offset se aplica en coordenadas globales, así que hay que sacarle la
	# rotación de la bala: el nodo Visual cuelga de una bala que está girada
	# hacia donde viaja.
	_dress()
	_visual_origin = _visual.position
	_apply_visual_offset()


const Chispas := preload("res://scripts/efectos/chispas.gd")
const TRACER := "res://resources/arte/efectos/bala.gdshader"

static var _tracer: ShaderMaterial = null


## Le pone al proyectil su dibujo: trazador, o fuego y humo si es un cohete.
func _dress() -> void:
	if not Presentation.enabled():
		return

	if _tracer == null:
		_tracer = ShaderMaterial.new()
		_tracer.shader = load(TRACER)
	_visual.material = _tracer
	_visual.color = Color.WHITE
	if explosion_radius <= 0.0:
		return

	_visual.position = Vector2(-44, -6)
	_visual.size = Vector2(34, 12)
	var body := ColorRect.new()
	body.color = Color(0.62, 0.68, 0.52)
	body.position = Vector2(32, 3)
	body.size = Vector2(10, 6)
	_visual.add_child(body)
	var tip := ColorRect.new()
	tip.color = Color(0.95, 0.5, 0.2)
	tip.position = Vector2(42, 4)
	tip.size = Vector2(4, 4)
	_visual.add_child(tip)

	var smoke := CPUParticles2D.new()
	smoke.position = Vector2(-20, 6)
	smoke.amount = 22
	smoke.lifetime = 0.5
	smoke.local_coords = false
	smoke.spread = 180.0
	smoke.gravity = Vector2(0, -40)
	smoke.initial_velocity_min = 4.0
	smoke.initial_velocity_max = 22.0
	smoke.scale_amount_min = 4.0
	smoke.scale_amount_max = 8.0
	smoke.color = Color(0.5, 0.5, 0.52, 0.4)
	_visual.add_child(smoke)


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
	# Un proyectil que ya estalló o que ya está de salida no simula más. `queue_free`
	# libera al final del frame, así que la señal del tick todavía puede llegarle:
	# sin este corte seguiría avanzando y resolviendo impactos después de muerto.
	if _exploded or is_queued_for_deletion():
		return

	# El que tiró puede haberse ido con esto en el aire.
	if not is_instance_valid(shooter):
		shooter = null

	if melee_range > 0.0:
		_simulate_strike()
		return
	if flame_radius > 0.0:
		_simulate_flame(delta)
		return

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
		# Un proyectil explosivo estalla al quedarse sin alcance en vez de
		# apagarse solo. Desaparecer en silencio a mitad de vuelo se lee como un
		# error del juego, no como que el tiro se quedó corto — y con un cohete,
		# que es lento y se ve venir, todavía más.
		_note_death("alcance")
		if multiplayer.is_server():
			explode(global_position, {})
		queue_free()
	elif _age_ticks >= lifetime_ticks:
		_note_death("vejez")
		queue_free()


## Cuánto mide una llamarada al salir del caño.
const FLAME_MOUTH: float = 7.0


## El radio cuando ya recorrió [param spent] de su alcance, de 0 a 1. Lo usa también el
## dibujo: lo que se ve es lo que quema.
static func flame_size(spent: float, widest: float) -> float:
	return lerpf(FLAME_MOUTH, widest, clampf(spent, 0.0, 1.0))


## La pared la resuelve cada máquina, como con una bala. A quién quema y qué prende, el
## servidor.
func _simulate_flame(delta: float) -> void:
	var aim := global_transform.x
	var from := global_position
	var to := from + aim * speed * delta
	var wall := _cast_world(from, to)
	if not wall.is_empty():
		to = wall["position"]

	if multiplayer.is_server():
		# La primera arranca en el cuerpo: si no, al que está pegado no lo toca.
		_scald(from - aim * barrel if _age_ticks == 0 else from, to)
		if not wall.is_empty():
			get_tree().current_scene.fuego.scorch(to, wall["normal"], shooter)

	global_position = to
	compensation_tick += 1
	_traveled += from.distance_to(to)
	_age_ticks += 1
	if not wall.is_empty() or _traveled >= max_range or _age_ticks >= lifetime_ticks:
		queue_free()


func _scald(from: Vector2, to: Vector2) -> void:
	var size := flame_size(_traveled / max_range, flame_radius)
	var game := get_tree().current_scene
	for node in game.get_node("Players").get_children():
		var player := node as Player
		if (
			player == null or player == shooter or player.dead
			or player.is_queued_for_deletion() or _burned.has(player)
		):
			continue
		if not _flame_reaches(from, to, player.hitbox_at_tick(compensation_tick), size):
			continue
		_burned.append(player)
		player.take_damage(damage, shooter, false, {"kind": Muerte.FUEGO, "direction": global_transform.x})
		if shooter != null:
			game.fuego.touch(player, shooter.name.to_int(), false)

	for i: int in game.tachos.all().size():
		var tacho: Node2D = game.tachos.all()[i]
		if tacho.whole and not _burned.has(tacho) and _flame_reaches(from, to, tacho.rect(), size):
			_burned.append(tacho)
			game.tachos.damage(i, damage, shooter)


## Si la llama llega a [param rect] sin una pared en el medio. Es ancha: sin mirar eso
## quemaría a través de un piso al que pasa rozando.
func _flame_reaches(from: Vector2, to: Vector2, rect: Rect2, size: float) -> bool:
	var entry := _segment_rect_entry(from, to, rect.grow(size))
	if entry < 0.0:
		return false
	var near := from.lerp(to, entry)
	return _cast_world(near, near.clamp(rect.position, rect.end)).is_empty()


## Ticks que un golpe ya dado sigue existiendo, sin verse ni hacer nada. netfox busca el
## proyectil del que predijo cuando contesta el servidor, y avisa si ya no está.
const STRIKE_LINGER_TICKS: int = 60

## A esta distancia el arco no importa: están encimados.
const POINT_BLANK: float = 14.0


func _simulate_strike() -> void:
	_age_ticks += 1
	if _age_ticks > 1:
		if _age_ticks > STRIKE_LINGER_TICKS or multiplayer.is_server():
			queue_free()
		return

	var aim := global_transform.x
	if Presentation.enabled():
		var wall := _cast_world(global_position, global_position + aim * melee_range)
		if not wall.is_empty() and wall.get("normal", Vector2.ZERO) != Vector2.ZERO:
			var at := global_position
			global_position = wall["position"]
			_play_impact(wall)
			global_position = at

	if multiplayer.is_server():
		_strike(aim)


## A quién alcanza el golpe, contra el mundo que veía el que pegó. Puede ser a varios.
func _strike(aim: Vector2) -> void:
	for node in get_tree().current_scene.get_node("Players").get_children():
		var player := node as Player
		if player == null or player == shooter or player.dead or player.is_queued_for_deletion():
			continue

		var rect := player.hitbox_at_tick(compensation_tick)
		var touched := strike_point(global_position, aim, melee_range, melee_arc, rect)
		if touched == Vector2.INF or not _cast_world(global_position, touched).is_empty():
			continue

		player.take_damage(damage, shooter, false, {
			"kind": Muerte.CORTE,
			"offset": touched - player.position_at_tick(compensation_tick),
			"direction": aim,
		})

	var tachos: Node = get_tree().current_scene.get("tachos")
	if tachos == null:
		return
	for i: int in tachos.all().size():
		var touched := strike_point(global_position, aim, melee_range, melee_arc, tachos.all()[i].rect())
		if touched != Vector2.INF and _cast_world(global_position, touched).is_empty():
			tachos.damage(i, damage, shooter)


## El punto de [param rect] donde pega un golpe dado desde [param from], o INF si no llega.
static func strike_point(from: Vector2, aim: Vector2, reach: float, arc: float, rect: Rect2) -> Vector2:
	var nearest := from.clamp(rect.position, rect.end)
	var distance := from.distance_to(nearest)
	if distance > reach:
		return Vector2.INF
	if distance <= POINT_BLANK:
		return nearest

	# Contra lo más cercano y contra el centro: apuntándole al pecho a alguien parado al
	# lado y más arriba, uno de los dos puede caer afuera del arco.
	for point: Vector2 in [nearest, rect.get_center()]:
		if absf(aim.angle_to(point - from)) <= arc * 0.5:
			return nearest

	return Vector2.INF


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

	# Un tacho frena la bala igual que una pared, y en todas las máquinas.
	var tachos: Node = get_tree().current_scene.get("tachos")
	var struck: Dictionary = tachos.first_hit(from, to, reach) if tachos != null else {}
	if not struck.is_empty():
		reach = struck["at"]

	if multiplayer.is_server():
		var hit := _first_player_hit(from, to, reach)
		if not hit.is_empty():
			_note_death("headshot" if hit["headshot"] else "impacto")
			explode(global_position, hit)
			_despawn_everywhere()
			return true

	if not struck.is_empty():
		world_hit = {
			"position": from.lerp(to, struck["at"]), "normal": to.direction_to(from),
			"collider": tachos.all()[struck["index"]],
		}

	if not world_hit.is_empty():
		# Morir **en** la superficie y no donde arrancó el tramo: sin esto el
		# último cuadro dibuja la bala hasta 15 px antes de la pared y se lee como
		# que el tiro se quedó corto.
		global_position = world_hit["position"]

		_play_impact(world_hit)

		if multiplayer.is_server():
			_note_death("pared")
			if not struck.is_empty():
				tachos.damage(struck["index"], damage, shooter)
			# Apenas afuera: justo sobre la superficie no se sabe de qué lado de la pared
			# estalla, y de eso depende a quién tapa.
			explode(global_position + world_hit["normal"] * 2.0, {})
			# El aviso se manda igual aunque los clientes ya la hayan descartado
			# solos: es idempotente, y cubre el caso de una bala cuyo origen
			# difiera lo suficiente como para no haber chocado del mismo lado.
			_despawn_everywhere()
		else:
			queue_free()

		return true

	return false


const AUDIO := preload("res://scripts/weapon_audio.gd")


## El golpe contra el escenario, con el sonido del material que se golpeó.
##
## [b]Suena en todas las máquinas y sin que viaje nada.[/b] El impacto contra el
## escenario lo resuelve cada peer por su cuenta —es la razón por la que la bala
## muere en la pared sin esperar el RPC del servidor— así que el sonido sale del
## mismo hecho local. Un servidor dedicado no suena porque el banco se cierra en la
## puerta (ver `WeaponAudio._audible`), no porque acá haya un `if`.
##
## [b]Un proyectil explosivo no suena a material.[/b] Una explosión no consulta de
## qué está hecha la pared, y encima taparía el impacto: el lanzacohetes suena a lo
## suyo desde `explosion.gd`, pegue donde pegue.
##
## [b]Contra el cuerpo de un jugador no suena nada, y es por construcción.[/b] Este
## camino es el del choque con el escenario; el impacto en un jugador se resuelve en
## `_first_player_hit`, que sale por otra rama y no pasa por acá. No hay un `if` que
## lo excluya porque no hace falta: son dos caminos distintos.
func _play_impact(world_hit: Dictionary) -> void:
	# La pregunta por el material se hace **después** de descartar el proceso que no
	# suena. Es baratísima, pero corre por cada bala que muere de las seis armas de
	# la partida, y en un servidor dedicado el resultado se tira: la instancia donde
	# esto corre es una micro burstable a la que el hipervisor le saca tres cuartos
	# de la CPU bajo carga (ver el regulador de ritmo en game.gd).
	if explosion_radius > 0.0 or not Presentation.enabled():
		return

	var material := Surface.of(world_hit.get("collider"))
	Chispas.impact(get_parent(), global_position, world_hit.get("normal", Vector2.UP), material)
	AUDIO.play(
		get_parent(), global_position, AUDIO.IMPACT, material,
		{}, Surface.volume_db(material)
	)
	_play_ricochet(material)


## Qué materiales devuelven la bala silbando, y cada cuánto.
##
## Solo la chapa: el silbido es lo que la distingue del concreto de lejos. Y solo a
## veces, porque un rebote en cada bala deja de ser un accidente y pasa a ser ruido.
const RICOCHET_CHANCE: Dictionary = {"metal": 0.25}

## Cuánto tiene que pasar entre dos rebotes, en milisegundos. Los perdigones de la
## escopeta llegan todos juntos, y sin esto silban dos o tres a la vez.
const RICOCHET_COOLDOWN_MSEC: int = 250

static var _last_ricochet_msec: int = -RICOCHET_COOLDOWN_MSEC


func _play_ricochet(material: String) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_ricochet_msec < RICOCHET_COOLDOWN_MSEC:
		return

	if randf() >= float(RICOCHET_CHANCE.get(material, 0.0)):
		return

	_last_ricochet_msec = now
	AUDIO.play(get_parent(), global_position, AUDIO.IMPACT, material + "_rebote")


## Si este proyectil ya repartió su daño. Ver [method explode].
var _exploded: bool = false


## Cierre del proyectil: reparte el daño del impacto y, si es explosivo, la onda.
##
## [b]Corre una sola vez y esa garantía es de acá, no de quien llama.[/b] Hay tres
## caminos que terminan un proyectil —le pegó a alguien, chocó el escenario, se
## quedó sin alcance— y encima el arma lo adelanta a mano varios ticks al compensar
## latencia mientras la señal del tick de red también le llega. Alcanza con que dos
## de esos caminos se cruzen en el mismo frame para que un cohete haga su daño de
## área dos veces, que con 70 de explosión es la diferencia entre herir y matar.
## Con la guarda acá, el segundo intento es un no-op sin que ninguno de los tres
## caminos tenga que saber de los otros dos.
##
## [param direct] es el resultado de `_first_player_hit`, o vacío si el proyectil
## no le pegó a nadie de lleno.
func explode(at: Vector2, direct: Dictionary = {}) -> void:
	if _exploded:
		return

	_exploded = true
	_apply_damage(at, direct)


## Reparte todo el daño de este impacto de una sola vez.
##
## [b]Se suma primero y se aplica después, y eso no es prolijidad.[/b] Un cohete
## que le pega de lleno a alguien le hace el impacto directo **más** la onda. Si
## se aplicaran por separado, el primero de los dos podría matarlo, y `respawn()`
## le devuelve la vida entera en el acto: el segundo golpe entraría contra una
## vida nueva, en la otra punta del mapa, y le comería la mitad al recién
## aparecido. Acumulando y aplicando una vez, un impacto es un impacto.
##
## [param direct] es el resultado de `_first_player_hit`, o vacío si el proyectil
## murió contra el escenario.
func _apply_damage(at: Vector2, direct: Dictionary) -> void:
	var headshot: bool = direct.get("headshot", false)
	var hit_player: Variant = direct.get("player")
	var total: Dictionary = {}

	if hit_player != null:
		total[hit_player] = roundi(damage * Tuning.headshot_multiplier) if headshot else damage

	var blast := _blast_victims(at)
	for victim in blast:
		total[victim] = int(total.get(victim, 0)) + int(blast[victim])

	for player in total:
		# El headshot solo puede venir del impacto directo: la onda expansiva no
		# distingue partes del cuerpo.
		var direct_hit: bool = player == hit_player
		var on_head := headshot and direct_hit
		var wound := {"kind": Muerte.kind(on_head, blast.has(player), pellets)}
		if direct_hit:
			wound["offset"] = direct["offset"]
			wound["direction"] = global_transform.x
		else:
			wound["direction"] = at.direction_to(player.position_at_tick(compensation_tick))
		player.take_damage(int(total[player]), shooter, on_head, wound)


## Daño de área al impactar, y el fogonazo para todos.
##
## [b]Lo resuelve solo el servidor, incluido el efecto visual.[/b] Es la
## diferencia con el impacto contra el escenario, que cada peer saca por su
## cuenta: acá lo que decide a quién le llega la onda es dónde estaba cada
## jugador en el tick compensado, y eso solo lo sabe el servidor. Anunciar la
## explosión desde acá cuesta un viaje de latencia y evita que un cliente dibuje
## dos veces la misma —una por su cuenta y otra al llegar el aviso.
##
## Los rivales se rebobinan al mismo tick contra el que se resolvió el impacto,
## así que el radio vale contra el mundo que el tirador tenía en pantalla y no
## contra el de medio segundo después.
##
## Devuelve `Player -> daño`, sin aplicarlo: quien lo pidió tiene que sumarlo al
## impacto directo antes de repartir. Ver [method _apply_damage].
func _blast_victims(at: Vector2) -> Dictionary:
	var victims: Dictionary = {}
	if explosion_radius <= 0.0:
		return victims

	get_tree().current_scene.play_explosion.rpc(at, explosion_radius)
	var tachos: Node = get_tree().current_scene.get("tachos")
	if tachos != null:
		tachos.blast(at, explosion_radius, explosion_damage, shooter)

	for node in get_tree().current_scene.get_node("Players").get_children():
		var player := node as Player
		# El tirador queda afuera: sin autodaño no hay forma de suicidarse con un
		# cohete a los pies, que en esta etapa solo ensuciaría el marcador. El día
		# que se quiera rocket jump, es sacar esta línea y darle un factor propio.
		if player == null or player == shooter or player.dead or player.is_queued_for_deletion():
			continue

		# Contra la caja y no contra el centro: un cohete que estalla en los pies
		# de alguien está a 24 px de su centro, y con un radio chico eso lo
		# dejaba casi ileso a pesar de haberle explotado encima.
		var rect := player.hitbox_at_tick(compensation_tick)
		var dealt := Blast.damage_at(Blast.distance_to_rect(at, rect), explosion_radius, explosion_damage)
		if dealt > 0 and Blast.reaches(get_world_2d().direct_space_state, at, rect):
			victims[player] = dealt

	_note_blast(victims)
	return victims


## Cuánta gente se llevó puesta cada explosión (flag --diag).
##
## Es la única forma de ver el daño de área desde afuera: en el marcador, un
## cohete que hiere a tres se ve igual que uno que hiere a uno. Sirve para
## ajustar el radio, que a ojo es imposible de calibrar.
func _note_blast(victims: Dictionary) -> void:
	if victims.is_empty() or not OS.get_cmdline_user_args().has("--diag"):
		return

	var parts := PackedStringArray()
	for player in victims:
		parts.append("%s:%d" % [player.name, victims[player]])

	print("[explosion] radio %.0f · %d alcanzados · %s" % [
		explosion_radius, victims.size(), " ".join(parts),
	])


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
## Devuelve `{player, headshot, offset}` o un diccionario vacío si no le pega a nadie.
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
		# Un muerto esperando reaparecer sigue teniendo cuerpo y sigue grabando
		# historial, pero está oculto y quieto en el punto de aparición: sin este
		# filtro, las balas le pegarían a un cadáver invisible.
		if player == null or player == shooter or player.dead:
			continue

		var entry := _segment_rect_entry(from, to, player.hitbox_at_tick(compensation_tick))
		if entry < 0.0 or entry > closest_entry:
			continue

		closest_entry = entry
		var head := _segment_rect_entry(from, to, player.head_hitbox_at_tick(compensation_tick))
		var on_head := head >= 0.0 and head <= reach
		result = {
			"player": player,
			"headshot": on_head,
			# Desde el centro del cuerpo: el que lo dibuja lo tiene en otro lugar.
			"offset": from.lerp(to, head if on_head else entry) - player.position_at_tick(compensation_tick),
		}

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
