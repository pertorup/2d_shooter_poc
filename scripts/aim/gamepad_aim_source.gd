class_name GamepadAimSource
extends AimSource
## Apuntado con la palanca derecha: el ángulo de la palanca es el ángulo de la mira.
##
## Soltarla deja la mira donde estaba, porque si no cada vez que el pulgar se va a un
## botón el personaje dejaría de apuntar. Pero pasado un rato sin tocarla, caminar lleva
## la mira hacia adelante: correr mirando para atrás no es lo que nadie quiere.
##
## Se leen los ejes crudos y no acciones para tomarlos del mando que se está usando
## ([member Controls.pad_device]) y con una zona muerta radial. Por eje, una palanca
## apenas inclinada saltaría entre las cuatro direcciones.

const DEADZONE: float = 0.4

## Lecturas sin tocar la palanca hasta que caminar vuelve a mandar. Hay una por tick.
const IDLE_READS: int = 40

var _idle: int = IDLE_READS


func is_absolute() -> bool:
	return true


func read_direction() -> Vector2:
	var stick := Controls.pad_axes(JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y)
	if stick.length() >= DEADZONE:
		_idle = 0
		return stick

	_idle += 1
	if _idle < IDLE_READS or Input.is_action_pressed("shoot"):
		return Vector2.ZERO

	return Vector2(signf(Controls.pad_move().x), 0.0)
