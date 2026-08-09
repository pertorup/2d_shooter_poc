extends Node2D
## Fogonazo de una explosión. Es puramente visual: el daño ya lo repartió el
## servidor antes de anunciar esto (ver `Bullet._blast_victims`).
##
## Se dibuja a mano en vez de con partículas para que el radio que se ve sea
## exactamente el radio que hace daño. En una etapa de ajustar números eso vale
## más que el efecto: si el círculo miente, ajustar el radio a ojo es imposible.

## Cuánto dura la animación. Corta a propósito: una explosión que se queda en
## pantalla tapa lo que pasa después, que es justamente cuando hay que reaccionar.
const DURATION: float = 0.45

const CORE: Color = Color(1.0, 0.92, 0.6)
const EDGE: Color = Color(1.0, 0.45, 0.15)

var radius: float = 110.0

var _age: float = 0.0


func _ready() -> void:
	# Por encima del escenario y de los personajes: una explosión tapada por una
	# plataforma no se lee como una explosión.
	z_index = 100


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION:
		queue_free()
		return

	queue_redraw()


func _draw() -> void:
	var t := clampf(_age / DURATION, 0.0, 1.0)

	# La bola crece rápido al principio y se frena, que es como se lee una
	# expansión. Lineal parece un círculo escalando.
	var grown := radius * sqrt(t)
	var fade := 1.0 - t

	draw_circle(Vector2.ZERO, grown, Color(EDGE, 0.35 * fade))
	draw_circle(Vector2.ZERO, grown * 0.55, Color(CORE, 0.65 * fade))

	# El contorno del radio real, quieto y del tamaño exacto que hace daño. Es lo
	# que permite ajustar `explosion_radius` mirando la pantalla.
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 48, Color(EDGE, 0.7 * fade), 2.0, true)
