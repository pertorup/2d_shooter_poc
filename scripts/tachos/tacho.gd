extends Node2D
## Un tacho explosivo. Se apoya en el piso: su origen es el medio de la base.
##
## No tiene cuerpo de física: no frena a nadie, solo a las balas, y eso lo resuelve
## `Bullet` preguntándole a tacho_world.gd. Así un personaje no choca contra algo que
## puede dejar de estar, que es lo que el rollback no perdona.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")

const SIZE := Vector2(32, 44)
const FIRE := Vector2(40, 60)
const EMBER := Color("#ff7a2a")

var health: int = 1
var whole: bool = true
var renews: int = 0

## Cuánto fuego se le ve, de 0 a 1.
var _burning: float = 0.0
var _age: float = 0.0
var _glow: Brillo = null
var _flame: ColorRect = null


func _ready() -> void:
	z_index = 1
	# Para que un tiro suene y chispee a chapa. Ver [Surface].
	set_meta(Surface.META, &"metal")
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	material = Kit.pixel_material()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_glow = Brillo.new()
	_glow.position = Vector2(0, -SIZE.y * 0.6)
	add_child(_glow)
	_flame = ColorRect.new()
	_flame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flame.position = Vector2(-FIRE.x * 0.5, -SIZE.y - FIRE.y + 12.0)
	_flame.size = FIRE
	_flame.pivot_offset = Vector2(FIRE.x * 0.5, FIRE.y)
	_flame.material = Kit.material("llama", {"tam": FIRE})
	_flame.hide()
	add_child(_flame)


func rect() -> Rect2:
	return Rect2(global_position - Vector2(SIZE.x * 0.5, SIZE.y), SIZE)


func center() -> Vector2:
	return global_position - Vector2(0.0, SIZE.y * 0.5)


func hurt(left: int, full: int) -> void:
	health = left
	_burning = clampf(1.0 - float(left) / maxf(1.0, full), 0.0, 1.0)


func burst(until: int) -> void:
	whole = false
	renews = until
	hide()


func restore(full: int) -> void:
	whole = true
	hurt(full, full)
	show()


func _process(delta: float) -> void:
	if not whole:
		return

	_age += delta
	_flame.visible = _burning > 0.0
	_flame.scale = Vector2.ONE * (0.45 + 0.55 * _burning)
	# Entero late apenas, para que se lea como peligroso también en lo oscuro.
	_glow.shine(EMBER, 46.0 + 30.0 * _burning, 0.16 + 0.05 * sin(_age * 2.0) + 0.4 * _burning)


func _draw() -> void:
	var art := Kit.lit("tacho")
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(Vector2(-size.x * 0.5, -size.y), size), false)
