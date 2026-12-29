@tool
class_name LimbSegment
extends BodyPart
## Un segmento de miembro: un muslo, una pantorrilla, un brazo, un antebrazo.
##
## Es un [BodyPart] que, mientras no haya arte, se dibuja **con forma de miembro**
## en vez de rectángulo: afinado hacia la punta y con las puntas redondeadas.
##
## [b]Las puntas redondeadas son las articulaciones.[/b] Dos rectángulos que giran
## uno respecto del otro dejan un hueco en forma de cuña en la parte de afuera del
## codo o la rodilla, y ese hueco se abre y se cierra con el movimiento: es lo que
## hace que un rig de rectángulos se vea armado con piezas sueltas. Un semicírculo
## del ancho del segmento en cada punta tapa ese hueco para cualquier ángulo, sin
## calcular nada. Es la misma razón por la que un personaje dibujado a mano tiene
## codos redondos.
##
## [b]El afinado hacia la punta es lo que lo hace leer como un miembro.[/b] Un
## brazo es más grueso en el hombro que en la muñeca y una pierna más gruesa en el
## muslo que en el tobillo; con ancho constante se lee como un tubo. Un solo número
## ([member taper]) alcanza para las cuatro partes.
##
## Hereda todo lo demás sin cambios: el ancla, el tinte por parte, y la promesa de
## que asignarle una textura es el único cambio para pasar a arte final —con
## textura, este `_draw` no pinta nada, igual que en [BodyPart].
##
## [member part_size] se lee como (largo, ancho): el segmento nace en la
## articulación y crece a lo largo de su propio +X, que es la dirección del hueso.

## Ancho de la punta como fracción del ancho de la raíz. 1.0 es un tubo.
@export_range(0.2, 1.0, 0.01) var taper: float = 0.72:
	set(value):
		taper = value
		queue_redraw()

## Cuánto sobresalen las puntas redondeadas, como fracción de su radio. 1 es un
## semicírculo entero; 0 es un corte recto.
##
## [b]Existe porque el radio de la punta es la mitad del ancho, y en una parte
## ancha eso es enorme.[/b] En un antebrazo de 4 px el semicírculo sobresale 2 y se
## lee como una muñeca; en el torso, que mide 20 de ancho, sobresale **10** — la
## cúpula se comía la mitad de la cabeza por arriba y tapaba las caderas por abajo.
## Se vio en la vista previa: el personaje parecía una cápsula con piernas. Con las
## puntas achatadas el torso termina donde dice la silueta y el cuello vuelve a ser
## un cuello.
@export_range(0.0, 1.0, 0.05) var cap: float = 1.0:
	set(value):
		cap = value
		queue_redraw()

## Cuántos lados tiene cada semicírculo de las puntas.
##
## Ocho es de sobra para un radio de 3 px y son 16 vértices por segmento: con doce
## segmentos por personaje y once personajes, la diferencia entre 8 y 16 lados es
## un par de miles de vértices por cuadro que nadie va a distinguir.
const CAP_STEPS: int = 8


func _draw() -> void:
	# Con arte asignada dibuja el Sprite2D y este _draw no pinta nada, igual que en
	# BodyPart. La silueta que se calcula acá es exactamente el hueco que va a
	# ocupar el sprite: mismo largo, mismo ancho, mismo anclaje.
	if texture != null or drawn_elsewhere:
		return

	draw_colored_polygon(silhouette(), Color.WHITE)


## La silueta del segmento, en coordenadas locales.
##
## Se arma como un solo polígono cerrado —punta redondeada, lado, raíz redondeada,
## el otro lado— y no como un rectángulo más dos círculos: con transparencia en el
## tinte, tres figuras superpuestas se ven como tres figuras superpuestas.
func silhouette() -> PackedVector2Array:
	var rect := placeholder_rect()
	var length: float = rect.size.x
	var root_radius: float = rect.size.y * 0.5
	var tip_radius: float = root_radius * taper

	var axis_y: float = rect.position.y + root_radius
	var root := Vector2(rect.position.x, axis_y)
	var tip := Vector2(rect.position.x + length, axis_y)

	var points := PackedVector2Array()

	# Media vuelta alrededor de la punta, de un lado al otro. El eje que sale del
	# segmento va escalado por `cap`, así que la punta es media elipse y no medio
	# círculo: el ancho no cambia y lo que sobresale sí.
	for i in CAP_STEPS + 1:
		var angle := -PI * 0.5 + PI * float(i) / float(CAP_STEPS)
		points.append(tip + Vector2(cos(angle) * cap, sin(angle)) * tip_radius)

	# Y media vuelta alrededor de la raíz, cerrando el polígono.
	for i in CAP_STEPS + 1:
		var angle := PI * 0.5 + PI * float(i) / float(CAP_STEPS)
		points.append(root + Vector2(cos(angle) * cap, sin(angle)) * root_radius)

	return points
