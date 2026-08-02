extends Node2D
## Manejo de la sesión de red: hostear, unirse, y crear/destruir jugadores.
##
## Modelo: servidor autoritativo. Solo el servidor decide cuándo aparece o
## desaparece un jugador, y solo el servidor es dueño del estado de cada
## personaje. Los clientes mandan input y predicen localmente; netfox los
## corrige cuando difieren.

const PLAYER_SCENE: PackedScene = preload("res://scenes/player.tscn")
## Vía preload y no por class_name: así no depende del caché de clases globales,
## que las corridas headless y los binarios exportados no siempre tienen al día.
const GameVersion := preload("res://scripts/version.gd")
const DEFAULT_PORT: int = 9000
const MAX_CLIENTS: int = 8

## Se reparten en orden de llegada, alternando entre extremos del mapa para que
## dos jugadores que entran juntos no aparezcan uno encima del otro.
const SPAWN_POINTS: Array[Vector2] = [
	Vector2(200, 1100),
	Vector2(2360, 1100),
	Vector2(700, 840),
	Vector2(1820, 950),
	Vector2(1280, 540),
	Vector2(900, 690),
]

@onready var _players: Node2D = $Players
@onready var _spawner: MultiplayerSpawner = $MultiplayerSpawner
@onready var _menu: Control = $UI/Menu
@onready var _address: LineEdit = $UI/Menu/Address
@onready var _status: Label = $UI/Status
@onready var _scoreboard: RichTextLabel = $UI/Scoreboard
@onready var _crosshair: Control = $UI/Crosshair
@onready var _debug_panel: Control = $UI/DebugPanel

var _spawn_index: int = 0

## Un servidor dedicado arbitra la partida pero no tiene personaje propio. Es el
## modo honesto para probar netcode: nadie juega con 0 ms de ventaja.
var _dedicated: bool = false
var _port: int = DEFAULT_PORT

var _notice: String = ""
var _notice_seconds_left: float = 0.0

## Cuánto espera el servidor a que un peer recién llegado declare su versión.
const VERSION_TIMEOUT: float = 5.0

## peer_id -> segundos que le quedan para declararla. Un cliente viejo no conoce
## el handshake y nunca contesta, así que sin este plazo quedaría colgado
## ocupando un lugar sin personaje.
var _pending_version: Dictionary = {}


func _ready() -> void:
	_spawner.spawn_function = _spawn_player
	$UI/Menu/HostButton.pressed.connect(func(): host())
	$UI/Menu/JoinButton.pressed.connect(func(): join(_address.text))

	NetworkEvents.on_server_start.connect(_on_server_start)
	NetworkEvents.on_peer_join.connect(_on_peer_join)
	NetworkEvents.on_peer_leave.connect(_on_peer_leave)
	NetworkEvents.on_client_stop.connect(_on_client_stop)

	# ENet no avisa "no llegué" hasta que vence su propio timeout; sin esto el
	# cliente se queda en "Conectando..." para siempre y el menú no vuelve.
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.connected_to_server.connect(_on_connected_to_server)

	_handle_cmdline()


func _process(delta: float) -> void:
	if multiplayer.is_server() and not _pending_version.is_empty():
		_tick_version_timeouts(delta)

	# Va antes del corte por aviso: el marcador es información permanente y no
	# tiene por qué congelarse mientras se muestra un mensaje pasajero.
	_update_scoreboard()
	_update_crosshair()

	# Los avisos puntuales (errores de conexión, peers entrando) tapan al estado
	# de sesión unos segundos; si no, el refresco por frame los borraría enseguida.
	if _notice_seconds_left > 0.0:
		_notice_seconds_left -= delta
		_status.text = _notice
		return

	_status.text = _describe_session()


## Abre la partida en este proceso. Por defecto el host también juega; en modo
## dedicado solo arbitra.
func host(dedicated: bool = false) -> bool:
	var peer := ENetMultiplayerPeer.new()
	# Sin set_bind_ip previo, ENet ata el socket a todas las interfaces, que es
	# lo que queremos: alcanzable desde la LAN y desde afuera.
	var err := peer.create_server(_port, MAX_CLIENTS)
	if err != OK:
		_report("No se pudo abrir el puerto %d (error %d)" % [_port, err])
		return false

	_dedicated = dedicated
	multiplayer.multiplayer_peer = peer
	_menu.hide()
	_report("Escuchando en el puerto %d%s" % [
		_port, " (dedicado, sin jugador propio)" if dedicated else "",
	])
	return true


## Acepta "ip" o "ip:puerto"; el puerto explícito pisa al configurado.
func join(address: String) -> bool:
	address = address.strip_edges()
	if address.is_empty():
		address = "127.0.0.1"

	var port := _port
	# Solo un ":" quiere decir host:puerto. Con más, es una IPv6 sin puerto.
	if address.count(":") == 1:
		var parts := address.split(":")
		if parts[1].is_valid_int():
			address = parts[0]
			port = parts[1].to_int()

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		_report("No se pudo conectar a %s:%d (error %d)" % [address, port, err])
		return false

	multiplayer.multiplayer_peer = peer
	_menu.hide()
	_report("Conectando a %s:%d..." % [address, port])
	return true


## En modo dedicado no hay ventana que mirar, así que el estado va por stdout.
const NOTICE_SECONDS: float = 5.0

func _report(message: String, seconds: float = NOTICE_SECONDS) -> void:
	_notice = message
	_notice_seconds_left = seconds
	if DisplayServer.get_name() == "headless" or _dedicated:
		print("[net] ", message)


## Corre en todos los peers con los mismos datos, así el nombre y la posición
## inicial del personaje son idénticos en todas las máquinas.
func _spawn_player(data: Dictionary) -> Node:
	var player := PLAYER_SCENE.instantiate()
	player.name = str(data["peer_id"])
	player.position = data["position"]
	return player


func _on_server_start() -> void:
	Tuning.apply_cmdline()

	# El host también juega, salvo que sea un servidor dedicado.
	if not _dedicated:
		_request_spawn(multiplayer.get_unique_id())


## Todavía no le damos personaje: primero tiene que declarar su versión.
func _on_peer_join(id: int) -> void:
	if not multiplayer.is_server():
		return

	_pending_version[id] = VERSION_TIMEOUT


func _on_peer_leave(id: int) -> void:
	if not multiplayer.is_server():
		return

	_pending_version.erase(id)
	var player := _players.get_node_or_null(NodePath(str(id)))
	if player != null:
		player.queue_free()
	_report("Salió el peer %d" % id)


## Apenas conectamos declaramos quiénes somos; el servidor decide si entramos.
func _on_connected_to_server() -> void:
	_submit_version.rpc_id(1, GameVersion.CURRENT)


@rpc("any_peer", "reliable")
func _submit_version(client_version: String) -> void:
	if not multiplayer.is_server():
		return

	var id := multiplayer.get_remote_sender_id()
	_pending_version.erase(id)

	if client_version != GameVersion.CURRENT:
		_report("Rechazado el peer %d: cliente %s, servidor %s" % [
			id, client_version, GameVersion.CURRENT,
		])
		_version_rejected.rpc_id(id, GameVersion.CURRENT)
		_disconnect_soon(id)
		return

	# Diferido a propósito: estamos adentro del procesamiento de un paquete, que
	# puede caer en medio del tick loop de netfox. Crear el personaje ahí le deja
	# el historial de estados desalineado contra el del cliente, y el arma empieza
	# a reconciliar mal.
	_request_spawn.call_deferred(id)
	# Al recién llegado hay que pasarle los ajustes en curso, o jugaría con los
	# valores por defecto mientras el resto usa los que veníamos probando.
	Tuning.push_to_peer(id)
	_report("Entró el peer %d" % id)


@rpc("authority", "reliable")
func _version_rejected(server_version: String) -> void:
	_report("Tu cliente es la versión %s y el servidor corre la %s. Necesitás el cliente actualizado." % [
		GameVersion.CURRENT, server_version,
	], 20.0)
	# Diferido: estamos adentro del procesamiento del paquete y soltar el peer
	# acá mismo deja a la capa de red manipulando algo que ya no existe.
	_leave_session.call_deferred()


func _leave_session() -> void:
	multiplayer.multiplayer_peer = null
	_menu.show()


## Le damos un instante a ENet para que el RPC de rechazo salga por el cable;
## cortando en el mismo frame el paquete puede quedar sin enviar y el cliente
## se queda sin saber por qué lo echaron.
func _disconnect_soon(id: int) -> void:
	await get_tree().create_timer(0.5).timeout
	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if peer != null and multiplayer.is_server():
		peer.disconnect_peer(id)


func _tick_version_timeouts(delta: float) -> void:
	for id in _pending_version.keys():
		_pending_version[id] -= delta
		if _pending_version[id] > 0.0:
			continue

		_pending_version.erase(id)
		_report("El peer %d no declaró versión (cliente viejo): desconectado" % id)
		var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if peer != null:
			peer.disconnect_peer(id)


func _on_connection_failed() -> void:
	multiplayer.multiplayer_peer = null
	_menu.show()
	_report("No se pudo conectar: el servidor no responde")


func _on_client_stop() -> void:
	for player in _players.get_children():
		player.queue_free()
	for projectile in $Projectiles.get_children():
		projectile.queue_free()
	_menu.show()
	_report("Se cortó la conexión con el servidor")


func _request_spawn(peer_id: int) -> void:
	_spawner.spawn({"peer_id": peer_id, "position": pick_spawn_point()})


## El servidor avisa que un proyectil impactó y hay que sacarlo de todas las
## pantallas. Tolera que el peer ya lo haya descartado por su cuenta.
@rpc("authority", "call_local", "reliable")
func despawn_projectile(projectile_name: String) -> void:
	var projectile := $Projectiles.get_node_or_null(NodePath(projectile_name))
	if projectile != null:
		projectile.queue_free()


## Próximo punto de aparición, rotando entre los disponibles. Lo usa el servidor
## tanto al entrar un jugador como al respawnearlo después de morir.
func pick_spawn_point() -> Vector2:
	var point := SPAWN_POINTS[_spawn_index % SPAWN_POINTS.size()]
	_spawn_index += 1
	return point


## La mira reemplaza al cursor del sistema mientras se juega, y se lo devuelve
## al volver al menú, donde hacen falta los botones. Solo se toca cuando cambia:
## fijar el modo del mouse en cada frame es trabajo al pedo.
func _update_crosshair() -> void:
	# Con el panel de ajustes abierto hace falta el cursor real para arrastrar
	# los sliders, así que ahí no se juega ni se dibuja la mira.
	var jugando := not _menu.visible and not _debug_panel.visible
	if _crosshair.visible == jugando:
		return

	_crosshair.visible = jugando
	if DisplayServer.get_name() == "headless":
		return

	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if jugando else Input.MOUSE_MODE_VISIBLE


## Marcador de bajas. Cada jugador se identifica por su color, que es el mismo
## que el de su personaje, así no hacen falta nombres todavía.
func _update_scoreboard() -> void:
	if _players.get_child_count() == 0:
		_scoreboard.text = ""
		return

	var marcas := PackedStringArray()
	for player in _players.get_children():
		var propio: bool = player.name.to_int() == multiplayer.get_unique_id()
		marcas.append("[color=#%s]■[/color] [b]%d[/b]%s" % [
			Player.color_for_peer(player.name.to_int()).to_html(false),
			player.kills,
			" (vos)" if propio else "",
		])

	_scoreboard.text = "[center]%s[/center]" % "     ".join(marcas)


func _describe_session() -> String:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer is OfflineMultiplayerPeer:
		return "Sin conexión · v%s" % GameVersion.CURRENT

	# Un peer que se cayó sigue asignado pero ya no responde get_unique_id(): hay
	# que atajarlo acá o _process spamea errores una vez por frame.
	match peer.get_connection_status():
		MultiplayerPeer.CONNECTION_CONNECTING:
			return "Conectando..."
		MultiplayerPeer.CONNECTION_DISCONNECTED:
			return "Sin conexión"

	var role := "Cliente"
	if multiplayer.is_server():
		role = "Servidor dedicado" if _dedicated else "Servidor"
	return "%s · v%s · peer %d · %d jugador(es) · tick %d · RTT %d ms" % [
		role,
		GameVersion.CURRENT,
		multiplayer.get_unique_id(),
		_players.get_child_count(),
		NetworkTime.tick,
		roundi(NetworkTime.remote_rtt * 1000.0),
	]


## Arranque automático:
##   --server              hostea y además juega
##   --dedicated           hostea sin personaje propio (para correr en un VPS)
##   --client [ip[:puerto]] se conecta
##   --port N              puerto a usar (default 9000)
##   --sim                 deja que el NetworkSimulator de netfox conecte solo,
##                         con la latencia configurada en netfox/autoconnect
func _handle_cmdline() -> void:
	var args := OS.get_cmdline_user_args()

	var port_idx := args.find("--port")
	if port_idx != -1 and port_idx + 1 < args.size() and args[port_idx + 1].is_valid_int():
		_port = args[port_idx + 1].to_int()

	if args.has("--dedicated"):
		host.call_deferred(true)
	elif args.has("--server"):
		host.call_deferred()
	elif args.has("--client"):
		var idx := args.find("--client")
		var address := args[idx + 1] if idx + 1 < args.size() else "127.0.0.1"
		join.call_deferred(address)
	elif args.has("--sim"):
		_menu.hide()
	else:
		return

	NetworkTime.after_tick.connect(_log_positions_on_tick)


## Vuelca posiciones por stdout en ticks fijos, iguales en todos los peers, para
## poder comparar el estado de cada máquina en el mismo instante de simulación.
func _log_positions_on_tick(_delta: float, tick: int) -> void:
	if tick % 60 != 0:
		return

	var report := PackedStringArray()
	for player in _players.get_children():
		report.append("%s=(%.1f, %.1f) hp=%d impactos=%d(hs=%d) bajas=%d arma=%s" % [
			player.name, player.position.x, player.position.y,
			player.health, player.hits_taken, player.headshots_taken, player.kills,
			player.weapon_def()["id"],
		])
	var ajustes := Tuning.describe_changes()
	print("[netcheck] tick=%d %s | balas=%d | %s%s" % [
		tick, _describe_session(), $Projectiles.get_child_count(), " ".join(report),
		"" if ajustes.is_empty() else " | tuning: " + ajustes,
	])
