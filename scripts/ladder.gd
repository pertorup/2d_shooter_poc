@tool
extends Node2D
## Una escalera colgante: se dibuja y declara su zona de agarre.
##
## [b]No tiene cuerpo de física a propósito.[/b] Es una zona y nada más, así que
## se puede pasar corriendo por delante sin engancharse — que es exactamente lo
## que se pidió. Quién se agarra y hasta dónde llega lo decide `climbing.gd`
## contra este rectángulo.
##
## Vive suelta en la escena, al lado de la plataforma a la que lleva y **fuera**
## de su colisión: subiendo pegado a un costado el cuerpo no roza el canto, y al
## llegar arriba alcanza con caminar hacia la plataforma para pararse encima.

## Alto libre desde la superficie a la que lleva. Es lo que hace que arriba de
## todo los pies queden un poco por encima del piso de destino en vez de al ras:
## al soltarse hacia el costado el personaje cae mientras se desplaza, y sin esta
## luz aterrizaba contra el canto en vez de encima.
const HEAD_ROOM: float = 10.0

## Alto del cuerpo de pie. Se resta al tope para que el clamp de arriba deje los
## pies sobre la superficie y no la cabeza.
const BODY_HEIGHT: float = 48.0

## Ancho de la zona de agarre. Más generosa que el dibujo a propósito: incluye
## dónde se para el jugador arriba, que es desde donde tiene que poder apretar S
## para bajar.
@export var grab_width: float = 96.0:
	set(value):
		grab_width = value
		queue_redraw()

## Alto de la escalera dibujada, desde la superficie a la que llega hacia abajo.
@export var height: float = 400.0:
	set(value):
		height = value
		queue_redraw()

@export var rail_width: float = 34.0:
	set(value):
		rail_width = value
		queue_redraw()

@export var color: Color = Color(0.62, 0.52, 0.38, 0.9)

## Separación entre travesaños. También marca el paso del ciclo de subida del
## personaje, así que cambiarlo cambia cómo se ve trepando.
const RUNG_STEP: float = 24.0

const Kit := preload("res://scripts/arte/kit.gd")

## Medida en mundo de la imagen: dos travesaños, para que repita sin costura.
const IMAGE_SIZE: Vector2 = Vector2(34.0, 48.0)


func _ready() -> void:
	if Kit.enabled():
		material = Kit.pixel_material()
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


## La zona de agarre en coordenadas de mundo.
##
## El origen del nodo se pone **en la superficie a la que la escalera lleva**, que
## es la referencia con la que uno la ubica en el editor. La zona arranca más
## arriba que eso: ver HEAD_ROOM.
func grab_rect() -> Rect2:
	var top := global_position.y - BODY_HEIGHT - HEAD_ROOM
	return Rect2(
		Vector2(global_position.x - grab_width * 0.5, top),
		Vector2(grab_width, global_position.y + height - top)
	)


func _draw() -> void:
	if Kit.enabled():
		_draw_art()
	else:
		_draw_plain()

	if Engine.is_editor_hint():
		# La zona de agarre solo en el editor: es lo que hay que ver para
		# ubicarla, y en la partida sería un rectángulo de más.
		var rect := grab_rect()
		draw_rect(
			Rect2(rect.position - global_position, rect.size),
			Color(0.4, 0.8, 1.0, 0.15)
		)


func _draw_art() -> void:
	var image := Kit.lit("ladder")
	var ratio := image.get_width() / IMAGE_SIZE.x
	var y := 0.0
	while y < height:
		var part := minf(IMAGE_SIZE.y, height - y)
		draw_texture_rect_region(image, Rect2(-rail_width * 0.5, y, rail_width, part),
			Rect2(Vector2.ZERO, Vector2(IMAGE_SIZE.x, part) * ratio))
		y += IMAGE_SIZE.y


func _draw_plain() -> void:
	var half := rail_width * 0.5
	var rail := 3.0

	# Los dos largueros.
	draw_rect(Rect2(Vector2(-half, 0.0), Vector2(rail, height)), color)
	draw_rect(Rect2(Vector2(half - rail, 0.0), Vector2(rail, height)), color)

	# Los travesaños. Van desde arriba hacia abajo para que el primero quede
	# siempre al ras de la superficie, sin importar el largo.
	var y := RUNG_STEP * 0.5
	while y < height:
		draw_rect(Rect2(Vector2(-half, y), Vector2(rail_width, 2.5)), color)
		y += RUNG_STEP
