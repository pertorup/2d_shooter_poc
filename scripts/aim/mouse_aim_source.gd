class_name MouseAimSource
extends AimSource
## Apuntado con el mouse: subir el mouse sube la mira, bajarlo la baja.
##
## Traduce **desplazamiento** a ángulo, no posición a ángulo. Se acumula lo que el
## mouse se movió desde el tick anterior y eso es lo que gira la mira, así que el
## apuntado no depende de dónde esté el cursor en la pantalla: la mira nunca queda
## trabada porque el cursor llegó al borde, y el recorrido completo son siempre los
## mismos centímetros de mouse.
##
## El lado sale de las teclas de movimiento, igual que con el teclado: la mira no
## puede pasar de los 90 grados, así que lo único que da vuelta al personaje es
## caminar.
##
## El desplazamiento vertical se acumula por evento y no se consulta a Input: un
## tick de red puede contener varios eventos de movimiento, y quedarse solo con el
## último perdería parte del recorrido. Con el cursor capturado, además, no hay
## posición que consultar — lo único que existe es el delta de cada evento.

## Acciones que definen el lado. Son las del movimiento a propósito.
const ACTION_FACE_LEFT: String = "move_left"
const ACTION_FACE_RIGHT: String = "move_right"

## Cuántos grados gira la mira por cada 100 px de mouse. Lo escribe quien posee el
## componente; en este proyecto sale de Tuning para poder ajustarlo en vivo.
var degrees_per_100px: float = 45.0

## Si el mouse es del juego en este momento.
##
## Con el cursor libre —panel de ajustes abierto, menú, ventana sin foco— el mouse
## está haciendo otra cosa, y arrastrar un slider no tiene que girar la mira. Lo
## escribe quien posee el componente, que es el que conoce la política del cursor;
## acá solo se obedece.
var enabled: bool = true:
	set(value):
		enabled = value
		# Lo acumulado mientras el mouse no era nuestro se descarta: aplicarlo al
		# reanudar sería un salto de la mira al cerrar el panel.
		if not enabled:
			_pending = 0.0

## Píxeles verticales acumulados desde el último [method read], con el signo ya
## dado vuelta: positivo es "bajar la mira".
var _pending: float = 0.0


func _init(sensitivity: float = 45.0) -> void:
	degrees_per_100px = sensitivity


func needs_events() -> bool:
	return true


func turn_in_degrees() -> bool:
	return true


func handle_event(event: InputEvent) -> void:
	if not enabled:
		return

	var motion := event as InputEventMouseMotion
	if motion == null:
		return

	# En 2D el Y crece hacia abajo y la elevación también, así que el delta del
	# mouse ya viene con el signo que corresponde: mover el mouse hacia arriba da
	# un relative.y negativo, que es subir la mira.
	_pending += motion.relative.y


## Lo acumulado desde la llamada anterior, y se vacía.
##
## Vaciarlo es lo que hace que el giro sea exactamente el movimiento del mouse: si
## quedara el resto, el mismo desplazamiento seguiría girando la mira en los ticks
## siguientes y el apuntado se sentiría con inercia.
func read() -> Vector2:
	var turn := _pending * degrees_per_100px * 0.01
	_pending = 0.0

	return Vector2(Input.get_axis(ACTION_FACE_LEFT, ACTION_FACE_RIGHT), turn)
