@tool
class_name BodyPart
extends Sprite2D
## Una parte dibujable del personaje: hoy un rectángulo, mañana un sprite.
##
## El nodo **ya es un Sprite2D** aunque todavía no haya arte. Sin textura se
## dibuja solo, con `draw_rect`, un rectángulo de [member part_size] teñido con
## `self_modulate`. Con textura, ese `_draw` no pinta nada y dibuja el Sprite2D
## normal, encuadrado a partir de las mismas dos medidas.
##
## Esa es toda la promesa de esta clase: **asignarle una textura es el único
## cambio necesario** para pasar de placeholder a arte final. No hay que tocar
## la jerarquía, ni el pivote, ni el código que la anima, ni el que la tiñe.
##
## [b]Anclaje.[/b] [member anchor] dice qué punto del rectángulo queda sobre el
## origen del nodo, en coordenadas normalizadas: (0.5, 0.5) es el centro,
## (0.5, 0) el borde de arriba —lo que quiere una pierna que cuelga de la
## cadera— y (0, 0.5) el borde izquierdo —lo que quiere un brazo que sale del
## hombro—. Se traduce a `offset` en píxeles de textura, así que la misma cuenta
## vale para el rectángulo de 1x1 y para un recorte de spritesheet de 64x64.
##
## [b]La escala vive acá y solo acá.[/b] Los pivotes de arriba rotan y nunca
## escalan: si un pivote escalara, le deformaría el arma a la mano y el sombrero
## a la cabeza. El estiramiento del placeholder es asunto de la hoja.

## Blanco de 1x1, compartido por todos los placeholders del proyecto. No se
## guarda en la escena: se crea al vuelo y se tiñe con self_modulate.
static var _blank: ImageTexture


## Tamaño de la parte en píxeles de mundo.
##
## Sigue valiendo cuando llegue el arte: si el recorte del spritesheet no mide
## exactamente esto, [member fit_to_part_size] lo estira hasta acá. Es lo que
## permite cambiar de skin sin que el personaje cambie de silueta —y por lo
## tanto sin que cambien los hitboxes, que se calculan de la misma geometría.
@export var part_size := Vector2(16.0, 16.0):
	set(value):
		part_size = value
		_apply_layout()

## Punto del rectángulo que queda sobre el origen del nodo, normalizado.
@export var anchor := Vector2(0.5, 0.5):
	set(value):
		anchor = value
		_apply_layout()

## Si el arte se estira hasta [member part_size]. En false se dibuja a tamaño
## nativo y part_size queda solo como dato de geometría.
@export var fit_to_part_size: bool = true:
	set(value):
		fit_to_part_size = value
		_apply_layout()

## Cuánto se aclara (positivo) u oscurece (negativo) respecto del color del
## jugador. Es lo que hace que las partes se distingan entre sí sin perder la
## identidad de color del peer.
@export_range(-1.0, 1.0, 0.01) var shade: float = 0.0

## Si le llega el color del jugador. Un casco comprado o una skin con arte
## propio va en false: se dibuja con sus colores y no con los del equipo.
@export var tintable: bool = true

## Si el dibujo lo hace otro: con el arte puesta, la figura entera se compone en un
## solo lugar (ver scripts/arte/figura.gd) y esta parte queda como geometría y pose.
var drawn_elsewhere: bool = false:
	set(value):
		drawn_elsewhere = value
		queue_redraw()

var _last_texture: Texture2D


## Blanco de 1x1 para placeholders. Estirado a cualquier escala es un
## rectángulo, y teñido con modulate es un rectángulo de color.
static func blank_texture() -> ImageTexture:
	if _blank == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_blank = ImageTexture.create_from_image(image)

	return _blank


func _ready() -> void:
	_last_texture = texture
	_apply_layout()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	# Sprite2D no avisa cuando le cambian la textura desde el inspector, y sin
	# esto habría que recargar la escena para ver el encuadre nuevo. Corre solo
	# en el editor y sobre un puñado de nodos.
	if not Engine.is_editor_hint():
		set_process(false)
		return

	if texture != _last_texture:
		_last_texture = texture
		_apply_layout()


func _draw() -> void:
	# Con arte asignada dibuja el Sprite2D y este _draw no pinta nada. El
	# rectángulo es exactamente el hueco que va a ocupar el sprite: mismo
	# tamaño, mismo anclaje, misma cuenta.
	if texture != null or drawn_elsewhere:
		return

	draw_rect(placeholder_rect(), Color.WHITE)


## El rectángulo que ocupa la parte, en coordenadas locales del nodo.
func placeholder_rect() -> Rect2:
	return Rect2(-anchor * part_size, part_size)


## Aplica un color de equipo respetando el matiz propio de la parte.
func apply_tint(color: Color) -> void:
	if not tintable:
		return

	# self_modulate y no modulate: modulate se hereda, y teñiría también al
	# sombrero, la mochila y el arma que cuelgan de esta parte.
	if shade > 0.0:
		self_modulate = color.lightened(shade)
	elif shade < 0.0:
		self_modulate = color.darkened(-shade)
	else:
		self_modulate = color


## Reencuadra el arte —o el placeholder— dentro de [member part_size].
##
## La cuenta es la misma con textura y sin ella porque `offset` está en píxeles
## de textura y lo multiplica `scale`: con una hoja de 1x1, offset = -anchor y
## scale = part_size; con un recorte de 48x64, offset = -anchor * 48x64 y scale
## lo lleva al tamaño de la parte. En los dos casos el rectángulo dibujado
## termina siendo [-anchor * part_size, (1 - anchor) * part_size].
func _apply_layout() -> void:
	queue_redraw()

	if texture == null:
		return

	var source: Vector2 = region_rect.size if region_enabled else texture.get_size()
	if source.x <= 0.0 or source.y <= 0.0:
		return

	# centered = false para que offset sea el ancla y no una corrección sobre
	# el centro. Con centered = true las dos cosas se pisan.
	centered = false
	offset = -anchor * source
	scale = (part_size / source) if fit_to_part_size else Vector2.ONE
