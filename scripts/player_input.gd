extends BaseNetInput
class_name PlayerInput
## Input del jugador, propiedad del peer dueño del personaje.
##
## netfox lee estas variables una vez por tick de red, las manda al servidor y
## las guarda en un historial. Ese historial es lo que permite re-simular el
## pasado cuando llega una corrección: por eso el input tiene que ser un dato
## plano, nunca una consulta a Input.* hecha desde la simulación.

## Dirección horizontal deseada, en [-1, 1].
var movement: float = 0.0

## Pedido de salto para este tick.
var jump: bool = false

## Pedido de agacharse, sostenido mientras la tecla esté apretada. Es un pedido,
## no un estado: si el personaje termina agachado o no lo decide la simulación,
## que es la que sabe si está en el piso y si tiene lugar para volver a pararse.
var crouch: bool = false

## Hacia dónde apunta, normalizado. Se replica a todos los peers para que el
## arma se vea girada igual en todas las pantallas y el servidor pueda validar
## desde dónde sale cada disparo.
##
## Para una persona lo produce [AimComponent], que lo mantiene por delante del
## personaje entre el recto arriba y el recto abajo; los bots lo escriben libre,
## que es lo que les permite apuntarle a un rival que tienen atrás.
var aim: Vector2 = Vector2.RIGHT

## Pedido de disparo para este tick.
var shoot: bool = false

## La tecla de saltar, **sostenida**. Es la de subir por una escalera.
##
## Existe aparte de `jump` porque las dos cosas necesitan señales opuestas de la
## misma tecla. `jump` es de flanco y se consume: se arma con
## `is_action_just_pressed` y vale un solo tick por pulsación, para que sostener
## W no dispare un salto nuevo en cada aterrizaje y para que apretar un poco
## antes de tocar el piso igual salte. Trepar necesita justo lo contrario —dura
## mientras la tecla esté apretada, igual que agacharse—, y usar `jump` para eso
## hacía que el personaje subiera un tick por pulsación: había que golpear la
## tecla en vez de sostenerla.
##
## Solo la escriben las personas. Los bots la dejan en false a propósito: no
## saben usar escaleras, y con `jump` de por medio se habrían agarrado sin
## querer al pasar por delante.
var up: bool = false

## Acelerador del jetpack, sostenido mientras la tecla esté apretada.
##
## Tecla propia y no la del salto: el jetpack ahora funciona **también apoyado en
## el piso**, así que compartir tecla con el salto obligaría a elegir cuál gana en
## el único momento en que los dos tienen sentido. Con una tecla aparte, W salta
## y la barra despega, y se pueden usar juntas.
##
## Es la única tecla que el panel de ajustes deja reasignar hoy: es lo que se está
## probando y todavía no está decidida.
var jetpack: bool = false

## Pedido de recarga, sostenido mientras la tecla esté apretada.
##
## Viaja por el mismo canal que el resto del input, y no por un RPC suelto, para
## que el servidor y el cliente vean el pedido **en el mismo tick**. El cargador
## se calcula de a ticks enteros en las dos puntas (ver weapon_state.gd): si el
## pedido llegara por otro camino, cada máquina arrancaría la recarga en un tick
## distinto y terminarían con cargadores distintos.
##
## Es un pedido sostenido y no un flanco a propósito: apretar R de más no
## reinicia nada —el estado ignora el pedido si ya está recargando o si el
## cargador está lleno— y con la escopeta, que carga bala por bala, dejar la
## tecla apretada sigue metiendo balas sin tener que zapatearla.
var reload: bool = false

## La tecla de abrir un cofre, sostenida. Viaja con el resto del input porque el avance se
## cuenta en ticks en todas las máquinas: ver loot_world.gd.
var interact: bool = false

## Qué curación se está aplicando, sostenida: una de [Curas], o 0. Es un pedido: si se
## puede o no lo decide `Player._resolve_heal`.
var heal: int = Curas.NONE

## La tecla de la granada, sostenida: se tira al soltarla. No viaja: el lanzamiento va por su
## cuenta, ver granada_world.gd.
var grenade: bool = false

const Curas := preload("res://scripts/botin/curas.gd")

## Un salto apretado entre dos ticks se guarda acá para no perderse.
var _jump_buffer: bool = false

## Quién genera el input de este personaje.
##
##   "humano"    teclado. Qué tecla hace qué lo decide [Controls], que se
##               cambia en vivo desde el panel (F1); por defecto flechas para
##               caminar y saltar, A y D para la mira, espacio para disparar.
##   "guionado"  patrón derivado del tick (--bot). Predecible **a propósito**:
##               sirve para comparar corridas, no para simular a alguien.
##   "erratico"  irregular en el tiempo (--erratic). Rompe la predicción del
##               servidor, que es justo lo que hace falta para probar netcode.
##   "simulado"  imita a una persona: persigue, apunta con error y demora,
##               dispara cuando cree tener el tiro.
##
## Es por personaje y no por proceso porque el servidor corre bots y humanos en
## la misma partida.
var profile: String = HUMAN

const HUMAN := "humano"
const SCRIPTED := "guionado"
const ERRATIC := "erratico"
const SIMULATED := "simulado"

## Maniobra fija para reproducir el caso que peor se porta por red: caerse por
## el costado de una plataforma yendo y viniendo contra ella. Ver [_gather_ledge].
const LEDGE := "cornisa"

## Input sintético para las pruebas automatizadas (flag --bot).
var _is_bot: bool = false

## Bot que se mueve pero no dispara (flag --peaceful), para medir predicción de
## movimiento sin que los respawns ensucien las muestras.
var _is_peaceful: bool = false

## Bot con input irregular en el tiempo (flag --erratic), parecido a un humano.
var _is_erratic: bool = false

@onready var _player: Node2D = get_parent()

## Apuntado del jugador humano. Nodo aparte a propósito: acá adentro solo se lo
## muestrea, y de qué dispositivo sale es asunto suyo.
@onready var _aim: AimComponent = $Aim


func _ready() -> void:
	super()
	var args := OS.get_cmdline_user_args()
	_is_bot = args.has("--bot")
	# Sin disparos no hay muertes ni respawns, y el error de posición mide
	# movimiento puro. Es lo que hace comparable una medición contra otra.
	_is_peaceful = args.has("--peaceful")
	_is_erratic = args.has("--erratic")

	# El perfil que ya haya puesto el spawn (un bot del servidor) manda sobre los
	# flags de linea de comandos, que valen para todo el proceso.
	if profile == HUMAN:
		if args.has("--ledge"):
			profile = LEDGE
		elif _is_erratic:
			profile = ERRATIC
		elif _is_bot:
			profile = SCRIPTED

	# Cada bot decide distinto: sin esto diez bots harían exactamente lo mismo al
	# mismo tiempo y se moverían como un banco de peces.
	_seed = absi(hash(_player.name)) % 100000


func _process(_delta: float) -> void:
	if not is_multiplayer_authority():
		return

	if Input.is_action_just_pressed("jump"):
		_jump_buffer = true


func _gather() -> void:
	if profile == LEDGE:
		_gather_ledge()
		return

	if profile == SIMULATED:
		_gather_simulated()
		_avoid_fire()
		_gather_grenade()
		return

	if _is_bot:
		_gather_bot()
		return

	# En pausa la partida sigue: el personaje se queda quieto donde está.
	if Controls.paused:
		_release_all()
		return

	var stick := Controls.pad_move()
	movement = clampf(Input.get_axis("move_left", "move_right") + stick.x, -1.0, 1.0)

	jump = _jump_buffer
	_jump_buffer = false

	# La misma tecla que el salto, pero sin consumir: ver `up`.
	up = Input.is_action_pressed("jump") or stick.y < 0.0
	crouch = Input.is_action_pressed("crouch") or stick.y > 0.0
	jetpack = Input.is_action_pressed("jetpack")

	_sync_aim_settings()

	# Se muestrea acá y no en _process: el aim se replica y se guarda en un
	# historial por tick, así que tiene que quedar fijado en el mismo instante que
	# el resto del input. Y se integra con el paso del tick de red, no con el del
	# cuadro: si no, la mira barrería más rápido en la máquina con más FPS.
	aim = _aim.poll(NetworkTime.ticktime)

	shoot = Input.is_action_pressed("shoot")
	reload = Input.is_action_pressed("reload")
	grenade = Input.is_action_pressed("grenade")
	interact = Input.is_action_pressed("interact")
	heal = Curas.NONE
	for kind in Curas.KINDS:
		if Input.is_action_pressed(Curas.ACTIONS[kind]):
			heal = kind


## Suelta todo menos la mira.
func _release_all() -> void:
	_jump_buffer = false
	movement = 0.0
	jump = false
	up = false
	crouch = false
	jetpack = false
	shoot = false
	reload = false
	interact = false
	heal = Curas.NONE
	# Se guarda, no se tira: soltar la tecla por abrir el menú no es querer tirarla.
	grenade = false
	_player.aiming_grenade = false


## Pone el componente de apuntado al día con lo elegido en el panel.
##
## Se hace en cada muestreo y no una vez al arrancar: la velocidad y el
## dispositivo se cambian en vivo desde F1 y tienen que valer desde el tick
## siguiente. El componente no conoce ni Tuning ni Controls a propósito — lo que
## lo hace reusable es que los parámetros se le escriban desde afuera.
func _sync_aim_settings() -> void:
	# El origen se crea solo cuando cambia el modo: uno nuevo por tick perdería el
	# desplazamiento de mouse acumulado que todavía no se leyó.
	var wanted := _wanted_kind()
	if wanted != _source_kind:
		_source_kind = wanted
		_aim.source = _make_source(wanted)

	var mouse := _aim.source as MouseAimSource
	if mouse != null:
		mouse.degrees_per_100px = Tuning.aim_mouse_sensitivity
		# El cursor capturado es exactamente "estamos jugando" para el barrido: el
		# juego lo libera para el menú y para el panel. El componente no conoce esa
		# política, así que se la escribimos.
		mouse.enabled = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED

	_aim.speed_degrees = Tuning.aim_speed

	# Con el mouse en barrido, arriba es arriba y punto: el criterio de giro fijo en
	# pantalla invertiría el mouse al darse vuelta el personaje, que no es algo que
	# nadie espere de un mouse. Es una decisión del dispositivo, no del jugador.
	# En apuntado libre no se usa, porque no hay giro que orientar.
	_aim.screen_rotation = (
		Tuning.aim_screen_rotation > 0.5 if Controls.aim_device == Controls.DEVICE_KEYBOARD else false
	)


## Formas de apuntar disponibles. El mouse tiene dos, y la de
## barrido se mantiene porque no está dicho cuál de las dos se siente mejor.
enum AimKind {
	KEYBOARD,
	MOUSE_SWEEP,
	MOUSE_FREE,
	GAMEPAD,
}

## Con cuál está armado el origen actual. Se guarda en vez de preguntarle al origen
## de qué clase es: comparar dos enteros no necesita saber qué clases existen.
var _source_kind: AimKind = AimKind.KEYBOARD


func _wanted_kind() -> AimKind:
	if Controls.pad_in_use:
		return AimKind.GAMEPAD

	if Controls.aim_device != Controls.DEVICE_MOUSE:
		return AimKind.KEYBOARD

	return AimKind.MOUSE_FREE if Tuning.aim_mouse_free > 0.5 else AimKind.MOUSE_SWEEP


func _make_source(kind: AimKind) -> AimSource:
	match kind:
		# El puntero es el único que necesita al personaje: la dirección se mide
		# desde él.
		AimKind.MOUSE_FREE: return MousePointerAimSource.new(_player)
		AimKind.MOUSE_SWEEP: return MouseAimSource.new()
		AimKind.GAMEPAD: return GamepadAimSource.new()

	return KeyboardAimSource.new()


## Recorrido ida y vuelta, saltos y disparos al rival más cercano, para
## verificar la red sin un humano al teclado.
## Cada cuántos ticks se replantea a quién apuntar (~0,4 s).
const RETARGET_TICKS: int = 25

var _target: Node2D = null
var _next_retarget: int = 0


## Objetivo actual, revisado cada tanto en vez de cada tick.
##
## Buscar el más cercano recorre a todos los jugadores, así que hacerlo en cada
## tick para cada bot es cuadrático: con diez bots son cien comparaciones por
## tick, sesenta veces por segundo. Y tampoco es realista — nadie replantea a
## quién le apunta sesenta veces por segundo.
func _current_target() -> Node2D:
	var stale: bool = (
		_target == null
		or not is_instance_valid(_target)
		or _target.is_queued_for_deletion()
		or NetworkTime.tick >= _next_retarget
	)

	if stale:
		_target = _closest_opponent()
		_next_retarget = NetworkTime.tick + RETARGET_TICKS

	return _target


## Ruido entero determinístico. Sirve para que el bot sea irregular en el tiempo
## pero reproducible entre corridas, que es lo que hace comparables las medidas.
static func _noise(n: int) -> int:
	n = (n << 13) ^ n
	return (n * (n * n * 15731 + 789221) + 1376312589) & 0x7fffffff


## Bot que cambia de rumbo en intervalos irregulares (flag --erratic).
##
## El bot normal deriva su input del número de tick, o sea que es perfectamente
## predecible: cuando al servidor no le llega un input y repite el último,
## acierta. Un humano no se comporta así. Sin esta variante, el banco de pruebas
## no puede reproducir el rubber-banding que se ve jugando de verdad.
func _gather_erratic() -> void:
	var t := NetworkTime.tick

	# Tramos de largo variable (5 a 20 ticks) en vez de un ciclo fijo.
	var bucket := t / (5 + _noise(t / 17) % 16)
	movement = float(_noise(bucket) % 3) - 1.0

	jump = _noise(t * 3) % 41 == 0
	shoot = _noise(t * 7) % 19 == 0 and not _is_peaceful
	# Agacharse a tramos irregulares. Además de ser lo que hace una persona, es lo
	# que hace que el banco de pruebas ejercite el hitbox agachado por red.
	crouch = _noise(t / 13) % 5 == 0

	var target := _closest_opponent()
	if target != null:
		aim = (target.global_position - _player.global_position).normalized()
	else:
		aim = Vector2(movement if not is_zero_approx(movement) else 1.0, 0.0)


## Ciclo de la maniobra, en ticks. Suficiente para caer, tocar el piso y volver
## a subir a la plataforma.
const LEDGE_CYCLE: int = 150

## Cada cuántos ticks cambia de sentido mientras cae. 7 ticks son ~120 ms, que es
## el ritmo al que una persona zapatea una tecla.
const LEDGE_FLUTTER: int = 7


## Reproduce la maniobra que peor se porta por red: caminar hasta el borde de una
## plataforma, tirarse, y mientras cae ir y venir contra el costado.
##
## Es el peor caso a propósito. Ahí unos pocos píxeles deciden si el cuerpo roza
## la plataforma o pasa de largo, y `move_and_slide` da resultados muy distintos
## en cada caso: cliente y servidor divergen con la menor diferencia de timing.
## El bot errático mueve mucho pero rara vez pega justo en esa situación, así que
## no la ejercita.
##
## Determinístico y sin objetivo: sirve para comparar corridas, no para jugar.
func _gather_ledge() -> void:
	var t := NetworkTime.tick
	var phase := t % LEDGE_CYCLE

	shoot = false
	crouch = false
	jump = false
	aim = Vector2.RIGHT

	if phase < 45:
		# Caminar hasta pasarse del borde.
		movement = 1.0
	elif phase < 110:
		# Cayendo: zapatear contra el costado de la plataforma.
		movement = -1.0 if (phase / LEDGE_FLUTTER) % 2 == 0 else 1.0
	else:
		# Volver y saltar para reengancharse arriba.
		movement = -1.0
		jump = phase % 20 == 0


## Un bot recarga apenas se queda sin balas, y no antes.
##
## Sin esto el banco de pruebas deja de disparar en cuanto se vacía el primer
## cargador, y una medición de combate pasaría a medir dos personajes caminando.
## Recargar solo en seco y no siempre que falte una bala es lo que evita que un
## bot con la pistola se pase la partida recargando en vez de tirar.
func _dry() -> bool:
	return _player.weapon.state.ammo() <= 0


## Un bot con jetpack lo usa para no estrellarse, y nada más.
##
## Es todo el criterio que tiene: no sabe buscar altura ni perseguir volando. En
## una partida normal esto no corre nunca porque los bots no levantan jetpacks
## (ver `Game._collect_pickups`); existe para que "--jetpack" muestre el vuelo y
## el fuego sin necesidad de que haya alguien al teclado.
const BOT_FALL_SPEED: float = 150.0


func _brakes_fall() -> bool:
	return (
		_player.has_jetpack
		and _player.jetpack_fuel > 0.0
		and _player.velocity.y > BOT_FALL_SPEED
	)


func _gather_bot() -> void:
	reload = _dry()
	jetpack = _brakes_fall()

	if _is_erratic:
		_gather_erratic()
		return

	var phase := NetworkTime.tick % 240
	jump = phase % 60 == 0
	shoot = phase % 30 == 0 and not _is_peaceful
	# Tramo agachado dentro del ciclo, para que el patrón cubra las dos posturas.
	crouch = phase >= 200

	# Con el mapa grande, dos bots patrullando su propia zona no se cruzan nunca
	# y las pruebas dejan de ejercitar el combate. Así se buscan.
	var target := _closest_opponent()
	if target == null:
		movement = 1.0 if phase < 120 else -1.0
		aim = Vector2(movement, 0.0)
		return

	var to_target: Vector2 = target.global_position - _player.global_position
	aim = to_target.normalized()
	# Se frena cerca para no quedar encimado y girar en el lugar.
	movement = signf(to_target.x) if absf(to_target.x) > 80.0 else 0.0


## Distancia que trata de mantener con el rival, y cuánto la deja variar antes
## de corregir. Sin la tolerancia quedaría oscilando adelante y atrás.
const PREFERRED_RANGE: float = 380.0
const RANGE_SLACK: float = 130.0

## Cuánto puede girar el apuntado por tick. Una persona no clava el ángulo de un
## cuadro al otro, y sin este techo el bot es imposible de esquivar.
const MAX_TURN_PER_TICK: float = 0.11

## Error de puntería que se va cerrando mientras sostiene el objetivo.
const AIM_ERROR_MAX: float = 0.22
const AIM_SETTLE_TICKS: float = 45.0

## Cuánto tarda en reaccionar al ver un rival nuevo, en ticks (~0,25 s).
const REACTION_TICKS: int = 15

## Qué tan alineado tiene que estar para apretar el gatillo.
const FIRE_CONE: float = 0.16

var _seed: int = 0
var _aim_angle: float = 0.0
var _tracking_ticks: int = 0
var _last_target: Node2D = null
var _stuck_ticks: int = 0

## Cuánto camina en sentido contrario después de trabarse (~0,75 s). Suficiente
## para despegarse de una pared sin que se note como un tic nervioso.
const REVERSE_TICKS: int = 45
var _reverse_until: int = -1

## Hasta cuándo, si se vuelve a trabar, se entiende que saltar no alcanzó.
const CLIMB_TICKS: int = 90
var _climb_until: int = -1


## Bot que imita a una persona.
##
## No busca ser bueno: busca ser **plausible**. Apunta con inercia y con error,
## tarda en reaccionar, mantiene distancia y falla. Un bot que clava el ángulo al
## instante genera un tráfico de red que ningún humano genera, y las pruebas de
## carga darían números que no se parecen a una partida real.
func _gather_simulated() -> void:
	reload = _dry()
	up = false
	jetpack = _brakes_fall()
	_drop_empty_weapon()

	var target := _current_target()
	# A mitad de un salto o de una escalera no se cura ni se desvía: se caería.
	heal = Curas.NONE if _guide.busy() else _wanted_heal(target)
	if heal == Curas.NONE and not _guide.busy() and _go_loot(target):
		return
	interact = false
	if target == null:
		if not _travel(null):
			_wander()
			_stay_on_floor()
		return

	if target != _last_target:
		_last_target = target
		_tracking_ticks = 0

	_tracking_ticks += 1

	var to_target: Vector2 = target.global_position - _player.global_position
	var distance := to_target.length()

	_aim_at(to_target)
	var travelling := heal == Curas.NONE and _travel(target)
	if not travelling:
		_move_around(target, distance)
		_stay_on_floor()

	# Se agacha de a tramos cuando ya está a distancia de pelea, que es cuando una
	# persona se cubre. Nunca lejos: agachado camina lento y no llegaría nunca.
	crouch = not travelling and distance < PREFERRED_RANGE and _noise(_seed + NetworkTime.tick / 70) % 3 == 0

	# Dispara solo si cree tener el tiro: alineado, dentro del alcance del arma y
	# ya pasada la reacción.
	var reach: float = _player.weapon_def()["bullet_range"] * 0.85
	var aligned := absf(angle_difference(_aim_angle, to_target.angle())) < FIRE_CONE
	shoot = (
		not _is_peaceful
		and aligned
		and distance < reach
		and _tracking_ticks > REACTION_TICKS
		and (_in_burst() or _has_flames())
		and heal == Curas.NONE
	)


## Cada cuánto mira si tiene al rival a tiro, y cuánto dura cada decisión de pasear.
const LOOK_TICKS: int = 12
const ROAM_TICKS: int = 1500

## De cada cinco ratos, cuántos se va a recorrer en vez de ir por el más cercano. Es lo que
## reparte a los bots por el mapa: persiguiendo siempre, terminan todos en el suelo.
const ROAM_SHARE: int = 2

const Rutas := preload("res://scripts/bots/rutas.gd")
const Guia := preload("res://scripts/bots/guia.gd")

var _guide := Guia.new()
var _in_sight: bool = false
var _roam_floor: int = -1
var _roam_slot: int = -1


## Va al piso que le conviene, si no es este. Devuelve si está manejando el viaje.
func _travel(target: Node2D) -> bool:
	var routes: Rutas = Rutas.ready()
	if routes == null:
		return false
	if _guide.busy():
		return _guide.drive(self, _player, routes, -1)

	if target != null and (NetworkTime.tick + _seed) % LOOK_TICKS == 0:
		_in_sight = _has_line_to(target)
	# Con el rival a tiro se pelea desde donde esté.
	if target != null and _in_sight and _player.position.distance_to(target.position) < PREFERRED_RANGE + RANGE_SLACK:
		return false

	var goal := _roam_goal(routes)
	if goal == -1 and target != null:
		goal = routes.floor_under(target.position)
	return _guide.drive(self, _player, routes, goal)


## A qué piso pasear en este rato, o -1 si este rato toca perseguir.
func _roam_goal(routes: Rutas) -> int:
	var slot := (NetworkTime.tick + _seed) / ROAM_TICKS
	if slot != _roam_slot:
		_roam_slot = slot
		_roam_floor = -1
		var here := routes.floor_under(_player.position)
		if here != -1 and _noise(_seed + slot * 31) % 5 < ROAM_SHARE:
			var options := routes.reachable(here)
			# De dos al azar, el más alto: sorteando parejo, abajo hay más pisos y gana siempre.
			var one := options[_noise(_seed * 7 + slot) % options.size()]
			var two := options[_noise(_seed * 13 + slot) % options.size()]
			_roam_floor = one if routes.floors[one].position.y < routes.floors[two].position.y else two
	elif _roam_floor != -1 and _player.is_on_floor() and routes.floor_under(_player.position) == _roam_floor:
		# Llegó: lo que queda del rato, a buscar pelea desde ahí.
		_roam_floor = -1
	return _roam_floor


func _has_line_to(target: Node2D) -> bool:
	var ray := PhysicsRayQueryParameters2D.create(_player.position, target.position, Surface.WORLD_LAYER)
	return _player.get_world_2d().direct_space_state.intersect_ray(ray).is_empty()


## Peleando en una plataforma, no se cae del borde por ir y venir.
func _stay_on_floor() -> void:
	var routes: Rutas = Rutas.ready()
	if routes == null or not _player.is_on_floor():
		return
	var here := routes.floor_under(_player.position)
	if here == -1:
		return
	var span := routes.floors[here]
	var ahead: float = _player.position.x + _player.velocity.x * 0.08 + signf(movement) * 14.0
	if ahead < span.position.x or ahead > span.end.x:
		movement = -movement
		jump = false


## Debajo de qué fracción de la vida un bot se cura con cada cosa.
const HEAL_BELOW: Dictionary = {Curas.MEDKIT: 0.4, Curas.SYRINGE: 0.65}


## Con qué se cura ahora. Lo que empieza lo termina, y solo empieza sin nadie cerca.
func _wanted_heal(target: Node2D) -> int:
	if _player.heal_kind != Curas.NONE:
		# Al terminar suelta la tecla un tick: sin eso no puede empezar otra.
		return _player.heal_kind if _player.is_healing() else Curas.NONE
	if target != null and target.global_position.distance_to(_player.global_position) < LOOT_DANGER:
		return Curas.NONE

	for kind: int in HEAL_BELOW:
		if _player.heal_count(kind) > 0 and _player.health < Tuning.max_health * HEAL_BELOW[kind]:
			return kind

	return Curas.NONE


## Desde cuánto va a buscar un cofre, y con qué rival cerca ni lo piensa.
const LOOT_REACH: float = 420.0
const LOOT_DANGER: float = 300.0


## Va al cofre o a la máquina que tiene a mano y mantiene la tecla. Devuelve si está en eso.
func _go_loot(target: Node2D) -> bool:
	interact = false
	var loot: Node = get_tree().current_scene.get("loot")
	if loot == null or Tuning.bots_loot < 0.5 or not get_tree().current_scene.match_flow.is_live():
		return false
	if target != null and target.global_position.distance_to(_player.global_position) < LOOT_DANGER:
		return false

	var goal: Node2D = loot.goal_nearby(_player, LOOT_REACH)
	if goal == null:
		return false
	# A la misma altura pero con un contenedor en el medio no está a mano: se quedaría
	# caminando contra la pared.
	var routes: Rutas = Rutas.ready()
	if routes != null and routes.floor_under(goal.global_position - Vector2(0, 24)) != routes.floor_under(_player.position):
		return false

	var away: float = goal.global_position.x - _player.position.x
	shoot = false
	crouch = false
	jump = false
	interact = absf(away) < 20.0
	movement = 0.0 if interact else signf(away)
	return true


## Sale del fuego si está adentro, y si lo tiene adelante espera a que se apague. En el aire o
## en una escalera no: se caería.
func _avoid_fire() -> void:
	var fuego: Node = get_tree().current_scene.get("fuego")
	if fuego == null or fuego.fires().is_empty() or _guide.busy() or not _player.is_on_floor():
		return

	var body := Rect2(_player.position - Vector2(16, 24), Vector2(32, 48))
	var fire: Node2D = fuego.at(body)
	if fire != null:
		var side := signf(_player.position.x - fire.area.get_center().x)
		if side == 0.0:
			side = 1.0
		# Contra una pared la salida es para el otro lado.
		if absf(_player.velocity.x) < 20.0 and (NetworkTime.tick + _seed) % 60 < 30:
			side = -side
		movement = side
		crouch = false
		interact = false
	elif not is_zero_approx(movement):
		body.position.x += signf(movement) * 50.0
		if fuego.at(body) != null:
			movement = 0.0
			jump = false


## Entre qué distancias tira una granada, y cada cuánto lo piensa.
const LOB_NEAR: float = 220.0
const LOB_FAR: float = 640.0
const LOB_THINK: int = 80

var _lob: Vector2 = Vector2.ZERO
var _next_lob: int = 0
var _lob_option: int = 0


## Sobre todo para sacar a alguien de atrás de algo; a la vista prefiere el arma.
func _gather_grenade() -> void:
	grenade = false
	if _player.aiming_grenade:
		# Sale en este tick, así que la mira tiene que estar puesta.
		aim = _lob
		shoot = false
		return
	if _player.grenade_bag == 0 or _is_peaceful or NetworkTime.tick < _next_lob:
		return

	var target := _last_target as Player if is_instance_valid(_last_target) else null
	if target == null or target.dead or heal != Curas.NONE or interact:
		return
	var away := target.position.distance_to(_player.position)
	if away < LOB_NEAR or away > LOB_FAR:
		return
	if _lob_option == 0 and _has_line_to(target) and _noise(_seed * 3 + NetworkTime.tick) % 2 != 0:
		_next_lob = NetworkTime.tick + LOB_THINK
		return

	var granadas: Node = get_tree().current_scene.granadas
	if _lob_option == 0:
		_player.grenade_pick = _noise(_seed * 5 + NetworkTime.tick) % 2
	_lob = granadas.solve(_player, target.position, _lob_option, granadas.picked(_player))
	_lob_option = (_lob_option + 1) % granadas.LOBS.size()
	if _lob == Vector2.ZERO:
		if _lob_option == 0:
			_next_lob = NetworkTime.tick + LOB_THINK + _noise(_seed + NetworkTime.tick) % LOB_THINK
		return
	_lob_option = 0
	_next_lob = NetworkTime.tick + LOB_THINK * 3
	aim = _lob
	grenade = true
	shoot = false


## Sin una bala, pasa a la mejor que le quede; en el peor caso la pistola.
func _drop_empty_weapon() -> void:
	if not _player.weapon.state.spent(_player.weapon_def()):
		return

	var best := 0
	for i in Weapons.count():
		var state = _player.weapon.state
		if _player.owns(i) and not Weapons.get_def(i)["melee"] and state.magazines[i] + maxi(0, state.reserves[i]) > 0:
			best = i
	_player.equip(best)


func _has_flames() -> bool:
	return _player.weapon_def()["flame_radius"] > 0.0


## Ráfagas con pausa en vez de gatillo permanente.
##
## Además de ser lo que hace una persona, baja mucho la carga: cada bala en
## vuelo es un raycast por tick, y diez bots disparando sin parar llenan el mapa
## de proyectiles. Con esto el servidor deja de atrasarse.
func _in_burst() -> bool:
	# Ciclo de 60 a 100 ticks, distinto para cada bot, disparando el primer
	# tercio. Sin la variación por bot, diez bots dispararían todos al unísono.
	var cycle := 60 + _noise(_seed) % 40
	return (NetworkTime.tick + _seed) % cycle < cycle / 3


func _aim_at(to_target: Vector2) -> void:
	# El error arranca grande y se cierra: es el equivalente a acomodar la puntería.
	var settle := clampf(_tracking_ticks / AIM_SETTLE_TICKS, 0.0, 1.0)
	var error := AIM_ERROR_MAX * (1.0 - settle)
	var wobble := (float(_noise(_seed + NetworkTime.tick / 6) % 200) / 100.0 - 1.0) * error

	var wanted := to_target.angle() + wobble
	# Girar de a poco en vez de saltar al ángulo nuevo.
	var step := clampf(angle_difference(_aim_angle, wanted), -MAX_TURN_PER_TICK, MAX_TURN_PER_TICK)
	_aim_angle += step
	aim = Vector2.RIGHT.rotated(_aim_angle)


func _move_around(target: Node2D, distance: float) -> void:
	var side := signf(target.global_position.x - _player.global_position.x)
	if is_zero_approx(side):
		side = 1.0

	# El lanzallamas no llega desde donde se pelea con las demás.
	var wanted := PREFERRED_RANGE
	var slack := RANGE_SLACK
	if _has_flames():
		wanted = float(_player.weapon_def()["bullet_range"]) * 0.6
		slack = wanted * 0.25

	if distance > wanted + slack:
		movement = side
	elif distance < wanted - slack:
		movement = -side
	else:
		# En rango se mueve de costado en tramos, que es lo que hace alguien
		# tratando de no ser un blanco quieto.
		movement = 1.0 if _noise(_seed + NetworkTime.tick / 40) % 2 == 0 else -1.0

	# Si venimos trabados, ir al revés un rato. Sin esto, un bot que huye hacia
	# una pared se queda empujándola indefinidamente: la huida no sabe que el
	# mapa se termina, y con varios bots juntos terminan todos amontonados en la
	# misma esquina.
	if NetworkTime.tick < _reverse_until:
		movement = -movement

	jump = _wants_jump(target)


func _wants_jump(target: Node2D) -> bool:
	# Contra una pared la velocidad se cae aunque el input pida avanzar. Es la
	# señal de que hay que saltar algo.
	# En el aire no cuenta: subiendo pegado a un contenedor también se está quieto.
	if not is_zero_approx(movement) and absf(_player.velocity.x) < 30.0 and _player.is_on_floor():
		_stuck_ticks += 1
	else:
		_stuck_ticks = 0

	if _stuck_ticks > 8:
		_stuck_ticks = 0
		# Primero saltar sin aflojar, por si es algo a lo que se sube. Si al caer sigue
		# en el mismo lugar es una pared, y ahí sí se da vuelta.
		if NetworkTime.tick < _climb_until:
			_reverse_until = NetworkTime.tick + REVERSE_TICKS
			_climb_until = -1
		else:
			_climb_until = NetworkTime.tick + CLIMB_TICKS
		return true

	# Si el rival está bastante más arriba, buscar plataforma.
	var height_gap: float = _player.global_position.y - target.global_position.y
	if height_gap > 70.0 and _noise(_seed + NetworkTime.tick / 30) % 3 == 0:
		return true

	return false


## Sin nadie a quien perseguir, patrulla.
func _wander() -> void:
	movement = 1.0 if _noise(_seed + NetworkTime.tick / 90) % 2 == 0 else -1.0
	jump = _noise(_seed + NetworkTime.tick) % 150 == 0
	shoot = false
	crouch = false
	aim = Vector2(movement, 0.0)


func _closest_opponent() -> Node2D:
	var closest: Node2D = null
	var closest_distance := INF

	for other in _player.get_parent().get_children():
		if other == _player:
			continue

		var distance: float = _player.global_position.distance_squared_to(other.global_position)
		if distance < closest_distance:
			closest_distance = distance
			closest = other

	return closest
