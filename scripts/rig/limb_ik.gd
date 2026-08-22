extends RefCounted
class_name LimbIK
## Cinemática inversa de dos huesos: dado a dónde tiene que llegar la punta,
## cuánto gira cada segmento.
##
## Es la diferencia entre una pierna que se dobla y una que rota entera. Con una
## sola articulación, el pie solo puede describir un arco alrededor de la cadera:
## no hay forma de apoyarlo en el piso mientras el cuerpo avanza. Con rodilla, el
## pie es lo que se elige y la rodilla es la consecuencia — que es exactamente el
## orden en que uno piensa una caminata.
##
## [b]Es aritmética pura y por eso está en su propio archivo.[/b] No toca nodos, no
## sabe que existe un esqueleto y no depende del tiempo, así que check_locomotion.gd
## la ejercita de verdad en headless. La ley del coseno tiene dos casos límite —el
## objetivo más lejos de lo que el miembro alcanza y más cerca de lo que puede
## plegarse— y los dos hay que recortarlos a mano: `acos` fuera de [-1, 1] devuelve
## NaN, y un NaN en una rotación no se ve como un error sino como una parte del
## cuerpo que desaparece de la pantalla.

## Margen que se le deja al alcance para no llegar nunca a la extensión total.
##
## Con el miembro perfectamente estirado los dos segmentos quedan alineados y la
## articulación pierde el lado para el que dobla: el error de punto flotante decide,
## y cambia de signo entre un cuadro y el siguiente. Se ve como una rodilla que
## chasquea. Reservando un pelo del alcance, el lado nunca queda indefinido.
const REACH_MARGIN: float = 0.02


## Ángulos de los dos segmentos para que la punta caiga en [param target].
##
## [param target] está en el espacio del hueso de arriba, o sea relativo a la
## articulación raíz (la cadera o el hombro) y sin rotar.
##
## [param bend] es el lado para el que dobla la articulación del medio: +1 o -1. Es
## un dato del miembro, no del objetivo — una rodilla dobla siempre para atrás y un
## codo siempre para adelante, independientemente de dónde esté el pie o la mano.
##
## Devuelve un Vector2 con (ángulo del segmento de arriba, ángulo del de abajo
## **relativo** al de arriba), en radianes. Relativo porque es lo que espera un
## hueso hijo: su rotación se compone con la del padre.
static func solve(target: Vector2, upper: float, lower: float, bend: float) -> Vector2:
	var span := upper + lower
	var gap := absf(upper - lower)

	# El objetivo, recortado a lo que el miembro puede alcanzar. Fuera de este
	# rango el triángulo no cierra y `acos` devuelve NaN.
	var distance := clampf(target.length(), gap + REACH_MARGIN, span - REACH_MARGIN)
	if distance <= 0.0:
		return Vector2.ZERO

	var direction := target.angle()

	# Ángulo interior de la articulación del medio, por ley del coseno. Cuanto más
	# cerca esté el objetivo, más cerrado.
	var joint := acos(clampf(
		(upper * upper + lower * lower - distance * distance) / (2.0 * upper * lower),
		-1.0, 1.0
	))

	# Y cuánto se abre el segmento de arriba respecto de la línea recta al objetivo.
	var lift := acos(clampf(
		(upper * upper + distance * distance - lower * lower) / (2.0 * upper * distance),
		-1.0, 1.0
	))

	var side := signf(bend) if not is_zero_approx(bend) else 1.0
	return Vector2(direction - side * lift, side * (PI - joint))


## Dónde queda la punta del miembro con esos dos ángulos. Es la ida de [method
## solve], y existe para poder comprobar la vuelta: si la punta no cae donde se
## pidió, la IK está mal y no hay forma de verlo mirando la pantalla.
static func tip(angles: Vector2, upper: float, lower: float) -> Vector2:
	var elbow := Vector2.RIGHT.rotated(angles.x) * upper
	return elbow + Vector2.RIGHT.rotated(angles.x + angles.y) * lower
