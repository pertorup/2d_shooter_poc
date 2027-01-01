extends Node2D
## El chorro del lanzallamas que se ve y se escucha. No quema a nadie: las que queman son
## las llamaradas de bullet.gd, que viajan a la misma velocidad y se abren igual.
##
## Hay uno por personaje y dura mientras lo use. Vive en el mundo y no en la mano: lo que ya
## salió sigue su camino aunque el que tira se dé vuelta.

const SHADER := preload("res://scripts/fuego/llamarada.gdshader")
const Flash := preload("res://scripts/muzzle_flash.gd")
const JetpackRig := preload("res://scripts/jetpack_rig.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")
const LOOP := preload("res://audio/loop/lanzallamas.wav")

## Bocanadas por segundo. Menos que esto y cerca del caño se ven los huecos.
const RATE: float = 48.0
const WOBBLE: float = 0.07

## Cuánto sigue saliendo después de la última llamarada: las de un rival no llegan parejas.
const HOLD: float = 0.16

## Lo que tarda en deshacerse contra una pared.
const SPLASH: float = 0.16

## Cuánto más grande que lo que quema se dibuja: el borde es humo.
const SHOWN: float = 1.35

const LIGHT_ENERGY: float = 1.5
const HEARING: float = 1300.0
const LOUD_DB: float = -5.0

class Puff:
	var at: Vector2
	var aim: Vector2
	var gone: float = 0.0
	## Dónde choca, o más que el alcance si no choca.
	var wall: float = INF
	var splash: float = 0.0
	var seed: float = randf()

static var _white: ImageTexture = null

var _player: Player = null
var _rig: PlayerRig = null
var _puffs: Array[Puff] = []
var _left: float = 0.0
var _owed: float = 0.0
var _speed: float = 760.0
var _range: float = 270.0
var _radius: float = 28.0
var _light: PointLight2D = null
var _voice: AudioStreamPlayer2D = null
var _level: float = 0.0


func setup(player: Player, rig: PlayerRig) -> void:
	_player = player
	_rig = rig


func _ready() -> void:
	z_index = 8
	var look := ShaderMaterial.new()
	look.shader = SHADER
	material = look
	if _white == null:
		var dot := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		dot.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(dot)

	_light = PointLight2D.new()
	_light.texture = Flash.light_texture()
	_light.texture_scale = 3.4
	_light.color = Color(1.0, 0.56, 0.22)
	_light.height = 40.0
	_light.energy = 0.0
	add_child(_light)

	if Presentation.extras():
		JetpackRig._make_loop(LOOP)
		_voice = AudioStreamPlayer2D.new()
		_voice.stream = LOOP
		_voice.max_distance = HEARING
		_voice.attenuation = 1.2
		add_child(_voice)


## Salió una llamarada de [param def].
func feed(def: Dictionary) -> void:
	if _left <= 0.0:
		_owed = 1.0
		if Presentation.extras():
			AUDIO.play(get_parent(), _player.global_position, AUDIO.SHOT, AUDIO.FIRE, def)
	_left = HOLD
	_speed = def["bullet_speed"]
	_range = def["bullet_range"]
	_radius = def["flame_radius"]


func is_on() -> bool:
	return _left > 0.0


func _process(delta: float) -> void:
	var there := is_instance_valid(_player) and not _player.is_queued_for_deletion()
	if not there or _player.dead or _player.weapon_def()["flame_radius"] <= 0.0:
		_left = 0.0
	_left = maxf(0.0, _left - delta)

	for puff in _puffs:
		_advance(puff, delta)
	_puffs = _puffs.filter(func(p: Puff) -> bool: return p.gone < _range and p.splash < SPLASH)

	if is_on():
		_owed = minf(_owed + delta * RATE, 8.0)
		while _owed >= 1.0:
			_owed -= 1.0
			# Las que tocaban a mitad del cuadro ya avanzaron: si no, salen amontonadas.
			_spit(_owed / RATE)
	_glow(delta)
	queue_redraw()
	if not there and _puffs.is_empty() and _level <= 0.0:
		queue_free()


func _spit(late: float) -> void:
	var mouth := _rig.muzzle_position()
	var puff := Puff.new()
	puff.aim = _player.input.aim.rotated(randf_range(-WOBBLE, WOBBLE))
	puff.at = mouth
	# Desde el cuerpo: con el caño metido en una pared, no sale del otro lado.
	var from := _player.drawn_position()
	var hit := get_world_2d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters2D.create(from, mouth + puff.aim * _range, Surface.WORLD_LAYER)
	)
	if not hit.is_empty():
		puff.wall = maxf(0.0, from.distance_to(hit["position"]) - from.distance_to(mouth))
	_advance(puff, late)
	_puffs.append(puff)


func _advance(puff: Puff, delta: float) -> void:
	if puff.gone >= puff.wall:
		puff.splash += delta
		return
	puff.gone = minf(puff.gone + _speed * delta, puff.wall)


func _glow(delta: float) -> void:
	_level = move_toward(_level, 1.0 if is_on() else 0.0, delta * 7.0)
	_light.energy = _level * LIGHT_ENERGY * randf_range(0.88, 1.0)
	if _level > 0.0 and is_instance_valid(_player):
		_light.position = _player.drawn_position() + _player.input.aim * (40.0 + _range * 0.45)
	if _voice == null:
		return
	_voice.position = _light.position
	_voice.volume_db = LOUD_DB + linear_to_db(maxf(_level, 0.001)) + AUDIO.muffle_db(self, _light.position)
	if _level <= 0.0:
		_voice.stop()
	elif not _voice.playing:
		var camera := get_viewport().get_camera_2d()
		if camera != null and camera.get_screen_center_position().distance_to(_light.position) < HEARING * 0.95:
			_voice.play(randf() * LOOP.get_length())


## Las viejas primero: lo más caliente queda arriba.
func _draw() -> void:
	for puff in _puffs:
		var spent := puff.gone / _range
		var size := Bullet.flame_size(spent, _radius) * SHOWN
		var life := maxf(spent, puff.splash / SPLASH)
		size *= 1.0 + puff.splash / SPLASH * 0.6
		var side := minf(ceilf(size) * 2.0, 126.0)
		var at := ((puff.at + puff.aim * puff.gone) * 0.5).round() * 2.0
		draw_texture_rect(
			_white, Rect2(at - Vector2.ONE * side * 0.5, Vector2.ONE * side), false,
			Color(life, puff.seed, side / 128.0)
		)
