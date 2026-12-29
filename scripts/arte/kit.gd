extends RefCounted
## De dónde sale el arte del escenario, y si este proceso tiene que cargarlo.
##
## [b]Todo pasa por acá para que el servidor no cargue ni una imagen.[/b] Las
## texturas se piden con `load` cuando hacen falta y no con `preload`: un `preload`
## las metería en memoria apenas se lee el script, también en una máquina que no le
## muestra el juego a nadie. Ver [Presentation].
##
## Las imágenes las generan `tools/arte/render_refineria.py` (Blender) y
## `tools/arte/pixelar.py`. No se editan a mano: se vuelven a generar.

const ROOT: String = "res://resources/arte/refineria"

## Cuántos px de mundo mide cada píxel del arte. Con `--arte-px 1` se prueba el
## grano fino sin recompilar.
const PIXEL_FLAG: String = "--arte-px"
const DEFAULT_PIXEL: int = 2

static var _pixel: int = 0
static var _cache: Dictionary = {}


static func enabled() -> bool:
	return Presentation.enabled()


static func pixel() -> int:
	if _pixel == 0:
		_pixel = DEFAULT_PIXEL
		var args := OS.get_cmdline_user_args()
		var at := args.find(PIXEL_FLAG)
		if at >= 0 and at + 1 < args.size() and args[at + 1] == "1":
			_pixel = 1

	return _pixel


## Una imagen del kit, o null si no existe.
static func image(name: String) -> Texture2D:
	var path := "%s/px%d/%s.png" % [ROOT, pixel(), name]
	if not _cache.has(path):
		_cache[path] = load(path) if ResourceLoader.exists(path) else null

	return _cache[path] as Texture2D


## La imagen junto con su relieve, que es lo que hace que una lámpara resbale por
## los remaches en vez de aclarar un dibujo plano.
static func lit(name: String) -> Texture2D:
	var key := "lit:" + name
	if not _cache.has(key):
		var diffuse := image(name)
		if diffuse == null:
			_cache[key] = null
		else:
			var texture := CanvasTexture.new()
			texture.diffuse_texture = diffuse
			texture.normal_texture = image(name + "_n")
			_cache[key] = texture

	return _cache[key] as Texture2D


static func material(shader: String, params: Dictionary = {}) -> ShaderMaterial:
	var made := ShaderMaterial.new()
	made.shader = load("%s/shaders/%s.gdshader" % [ROOT, shader])
	for key: String in params:
		made.set_shader_parameter(key, params[key])

	return made


## El material de píxel sin teñir, compartido: así todas las piezas entran juntas.
static func pixel_material() -> ShaderMaterial:
	if not _cache.has("pixel"):
		_cache["pixel"] = material("pixel")

	return _cache["pixel"]
