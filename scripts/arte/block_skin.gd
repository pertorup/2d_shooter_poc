@tool
extends Node2D
## El dibujo de un bloque del escenario con el arte de la refinería.
##
## Es un hijo aparte y no el `_draw` del bloque por el límite de luces: Godot le
## aplica unas quince a cada objeto dibujado, y el piso mide 3400 px y las toca a
## todas. Partido en tramos, a cada uno le tocan las pocas que tiene cerca.
##
## [b]Dibuja, y nada más.[/b] Lo que choca y lo que tapa la luz lo sigue decidiendo
## el bloque con su `size`. Lo que asoma por debajo de una plataforma —un caño, un
## soporte— es adorno y no frena a nadie.

const Kit := preload("res://scripts/arte/kit.gd")

const SEGMENT: float = 512.0
const DECK_HEIGHT: float = 24.0
const DECK_IMAGE: Vector2 = Vector2(192.0, 40.0)
const CAP: float = 32.0
const FILL: float = 128.0
const GROUND_IMAGE: Vector2 = Vector2(256.0, 60.0)
const SPLASH: float = 10.0

var _size: Vector2
var _surface: String
var _paint: String
var _from: float
var _to: float


## Los tramos que cubren un bloque de [param size].
static func build(size: Vector2, surface: String, paint: String = "propia") -> Array[Node2D]:
	var made: Array[Node2D] = []
	var at := 0.0
	while at < size.x:
		var piece: Node2D = new()
		piece.call(&"_setup", size, surface, paint, at, minf(at + SEGMENT, size.x))
		made.append(piece)
		at += SEGMENT

	return made


func _setup(size: Vector2, surface: String, paint: String, from: float, to: float) -> void:
	_size = size
	_surface = surface
	_paint = paint
	_from = from
	_to = to
	material = Kit.pixel_material()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	# Se dibuja desde la esquina del bloque, que está centrado en su origen.
	position = -size * 0.5
	if size.x > size.y:
		_add_splash()


func _is_ground() -> bool:
	return _size.x >= 1000.0 and _size.y >= GROUND_IMAGE.y - 8.0


func _draw() -> void:
	if _is_ground():
		_strip(Kit.lit("ground"), GROUND_IMAGE, 0.0, 0.0, minf(_size.y, GROUND_IMAGE.y))
		return

	if _size.y > DECK_HEIGHT or _size.y > _size.x:
		_fill()

	if _size.x > _size.y or _size.y > 40.0 and _size.x > 40.0:
		_deck()


## Repite una imagen a lo largo del tramo.
func _strip(image: Texture2D, unit: Vector2, y: float, skip: float, height: float) -> void:
	var scale_factor := image.get_width() / unit.x
	var x := _from
	while x < _to:
		var into := fposmod(x, unit.x)
		var width := minf(unit.x - into, _to - x)
		draw_texture_rect_region(image, Rect2(x, y, width, height),
			Rect2(Vector2(into, skip) * scale_factor, Vector2(width, height) * scale_factor))
		x += width


func _fill() -> void:
	var image := Kit.lit("fill_" + (_surface if _paint == "propia" else _paint))
	var y := 0.0
	while y < _size.y:
		var height := minf(FILL, _size.y - y)
		_strip(image, Vector2(FILL, FILL), y, 0.0, height)
		y += FILL


## Puntas fijas y centro repetido: el borde de la plataforma tiene que leerse igual
## mida lo que mida, porque es lo que se mira para saltar.
func _deck() -> void:
	var image := Kit.lit("deck_" + _surface)
	var scale_factor := image.get_width() / DECK_IMAGE.x
	var height := DECK_IMAGE.y if is_equal_approx(_size.y, DECK_HEIGHT) else minf(DECK_HEIGHT, _size.y)
	var cap := minf(CAP, _size.x * 0.5)
	var middle := DECK_IMAGE.x - CAP * 2.0

	var x := _from
	while x < _to - 0.01:
		var into: float
		var until: float
		if x < cap:
			into = x
			until = cap
		elif x < _size.x - cap:
			var along := fposmod(x - cap, middle)
			into = CAP + along
			until = minf(x + middle - along, _size.x - cap)
		else:
			into = DECK_IMAGE.x - (_size.x - x)
			until = _size.x

		until = minf(until, _to)
		draw_texture_rect_region(image, Rect2(x, 0.0, until - x, height),
			Rect2(Vector2(into, 0.0) * scale_factor, Vector2(until - x, height) * scale_factor))
		x = until


func _add_splash() -> void:
	var drops := ColorRect.new()
	drops.mouse_filter = Control.MOUSE_FILTER_IGNORE
	drops.position = Vector2(_from, -SPLASH)
	drops.size = Vector2(_to - _from, SPLASH)
	drops.material = Kit.material("salpicadura", {
		"tam": drops.size, "semilla": _from * 0.01 + _size.x, "pixel": 2.0})
	add_child(drops)
