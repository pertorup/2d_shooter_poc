class_name AimDirections
extends RefCounted
## Las ocho direcciones de apuntado y las reglas para pasar de un vector crudo a
## una de ellas.
##
## Es el único lugar donde vive la definición de "qué es una dirección válida".
## No lee input ni guarda estado: son funciones puras, así que las puede usar
## tanto la simulación como el dibujo sin que se puedan desincronizar entre sí.
##
## Los vectores están escritos a mano y no calculados con rotated(): rotar
## Vector2.RIGHT 90° da un x de 6e-17 en vez de 0, y la orientación del sprite se
## decide justamente por el signo de x. Un cero que no es cero haría que apuntar
## recto hacia arriba diera vuelta al personaje.

## Orden creciente de ángulo en coordenadas de pantalla (Y hacia abajo), para
## que el índice se pueda sacar directo del ángulo. No es el orden en que se
## suelen enumerar, pero es el que hace que quantize() sea una división.
enum {
	RIGHT,
	DOWN_RIGHT,
	DOWN,
	DOWN_LEFT,
	LEFT,
	UP_LEFT,
	UP,
	UP_RIGHT,
}

## Devuelto por quantize() cuando no hay dirección que valga: el jugador no está
## pidiendo apuntar a ningún lado. No es una dirección, es la ausencia de una.
const NONE: int = -1

const COUNT: int = 8

## Separación entre direcciones consecutivas, 45°.
const STEP: float = TAU / COUNT

## Componente de las diagonales: sqrt(2) / 2, para que todas las direcciones
## sean unitarias y una diagonal no dispare más lejos que una recta.
const DIAGONAL: float = 0.7071068

const VECTORS: Array[Vector2] = [
	Vector2(1.0, 0.0),                  # RIGHT
	Vector2(DIAGONAL, DIAGONAL),        # DOWN_RIGHT
	Vector2(0.0, 1.0),                  # DOWN
	Vector2(-DIAGONAL, DIAGONAL),       # DOWN_LEFT
	Vector2(-1.0, 0.0),                 # LEFT
	Vector2(-DIAGONAL, -DIAGONAL),      # UP_LEFT
	Vector2(0.0, -1.0),                 # UP
	Vector2(DIAGONAL, -DIAGONAL),       # UP_RIGHT
]

## Mira hacia la derecha o hacia la izquierda; el personaje no tiene otra.
const FACING_RIGHT: int = 1
const FACING_LEFT: int = -1


## Dirección discreta más cercana a [param vector], o [constant NONE] si el
## vector no dice nada.
##
## Redondear el ángulo y no comparar contra cada vector es lo que hace que esto
## funcione igual con un vector digital (dos teclas apretadas dan exactamente
## una diagonal) que con uno analógico de un stick, que nunca cae justo.
static func quantize(vector: Vector2) -> int:
	if vector.is_zero_approx():
		return NONE

	return posmod(roundi(vector.angle() / STEP), COUNT)


static func to_vector(direction: int) -> Vector2:
	if direction < 0 or direction >= COUNT:
		return Vector2.ZERO

	return VECTORS[direction]


## Hacia qué lado tiene que mirar el sprite apuntando a [param aim].
##
## Apuntando recto hacia arriba o hacia abajo no hay lado nuevo que elegir, así
## que se conserva [param current]: dar vuelta al personaje al pasar por la
## vertical se ve como un tic y además cambia de qué lado nace el brazo.
static func facing_for(aim: Vector2, current: int) -> int:
	if aim.x > 0.0:
		return FACING_RIGHT

	if aim.x < 0.0:
		return FACING_LEFT

	return current
