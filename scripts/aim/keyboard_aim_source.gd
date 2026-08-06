class_name KeyboardAimSource
extends AimSource
## Apuntado con dos teclas que giran la mira en sentidos opuestos.
##
## El lado sale de las teclas de movimiento, no de las de apuntado: la mira no
## puede pasar de los 90 grados, así que lo único que da vuelta al personaje es
## caminar. Tiene un costo que conviene tener presente — parado no se puede
## cambiar de lado sin dar un paso.
##
## Qué teclas son concretamente lo decide el InputMap; acá solo se nombran
## acciones, y [Controls] las reasigna en vivo. Por defecto A gira en
## sentido antihorario y D en horario.

## Acciones que definen el lado. Son las del movimiento a propósito.
const ACTION_FACE_LEFT: String = "move_left"
const ACTION_FACE_RIGHT: String = "move_right"

## Giro de la mira. Los nombres son el criterio por defecto (giro fijo en
## pantalla); con [member AimComponent.screen_rotation] en false, la primera sube
## la mira y la segunda la baja.
const ACTION_CCW: String = "aim_ccw"
const ACTION_CW: String = "aim_cw"


func read() -> Vector2:
	# Con el teclado cada eje vale -1, 0 o 1: la mira gira siempre a la velocidad
	# nominal, o se queda quieta. Dos teclas opuestas se cancelan en cero, que es
	# exactamente lo que corresponde — ni para un lado ni para el otro.
	return Vector2(
		Input.get_axis(ACTION_FACE_LEFT, ACTION_FACE_RIGHT),
		Input.get_axis(ACTION_CCW, ACTION_CW),
	)
