extends Node2D
## Un fuego en el escenario: qué pedazos arden, hasta cuándo y cómo se ve.

const Llamas := preload("res://scripts/fuego/llamas.gd")
const Flash := preload("res://scripts/muzzle_flash.gd")
const JetpackRig := preload("res://scripts/jetpack_rig.gd")
const LOOP := preload("res://audio/loop/fuego.wav")

const CELL: float = 16.0
## Hasta dónde quema cada pedazo, medido desde la superficie.
const FLOOR_REACH: float = 30.0
const WALL_REACH: float = 16.0

const TALL: float = 72.0
const WIDE: float = 44.0
## Cuánto mide la de un lanzallamas al lado de una molotov.
const SMALL: float = 0.62
const GROW_SECONDS: float = 0.25
const FADE_SECONDS: float = 1.2

const HEARING: float = 900.0
const LOUD_DB: float = -9.0

var who: int = 0
## Un pedazo corto del lanzallamas: más bajo, con poca luz y callado.
var small: bool = false
## (x, y, lado): lado es 0 en el piso, y en una pared, para dónde mira.
var cells: PackedVector3Array
var born: int = 0
var ends: int = 0
var area: Rect2

var _rects: Array[Rect2] = []
var _flames: Array[Llamas] = []
var _smoke: Array[CPUParticles2D] = []
var _light: PointLight2D = null
var _voice: AudioStreamPlayer2D = null
var _phase: float = randf() * 10.0


func _ready() -> void:
	for cell in cells:
		var rect := Rect2(cell.x - CELL * 0.5, cell.y - FLOOR_REACH, CELL, FLOOR_REACH)
		if cell.z != 0.0:
			rect = Rect2(cell.x if cell.z > 0.0 else cell.x - WALL_REACH, cell.y - CELL * 0.5, WALL_REACH, CELL)
		area = rect if _rects.is_empty() else area.merge(rect)
		_rects.append(rect)

	# Detrás de la gente y de los cuerpos: adentro del fuego se tiene que ver quién está.
	z_index = 1
	set_process(Presentation.enabled())
	if Presentation.enabled():
		_dress()


func touches(body: Rect2) -> bool:
	if not area.intersects(body):
		return false
	for rect in _rects:
		if rect.intersects(body):
			return true

	return false


func near(where: Vector2, distance: float) -> bool:
	return area.get_center().distance_to(where) < distance + FLOOR_REACH * 0.5


## Una cortina por tramo seguido, y no una por pedazo: si no, se ven los cortes.
func _dress() -> void:
	var sorted := Array(cells)
	sorted.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		if a.z != b.z:
			return a.z < b.z
		if a.z == 0.0:
			return a.x < b.x if absf(a.y - b.y) < 1.0 else a.y < b.y
		return a.y < b.y)
	var from := 0
	for i in range(1, sorted.size() + 1):
		if i < sorted.size() and _follows(sorted[i - 1], sorted[i]):
			continue
		_curtain(sorted[from], sorted[i - 1])
		from = i

	_light = PointLight2D.new()
	_light.texture = Flash.light_texture()
	_light.texture_scale = maxf(area.size.x, 60.0 if small else 120.0) * 2.6 / float(Flash.LIGHT_TEXTURE_SIZE)
	_light.color = Color(1.0, 0.56, 0.22)
	_light.height = 40.0
	_light.position = area.get_center()
	add_child(_light)

	if Presentation.extras() and not small:
		JetpackRig._make_loop(LOOP)
		_voice = AudioStreamPlayer2D.new()
		_voice.stream = LOOP
		_voice.max_distance = HEARING
		_voice.attenuation = 1.3
		_voice.position = area.get_center()
		add_child(_voice)


static func _follows(a: Vector3, b: Vector3) -> bool:
	if a.z != b.z:
		return false
	if a.z == 0.0:
		return absf(a.y - b.y) < 1.0 and b.x - a.x < CELL * 1.5
	return absf(a.x - b.x) < 1.0 and b.y - a.y < CELL * 1.5


func _curtain(first: Vector3, last: Vector3) -> void:
	var flames := Llamas.new()
	if first.z == 0.0:
		var wide := last.x - first.x + CELL * 2.0
		flames.position = Vector2((first.x + last.x) * 0.5, first.y)
		flames.setup(Vector2(wide, TALL * (SMALL if small else 1.0)))
		_add_smoke(flames.position, wide)
	else:
		flames.position = Vector2(first.x, (first.y + last.y) * 0.5)
		flames.setup(Vector2(WIDE * (SMALL if small else 1.0), last.y - first.y + CELL * 2.5), first.z)
	add_child(flames)
	_flames.append(flames)


func _add_smoke(at: Vector2, wide: float) -> void:
	var smoke := CPUParticles2D.new()
	smoke.position = at - Vector2(0, 40)
	smoke.amount = clampi(int(wide / 14.0), 3, 16)
	smoke.lifetime = 1.5
	smoke.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	smoke.emission_rect_extents = Vector2(wide * 0.4, 4)
	smoke.direction = Vector2.UP
	smoke.spread = 14.0
	smoke.gravity = Vector2(0, -36)
	smoke.initial_velocity_min = 16.0
	smoke.initial_velocity_max = 46.0
	smoke.scale_amount_min = 4.0
	smoke.scale_amount_max = 9.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.16, 0.13, 0.12, 0.34))
	ramp.set_color(1, Color(0.2, 0.2, 0.22, 0.0))
	smoke.color_ramp = ramp
	add_child(smoke)
	_smoke.append(smoke)


func _process(delta: float) -> void:
	_phase += delta
	var age := (NetworkTime.tick - born) * NetworkTime.ticktime
	var left := (ends - NetworkTime.tick) * NetworkTime.ticktime
	var strength := clampf(age / GROW_SECONDS, 0.0, 1.0) * clampf(left / FADE_SECONDS, 0.0, 1.0)
	for flames in _flames:
		flames.burn(strength)
	for smoke in _smoke:
		smoke.emitting = left > 1.0
	_light.energy = strength * (0.45 if small else 1.0) * (1.9 + 0.2 * sin(_phase * 17.0) + 0.12 * sin(_phase * 29.0))

	if _voice != null:
		_voice.volume_db = LOUD_DB + linear_to_db(maxf(strength, 0.001))
		# Godot corta solo a las que quedan lejos, así que al acercarse hay que volver a
		# prenderla. Ver la nota de `playing` en jetpack_rig.gd.
		var camera := get_viewport().get_camera_2d()
		if not _voice.playing and camera != null and (
			camera.get_screen_center_position().distance_to(_voice.global_position) < HEARING * 0.95
		):
			_voice.play(randf() * LOOP.get_length())
