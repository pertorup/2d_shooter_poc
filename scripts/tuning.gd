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

const Config := preload("res://scripts/game_config.gd")

## Descripción de cada parámetro para que el panel se arme solo. Agregar uno acá
## alcanza para que aparezca en pantalla y se replique.
const PARAMS: Array[Dictionary] = [
	{"name": "gravity", "label": "Gravedad", "min": 200.0, "max": 3000.0, "step": 25.0},
	{"name": "speed", "label": "Velocidad", "min": 100.0, "max": 900.0, "step": 10.0},
	{"name": "jump_velocity", "label": "Fuerza salto", "min": 200.0, "max": 1400.0, "step": 20.0},
	{"name": "acceleration", "label": "Aceleración", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "friction", "label": "Frenado", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "max_health", "label": "Vida máxima", "min": 20.0, "max": 400.0, "step": 10.0},
	{"name": "headshot_multiplier", "label": "Multip. headshot", "min": 1.0, "max": 6.0, "step": 0.1},
]

## El salto se guarda positivo para que el slider sea intuitivo; el jugador lo
## usa hacia arriba, o sea negativo.
var gravity: float = 1300.0
var speed: float = 420.0
var jump_velocity: float = 700.0
var acceleration: float = 3600.0
var friction: float = 4200.0
var max_health: float = 100.0

## Daño, cadencia y alcance ya no viven acá: son del arma, y cada una tiene los
## suyos en el catálogo. Lo que sí es una regla global del juego es cuánto más
## duele un tiro a la cabeza.
var headshot_multiplier: float = 2.5

var _defaults: Dictionary = {}


func _ready() -> void:
	# Los defaults se guardan antes de leer el archivo: "restaurar" vuelve a los
	# valores de fábrica del código, no a los del archivo, que es justamente lo
	# que sirve cuando uno se perdió tocando números.
	for param in PARAMS:
		_defaults[param["name"]] = get(param["name"])

	# Diferido porque esto usa el autoload Weapons, que según el orden en
	# project.godot puede no existir todavía. Apoyarse en ese orden es frágil: el
	# editor reescribe el archivo desde su estado en memoria y lo reordena sin
	# aviso. Al diferir, corre cuando ya están todos.
	load_from_file.call_deferred()


## Relee el archivo de configuración. Si estamos en partida y somos el servidor,
## se replica a todos; si somos cliente, solo cambia local hasta que el servidor
## diga otra cosa.
func load_from_file() -> void:
	var values := {}
	values.merge(Config.section("player", true))
	values.merge(Config.section("game", true))

	for param in PARAMS:
		var name: String = param["name"]
		if not values.has(name):
			continue

		var wanted := float(values[name])
		_assign(name, wanted)

		# Avisar cuando el archivo pide algo fuera de rango. Sin esto el valor se
		# recorta callado y uno queda mirando un número que no puso.
		if not is_equal_approx(wanted, get(name)):
			push_warning("%s: %s esta fuera del rango [%s, %s], se usa %s" % [
				name, format_value(wanted),
				format_value(param["min"]), format_value(param["max"]),
				format_value(get(name)),
			])

	Weapons.load_from_file(true)

	if _is_networked() and multiplayer.is_server():
		broadcast_all()


## Manda todo el estado actual a todos los peers conectados.
func broadcast_all() -> void:
	if not multiplayer.is_server():
		return

	for param in PARAMS:
		var name: String = param["name"]
		_broadcast.rpc(name, get(name))

	_broadcast_weapons.rpc(Weapons.to_data())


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
			parts.append("%s=%s" % [name, format_value(value)])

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

	# El catálogo entero, no solo los números sueltos: el cliente pudo arrancar
	# con un archivo distinto, y si sus armas no fueran las mismas, el índice que
	# viaja por red significaría otra cosa en cada punta.
	_broadcast_weapons.rpc_id(peer_id, Weapons.to_data())

	# Recién después de estar al día el cliente pide lo suyo. Al revés, la puesta
	# al día le pisaría los valores que trajo por línea de comandos.
	_ready_for_overrides.rpc_id(peer_id)


@rpc("authority", "call_local", "reliable")
func _broadcast_weapons(entries: Array) -> void:
	Weapons.apply_data(entries)
	changed.emit()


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


## Casi todos los parámetros son enteros, pero el multiplicador de headshot no,
## y mostrarlo redondeado haría creer que 2.5 es 3. Ojo que GDScript no soporta
## el %g de printf, que resolvería esto solo.
static func format_value(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return str(roundi(value))

	return "%.1f" % value


func _is_networked() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer)
