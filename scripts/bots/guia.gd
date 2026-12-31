extends RefCounted
## Lleva a un bot de un piso a otro siguiendo las [Rutas]. Una por bot.
##
## Solo toca el input, igual que los dedos de una persona: el bot no hace nada que un
## jugador no pueda hacer.

const Rutas := preload("res://scripts/bots/rutas.gd")

enum { WALK, FLY, CLIMB }

## Cuánto se le aguanta a un tramo antes de darlo por fallado, en ticks.
const PATIENCE: int = 420
const REPLAN: int = 30

## Cuánto se encarece un enlace que falló, en ticks.
const MISS_COST: float = 120.0

var _link: Dictionary = {}
var _phase: int = WALK
var _since: int = 0
var _goal: int = -1
var _next_plan: int = 0


## Si está en el aire o en una escalera: ahí no se puede cambiar de idea.
func busy() -> bool:
	return _phase != WALK


func reset() -> void:
	_link = {}
	_phase = WALK


## Maneja este tick rumbo al piso [param goal]. Devuelve false si no hay cómo, o ya está.
func drive(input: Node, player: Player, routes: Rutas, goal: int) -> bool:
	var tick := NetworkTime.tick
	if busy():
		_carry_on(input, player, routes, tick)
		return true

	if not player.is_on_floor():
		return false

	var here := routes.floor_under(player.position)
	if here == -1 or here == goal:
		reset()
		return false

	if _link.is_empty() or goal != _goal or tick >= _next_plan:
		_goal = goal
		_next_plan = tick + REPLAN
		_link = routes.next_link(here, player.position.x, goal)
		if _link.is_empty():
			return false

	var off: float = _link["x"] - player.position.x
	input.jump = false
	input.crouch = false
	# Frena llegando: el salto está calculado desde parado.
	input.movement = clampf(off / 35.0, -1.0, 1.0)
	if absf(off) > 5.0 or absf(player.velocity.x) > 40.0:
		return true

	_since = tick
	_phase = CLIMB if _link["ladder"] else FLY
	_carry_on(input, player, routes, tick)
	return true


func _carry_on(input: Node, player: Player, routes: Rutas, tick: int) -> void:
	var elapsed := tick - _since
	input.jump = false
	input.crouch = false
	if elapsed > PATIENCE or player.dead:
		reset()
		return

	if _phase == CLIMB:
		input.movement = 0.0
		input.up = true
		# Arriba de todo la escalera frena: es el momento de bajarse para el costado.
		if elapsed > 10 and (not player.on_ladder or is_zero_approx(player.velocity.y) or player.position.y <= _top(player) + 1.0):
			input.up = false
			input.movement = _link["side"]
			_phase = FLY
			_since = tick - 4
			_link = _link.duplicate()
			_link["jump"] = false
			_link["release"] = 40
		return

	input.jump = elapsed == 0 and _link["jump"]
	input.movement = _link["side"] if elapsed >= _link["delay"] and elapsed < _link["release"] else 0.0
	# Al caer caminando sigue apoyado un rato: hasta el borde.
	if elapsed > 5 and player.is_on_floor():
		if _link["jump"] or _link["ladder"] or absf(player.position.x - _link["x"]) > 60.0:
			if not _link["ladder"] and routes.floor_under(player.position) != _link["to"]:
				# Cayó en otro lado. Que la próxima vez convenga menos, o repetiría el error
				# para siempre: el cálculo y la física difieren en algún borde.
				_link["cost"] += MISS_COST
			reset()


func _top(player: Player) -> float:
	for zone: Rect2 in player._ladders:
		if zone.has_point(player.position):
			return zone.position.y + 24.0
	return -INF
