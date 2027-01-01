extends CharacterBody2D
class_name Player
## Personaje con movimiento y daño autoritativos del servidor.
##
## La simulación vive en _rollback_tick(), que netfox llama tanto para el tick
## actual como para re-simular ticks pasados cuando llega una corrección del
## servidor. Todo lo que esté acá adentro tiene que ser determinístico: mismo
## estado + mismo input debe dar siempre el mismo resultado, o el cliente y el
## servidor se van a desincronizar.

const MAX_HEALTH: int = 100
const Parts := preload("res://scripts/body_parts.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")

## Estado que manda el servidor y el cliente predice localmente.
const STATE_PROPERTIES: Array[String] = [
	":position", ":velocity", ":on_ladder", ":has_jetpack", ":jetpack_fuel",
	":heal_kind", ":heal_ticks", ":capsule_wait",
]

## Estado que manda el servidor sin predicción. La vida y las bajas no pueden ir
## por rollback: ocurren fuera de la simulación del tick, y el rollback
## restauraría el valor grabado, borrando el impacto.
const SYNCED_PROPERTIES: Array[String] = [
	":health", ":kills", ":weapon_index", ":dead", ":respawn_tick",
	":carried", ":syringes", ":medkits", ":grenade_bag", ":burn_until",
]

## Input que manda el cliente dueño del personaje.
const INPUT_PROPERTIES: Array[String] = [
	"Input:movement", "Input:jump", "Input:crouch", "Input:aim", "Input:shoot", "Input:reload", "Input:up", "Input:jetpack",
	"Input:interact", "Input:heal",
]

## Se interpola entre ticks para que el movimiento no se vea a 60 pasos por
## segundo cuando la pantalla va más rápido.
const INTERPOLATED_PROPERTIES: Array[String] = [":position"]

const HEALTH_BAR_WIDTH: float = 32.0

## Cuánto se sondea hacia abajo para decidir si hay piso. Suficiente para tolerar
## el margen que deja move_and_slide, chico para no detectar suelo en el aire.
const GROUND_PROBE: float = 2.0

## Disimulo de correcciones. Las constantes y la cuenta viven aparte porque son
## aritmética pura y así check_smoothing.gd puede probarlas de verdad.
const Smoothing := preload("res://scripts/correction_smoothing.gd")

## Ticks de historial de posición que guarda el servidor. A 60 Hz son algo más
## de dos segundos, de sobra para cualquier ping jugable.
##
## [b]Tiene que ser estrictamente mayor que el `history_limit` de netfox[/b] (64
## por defecto), que es lo más atrás que puede ir un rollback. Los índices salen
## de `posmod(tick, HISTORY_TICKS)`: con los dos en 64, un rollback que llega al
## límite hace que el tick más viejo caiga **en el mismo slot** que el más nuevo.
##
## El efecto era peor que perder un dato. `_note_resimulation` compara el tick
## contra lo guardado en su slot; al colisionar, ni el tick viejo ni el nuevo
## encontraban su propio valor, así que **la corrección no se detectaba** y
## `_visual_error` no la absorbía. Justo en el caso que más falta hace: los
## rollbacks profundos son los que produce un pico de jitter, y son los que
## generan las correcciones grandes. Medido contra Oracle, el dibujo saltaba
## 166-171 px de un cuadro al otro con el disimulo aparentemente activo.
##
## 128 deja margen para subir `history_limit` sin volver a pisarse.
const HISTORY_TICKS: int = 128

## Movimiento, gravedad, vida y daño viven en el autoload Tuning para poder
## ajustarlos en vivo desde el panel de debug (F1). No son @export porque un
## valor guardado en la escena pisaría al ajustado y volvería confuso de dónde
## sale cada número.

## Vida actual. Va en el estado sincronizado, así que la baja solo el servidor
## y los clientes la reciben ya resuelta.
var health: int = MAX_HEALTH

## Punto donde reaparecer, o null si no hay respawn pendiente. Lo agenda el
## servidor y lo aplica la simulación.
var _respawn_to: Variant = null

## Si está muerto esperando volver. Va en el estado sincronizado, igual que la
## vida: lo decide el servidor y los demás lo reciben ya resuelto.
##
## [b]El teletransporte al punto de aparición ocurre al morir, no al revivir.[/b]
## Parece al revés y es a propósito. La posición es estado de rollback y llega
## por un canal distinto que este booleano, así que si el salto pasara en el
## momento de revivir, el cliente podía enterarse de que el personaje está vivo
## un par de cuadros antes de recibir su posición nueva — y lo dibujaba un
## instante en el lugar donde había muerto. Moviéndolo al morir, el salto ocurre
## con el personaje **oculto** y tiene los segundos de la espera para converger:
## cuando se lo vuelve a mostrar, hace rato que está donde tiene que estar.
##
## Esto es además lo que arregla el parpadeo que se veía al morir un bot. Antes
## el respawn era instantáneo: el cuerpo cruzaba el mapa mientras se lo estaba
## dibujando, y entre la corrección del servidor, la re-simulación del rollback y
## la interpolación entre ticks, el personaje aparecía en varios lugares en unos
## pocos cuadros.
var dead: bool = false:
	set(value):
		var was := dead
		dead = value
		# El setter corre también al llegar el estado por red, y puede hacerlo
		# antes de que el rig exista.
		if is_node_ready() and was != value:
			_apply_death_state()

## Tick en el que vuelve a la vida. Solo significa algo mientras `dead`.
##
## Viaja el tick y no los segundos que faltan: el reloj de simulación es común a
## todas las máquinas, así que cada una saca la misma cuenta regresiva sin que
## haya que ir actualizándola por red.
var respawn_tick: int = 0

## Impactos recibidos. Solo lo lleva el servidor, por ahora para medir.
var hits_taken: int = 0
var headshots_taken: int = 0

## Bajas conseguidas. Va en el estado sincronizado: la acredita el servidor y
## todos los peers la reciben ya resuelta.
var kills: int = 0

## Vacío si lo maneja una persona. Lo fija el spawn y viaja a todos los peers.
var bot_profile: String = ""

## Índice del arma equipada en el catálogo. Va sincronizado porque define daño,
## cadencia y alcance: si dos peers no coincidieran, resolverían el mismo tiro
## distinto. Viaja el índice y no el arma entera.
var weapon_index: int = 0:
	set(value):
		weapon_index = value
		if value != Weapons.sidearm():
			last_weapon = value
		# El setter corre también al llegar el estado por red, y puede hacerlo
		# antes de que el rig exista.
		if is_node_ready():
			_refresh_weapon()

## Qué armas lleva además de la pistola, y en qué lugar: ver botin/bolso.gd. Lo decide el
## servidor.
var carried: int = 0

## La última que tuvo en la mano que no era la pistola, o -1. Cada máquina la saca del
## estado que llega.
var last_weapon: int = -1

## Cuál le robaron mientras estaba muerto, o -1. Solo la lleva el servidor: se la saca al
## volver.
var stolen_weapon: int = -1

## Cuántas curaciones lleva. Las decide el servidor.
var syringes: int = 0
var medkits: int = 0

## Las granadas que lleva, de todos los tipos: ver granadas/tipos.gd. Las decide el servidor.
var grenade_bag: int = 0

## Cuál tiene elegida. Lo sabe solo la máquina que maneja al personaje: viaja al tirarla.
var grenade_pick: int = 0

## Cuánto le falta para que un cofre le dé molotovs. Solo el servidor: ver
## LootWorld.give_chest_grenades.
var molotov_turn: float = randf()

## Hasta qué tick está prendido fuego, o 0. Lo decide el servidor: ver fuego_world.gd.
var burn_until: int = 0

## Si tiene la tecla apretada apuntando una, y desde qué tick puede tirar otra. Los lleva
## granada_world.gd en la máquina que maneja al personaje, y el servidor el segundo.
var aiming_grenade: bool = false
var grenade_ready_at: int = 0

const Curas := preload("res://scripts/botin/curas.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")
const Bolso := preload("res://scripts/botin/bolso.gd")

## Qué se está aplicando y hace cuántos ticks. Al llegar al total se queda ahí hasta que
## se suelta la tecla: así, dejarla apretada no gasta la siguiente.
##
## Va por rollback porque curándose se camina más lento: si las dos puntas no coincidieran
## en el tick en que empezó, calcularían trayectorias distintas.
var heal_kind: int = Curas.NONE
var heal_ticks: int = 0

## Si esta aplicación ya se cobró. Solo la lleva el servidor.
var _heal_paid: bool = false

## Qué curación tiene dibujada en la mano.
var _drawn_heal: int = Curas.NONE

## El cofre o la máquina que está usando y hace cuántos ticks. Lo escribe loot_world.gd en todas las
## máquinas, a partir del input.
var opening: Node2D = null
var opening_ticks: int = 0

## Buffer circular tick -> posición, la materia prima de la compensación de lag.
var _history_positions: PackedVector2Array
var _history_ticks: PackedInt32Array

## Lo mismo para la dirección de apuntado. El servidor resuelve el disparo de un
## cliente varios ticks después de que ocurrió, y para entonces el aim replicado
## ya avanzó: sin este historial la bala sale hacia donde el tirador apunta
## ahora, no hacia donde apuntaba cuando apretó.
var _history_aims: PackedVector2Array
var _history_aim_ticks: PackedInt32Array

## Posición con la que quedó cada tick la última vez que se simuló. Comparar
## contra esto al re-simular es lo que revela una corrección.
var _sim_positions: PackedVector2Array
var _sim_ticks: PackedInt32Array

## Corrección detectada en el rollback en curso, pendiente de absorber.
var _pending_correction: Vector2 = Vector2.ZERO

## Desfasaje visual que se está disimulando. El cuerpo simulado ya está en la
## posición corregida; esto es lo que se le resta al dibujo para que llegue
## deslizándose en vez de saltando.
var _visual_error: Vector2 = Vector2.ZERO

## Media caja de colisión de pie, para armar el hitbox histórico sin repetir
## medidas. Agachado se usa la de Parts.CROUCH_HEIGHT.
var _half_extents: Vector2 = Vector2(16, 24)

## Si está agarrado a una escalera.
##
## [b]Va por rollback y no derivado como el agachado.[/b] La diferencia es que
## esto decide si hay gravedad: si el cliente y el servidor no coincidieran en
## este booleano para el mismo tick, uno tendría al personaje trepando y el otro
## cayéndose, y ninguna corrección posterior arregla dos trayectorias distintas.
## El agachado, en cambio, solo cambia el alto de la caja y se autocorrige al
## tick siguiente.
var on_ladder: bool = false

const Climbing := preload("res://scripts/climbing.gd")
const Capsules := preload("res://scripts/capsule_travel.gd")
const Level := preload("res://scripts/level.gd")
const Jetpack := preload("res://scripts/jetpack.gd")
const JETPACK_RIG: PackedScene = preload("res://scenes/jetpack_rig.tscn")

## Si lleva un jetpack puesto, y cuánto combustible le queda en segundos.
##
## [b]Los dos van por rollback, igual que `on_ladder`.[/b] Deciden si hay
## gravedad o empuje, así que el cliente y el servidor tienen que coincidir para
## el mismo tick: si no, uno tendría al personaje volando y el otro cayéndose, y
## eso ninguna corrección posterior lo arregla.
##
## Que sean estado de rollback tiene una consecuencia: **no se pueden escribir
## desde afuera de la simulación**. Levantar uno lo decide el servidor fuera del
## tick, así que se agenda en `_pickup_pending` y lo aplica `_rollback_tick`, el
## mismo camino que usa el respawn.
var has_jetpack: bool = false:
	set(value):
		if value == has_jetpack:
			return

		has_jetpack = value
		# El setter corre en cada restauración del rollback, así que solo se toca
		# el dibujo cuando el valor cambia de verdad.
		if is_node_ready():
			_refresh_jetpack()

var jetpack_fuel: float = 0.0

## Levantó uno y hay que aplicarlo en el próximo tick simulado. Lo pone el
## servidor; ver arriba por qué no se aplica en el acto.
var _pickup_pending: bool = false

## Si este tick el jetpack está empujando. Es derivado y solo mueve el fuego: no
## viaja ni por estado ni por rollback, cada máquina lo saca del mismo input.
var _thrusting: bool = false

## Zonas de agarre del escenario, en coordenadas de mundo.
##
## Se leen una vez: son geometría estática, idéntica en todas las máquinas, así
## que cada peer llega solo a la misma conclusión sin que nada viaje por red. Es
## el mismo argumento por el que el impacto contra una pared tampoco se avisa.
var _ladders: Array[Rect2] = []

## Ticks que faltan para poder volver a usar una cápsula. Mientras no se suelte la tecla
## no baja de 1: dejarla apretada no hace ir y venir.
##
## Es estado de rollback, igual que `on_ladder`: decide dónde está el cuerpo.
var capsule_wait: int = 0

const CAPSULE_WAIT: int = 45

## Zona y salida de cada cápsula del escenario, leídas una vez como las escaleras.
var _capsule_rects: Array[Rect2] = []
var _capsule_exits: Array[Vector2] = []

## Lo último que se mostró, para darse cuenta de un salto. Solo dibujo.
var _shown_wait: int = 0
var _shown_at: Vector2 = Vector2.ZERO

## Si el último tick simulado tenía piso debajo. **Solo para el dibujo**: lo pone
## `_apply_gravity`, que ya lo consulta, y lo lee el rig para elegir entre el ciclo
## de paso y la pose de salto. La simulación no lo usa — sigue preguntándole a
## física en cada lugar donde la respuesta tiene que ser exacta.
var _grounded_draw: bool = true

## Si este tick está agachado. Es un valor **derivado**: se recalcula en cada
## tick a partir del input y de la posición, así que no va por red ni por
## rollback. Lo que viaja es el pedido (Input:crouch), y cada máquina llega a la
## misma conclusión.
var _crouched: bool = false

## Historial de la postura, indexado igual que el de posiciones. Sin esto la
## compensación de lag rebobinaría un hitbox de pie sobre un jugador que estaba
## agachado, y un tiro que pasó por arriba de su cabeza contaría como impacto.
var _history_crouched: PackedByteArray

@onready var _collider: CollisionShape2D = $CollisionShape2D


@onready var input: PlayerInput = $Input
@onready var weapon: Weapon = $Weapon
@onready var _rollback: RollbackSynchronizer = $RollbackSynchronizer
@onready var _state_sync: StateSynchronizer = $StateSynchronizer
@onready var _interpolator: TickInterpolator = $TickInterpolator
@onready var _visuals: Node2D = $Visuals
@onready var _rig: PlayerRig = $Visuals/Rig
@onready var _health_bar: ColorRect = $Visuals/HealthBar
@onready var _camera: Camera2D = $Visuals/Camera2D

## Mide el tamaño y la frecuencia de las correcciones (flag --diag).
var _diag: bool = OS.get_cmdline_user_args().has("--diag")
var _diag_count: int = 0
var _diag_total: float = 0.0
var _diag_max: float = 0.0
var _diag_since: int = 0

## Mayor desplazamiento del dibujo entre dos cuadros: es literalmente el tirón
## que percibe el ojo. A 420 px/s y 60 fps, lo normal son ~7 px.
var _diag_render_max: float = 0.0

## Mayor desfasaje que llegó a aplicarse. Si queda en 0 mientras hay
## correcciones, el disimulo no se está aplicando.
var _diag_offset_max: float = 0.0
var _last_rendered: Vector2 = Vector2.ZERO
var _has_rendered: bool = false

## Correcciones que ocurrieron en el aire y tocando una pared. Sirve para saber
## si el contacto con el escenario tiene algo que ver o no.
var _diag_air: int = 0
var _diag_wall: int = 0

## Cuánto se movió el mundo en pantalla por causas que **no** son el jugador
## moviéndose. Es la medida directa de "se me sacude todo": si la cámara se
## desplaza más de lo que se desplazó el cuerpo, esa diferencia es escenario
## deslizándose solo.
var _diag_world_max: float = 0.0
var _last_camera: Vector2 = Vector2.ZERO
var _last_true: Vector2 = Vector2.ZERO

## Profundidad máxima del rollback, en ticks.
var _diag_depth_max: int = 0

## Si este proceso dibuja algo. Un servidor dedicado no, y entonces **no tiene
## por qué gastar un solo ciclo en el rig, el disimulo de correcciones ni las
## partículas**.
##
## [b]Medido, y era el problema.[/b] Sin esta separación el servidor aplicaba la
## pose completa del personaje dos veces por jugador y por tick —una por el
## apuntado y otra por el ciclo de trepado— más las partículas del jetpack de
## cada uno. En la instancia de Oracle eso alcanzaba para no llegar a los 60
## ticks/s con diez jugadores: el build anterior a las armas sostenía el ritmo sin
## una sola caída y este bajaba de diez bots a tres en cien segundos. Cuando el
## servidor se atrasa del reloj compartido, netfox corrige sin parar y el juego se
## rompe entero — teletransportes, balas que doblan, objetos que se levantan solos.
## [b]No alcanza con preguntar si hay pantalla.[/b] Un servidor dedicado arrancado
## sin `--headless` tiene pantalla y no tiene a nadie mirando, y con la pregunta vieja
## se ponía a dibujar poses, tirar casquillos y crear nodos de audio para los seis
## jugadores de la partida. Ver [Presentation].
var _draws: bool = Presentation.enabled()

## Apaga el disimulo de correcciones (flag --no-smoothing), para medir el antes.
var _no_smoothing: bool = OS.get_cmdline_user_args().has("--no-smoothing")


func _ready() -> void:
	# El nodo se llama igual que el id de su dueño. El estado (posición,
	# velocidad, vida) lo sigue mandando el servidor; lo único que aporta el
	# cliente es su input.
	var peer_id := name.to_int()
	# Los bots tienen id negativo: no hay peer detrás, así que su input lo genera
	# y lo manda el servidor como el de cualquier otra cosa que le pertenece.
	input.set_multiplayer_authority(1 if peer_id < 0 else peer_id)
	if not bot_profile.is_empty():
		input.profile = bot_profile

	# Se configura por código y no en la escena porque root es una referencia a
	# un nodo, que el .tscn solo puede guardar como ruta relativa frágil.
	_rollback.root = self
	_rollback.state_properties = STATE_PROPERTIES
	_rollback.input_properties = INPUT_PROPERTIES

	# Sin esto el servidor deja de simular al personaje en cualquier tick cuyo
	# input todavía no llegó — y como el input siempre viaja una latencia de ida,
	# eso es casi todos. El resultado es que el servidor va un RTT atrasado y
	# corrige al cliente sin parar. Con prediction activada repite el último
	# input conocido, que es lo que el jugador venía haciendo.
	_rollback.enable_prediction = true
	# A quién se le manda el input de este personaje. Encendido —el valor de
	# fábrica de netfox— va a todos los peers, que es lo que permite al cliente
	# extrapolar a los demás y también lo que multiplica el tráfico por la
	# cantidad de gente. Ver [Netcode.input_broadcast].
	_rollback.enable_input_broadcast = Netcode.input_broadcast()
	_rollback.process_settings()

	_state_sync.root = self
	_state_sync.properties = SYNCED_PROPERTIES
	_state_sync.process_settings()

	_interpolator.root = self
	_interpolator.properties = INTERPOLATED_PROPERTIES
	_interpolator.process_settings()

	var tint := color_for_peer(peer_id)
	_rig.set_player_color(tint)
	# El aura lleva el color del jugador: con el mapa a oscuras es lo que hace
	# que un personaje se distinga del fondo y de los demás.
	# Casi blanca: más cargada teñía también el metal gris y el personaje quedaba de
	# un solo color, sin formas.
	$Visuals/Aura.color = tint.lightened(0.72)
	_refresh_weapon()
	_refresh_jetpack()
	_grant_cmdline_arsenal.call_deferred()
	_request_cmdline_weapon.call_deferred()
	_request_cmdline_jetpack.call_deferred()

	# La cámara solo se enciende en la máquina del dueño; los demás personajes
	# traen la suya apagada. En un servidor dedicado no se enciende ninguna.
	if peer_id == multiplayer.get_unique_id():
		var camera: Camera2D = $Visuals/Camera2D
		camera.enabled = true
		camera.make_current()
		_apply_camera_limits(camera)

	var shape := _collider.shape as RectangleShape2D
	if shape != null:
		_half_extents = shape.size * 0.5
		# El .tscn guarda una sola RectangleShape2D y Godot la comparte entre todas
		# las instancias de la escena: agacharse achataría a todos los jugadores a
		# la vez. Cada personaje necesita la suya para poder cambiarla.
		_collider.shape = shape.duplicate()

	_history_positions.resize(HISTORY_TICKS)
	_history_ticks.resize(HISTORY_TICKS)
	_history_ticks.fill(-1)
	_history_crouched.resize(HISTORY_TICKS)

	_history_aims.resize(HISTORY_TICKS)
	_history_aim_ticks.resize(HISTORY_TICKS)
	_history_aim_ticks.fill(-1)

	_sim_positions.resize(HISTORY_TICKS)
	_sim_ticks.resize(HISTORY_TICKS)
	_sim_ticks.fill(-1)

	# Si alguien sube history_limit por encima del anillo, los slots vuelven a
	# colisionar y las correcciones profundas dejan de detectarse en silencio.
	# Es un fallo que no se ve en ninguna prueba local: hace falta jitter real.
	if NetworkRollback.history_limit >= HISTORY_TICKS:
		push_error(
			"HISTORY_TICKS (%d) tiene que ser mayor que netfox/rollback/history_limit (%d)"
			% [HISTORY_TICKS, NetworkRollback.history_limit]
		)

	_collect_level()

	NetworkRollback.after_loop.connect(_on_rollback_after_loop)

	# Que _process corra después del TickInterpolator (prioridad 0): él escribe
	# la posición interpolada del cuadro, y el desfasaje visual tiene que
	# aplicarse sobre ese valor, no sobre el del cuadro anterior.
	process_priority = 100

	# Efectos del arma. Se conectan para todos los personajes y no solo para el
	# propio: el fogonazo de un rival es la mitad de la información que uno tiene
	# en un tiroteo. Un servidor dedicado no dibuja nada, así que ni se molesta.
	if _draws:
		weapon.fired.connect(_on_weapon_fired)
		# Los golpes de la recarga los avisa el rig y no el arma: el arma sabe
		# cuándo empieza y cuándo termina, pero cuándo sale el cargador es un
		# instante de la animación (ver reload_choreography.gd).
		#
		# Las dos se cuelgan solo si la capa nueva está encendida: con
		# `--sin-efectos` no hay pisadas ni golpes de recarga, y entonces tampoco hay
		# rayos de pisada ni nodos de audio. Ver [Presentation.extras].
		if Presentation.extras():
			_rig.reload_beat.connect(_on_reload_beat)
			_rig.footstep.connect(_on_footstep)

	# Un servidor dedicado no dibuja: nada de lo que hace _process le sirve, y
	# ejecutarlo por jugador y por cuadro es justo lo que lo sacaba del ritmo.
	set_process(_draws)

	# El arma se maneja por tick de red y no dentro del rollback: un disparo es
	# un evento único, re-simularlo dispararía varias veces la misma bala.
	NetworkTime.on_tick.connect(_on_network_tick)
	NetworkTime.after_tick.connect(_record_position)


func _process(delta: float) -> void:
	_health_bar.size.x = HEALTH_BAR_WIDTH * clampf(float(health) / Tuning.max_health, 0.0, 1.0)

	_visual_error = Smoothing.decay(_visual_error, delta)
	_visuals.position = Vector2.ZERO if _no_smoothing else _visual_error

	# Red de seguridad: con la espera en 0 la muerte puede no llegar a verse como
	# estado, y sin esa transición nadie devolvería la cámara.
	if _camera.top_level and not dead:
		_held_seconds += delta
		if _held_seconds > HOLD_TIMEOUT:
			_release_view()

	if _diag and input.is_multiplayer_authority():
		var rendered := _visuals.global_position
		var camera := $Visuals/Camera2D as Camera2D
		var center: Vector2 = camera.get_screen_center_position() if camera != null else rendered

		if _has_rendered:
			_diag_render_max = maxf(_diag_render_max, rendered.distance_to(_last_rendered))
			# Lo que se movió la cámara menos lo que se movió el cuerpo. Si el
			# jugador camina, las dos cosas se mueven igual y esto da ~0; lo que
			# queda es mundo deslizándose por su cuenta.
			var slide := (center - _last_camera) - (position - _last_true)
			_diag_world_max = maxf(_diag_world_max, slide.length())

		_last_rendered = rendered
		_last_camera = center
		_last_true = position
		_has_rendered = true
		_diag_offset_max = maxf(_diag_offset_max, _visual_error.length())


## Si este personaje es el de la persona sentada en esta máquina.
##
## [b]No alcanza con preguntar por la autoridad del input.[/b] Los bots los
## maneja el servidor, así que en la máquina que hostea
## `input.is_multiplayer_authority()` contesta **true para todos los bots
## también**. Con la partida llena eso son once personajes escuchando el teclado,
## y como el input no manejado se reparte de abajo hacia arriba del árbol —y los
## bots se agregan después—, el que atendía la tecla era siempre un bot: se
## cambiaba el arma a sí mismo y la consumía con `set_input_as_handled()`. El
## síntoma era que las teclas 1..6 no hacían nada, pero solo con bots en la
## partida.
##
## El nombre del nodo es el id de su dueño, así que compararlo contra el id
## propio es la pregunta exacta. Los bots tienen id negativo y no pueden
## coincidir nunca, y un servidor dedicado no tiene personaje propio y no
## contesta que sí para ninguno.
func is_local_player() -> bool:
	return name.to_int() == multiplayer.get_unique_id()


## Cambio de arma con las teclas: la 1 es la pistola y las que siguen, los lugares. Se le
## pide al servidor, que decide.
func _unhandled_key_input(event: InputEvent) -> void:
	if not is_local_player() or Controls.paused:
		return

	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return

	var slot := key.keycode - KEY_1 + 1
	if slot < 1 or slot > 9:
		return

	if _switch_to(Bolso.for_key(carried, Weapons.sidearm(), slot)):
		get_viewport().set_input_as_handled()


## La rueda del mouse pasa de arma. Con joystick, RB y la cruceta a los costados; para
## arriba va a la pistola y para abajo a la última de las otras.
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_pressed() or not is_local_player() or Controls.paused:
		return

	var index := -1
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_DOWN: index = _next_weapon(1)
			MOUSE_BUTTON_WHEEL_UP: index = _next_weapon(-1)
	elif event is InputEventJoypadButton:
		match event.button_index:
			JOY_BUTTON_RIGHT_SHOULDER: index = _next_weapon(1)
			JOY_BUTTON_DPAD_LEFT: index = _next_weapon(-1)
			JOY_BUTTON_DPAD_UP: index = Weapons.sidearm()
			JOY_BUTTON_DPAD_DOWN: index = Bolso.at(carried, swap_place())

	if _switch_to(index):
		get_viewport().set_input_as_handled()


func _next_weapon(step: int) -> int:
	return Bolso.cycle(carried, Weapons.sidearm(), _weapon_on_the_way(), step)


## Pide [param index] si la tiene. Devuelve si había algo que atender.
func _switch_to(index: int) -> bool:
	if not owns(index):
		return false
	if index != _weapon_on_the_way():
		_asked_weapon = index
		_asked_tick = NetworkTime.tick
		_ask_for_weapon(index)

	return true


## La última pedida, mientras la respuesta del servidor puede estar en viaje. Pasando de a
## una, dos toques rápidos partirían los dos de la misma y el segundo se perdería.
const ASK_TICKS: int = 20
var _asked_weapon: int = 0
var _asked_tick: int = -ASK_TICKS


func _weapon_on_the_way() -> int:
	if NetworkTime.tick - _asked_tick < ASK_TICKS and owns(_asked_weapon):
		return _asked_weapon

	return weapon_index


## El host también juega, y un RPC a uno mismo no está permitido: en ese caso se
## equipa directo, que es exactamente lo que haría el servidor al recibirlo.
func _ask_for_weapon(slot: int) -> void:
	if multiplayer.is_server():
		equip(slot)
		return

	request_weapon.rpc_id(1, slot)


## Absorbe la corrección del rollback recién terminado.
##
## El cuerpo ya está en la posición autoritativa —eso no se toca, es la que vale
## para colisiones y disparos—; lo que se hace es arrancar el dibujo desde donde
## el jugador lo venía viendo y dejarlo alcanzar al cuerpo en un par de cuadros.
## Es la diferencia entre un tirón y un deslizamiento.
func _on_rollback_after_loop() -> void:
	_absorb_correction()
	_notice_jump()


## Corta el dibujo cuando el cuerpo saltó, en vez de barrer el mapa entre dos ticks.
##
## [b]Se mira el resultado del bucle y no el tick del viaje.[/b] Un cliente puede no
## simular nunca ese tick —le llega el estado del servidor ya del otro lado— y el propio
## puede rehacerlo varias veces. Así el efecto sale una vez y sale siempre.
func _notice_jump() -> void:
	var travelled := capsule_wait > _shown_wait + CAPSULE_WAIT / 2
	# Un viaje predicho que el servidor no reconoció también es un salto, de vuelta.
	var jumped := travelled or position.distance_to(_shown_at) > Smoothing.SNAP_LIMIT
	_shown_wait = capsule_wait
	_shown_at = position
	if not jumped or dead:
		return

	_interpolator.teleport()
	if not _draws:
		return

	_visual_error = Vector2.ZERO
	_visuals.position = Vector2.ZERO
	if is_local_player() and not _camera.top_level:
		_camera.reset_smoothing()
	if travelled:
		_show_travel()


## El destello y el sonido, en las dos puntas: quien está cerca de cualquiera se entera.
func _show_travel() -> void:
	var level: Level = _game().get("level")
	var arrived := Capsules.nearest(_capsule_exits, position)
	var all := level.capsules() if level != null else []
	for index: int in [arrived, Capsules.partner(arrived, all.size())]:
		if index >= 0 and index < all.size():
			all[index].flash()
			AUDIO.play(_effects_parent(), all[index].exit_point(), AUDIO.LOOT, &"teletransporte")


func _absorb_correction() -> void:
	var correction := _pending_correction
	_pending_correction = Vector2.ZERO

	# Por debajo de un píxel es ruido de punto flotante, no algo que se vea.
	var size := correction.length()
	if size < 1.0:
		return

	# El techo lo pone absorb() sobre el desfasaje **acumulado**, no sobre cada
	# corrección por separado. Sin eso una ráfaga las sumaba y el dibujo quedaba
	# cientos de píxeles atrás del cuerpo, con la cámara colgando de él: se veía
	# como el personaje trabado contra una plataforma. Aparecía justo al chocar
	# de costado saltando porque ahí es donde cliente y servidor más divergen —
	# unos pocos píxeles deciden si enganchás el borde o resbalás.
	_visual_error = Smoothing.absorb(_visual_error, correction)

	_report_correction(size)


## [param _is_fresh] es [code]true[/code] solo en el tick nuevo; en cualquier tick
## que el rollback esté rehaciendo llega en [code]false[/code].
##
## [b]NO se puede usar para gatear lo que se agenda desde afuera. Ya se probó y
## rompe el jetpack.[/b] La idea suena bien: `_respawn_to` y `_pickup_pending` se
## consumen hoy en el **primer** tick que procesa el bucle, que está en el pasado,
## así que el servidor graba y transmite estado de ticks ya confirmados. Gatearlos
## con `is_fresh` parece arreglarlo.
##
## No lo arregla: lo rompe. El tick fresco es el **último** del bucle. Al frame
## siguiente el rollback vuelve a arrancar desde un tick anterior, restaura
## `has_jetpack = false` del historial y re-simula hacia adelante — y como la
## bandera ya se consumió, no se vuelve a aplicar nunca. El jetpack se levantaba
## y desaparecía en el mismo suspiro. Medido con servidor dedicado y un cliente
## real: `give_jetpack` en el tick 3451, aplicado con `is_fresh` en 3451, y sin
## jetpack en el `netcheck` de 3480.
##
## El código de abajo funciona por el motivo opuesto: aplicar en el tick más
## viejo hace que el valor se propague por todo el bucle y quede grabado.
##
## [b]La solución de verdad no es una guarda, es cambiar la representación:[/b] en
## vez de una bandera de una sola vez, guardar **el tick** del evento y aplicarlo
## siempre que la re-simulación pase por él. Eso es idempotente bajo rollback y no
## reescribe nada anterior al evento. No está hecho, y no se hace sin medir.
##
## [b]Y no se puede comprobar con `check_jetpack`:[/b] esa prueba corre en un
## listen server sin clientes, donde el bucle de rollback es de un solo tick y el
## tick más viejo **es** el fresco. Los dos caminos pasan. Hace falta un servidor
## dedicado con un cliente de verdad.
func _rollback_tick(delta: float, tick: int, _is_fresh: bool) -> void:
	# Un personaje que se está yendo puede seguir recibiendo ticks: netfox lo
	# tiene registrado hasta el final del frame, pero su cuerpo ya perdió el
	# espacio de física. Consultar física en ese estado no es un error
	# recuperable — se manifiesta como "body->get_space() is null" y llegó a
	# cerrar el cliente de golpe al reconectarse.
	if not is_inside_tree() or is_queued_for_deletion():
		return

	# El sincronizador escribe position directamente al re-simular, así que el
	# servidor de física puede tener una transform vieja.
	force_update_transform()

	# Sin gatear por `_is_fresh`: ver la nota de la firma, donde está medido por qué
	# esa guarda rompe el jetpack y por qué acá hace falta el tick más viejo.
	if _respawn_to != null:
		position = _respawn_to
		velocity = Vector2.ZERO
		_respawn_to = null
		# El jetpack se pierde al morir. Sin eso, a los pocos minutos lo tendrían
		# todos y los que aparecen en el mapa dejarían de ser un objetivo por el
		# que valga la pena pelear.
		has_jetpack = false
		jetpack_fuel = 0.0
		capsule_wait = 0
		_stop_healing()
		force_update_transform()
		# El dibujo tiene que cortar acá, no barrer. El TickInterpolator interpola
		# la posición entre el tick anterior y este, y sin avisarle, un salto de
		# mil y pico de píxeles se dibuja como el personaje cruzando el mapa a
		# toda velocidad —con la cámara colgada de él—. netfox trae `teleport()`
		# justamente para esto y no se estaba llamando en ningún lado.
		_interpolator.teleport()
		# El anillo tiene que seguir registrando dónde quedó el cuerpo aunque este
		# tick no simule nada: es lo único que detecta correcciones, y con tres
		# segundos de muerte (180 ticks contra un anillo de 128) se vencía entero.
		# Las primeras correcciones después de volver se mostraban crudas, justo
		# cuando el jugador está mirando.
		_note_resimulation(tick)
		return

	# Levantado en el tick anterior: se aplica adentro de la simulación porque es
	# estado de rollback. Ver `has_jetpack`.
	if _pickup_pending:
		_pickup_pending = false
		has_jetpack = true
		jetpack_fuel = Tuning.jetpack_fuel

	# Un muerto no se mueve ni le pega la gravedad: se queda quieto en el punto
	# de aparición, oculto, hasta que le toque volver. Sin esto se caería del
	# borde durante la espera y reaparecería en cualquier lado.
	if dead:
		velocity = Vector2.ZERO
		_stop_healing()
		_note_resimulation(tick)
		return

	# Primero: decide a qué velocidad se mueve y si puede saltar.
	_resolve_heal()

	_resolve_capsule()

	# Antes que nada: decide si este tick se trepa o se camina, y las dos cosas
	# son excluyentes.
	_resolve_ladder()

	if on_ladder:
		_apply_climb()
	else:
		# Antes de la gravedad y del movimiento: cambia la caja de colisión, y todo
		# lo que sigue en este tick tiene que usar la nueva.
		_resolve_crouch()

		_apply_gravity(delta)
		_apply_movement(delta)

	# move_and_slide() usa el delta de física del motor, que no tiene por qué
	# coincidir con el tick de red. physics_factor compensa la diferencia.
	velocity *= NetworkTime.physics_factor
	move_and_slide()
	velocity /= NetworkTime.physics_factor

	if on_ladder:
		_hold_to_ladder()

	# Cuántos ticks atrás está rehaciendo netfox. Es la medida directa de cuánto
	# pasado hay que reescribir en cada corrección: si esto es grande, el estado
	# del servidor está llegando viejo, y no hay suavizado que arregle eso.
	if _diag and input.is_multiplayer_authority():
		_diag_depth_max = maxi(_diag_depth_max, NetworkTime.tick - tick)

	_note_resimulation(tick)


## Viaja a la cápsula de la otra punta si se apretó la tecla parado en una.
##
## Corre adentro de la simulación y solo mira input y estado de rollback, así que el que
## la usa la ve responder en el acto y el servidor llega solo al mismo lugar.
func _resolve_capsule() -> void:
	if capsule_wait > 0:
		capsule_wait = maxi(capsule_wait - 1, 1 if input.interact else 0)
		return
	if not input.interact or is_healing():
		return

	var target := Capsules.partner(capsule_here(), _capsule_exits.size())
	if target == -1:
		return

	position = _capsule_exits[target]
	velocity = Vector2.ZERO
	on_ladder = false
	capsule_wait = CAPSULE_WAIT
	force_update_transform()


## Número de la cápsula en la que está parado, o -1.
func capsule_here() -> int:
	return Climbing.ladder_at(_capsule_rects, position)


## Avanza la curación, la empieza o la corta. Soltar la tecla empieza de cero.
##
## La vida y las cantidades no son estado de rollback, así que solo se miran al empezar:
## una vez en marcha, rehacer un tick viejo da lo mismo aunque ya se haya gastado.
func _resolve_heal() -> void:
	if heal_kind != Curas.NONE and input.heal == heal_kind:
		heal_ticks = mini(heal_ticks + 1, Curas.ticks(heal_kind))
		return

	_stop_healing()
	if heal_count(input.heal) > 0 and health < roundi(Tuning.max_health):
		heal_kind = input.heal
		heal_ticks = 1


func _stop_healing() -> void:
	heal_kind = Curas.NONE
	heal_ticks = 0


func is_healing() -> bool:
	return heal_kind != Curas.NONE and heal_ticks < Curas.ticks(heal_kind)


func heal_progress() -> float:
	return float(heal_ticks) / Curas.ticks(heal_kind) if heal_kind != Curas.NONE else 0.0


## Cuántos ticks de más se le perdonan a un disparo hecho justo al empezar a curarse.
const HEAL_SHOT_GRACE: int = 3


## Si en [param tick] ya se estaba curando. Lo usa el servidor para rechazar un disparo
## que un cliente bien portado no habría hecho; un tiro anterior que llega tarde, vale.
func was_healing_at(tick: int) -> bool:
	return is_healing() and tick > NetworkTime.tick - heal_ticks + HEAL_SHOT_GRACE


func heal_count(kind: int) -> int:
	match kind:
		Curas.SYRINGE: return syringes
		Curas.MEDKIT: return medkits

	return 0


func can_carry(kind: int) -> bool:
	return heal_count(kind) < Curas.limit(kind)


## Le da una curación. Solo el servidor.
func receive_heal(kind: int) -> void:
	if multiplayer.is_server() and can_carry(kind):
		_add_heal(kind, 1)


## Le da hasta [param amount] granadas y devuelve cuántas le entraron. Solo el servidor.
func receive_grenades(amount: int, kind: int = Tipos.FRAG) -> int:
	# El tope es entre todos los tipos.
	var fits := clampi(amount, 0, maxi(0, int(Tuning.grenade_max) - Tipos.total(grenade_bag)))
	if not multiplayer.is_server():
		return 0

	grenade_bag = Tipos.add(grenade_bag, kind, fits)
	return fits


func is_burning() -> bool:
	return not dead and burn_until > NetworkTime.tick


## Si se lo está dibujando apoyado en el piso. En una escalera no.
func stands() -> bool:
	return _grounded_draw and not on_ladder


## Le cuelga algo que se dibuja encima suyo y lo sigue.
func wear(node: Node2D) -> void:
	_visuals.add_child(node)


## El brazo tirando una granada.
func show_throw(seconds: float) -> void:
	_rig.swing(seconds)


func _add_heal(kind: int, amount: int) -> void:
	if kind == Curas.MEDKIT:
		medkits += amount
	else:
		syringes += amount


## Cobra la curación que se terminó de aplicar. Solo el servidor, y afuera del rollback:
## la vida no se puede re-simular.
func _settle_heal() -> void:
	if heal_kind == Curas.NONE or is_healing():
		_heal_paid = false
		return
	if _heal_paid:
		return

	_heal_paid = true
	if heal_count(heal_kind) <= 0:
		return

	_add_heal(heal_kind, -1)
	health = Curas.healed(heal_kind, health)
	var loot: Node = _game().get("loot")
	if loot != null:
		loot.announce_heal(self, heal_kind)


## Si este tick ya se había simulado antes, netfox lo está rehaciendo porque
## llegó una corrección del servidor. La diferencia contra el valor anterior es
## exactamente el salto que el jugador ve en pantalla.
##
## Se guarda el del tick más alto y no se acumulan todos: dentro de un mismo
## rollback se rehacen varios ticks seguidos, pero lo que se muestra es el
## último, así que sumarlos multiplicaría la corrección.
func _note_resimulation(tick: int) -> void:
	var slot := posmod(tick, HISTORY_TICKS)
	if _sim_ticks[slot] == tick:
		_pending_correction = position - _sim_positions[slot]

	_sim_positions[slot] = position
	_sim_ticks[slot] = tick


func _on_network_tick(_delta: float, tick: int) -> void:
	# Se graba antes de disparar: fire() resuelve en este mismo tick y necesita
	# poder consultarlo.
	var slot := posmod(tick, HISTORY_TICKS)
	_history_aims[slot] = input.aim
	_history_aim_ticks[slot] = tick

	# Los callbacks de NetworkTime siguen llegando hasta que el nodo se libera de
	# verdad, al final del frame. Tocar hijos que ya no están es un cierre
	# inesperado esperando a pasar.
	if not is_inside_tree() or is_queued_for_deletion():
		return

	if dead:
		# El servidor es el único que decide cuándo vuelve; los demás lo reciben
		# por el estado sincronizado, igual que la vida.
		if multiplayer.is_server() and tick >= respawn_tick:
			respawn()
		# Muerto no se apunta, no se dispara y no se recarga. Sin este corte, el
		# cargador seguiría corriendo mientras se espera y volver a la vida con
		# una recarga ya empezada es exactamente lo que no se quiere.
		return

	if multiplayer.is_server():
		_settle_heal()

	# El aim está replicado, así que todos los peers giran el arma igual y el
	# servidor puede comparar de dónde dice cada cliente que salió la bala.
	weapon.rotation = input.aim.angle()
	# El arma baja con el cuerpo: si no, agachado las balas saldrían de la altura
	# de un personaje de pie y el tiro no coincidiría con lo que se ve. El
	# desplazamiento es chiquito y entra de sobra en distance_threshold.
	weapon.position.y = Parts.CROUCH_DROP if _crouched else 0.0

	# El brazo del arma se dibuja con el retroceso encima, así patea en pantalla y
	# se ve para dónde está saliendo el tiro. Lo que no cambia es `input.aim`: la
	# mira y el cursor siguen donde el jugador los puso, y para qué lado mira el
	# personaje también se deriva del apuntado limpio — si no, disparar recto
	# arriba lo daría vuelta, porque ahí unos pocos grados deciden el lado.
	if _draws:
		var healing := heal_kind if is_healing() else Curas.NONE
		if healing != _drawn_heal:
			_drawn_heal = healing
			_refresh_hand()
		if healing != Curas.NONE:
			# Con las manos ocupadas no apunta: se mira lo que se está poniendo.
			_rig.set_aim(Vector2(-1.0 if input.aim.x < 0.0 else 1.0, HEAL_AIM_DROP))
		else:
			_rig.set_aim(input.aim, weapon.visual_recoil(input.aim))
		_rig.set_crouched(_crouched)
		# El ciclo de trepado sale de la altura, no de un reloj: así se detiene
		# solo cuando el jugador suelta la tecla y se queda quieto en la escalera.
		_rig.set_climbing(on_ladder, position.y / 48.0)
		_rig.set_thrusting(_thrusting)
		# Caminar, correr, saltar y aterrizar salen de estas tres cosas y de nada
		# más. Las tres son estado de la simulación —replicado o derivado de él— así
		# que el rig llega a la misma pose para el personaje propio y para los
		# ajenos, sin que viaje un solo dato de animación.
		_rig.set_locomotion(velocity, _grounded_draw, Tuning.speed)
		# La recarga sale de WeaponState, que ya avanzó en todas las máquinas con el
		# mismo input y los mismos ticks: por eso la recarga de un rival se ve igual
		# en todas las pantallas sin replicar un dato de animación. Se pregunta en
		# consultas sueltas y no en un diccionario para no asignar nada por tick.
		#
		# Qué coreografía le toca se decide acá y no en el rig: depende de la
		# munición —si quedó en seco, si es el último cartucho— y el rig no mira el
		# cargador. Solo se resuelve mientras haya una recarga en curso; el resto del
		# tiempo no hay nada que elegir.
		var reloading := weapon.reload_active() and Presentation.extras()
		_rig.set_reloading(
			reloading,
			weapon.reload_progress(),
			weapon.reload_stage_seconds(),
			Choreo.stage_style(
				weapon_def(), weapon.reload_last_stage(), weapon.reload_from_empty()
			) if reloading else &""
		)

	# El cargador y la recarga avanzan en todas las máquinas, con el mismo input
	# y los mismos ticks. El servidor sigue siendo el que decide si un disparo
	# existe: ver la cabecera de weapon.gd.
	weapon.advance_state(tick)
	if is_healing():
		weapon.state.cancel_reload()
	else:
		weapon.request_reload(tick, input.reload)

	if input.is_multiplayer_authority():
		weapon.try_fire(input.shoot)


## Cuánto baja los brazos al curarse.
const HEAL_AIM_DROP: float = 0.7

const MUZZLE_FLASH := preload("res://scripts/muzzle_flash.gd")
const CASING := preload("res://scripts/shell_casing.gd")
const MAGAZINE := preload("res://scripts/magazine_drop.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")
const Choreo := preload("res://scripts/reload_choreography.gd")


## Todo lo que se ve y se escucha de un disparo: el fogonazo en el caño, el
## casquillo saltando y el estampido.
##
## El fogonazo sale del rig y no del nodo Weapon a propósito: Weapon es simulación
## y vive fuera de Visuals, así que durante una corrección está en otro lugar que
## el arma que el jugador ve. El fogonazo es puro dibujo y tiene que salir del caño
## dibujado, por el mismo motivo por el que la bala arranca con `visual_offset`.
##
## Corre en todas las máquinas que dibujan y para **todos** los personajes, no solo
## para el propio: ver el fogonazo de un rival es la mitad de la información que
## uno tiene en un tiroteo. Un servidor dedicado no conecta esta señal.
func _on_weapon_fired(def: Dictionary, _tick: int) -> void:
	if not is_inside_tree():
		return

	if def["melee"]:
		_on_strike(def)
		return

	if def["flame_radius"] > 0.0:
		_on_flame(def)
		return

	var barrel := _rig.muzzle_position()
	var angle := input.aim.rotated(weapon.visual_recoil(input.aim))
	var scale_hint := float(def["sprite_size"].x)

	var flash := MUZZLE_FLASH.new()
	_rig.effects_root().add_child(flash)
	flash.setup(barrel, angle.angle(), scale_hint)

	# El casquillo, en cambio, **no** cuelga del rig: tiene que quedarse donde cayó
	# y no irse caminando con el que disparó. Va al mismo contenedor que las balas y
	# las explosiones, que es lo que se limpia al salir de la partida.
	if def["casing"]:
		CASING.spawn(_effects_parent(), barrel, angle, scale_hint, String(def.get("id", "")))

	# El disparo suena desde el personaje y no desde el caño: son 40 px de
	# diferencia contra 2200 de alcance, o sea nada, y el caño se mueve con el
	# retroceso mientras el sonido ya salió.
	#
	# [b]Cada arma tiene su propio archivo, al revés que la recarga.[/b] El tono
	# derivado del tamaño alcanza para diferenciar mecanismos, pero no disparos: una
	# escopeta no es una pistola en grave. Ver la nota en WeaponAudio.PITCH_HIGH.
	if Presentation.extras():
		AUDIO.play(_effects_parent(), global_position, AUDIO.SHOT, AUDIO.FIRE, def)


const CHORRO := preload("res://scripts/fuego/chorro.gd")

var _jet: CHORRO = null


## Una llamarada más del lanzallamas: mantiene el chorro, que es uno solo y suena seguido.
func _on_flame(def: Dictionary) -> void:
	if not is_instance_valid(_jet):
		_jet = CHORRO.new()
		_jet.setup(self, _rig)
		_effects_parent().add_child(_jet)
	_rig.swing(0.0)
	_jet.feed(def)


const TAJO := preload("res://scripts/efectos/tajo.gd")


## Un golpe de arma de mano: el brazo revolea, el arco marca hasta dónde llega y suena.
func _on_strike(def: Dictionary) -> void:
	var swing := int(def["swing_ticks"])
	_rig.swing(swing * NetworkTime.ticktime)
	if swing > 0:
		var trail := TAJO.new()
		_rig.effects_root().add_child(trail)
		trail.position = Vector2(0.0, weapon.position.y)
		trail.setup(input.aim, float(def["melee_range"]), float(def["melee_arc_degrees"]))

	if Presentation.extras():
		AUDIO.play(_effects_parent(), global_position, AUDIO.SHOT, AUDIO.FIRE, def)


## Lo que se ve y se escucha de un golpe de la recarga.
##
## Los tres canales salen de la misma señal y cada uno atiende lo suyo: **el
## sonido** lo pide todo golpe que tenga un archivo con su nombre, **el cargador que
## cae** solo `mag_out`, y **el temblor** solo los golpes con una pieza metálica
## llegando al final de su recorrido. Es lo que hace que agregar un golpe a la
## coreografía sea gratis: si tiene sonido suena, y si no, no.
##
## El cargador sale del mismo lugar que el casquillo y no cuelga del personaje,
## porque algo que ya está en el piso tiene que quedarse donde cayó y no irse
## caminando con el que recargó.
func _on_reload_beat(beat: StringName) -> void:
	if not is_inside_tree():
		return

	var def := weapon_def()
	AUDIO.play(_effects_parent(), global_position, AUDIO.RELOAD, beat, def)

	if beat == Choreo.MAG_OUT and def["reload_drop_mag"]:
		MAGAZINE.spawn(
			_effects_parent(), _rig.mag_drop_position(), def, float(_rig.facing())
		)

	# Solo los golpes que son un impacto de verdad. Si temblara en todos, el temblor
	# dejaría de marcar nada y la recarga entera se volvería un zarandeo. Cuáles son
	# lo decide la coreografía, que es la dueña de los nombres.
	if beat in Choreo.IMPACTS:
		_shake_reload()


const RELOAD_SHAKE: ScreenShake = preload("res://resources/shake_reload.tres")


## Sacude la cámara con el golpe de la recarga.
##
## [b]Se le pide a la cámara que está mirando y se atenúa por distancia[/b], igual
## que la explosión (ver `Explosion._request_shake`). Eso resuelve solo el problema
## que parecía necesitar un "¿este soy yo?": la recarga propia ocurre donde está la
## cámara y se siente entera, y la de un rival a veinte metros no se siente. No hay
## una sola línea que pregunte de quién es el personaje, y el día que haya cámara
## de espectador funciona sin tocar nada.
func _shake_reload() -> void:
	var camera := get_viewport().get_camera_2d()
	if camera == null or not camera.has_method("play"):
		return

	camera.play(RELOAD_SHAKE, RELOAD_SHAKE.strength_at(
		global_position.distance_to(camera.get_screen_center_position())
	))


## Cuánto por debajo de los pies se busca el piso para saber qué se pisó, en píxeles.
##
## Corto: el personaje está apoyado, así que la superficie está a un par de píxeles.
## Con un rayo largo, saltando sobre una chapa se escucharían pasos de chapa mientras
## se cae hacia el concreto de abajo.
const STEP_PROBE: float = 8.0


## Una pisada: suena el material que hay abajo.
##
## Suena para todos los personajes, no solo el propio: escuchar de qué lado viene
## alguien es la información que hace que valga la pena que los pasos existan. Lo que
## los mantiene manejables con seis jugadores es la mezcla, no un filtro de quién es
## quién — ver la categoría `step` en weapon_audio.gd.
func _on_footstep() -> void:
	if not is_inside_tree():
		return

	var from := global_position + Parts.FEET
	var material := Surface.below(self, from, STEP_PROBE)

	AUDIO.play(
		_effects_parent(), from, AUDIO.STEP, material,
		{}, Surface.volume_db(material)
	)


## Dónde viven los efectos que se quedan en el mundo. Es el mismo contenedor que
## usan las balas (ver `Weapon._projectiles`) y las explosiones.
func _effects_parent() -> Node:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("Projectiles") if scene != null else null


## Con cuánto desfasaje se está dibujando este personaje ahora mismo.
##
## Lo consulta el arma para nacer sus balas del caño **dibujado** y no del
## simulado. Son dos puntos distintos cada vez que hay una corrección, y esa
## diferencia es lo que se ve como balas saliendo de cualquier lado.
func visual_offset() -> Vector2:
	return Vector2.ZERO if _no_smoothing else _visual_error


## Hacia dónde apuntaba en un tick dado. Si ya se perdió del historial cae en el
## aim actual, que es lo que hacía antes de tener historial.
func aim_at_tick(tick: int) -> Vector2:
	var slot := posmod(tick, HISTORY_TICKS)
	if _history_aim_ticks[slot] == tick:
		return _history_aims[slot]

	return input.aim


## Vuelca cada 600 ticks (10 s) cuántas correcciones hubo y de qué tamaño. Es la
## medida directa de lo que se ve como rubber-banding.
func _report_correction(size: float) -> void:
	if not _diag or not input.is_multiplayer_authority():
		return

	_diag_count += 1
	_diag_total += size
	_diag_max = maxf(_diag_max, size)

	# Con qué estaba en contacto al corregirse. Un 0 en aire y pared significa
	# que las correcciones no vienen del contacto con el escenario, y entonces
	# buscar ahí es perder el tiempo. Es la diferencia entre arreglar la causa y
	# arreglar la primera hipótesis.
	var airborne := not _is_grounded()
	if airborne:
		_diag_air += 1
	if _touching_wall():
		_diag_wall += 1

	# Las grandes se vuelcan una por una. El promedio esconde justo lo que
	# importa: una corrección de 300 px no es "el promedio de 50 con varianza",
	# es un evento con causa propia, y sin verlas sueltas no se sabe cuál.
	if size > 50.0:
		print("[corr] %.0f px · tick %d · %s · vel (%.0f, %.0f) · pared %s" % [
			size, NetworkTime.tick,
			"aire" if airborne else "piso",
			velocity.x, velocity.y,
			"si" if _touching_wall() else "no",
		])


func _flush_diagnostics(tick: int) -> void:
	if not _diag or not input.is_multiplayer_authority():
		return

	_diag_since += 1
	if _diag_since < 600:
		return

	print("[diag] %d corr (%d aire, %d pared) · media %.1f · max %.1f | ROLLBACK %d ticks | TIRON %.1f | OFFSET max %.1f | MUNDO max %.1f" % [
		_diag_count,
		_diag_air,
		_diag_wall,
		_diag_total / maxf(_diag_count, 1),
		_diag_max,
		_diag_depth_max,
		_diag_render_max,
		_diag_offset_max,
		_diag_world_max,
	])
	_diag_since = 0
	_diag_count = 0
	_diag_air = 0
	_diag_wall = 0
	_diag_total = 0.0
	_diag_max = 0.0
	_diag_render_max = 0.0
	_diag_offset_max = 0.0
	_diag_world_max = 0.0
	_diag_depth_max = 0


## Guarda dónde estuvo el jugador en cada tick. Es lo que le permite al servidor
## rebobinar el mundo al instante que el tirador tenía en pantalla.
func _record_position(_delta: float, tick: int) -> void:
	var slot := posmod(tick, HISTORY_TICKS)
	_history_positions[slot] = position
	_history_ticks[slot] = tick
	# La postura va en el mismo slot y con la misma validez que la posición: quien
	# rebobina el cuerpo necesita las dos cosas del mismo tick.
	_history_crouched[slot] = 1 if _crouched else 0

	_flush_diagnostics(tick)


## Posición en un tick pasado. Si ese tick ya se perdió del historial, devuelve
## la actual: preferimos resolver sin compensar antes que no resolver.
func position_at_tick(tick: int) -> Vector2:
	var slot := posmod(tick, HISTORY_TICKS)
	if _history_ticks[slot] == tick:
		return _history_positions[slot]

	return position


## Postura en un tick pasado. Mismo criterio que la posición: si ese tick ya se
## perdió del historial, vale la actual.
func crouched_at_tick(tick: int) -> bool:
	var slot := posmod(tick, HISTORY_TICKS)
	if _history_ticks[slot] == tick:
		return _history_crouched[slot] == 1

	return _crouched


## Caja de colisión tal como estaba en ese tick, postura incluida.
func hitbox_at_tick(tick: int) -> Rect2:
	var center := position_at_tick(tick)
	if not crouched_at_tick(tick):
		return Rect2(center - _half_extents, _half_extents * 2.0)

	var half := Vector2(_half_extents.x, Parts.CROUCH_HEIGHT * 0.5)
	return Rect2(center + Vector2(0.0, Parts.CROUCH_DROP) - half, half * 2.0)


## Zona de headshot, rebobinada igual que el cuerpo.
##
## Está contenida dentro del hitbox del cuerpo a propósito: así no quedan huecos
## por donde una bala no pegue en nada. Quien resuelve el impacto prueba primero
## la cabeza y, si no da, se queda con el cuerpo.
##
## Como las partes están a offsets fijos, alcanza con correr el rectángulo
## respecto de la posición histórica. El día que el personaje se anime habrá que
## guardar el historial de cada parte, no solo el del cuerpo.
func head_hitbox_at_tick(tick: int) -> Rect2:
	if not crouched_at_tick(tick):
		var center := position_at_tick(tick) + Parts.HEAD_OFFSET
		return Rect2(center - Parts.HEAD_SIZE * 0.5, Parts.HEAD_SIZE)

	# Agachado la cabeza baja y se achata igual que el dibujo, con la misma
	# transformación: es lo que hace que agacharse esquive de verdad un tiro alto.
	var size := Vector2(Parts.HEAD_SIZE.x, Parts.HEAD_SIZE.y * Parts.CROUCH_SQUASH)
	var crouched_center := position_at_tick(tick) + Parts.crouched_point(Parts.HEAD_OFFSET)
	return Rect2(crouched_center - size * 0.5, size)


## Le da un jetpack, o le rellena el que ya tiene. Solo el servidor: es el único
## que decide quién levantó qué.
##
## No escribe el estado en el acto aunque podría: `has_jetpack` y `jetpack_fuel`
## son estado de rollback, y escribirlos desde afuera de la simulación los deja
## expuestos a que la próxima re-simulación restaure el valor viejo y borre el
## pickup. Es exactamente el motivo por el que el respawn también se agenda.
func give_jetpack() -> void:
	if not multiplayer.is_server():
		return

	_pickup_pending = true


## Fracción del tanque, para la barra del HUD.
func jetpack_level() -> float:
	return Jetpack.level(jetpack_fuel, Tuning.jetpack_fuel)


## Pone o saca la mochila del dibujo. Corre en todas las máquinas, disparado por
## el estado de rollback, así que un rival con jetpack se le ve a todo el mundo.
func _refresh_jetpack() -> void:
	# La mochila trae un emisor de partículas: instanciarla en un proceso que no
	# dibuja es un nodo más procesándose por jugador a cambio de nada.
	if _rig == null or not _draws:
		return

	_rig.set_jetpack(JETPACK_RIG if has_jetpack else null)


## Estadísticas del arma equipada: daño, cadencia, alcance y de dónde sale la
## bala. Las lee tanto el arma como la bala.
func weapon_def() -> Dictionary:
	return Weapons.get_def(weapon_index)


## Solo el servidor decide qué arma lleva cada uno; el resto lo recibe por el
## estado sincronizado. Es el mismo criterio que la vida: si el cliente pudiera
## elegir, elegiría la que más daño hace.
func equip(index: int) -> void:
	if not multiplayer.is_server() or not owns(index):
		return

	weapon_index = index


func owns(index: int) -> bool:
	return index >= 0 and (index == Weapons.sidearm() or Bolso.find(carried, index) >= 0)


## Si le entra [param index] sin soltar nada: la tiene, o le queda un lugar.
func has_room(index: int) -> bool:
	return owns(index) or Bolso.free_place(carried, int(Tuning.weapon_slots)) >= 0


## Qué lugar cede si no le queda ninguno: el del arma que tiene en la mano o, con la
## pistola, el de la última que usó.
func swap_place() -> int:
	return maxi(0, Bolso.find(carried, last_weapon))


## Le da un arma recién salida de fábrica, o munición si ya la tenía. Devuelve si la
## recibió: sin lugar, no. Solo el servidor.
func receive_weapon(index: int, silent: bool = false) -> bool:
	if not multiplayer.is_server() or not has_room(index):
		return false

	var def := Weapons.get_def(index)
	if owns(index):
		receive_ammo(index, int(def["ammo_pickup"]), silent)
	else:
		put_weapon(
			index, Bolso.free_place(carried, int(Tuning.weapon_slots)),
			int(def["magazine_size"]), int(def["ammo_pickup"]), silent
		)
	return true


func receive_ammo(index: int, bullets: int, silent: bool = false) -> void:
	if multiplayer.is_server() and owns(index):
		weapon.grant.rpc(index, false, 0, bullets, silent)


## Pone un arma en [param place], pisando lo que hubiera. Solo el servidor.
##
## Pasa a la mano si en la mano había una pistola, un arma vacía o la que se fue: cambiarle
## el arma a alguien en medio de un tiroteo es peor que no dársela.
func put_weapon(index: int, place: int, magazine: int, bullets: int, silent: bool = false) -> void:
	if not multiplayer.is_server():
		return

	carried = Bolso.put(carried, place, index)
	weapon.grant.rpc(index, true, magazine, bullets, silent)
	if not owns(weapon_index) or weapon_def()["infinite_ammo"] or weapon.state.spent(weapon_def()):
		equip(index)


## Pierde un arma. La que no se acaba no se pierde nunca.
func lose_weapon(index: int) -> void:
	var place := Bolso.find(carried, index)
	if not multiplayer.is_server() or place < 0:
		return

	carried = Bolso.put(carried, place, Bolso.NONE)
	if weapon_index == index:
		weapon_index = Weapons.sidearm()


## "--arsenal", en el servidor: todos arrancan con todo. Para probar armas sin ir a
## buscarlas.
func _grant_cmdline_arsenal() -> void:
	if not multiplayer.is_server() or not OS.get_cmdline_user_args().has("--arsenal"):
		return

	for i in Weapons.count():
		if not owns(i):
			var def := Weapons.get_def(i)
			carried = Bolso.put(carried, Bolso.free_place(carried, Bolso.PLACES), i)
			weapon.grant.rpc(i, true, int(def["magazine_size"]), int(def["ammo_pickup"]), true)


## Pedido del dueño del personaje para cambiar de arma.
@rpc("any_peer", "reliable")
func request_weapon(index: int) -> void:
	if not multiplayer.is_server():
		return

	if multiplayer.get_remote_sender_id() != input.get_multiplayer_authority():
		return

	equip(index)


## Lo que se le ve en la mano: el arma, o la cura mientras se la aplica.
func _refresh_hand() -> void:
	if _rig != null:
		_rig.set_weapon(Curas.PROPS.get(_drawn_heal, weapon_def()))


func _refresh_weapon() -> void:
	_refresh_hand()

	# Cambiar de arma cancela la recarga en curso y borra el retroceso acumulado,
	# que era del arma anterior. El cargador de cada una se conserva: ver
	# WeaponState.select.
	if weapon != null:
		weapon.on_weapon_changed(weapon_index, NetworkTime.tick)


## "--weapon N" arranca con un arma concreta, contando desde 0. En un cliente hace falta
## además que el servidor corra con "--arsenal": si no, no la tiene. Sirve para probar el
## balance de a dos sin tener que apretar teclas, y para que los bots del banco de
## pruebas puedan usar armas distintas.
func _request_cmdline_weapon() -> void:
	if not input.is_multiplayer_authority():
		return

	var args := OS.get_cmdline_user_args()
	var idx := args.find("--weapon")
	if idx == -1 or idx + 1 >= args.size() or not args[idx + 1].is_valid_int():
		return

	var index := args[idx + 1].to_int()
	if multiplayer.is_server() and index >= 0 and index < Weapons.count() and not owns(index):
		receive_weapon(index, true)
	_ask_for_weapon(index)


## "--jetpack" arranca la partida con todos equipados. Es para probar el vuelo
## sin tener que esperar a que aparezca uno y correr a buscarlo, y es además la
## única forma de ver a un bot volando: normalmente no los levantan.
func _request_cmdline_jetpack() -> void:
	if not multiplayer.is_server():
		return

	if OS.get_cmdline_user_args().has("--jetpack"):
		give_jetpack()


## Solo tiene efecto en el servidor: la vida es estado autoritativo.
##
## [param wound] describe el golpe para dibujarlo, y nada más: `kind` (ver muerte.gd),
## `offset` desde el centro del cuerpo y `direction` hacia donde empujaba.
func take_damage(
	amount: int, attacker: Node2D = null, headshot: bool = false, wound: Dictionary = {}
) -> void:
	if not multiplayer.is_server():
		return

	# Fuera de la partida se dispara pero no se hiere.
	#
	# [b]Se corta el daño y no el gatillo.[/b] En la sala de espera y en la
	# pantalla de resultados el fogonazo, el retroceso y el sonido son la mitad de
	# lo que hay para hacer, y un arma que no responde se siente rota. Lo que no
	# puede pasar es que el marcador se mueva antes de que la partida empiece.
	# Ver [method MatchFlow.damage_enabled].
	# Por `get()` y no por acceso directo: hay comprobaciones headless que arman
	# un Player fuera de la escena principal, y ahí no hay ciclo de partida al que
	# preguntarle. Sin ciclo, se hiere.
	var flow := _game().get("match_flow") as MatchFlow
	if flow != null and not flow.damage_enabled():
		return

	hits_taken += 1
	if headshot:
		headshots_taken += 1
		var shooter := attacker as Player
		if shooter != null:
			# El id sale del nombre del nodo, que es el de su dueño, y no de la
			# autoridad del input: a los bots los maneja el servidor, así que esa
			# autoridad es 1 y el cartel de HEADSHOT le aparecía al que hostea
			# cada vez que un bot acertaba uno. Los bots tienen id negativo, así
			# que por acá no le corresponden a nadie.
			_game().notify_headshot(shooter.name.to_int(), global_position)
	# Recorte por si bajaron la vida máxima desde el panel mientras este jugador
	# estaba en pie con más vida de la que ahora es posible.
	health = mini(health, roundi(Tuning.max_health)) - amount
	var offset: Vector2 = wound.get("offset", Vector2.ZERO)
	var direction: Vector2 = wound.get("direction", Vector2.ZERO)
	if health > 0:
		# Quemarse no salpica.
		if int(wound.get("kind", Muerte.BALA)) == Muerte.FUEGO:
			return
		_game().play_wound.rpc(name.to_int(), offset, direction, amount, headshot)
		return

	# La baja se acredita antes de morir: morir resetea el estado y sin este
	# orden el mismo golpe podría contarse dos veces.
	var killer := attacker as Player
	if killer != null and killer != self:
		killer.kills += 1

	# El aviso va antes de mover el cuerpo, con la posición donde murió: después el
	# personaje ya está en el punto de aparición.
	_game().play_death.rpc(
		name.to_int(), global_position, int(wound.get("kind", Muerte.BALA)), offset, direction
	)

	die()


func _game() -> Node:
	return get_tree().current_scene


## Mata al personaje y agenda su vuelta.
##
## La vida se puede escribir de una porque va por StateSynchronizer, pero la
## posición no: es estado de rollback, y escribirla desde afuera de la
## simulación termina revertida por la próxima corrección. Por eso el teleport
## se agenda y lo aplica _rollback_tick().
##
## El cuerpo se manda al punto de aparición **ahora**, no dentro de tres
## segundos: ver el comentario de `dead` para el porqué.
func die() -> void:
	if not multiplayer.is_server():
		return

	# Antes de moverlo: el arma cae donde murió.
	stolen_weapon = -1
	var loot: Node = _game().get("loot")
	if loot != null and not weapon_def()["infinite_ammo"]:
		loot.drop_weapon(self, weapon_index)

	health = 0
	burn_until = 0
	dead = true
	# Al menos un tick, para que la muerte exista como estado aunque la espera
	# esté en 0: sin eso, morir y revivir caerían en el mismo tick y el resto de
	# las máquinas no llegarían a enterarse de que pasó.
	respawn_tick = NetworkTime.tick + maxi(
		1, NetworkTime.seconds_to_ticks(Tuning.respawn_seconds)
	)
	_respawn_to = get_tree().current_scene.pick_spawn_point()


## Deja al personaje como recién llegado a una partida nueva. Solo el servidor.
##
## [b]No se destruye y se vuelve a crear el nodo, y no es por ahorrar.[/b] Crear
## y liberar un Player en caliente es el caso que ya cerraba clientes de golpe:
## los sincronizadores de netfox conectan sus señales de forma diferida y las
## desconectan sin condición, así que un nodo que entra y sale del árbol antes de
## que corra el diferido intenta desconectar lo que nunca conectó. Hacerlo con la
## partida entera a la vez sería ese bug multiplicado por el cupo. Ver el
## comentario de `Game._submit_version`.
##
## La posición y el jetpack no se pueden escribir acá: son estado de rollback y
## quedarían revertidos por la próxima corrección. Se agendan por el mismo camino
## que la muerte —`_respawn_to`, que `_rollback_tick` aplica en el tick nuevo— y
## esa rama ya se lleva puesto el jetpack, que es justo lo que hace falta.
func reset_for_match(at: Vector2) -> void:
	if not multiplayer.is_server():
		return

	kills = 0
	hits_taken = 0
	headshots_taken = 0
	health = roundi(Tuning.max_health)
	dead = false
	respawn_tick = 0
	weapon_index = Weapons.sidearm()
	last_weapon = -1
	carried = 0
	stolen_weapon = -1
	syringes = 0
	medkits = 0
	grenade_bag = 0
	burn_until = 0
	_pickup_pending = false
	_respawn_to = at
	weapon.reset_inventory()
	weapon.on_respawn()


## Limpieza local del arranque de partida: lo que cada máquina tiene que tirar
## por su cuenta porque no viaja por red.
##
## [b]Los historiales por tick no pueden sobrevivir a un cambio de partida.[/b]
## Guardan dónde estuvo y hacia dónde apuntaba el personaje en los últimos 128
## ticks, y son lo que usa el servidor para resolver un disparo contra el pasado.
## Si no se vacían, el primer tiro de la partida nueva se puede resolver contra
## una posición de la partida anterior — el jugador ya está en su punto de
## aparición y el servidor todavía cree que estaba del otro lado del mapa.
##
## Corre en todos los peers, disparado por el cambio de fase, y no solo en el
## servidor: el cliente mantiene los mismos anillos y los usa para el origen y la
## dirección de sus propias balas.
func on_match_started() -> void:
	_history_ticks.fill(-1)
	_history_aim_ticks.fill(-1)
	_sim_ticks.fill(-1)

	# El desfasaje pendiente es de la partida anterior: arrastraría el dibujo
	# desde donde estaba el cuerpo antes del reset, que es el tirón más grande
	# posible.
	_visual_error = Vector2.ZERO
	_visuals.position = Vector2.ZERO
	_interpolator.teleport()

	aiming_grenade = false
	grenade_ready_at = 0
	weapon.reset_inventory()
	# Después del reset y no antes, o se lo llevaría puesto.
	_grant_cmdline_arsenal()
	_request_cmdline_weapon()


## Cuántos segundos faltan para volver. Para la cuenta regresiva del HUD.
func respawn_seconds_left() -> float:
	if not dead:
		return 0.0

	return maxf(0.0, float(respawn_tick - NetworkTime.tick) / maxf(1.0, NetworkTime.tickrate))


## Lo devuelve a la vida. Solo el servidor: la vida es estado autoritativo.
func respawn() -> void:
	if not multiplayer.is_server():
		return

	# Antes de revivir: vuelve ya sin la que le robaron, y la que nadie agarró se va del
	# piso porque la tiene él.
	lose_weapon(stolen_weapon)
	stolen_weapon = -1
	var loot: Node = _game().get("loot")
	if loot != null:
		loot.retire_drop(name.to_int())

	health = roundi(Tuning.max_health)
	dead = false
	# El flag de prueba tiene que reponerlo: si no, a los pocos minutos ya nadie
	# tiene uno —se pierden al morir— y deja de servir para lo que existe.
	_request_cmdline_jetpack()


## Muestra u oculta el personaje según esté vivo o muerto, y lo deja listo para
## volver a jugar.
##
## Corre en todas las máquinas, disparado por el estado sincronizado, así que un
## rival muerto se le oculta a todo el mundo con el mismo criterio.
func _apply_death_state() -> void:
	# Esto sí corre también en el servidor dedicado, a diferencia del resto del
	# dibujo: ocurre una vez por muerte, no una vez por tick, así que no pesa — y
	# mantenerlo hace que la prueba headless siga comprobando algo real.
	_refresh_visibility()

	if dead:
		return

	# Vuelve limpio: el desfasaje pendiente es de antes de morir y arrastraría el
	# dibujo desde el otro lado del mapa, que es justo el tirón que se quiere
	# evitar.
	_visual_error = Vector2.ZERO
	_visuals.position = Vector2.ZERO
	_release_view()
	weapon.on_respawn()
	# Vuelve limpio, y se va lo que había dejado tirado.
	_rig.take_blood()
	_game().clear_gore(name.to_int())
	# Murió sin jetpack: hay que sacarle la mochila del dibujo. El estado ya lo
	# limpió el tick del respawn, pero el setter no corre si el valor no cambió.
	_refresh_jetpack()


## Le pone a la cámara los bordes del mapa que se está jugando.
##
## Los traía escritos en `player.tscn`, con la medida de la arena de entonces. Un
## mapa más grande dejaba a la cámara clavada contra un límite invisible en el
## medio del nivel, y era de las cosas que se sienten como un bug del motor. Ahora
## sale de [member Level.size]; si no hay nivel, se dejan los de la escena.
func _apply_camera_limits(camera: Camera2D) -> void:
	var scene := get_tree().current_scene
	var level: Level = scene.get("level") if scene != null else null
	if level == null:
		return

	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = int(level.size.x)
	camera.limit_bottom = int(level.size.y)


## Cuánto lo está viendo el jugador de esta máquina, de 0 a 1. Lo decide [Vision].
##
## [b]Es una fracción y no un sí o no porque la oscuridad no es un interruptor.[/b]
## Alejarse de una lámpara tiene que ir borrando al personaje de a poco: un corte
## seco en un umbral se ve como un error de dibujo, y además le regalaría al que
## mira una línea exacta en el piso a partir de la cual el otro desaparece. Contra
## una pared sí es de golpe, pero eso lo decide quien llama, no esto.
func set_seen(amount: float) -> void:
	var clamped := clampf(amount, 0.0, 1.0)
	if is_equal_approx(_seen, clamped):
		return

	_seen = clamped
	_refresh_visibility()


## Deja la cámara donde murió hasta que vuelva. La llama el aviso de la muerte.
##
## El cuerpo salta al punto de aparición en el momento de morir (ver `dead`) y la cámara
## cuelga de él: descolgándola, el jugador ve qué le pasó, y el salto se hace de un corte
## al revivir en vez de barrer medio mapa.
##
## [param at] es donde dice el servidor. Si el dibujo todavía está cerca manda el dibujo,
## para que la imagen no pegue un tirón.
func hold_view(at: Vector2) -> void:
	if not _camera.enabled:
		return

	var drawn := drawn_position()
	var jumped := drawn.distance_to(at) > TRUST_DRAWN
	_camera.top_level = true
	_camera.global_position = at if jumped else drawn
	_held_seconds = 0.0
	if jumped:
		_camera.reset_smoothing()


func _release_view() -> void:
	if not _camera.top_level:
		return

	_camera.top_level = false
	_camera.position = Vector2.ZERO
	_camera.reset_smoothing()


## Desde dónde mira el jugador: su cuerpo, o el lugar donde murió mientras espera.
func view_position() -> Vector2:
	return _camera.global_position if _camera.top_level else global_position


## Hasta cuánto puede diferir lo que se veía del lugar que dice el servidor. Más que
## esto es que el personaje ya saltó a su punto de aparición, y manda el servidor.
const TRUST_DRAWN: float = 96.0

const HOLD_TIMEOUT: float = 0.5
var _held_seconds: float = 0.0


func is_seen() -> bool:
	return _seen > 0.0


## Dónde se está dibujando, que no es donde está simulado: ver `_visual_error`.
func drawn_position() -> Vector2:
	return _visuals.global_position


## Lo que el modo gore necesita del dibujo. Ver scripts/gore/gore_world.gd.
func stain(at: Vector2, radius: float) -> void:
	_rig.stain(at, radius)


func take_blood() -> RefCounted:
	return _rig.take_blood()


func body_snapshot() -> Array[Dictionary]:
	return _rig.snapshot()


## Cuánto se lo ve. Arranca en 1: mientras nadie diga lo contrario —un servidor
## dedicado, o el propio personaje— se dibuja entero.
var _seen: float = 1.0

## Energía del aura tal como vino de la escena, para poder atenuarla y devolverla.
## Se captura la primera vez que hace falta, que es antes de tocarla.
var _aura_energy: float = -1.0


## Vuelca las dos razones sobre el dibujo.
##
## [b]Ocultar por no verlo y ocultar por estar muerto son dos cosas distintas y por
## eso hay una sola función que decide.[/b] Con dos lugares escribiendo `visible`,
## un rival que muere fuera de tu vista y reaparece dentro se queda invisible para
## siempre: la muerte lo apagó y el fog nunca lo vuelve a prender porque nunca
## cambió de estado.
##
## Se ocultan las partes y no el nodo Visuals entero: de ahí también cuelga la
## cámara, y el jugador tiene que seguir viendo el mapa mientras espera.
func _refresh_visibility() -> void:
	var amount := 0.0 if dead else _seen
	var aura := $Visuals/Aura as PointLight2D
	if _aura_energy < 0.0:
		_aura_energy = aura.energy

	_rig.visible = amount > 0.0
	_rig.modulate.a = amount
	_health_bar.visible = amount > 0.0
	_health_bar.modulate.a = amount

	# El aura se atenúa junto con el cuerpo y no se apaga aparte: es una luz, así
	# que atraviesa paredes por su cuenta, y un personaje medio borrado con el aura
	# entera se delata a sí mismo. Es lo primero que se nota si esto se olvida.
	aura.visible = amount > 0.0
	aura.energy = _aura_energy * amount


## Contacto con el piso derivado únicamente de la posición.
##
## No se usa is_on_floor() a propósito: es estado interno que CharacterBody2D
## deja escrito el último move_and_slide(), y el rollback no lo restaura. Al
## re-simular un tick pasado seguiría contestando con el resultado de otro tick,
## así que el salto se aplica o se pierde según cuándo llegó la corrección del
## servidor. El cliente y el servidor terminan calculando trayectorias distintas
## para el mismo input, que es exactamente lo que el rollback no puede arreglar.
##
## test_move() en cambio depende solo de la transform y del mundo estático, así
## que da lo mismo en ambas puntas y en cualquier re-simulación.
func _is_grounded() -> bool:
	# Misma razón que la guarda de _rollback_tick: sin espacio de física esto es
	# un error nativo, no un false.
	if not is_inside_tree():
		return false

	return test_move(global_transform, Vector2(0.0, GROUND_PROBE))


## Si tiene escenario pegado a alguno de los dos costados. Solo para diagnóstico:
## la simulación no lo usa, así que no hace falta que sea seguro bajo rollback.
func _touching_wall() -> bool:
	if not is_inside_tree() or get_world_2d() == null:
		return false

	return (
		test_move(global_transform, Vector2(GROUND_PROBE, 0.0))
		or test_move(global_transform, Vector2(-GROUND_PROBE, 0.0))
	)


## Lee las escaleras y las cápsulas del escenario, una sola vez por escenario.
##
## Se guarda el rectángulo y no el nodo: lo único que hace falta de una escalera
## durante la simulación es su zona, y una lista de Rect2 se consulta sin tocar
## el árbol ni la física, que es lo que la vuelve segura bajo rollback.
func _collect_level() -> void:
	# Se le pregunta al nivel y no se busca un nodo "Ladders" colgando de la raíz:
	# la geometría ahora vive adentro de la escena del escenario, y cada mapa
	# tiene las suyas. Ver [Level].
	var scene := get_tree().current_scene
	var level: Level = scene.get("level") if scene != null else null
	if level == null:
		return

	_ladders.clear()
	for ladder in level.ladders():
		_ladders.append(ladder.grab_rect())

	_capsule_rects.clear()
	_capsule_exits.clear()
	for capsule in level.capsules():
		_capsule_rects.append(capsule.reach_rect())
		_capsule_exits.append(capsule.exit_point())


## Lo que este personaje recuerda del escenario. El que entra tarde puede haber recibido a
## los demás antes de saber en cuál se juega, así que no alcanza con leerlo al aparecer.
func on_level_changed() -> void:
	_collect_level()
	opening = null
	opening_ticks = 0
	if is_local_player():
		_apply_camera_limits(_camera)


## Decide si este tick se está agarrado a una escalera.
##
## Corre adentro de la simulación y solo mira input y posición, así que el
## cliente y el servidor llegan al mismo resultado para el mismo tick.
func _resolve_ladder() -> void:
	var index := Climbing.ladder_at(_ladders, position)

	if on_ladder:
		# A o D suelta la escalera: es la forma de tirarse al vacío o de pasar a
		# la plataforma cuando se llegó arriba. También se suelta si el cuerpo
		# quedó fuera de la zona por cualquier motivo.
		if index == -1 or not is_zero_approx(clampf(input.movement, -1.0, 1.0)):
			on_ladder = false
		return

	if index == -1:
		return

	var rect := _ladders[index]
	var half := _half_extents.y
	if is_healing():
		return

	var up: bool = input.up and Climbing.can_climb_up(rect, position, half)
	var down: bool = input.crouch and Climbing.can_climb_down(rect, position, half)
	if up or down:
		_grab_ladder(rect)


func _grab_ladder(rect: Rect2) -> void:
	on_ladder = true
	# Agachado en una escalera no significa nada, y la caja chica desalinearía el
	# clamp de arriba y abajo.
	_set_crouched(false)
	velocity = Vector2.ZERO
	# Centrarse en la escalera. Sin esto se trepa pegado a un borde, medio cuerpo
	# colgando fuera del dibujo, y al llegar arriba el salto al costado sale
	# desde donde no corresponde.
	position.x = rect.get_center().x
	force_update_transform()
	# Con `grab_width = 96` el centrado es un salto de hasta 48 px en un tick, y
	# sin avisarle al interpolador se dibuja como un deslizamiento lateral que
	# nadie pidió. Mismo motivo que en el respawn.
	_interpolator.teleport()


## Movimiento mientras se está trepando: sin gravedad, y solo mientras la tecla
## esté apretada. Soltarla deja al personaje quieto donde está, que es lo que se
## pidió y además lo que permite disparar sin resbalarse.
func _apply_climb() -> void:
	velocity.x = 0.0

	var direction := 0.0
	# Las dos sostenidas: `up` y no `jump`, o subir sería un tirón por pulsación
	# mientras bajar fluye. Ver `PlayerInput.up`.
	if input.up:
		direction -= 1.0
	if input.crouch:
		direction += 1.0

	velocity.y = direction * Tuning.climb_speed * (Tuning.crouch_speed_scale if is_healing() else 1.0)


## Recorta el recorrido a los extremos de la escalera, después de mover.
func _hold_to_ladder() -> void:
	var index := Climbing.ladder_at(_ladders, position)
	if index == -1:
		on_ladder = false
		return

	var rect := _ladders[index]
	var half := _half_extents.y
	position.y = Climbing.clamp_y(rect, position.y, half)

	# Al tocar el piso al pie de la escalera se suelta sola: quedarse colgado a la
	# altura del suelo no es un estado que el jugador pueda entender ni salir de
	# él con la tecla que usó para llegar.
	if Climbing.at_bottom(rect, position.y, half) and _is_grounded():
		on_ladder = false


## Postura de este tick, derivada del input y de la posición.
##
## Igual que el resto de la simulación, no puede depender de nada que el rollback
## no restaure: input.crouch viaja por red y _is_grounded() sale de la transform,
## así que el cliente y el servidor llegan a la misma postura para el mismo tick.
func _resolve_crouch() -> void:
	var wanted: bool = input.crouch and _is_grounded()

	# El salto gana: con las dos teclas apretadas el personaje salta parado, que es
	# lo que uno espera al apretar W.
	if input.jump and not is_healing():
		wanted = false

	# Bajo un techo bajo no se puede volver a parar. Sin este chequeo el cuerpo
	# crecería dentro de la geometría y move_and_slide lo expulsaría de golpe.
	#
	# El chequeo se hace con la caja agachada puesta, así que solo vale mientras lo
	# estemos: es la única postura desde la que la pregunta tiene sentido. Como
	# _crouched es derivado y no lo restaura el rollback, re-simular un tick viejo
	# justo bajo un techo puede resolverlo con la postura de otro tick; se
	# autocorrige al tick siguiente y no afecta a la posición.
	if _crouched and not wanted and not _can_stand_up():
		wanted = true

	_set_crouched(wanted)


## Si hay lugar libre arriba para volver a la caja de pie.
##
## Se prueba moviendo la caja agachada hacia arriba la diferencia de alto: la
## franja que barre es exactamente la que ocuparía el cuerpo al pararse.
func _can_stand_up() -> bool:
	if not is_inside_tree():
		return false

	var grow := _half_extents.y * 2.0 - Parts.CROUCH_HEIGHT
	return not test_move(global_transform, Vector2(0.0, -grow))


func _set_crouched(value: bool) -> void:
	if value == _crouched:
		return

	_crouched = value

	var shape := _collider.shape as RectangleShape2D
	if shape == null:
		return

	# La caja se achata y se baja el mismo tanto, así que la planta de los pies
	# queda donde estaba. Si el centro no se corriera, agacharse levantaría al
	# personaje del piso.
	if _crouched:
		shape.size = Vector2(_half_extents.x * 2.0, Parts.CROUCH_HEIGHT)
		_collider.position.y = Parts.CROUCH_DROP
	else:
		shape.size = _half_extents * 2.0
		_collider.position.y = 0.0


func _apply_gravity(delta: float) -> void:
	# Se guarda el resultado en vez de volver a preguntarlo: el dibujo necesita saber
	# si hay piso para elegir entre el ciclo de paso y la pose de salto, y
	# `_is_grounded()` es una consulta a física. Preguntarla de nuevo desde el rig
	# sería una por jugador y por tick de más, en el proceso que ya va más justo.
	_grounded_draw = _is_grounded()

	var healing := is_healing()
	if _grounded_draw and input.jump and not healing:
		# Tuning lo guarda positivo para que el slider sea intuitivo.
		_thrusting = false
		velocity.y = -Tuning.jump_velocity
		return

	# El jetpack reemplaza a la gravedad mientras empuja, no se le suma: si se
	# sumaran, el techo de velocidad dependería de cuánta gravedad hubiera y
	# ajustar uno de los dos números movería el otro.
	#
	# Solo en el aire, que es lo que separa las tres cosas que hace W: en una
	# escalera trepa, en el piso salta, en el aire vuela.
	if not healing and Jetpack.can_thrust(has_jetpack, jetpack_fuel, input.jetpack):
		_thrusting = true
		jetpack_fuel = Jetpack.burn(jetpack_fuel, delta)
		velocity.y = Jetpack.climb_velocity(
			velocity.y, delta, Tuning.jetpack_speed, Tuning.jetpack_accel
		)
		return

	_thrusting = false

	# Apoyado en el piso la gravedad se acumula un tick y move_and_slide la
	# cancela contra el suelo, que es lo que mantiene el contacto estable.
	velocity.y += Tuning.gravity * delta


func _apply_movement(delta: float) -> void:
	# El input llega por red: nunca se usa sin acotar, o un cliente modificado
	# se mueve a la velocidad que quiera.
	var direction := clampf(input.movement, -1.0, 1.0)

	if is_zero_approx(direction):
		velocity.x = move_toward(velocity.x, 0.0, Tuning.friction * delta)
		return

	# Agachado se camina más lento: es lo que le da un costo a la postura y hace
	# que sea una decisión y no algo que uno deja apretado todo el tiempo.
	# Curándose, igual de lento: ver `_resolve_heal`.
	var slow := _crouched or is_healing()
	var top_speed := Tuning.speed * (Tuning.crouch_speed_scale if slow else 1.0)
	velocity.x = move_toward(velocity.x, direction * top_speed, Tuning.acceleration * delta)


## Colores de jugador, del más distinto al menos: una partida de seis usa los seis
## primeros y no tiene dos parecidos.
##
## [b]Elegidos a mano y no repartidos en el círculo de tonos.[/b] Antes salían de una
## cuenta sobre el id y nada impedía que tocaran dos verdes casi iguales. Todos son
## claros: el mapa es de noche y azulado, y un azul oscuro ahí se pierde.
const COLORS: Array[Color] = [
	Color("ff4f45"), Color("4fc8ff"), Color("ffdc3c"), Color("4be070"),
	Color("f45fd8"), Color("f4f6f8"), Color("ff932e"), Color("a27bff"),
	Color("2fe3c6"), Color("ffb0bc"), Color("5a86ff"), Color("b9f23d"),
]

## Qué color le tocó a cada uno. Lo reparte el servidor al crear el personaje y viaja
## en ese mismo aviso, así que todas las pantallas muestran el mismo.
static var _color_slots: Dictionary = {}


static func assign_color(peer_id: int, slot: int) -> void:
	_color_slots[peer_id] = slot


static func color_for_peer(peer_id: int) -> Color:
	# posmod y no %: los bots tienen id negativo.
	return COLORS[posmod(int(_color_slots.get(peer_id, peer_id)), COLORS.size())]
