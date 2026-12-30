extends RefCounted
## Lo que elige cada persona para su máquina: nombre, color, volumen y pantalla.
##
## Va en un archivo propio de user:// y no en game_config.json por la misma razón que las
## teclas: no es del juego, es de quien juega. El nombre y el color sí viajan, pero como un
## pedido: quien decide cómo quedan es el servidor. Ver [Sala].

const SAVE_PATH: String = "user://ajustes.cfg"

## "--nombre X" juega con otro nombre sin tocar lo guardado. Hace falta para abrir dos
## ventanas en la misma máquina, que comparten user://.
const NAME_FLAG: String = "--nombre"

static var player_name: String = ""

## Índice en `Player.COLORS`.
static var color: int = 0

## De 0 a 1.
static var volume: float = 1.0
static var fullscreen: bool = true

static var _loaded: bool = false


static func load_saved() -> void:
	if _loaded:
		return
	_loaded = true

	var file := ConfigFile.new()
	var found := file.load(SAVE_PATH) == OK
	# Sin nombre guardado se propone uno distinto en cada máquina: dos recién llegados
	# llamados igual no se distinguen en la lista.
	player_name = str(file.get_value("jugador", "nombre", "Operario %d" % randi_range(10, 99)))
	color = int(file.get_value("jugador", "color", randi() % Player.COLORS.size()))
	volume = clampf(float(file.get_value("sonido", "volumen", 1.0)), 0.0, 1.0)
	fullscreen = bool(file.get_value("pantalla", "completa", true))

	# Un servidor o una prueba no tienen a nadie que haya elegido nada.
	if not found and Presentation.enabled():
		save()

	var args := OS.get_cmdline_user_args()
	var at := args.find(NAME_FLAG)
	if at != -1 and at + 1 < args.size():
		player_name = args[at + 1]


static func save() -> void:
	var file := ConfigFile.new()
	file.set_value("jugador", "nombre", player_name)
	file.set_value("jugador", "color", color)
	file.set_value("sonido", "volumen", volume)
	file.set_value("pantalla", "completa", fullscreen)
	var err := file.save(SAVE_PATH)
	if err != OK:
		push_warning("No se pudieron guardar los ajustes: %s" % error_string(err))


static func apply_volume() -> void:
	AudioServer.set_bus_mute(0, volume <= 0.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.001)))


## "--windowed" gana siempre: es para probar con dos ventanas lado a lado.
static func apply_window() -> void:
	if DisplayServer.get_name() == "headless":
		return

	var full := fullscreen and not OS.get_cmdline_user_args().has("--windowed")
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN if full else DisplayServer.WINDOW_MODE_WINDOWED
	)
