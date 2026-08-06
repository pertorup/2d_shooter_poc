class_name GamepadAimSource
extends AimSource
## Apuntado con el stick derecho del gamepad.
##
## Existe hoy para demostrar que el resto del sistema no depende del teclado:
## cambiar [member AimComponent.source] por una instancia de esto es lo único que
## hace falta para jugar con joystick.
##
## Con el apuntado continuo el stick aporta algo que el teclado no puede: el eje
## vertical no vale solo -1, 0 o 1, así que inclinarlo a medias barre la mira más
## despacio. Eso sale gratis porque [AimComponent] multiplica el eje por la
## velocidad.
##
## Queda anotado lo que este mapeo **no** hace: el stick da una posición
## absoluta, y acá se usa como velocidad de barrido. Un jugador de gamepad
## esperaría que el ángulo del stick fuera el ángulo de la mira, sin barrido. Es
## una decisión de diseño, no una limitación técnica: cuando se pruebe con un
## mando de verdad se resuelve agregando un modo absoluto al componente.
##
## Se leen los ejes crudos en vez de acciones del InputMap para poder distinguir
## el dispositivo: en pantalla partida cada jugador tiene su propio [member
## device], y las acciones no dicen de qué mando vinieron.

## Zona muerta radial, no por eje. Por eje, un stick apenas movido hacia arriba
## dispararía el barrido vertical mientras el horizontal sigue en ruido, y el
## personaje se daría vuelta solo.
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
