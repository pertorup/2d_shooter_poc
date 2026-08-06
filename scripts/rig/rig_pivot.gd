@tool
class_name RigPivot
extends Node2D
## Articulación del personaje: un nodo vacío en el punto exacto por el que gira
## la parte que cuelga de él.
##
## Existe como nodo aparte de la parte porque un Sprite2D rota alrededor de su
## propio origen, y una pierna no gira por el medio del muslo: gira por la
## cadera. Separar pivote de dibujo es lo que permite reemplazar el dibujo sin
## volver a resolver dónde estaba la articulación.
##
## [b]Un pivote rota y traslada. Nunca escala.[/b] La escala es de las hojas
## ([BodyPart]): si un pivote escalara, deformaría todo lo que le cuelga —el
## arma en la mano, el casco en la cabeza, la mochila en la espalda—, que es
## justamente lo que no se quiere cuando esas cosas son intercambiables.
##
## Los límites de recorrido viven acá y no en quien lo mueve. Así el día que la
## cabeza la mueva un AnimationTree en vez de código, el tope sigue puesto.

## Ángulo de reposo, en grados. Es la pose neutra: el ángulo que se pide desde
## afuera se suma a este. Sirve para que un brazo de apoyo cuelgue hacia
## adelante sin que quien lo anima tenga que saberlo.
@export var rest_degrees: float = 0.0:
	set(value):
		rest_degrees = value
		if Engine.is_editor_hint():
			reset()

## Si el recorrido está acotado. La cabeza sí (gira poquito), el brazo que
## sostiene el arma no (apunta a los 360°).
@export var limit_enabled: bool = false

@export var min_degrees: float = -180.0
@export var max_degrees: float = 180.0


func _ready() -> void:
	reset()


## Vuelve a la pose neutra.
func reset() -> void:
	rotation = deg_to_rad(rest_degrees)


## Ángulo pedido, en radianes, relativo a la pose de reposo y ya recortado a los
## topes.
func set_local_angle(radians: float) -> void:
	var value := radians + deg_to_rad(rest_degrees)

	if limit_enabled:
		value = clampf(
			wrapf(value, -PI, PI),
			deg_to_rad(min_degrees),
			deg_to_rad(max_degrees)
		)

	rotation = value


## Apunta el pivote a una dirección expresada en coordenadas del mundo.
##
## [param facing] es AimFacing.RIGHT o AimFacing.LEFT.
##
## El espejado del personaje es un `scale.x = -1` en la raíz del cuerpo, y bajo
## un espejado un hijo rotado θ se dibuja apuntando a π-θ. Por eso mirando a la
## izquierda hay que pedir el suplemento: sin esa cuenta el brazo apuntaría al
## lado contrario del que mira el jugador.
##
## Es exactamente lo que permite que el brazo del arma viva **adentro** del
## cuerpo en vez de colgar aparte y tener que re-espejarle el hombro a mano.
func aim_at(direction: Vector2, facing: int) -> void:
	if direction.is_zero_approx():
		return

	var angle := direction.angle()
	if facing < 0:
		angle = PI - angle

	set_local_angle(angle)
