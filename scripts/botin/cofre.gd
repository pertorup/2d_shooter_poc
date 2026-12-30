extends Node2D
## Un cofre del mapa. Se apoya en el piso: su origen es el medio de la base.
##
## No sabe quién lo abre ni qué tiene adentro: eso es de loot_world.gd.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")

const SIZE := Vector2(52, 36)

## Hasta dónde llega la mano, para cada lado, medido contra el centro del personaje.
const REACH := Vector2(46, 60)

## A qué altura van el círculo y el cartel.
const LIFT: float = 84.0

const LOCKED := Color("#ffb347")

## Cuánto tarda en salir y desvanecerse el arma que tenía adentro.
const REVEAL_SECONDS: float = 1.3

var closed: bool = true
var renews: int = 0

var _age: float = 0.0
var _opened_age: float = 100.0
var _inside: Dictionary = {}
var _glow: Brillo = null


func _ready() -> void:
	z_index = 1
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	material = Kit.pixel_material()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_glow = Brillo.new()
	_glow.position = Vector2(0, -20)
	add_child(_glow)


func reach_rect() -> Rect2:
	return Rect2(global_position - Vector2(REACH.x, REACH.y), Vector2(REACH.x * 2.0, REACH.y + 8.0))


## [param weapon] es lo que salió, o -1 si se abrió antes de que llegara esta máquina.
func open(weapon: int, until: int) -> void:
	closed = false
	renews = until
	_opened_age = 0.0 if weapon >= 0 else REVEAL_SECONDS
	_inside = Weapons.get_def(weapon) if weapon >= 0 else {}
	queue_redraw()


func close() -> void:
	closed = true
	_inside = {}
	queue_redraw()


## Se renueva solo: todas las máquinas saben en qué tick le toca.
func renew(tick: int) -> void:
	if not closed and tick >= renews:
		close()


func _process(delta: float) -> void:
	_age += delta
	_opened_age += delta
	if closed:
		_glow.shine(LOCKED, 44.0, 0.30 + 0.12 * sin(_age * 2.6))
	else:
		_glow.shine(Color("#fff0c0"), 90.0, 0.8 * maxf(0.0, 1.0 - _opened_age / REVEAL_SECONDS))
	if not closed and _opened_age < REVEAL_SECONDS + 0.2:
		queue_redraw()


func _draw() -> void:
	var art := Kit.lit("cofre" if closed else "cofre_abierto")
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(Vector2(-size.x * 0.5, -size.y), size), false)

	if _inside.is_empty() or _opened_age >= REVEAL_SECONDS:
		return

	# Lo que salió, subiendo.
	var part := _opened_age / REVEAL_SECONDS
	var gun := Kit.piece("w_" + String(_inside["id"]))
	if gun != null:
		var at := Vector2(-gun.get_size().x * 0.5, -46.0 - 26.0 * ease(part, 0.4))
		draw_texture_rect(gun, Rect2(at, gun.get_size()), false, Color(1, 1, 1, minf(1.0, (1.0 - part) * 3.0)))
