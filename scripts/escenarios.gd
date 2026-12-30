extends Node
## Qué escenario se juega, y el paso al siguiente después de cada partida.
##
## [b]Lo decide el servidor y lo anuncia por nombre.[/b] Los archivos viajan adentro del
## build, y el control de versión ya obliga a que las dos puntas sean el mismo, así que el
## nombre alcanza. La lista está en `server.levels` de game_config.json, y solo cuenta la
## del servidor: cambiar el orden no obliga a reenviar el cliente.
##
## [b]Se cambia al volver a la sala, no al arrancar.[/b] Así el calentamiento sirve para
## conocer el mapa que viene, y el corte cae cuando no hay nada en juego.

const Config := preload("res://scripts/game_config.gd")
const Level := preload("res://scripts/level.gd")

const FOLDER: String = "res://scenes/levels/%s.tscn"

## "--escenario X" juega siempre en ese, esté o no en la lista. Para probar uno en obra.
const ONLY_FLAG: String = "--escenario"

## El orden de la rotación. Solo la usa el servidor.
var rotation: Array[String] = []

## El que está puesto en esta máquina, por nombre de archivo.
var current: String = ""

## El que se está cargando de fondo, para que el cambio no congele la pantalla.
var _warming: String = ""

@onready var _game: Node = get_parent()


func _ready() -> void:
	# Los hijos se preparan antes que el padre: `Game.level` todavía no existe.
	current = _game.get_node("Level").scene_file_path.get_file().get_basename()

	var args := OS.get_cmdline_user_args()
	var at := args.find(ONLY_FLAG)
	var wanted: Array = Config.section("server").get("levels", [])
	if at != -1 and at + 1 < args.size():
		wanted = [args[at + 1]]

	for entry in wanted:
		if exists(str(entry)):
			rotation.append(str(entry))
		else:
			push_error("[escenarios] no existe %s" % (FOLDER % entry))
	if rotation.is_empty():
		rotation.append(current)


## Solo letras, números y guiones bajos: el nombre llega por red y termina en una ruta.
static func exists(id: String) -> bool:
	return id.is_valid_ascii_identifier() and ResourceLoader.exists(FOLDER % id)


# ---------------------------------------------------------------------------
# El servidor.
# ---------------------------------------------------------------------------

## Al abrir el servidor: el primero de la lista.
func start() -> void:
	_go(rotation[0])


## Al terminar una partida.
func advance() -> void:
	_go(following())


## El que viene. Si el actual no está en la lista, el primero.
func following() -> String:
	return rotation[(rotation.find(current) + 1) % rotation.size()]


## Se llama antes de crearle el personaje a [param peer].
func push_to_peer(peer: int) -> void:
	_change.rpc_id(peer, current)


## Que todos vayan cargando el que viene. Se llama con la partida en juego.
func warm_next() -> void:
	if following() != current:
		_warm.rpc(following())


func _go(id: String) -> void:
	if id != current:
		_change.rpc(id)
		_game.report_match("Escenario: %s" % _game.level.title)


# ---------------------------------------------------------------------------
# Todas las máquinas.
# ---------------------------------------------------------------------------

@rpc("authority", "call_local", "reliable")
func _warm(id: String) -> void:
	if id != current and id != _warming and exists(id):
		if ResourceLoader.load_threaded_request(FOLDER % id) == OK:
			_warming = id


@rpc("authority", "call_local", "reliable")
func _change(id: String) -> void:
	if id == current:
		return

	var scene: PackedScene = null
	if exists(id):
		scene = (
			ResourceLoader.load_threaded_get(FOLDER % id) if id == _warming else load(FOLDER % id)
		) as PackedScene
	_warming = ""
	var next := scene.instantiate() as Level if scene != null else null
	if next == null:
		push_error("[escenarios] no se pudo cargar %s" % id)
		_game.leave_session.call_deferred("El servidor juega en un escenario que este cliente no tiene.")
		return

	# Se saca del árbol ya y no al final del cuadro: dos escenarios a la vez son dos pisos,
	# y el nombre del nodo tiene que quedar libre.
	var old: Node = _game.level
	var place := old.get_index()
	_game.remove_child(old)
	old.queue_free()

	next.name = "Level"
	_game.add_child(next)
	_game.move_child(next, place)
	current = id
	_game.on_level_changed(next)
