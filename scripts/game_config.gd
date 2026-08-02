extends RefCounted
## Lectura del archivo de configuración con los valores parametrizables.
##
## En el editor se lee de res://config/game_config.json. En un build exportado
## se lee de **junto al ejecutable**, no de adentro del .exe: el sentido de
## tener esto en un archivo es poder cambiar valores sin recompilar. Si al lado
## del ejecutable no hay ninguno, se copia el que vino adentro para que quede a
## la vista y editable.
##
## Ojo con qué archivo manda en una partida: estos valores entran en la
## simulación, así que el que vale es **el del servidor**. Al entrar, cada
## cliente recibe los valores del servidor y los suyos quedan pisados. El
## archivo local solo gobierna cuando esa máquina es la que hostea.

const EMBEDDED_PATH := "res://config/game_config.json"
const EXTERNAL_NAME := "game_config.json"

static var _cache: Dictionary = {}
static var _loaded: bool = false


## Ruta del archivo que manda en esta máquina.
static func path() -> String:
	if OS.has_feature("editor"):
		return EMBEDDED_PATH

	return OS.get_executable_path().get_base_dir().path_join(EXTERNAL_NAME)


static func data(reload: bool = false) -> Dictionary:
	if _loaded and not reload:
		return _cache

	_loaded = true
	_cache = _read(path())

	# Sin archivo externo caemos al que viene empaquetado, y de paso lo dejamos
	# escrito afuera para que el que juega sepa que existe y pueda tocarlo.
	if _cache.is_empty() and not OS.has_feature("editor"):
		_cache = _read(EMBEDDED_PATH)
		if not _cache.is_empty():
			_write_copy(path())

	return _cache


static func _read(from: String) -> Dictionary:
	if not FileAccess.file_exists(from):
		return {}

	var file := FileAccess.open(from, FileAccess.READ)
	if file == null:
		push_warning("No se pudo abrir %s" % from)
		return {}

	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		# Un JSON roto no puede tumbar la partida: se avisa y se sigue con los
		# valores por defecto que tiene cada script.
		push_warning("%s no es un JSON válido, se ignora" % from)
		return {}

	return parsed


static func _write_copy(to: String) -> void:
	var source := FileAccess.open(EMBEDDED_PATH, FileAccess.READ)
	if source == null:
		return

	var target := FileAccess.open(to, FileAccess.WRITE)
	if target == null:
		push_warning("No se pudo escribir %s" % to)
		return

	target.store_string(source.get_as_text())


## Sección del archivo, o vacía si no está. Nunca falla: un archivo incompleto
## deja los valores que ya tenía cada script.
static func section(name: String, reload: bool = false) -> Dictionary:
	var all := data(reload)
	if not all.has(name) or typeof(all[name]) != TYPE_DICTIONARY:
		return {}

	return all[name]


static func list_section(name: String, reload: bool = false) -> Array:
	var all := data(reload)
	if not all.has(name) or typeof(all[name]) != TYPE_ARRAY:
		return []

	return all[name]
