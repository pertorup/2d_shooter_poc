extends Node2D
## Una granada en el aire o en el piso. Acá está lo que se ve y se escucha: el recorrido
## es de vuelo.gd, y cuándo explota y a quién le pega lo decide granada_world.gd.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")
const Vuelo := preload("res://scripts/granadas/vuelo.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")
const Llamas := preload("res://scripts/fuego/llamas.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")

const EMBER := Color("#ff4a2a")

## Un golpe más flojo que esto no suena.
const LOUD: float = 130.0

var who: int = 0
var kind: int = Tipos.FRAG

## Ya pegó contra algo y es de las que se rompen. Dónde, y contra qué superficie.
var broken: bool = false
var broke_on: Vector2 = Vector2.ZERO

## Lo pone el servidor en las que se rompen: (de, a) -> si en ese tramo le dio a alguien.
var strikes: Callable = Callable()
var vuelo: Vuelo

## Último tick ya simulado, y en cuál explota.
var tick: int = 0
var ends: int = 0

var _from: Vector2
var _spin: float = 0.0
var _phase: float = 0.0
var _glow: Brillo = null
var _rag: Llamas = null


func _ready() -> void:
	# Por delante de la gente: es algo de lo que hay que escaparse.
	z_index = 6
	position = vuelo.at
	_from = vuelo.at
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	# Sin iluminar: en un rincón oscuro tiene que verse igual.
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = plain
	_glow = Brillo.new()
	add_child(_glow)
	if kind == Tipos.MOLOTOV:
		_rag = Llamas.new()
		_rag.setup(Vector2(22, 30))
		_rag.loosen(1.0)
		_rag.burn(1.0)
		add_child(_rag)


## Simula hasta [param now]. De a varios ticks es una que llegó tarde: esos no suenan.
func advance(now: int, space: PhysicsDirectSpaceState2D) -> void:
	var late := now - tick > 1
	while tick < mini(now, ends) and not broken:
		_from = vuelo.at
		vuelo.step(space, NetworkTime.ticktime)
		tick += 1
		if kind == Tipos.MOLOTOV:
			if strikes.is_valid() and strikes.call(self, _from, vuelo.at):
				broken = true
			elif vuelo.normal != Vector2.ZERO:
				broken = true
				broke_on = vuelo.normal
			# Lo que sigue es el fuego, y ese lo manda el servidor.
			visible = not broken
			continue
		if vuelo.knock > LOUD and not late:
			AUDIO.play(get_parent(), vuelo.at, AUDIO.LOOT, &"granada_rebote", {},
				lerpf(-9.0, 0.0, clampf(vuelo.knock / 700.0, 0.0, 1.0)))
	if tick >= ends or broken:
		_from = vuelo.at


func _process(delta: float) -> void:
	position = _from.lerp(vuelo.at, clampf(NetworkTime.tick_factor, 0.0, 1.0))
	_spin += vuelo.speed.x * delta * 0.045

	if kind == Tipos.MOLOTOV:
		_rag.position = Vector2(0, -8).rotated(_spin)
		_glow.shine(Color("#ff9a3c"), 44.0 + 6.0 * sin(NetworkTime.tick * 0.7), 0.6)
		queue_redraw()
		return

	# Titila cada vez más rápido: es lo que dice cuánto falta.
	var left := maxf(0.0, (ends - NetworkTime.tick) * NetworkTime.ticktime)
	_phase += delta * lerpf(9.0, 2.5, clampf(left / 1.8, 0.0, 1.0))
	var lit := fmod(_phase, 1.0) < 0.5
	_glow.shine(EMBER, 40.0 if lit else 26.0, 0.75 if lit else 0.25)
	queue_redraw()


func _draw() -> void:
	draw_set_transform(Vector2.ZERO, _spin)
	var art := Kit.image(Tipos.ALL[kind]["art"])
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(-size * 0.5, size), false)
	if kind == Tipos.FRAG and fmod(_phase, 1.0) < 0.5:
		draw_circle(Vector2(0, -3), 2.0, Color("#ffd9c8"))
