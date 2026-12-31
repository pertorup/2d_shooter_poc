@tool
extends Node2D
## El arte de la refinería: cielo, plantas lejanas, estructuras, lámparas y clima.
##
## [b]No toca el juego.[/b] No hay un solo cuerpo de física acá, y las lámparas que
## importan siguen siendo las de `Lights`: este nodo les pone un farol encima, en el
## lugar exacto donde ya estaban. Mover una lámpara mueve su farol y su escondite
## juntos, que es la única forma de que no se contradigan.
##
## Se arma por código y sin owner, así que no se guarda en el nivel. En un servidor
## no se arma nada. Ver [Kit].

const Kit := preload("res://scripts/arte/kit.gd")

const FLOOR_Y: float = 1140.0
const CHUNK: float = 512.0

## El piso visto en picada, donde van los reflejos.
const WET_HEIGHT: float = 26.0

## Por encima del personaje (5 a 15) y por debajo de casquillos y explosiones.
const Z_WET: int = 16
const Z_RAIN: int = 17

## Cuánto se desborda el resplandor de un farol. Lo hornea `pixelar.py`.
const GLOW_PAD: float = 96.0

## Puntas de las antorchas dentro de la planta cercana, igual que en el render.
const FLARES: Array[Vector2] = [Vector2(1380, 60), Vector2(2360, 140)]

## Las bocas de vapor de la Refinería de siempre.
const STEAM: Array[Vector3] = [
	Vector3(424, 836, 1), Vector3(1544, 856, -1), Vector3(1900, 470, 1),
	Vector3(800, 1050, -1), Vector3(2010, 796, 1), Vector3(3000, 636, 1),
]

## Lo de adentro va apagado: está para esconderse, no para lucirse.
const INDOOR_TINT := Color(0.62, 0.66, 0.74)

@export var level_size: Vector2 = Vector2(3400, 1200)

## Si lleva las estructuras pintadas y el vapor, que se dibujaron para un mapa puntual.
## Apagado, quedan el cielo, el clima y los faroles: lo que sirve para un mapa en obra.
@export var painted: bool = true

## De qué mapa son las imágenes: "media" + esto. Cada mapa tiene las suyas, porque las
## columnas y los tensores están dibujados donde están sus plataformas.
@export var variant: String = ""

## Bocas de vapor: posición y para dónde sopla.
@export var steam: Array[Vector3] = STEAM

## Lo techado, en coordenadas del mapa. Sale de los rectángulos de `Interiores`.
var _indoors: Array[Rect2] = []


func _ready() -> void:
	if not Kit.enabled():
		return

	_find_indoors()
	_sky()
	_far("lejos2", Vector2(0.3, 0.5), Vector2(2200, 600), 440.0,
		Color(0.115, 0.205, 0.25), Color(0.17, 0.3, 0.34), 0.15)
	_far("lejos1", Vector2(0.55, 0.72), Vector2(2700, 700), 390.0,
		Color(0.045, 0.085, 0.115), Color(0.12, 0.225, 0.26), 0.35)
	_rain(0, Vector2.ZERO, level_size, 7.0, 0.16, 26.0, 900.0, 0.45)
	if painted:
		_structures()
	_floor_fog()
	_air()
	_lamps()
	if painted:
		for spot in steam:
			_steam(spot)
		_interiors()

	_wet_floor()
	for dry: Rect2 in _outdoors():
		_rain(Z_RAIN, dry.position, dry.size, 23.0, 0.2, 64.0, 1700.0, 0.4)


func _find_indoors() -> void:
	var rooms := get_parent().get_node_or_null(^"Interiores") if get_parent() != null else null
	if rooms == null:
		return
	for room: ColorRect in rooms.get_children():
		_indoors.append(Rect2(room.position, room.size))


## El mapa menos lo techado, en franjas: adelante del personaje, adentro no llueve.
func _outdoors() -> Array[Rect2]:
	var open: Array[Rect2] = [Rect2(Vector2.ZERO, level_size)]
	for room in _indoors:
		var next: Array[Rect2] = []
		for area in open:
			if not area.intersects(room):
				next.append(area)
				continue
			var cut := area.intersection(room)
			next.append(Rect2(area.position, Vector2(cut.position.x - area.position.x, area.size.y)))
			next.append(Rect2(cut.end.x, area.position.y, area.end.x - cut.end.x, area.size.y))
			next.append(Rect2(cut.position.x, area.position.y, cut.size.x, cut.position.y - area.position.y))
			next.append(Rect2(cut.position.x, cut.end.y, cut.size.x, area.end.y - cut.end.y))
		open.assign(next.filter(func(r: Rect2) -> bool: return r.size.x > 1.0 and r.size.y > 1.0))
	return open


## Las paredes y las máquinas de lo techado, por encima de la niebla de afuera.
func _interiors() -> void:
	var image := Kit.lit("interior" + variant)
	if image == null:
		return
	var ratio := image.get_width() / level_size.x
	var look := Kit.material("pixel", {"tinte": INDOOR_TINT})
	for room in _indoors:
		var x := room.position.x
		while x < room.end.x:
			var box := Rect2(x, room.position.y, minf(CHUNK, room.end.x - x), room.size.y)
			_piece(image, box, ratio, look)
			x += CHUNK
	var whole := Rect2(Vector2.ZERO, level_size)
	_sprite(self, Kit.image("interior" + variant + "_e"), whole, Kit.material("emision", {"fuerza": 0.6}))


func _rect(parent: Node, at: Vector2, size: Vector2, look: Material, z: int = 0) -> ColorRect:
	var rect := ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.position = at
	rect.size = size
	rect.material = look
	rect.z_index = z
	parent.add_child(rect)
	return rect


func _sprite(parent: Node, image: Texture2D, box: Rect2, look: Material) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.texture = image
	sprite.centered = false
	sprite.position = box.position
	sprite.scale = box.size / image.get_size()
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	sprite.material = look
	parent.add_child(sprite)
	return sprite


func _parallax(factor: Vector2, width: float) -> Parallax2D:
	var layer := Parallax2D.new()
	layer.scroll_scale = factor
	layer.repeat_size = Vector2(width, 0.0)
	layer.repeat_times = 3
	add_child(layer)
	return layer


func _sky() -> void:
	var layer := _parallax(Vector2(0.06, 0.25), 0.0)
	var size := Vector2(4200, 1500)
	_rect(layer, Vector2(-600, -200), size, Kit.material("cielo", {"tam": size}))


func _far(name: String, factor: Vector2, size: Vector2, top: float, air: Color,
		haze: Color, detail: float) -> void:
	var layer := _parallax(factor, size.x)
	_sprite(layer, Kit.image(name), Rect2(Vector2(0, top), size), Kit.material("lejos", {
		"aire": air, "bruma": haze, "detalle": detail, "emision": Kit.image(name + "_e")}))
	_sprite(layer, Kit.image(name + "_g"), Rect2(Vector2(0, top), size),
		Kit.material("emision", {"fuerza": 0.55}))
	if name == "lejos1":
		for tip in FLARES:
			var flame := Vector2(120, 160)
			_rect(layer, Vector2(tip.x - 60.0, top + tip.y - 150.0), flame,
				Kit.material("llama", {"tam": flame}))

	# Debajo de la planta no hay cielo: hay más niebla.
	var fill := ColorRect.new()
	fill.color = haze
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.position = Vector2(0, top + size.y - 1.0)
	fill.size = Vector2(size.x, 500)
	fill.material = CanvasItemMaterial.new()
	(fill.material as CanvasItemMaterial).light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	layer.add_child(fill)
	var fog := Vector2(size.x, 330)
	_rect(layer, Vector2(0, top + size.y - 300.0), fog, Kit.material("niebla", {
		"tam": fog, "color": haze.lightened(0.12), "fuerza": 0.75}))


## La capa que sostiene al mapa, en tramos: ver el límite de luces en [BlockSkin].
func _structures() -> void:
	var image := Kit.lit("media" + variant)
	var look := Kit.material("pixel", {"tinte": Color(0.8, 0.84, 0.9)})
	var ratio := image.get_width() / level_size.x
	var x := 0.0
	while x < level_size.x:
		var width := minf(CHUNK, level_size.x - x)
		for y: float in [0.0, level_size.y * 0.5]:
			_piece(image, Rect2(x, y, width, level_size.y * 0.5), ratio, look)
		x += CHUNK

	var whole := Rect2(Vector2.ZERO, level_size)
	_sprite(self, Kit.image("media" + variant + "_e"), whole, Kit.material("emision", {"fuerza": 0.8}))
	_sprite(self, Kit.image("media" + variant + "_g"), whole, Kit.material("emision", {"fuerza": 0.5}))


## El pedazo de una imagen del tamaño del mapa que cae en [param box].
func _piece(image: Texture2D, box: Rect2, ratio: float, look: Material) -> void:
	var piece := Sprite2D.new()
	piece.texture = image
	piece.region_enabled = true
	piece.region_rect = Rect2(box.position * ratio, box.size * ratio)
	piece.centered = false
	piece.position = box.position
	piece.scale = Vector2.ONE / ratio
	piece.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	piece.material = look
	add_child(piece)


func _floor_fog() -> void:
	_rect(self, Vector2(0, FLOOR_Y - 230.0), Vector2(level_size.x, 230), Kit.material("niebla", {
		"tam": Vector2(level_size.x, 230), "color": Color(0.1, 0.19, 0.23), "fuerza": 0.28}))


func _air() -> void:
	var x := 0.0
	while x < level_size.x:
		for y: float in [0.0, 400.0, 800.0]:
			var size := Vector2(minf(CHUNK, level_size.x - x), minf(400.0, FLOOR_Y - y))
			_rect(self, Vector2(x, y), size, Kit.material("aire", {"tam": size, "origen": Vector2(x, y)}))
		x += CHUNK


func _lamps() -> void:
	var level := get_parent()
	if level == null or not level.has_method(&"lights"):
		return

	for light: PointLight2D in level.call(&"lights"):
		var on_floor := light.position.y > FLOOR_Y - 60.0
		var name := "bollard" if on_floor else "lamp"
		var size := Vector2(48, 40) if on_floor else Vector2(48, 62)
		var bulb := Vector2(24, 20) if on_floor else Vector2(24, 22)
		var box := Rect2(light.position - bulb, size)
		_sprite(self, Kit.lit(name), box, Kit.pixel_material())
		var tone := Kit.material("emision", {"fuerza": 1.0, "tinte": light.color.lerp(Color.WHITE, 0.45)})
		_sprite(self, Kit.image(name + "_e"), box, tone)
		var glow := _sprite(self, Kit.image(name + "_g"), box.grow(GLOW_PAD),
			Kit.material("emision", {"fuerza": 1.0, "tinte": light.color}))
		glow.name = "Glow_" + light.name


func _steam(spot: Vector3) -> void:
	var puff := GPUParticles2D.new()
	puff.position = Vector2(spot.x, spot.y)
	puff.amount = 26
	puff.lifetime = 2.6
	puff.preprocess = 3.0
	puff.randomness = 0.4
	puff.visibility_rect = Rect2(-160, -260, 320, 320)

	var dot := GradientTexture2D.new()
	dot.width = 24
	dot.height = 24
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(1.0, 0.5)
	var ring := Gradient.new()
	# Escalones y no degradé: un vapor aerografiado al lado de pixel art se nota.
	ring.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	ring.offsets = PackedFloat32Array([0.0, 0.4, 0.68, 0.92])
	ring.colors = PackedColorArray([Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.55),
		Color(1, 1, 1, 0.25), Color(1, 1, 1, 0)])
	dot.gradient = ring
	puff.texture = dot

	var motion := ParticleProcessMaterial.new()
	motion.direction = Vector3(spot.z, -0.35, 0)
	motion.spread = 9.0
	motion.initial_velocity_min = 55.0
	motion.initial_velocity_max = 90.0
	motion.damping_min = 22.0
	motion.damping_max = 34.0
	motion.gravity = Vector3(10, -26, 0)
	motion.scale_min = 0.7
	motion.scale_max = 1.1
	var grow := Curve.new()
	grow.max_value = 4.0
	grow.add_point(Vector2(0, 0.35))
	grow.add_point(Vector2(1, 3.2))
	var grow_texture := CurveTexture.new()
	grow_texture.curve = grow
	motion.scale_curve = grow_texture
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.15, 1.0])
	fade.colors = PackedColorArray([Color(0.6, 0.72, 0.76, 0.0), Color(0.6, 0.72, 0.76, 0.22),
		Color(0.4, 0.52, 0.58, 0.0)])
	var fade_texture := GradientTexture1D.new()
	fade_texture.gradient = fade
	motion.color_ramp = fade_texture
	puff.process_material = motion
	add_child(puff)


func _wet_floor() -> void:
	var x := 0.0
	while x < level_size.x:
		var size := Vector2(minf(CHUNK, level_size.x - x), WET_HEIGHT)
		_rect(self, Vector2(x, FLOOR_Y), size, Kit.material("charco", {
			"tam": size, "origen_x": x}), Z_WET)
		x += CHUNK


func _rain(z: int, at: Vector2, size: Vector2, column: float, strength: float, length: float,
		speed: float, density: float) -> void:
	_rect(self, at, size, Kit.material("lluvia", {
		"tam": size, "columna": column, "fuerza": strength, "largo": length,
		"velocidad": speed, "densidad": density}), z)
