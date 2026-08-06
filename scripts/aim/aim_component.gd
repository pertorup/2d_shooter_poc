class_name AimComponent
extends Node
## Apuntado continuo con elevación limitada.
##
## El apuntado se describe con dos cosas independientes:
##
##   [b]lado[/b]       derecha o izquierda; sale del movimiento, no del apuntado
##   [b]elevación[/b]  ángulo desde la horizontal, entre el recto arriba y el
##                     recto abajo
##
## Separarlas es lo que hace que el esquema se sienta como un run and gun: las
## dos teclas de mira la barren por delante del personaje sin darlo vuelta, y
## caminar es lo que lo hace girar.
##
## La elevación se integra en el tiempo (no salta a posiciones fijas), así que la
## velocidad de barrido es un parámetro del juego: [member speed_degrees].
##
## No consulta el input por su cuenta ni corre en _process: quien lo posee llama
## a [method poll] cuando le corresponde. En este proyecto eso es una vez por
## tick de red, desde el _gather() del input, con el delta del tick. El input se
## replica y se guarda en un historial, así que tiene que ser un dato plano
## muestreado en un momento conocido; integrando por cuadro, dos máquinas con
## distinto framerate barrerían la mira a distinta velocidad.

## La dirección cambió. Trae el vector unitario ya resuelto.
signal aim_changed(aim: Vector2)

## El personaje pasó a mirar para el otro lado.
signal facing_changed(facing: int)

## Tope de elevación: recto arriba y recto abajo. La mira barre media vuelta por
## delante del personaje y no puede pasarse para atrás, que sería la otra forma
## de darlo vuelta.
const ELEVATION_LIMIT: float = PI * 0.5

## Velocidad de barrido de la mira, en grados por segundo. Con 180, ir de la
## horizontal al recto arriba lleva medio segundo.
##
## Lo escribe quien posee el componente: en este proyecto sale del autoload
## Tuning, para poder ajustarlo en vivo. Vive acá como propiedad y no se lee de
## Tuning adentro para que el componente siga sirviendo en cualquier proyecto.
@export var speed_degrees: float = 180.0

## Qué significa cada tecla de mira. Los dos criterios coinciden mirando a la
## derecha y se separan al darse vuelta, que es donde hay que elegir:
##
##   [code]true[/code]   giro fijo en pantalla. Una tecla siempre gira en sentido
##                       antihorario y la otra siempre en horario, pase lo que
##                       pase con el personaje. Mirando a la izquierda, la que
##                       subía baja.
##   [code]false[/code]  giro relativo al personaje. Una tecla siempre sube la
##                       mira y la otra siempre la baja, para los dos lados.
##
## Es la clase de cosa que no se decide en el papel: se prueba. Por eso está
## expuesta y no elegida de una vez.
@export var screen_rotation: bool = true

## De dónde se lee. Reemplazarlo es el único cambio que pide cambiar de
## dispositivo:
##
##     $Aim.source = MouseAimSource.new(sensibilidad)
##
## El setter engancha o desengancha los eventos según lo que pida el origen: un
## teclado se consulta, un mouse se escucha.
var source: AimSource = KeyboardAimSource.new():
	set(value):
		if value == null:
			return

		source = value
		# Sin origen que los pida, este nodo no participa del reparto de eventos.
		# Importa porque hay uno de estos por personaje, incluidos los bots.
		set_process_input(source.needs_events())

## Vector unitario hacia donde apunta. Es lo que consume el arma y lo que viaja
## por red.
var aim: Vector2 = Vector2.RIGHT

## Ángulo desde la horizontal, en radianes. Negativo es hacia arriba, porque en
## 2D el Y crece hacia abajo.
var elevation: float = 0.0

## Hacia dónde mira el sprite: [constant AimFacing.RIGHT] o
## [constant AimFacing.LEFT].
var facing: int = AimFacing.RIGHT:
	set(value):
		if value == facing:
			return

		facing = value
		facing_changed.emit(facing)


func _ready() -> void:
	# El setter no corre para el valor con el que se declara la propiedad, así que
	# el origen de fábrica queda sin decidir si quiere eventos.
	set_process_input(source.needs_events())


## El origen pidió los eventos, así que se los pasamos. No se consumen: el
## apuntado observa el mouse, no se lo apropia.
func _input(event: InputEvent) -> void:
	source.handle_event(event)


## Muestrea el dispositivo, avanza la elevación y devuelve el apuntado.
##
## [param delta] es el paso de tiempo del que se hace responsable esta llamada.
## Tiene que ser el del tick de red, no el del cuadro.
func poll(delta: float) -> Vector2:
	if source.is_absolute():
		return _poll_absolute()

	var request := source.read()

	# El lado es inmediato: no tiene sentido interpolar un espejado.
	facing = AimFacing.from_axis(request.x, facing)

	# Con giro fijo en pantalla, el mismo pedido tiene que mover la elevación al
	# revés cuando el personaje mira a la izquierda: la elevación se mide desde el
	# frente del personaje, y ese frente está espejado. Toda la diferencia entre
	# los dos criterios es este factor.
	var turn: float = request.y * (facing if screen_rotation else 1)

	# Un origen que ya trae grados —el mouse— no pasa por la velocidad nominal ni
	# por el delta: lo que se movió es lo que gira, y multiplicarlo por el tiempo
	# haría que el mismo movimiento girara distinto según el tickrate.
	var step := deg_to_rad(turn) if source.turn_in_degrees() else turn * deg_to_rad(speed_degrees) * delta

	# La elevación se integra: es un barrido, y su velocidad es lo que le da el
	# peso al apuntado. clampf en los topes en vez de dejarla crecer: acumular
	# ángulo más allá del límite obligaría a barrer de vuelta ese excedente antes
	# de que la mira empiece a moverse.
	elevation = clampf(elevation + step, -ELEVATION_LIMIT, ELEVATION_LIMIT)

	# El coseno en el tope vale 6e-17 en vez de 0, y eso es a propósito: su
	# **signo** sigue diciendo para qué lado mira el personaje. Es lo que permite
	# que los demás peers deriven el lado del aim replicado incluso apuntando al
	# recto arriba, sin tener que mandar el dato aparte.
	var wanted := Vector2(facing * cos(elevation), sin(elevation))
	if wanted != aim:
		aim = wanted
		aim_changed.emit(aim)

	return aim


## Apuntado libre: el origen ya dice la dirección.
##
## No hay topes ni velocidad — un puntero no barre, está en un lugar — así que acá
## no entran [member speed_degrees], [member screen_rotation] ni
## [constant ELEVATION_LIMIT]. Lo único que se conserva del otro camino son las dos
## cosas de las que depende el resto del juego: el lado y la elevación.
func _poll_absolute() -> Vector2:
	var direction := source.read_direction()
	if direction.is_zero_approx():
		return aim

	var wanted := direction.normalized()
	facing = AimFacing.from_aim(wanted, facing)

	# La elevación se mantiene al día aunque acá no se use, para que cambiar a
	# barrido en vivo arranque desde donde quedó la mira en vez de pegar un salto.
	#
	# asin(aim.y) alcanza para los dos lados: el lado sale del signo de x, así que la
	# mira siempre cae en el semiplano de adelante y el ángulo desde la horizontal
	# nunca pasa de 90 grados... salvo apuntando para atrás, que es justo lo que este
	# modo permite. Ahí el personaje ya se dio vuelta, y el ángulo vuelve a valer.
	elevation = asin(clampf(wanted.y, -1.0, 1.0))

	if wanted != aim:
		aim = wanted
		aim_changed.emit(aim)

	return aim


## Fija el apuntado a mano, sin pasar por el dispositivo. Para cortinas de
## inicio, retrocesos guionados o pruebas automatizadas.
func force_aim(new_facing: int, new_elevation: float) -> void:
	facing = new_facing
	elevation = clampf(new_elevation, -ELEVATION_LIMIT, ELEVATION_LIMIT)

	var wanted := Vector2(facing * cos(elevation), sin(elevation))
	if wanted == aim:
		return

	aim = wanted
	aim_changed.emit(aim)
