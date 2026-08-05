class_name KeyboardAimSource
extends AimSource
## Apuntado con cuatro teclas: hoy W, A, S y D.
##
## Qué teclas son concretamente lo decide el InputMap, no este archivo: acá solo
## se nombran las cuatro acciones. Cambiar el juego de teclas es reasignarlas en
## el proyecto, sin tocar código.
##
## Cada eje sale de un par de acciones opuestas, así que el vector solo puede
## valer -1, 0 o 1 en cada componente: nueve combinaciones, de las cuales ocho
## son direcciones y la novena es el cero. Las diagonales aparecen solas al
## sostener dos teclas compatibles, sin ningún caso especial.
##
## Dos teclas opuestas se cancelan y devuelven cero, que [AimComponent] lee como
## "conservar lo último". Es lo que hace que soltar una tecla de una diagonal
## deje el apuntado en la otra en vez de perderlo.

const ACTION_UP: String = "aim_up"
const ACTION_DOWN: String = "aim_down"
const ACTION_LEFT: String = "aim_left"
const ACTION_RIGHT: String = "aim_right"


func read() -> Vector2:
	# get_axis y no get_vector: get_vector normaliza y aplica zona muerta, dos
	# cosas que acá no hacen falta y que esconderían el cero exacto.
	return Vector2(
		Input.get_axis(ACTION_LEFT, ACTION_RIGHT),
		Input.get_axis(ACTION_UP, ACTION_DOWN),
	)
