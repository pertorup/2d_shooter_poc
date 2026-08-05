class_name AimComponent
extends Node
## Apuntado digital de ocho direcciones.
##
## Junta las tres piezas del sistema y es lo único que el resto del juego ve:
##
##   [AimSource]      lee un dispositivo y devuelve un vector crudo
##   [AimDirections]  define las ocho direcciones y cuantiza
##   este componente  guarda el estado (dirección actual y orientación)
##
## No interpola nada. El cambio entre direcciones es del tick a la vista: en un
## juego con apuntado discreto, suavizar el giro haría que las diagonales pasen
## por las rectas y el jugador dispararía a donde no apuntó.
##
## El estado que guarda es el mínimo que el input no puede dar: la última
## dirección válida (para no perder el apuntado al soltar las teclas) y la última
## orientación horizontal (para no dar vuelta al personaje al apuntar recto
## arriba). Todo lo demás se recalcula.
##
## No consulta el input por su cuenta ni corre en _process: quien lo posee llama
## a [method poll] cuando le corresponde. En este proyecto eso es una vez por
## tick de red, desde el _gather() del input — el input se replica y se guarda en
## un historial, así que tiene que ser un dato plano muestreado en un momento
## conocido, no una consulta a Input.* hecha en cualquier cuadro.

## La dirección cambió. Trae el vector ya cuantizado y unitario.
signal aim_changed(aim: Vector2)

## El personaje pasó a mirar para el otro lado.
signal facing_changed(facing: int)

## De dónde se lee. Reemplazarlo es el único cambio que pide pasar a gamepad:
##
##     $Aim.source = GamepadAimSource.new(device)
var source: AimSource = KeyboardAimSource.new()

## Dirección actual, una de las constantes de [AimDirections]. Nunca [constant
## AimDirections.NONE]: sin input se conserva la última.
var direction: int = AimDirections.RIGHT:
	set(value):
		if value == direction or value == AimDirections.NONE:
			return

		direction = value
		aim = AimDirections.to_vector(direction)
		facing = AimDirections.facing_for(aim, facing)
		aim_changed.emit(aim)

## Vector unitario correspondiente a [member direction]. Es lo que consume el
## arma y lo que viaja por red.
var aim: Vector2 = AimDirections.to_vector(AimDirections.RIGHT)

## Hacia dónde mira el sprite: [constant AimDirections.FACING_RIGHT] o
## [constant AimDirections.FACING_LEFT].
var facing: int = AimDirections.FACING_RIGHT:
	set(value):
		if value == facing:
			return

		facing = value
		facing_changed.emit(facing)


## Muestrea el dispositivo y devuelve el apuntado resultante.
##
## Sin pedido válido no pasa nada: se conserva la dirección anterior. Un jugador
## que suelta las teclas sigue apuntando a donde apuntaba, que es lo que espera
## cualquiera que haya jugado un run and gun.
func poll() -> Vector2:
	direction = AimDirections.quantize(source.read())
	return aim


## Fija la dirección a mano, sin pasar por el dispositivo. Para cortinas de
## inicio, retrocesos guionados o pruebas automatizadas.
func force_direction(new_direction: int) -> void:
	direction = new_direction
