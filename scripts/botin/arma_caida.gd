extends Node2D
## Un arma en el piso: la que tenía en la mano alguien que murió, la que alguien cambió por
## otra, o la que salió de un cofre y no entraba.
##
## El resplandor lleva el color de su dueño si murió: es lo que dice de quién es la que se
## está por robar. Las demás no son de nadie.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")

const HALF_EXTENTS := Vector2(24, 24)

## A qué altura va el cartel.
const LIFT: float = 48.0

const BOB_HEIGHT: float = 4.0
const BOB_SPEED: float = 3.0
const FADE_SECONDS: float = 0.25

var weapon: int = 0
var born: int = 0

## Id del muerto al que se le cayó, o 0 si no es de nadie.
var victim: int = 0

## Lo que le quedaba adentro. Viaja con ella: si no, soltarla y levantarla sería recargar.
var magazine: int = 0
var reserve: int = 0

var _def: Dictionary = {}
var _tint: Color = Color.WHITE
var _age: float = 0.0
var _fade: float = 1.0
var _leaving: bool = false
var _glow: Brillo = null


func setup(def: Dictionary, tint: Color) -> void:
	_def = def
	_tint = tint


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


func leave() -> void:
	_leaving = true
	if not Presentation.enabled():
		queue_free()


func _process(delta: float) -> void:
	_age += delta
	if _leaving:
		_fade -= delta / FADE_SECONDS
		if _fade <= 0.0:
			queue_free()
			return

	_glow.position.y = sin(_age * BOB_SPEED) * BOB_HEIGHT
	_glow.shine(_tint, 52.0 + 5.0 * sin(_age * 4.0), 0.75 * _fade)
	queue_redraw()


func _draw() -> void:
	var lift := Vector2(0, sin(_age * BOB_SPEED) * BOB_HEIGHT)
	var art := Kit.piece("w_" + String(_def.get("id", "")))
	if art == null:
		var size: Vector2 = _def.get("sprite_size", Vector2(20, 5))
		draw_rect(Rect2(lift - size * 0.5, size), Color(_def.get("sprite_color", Color.WHITE), _fade))
		return

	draw_texture_rect(art, Rect2(lift - art.get_size() * 0.5, art.get_size()), false, Color(1.25, 1.25, 1.25, _fade))
