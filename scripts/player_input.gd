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

## Hacia dónde apunta, normalizado. Se replica a todos los peers para que el
## arma se vea girada igual en todas las pantallas y el servidor pueda validar
## desde dónde sale cada disparo.
var aim: Vector2 = Vector2.RIGHT

## Pedido de disparo para este tick.
var shoot: bool = false

## Un salto apretado entre dos ticks se guarda acá para no perderse.
var _jump_buffer: bool = false

## Input sintético para las pruebas automatizadas (flag --bot).
var _is_bot: bool = false

## Bot que se mueve pero no dispara (flag --peaceful), para medir predicción de
## movimiento sin que los respawns ensucien las muestras.
var _is_peaceful: bool = false

## Bot con input irregular en el tiempo (flag --erratic), parecido a un humano.
var _is_erratic: bool = false

@onready var _player: Node2D = get_parent()


func _ready() -> void:
	super()
	var args := OS.get_cmdline_user_args()
	_is_bot = args.has("--bot")
	# Sin disparos no hay muertes ni respawns, y el error de posición mide
	# movimiento puro. Es lo que hace comparable una medición contra otra.
	_is_peaceful = args.has("--peaceful")
	_is_erratic = args.has("--erratic")


func _process(_delta: float) -> void:
	if not is_multiplayer_authority():
		return

	if Input.is_action_just_pressed("jump"):
		_jump_buffer = true


func _gather() -> void:
	if _is_bot:
		_gather_bot()
		return

	movement = Input.get_axis("move_left", "move_right")

	jump = _jump_buffer
	_jump_buffer = false

	var to_mouse := _player.get_global_mouse_position() - _player.global_position
	if not to_mouse.is_zero_approx():
		aim = to_mouse.normalized()

	shoot = Input.is_action_pressed("shoot")


## Recorrido ida y vuelta, saltos y disparos al rival más cercano, para
## verificar la red sin un humano al teclado.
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

	var target := _closest_opponent()
	if target != null:
		aim = (target.global_position - _player.global_position).normalized()
	else:
		aim = Vector2(movement if not is_zero_approx(movement) else 1.0, 0.0)


func _gather_bot() -> void:
	if _is_erratic:
		_gather_erratic()
		return

	var phase := NetworkTime.tick % 240
	jump = phase % 60 == 0
	shoot = phase % 30 == 0 and not _is_peaceful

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
