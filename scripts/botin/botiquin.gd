extends Node2D
## Un botiquín en el mapa. Se agarra pasando por encima y se guarda para después.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")

const HALF_EXTENTS := Vector2(22, 24)
const BOB_HEIGHT: float = 4.0
const BOB_SPEED: float = 2.6

const GLOW := Color("#ffd9d2")

var _age: float = 0.0
var _glow: Brillo = null


func _ready() -> void:
	z_index = 5
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	# Sin iluminar: en un rincón oscuro tiene que verse igual.
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = plain
	_glow = Brillo.new()
	add_child(_glow)


## Sale de la posición y no del balanceo, que es dibujo. Igual que el jetpack.
func pickup_rect() -> Rect2:
	return Rect2(global_position - HALF_EXTENTS, HALF_EXTENTS * 2.0)


func _lift() -> Vector2:
	return Vector2(0, sin(_age * BOB_SPEED) * BOB_HEIGHT)


func _process(delta: float) -> void:
	_age += delta
	_glow.position = _lift()
	_glow.shine(GLOW, 46.0 + 4.0 * sin(_age * 4.0), 0.45)
	queue_redraw()


func _draw() -> void:
	var art := Kit.image("botiquin")
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(_lift() - size * 0.5, size), false)
