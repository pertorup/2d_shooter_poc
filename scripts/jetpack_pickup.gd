extends Node2D
## El jetpack tirado en el mapa, esperando que alguien lo levante.
##
## [b]No tiene cuerpo de física.[/b] Igual que las escaleras: el que decide si
## alguien lo tocó es el servidor, comparando esta caja contra el hitbox de cada
## jugador. Un Area2D obligaría a confiar en señales que llegan cuando el motor
## quiere, y acá lo que hace falta es una respuesta en un tick concreto.
##
## No se predice del lado del cliente a propósito. Un disparo mal predicho cuesta
## una bala; un jetpack mal predicho se ve como que lo levantaste y te lo sacaron.
## Se prefiere que aparezca en tu HUD un viaje más tarde y que sea cierto.

## Media caja de agarre. Generosa respecto del dibujo: lo que importa es que
## pasar por encima alcance, no exigir puntería para juntarlo.
const HALF_EXTENTS: Vector2 = Vector2(22, 24)

const Kit := preload("res://scripts/arte/kit.gd")

const BODY: Color = Color(0.72, 0.74, 0.80)
const TRIM: Color = Color(1.0, 0.62, 0.25)

## Cuánto sube y baja, y a qué ritmo. Un objeto quieto sobre una plataforma se
## confunde con el escenario; uno que flota se lee como "esto se agarra".
const BOB_HEIGHT: float = 5.0
const BOB_SPEED: float = 2.4

var _age: float = 0.0
var _origin_y: float = 0.0


func _ready() -> void:
	_origin_y = position.y
	# Por encima del escenario, por debajo de los personajes.
	z_index = 5
	if Kit.enabled():
		material = Kit.pixel_material()
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


func _process(delta: float) -> void:
	# Un servidor dedicado no dibuja: no tiene sentido gastarle CPU en la
	# animación de algo que nadie mira.
	if not Presentation.enabled():
		return

	_age += delta
	position.y = _origin_y + sin(_age * BOB_SPEED) * BOB_HEIGHT
	queue_redraw()


## La caja con la que el servidor decide si alguien lo levantó.
##
## Sale de la posición **de origen** y no de la dibujada: el balanceo es
## cosmético y no puede cambiar dónde se junta el objeto, o el alcance real
## variaría con el reloj de cada máquina.
func pickup_rect() -> Rect2:
	var center := Vector2(global_position.x, _origin_y)
	return Rect2(center - HALF_EXTENTS, HALF_EXTENTS * 2.0)


func _draw() -> void:
	if Kit.enabled():
		draw_texture_rect(Kit.lit("p_jetpack"), Rect2(-15, -18, 30, 32), false)
		draw_circle(Vector2.ZERO, 26.0, Color(TRIM, 0.10))
		return

	# Dos tanques y la tobera, en chico: es el mismo dibujo que lleva puesto el
	# personaje, para que se reconozca de lejos qué es lo que hay en el piso.
	draw_rect(Rect2(Vector2(-9, -14), Vector2(7, 22)), BODY)
	draw_rect(Rect2(Vector2(2, -14), Vector2(7, 22)), BODY)
	draw_rect(Rect2(Vector2(-9, -16), Vector2(18, 4)), TRIM)
	draw_rect(Rect2(Vector2(-6, 8), Vector2(4, 5)), TRIM)
	draw_rect(Rect2(Vector2(2, 8), Vector2(4, 5)), TRIM)

	# Un halo tenue para que se distinga con el mapa a oscuras.
	draw_circle(Vector2.ZERO, 26.0, Color(TRIM, 0.10))
