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
##
## `"hidden": true` lo saca del panel **sin sacarlo del sistema**: se sigue
## leyendo del archivo, se sigue replicando y se sigue pudiendo tocar con
## "--tune nombre=valor". Es para los que hoy no se ajustan porque la decisión ya
## está tomada —los cuatro del apuntado, ahora que los controles quedaron fijos—
## y que estorbaban entre los que sí se prueban.
const PARAMS: Array[Dictionary] = [
	{"name": "gravity", "label": "Gravedad", "min": 200.0, "max": 3000.0, "step": 25.0},
	{"name": "speed", "label": "Velocidad", "min": 100.0, "max": 900.0, "step": 10.0},
	{"name": "jump_velocity", "label": "Fuerza salto", "min": 200.0, "max": 1400.0, "step": 20.0},
	{"name": "crouch_speed_scale", "label": "Velocidad agachado", "min": 0.1, "max": 1.0, "step": 0.1},
	{"name": "climb_speed", "label": "Velocidad escalera", "min": 40.0, "max": 600.0, "step": 10.0},
	{"name": "jetpack_speed", "label": "Jetpack: tope", "min": 60.0, "max": 900.0, "step": 20.0},
	{"name": "jetpack_accel", "label": "Jetpack: empuje", "min": 200.0, "max": 6000.0, "step": 100.0},
	{"name": "jetpack_fuel", "label": "Jetpack: tanque (s)", "min": 0.5, "max": 15.0, "step": 0.5},
	{"name": "jetpack_spawn_min", "label": "Jetpack: espera min", "min": 2.0, "max": 120.0, "step": 1.0},
	{"name": "jetpack_spawn_max", "label": "Jetpack: espera max", "min": 2.0, "max": 180.0, "step": 1.0},
	{"name": "jetpack_max_items", "label": "Jetpack: max en mapa", "min": 0.0, "max": 8.0, "step": 1.0},
	{"hidden": true, "name": "aim_speed", "label": "Velocidad de mira", "min": 45.0, "max": 720.0, "step": 15.0},
	{"hidden": true, "name": "aim_screen_rotation", "label": "Mira: giro fijo", "min": 0.0, "max": 1.0, "step": 1.0},
	{"hidden": true, "name": "aim_mouse_free", "label": "Mouse: mira libre", "min": 0.0, "max": 1.0, "step": 1.0},
	{"hidden": true, "name": "aim_mouse_sensitivity", "label": "Sensib. mouse", "min": 5.0, "max": 200.0, "step": 5.0},
	{"name": "acceleration", "label": "Aceleración", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "friction", "label": "Frenado", "min": 400.0, "max": 9000.0, "step": 100.0},
	{"name": "max_health", "label": "Vida máxima", "min": 20.0, "max": 400.0, "step": 10.0},
	{"name": "headshot_multiplier", "label": "Multip. headshot", "min": 1.0, "max": 6.0, "step": 0.1},
	{"name": "respawn_seconds", "label": "Espera respawn", "min": 0.0, "max": 15.0, "step": 0.5},
	{"name": "chest_open_seconds", "label": "Cofre: abrir (s)", "min": 0.5, "max": 10.0, "step": 0.5},
	{"name": "barrel_health", "label": "Tacho: aguante", "min": 1.0, "max": 300.0, "step": 1.0},
	{"name": "barrel_damage", "label": "Tacho: daño", "min": 0.0, "max": 200.0, "step": 5.0},
	{"name": "barrel_radius", "label": "Tacho: radio", "min": 40.0, "max": 300.0, "step": 10.0},
	{"name": "barrel_respawn_seconds", "label": "Tacho: renovar (s)", "min": 3.0, "max": 180.0, "step": 1.0},
	{"name": "grenade_damage", "label": "Granada: daño", "min": 0.0, "max": 250.0, "step": 5.0},
	{"name": "grenade_radius", "label": "Granada: radio", "min": 40.0, "max": 300.0, "step": 10.0},
	{"name": "grenade_fuse", "label": "Granada: mecha (s)", "min": 0.3, "max": 5.0, "step": 0.1},
	{"name": "grenade_speed", "label": "Granada: fuerza", "min": 200.0, "max": 1600.0, "step": 20.0},
	{"name": "grenade_max", "label": "Granada: max encima", "min": 0.0, "max": 9.0, "step": 1.0},
	{"name": "grenade_per_chest", "label": "Granada: por cofre", "min": 0.0, "max": 9.0, "step": 1.0},
	{"name": "molotov_chance", "label": "Cofre: molotov (0-1)", "min": 0.0, "max": 1.0, "step": 0.05},
	{"name": "fire_damage", "label": "Fuego: daño/s adentro", "min": 0.0, "max": 150.0, "step": 1.0},
	{"name": "burn_damage", "label": "Fuego: daño/s prendido", "min": 0.0, "max": 100.0, "step": 1.0},
	{"name": "burn_seconds", "label": "Fuego: sigue prendido (s)", "min": 0.0, "max": 10.0, "step": 0.5},
	{"name": "fire_seconds", "label": "Fuego: dura en el piso (s)", "min": 1.0, "max": 20.0, "step": 0.5},
	{"name": "scorch_seconds", "label": "Lanzallamas: arde el piso (s)", "min": 0.0, "max": 10.0, "step": 0.5},
	{"name": "fire_width", "label": "Fuego: ancho", "min": 32.0, "max": 600.0, "step": 16.0},
	{"name": "chest_respawn_seconds", "label": "Cofre: renovar (s)", "min": 3.0, "max": 180.0, "step": 1.0},
	{"name": "prize_respawn_seconds", "label": "Arma de arriba: vuelve (s)", "min": 3.0, "max": 300.0, "step": 1.0},
	{"name": "syringe_heal", "label": "Inyección: vida", "min": 5.0, "max": 200.0, "step": 5.0},
	{"name": "syringe_seconds", "label": "Inyección: tarda (s)", "min": 0.2, "max": 6.0, "step": 0.1},
	{"name": "medkit_seconds", "label": "Botiquín: tarda (s)", "min": 0.2, "max": 10.0, "step": 0.1},
	{"name": "medkit_spawn_min", "label": "Botiquín: espera min", "min": 2.0, "max": 120.0, "step": 1.0},
	{"name": "medkit_spawn_max", "label": "Botiquín: espera max", "min": 2.0, "max": 180.0, "step": 1.0},
	{"name": "medkit_max_items", "label": "Botiquín: max en mapa", "min": 0.0, "max": 8.0, "step": 1.0},
	{"name": "machine_hold_seconds", "label": "Máquina: apretar (s)", "min": 0.2, "max": 10.0, "step": 0.1},
	{"name": "machine_recharge_seconds", "label": "Máquina: recarga (s)", "min": 1.0, "max": 120.0, "step": 1.0},
	{"name": "weapon_slots", "label": "Armas: lugares libres", "min": 1.0, "max": 8.0, "step": 1.0},
	{"name": "drop_seconds", "label": "Armas: duran en el piso (s)", "min": 3.0, "max": 120.0, "step": 1.0},
	{"name": "drop_on_death", "label": "Soltar arma al morir", "min": 0.0, "max": 1.0, "step": 1.0},
	{"name": "bots_loot", "label": "Bots juntan botín", "min": 0.0, "max": 1.0, "step": 1.0},
	{"name": "match_size", "label": "Jugadores/partida", "min": 2.0, "max": 16.0, "step": 1.0},
	{"name": "fill_with_bots", "label": "Rellenar con bots", "min": 0.0, "max": 1.0, "step": 1.0},
]

## El salto se guarda positivo para que el slider sea intuitivo; el jugador lo
## usa hacia arriba, o sea negativo.
var gravity: float = 1300.0
var speed: float = 420.0
var jump_velocity: float = 700.0

## Fracción de la velocidad normal a la que camina agachado. Es un factor y no
## una velocidad aparte para que ajustar "speed" siga valiendo para las dos
## posturas.
var crouch_speed_scale: float = 0.4

## A qué velocidad se sube y se baja una escalera, en px/s.
##
## Bastante menos que caminar a propósito: la escalera es una posición expuesta
## —no se puede esquivar mientras se está en ella— y si subir fuera tan rápido
## como correr no habría ninguna razón para no usarlas todo el tiempo.
var climb_speed: float = 200.0

## Techo de velocidad de ascenso del jetpack, en px/s. Menos que la velocidad de
## un salto (700) a propósito: el jetpack da altura sostenida, no un impulso.
var jetpack_speed: float = 360.0

## Cuánto tarda en llegar a ese techo, en px/s². Es lo que hace que despegar se
## sienta como un empuje que crece y no como un interruptor.
var jetpack_accel: float = 1500.0

## Tamaño del tanque, en segundos de uso continuo. Corto a propósito: el jetpack
## es para una jugada —cruzar, sorprender desde arriba, escaparse— y no para
## quedarse flotando arriba del mapa, que sería imposible de disputar.
var jetpack_fuel: float = 3.0

## Cada cuánto aparece uno en el mapa, en segundos. El intervalo se sortea entre
## estos dos para que no sea predecible: si apareciera siempre a los 30 s, la
## partida se convertiría en esperar el reloj parado en el punto de aparición.
var jetpack_spawn_min: float = 10.0
var jetpack_spawn_max: float = 60.0

## Cuántos puede haber a la vez sin juntar. Sin tope se acumularían solos si
## nadie los levanta y dejarían de ser un objetivo por el que pelear.
var jetpack_max_items: float = 3.0

## Velocidad de barrido de la mira, en grados por segundo. Con 180, ir de la
## horizontal al recto arriba lleva medio segundo.
##
## Es el número que decide cómo se siente apuntar: bajo, la mira se arrastra y no
## se llega a un rival que salta; alto, es difícil parar en un ángulo intermedio.
## Por eso está acá y no fijo en el código.
var aim_speed: float = 180.0

## Qué significa cada tecla de mira. En 1, una gira siempre en sentido antihorario
## en pantalla y la otra en horario; en 0, una sube siempre y la otra baja
## siempre, para los dos lados. Los dos criterios coinciden mirando a la derecha
## y se separan al darse vuelta.
##
## Está acá y no en los esquemas de control porque es independiente de las teclas:
## la pregunta es qué se siente natural al girar, no cuál tecla se aprieta.
var aim_screen_rotation: float = 1.0

## Cómo apunta el mouse. En 1, el puntero es la mira: se apunta libremente a donde
## está el cursor, sin topes, y la velocidad es la de la mano. En 0, el mouse barre
## la mira como lo hacen las teclas, con el tope de 90 grados.
##
## Las dos conviven porque no está dicho cuál se siente mejor para este juego: la
## libre es lo que espera cualquiera que jugó un shooter con mouse, y la de barrido
## es la que hace que el apuntado tenga peso y que un gamepad pueda competir.
var aim_mouse_free: float = 1.0

## Grados que gira la mira por cada 100 px de mouse. Solo cuenta con la mira de
## barrido: en apuntado libre no hay sensibilidad, el cursor está donde está. Con 45, el recorrido completo
## de tope a tope (180 grados) son 400 px de mouse.
##
## Es el equivalente de la velocidad de mira para el otro dispositivo, y por eso
## está al lado. Ojo con una diferencia: esto viaja por red como todo lo de Tuning,
## así que los dos jugadores comparten sensibilidad. Es cómodo para ajustarla de a
## dos y sería incorrecto en un juego de verdad, donde cada uno tiene su mouse.
var aim_mouse_sensitivity: float = 45.0

var acceleration: float = 3600.0
var friction: float = 4200.0
var max_health: float = 100.0

## Daño, cadencia y alcance ya no viven acá: son del arma, y cada una tiene los
## suyos en el catálogo. Lo que sí es una regla global del juego es cuánto más
## duele un tiro a la cabeza.
var headshot_multiplier: float = 2.5

## Segundos que el personaje pasa muerto antes de volver a aparecer.
##
## Entra en la simulación como todo lo demás de acá: el servidor decide cuándo
## revive y los clientes solo lo dibujan, pero el número tiene que ser el mismo
## en las dos puntas para que la cuenta regresiva que ve el jugador coincida con
## el momento en que efectivamente vuelve.
##
## En 0 el respawn es inmediato, que es como estaba antes y sirve para comparar.
var respawn_seconds: float = 3.0

## Segundos que hay que mantener la tecla para abrir un cofre, y cuánto tarda en
## volver a cerrarse con otra cosa adentro. Ver loot_world.gd.
var chest_open_seconds: float = 3.0
var chest_respawn_seconds: float = 30.0

## Cuánto tarda en volver el arma fuerte de las plataformas de jetpack. Ver premio.gd.
var prize_respawn_seconds: float = 60.0

## Tachos explosivos. El aguante se mide en el mismo daño que la vida: con 60 son tres
## tiros de pistola. El daño es en el centro y baja hasta cero en el borde del radio.
var barrel_health: float = 60.0
var barrel_damage: float = 90.0
var barrel_radius: float = 130.0
var barrel_respawn_seconds: float = 25.0

## Granadas. El daño es en el centro y baja hasta cero en el borde del radio, y una pared
## lo tapa. `grenade_per_chest` es cuántas trae cada cofre además del arma.
var grenade_damage: float = 110.0
var grenade_radius: float = 150.0
var grenade_fuse: float = 1.8
var grenade_speed: float = 880.0
var grenade_max: float = 3.0
var grenade_per_chest: float = 2.0

## Qué parte de los cofres trae molotovs en vez de granadas. Va por turnos.
var molotov_chance: float = 0.5

## Fuego. Los dos daños son por segundo: parado adentro, y los `burn_seconds` que se sigue
## prendido después de salir.
var fire_damage: float = 25.0
var burn_damage: float = 10.0
var burn_seconds: float = 3.0
var fire_seconds: float = 6.0
## Lo que deja el lanzallamas donde pega. En 0 no prende el escenario.
var scorch_seconds: float = 2.0
var fire_width: float = 208.0

## Cuánta vida da una inyección, y cuánto se tarda en aplicar cada cura. El botiquín
## llena la vida entera. Mientras dura no se dispara, no se recarga y se camina lento.
var syringe_heal: float = 40.0
var syringe_seconds: float = 1.2
var medkit_seconds: float = 3.5

## Cada cuánto aparece un botiquín en el mapa, sorteado entre los dos, y cuántos puede
## haber sin juntar.
var medkit_spawn_min: float = 15.0
var medkit_spawn_max: float = 40.0
var medkit_max_items: float = 2.0

## Cuánto hay que mantener la tecla en la máquina de inyecciones, y cuánto tarda en
## poder dar otra.
var machine_hold_seconds: float = 1.5
var machine_recharge_seconds: float = 15.0

## Cuántas armas se pueden llevar además de la pistola, y cuánto dura en el piso una que
## alguien soltó o que salió de un cofre y no le entraba.
var weapon_slots: float = 2.0
var drop_seconds: float = 30.0

## Si el arma que se tenía en la mano queda en el piso al morir, para que otro la robe.
var drop_on_death: float = 1.0

## Si los bots abren cofres, levantan armas y buscan curaciones. Apagado, juegan siempre
## con la pistola.
var bots_loot: float = 1.0

## Cupo total de la partida. Los lugares que no ocupan personas los llenan bots,
## y cuando entra alguien real se va un bot para hacerle sitio.
var match_size: float = 10.0

## Si está en 0, la partida corre con la gente que haya y no se completa. Es un
## interruptor porque hay pruebas —medir tráfico real, por ejemplo— donde meter
## bots ensucia lo que se quiere medir.
var fill_with_bots: float = 1.0

var _defaults: Dictionary = {}

## Lo que el archivo local cambió respecto de los valores de fábrica.
##
## Es lo único que se le pide al servidor al entrar. Mandar el archivo entero
## haría que el último en conectarse le pisara los ajustes a todos; mandando
## solo lo cambiado, el que no tocó nada no molesta a nadie.
var _overrides: Dictionary = {}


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

		if is_equal_approx(get(name), _defaults[name]):
			_overrides.erase(name)
		else:
			_overrides[name] = get(name)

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

	# Atajo para lo que más se toca al probar: --bots 10
	var bots := args.find("--bots")
	if bots != -1 and bots + 1 < args.size() and args[bots + 1].is_valid_int():
		request_change("bot_count", args[bots + 1].to_float())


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


## El servidor ya nos puso al día; recién ahora pedimos lo nuestro. Al revés, la
## puesta al día pisaría lo que trajimos.
@rpc("authority", "reliable")
func _ready_for_overrides() -> void:
	apply_cmdline()
	_push_local_overrides()


func _push_local_overrides() -> void:
	if multiplayer.is_server():
		return

	for name in _overrides:
		_request.rpc_id(1, name, _overrides[name])

	if Weapons.differs_from_defaults():
		_request_weapons.rpc_id(1, Weapons.to_data())


@rpc("any_peer", "reliable")
func _request_weapons(entries: Array) -> void:
	if multiplayer.is_server():
		_broadcast_weapons.rpc(entries)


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
