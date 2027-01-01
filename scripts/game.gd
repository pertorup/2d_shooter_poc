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
const Config := preload("res://scripts/game_config.gd")
const Level := preload("res://scripts/level.gd")
const GranadaWorld := preload("res://scripts/granadas/granada_world.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")
const FuegoWorld := preload("res://scripts/fuego/fuego_world.gd")
const LootWorld := preload("res://scripts/botin/loot_world.gd")
const GoreWorld := preload("res://scripts/gore/gore_world.gd")
const Ajustes := preload("res://scripts/menu/ajustes.gd")
const Menu := preload("res://scripts/menu/menu.gd")
const Escenarios := preload("res://scripts/escenarios.gd")
const Rutas := preload("res://scripts/bots/rutas.gd")
const Sala := preload("res://scripts/sala.gd")
const DEFAULT_PORT: int = 9000
## Conexiones reales. Los bots no ocupan lugar acá: los corre el servidor.
const MAX_CLIENTS: int = 16

## Dónde aparecen los jugadores y dónde salen los objetos ya no se escribe acá.
##
## Eran dos listas de constantes con las coordenadas del único mapa que había, y
## eso ataba el código a la geometría: cambiar una plataforma de lugar obligaba a
## editar GDScript, y un mapa nuevo era imposible sin tocarlo. Ahora los puntos
## son nodos adentro del nivel, se arrastran en el editor encima del mapa que
## describen, y el juego los pregunta. Ver [Level].

## Segundos que faltan para que aparezca el próximo, y un contador para darles
## nombre único a los nodos.
var _pickup_seconds_left: float = 0.0
var _pickup_serial: int = 0

## Ids de los bots vivos. Son negativos para no poder chocar nunca con un peer.
var _bot_ids: Array[int] = []
var _next_bot_id: int = 0

## Vigilancia del ritmo, solo en el servidor.
##
## La instancia donde corre esto es *burstable*: bajo carga sostenida el
## hipervisor le quita hasta tres cuartos de la CPU. Cuando eso pasa el servidor
## no llega a los 60 ticks/s, se atrasa del reloj compartido de netfox y los
## clientes no pueden ni sincronizar — se ve exactamente como "no puedo
## conectar", sin ningún mensaje que lo explique.
##
## Antes que eso, es mejor jugar con menos bots. El presupuesto baja en cuanto se
## detecta atraso y sube de a uno cuando el ritmo se sostiene, así se acomoda
## solo a la CPU que la máquina tenga en cada momento.
const HEALTH_WINDOW_MSEC: int = 2000

## Cuánto se ignora el ritmo después de arrancar, en milisegundos.
##
## [b]Sin esto el vigilante se dispara solo.[/b] Los primeros segundos el proceso
## está cargando escenas, creando los personajes y sincronizando el reloj, así que
## las primeras ventanas leen 39-47 ticks/s **por el arranque**, no por la carga.
## Medido: tres ventanas seguidas apenas levantó el servidor, y cada una le
## sacaba un bot — el cupo se desplomaba de 5 a 1 antes de que la partida
## existiera, y desde ahí tardaba casi un minuto en recuperar cada lugar. La
## partida quedaba vacía por un problema que ya no estaba.
const HEALTH_WARMUP_MSEC: int = 8000
const TICKRATE_FLOOR: float = 54.0
const TICKRATE_HEALTHY: float = 58.5
const HEALTHY_WINDOWS_TO_GROW: int = 5

var _bot_budget: int = -1
var _health_msec: int = 0
var _health_tick: int = 0
var _healthy_windows: int = 0

## El último ritmo medido, para poder mirarlo sin esperar a que el regulador
## reaccione.
##
## [b]Existe porque "el juego anda mal" no es un dato.[/b] El regulador ya medía el
## ritmo cada dos segundos, pero solo hablaba cuando bajaba el cupo: un servidor
## oscilando entre 54 y 58 ticks/s —que es donde el juego se siente peor, porque el
## reloj compartido se atrasa sin que nadie saque bots— no dejaba ni una línea en el
## log. Con el ritmo en cada `netcheck` alcanza mirar el journal para saber si el
## problema es la CPU del servidor o es otra cosa.
var _health_rate: float = 0.0

## Búsqueda de partida: a qué máquina y qué puertos ya se probaron en este
## intento, para no rebotar entre dos que están llenas.
var _last_host: String = ""
var _tried_ports: Array[int] = []

@onready var _players: Node2D = $Players
@onready var _pickups: Node2D = $Pickups
@onready var _gore: GoreWorld = $Gore

## Los cofres y las armas del piso.
@onready var loot: LootWorld = $Loot
@onready var tachos: Node2D = $Tachos
@onready var granadas: GranadaWorld = $Granadas
@onready var fuego: FuegoWorld = $Fuego
@onready var _spawner: MultiplayerSpawner = $MultiplayerSpawner
@onready var _menu: Menu = $UI/Menu
@onready var _status: Label = $UI/Status
@onready var _crosshair: Control = $UI/Crosshair
@onready var _debug_panel: Control = $UI/DebugPanel
@onready var _headshot: Label = $UI/Headshot
@onready var _banner: Label = $UI/MatchBanner

## Quién decide si hay partida, cuándo empieza y cuándo termina. Ver [MatchFlow].
@onready var match_flow: MatchFlow = $MatchFlow

## Quiénes están, cómo se llaman y si están listos. Ver [Sala].
@onready var sala: Sala = $Sala

## El escenario que se está jugando. Ver [Level].
##
## El de `main.tscn` es solo con el que se abre el juego: después lo cambia el servidor
## entre partidas. Ver scripts/escenarios.gd.
@onready var level: Level = $Level

@onready var escenarios: Escenarios = $Escenarios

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

## Lo mismo pero visto desde el cliente: cuánto espera a que el servidor lo meta
## en la partida.
##
## Existe porque cuando los métodos RPC no coinciden entre las dos puntas, Godot
## bloquea **todos** los mensajes por checksum. Ni el control de versión llega a
## contestar, así que sin este plazo la pantalla se queda en "Conectando..."
## indefinidamente y sin una sola pista de qué pasó. Pasó exactamente eso.
const JOIN_TIMEOUT: float = 8.0
var _join_deadline: float = 0.0

## Entramos a la partida pero el reloj de simulación no avanza. Es lo que se ve
## cuando el servidor está sobrecargado y no sostiene el tickrate.
const STALL_TIMEOUT: float = 6.0
var _stall_deadline: float = 0.0
var _stall_tick: int = 0


func _ready() -> void:
	# Se fija la identidad del build al arrancar, antes de que haya red.
	print("[net] build ", GameVersion.full())

	_spawner.spawn_function = _spawn_player
	$PickupSpawner.spawn_function = _spawn_pickup
	_menu.host_asked.connect(func() -> void: host())
	_menu.join_asked.connect(func(address: String) -> void: join(address))
	_menu.leave_asked.connect(func() -> void: leave_session())

	# El cambio de fase lo emiten las dos puntas —el servidor al decidirlo, el
	# cliente al recibir el aviso— así que esto corre en todas las máquinas. Es
	# lo que permite que la limpieza local del arranque de partida no necesite un
	# RPC propio.
	match_flow.phase_changed.connect(_on_phase_changed)
	_players.child_exiting_tree.connect(func(node: Node) -> void: _gore.clear(node.name.to_int()))
	_players.child_exiting_tree.connect(_on_player_leaving)

	NetworkEvents.on_server_start.connect(_on_server_start)
	NetworkEvents.on_peer_join.connect(_on_peer_join)
	NetworkEvents.on_peer_leave.connect(_on_peer_leave)
	NetworkEvents.on_client_stop.connect(_on_client_stop)

	# ENet no avisa "no llegué" hasta que vence su propio timeout; sin esto el
	# cliente se queda en "Conectando..." para siempre y el menú no vuelve.
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.connected_to_server.connect(_on_connected_to_server)

	_handle_cmdline()


## Las teclas se resuelven en _enter_tree y no en _ready porque los hijos hacen su
## _ready antes que el padre: el panel de ajustes se arma leyendo qué tecla tiene
## cada acción, y desde _ready llegaríamos tarde y mostraría las de fábrica.
##
## Se aplica siempre el esquema de fábrica y **no se lee el archivo guardado**:
## los controles están fijos por ahora y el panel ya no los ofrece. El porqué
## está en `Controls.DEFAULT_SCHEME`. "--scheme N" lo sigue pisando, que es lo
## que hace falta para probar los otros.
func _enter_tree() -> void:
	# Sin esto, con dos ventanas abiertas un mismo joystick maneja a los dos personajes.
	Input.ignore_joypad_on_unfocused_application = true

	# Antes que nada: las palancas de red globales se escriben sobre los autoloads
	# de netfox, y tienen que estar puestas antes de que exista un solo personaje.
	# Ver [Netcode].
	Netcode.apply_cmdline()

	Controls.apply(Controls.DEFAULT_SCHEME)
	Controls.load_tunable()
	Controls.apply_cmdline()
	Ajustes.load_saved()
	Ajustes.apply_volume()
	Ajustes.apply_window()


func _input(event: InputEvent) -> void:
	Controls.note_device(event)


func _process(delta: float) -> void:
	if multiplayer.is_server() and not _pending_version.is_empty():
		_tick_version_timeouts(delta)

	if _join_deadline > 0.0:
		_tick_join_timeout(delta)
	elif _stall_deadline > 0.0:
		_tick_stall_timeout(delta)

	# Las dos vigilancias del servidor corren **solo con la partida en juego**, y
	# no es una optimización: son medidas relativas a una partida.
	#
	# `_watch_tickrate` compara ticks contra reloj de pared para decidir si la
	# máquina da abasto. En una sala de espera el servidor hace muchísimo menos
	# trabajo, así que la ventana mediría otra cosa y —peor— la transición de fase
	# le mete un pico que lee como servidor sobrecargado: bajaría el cupo de bots
	# a cero justo antes de arrancar, y tarda diez segundos en recuperar cada uno.
	# `_tick_pickups` es lo mismo pero de juego: no tiene sentido sembrar jetpacks
	# en un mapa donde todavía no empezó nada.
	if _is_networked() and multiplayer.is_server() and match_flow.is_live():
		_watch_tickrate()
		_tick_pickups(delta)

	# Va antes del corte por aviso: el marcador es información permanente y no
	# tiene por qué congelarse mientras se muestra un mensaje pasajero.
	_update_banner()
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
	_menu.close()
	_report("Escuchando en el puerto %d%s" % [
		_port, " (dedicado, sin jugador propio)" if dedicated else "",
	])
	return true


## Acepta "ip" o "ip:puerto"; el puerto explícito pisa al configurado.
##
## [param fresh] distingue un intento nuevo del jugador de un salto automático a
## otra partida: en el primero se olvida qué puertos ya se probaron.
func join(address: String, fresh: bool = true) -> bool:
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

	if fresh:
		_tried_ports.clear()

	_last_host = address
	_tried_ports.append(port)

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		_report("No se pudo conectar a %s:%d (error %d)" % [address, port, err])
		return false

	multiplayer.multiplayer_peer = peer
	_menu.show_connecting(address)
	_report("Conectando a %s:%d..." % [address, port])
	return true


## En modo dedicado no hay ventana que mirar, así que el estado va por stdout.
const NOTICE_SECONDS: float = 5.0

func _report(message: String, seconds: float = NOTICE_SECONDS) -> void:
	_notice = message
	_notice_seconds_left = seconds
	_menu.notice(message)
	if DisplayServer.get_name() == "headless" or _dedicated:
		print("[net] ", message)


## Corre en todos los peers con los mismos datos, así el nombre y la posición
## inicial del personaje son idénticos en todas las máquinas.
func _spawn_player(data: Dictionary) -> Node:
	var player := PLAYER_SCENE.instantiate()
	player.name = str(data["peer_id"])
	player.position = data["position"]
	# Viaja en el spawn para que todos los peers sepan que ese personaje es un
	# bot; el input igual lo genera solo el servidor, que es su autoridad.
	player.bot_profile = data.get("bot", "")
	Player.assign_color(data["peer_id"], int(data.get("color", data["peer_id"])))
	_color_of[player.name] = int(data.get("color", 0))
	return player


## Color de cada personaje vivo, por nombre de nodo. Lo mira el servidor para no
## repetir. Ver [method _free_color].
var _color_of: Dictionary = {}


## [param wanted] si está libre; si no, el primero que no esté usando nadie.
func _free_color(wanted: int = -1) -> int:
	var used: Dictionary = {}
	for node in _players.get_children():
		if not node.is_queued_for_deletion():
			used[_color_of.get(node.name, -1)] = true

	if wanted >= 0 and wanted < Player.COLORS.size() and not used.has(wanted):
		return wanted

	for slot in Player.COLORS.size():
		if not used.has(slot):
			return slot

	return _players.get_child_count()


var _last_phase: int = MatchFlow.Phase.IDLE


## Arrancó una partida: cada máquina tira lo suyo.
##
## En el servidor esto corre **después** de `begin_match()`, que es quien resetea
## el estado autoritativo; acá solo va lo que no viaja por red y por lo tanto
## cada peer tiene que limpiar por su cuenta.
func _on_phase_changed(to: int) -> void:
	# Volver a la sala también es empezar de cero: el servidor mudó y revivió a todos.
	var from := _last_phase
	_last_phase = to
	if to == MatchFlow.Phase.IDLE:
		_gore.clear_all()
		loot.clear_all()
		tachos.clear_all()
		granadas.clear_all()
		fuego.clear_all()
	if to != MatchFlow.Phase.LIVE and not (
		to == MatchFlow.Phase.LOBBY and from == MatchFlow.Phase.RESULTS
	):
		return

	_gore.clear_all()
	loot.clear_all()
	tachos.clear_all()
	granadas.clear_all()
	fuego.clear_all()
	for node in _players.get_children():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			player.on_match_started()


## El que se va se lleva su arma: ya no hay quien la reclame al volver.
func _on_player_leaving(node: Node) -> void:
	if _is_networked() and multiplayer.is_server():
		loot.retire_drop(node.name.to_int())


func _on_server_start() -> void:
	Tuning.apply_cmdline()
	# Antes de que exista nadie que tenga que estar parado en algún lado.
	escenarios.start()
	Rutas.prepare(level)

	# El host también juega, salvo que sea un servidor dedicado.
	#
	# La guarda de "ya existe" es nueva y hace falta desde que hay ciclo de
	# partida: `on_server_start` se emite una vez por cada `host()`, y volver al
	# menú y volver a abrir partida en el mismo proceso pasó de ser imposible a
	# ser la vuelta normal del ciclo. Sin la guarda, el segundo host pide un
	# segundo personaje con el mismo nombre, Godot lo renombra, y todo el código
	# que busca jugadores por nombre deja de encontrar al bueno.
	if not _dedicated and not _players.has_node(NodePath(str(multiplayer.get_unique_id()))):
		sala.introduce_myself(Ajustes.player_name, Ajustes.color)
		sala.add(multiplayer.get_unique_id())
		_request_spawn(multiplayer.get_unique_id())

	# [b]Acá ya no se levantan bots.[/b] Antes el servidor arrancaba la partida
	# solo y la dejaba corriendo para siempre; ahora los bots son parte de una
	# partida, y la partida la abre [MatchFlow] cuando hay al menos una persona.
	# Lo único que queda enganchado es el reajuste al tocar los parámetros, y por
	# la misma razón que arriba tiene que tolerar que esto corra dos veces.
	if not Tuning.changed.is_connected(sync_bots):
		Tuning.changed.connect(sync_bots)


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
	_report("Salió %s (peer %d)" % [sala.name_of(id), id])
	sala.remove(id)
	# Se liberó un lugar: si el relleno está activo, entra un bot a ocuparlo.
	# Con la misma separación que al entrar, y por el mismo motivo.
	_sync_bots_soon()


## Apenas conectamos declaramos quiénes somos; el servidor decide si entramos.
func _on_connected_to_server() -> void:
	_join_deadline = JOIN_TIMEOUT
	sala.introduce_myself(Ajustes.player_name, Ajustes.color)
	_submit_version.rpc_id(1, GameVersion.full())


## Si el servidor nunca nos dio personaje, algo del saludo no funcionó y hay que
## decirlo. El caso abrumadoramente más común es un cliente desactualizado.
func _tick_join_timeout(delta: float) -> void:
	if _players.has_node(NodePath(str(multiplayer.get_unique_id()))):
		_join_deadline = 0.0
		_menu.close()
		# Ya tenemos personaje, pero si el reloj no arranca la partida no corre.
		# Pasa cuando el servidor no sostiene el tickrate: se atrasa del reloj
		# compartido y el cliente nunca logra alinearse. Sin este aviso se ve
		# igual que un problema de conexión.
		_stall_deadline = STALL_TIMEOUT
		_stall_tick = NetworkTime.tick
		return

	_join_deadline -= delta
	if _join_deadline > 0.0:
		return

	leave_session.call_deferred(
		"Conectó pero el servidor nunca lo hizo entrar a la partida. " +
		"Casi siempre es un cliente desactualizado: pedí el build nuevo."
	)


## El reloj de simulación tiene que avanzar. Si no lo hace, el servidor no está
## dando el tickrate y la partida no corre para nadie.
func _tick_stall_timeout(delta: float) -> void:
	if NetworkTime.tick > _stall_tick:
		# Arrancó: no hace falta seguir vigilando.
		_stall_deadline = 0.0
		return

	_stall_deadline -= delta
	if _stall_deadline > 0.0:
		return

	_stall_deadline = 0.0
	_report(
		"Entraste a la partida pero la simulación no arranca: el servidor no " +
		"está dando el ritmo. Probá de nuevo en unos minutos.",
		25.0
	)


@rpc("any_peer", "reliable")
func _submit_version(client_version: String) -> void:
	if not multiplayer.is_server():
		return

	var id := multiplayer.get_remote_sender_id()
	_pending_version.erase(id)

	if client_version != GameVersion.full():
		_report("Rechazado el peer %d: cliente %s, servidor %s" % [
			id, client_version, GameVersion.full(),
		])
		_version_rejected.rpc_id(id, GameVersion.full())
		drop_peer(id)
		return

	# Los bots no ocupan cupo: se van solos para hacerle lugar a una persona. Lo
	# que no entra es gente de más.
	#
	# La segunda condición es el corte del final de partida: entrar cuando faltan
	# treinta segundos es entrar a ver el marcador de otros. Ver
	# [method MatchFlow.accepts_joins].
	if human_count() >= int(Tuning.match_size) or not match_flow.accepts_joins():
		_report("Rechazado el peer %d: partida llena o por terminar (%d)" % [
			id, int(Tuning.match_size),
		])
		# Se le pasan las partidas hermanas para que siga buscando solo, en vez de
		# quedarse afuera sin saber que hay lugar al lado.
		_match_full.rpc_id(id, int(Tuning.match_size), _sibling_ports())
		drop_peer(id)
		return

	# Diferido a propósito: estamos adentro del procesamiento de un paquete, que
	# puede caer en medio del tick loop de netfox. Crear el personaje ahí le deja
	# el historial de estados desalineado contra el del cliente, y el arma empieza
	# a reconciliar mal.
	# El escenario va primero: todo lo que sigue está ubicado en él.
	escenarios.push_to_peer(id)
	sala.add(id)
	_request_spawn.call_deferred(id)
	# El ajuste de bots va separado en el tiempo, no en el mismo frame.
	#
	# Al entrar alguien hay que sacar un bot, y si el cliente recibe la creación
	# de su personaje junto con la baja del bot, alcanza a crear el nodo del bot y
	# liberarlo antes de que netfox termine de inicializarlo. Los sincronizadores
	# intentan desconectar señales que nunca llegaron a conectar y el cliente se
	# cierra de golpe. Medido: 2 de cada 4 conexiones caían así.
	_sync_bots_soon()
	# Al recién llegado hay que pasarle los ajustes en curso, o jugaría con los
	# valores por defecto mientras el resto usa los que veníamos probando.
	Tuning.push_to_peer(id)
	# Y en qué punto de la partida está entrando: los cambios de fase son avisos
	# puntuales, así que el que llega tarde no se enteró de ninguno.
	match_flow.push_to_peer(id)
	# Después de la fase, que al llegar deja todo como al empezar.
	loot.push_to_peer(id)
	tachos.push_to_peer(id)
	granadas.push_to_peer(id)
	fuego.push_to_peer(id)
	_report("Entró %s (peer %d)" % [sala.name_of(id), id])


## Las otras partidas que corren en esta misma máquina, cada una en su puerto.
func _sibling_ports() -> Array:
	var others: Array = []
	for entry in Config.section("server").get("match_ports", []):
		var port := int(entry)
		if port != _port:
			others.append(port)

	return others


@rpc("authority", "reliable")
func _match_full(size: int, alternates: Array) -> void:
	# Diferido: hay que soltar el peer actual antes de abrir otro, y estamos
	# adentro del procesamiento de un paquete de ese mismo peer.
	_hop_to_sibling.call_deferred(size, alternates)


## Salta a la próxima partida con lugar. Va guardando las que ya probó para no
## quedar rebotando entre dos llenas.
func _hop_to_sibling(size: int, alternates: Array) -> void:
	# Antes de soltar el peer, no después: la partida que dejamos tiene que
	# desaparecer entera —personajes, reloj y todo— o la siguiente hereda sus
	# nodos y su tick. Ver [method _teardown_session].
	_teardown_session()
	_go_offline()

	for entry in alternates:
		var port := int(entry)
		if _tried_ports.has(port):
			continue

		_report("Partida completa (%d). Buscando otra..." % size)
		join("%s:%d" % [_last_host, port], false)
		return

	_menu.show_main()
	_report("Todas las partidas están completas (%d jugadores cada una)." % size, 20.0)


@rpc("authority", "reliable")
func _version_rejected(server_version: String) -> void:
	# Diferido: estamos adentro del procesamiento del paquete y soltar el peer
	# acá mismo deja a la capa de red manipulando algo que ya no existe.
	leave_session.call_deferred(
		"Tu cliente es la versión %s y el servidor corre la %s. Necesitás el cliente actualizado." % [
			GameVersion.full(), server_version,
		]
	)


## Vuelve al menú, hosteando o conectado. [param why] es lo que se le explica al jugador.
func leave_session(why: String = "") -> void:
	_join_deadline = 0.0
	_stall_deadline = 0.0
	var peer := multiplayer.multiplayer_peer
	_teardown_session()
	_go_offline()
	# Soltarlo no avisa: sin cerrarlo, del otro lado seguimos ocupando un lugar hasta que
	# venza el plazo de ENet.
	if peer != null:
		peer.close()

	_menu.show_main()
	_notice_seconds_left = 0.0
	if not why.is_empty():
		_report(why, 25.0)


## Deja este proceso como si nunca hubiera estado en una partida.
##
## [b]Existe porque soltar el peer no es desconectarse.[/b] netfox llama a
## `NetworkTime.stop()` desde `on_client_stop`, y esa señal la dispara la caída
## del servidor — no el `multiplayer_peer = null` que hacemos nosotros al volver
## al menú o al saltar a otra partida. Sin esto, el reloj de red queda activo, y
## el `NetworkTime.start()` de la conexión siguiente contesta
## `ERR_ALREADY_IN_USE` y **no vuelve a sincronizar**: el cliente sigue corriendo
## el tick del servidor anterior contra un servidor que va por otro número. Todo
## lo que está indexado por tick —el historial de posiciones, la compensación de
## lag, la vuelta del respawn— pasa a leer el casillero equivocado, y se ve
## exactamente como "aparezco en otro lado".
##
## Es un camino que casi no se recorría cuando una partida duraba para siempre.
## Con un ciclo que termina y devuelve a todos al menú, se recorre en cada vuelta.
func _teardown_session() -> void:
	for player in _players.get_children():
		player.queue_free()
	for projectile in $Projectiles.get_children():
		projectile.queue_free()
	# Los pickups se quedaban: al reconectar, el spawner mandaba los del piso
	# nuevo mientras los viejos seguían ahí, Godot renombraba los que llegaban y
	# `despawn_pickup` —que busca por nombre— no volvía a encontrarlos nunca. El
	# jetpack ya levantado quedaba dibujado en el piso para siempre.
	for pickup in _pickups.get_children():
		pickup.queue_free()

	loot.clear_all()
	tachos.clear_all()
	granadas.clear_all()
	fuego.clear_all()

	# Lo que es de haber hosteado: quedaba para el que abría una segunda partida.
	_bot_ids.clear()
	_bot_budget = -1
	_pending_version.clear()
	_color_of.clear()
	sala.clear()
	match_flow.forget()

	NetworkTime.stop()


## Le damos un instante a ENet para que el RPC de rechazo salga por el cable;
## cortando en el mismo frame el paquete puede quedar sin enviar y el cliente
## se queda sin saber por qué lo echaron.
func drop_peer(id: int) -> void:
	await get_tree().create_timer(0.5).timeout
	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	# Al que se le explicó por qué, se va solo antes de que haga falta cortarle.
	if peer != null and multiplayer.is_server() and multiplayer.get_peers().has(id):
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
	_go_offline()
	_menu.show_main()
	_report("No se pudo conectar: el servidor no responde")


func _on_client_stop() -> void:
	_teardown_session()
	# Diferido: esto lo dispara el propio peer.
	_go_offline.call_deferred()
	_menu.show_main()

	# Si seguíamos esperando entrar, no es una caída cualquiera: nunca llegamos a
	# tener personaje. El caso típico es un cliente desactualizado, al que Godot
	# le bloquea los RPC por checksum y por eso ni el control de versión le
	# contesta; el servidor lo expulsa por plazo vencido y esto es lo único que
	# el jugador llega a ver.
	if _join_deadline > 0.0:
		_join_deadline = 0.0
		_report(
			"Se cortó la conexión sin llegar a entrar a la partida. " +
			"Casi siempre es un cliente desactualizado: pedí el build nuevo.",
			25.0
		)
		return

	_report("Se cortó la conexión con el servidor")


func _request_spawn(peer_id: int) -> void:
	_spawner.spawn({
		"peer_id": peer_id, "position": pick_spawn_point(),
		"color": _free_color(sala.wanted_color(peer_id)),
	})


func _exit_tree() -> void:
	Rutas.stop()


func _is_networked() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer != null and not (peer is OfflineMultiplayerPeer)


## Deja la red como al abrir el juego. Con el peer en null, cada `get_unique_id()` del HUD
## es un error por cuadro.
func _go_offline() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


## Si este proceso es el servidor de una partida, juegue o no.
func is_hosting() -> bool:
	return _is_networked() and multiplayer.is_server()


## Mide cada dos segundos cuántos ticks logró simular el servidor contra cuánto
## tiempo real pasó, y ajusta el presupuesto de bots.
##
## Se compara contra el reloj de pared y no contra otra medida interna: el
## problema es justamente que el reloj real avanza y la simulación no.
func _watch_tickrate() -> void:
	var now := Time.get_ticks_msec()
	if _health_msec == 0:
		# Se arranca a medir recién pasado el calentamiento: ver HEALTH_WARMUP_MSEC.
		_health_msec = now + HEALTH_WARMUP_MSEC
		_health_tick = NetworkTime.tick
		return

	if now < _health_msec:
		# Todavía calentando. Se sigue corriendo la referencia para que la primera
		# ventana real no incluya nada del arranque.
		_health_tick = NetworkTime.tick
		return

	var elapsed := now - _health_msec
	if elapsed < HEALTH_WINDOW_MSEC:
		return

	var rate := float(NetworkTime.tick - _health_tick) * 1000.0 / float(elapsed)
	_health_msec = now
	_health_tick = NetworkTime.tick
	_health_rate = rate

	if rate < TICKRATE_FLOOR:
		_healthy_windows = 0
		var budget := maxi(0, _bot_ids.size() - 1)
		if _bot_budget < 0 or budget < _bot_budget:
			_bot_budget = budget
			_report("Ritmo bajo (%.0f ticks/s): bajo a %d bots" % [rate, _bot_budget])
			sync_bots()
		return

	if rate < TICKRATE_HEALTHY:
		_healthy_windows = 0
		return

	# Sostenido: recuperar de a un bot, sin volar de vuelta al tope.
	_healthy_windows += 1
	if _healthy_windows < HEALTHY_WINDOWS_TO_GROW:
		return

	_healthy_windows = 0
	if _bot_budget >= 0 and _bot_budget < int(Tuning.match_size):
		_bot_budget += 1
		_report("Ritmo estable: subo a %d bots" % _bot_budget)
		sync_bots()


## Personas en la partida. Los bots tienen id negativo, así que alcanza el signo
## para distinguirlos.
## Separación entre un alta/baja de jugador y el reajuste de bots. Lo bastante
## para que cada cambio de la escena le llegue al cliente por su cuenta.
const BOT_SYNC_DELAY: float = 0.75


func _sync_bots_soon() -> void:
	await get_tree().create_timer(BOT_SYNC_DELAY).timeout
	sync_bots()


func human_count() -> int:
	var humans := 0
	for player in _players.get_children():
		# queue_free() saca el nodo recién al final del frame, y el recuento
		# corre antes: sin este filtro, al irse alguien se sigue contando su
		# lugar y el bot que debería reemplazarlo nunca entra.
		if player.is_queued_for_deletion():
			continue

		if player.name.to_int() > 0:
			humans += 1

	return humans


## Completa la partida hasta el cupo con bots, o los saca si sobran.
##
## Se llama al arrancar, al entrar o salir alguien, y al tocar los parámetros.
## Como el cupo se calcula siempre contra la cantidad de personas del momento,
## que entre alguien real echa a un bot sin necesidad de lógica aparte.
func sync_bots() -> void:
	if not multiplayer.is_server():
		return

	var wanted := 0
	# Fuera de la partida no hay bots: en la sala de espera confundirían la
	# cuenta de cuánta gente hay, y con el servidor vacío eran justamente lo que
	# lo tenía simulando 24 horas por día. Ver [MatchFlow.wants_bots].
	if Tuning.fill_with_bots >= 0.5 and match_flow.wants_bots():
		wanted = maxi(0, int(Tuning.match_size) - human_count())
		# El presupuesto lo fija la vigilancia de ritmo: si la máquina no da,
		# la partida corre con menos bots antes que volverse injugable.
		if _bot_budget >= 0:
			wanted = mini(wanted, _bot_budget)

	var current := _bot_ids.size()

	while _bot_ids.size() < wanted:
		# Ids negativos: no pueden chocar con un peer real, y sirven de marca de
		# "esto no es de nadie" en todo el resto del código.
		_next_bot_id -= 1
		_bot_ids.append(_next_bot_id)
		_spawner.spawn({
			"peer_id": _next_bot_id,
			"position": pick_spawn_point(),
			"bot": "simulado",
			"color": _free_color(),
		})

	while _bot_ids.size() > wanted:
		var id: int = _bot_ids.pop_back()
		var bot := _players.get_node_or_null(NodePath(str(id)))
		if bot != null:
			bot.queue_free()

	if _bot_ids.size() != current:
		_report("Partida %d/%d (%d personas, %d bots)" % [
			human_count() + _bot_ids.size(), int(Tuning.match_size),
			human_count(), _bot_ids.size(),
		])


# ---------------------------------------------------------------------------
# Lo que [MatchFlow] necesita del mundo. Todo esto corre solo en el servidor.
#
# Vive acá y no en MatchFlow porque el dueño de la escena es este archivo: los
# jugadores, los pickups y los proyectiles cuelgan de Main, y quién puede
# tocarlos es una decisión de este nodo. MatchFlow decide *cuándo*.
# ---------------------------------------------------------------------------

## El contenedor de personajes, para que MatchFlow pueda recorrerlo sin conocer
## la forma de la escena.
func players_node() -> Node2D:
	return _players


## Un aviso de partida, por la misma vía que el resto de los avisos de red.
func report_match(message: String) -> void:
	_report(message)


## Deja el mapa como recién arrancado: sin bots, sin jetpacks tirados y sin nada
## en vuelo.
##
## [b]No toca a las personas.[/b] Destruir y recrear un Player en caliente es el
## caso que ya cerró clientes de golpe —los sincronizadores de netfox desconectan
## señales que nunca llegaron a conectarse, ver el comentario de `_submit_version`—
## y hacerlo con toda la partida a la vez sería ese mismo bug multiplicado. El
## estado de una persona se resetea en su lugar, con [method Player.reset_for_match].
func clear_match_world() -> void:
	if not multiplayer.is_server():
		return

	for id in _bot_ids:
		var bot := _players.get_node_or_null(NodePath(str(id)))
		if bot != null:
			bot.queue_free()
	_bot_ids.clear()

	for pickup in _pickups.get_children():
		# Por nombre y por RPC, igual que cuando alguien lo levanta: los clientes
		# tienen su propia copia del nodo y nadie más se la va a sacar.
		despawn_pickup.rpc(String(pickup.name))

	for node in $Projectiles.get_children():
		if node is Bullet:
			despawn_projectile.rpc(String(node.name))


## Arranca una partida nueva. Es el único lugar del programa donde el marcador
## vuelve a cero.
func begin_match() -> void:
	if not multiplayer.is_server():
		return

	clear_match_world()

	# El sorteo de puntos de aparición vuelve a empezar por el primero: si no, dos
	# partidas seguidas repartirían la gente en un orden distinto y la segunda
	# podría amontonar a todos en la misma punta del mapa.
	_spawn_index = 0
	_reset_players()

	# La medición del ritmo arranca de cero con la partida: la ventana que venía
	# midiendo incluye la sala de espera, donde el servidor hacía otro trabajo.
	# Ver HEALTH_WARMUP_MSEC, que es la misma idea aplicada al arranque del proceso.
	_health_msec = 0
	_healthy_windows = 0

	_schedule_pickup()


func _reset_players() -> void:
	for node in _players.get_children():
		var player := node as Player
		if player == null or player.is_queued_for_deletion():
			continue
		player.reset_for_match(pick_spawn_point())


## Rellena la partida hasta el cupo. Lo llama MatchFlow al entrar en juego; el
## resto del tiempo el relleno lo dispara una alta o una baja de jugador.
func fill_with_bots() -> void:
	sync_bots()


## Devuelve a las personas a la sala: vivas, con el marcador en cero y sin bots alrededor.
## Es también cuando se cambia de escenario.
func reset_people() -> void:
	clear_match_world()
	escenarios.advance()
	_reset_players()


## Se cambió el escenario. Corre en todas las máquinas, con el nuevo ya en su lugar: acá se
## tira todo lo que estaba apoyado en el anterior o lo recordaba.
func on_level_changed(to: Level) -> void:
	level = to
	_spawn_index = 0
	_gore.clear_all()
	loot.build(to)
	tachos.build(to)
	granadas.clear_all()
	fuego.clear_all()
	if _is_networked() and multiplayer.is_server():
		Rutas.prepare(to)
	$Vision.forget_level()
	for node in $Projectiles.get_children():
		# Las balas son de netfox y las saca el servidor, con aviso.
		if not node is Bullet:
			node.queue_free()

	for node in _players.get_children():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			player.on_level_changed()


# ---------------------------------------------------------------------------
# Jetpacks tirados en el mapa
# ---------------------------------------------------------------------------

const JETPACK_PICKUP: PackedScene = preload("res://scenes/jetpack_pickup.tscn")


## Corre en todos los peers con los mismos datos, igual que el spawn de un
## jugador. Va por MultiplayerSpawner y no por un RPC suelto porque así un
## cliente que entra a mitad de partida recibe los que ya están en el piso, que
## con un aviso puntual se habría perdido.
func _spawn_pickup(data: Dictionary) -> Node:
	var pickup := JETPACK_PICKUP.instantiate()
	pickup.name = "Jetpack%d" % int(data["serial"])
	pickup.position = data["position"]
	return pickup


## Sortea cuándo aparece el próximo. El intervalo es aleatorio y no fijo para que
## nadie pueda pararse en el punto de aparición a esperar el reloj.
func _schedule_pickup() -> void:
	var low := minf(Tuning.jetpack_spawn_min, Tuning.jetpack_spawn_max)
	var high := maxf(Tuning.jetpack_spawn_min, Tuning.jetpack_spawn_max)
	_pickup_seconds_left = randf_range(low, high)


## Reloj de aparición y detección de quién lo levantó. Solo en el servidor.
func _tick_pickups(delta: float) -> void:
	_collect_pickups()

	_pickup_seconds_left -= delta
	if _pickup_seconds_left > 0.0:
		return

	_schedule_pickup()

	if _pickups.get_child_count() >= int(Tuning.jetpack_max_items):
		return

	var free_points := free_pickup_points()
	if free_points.is_empty():
		return

	_pickup_serial += 1
	$PickupSpawner.spawn({
		"serial": _pickup_serial,
		"position": free_points[randi() % free_points.size()],
	})


## Los puntos sin nada encima. No dos cosas en el mismo lugar: quedarían encimadas y se
## levantarían las dos de una pasada.
##
## Por distancia y no por igualdad: lo que flota no está exactamente en su punto.
func free_pickup_points() -> Array[Vector2]:
	var taken: Array[Vector2] = loot.kit_positions()
	for pickup in _pickups.get_children():
		taken.append(pickup.position)

	return level.pickup_points().filter(func(point: Vector2) -> bool:
		return taken.all(func(used: Vector2) -> bool: return used.distance_to(point) > 40.0)
	)


## Quién tocó qué. Lo resuelve solo el servidor, como el daño: es el único que
## puede decidir sin que dos máquinas se contradigan sobre quién llegó primero.
func _collect_pickups() -> void:
	for pickup in _pickups.get_children():
		if pickup.is_queued_for_deletion():
			continue

		var rect: Rect2 = pickup.pickup_rect()
		for node in _players.get_children():
			var player := node as Player
			# Un muerto esperando reaparecer está quieto y oculto en su punto de
			# aparición: sin este filtro juntaría lo que le caiga cerca.
			if player == null or player.dead or player.is_queued_for_deletion():
				continue

			# [b]Los bots no lo levantan, por ahora.[/b] No saben usarlo salvo
			# para frenar una caída, así que con nueve dando vueltas se llevarían
			# casi todos los que aparecen y quedaría imposible probar la mecánica.
			# Es una decisión de esta etapa, no del juego: cuando los bots tengan
			# criterio para volar, se saca esta línea y compiten de igual a igual.
			if player.name.to_int() < 0:
				continue

			if not rect.intersects(player.hitbox_at_tick(NetworkTime.tick)):
				continue

			# Ya tenía uno: se le rellena el tanque y se consume igual.
			player.give_jetpack()
			despawn_pickup.rpc(String(pickup.name))
			break


## Saca el objeto de todas las pantallas. Tolera que ya no esté, igual que el
## despawn de un proyectil.
@rpc("authority", "call_local", "reliable")
func despawn_pickup(pickup_name: String) -> void:
	var pickup := _pickups.get_node_or_null(NodePath(pickup_name))
	if pickup != null:
		pickup.queue_free()


## Efectos visuales. Los anuncia el servidor y los dibuja cada cliente por su
## cuenta: si algo de esto fallara, la partida sigue igual.
const DEATH_BURST: PackedScene = preload("res://scenes/death_burst.tscn")
const EXPLOSION: PackedScene = preload("res://scenes/explosion.tscn")


## Lo anuncia el servidor al resolver el impacto de un cohete, junto con el daño.
##
## Va por acá y no lo dibuja cada peer por su cuenta —como sí hace con el impacto
## contra el escenario— porque el que decide dónde y cuándo estalla es el
## servidor: puede haber explotado contra un jugador que en la pantalla del
## cliente todavía no estaba ahí. Dibujarla de las dos formas mostraría dos
## explosiones para el mismo cohete.
@rpc("authority", "call_local", "reliable")
func play_explosion(at: Vector2, radius: float) -> void:
	if not Presentation.enabled():
		return

	var blast := EXPLOSION.instantiate()
	blast.radius = radius
	$Projectiles.add_child(blast)
	blast.global_position = at


## Un golpe que hirió sin matar. [param victim] es el id del dueño del personaje.
##
## No es confiable a propósito: perder uno es una salpicadura menos, y con la partida
## llena salen varios por tick. La muerte sí lo es, porque deja un cuerpo.
@rpc("authority", "call_local", "unreliable")
func play_wound(victim: int, offset: Vector2, direction: Vector2, amount: int, headshot: bool) -> void:
	var player := _players.get_node_or_null(NodePath(str(victim))) as Player
	if player != null:
		_gore.wound(player, offset, direction, amount, headshot)


## Una muerte. Con el modo gore apagado —o sin personaje del que copiar el cuerpo— se
## ve el estallido de siempre.
@rpc("authority", "call_local", "reliable")
func play_death(victim: int, at: Vector2, kind: int, offset: Vector2, direction: Vector2) -> void:
	var player := _players.get_node_or_null(NodePath(str(victim))) as Player
	if player != null:
		player.hold_view(at)
	if _gore.death(player, at, kind, offset, direction) == null:
		_play_death_burst(at, Player.color_for_peer(victim))
		if kind == Muerte.FUEGO:
			fuego.puff(at)


## Saca el cuerpo y la sangre de un jugador que volvió, o que se fue.
func clear_gore(victim: int) -> void:
	_gore.clear(victim)


func _play_death_burst(at: Vector2, tint: Color) -> void:
	# Un servidor dedicado no dibuja: instanciar partículas ahí sería gastar CPU
	# de la que justamente anda escasa. Ver [Presentation]: la pregunta es si hay
	# alguien mirando, no si hay pantalla.
	if not Presentation.enabled():
		return

	var burst := DEATH_BURST.instantiate()
	$Projectiles.add_child(burst)
	burst.global_position = at
	burst.set_tint(tint)


## Va solo al que consiguió el tiro. Con diez bots disparando, mostrarla a todos
## sería un cartel permanente en pantalla.
@rpc("authority", "reliable")
func show_headshot(at: Vector2) -> void:
	_headshot.show_headshot(at)


## Le avisa **solo al que consiguió el tiro**, sea un cliente o el propio host.
##
## [param shooter_peer] es el id del dueño del personaje que disparó, sacado del
## nombre de su nodo. Los bots tienen id negativo: no hay nadie detrás a quien
## avisarle, y hay que cortar acá. Antes se pasaba la autoridad del input, que
## para un bot es el servidor, así que en la máquina que hostea el cartel
## aparecía con cada headshot de cada bot como si lo hubiera hecho el jugador.
## [param at] es dónde estaba la víctima: el cartel sale ahí y no en el medio de la
## pantalla.
func notify_headshot(shooter_peer: int, at: Vector2 = Vector2.ZERO) -> void:
	if not multiplayer.is_server() or shooter_peer <= 0:
		return

	# Un RPC a uno mismo no está permitido: si el tirador es el host, se llama
	# directo.
	if shooter_peer == multiplayer.get_unique_id():
		if not _dedicated:
			show_headshot(at)
		return

	show_headshot.rpc_id(shooter_peer, at)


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
	# Un nivel sin puntos no puede pasar de la advertencia del editor, pero si
	# pasara, devolver el origen deja a todos encimados en una esquina en vez de
	# tumbar el servidor con una división por cero.
	var points := level.spawn_points()
	if points.is_empty():
		push_error("[level] el escenario no tiene puntos de aparición")
		return Vector2.ZERO

	var point := points[_spawn_index % points.size()]
	_spawn_index += 1
	# Nadie aparece adentro del fuego, si hay otro lugar.
	for i in points.size():
		if fuego.at(Rect2(point - Vector2(40, 40), Vector2(80, 80))) == null:
			break
		point = points[_spawn_index % points.size()]
		_spawn_index += 1
	return point


## La mira reemplaza al cursor del sistema mientras se juega, y se lo devuelve
## al volver al menú, donde hacen falta los botones.
##
## Cada forma de apuntar necesita el cursor de una manera distinta:
##
##   apuntado libre    el cursor **es** la mira, así que su posición importa: va
##                     escondido pero confinado a la ventana. Sin confinarlo se
##                     puede ir a otro monitor y la mira se queda pegada al borde.
##   mouse por barrido  el apuntado sale del desplazamiento, no de la posición: va
##                     **capturado**, porque un cursor libre deja de generar
##                     desplazamiento cuando llega al borde de la pantalla y la mira
##                     se trabaría sola mirando para el mismo lado.
##   teclado, joystick el cursor no hace nada: escondido y libre.
func _update_crosshair() -> void:
	# Con el panel de ajustes abierto hace falta el cursor real para arrastrar
	# los sliders, así que ahí no se juega ni se dibuja la mira.
	var jugando := not _menu.visible and not _debug_panel.visible
	_crosshair.visible = jugando

	if DisplayServer.get_name() == "headless":
		return

	var wanted := Input.MOUSE_MODE_VISIBLE
	if jugando:
		wanted = Input.MOUSE_MODE_HIDDEN
		if Controls.aim_device == Controls.DEVICE_MOUSE and not Controls.pad_in_use:
			wanted = (
				Input.MOUSE_MODE_CONFINED_HIDDEN
				if Tuning.aim_mouse_free > 0.5
				else Input.MOUSE_MODE_CAPTURED
			)

	# Solo cuando cambia: fijar el modo del mouse en cada frame es trabajo al pedo,
	# y además reposiciona el cursor.
	if Input.mouse_mode != wanted:
		Input.mouse_mode = wanted


## El cartel del estado de la partida: cuánto falta para que arranque, cuánto
## queda de juego, o que se terminó.
##
## Está debajo del marcador y no adentro porque son dos cosas distintas: el
## marcador dice quién va ganando y el cartel dice cuánto falta. Juntarlos hacía
## que el reloj —que cambia cada segundo— arrastrara al marcador entero a
## redibujarse.
func _update_banner() -> void:
	if _menu.visible or not _is_networked():
		_banner.text = ""
		return

	_banner.text = match_flow.describe()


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
##   --directo             con --server: empieza a jugar sin sala ni cuenta regresiva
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
		if args.has("--directo"):
			match_flow.start_now.call_deferred()
	elif args.has("--client"):
		var idx := args.find("--client")
		var address := args[idx + 1] if idx + 1 < args.size() else "127.0.0.1"
		join.call_deferred(address)
	elif args.has("--sim"):
		_menu.close()

	if ["--dedicated", "--server", "--client", "--sim"].any(func(flag: String) -> bool: return args.has(flag)):
		NetworkTime.after_tick.connect(_log_positions_on_tick)

	# "--shot archivo.png" saca una foto del viewport y cierra. Es para poder
	# revisar lo visual sin depender de que alguien mire la pantalla, y captura
	# lo que el juego dibuja y no el escritorio.
	var shot := args.find("--shot")
	if shot != -1 and shot + 1 < args.size():
		_capture_to(args[shot + 1])


const SHOT_DELAY: float = 12.0

func _capture_to(path: String) -> void:
	await get_tree().create_timer(SHOT_DELAY).timeout
	# Al final del cuadro: antes, la textura del viewport es la del anterior.
	await RenderingServer.frame_post_draw

	var image := get_viewport().get_texture().get_image()
	if image != null:
		image.save_png(path)
		print("[net] captura guardada en ", path)

	get_tree().quit()


## Vuelca posiciones por stdout en ticks fijos, iguales en todos los peers, para
## poder comparar el estado de cada máquina en el mismo instante de simulación.
func _log_positions_on_tick(_delta: float, tick: int) -> void:
	if tick % 60 != 0:
		return

	var report := PackedStringArray()
	for player in _players.get_children():
		report.append("%s=(%.1f, %.1f) hp=%d impactos=%d(hs=%d) bajas=%d arma=%s inv=%d%s" % [
			player.name, player.position.x, player.position.y,
			player.health, player.hits_taken, player.headshots_taken, player.kills,
			player.weapon_def()["id"], player.carried,
			" jp=%.1f" % player.jetpack_fuel if player.has_jetpack else "",
		])
	var ajustes := Tuning.describe_changes()
	print("[netcheck] tick=%d %s%s | balas=%d | %s%s" % [
		tick, _describe_session(), _describe_health(), _live_bullets(), " ".join(report),
		"" if ajustes.is_empty() else " | tuning: " + ajustes,
	])


## El ritmo del servidor, para el log. Vacío en un cliente, que no regula nada.
##
## Es lo primero que hay que mirar cuando el juego "se siente mal" en la nube: por
## debajo de 60 el servidor se atrasa del reloj compartido de netfox, y eso se ve
## como personajes entrecortados y balas que doblan **sin un solo error en el log**.
## El cupo de bots va al lado porque el regulador lo baja solo, y una partida que
## empezó con seis y está en tres ya contestó la pregunta.
func _describe_health() -> String:
	if not multiplayer.is_server() or _health_rate <= 0.0:
		return ""

	var budget := ""
	if _bot_budget >= 0 and _bot_budget < int(Tuning.match_size):
		budget = " cupo_bots=%d" % _bot_budget

	return " · ritmo %.1f/60%s" % [_health_rate, budget]


## Proyectiles en vuelo, contados por tipo y no por hijos del contenedor.
##
## En `Projectiles` no viven solo las balas: también las explosiones, los
## estallidos de muerte y los casquillos, que son adorno local. Contar hijos daba
## un número que en el cliente incluía hasta 64 casquillos y en un servidor
## dedicado ninguno, o sea que dejaba de servir justamente para lo que existe —
## comparar el mismo instante en dos máquinas.
func _live_bullets() -> int:
	var count := 0
	for node in $Projectiles.get_children():
		if node is Bullet and node.melee_range <= 0.0:
			count += 1

	return count
