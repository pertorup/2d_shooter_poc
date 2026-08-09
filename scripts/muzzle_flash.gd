extends Node2D
## Fogonazo en la punta del caño. Placeholder hasta que haya arte.
##
## Existe por dos motivos, y el segundo importa más que el primero. Uno: sin un
## destello, un arma automática se ve igual disparando que sin disparar. Dos: es
## el consumidor de las señales de `weapon.gd`, y una señal sin nadie escuchando
## se rompe en silencio — con esto conectado, si el arma deja de avisar que
## disparó, se nota en la pantalla en el acto.
##
## Cuelga de `PlayerRig.effects_root()`, que está fuera del espejado del cuerpo,
## así que no hay que darle vuelta nada al mirar a la izquierda.

const DURATION: float = 0.06

var _age: float = 0.0
var _size: float = 7.0

@export var color: Color = Color(1.0, 0.88, 0.55)


## [param scale_hint] sale del tamaño del sprite del arma: el fogonazo de la
## escopeta tiene que leerse más grande que el de la pistola sin tener que
## configurar uno por arma.
func setup(at: Vector2, angle: float, scale_hint: float) -> void:
	global_position = at
	global_rotation = angle
	_size = clampf(scale_hint * 0.42, 5.0, 16.0)


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION:
		queue_free()
		return

	queue_redraw()


func _draw() -> void:
	var fade := 1.0 - clampf(_age / DURATION, 0.0, 1.0)

	# Un triángulo apuntando hacia adelante en vez de un círculo: marca la
	# dirección del tiro, que con el retroceso no siempre es la de la mira.
	draw_colored_polygon(
		PackedVector2Array([
			Vector2(_size * 1.9, 0.0),
			Vector2(0.0, -_size * 0.62),
			Vector2(0.0, _size * 0.62),
		]),
		Color(color, 0.85 * fade)
	)
	draw_circle(Vector2.ZERO, _size * 0.5, Color(color, 0.7 * fade))
