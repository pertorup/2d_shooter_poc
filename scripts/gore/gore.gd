extends RefCounted
## Si esta máquina muestra sangre y cuerpos, y dónde queda guardado.
##
## [b]Es una preferencia de quien mira, no una regla de la partida.[/b] Por eso no está
## en [Tuning], que viaja por red: con el modo apagado se ve el estallido de siempre,
## y el que juega al lado puede tenerlo prendido. Nada de lo que hay en esta carpeta
## lo consulta la simulación.

const SAVE_PATH: String = "user://gore.cfg"

## Arranca apagado sin tocar lo guardado. Sirve para comparar y para las capturas.
const OFF_FLAG: String = "--sin-gore"

## -1 mientras no se leyó, 0 apagado, 1 prendido.
static var _enabled: int = -1


static func enabled() -> bool:
	if _enabled < 0:
		_enabled = 1 if _read() else 0

	return _enabled == 1


static func set_enabled(value: bool) -> void:
	_enabled = 1 if value else 0

	var file := ConfigFile.new()
	file.set_value("gore", "enabled", value)
	var err := file.save(SAVE_PATH)
	if err != OK:
		push_warning("No se pudo guardar el modo gore: %s" % error_string(err))


static func _read() -> bool:
	if OS.get_cmdline_user_args().has(OFF_FLAG):
		return false

	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return true

	return bool(file.get_value("gore", "enabled", true))
