class_name GamepadAimSource
extends AimSource
## Apuntado con el stick derecho del gamepad.
##
## Existe hoy para demostrar que el resto del sistema no depende del teclado:
## cambiar [member AimComponent.source] por una instancia de esto es lo único que
## hace falta para jugar con joystick. El apuntado sigue siendo de ocho
## direcciones porque la cuantización vive en [AimComponent], no acá.
##
## Se leen los ejes crudos en vez de acciones del InputMap para poder distinguir
## el dispositivo: en pantalla partida cada jugador tiene su propio [member
## device], y las acciones no dicen de qué mando vinieron.

## Zona muerta radial, no por eje. Por eje, un stick apenas movido hacia arriba
## dispararía la componente vertical mientras la horizontal sigue en ruido, y el
## apuntado saltaría entre la recta y la diagonal sin que el jugador haga nada.
const DEADZONE: float = 0.4

## Mando del que se lee. Cero es el primero conectado.
var device: int = 0


func _init(joy_device: int = 0) -> void:
	device = joy_device


func read() -> Vector2:
	var raw := Vector2(
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_X),
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_Y),
	)

	if raw.length() < DEADZONE:
		return Vector2.ZERO

	return raw
