extends Node
## Quiénes están en la partida: cómo se llaman, si están listos y cuánto ping tienen.
##
## El dueño es el servidor. Un cliente pide —un nombre, un color, estar listo— y lo que se
## ve en todas las pantallas es lo que el servidor contestó.
##
## [b]Es un nodo aparte de game.gd por los RPC.[/b] Godot compara los métodos de red nodo
## por nodo y, si no coinciden, bloquea los de ese nodo. Los que se agregan acá no tocan a
## los de `Main`, que es por donde un cliente viejo se entera de que está viejo.

const Config := preload("res://scripts/game_config.gd")
const Curas := preload("res://scripts/botin/curas.gd")

const MAX_NAME: int = 14
const NAMELESS: String = "Operario"

## Los bots no viajan en la lista: su nombre sale de su id, igual en todas las máquinas.
const BOT_NAMES: Array[String] = [
	"Tuerca", "Válvula", "Bulón", "Chispa", "Brea", "Caldera", "Remache", "Grasa",
	"Pistón", "Hollín", "Manija", "Sirena", "Cadena", "Fusible", "Yunque", "Tolva",
]

const PING_SECONDS: float = 2.0

## Cambió la lista. Solo para dibujar.
signal changed

## El servidor sacó a alguien por inactivo.
signal removed(id: int)

## peer_id -> {name, ready, ping}
var people: Dictionary = {}

## Cuánto puede estar alguien sin tocar nada antes de perder el lugar. 0 lo apaga.
##
## [b]Existe porque al terminar una partida ya no se echa a nadie.[/b] Antes cortar a todos
## garantizaba que nadie colgado ocupara un lugar; ahora la sala sigue, y sin esto alguien
## que se fue a dormir deja al servidor jugando solo contra bots toda la noche.
var afk_seconds: float = 180.0

## Lo que pidió cada recién llegado, hasta que el servidor lo acepta: peer_id -> {name, color}
var _asked: Dictionary = {}
var _last_active: Dictionary = {}
var _ping_in: float = 0.0

@onready var _game: Node = get_parent()


func _ready() -> void:
	afk_seconds = float(Config.section("match").get("afk_seconds", afk_seconds))
	NetworkTime.on_tick.connect(_on_tick)


func name_of(id: int) -> String:
	if id < 0:
		return BOT_NAMES[posmod(-id - 1, BOT_NAMES.size())]

	return people[id]["name"] if people.has(id) else NAMELESS


func is_ready(id: int) -> bool:
	return people.has(id) and people[id]["ready"]


func ping_of(id: int) -> int:
	return people[id]["ping"] if people.has(id) else 0


func clear() -> void:
	people.clear()
	_asked.clear()
	_last_active.clear()
	changed.emit()


# ---------------------------------------------------------------------------
# Lo que hace el servidor.
# ---------------------------------------------------------------------------

func add(id: int) -> void:
	var wanted: String = _asked.get(id, {}).get("name", "")
	people[id] = {"name": _free_name(clean_name(wanted)), "ready": false, "ping": 0}
	_last_active[id] = NetworkTime.tick
	_push()


func remove(id: int) -> void:
	_asked.erase(id)
	_last_active.erase(id)
	if people.erase(id):
		_push()


## El color que pidió, o -1 si no pidió ninguno.
func wanted_color(id: int) -> int:
	return _asked.get(id, {}).get("color", -1)


func note_request(id: int, wanted: String, color: int) -> void:
	_asked[id] = {"name": wanted, "color": color}


func set_ready(id: int, value: bool) -> void:
	if not people.has(id) or not _game.match_flow.takes_ready():
		return

	_last_active[id] = NetworkTime.tick
	people[id]["ready"] = value
	_push()


func clear_ready() -> void:
	for id in people:
		people[id]["ready"] = false
	_push()


## Si todas las personas que están jugando dijeron que sí. Se pregunta por los personajes
## y no por la lista: el que todavía no tiene el suyo no puede arrancar.
func everyone_ready() -> bool:
	var humans := 0
	for node in _game.players_node().get_children():
		var id: int = node.name.to_int()
		if id <= 0 or node.is_queued_for_deletion():
			continue
		humans += 1
		if not is_ready(id):
			return false

	return humans > 0


## Un nombre que se pueda mostrar en cualquier lado: corto, de una línea y sin símbolos que
## la tipografía no tenga o que un texto con formato interprete.
static func clean_name(raw: String) -> String:
	var allowed := RegEx.create_from_string("[^A-Za-z0-9ÁÉÍÓÚÜÑáéíóúüñ _.\\-]")
	var spaces := RegEx.create_from_string(" +")
	# Se recorta antes de limpiar: el largo de lo que manda un cliente no lo decide nadie.
	var text := allowed.sub(raw.left(64), "", true)
	text = spaces.sub(text, " ", true).strip_edges().left(MAX_NAME).strip_edges()
	return text if not text.is_empty() else NAMELESS


func _free_name(wanted: String) -> String:
	var taken: Dictionary = {}
	for id in people:
		taken[(people[id]["name"] as String).to_upper()] = true

	var result := wanted
	var number := 2
	while taken.has(result.to_upper()):
		var suffix := " %d" % number
		result = wanted.left(MAX_NAME - suffix.length()).strip_edges() + suffix
		number += 1

	return result


func _push() -> void:
	changed.emit()
	if not _game.is_hosting():
		return

	var rows: Array = []
	for id in people:
		rows.append([id, people[id]["name"], people[id]["ready"], people[id]["ping"]])
	_receive.rpc(rows)


func _process(delta: float) -> void:
	if people.is_empty() or not _game.is_hosting():
		return

	_ping_in -= delta
	if _ping_in > 0.0:
		return
	_ping_in = PING_SECONDS

	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if peer == null:
		return

	var pings := PackedInt32Array()
	for id in people:
		if id == 1 or not multiplayer.get_peers().has(id):
			continue
		var link := peer.get_peer(id)
		people[id]["ping"] = roundi(link.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME))
		pings.append_array([id, people[id]["ping"]])

	_receive_pings.rpc(pings)


func _on_tick(_delta: float, tick: int) -> void:
	if afk_seconds <= 0.0 or not _game.is_hosting():
		return

	# Esperando a que la sala se llene no hay nada que hacer: estar quieto es esperar.
	var waiting: bool = _game.match_flow.phase == MatchFlow.Phase.LOBBY and _game.match_flow.waits_to_fill()
	var limit := NetworkTime.seconds_to_ticks(afk_seconds)
	for id in people:
		# El que hostea no se puede echar a sí mismo.
		if id == 1:
			continue

		var player: Node = _game.players_node().get_node_or_null(NodePath(str(id)))
		if waiting or player == null or _is_touching(player.input):
			_last_active[id] = tick
		elif tick - int(_last_active.get(id, tick)) > limit:
			# Se vuelve a contar desde acá para no avisarle en cada tick mientras se corta.
			_last_active[id] = tick
			_game.report_match("%s quedó inactivo: afuera" % name_of(id))
			removed.emit(id)
			_removed.rpc_id(id, "Saliste de la partida por inactividad.")
			_game.drop_peer(id)


## La mira no cuenta: apunta al puntero desde el personaje, así que gira sola cuando el
## personaje reaparece en otro lado.
static func _is_touching(input: Node) -> bool:
	return (
		not is_zero_approx(input.movement) or input.jump or input.up or input.crouch
		or input.jetpack or input.shoot or input.reload or input.interact
		or input.heal != Curas.NONE
	)


# ---------------------------------------------------------------------------
# Lo que pide cada uno.
# ---------------------------------------------------------------------------

## Se presenta. Va antes que la versión, para que al aceptarlo ya se sepa cómo se llama.
func introduce_myself(wanted: String, color: int) -> void:
	if multiplayer.is_server():
		note_request(multiplayer.get_unique_id(), wanted, color)
	else:
		_introduce.rpc_id(1, wanted, color)


func toggle_ready() -> void:
	var id := multiplayer.get_unique_id()
	if multiplayer.is_server():
		set_ready(id, not is_ready(id))
	else:
		_ask_ready.rpc_id(1, not is_ready(id))


@rpc("any_peer", "reliable")
func _introduce(wanted: String, color: int) -> void:
	if multiplayer.is_server():
		note_request(multiplayer.get_remote_sender_id(), wanted, color)


@rpc("any_peer", "reliable")
func _ask_ready(value: bool) -> void:
	if multiplayer.is_server():
		set_ready(multiplayer.get_remote_sender_id(), value)


@rpc("authority", "reliable")
func _receive(rows: Array) -> void:
	people.clear()
	for row in rows:
		people[int(row[0])] = {"name": str(row[1]), "ready": bool(row[2]), "ping": int(row[3])}
	changed.emit()


@rpc("authority", "unreliable")
func _receive_pings(pings: PackedInt32Array) -> void:
	for i in range(0, pings.size() - 1, 2):
		if people.has(pings[i]):
			people[pings[i]]["ping"] = pings[i + 1]


## Diferido: estamos adentro del procesamiento de un paquete del peer que hay que soltar.
@rpc("authority", "reliable")
func _removed(why: String) -> void:
	_game.leave_session.call_deferred(why)
