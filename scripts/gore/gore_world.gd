extends Node2D
## La sangre y los cuerpos de la partida, vistos desde esta máquina.
##
## El servidor avisa dos cosas —le pegaron a alguien, alguien murió y de qué— y todo lo
## demás se resuelve acá, sin volver a consultar a nadie. Ver `Game.play_wound` y
## `Game.play_death`.
##
## [b]Lo que deja cada uno se limpia cuando ese jugador vuelve a la vida[/b], no con un
## reloj: por eso todo está anotado por víctima.

const Gore := preload("res://scripts/gore/gore.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")
const Manchado := preload("res://scripts/gore/manchado.gd")
const Manchas := preload("res://scripts/gore/manchas.gd")
const Gotas := preload("res://scripts/gore/gotas.gd")
const Cadaver := preload("res://scripts/gore/cadaver.gd")

## Por encima del escenario; los personajes empiezan más arriba (`Parts.RIG_Z_BASE`).
const STAIN_Z: int = 1
const BODY_Z: int = 2
const DROP_Z: int = 20

## Hasta cuánto puede diferir lo que se veía del lugar que dice el servidor. Más que
## esto es que el personaje ya saltó a su punto de aparición, y manda el servidor.
const TRUST_DRAWN: float = 96.0

var _drops: Gotas = null
var _stains: Dictionary = {}
var _bodies: Dictionary = {}
var _was_enabled: bool = true


func _ready() -> void:
	if not Presentation.enabled():
		set_process(false)
		return

	_was_enabled = Gore.enabled()
	_drops = Gotas.new()
	_drops.z_index = DROP_Z
	_drops.landed.connect(_on_landed)
	add_child(_drops)


func _process(_delta: float) -> void:
	# Apagarlo en medio de la partida limpia lo que ya había.
	if _was_enabled == Gore.enabled():
		return

	_was_enabled = Gore.enabled()
	if not _was_enabled:
		clear_all()


static func active() -> bool:
	return Presentation.enabled() and Gore.enabled()


## Un golpe que no mató. [param offset] es dónde pegó, medido desde el centro del cuerpo.
func wound(player: Player, offset: Vector2, direction: Vector2, amount: int, headshot: bool) -> void:
	# A quien no se ve tampoco se le ve la sangre: lo delataría detrás de una pared.
	if not active() or player.dead or not player.is_seen():
		return

	var at := player.drawn_position() + _onto_body(offset)
	var victim := player.name.to_int()
	var drops := clampi(4 + int(amount * 0.4), 5, 18) + (8 if headshot else 0)
	# La mayor parte sale por la espalda, siguiendo a la bala.
	_drops.burst(victim, at, direction, drops, 1.0, 90.0, 400.0)
	_drops.burst(victim, at, -direction, ceili(drops * 0.35), 1.7, 40.0, 190.0)
	player.stain(at, clampf(3.0 + amount * 0.08, 3.5, 7.0))


## Una muerte. Devuelve el cadáver, o null si no había de quién copiarlo.
func death(player: Player, at: Vector2, how: int, offset: Vector2, direction: Vector2) -> Node2D:
	if not active() or player == null:
		return null

	var drawn := player.drawn_position()
	var move := Vector2.ZERO if drawn.distance_to(at) <= TRUST_DRAWN else at - drawn
	var victim := player.name.to_int()
	var hit := drawn + _onto_body(offset)
	player.stain(hit, 5.0)

	var parts := player.body_snapshot()
	if parts.is_empty():
		return null
	for part in parts:
		part["matrix"] = Transform2D(0.0, move) * (part["matrix"] as Transform2D)
		part["center"] += move
		part["joint"] += move

	_drop_body(victim)
	var body := Cadaver.new()
	body.z_index = BODY_Z
	add_child(body)
	# En la grilla del escenario, para que sus píxeles caigan parejos con los del piso.
	body.global_position = ((drawn + move) / 2.0).round() * 2.0
	body.bled.connect(func(
		from: Vector2, toward: Vector2, amount: int, spread: float, slow: float, fast: float
	) -> void: _drops.burst(victim, from, toward, amount, spread, slow, fast))
	body.settled.connect(func(where: Vector2) -> void: _stains_of(victim).add_pool(where))
	body.setup(
		parts, player.take_blood(), Player.color_for_peer(victim), how,
		hit + move, direction, player.velocity if move == Vector2.ZERO else Vector2.ZERO
	)
	_bodies[victim] = body
	return body


## Limpia lo que dejó un jugador.
func clear(victim: int) -> void:
	_drop_body(victim)
	if _stains.has(victim):
		(_stains[victim] as Node).queue_free()
		_stains.erase(victim)


func clear_all() -> void:
	for victim: int in _bodies.keys() + _stains.keys():
		clear(victim)
	if _drops != null:
		_drops.clear()


func body_of(victim: int) -> Node2D:
	return _bodies.get(victim)


func stain_count(victim: int) -> int:
	return (_stains[victim] as Manchas).count() if _stains.has(victim) else 0


func _drop_body(victim: int) -> void:
	if _bodies.has(victim):
		(_bodies[victim] as Cadaver).leave()
		_bodies.erase(victim)


func _on_landed(victim: int, at: Vector2, normal: Vector2, big: bool) -> void:
	_stains_of(victim).add(at, normal, big)


func _stains_of(victim: int) -> Manchas:
	if not _stains.has(victim):
		var made := Manchas.new()
		made.z_index = STAIN_Z
		add_child(made)
		_stains[victim] = made

	return _stains[victim]


## El impacto se resuelve contra la caja, que es más ancha que el dibujo: sin esto la
## sangre saldría del aire, al lado del cuerpo.
static func _onto_body(offset: Vector2) -> Vector2:
	return Vector2(clampf(offset.x, -7.0, 7.0), clampf(offset.y, -21.0, 21.0))
