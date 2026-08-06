class_name AimFacing
extends RefCounted
## Hacia qué lado mira el personaje. El sprite solo tiene dos: derecha e
## izquierda.
##
## Es un archivo aparte y no una constante suelta porque la regla la necesitan
## dos mundos distintos: el componente de apuntado (que decide) y el armado
## visual (que la vuelve a derivar del aim replicado, sin acceso al input del
## dueño). Si cada uno la escribiera por su lado, el personaje podría verse
## mirando a un lado y disparar al otro.

const RIGHT: int = 1
const LEFT: int = -1


## Lado que corresponde a [param aim], o [param current] si el vector no lo dice.
##
## Apuntando a la vertical exacta no hay lado nuevo que elegir: conservar el
## anterior evita que el personaje pegue un giro al pasar por el recto arriba.
static func from_aim(aim: Vector2, current: int) -> int:
	if aim.x > 0.0:
		return RIGHT

	if aim.x < 0.0:
		return LEFT

	return current


## Lado que pide un eje horizontal de input, o [param current] si está en cero.
##
## En este esquema el personaje mira hacia donde camina: el apuntado vertical no
## puede darlo vuelta, así que el lado sale del movimiento.
static func from_axis(axis: float, current: int) -> int:
	if axis > 0.0:
		return RIGHT

	if axis < 0.0:
		return LEFT

	return current
