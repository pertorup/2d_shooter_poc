class_name MousePointerAimSource
extends AimSource
## Apuntado libre: el puntero del mouse es la mira.
##
## La dirección es la que va del personaje al cursor, sin topes y sin velocidad de
## barrido: se apunta a donde está el mouse y se llega tan rápido como la mano del
## jugador lo mueva. Es el apuntado de un shooter con mouse, y la contracara del
## barrido de [MouseAimSource], que existe para el otro esquema.
##
## Sin límite de 90 grados: acá el personaje puede apuntar para atrás, y darse
## vuelta es consecuencia de eso y no del movimiento. [AimComponent] deriva el lado
## del signo de la componente x, igual que siempre.
##
## Necesita al personaje porque la dirección se mide desde él. Es la diferencia con
## los otros orígenes, que solo leen un dispositivo: un puntero es una posición en
## el mundo, y una posición no dice nada sin un punto de referencia.

## Desde dónde se mide. Es el personaje propio; su ciclo de vida contiene al de este
## origen, que vive en un componente que cuelga de él.
var _player: Node2D


func _init(player: Node2D) -> void:
	_player = player


func is_absolute() -> bool:
	return true


func read_direction() -> Vector2:
	# Sin árbol no hay transform de cámara y get_global_mouse_position() no tiene
	# sentido. Devolver cero deja el apuntado como estaba, que es lo correcto para
	# un personaje que se está yendo.
	if _player == null or not _player.is_inside_tree():
		return Vector2.ZERO

	# La posición global del mouse ya viene con la cámara aplicada, así que esto
	# funciona igual con la cámara siguiendo al jugador y con el zoom que sea.
	return _player.get_global_mouse_position() - _player.global_position
