extends Node2D
## Un arma fuerte con granadas, flotando donde cuesta llegar. Su origen es el piso.
##
## Se levanta con la tecla, como cualquier arma del piso. Como el cofre, no sabe quién se lo lleva: eso es de
## loot_world.gd.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")

## Las que se ofrecen, por su `id` en el catálogo. Cada plataforma empieza por una distinta
## y al volver trae la siguiente.
const OFFERS: Array[String] = ["rocket", "lanzallamas"]

## Una de cada tipo de granada.
const EACH: int = 1

const HALF_EXTENTS := Vector2(28, 30)
const HOVER: float = 30.0

## A qué altura va el cartel.
const LIFT: float = 84.0

const BOB_HEIGHT: float = 4.0
const BOB_SPEED: float = 2.4
const GOLD := Color("#ffd166")

var available: bool = true
var renews: int = 0

## Por cuál de [constant OFFERS] va, y por cuál arranca cada partida.
var turn: int = 0
var first: int = 0

var _age: float = 0.0
var _glow: Brillo = null


func offer() -> String:
	return OFFERS[posmod(turn, OFFERS.size())]


func weapon() -> int:
	for i in Weapons.count():
		if Weapons.get_def(i)["id"] == offer():
			return i

	return -1


func _ready() -> void:
	z_index = 5
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	# Sin iluminar, igual que un arma caída: se tiene que ver desde abajo.
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = plain
	_glow = Brillo.new()
	add_child(_glow)


func pickup_rect() -> Rect2:
	return Rect2(global_position - Vector2(0, HOVER) - HALF_EXTENTS, HALF_EXTENTS * 2.0)


## Se la llevaron. Vuelve en el tick [param until] con la número [param next].
func take(until: int, next: int) -> void:
	available = false
	renews = until
	turn = next


## Como al empezar la partida.
func restore() -> void:
	available = true
	turn = first


## Todas las máquinas saben en qué tick vuelve.
func renew(tick: int) -> void:
	if not available and tick >= renews:
		available = true


func _process(delta: float) -> void:
	_age += delta
	var lift := -HOVER + sin(_age * BOB_SPEED) * BOB_HEIGHT
	_glow.position.y = lift
	_glow.shine(GOLD, 84.0 + 8.0 * sin(_age * 3.0), 0.9 if available else 0.0)
	queue_redraw()


func _draw() -> void:
	var lift := Vector2(0, -HOVER + sin(_age * BOB_SPEED) * BOB_HEIGHT)
	# Mientras no está queda la silueta de la que viene.
	var tone := Color(1.25, 1.25, 1.25) if available else Color(0.5, 0.6, 0.7, 0.22)
	var gun := Kit.piece("w_" + offer())
	if gun != null:
		draw_texture_rect(gun, Rect2(lift - gun.get_size() * 0.5 - Vector2(0, 8), gun.get_size()), false, tone)
	for kind in Tipos.ALL.size():
		var art := Kit.image(Tipos.ALL[kind]["art"])
		if art == null:
			continue
		var size := art.get_size() * float(Kit.PIXEL) * 0.75
		var side := (kind - (Tipos.ALL.size() - 1) * 0.5) * 34.0
		draw_texture_rect(art, Rect2(lift + Vector2(side, 14) - size * 0.5, size), false, tone)
