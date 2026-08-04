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

## Estado que manda el servidor y el cliente predice localmente.
const STATE_PROPERTIES: Array[String] = [":position", ":velocity"]

## Estado que manda el servidor sin predicción. La vida y las bajas no pueden ir
## por rollback: ocurren fuera de la simulación del tick, y el rollback
## restauraría el valor grabado, borrando el impacto.
const SYNCED_PROPERTIES: Array[String] = [":health", ":kills", ":weapon_index"]

## Input que manda el cliente dueño del personaje.
const INPUT_PROPERTIES: Array[String] = [
	"Input:movement", "Input:jump", "Input:aim", "Input:shoot",
]

## Se interpola entre ticks para que el movimiento no se vea a 60 pasos por
## segundo cuando la pantalla va más rápido.
const INTERPOLATED_PROPERTIES: Array[String] = [":position"]

const HEALTH_BAR_WIDTH: float = 32.0

## Cuánto se sondea hacia abajo para decidir si hay piso. Suficiente para tolerar
## el margen que deja move_and_slide, chico para no detectar suelo en el aire.
const GROUND_PROBE: float = 2.0

## Velocidad con la que se reabsorbe una corrección, en unidades de 1/segundo.
## 14 disuelve el desfasaje en unos 200 ms: suficiente para que el ojo no vea un
## salto, y lo bastante rápido como para que el dibujo no mienta sobre dónde
## está realmente el personaje.
const SMOOTH_RATE: float = 14.0

## Arriba de esto no se disimula nada. El límite existe para no arrastrar el
## dibujo medio mapa en un respawn, que son saltos de más de 1000 px. Medido
## sobre WiFi real, las correcciones por ráfaga de pérdida llegan a ~200 px, así
## que el corte tiene que quedar por encima de eso o justo las más visibles se
## quedan sin disimular, que era el caso con 140.
const SNAP_LIMIT: float = 320.0

## Ticks de historial de posición que guarda el servidor. A 60 Hz son algo más
## de un segundo, de sobra para cualquier ping jugable.
const HISTORY_TICKS: int = 64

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
		# El setter corre también al llegar el estado por red, y puede hacerlo
		# antes de que el rig exista.
		if is_node_ready():
			_refresh_weapon()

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

## Media caja de colisión, para armar el hitbox histórico sin repetir medidas.
var _half_extents: Vector2 = Vector2(16, 24)


@onready var input: PlayerInput = $Input
@onready var weapon: Weapon = $Weapon
@onready var _rollback: RollbackSynchronizer = $RollbackSynchronizer
@onready var _state_sync: StateSynchronizer = $StateSynchronizer
@onready var _interpolator: TickInterpolator = $TickInterpolator
@onready var _visuals: Node2D = $Visuals
@onready var _rig: Node2D = $Visuals/Rig
@onready var _health_bar: ColorRect = $Visuals/HealthBar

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
	$Visuals/Aura.color = tint.lightened(0.35)
	_refresh_weapon()
	_request_cmdline_weapon.call_deferred()

	# La cámara solo se enciende en la máquina del dueño; los demás personajes
	# traen la suya apagada. En un servidor dedicado no se enciende ninguna.
	if peer_id == multiplayer.get_unique_id():
		var camera: Camera2D = $Visuals/Camera2D
		camera.enabled = true
		camera.make_current()

	var shape := $CollisionShape2D.shape as RectangleShape2D
	if shape != null:
		_half_extents = shape.size * 0.5

	_history_positions.resize(HISTORY_TICKS)
	_history_ticks.resize(HISTORY_TICKS)
	_history_ticks.fill(-1)

	_history_aims.resize(HISTORY_TICKS)
	_history_aim_ticks.resize(HISTORY_TICKS)
	_history_aim_ticks.fill(-1)

	_sim_positions.resize(HISTORY_TICKS)
	_sim_ticks.resize(HISTORY_TICKS)
	_sim_ticks.fill(-1)

	NetworkRollback.after_loop.connect(_on_rollback_after_loop)

	# Que _process corra después del TickInterpolator (prioridad 0): él escribe
	# la posición interpolada del cuadro, y el desfasaje visual tiene que
	# aplicarse sobre ese valor, no sobre el del cuadro anterior.
	process_priority = 100

	# El arma se maneja por tick de red y no dentro del rollback: un disparo es
	# un evento único, re-simularlo dispararía varias veces la misma bala.
	NetworkTime.on_tick.connect(_on_network_tick)
	NetworkTime.after_tick.connect(_record_position)


func _process(delta: float) -> void:
	_health_bar.size.x = HEALTH_BAR_WIDTH * clampf(float(health) / Tuning.max_health, 0.0, 1.0)

	# Decaimiento exponencial, independiente de los FPS.
	_visual_error *= exp(-SMOOTH_RATE * delta)
	if _visual_error.length_squared() < 0.01:
		_visual_error = Vector2.ZERO

	_visuals.position = Vector2.ZERO if _no_smoothing else _visual_error

	if _diag and input.is_multiplayer_authority():
		var rendered := _visuals.global_position
		if _has_rendered:
			_diag_render_max = maxf(_diag_render_max, rendered.distance_to(_last_rendered))
		_last_rendered = rendered
		_has_rendered = true
		_diag_offset_max = maxf(_diag_offset_max, _visual_error.length())


## Absorbe la corrección del rollback recién terminado.
##
## El cuerpo ya está en la posición autoritativa —eso no se toca, es la que vale
## para colisiones y disparos—; lo que se hace es arrancar el dibujo desde donde
## el jugador lo venía viendo y dejarlo alcanzar al cuerpo en un par de cuadros.
## Es la diferencia entre un tirón y un deslizamiento.
## Cambio de arma con las teclas 1..9. Es provisorio para poder probarlas: lo
## definitivo va a ser levantar un arma del piso, pero el camino por red ya es
## el mismo (se le pide al servidor, que decide).
func _unhandled_key_input(event: InputEvent) -> void:
	if not input.is_multiplayer_authority():
		return

	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return

	var slot := key.keycode - KEY_1
	if slot < 0 or slot >= Weapons.count():
		return

	_ask_for_weapon(slot)
	get_viewport().set_input_as_handled()


## El host también juega, y un RPC a uno mismo no está permitido: en ese caso se
## equipa directo, que es exactamente lo que haría el servidor al recibirlo.
func _ask_for_weapon(slot: int) -> void:
	if multiplayer.is_server():
		equip(slot)
		return

	request_weapon.rpc_id(1, slot)


func _on_rollback_after_loop() -> void:
	var correction := _pending_correction
	_pending_correction = Vector2.ZERO

	# Por debajo de un píxel es ruido de punto flotante, no algo que se vea.
	var size := correction.length()
	if size < 1.0:
		return

	if size <= SNAP_LIMIT:
		_visual_error -= correction

	_report_correction(size)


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

	if _respawn_to != null:
		position = _respawn_to
		velocity = Vector2.ZERO
		_respawn_to = null
		force_update_transform()
		return

	_apply_gravity(delta)
	_apply_movement(delta)

	# move_and_slide() usa el delta de física del motor, que no tiene por qué
	# coincidir con el tick de red. physics_factor compensa la diferencia.
	velocity *= NetworkTime.physics_factor
	move_and_slide()
	velocity /= NetworkTime.physics_factor

	_note_resimulation(tick)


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

	# El aim está replicado, así que todos los peers giran el arma igual y el
	# servidor puede comparar de dónde dice cada cliente que salió la bala.
	weapon.rotation = input.aim.angle()
	_rig.set_aim(input.aim)

	if input.is_multiplayer_authority() and input.shoot:
		weapon.fire()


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


func _flush_diagnostics(tick: int) -> void:
	if not _diag or not input.is_multiplayer_authority():
		return

	_diag_since += 1
	if _diag_since < 600:
		return

	print("[diag] %d corr · media %.1f · max %.1f | TIRON %.1f | OFFSET aplicado max %.1f" % [
		_diag_count,
		_diag_total / maxf(_diag_count, 1),
		_diag_max,
		_diag_render_max,
		_diag_offset_max,
	])
	_diag_since = 0
	_diag_count = 0
	_diag_total = 0.0
	_diag_max = 0.0
	_diag_render_max = 0.0
	_diag_offset_max = 0.0


## Guarda dónde estuvo el jugador en cada tick. Es lo que le permite al servidor
## rebobinar el mundo al instante que el tirador tenía en pantalla.
func _record_position(_delta: float, tick: int) -> void:
	var slot := posmod(tick, HISTORY_TICKS)
	_history_positions[slot] = position
	_history_ticks[slot] = tick

	_flush_diagnostics(tick)


## Posición en un tick pasado. Si ese tick ya se perdió del historial, devuelve
## la actual: preferimos resolver sin compensar antes que no resolver.
func position_at_tick(tick: int) -> Vector2:
	var slot := posmod(tick, HISTORY_TICKS)
	if _history_ticks[slot] == tick:
		return _history_positions[slot]

	return position


## Caja de colisión tal como estaba en ese tick.
func hitbox_at_tick(tick: int) -> Rect2:
	return Rect2(position_at_tick(tick) - _half_extents, _half_extents * 2.0)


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
	var center := position_at_tick(tick) + Parts.HEAD_OFFSET
	return Rect2(center - Parts.HEAD_SIZE * 0.5, Parts.HEAD_SIZE)


## Estadísticas del arma equipada: daño, cadencia, alcance y de dónde sale la
## bala. Las lee tanto el arma como la bala.
func weapon_def() -> Dictionary:
	return Weapons.get_def(weapon_index)


## Solo el servidor decide qué arma lleva cada uno; el resto lo recibe por el
## estado sincronizado. Es el mismo criterio que la vida: si el cliente pudiera
## elegir, elegiría la que más daño hace.
func equip(index: int) -> void:
	if not multiplayer.is_server():
		return

	weapon_index = posmod(index, Weapons.count())


## Pedido del dueño del personaje para cambiar de arma. Por ahora lo dispara una
## tecla; más adelante será agarrar un arma del piso.
@rpc("any_peer", "reliable")
func request_weapon(index: int) -> void:
	if not multiplayer.is_server():
		return

	if multiplayer.get_remote_sender_id() != input.get_multiplayer_authority():
		return

	equip(index)


func _refresh_weapon() -> void:
	if _rig != null:
		_rig.set_weapon(weapon_def())


## "--weapon N" arranca con un arma concreta. Sirve para probar el balance de a
## dos sin tener que apretar teclas, y para que los bots del banco de pruebas
## puedan usar armas distintas.
func _request_cmdline_weapon() -> void:
	if not input.is_multiplayer_authority():
		return

	var args := OS.get_cmdline_user_args()
	var idx := args.find("--weapon")
	if idx == -1 or idx + 1 >= args.size() or not args[idx + 1].is_valid_int():
		return

	_ask_for_weapon(args[idx + 1].to_int())


## Solo tiene efecto en el servidor: la vida es estado autoritativo.
func take_damage(amount: int, attacker: Node2D = null, headshot: bool = false) -> void:
	if not multiplayer.is_server():
		return

	hits_taken += 1
	if headshot:
		headshots_taken += 1
		var shooter := attacker as Player
		if shooter != null:
			_game().notify_headshot(shooter.input.get_multiplayer_authority())
	# Recorte por si bajaron la vida máxima desde el panel mientras este jugador
	# estaba en pie con más vida de la que ahora es posible.
	health = mini(health, roundi(Tuning.max_health)) - amount
	if health > 0:
		return

	# La baja se acredita antes del respawn: respawn() resetea la vida y sin
	# este orden el mismo golpe podría contarse dos veces.
	var killer := attacker as Player
	if killer != null and killer != self:
		killer.kills += 1

	# El estallido va antes del respawn, con la posición donde murió: después de
	# respawnear el personaje ya está en la otra punta del mapa.
	_game().play_death_burst.rpc(global_position, color_for_peer(name.to_int()))

	respawn()


func _game() -> Node:
	return get_tree().current_scene


## La vida se puede escribir de una porque va por StateSynchronizer, pero la
## posición no: es estado de rollback, y escribirla desde afuera de la
## simulación termina revertida por la próxima corrección. Por eso el teleport
## se agenda y lo aplica _rollback_tick().
func respawn() -> void:
	if not multiplayer.is_server():
		return

	health = roundi(Tuning.max_health)
	_respawn_to = get_tree().current_scene.pick_spawn_point()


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


func _apply_gravity(delta: float) -> void:
	if _is_grounded() and input.jump:
		# Tuning lo guarda positivo para que el slider sea intuitivo.
		velocity.y = -Tuning.jump_velocity
		return

	# Apoyado en el piso la gravedad se acumula un tick y move_and_slide la
	# cancela contra el suelo, que es lo que mantiene el contacto estable.
	velocity.y += Tuning.gravity * delta


func _apply_movement(delta: float) -> void:
	# El input llega por red: nunca se usa sin acotar, o un cliente modificado
	# se mueve a la velocidad que quiera.
	var direction := clampf(input.movement, -1.0, 1.0)

	if is_zero_approx(direction):
		velocity.x = move_toward(velocity.x, 0.0, Tuning.friction * delta)
	else:
		velocity.x = move_toward(velocity.x, direction * Tuning.speed, Tuning.acceleration * delta)


## Color estable por peer, para distinguir jugadores sin arte todavía.
static func color_for_peer(peer_id: int) -> Color:
	# fposmod y no fmod: los bots tienen id negativo y fmod devolvería un tono
	# negativo, que no es un color válido.
	return Color.from_hsv(fposmod(peer_id * 0.381966, 1.0), 0.6, 0.95)
