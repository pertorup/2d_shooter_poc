extends Node
## Parámetros de juego ajustables en vivo, para buscar los valores que hacen que
## el juego sea divertido sin recompilar.
##
## Todos estos valores entran en la simulación, así que **tienen que ser iguales
## en todas las máquinas**: si un cliente cambia la gravedad solo para él, su
## predicción deja de coincidir con la del servidor y el personaje empieza a
## tironear. Por eso los cambios no se aplican localmente: se le piden al
## servidor, que los aplica y los replica a todos.
##
## Es una herramienta de desarrollo. Cualquier peer puede pedir un cambio, cosa
## de poder ajustar entre dos sin tener que ser el host.

signal changed

## Descripción de cada parámetro para que el panel se arme solo. Agregar uno acá
## alcanza para que aparezca en pantalla y se replique.
const PARAMS: Array[Dictionary] = [
	{"name": "gravity", "label": "Gravedad", "min": 200.0, "max": 3000.0, "step": 25.0},
	{"name": "speed", "label": "Velocidad", "min": 100.0, "max": 900.0, "step": 10.0},
	{"name": "jump_velocity", "label": "Fuerza salto", "min": 200.0, "max": 1400.0, "step": 20.0},
	{"name": "acceleration", "label": "Aceleración", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "friction", "label": "Frenado", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "damage", "label": "Daño", "min": 1.0, "max": 100.0, "step": 1.0},
	{"name": "max_health", "label": "Vida máxima", "min": 20.0, "max": 400.0, "step": 10.0},
	{"name": "cooldown_ticks", "label": "Cadencia (ticks)", "min": 2.0, "max": 60.0, "step": 1.0},
	{"name": "bullet_speed", "label": "Vel. bala", "min": 200.0, "max": 3000.0, "step": 50.0},
	{"name": "bullet_range", "label": "Alcance bala", "min": 200.0, "max": 3000.0, "step": 50.0},
]

## El salto se guarda positivo para que el slider sea intuitivo; el jugador lo
## usa hacia arriba, o sea negativo.
var gravity: float = 1300.0
var speed: float = 420.0
var jump_velocity: float = 700.0
var acceleration: float = 3600.0
var friction: float = 4200.0
var damage: float = 20.0
var max_health: float = 100.0
var cooldown_ticks: float = 12.0
var bullet_speed: float = 900.0
var bullet_range: float = 900.0

var _defaults: Dictionary = {}


func _ready() -> void:
	for param in PARAMS:
		_defaults[param["name"]] = get(param["name"])


## Punto de entrada del panel. Nunca escribe el valor directo: lo hace viajar.
func request_change(param: String, value: float) -> void:
	if not _is_networked():
		_assign(param, value)
		return

	if multiplayer.is_server():
		_broadcast.rpc(param, value)
	else:
		_request.rpc_id(1, param, value)


## Aplica los "--tune nombre=valor" de la línea de comandos. Lo llama el servidor
## al arrancar: sirve para levantar una sesión de prueba con valores concretos
## sin tener que tocar el panel, y para poder testear la réplica sin interfaz.
func apply_cmdline() -> void:
	var args := OS.get_cmdline_user_args()
	var idx := args.find("--tune")
	while idx != -1:
		if idx + 1 < args.size():
			var pair := args[idx + 1].split("=")
			if pair.size() == 2 and pair[1].is_valid_float():
				request_change(pair[0], pair[1].to_float())
		idx = args.find("--tune", idx + 1)


## Solo lo que se apartó del default, para que el log no se llene de ruido.
func describe_changes() -> String:
	var parts := PackedStringArray()
	for param in PARAMS:
		var name: String = param["name"]
		var value: float = get(name)
		if not is_equal_approx(value, _defaults[name]):
			# Todos los parámetros tienen paso entero, así que no hace falta
			# decimal. Ojo que GDScript no soporta %g.
			parts.append("%s=%.0f" % [name, value])

	return " ".join(parts)


func reset_all() -> void:
	for param in PARAMS:
		request_change(param["name"], _defaults[param["name"]])


## Al entrar alguien nuevo hay que ponerlo al día, o jugaría con los valores por
## defecto mientras el resto usa los ajustados.
func push_to_peer(peer_id: int) -> void:
	if not multiplayer.is_server():
		return

	for param in PARAMS:
		var name: String = param["name"]
		_broadcast.rpc_id(peer_id, name, get(name))

	# Recién después de estar al día el cliente pide lo suyo. Al revés, la puesta
	# al día le pisaría los valores que trajo por línea de comandos.
	_ready_for_overrides.rpc_id(peer_id)


@rpc("authority", "reliable")
func _ready_for_overrides() -> void:
	apply_cmdline()


@rpc("any_peer", "reliable")
func _request(param: String, value: float) -> void:
	if multiplayer.is_server():
		_broadcast.rpc(param, value)


@rpc("authority", "call_local", "reliable")
func _broadcast(param: String, value: float) -> void:
	_assign(param, value)


func _assign(param: String, value: float) -> void:
	# Se valida contra PARAMS y no se escribe cualquier propiedad: esto llega por
	# red, y un set() con un nombre arbitrario deja pisar cualquier cosa.
	for entry in PARAMS:
		if entry["name"] != param:
			continue

		set(param, clampf(value, entry["min"], entry["max"]))
		changed.emit()
		return


func _is_networked() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer)
