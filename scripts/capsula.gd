@tool
extends Node2D
## Una cápsula de teletransporte: se dibuja y declara su zona y su salida.
##
## Igual que [Ladder], no tiene cuerpo de física y vive suelta en el nivel, bajo
## `Capsules`. El origen va en el piso. Van de a pares en orden: la primera con la segunda,
## la tercera con la cuarta. Quién viaja y cuándo lo decide `Player._resolve_capsule`,
## adentro de la simulación.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")

## Hasta dónde se la usa, para cada lado, medido contra el centro del personaje.
const REACH := Vector2(34, 60)

## Medio cuerpo, y un pelo más para no aparecer metido en el piso.
const EXIT_LIFT: float = 24.5

## A qué altura va el cartel de la tecla.
const LIFT: float = 128.0

## El vidrio, medido desde la base. Tiene que coincidir con el hueco de `capsula.png`.
const GLASS := Rect2(-24, -92, 48, 80)

const GREEN := Color("#4dff88")
const FLASH_SECONDS: float = 0.5

var _age: float = 0.0
var _flash: float = 0.0
var _glow: Brillo = null
var _liquid: ShaderMaterial = null


func _ready() -> void:
	z_index = 1
	set_process(false)
	if not Kit.enabled():
		return

	material = Kit.pixel_material()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

	_glow = Brillo.new()
	_glow.position = GLASS.get_center()
	add_child(_glow)

	# Atrás del marco, que se dibuja en este nodo.
	_liquid = Kit.material("capsula", {"tam": GLASS.size})
	var fill := ColorRect.new()
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.show_behind_parent = true
	fill.position = GLASS.position
	fill.size = GLASS.size
	fill.material = _liquid
	add_child(fill)
	set_process(true)


func reach_rect() -> Rect2:
	return Rect2(global_position - REACH, Vector2(REACH.x * 2.0, REACH.y + 8.0))


## Dónde queda el centro de quien sale por acá.
func exit_point() -> Vector2:
	return global_position - Vector2(0.0, EXIT_LIFT)


## Destello de que alguien entró o salió.
func flash() -> void:
	_flash = 1.0


func _process(delta: float) -> void:
	_age += delta
	_flash = maxf(0.0, _flash - delta / FLASH_SECONDS)
	_liquid.set_shader_parameter("pulso", _flash)
	_glow.shine(GREEN, 84.0 + 50.0 * _flash, 0.34 + 0.08 * sin(_age * 2.2) + 0.5 * _flash)


func _draw() -> void:
	var art := Kit.lit("capsula") if Kit.enabled() else null
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(Vector2(-size.x * 0.5, -size.y), size), false)
	else:
		draw_rect(GLASS, Color(GREEN, 0.5))
