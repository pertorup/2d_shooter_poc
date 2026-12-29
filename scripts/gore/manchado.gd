extends RefCounted
## La sangre que un personaje lleva encima, parte por parte.
##
## [b]Se pinta sobre una copia de la silueta de cada parte[/b], y no como manchas
## sueltas arriba del dibujo: así la sangre nunca se sale del brazo, gira con él, y se
## va con él si el brazo sale volando. Las imágenes se crean recién con el primer tiro.

const Kit := preload("res://scripts/arte/kit.gd")

## Dos píxeles, el grano de la figura. Con uno, el pixelado final se come la mancha.
const CELL: int = 2

const TONES: Array[Color] = [
	Color(0.52, 0.02, 0.035), Color(0.4, 0.012, 0.025), Color(0.62, 0.045, 0.05),
]

## Silueta de cada imagen del arte, leída una sola vez para todos los personajes.
static var _masks: Dictionary = {}

var _images: Dictionary = {}
var _textures: Dictionary = {}


func is_empty() -> bool:
	return _images.is_empty()


## La capa de sangre de una parte, o null si está limpia.
func texture(part: StringName) -> Texture2D:
	return _textures.get(part)


## Mancha [param part] alrededor de [param at], en píxeles de su imagen.
func splat(part: StringName, image: String, at: Vector2, radius: float) -> void:
	var mask := _mask(image)
	if mask == null:
		return

	var layer: Image = _images.get(part)
	if layer == null:
		layer = Image.create_empty(mask.get_width(), mask.get_height(), false, Image.FORMAT_RGBA8)

	var touched := false
	var from := Vector2i(((at - Vector2.ONE * radius) / CELL).floor())
	var to := Vector2i(((at + Vector2.ONE * radius) / CELL).ceil())
	for cy in range(from.y, to.y + 1):
		for cx in range(from.x, to.x + 1):
			var far := ((Vector2(cx, cy) + Vector2(0.5, 0.5)) * CELL).distance_to(at) / radius
			# Lleno en el centro y roto hacia el borde.
			if far > 1.0 or (far > 0.5 and randf() > 1.35 - far):
				continue
			touched = _fill(layer, mask, cx, cy, TONES[randi() % TONES.size()]) or touched

	if not touched:
		return

	_images[part] = layer
	if _textures.has(part):
		(_textures[part] as ImageTexture).update(layer)
	else:
		_textures[part] = ImageTexture.create_from_image(layer)


static func _fill(layer: Image, mask: Image, cx: int, cy: int, tone: Color) -> bool:
	var painted := false
	for y in range(maxi(cy * CELL, 0), mini((cy + 1) * CELL, mask.get_height())):
		for x in range(maxi(cx * CELL, 0), mini((cx + 1) * CELL, mask.get_width())):
			if mask.get_pixel(x, y).a > 0.4:
				layer.set_pixel(x, y, tone)
				painted = true

	return painted


static func _mask(image: String) -> Image:
	if not _masks.has(image):
		var art := Kit.piece(image) as CanvasTexture
		_masks[image] = art.diffuse_texture.get_image() if art != null else null

	return _masks[image]
