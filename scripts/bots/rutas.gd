extends RefCounted
## Por dónde se pasa en un escenario: qué pisos hay y cómo se va de uno a otro.
##
## [b]Se calcula solo, del mapa tal como está.[/b] No hay nada que marcar a mano: mover una
## plataforma en el editor cambia las rutas. Se tiran saltos de mentira desde cada piso y
## se anota dónde caen, con las mismas cuentas que el personaje pero contra rectángulos:
## así puede correr en otro hilo, que el servidor no tiene un milisegundo de sobra.
##
## Mientras no terminó, [method of] devuelve null y los bots andan como antes.
##
## Un "piso" es un tramo donde se puede estar parado: el suelo con un contenedor encima son
## dos, uno a cada lado.

const BODY := Vector2(32, 48)
const STEP: float = 1.0 / 60.0

## Cada cuánto se prueba un despegue, y cuánto se le puede errar al punto.
const EVERY: float = 16.0
const SLOP: float = 8.0

const DELAYS: Array[int] = [0, 10, 20, 30]
const RELEASES: Array[int] = [12, 24, 200]
const FLIGHT: int = 130

## Cuánto puede haber entre una escalera y el borde al que lleva.
const LADDER_REACH: float = 50.0

## Cada enlace: `{to, x, side, delay, release, jump, ladder, land, cost}`. `x` es dónde
## pararse; `side`, para dónde ir después de `delay` ticks y hasta `release`.
var links: Array[Array] = []

## Los pisos: `position` es la esquina de arriba a la izquierda y `size.x` el largo.
var floors: Array[Rect2] = []

var _solids: Array[Rect2] = []
var _ladders: Array[Rect2] = []
var _speed: float
var _jump: float
var _gravity: float
var _accel: float
var _friction: float
var _stop: bool = false

static var _known: Dictionary = {}
static var _task: int = -1
static var _working: RefCounted = null
static var _current: int = 0


# ---------------------------------------------------------------------------
# Pedirlas.
# ---------------------------------------------------------------------------

## Empieza a calcular las de [param level], si no se conocen. Solo la llama el servidor.
static func prepare(level: Node) -> void:
	var made: RefCounted = new()
	made._read(level)
	_current = hash([made._solids, made._ladders, made._jump, made._speed, made._gravity])
	if _known.has(_current):
		return

	stop()
	_known[_current] = made
	_working = made
	_task = WorkerThreadPool.add_task(made._build, false, "rutas de los bots")


## Las del escenario puesto, o null si todavía no están.
static func ready() -> RefCounted:
	if _task != -1:
		if not WorkerThreadPool.is_task_completed(_task):
			return null
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_working = null
	return _known.get(_current)


## Corta el cálculo en curso. Sin esto, cerrar el juego espera a que termine.
static func stop() -> void:
	if _task == -1:
		return
	_working._stop = true
	WorkerThreadPool.wait_for_task_completion(_task)
	if _working.links.size() < _working.floors.size() or _working.floors.is_empty():
		_known.erase(_known.find_key(_working))
	_task = -1
	_working = null


## Para las pruebas: ahora, y en este hilo.
static func build_now(level: Node) -> RefCounted:
	var made: RefCounted = new()
	made._read(level)
	made._build()
	return made


# ---------------------------------------------------------------------------
# Usarlas.
# ---------------------------------------------------------------------------

## En qué piso está, o sobre cuál va a caer, un cuerpo con centro en [param at]. -1 si ninguno.
func floor_under(at: Vector2) -> int:
	var best := -1
	var feet := at.y + BODY.y * 0.5 - 6.0
	for i in floors.size():
		var span := floors[i]
		if at.x < span.position.x - 16.0 or at.x > span.end.x + 16.0 or span.position.y < feet:
			continue
		if best == -1 or span.position.y < floors[best].position.y:
			best = i
	return best


## El primer enlace del camino más corto, o vacío si no hay camino. [param from_x] importa:
## en un piso largo, la subida que conviene es la que queda cerca.
func next_link(from: int, from_x: float, to: int) -> Dictionary:
	if from == to or from < 0 or to < 0:
		return {}

	var cost: Dictionary = {from: 0.0}
	var at: Dictionary = {from: from_x}
	var first: Dictionary = {}
	var done: Dictionary = {}
	while true:
		var here := -1
		for i: int in cost:
			if not done.has(i) and (here == -1 or cost[i] < cost[here]):
				here = i
		if here == -1:
			return {}
		if here == to:
			return first[to]
		done[here] = true
		for link: Dictionary in links[here]:
			var total: float = cost[here] + absf(link["x"] - at[here]) / _speed * 60.0 + link["cost"]
			if total < cost.get(link["to"], INF):
				cost[link["to"]] = total
				at[link["to"]] = link["land"]
				first[link["to"]] = link if here == from else first[here]
	return {}


## Todos los pisos a los que se llega desde [param from].
func reachable(from: int) -> Array[int]:
	var seen: Array[int] = [from]
	var next := 0
	while next < seen.size():
		for link: Dictionary in links[seen[next]]:
			if not seen.has(link["to"]):
				seen.append(link["to"])
		next += 1
	return seen


# ---------------------------------------------------------------------------
# Calcularlas. Desde acá, nada toca la escena: corre en otro hilo.
# ---------------------------------------------------------------------------

func _read(level: Node) -> void:
	_speed = Tuning.speed
	_jump = Tuning.jump_velocity
	_gravity = Tuning.gravity
	_accel = Tuning.acceleration
	_friction = Tuning.friction
	for node in level.get_node("Geometry").get_children():
		if node is Node2D and "size" in node:
			_solids.append(Rect2(node.global_position - node.size * 0.5, node.size))
	for ladder: Node2D in level.ladders():
		_ladders.append(ladder.grab_rect())


func _build() -> void:
	for solid in _solids:
		_add_spans(solid)

	for i in floors.size():
		if _stop:
			return
		links.append(_links_from(i))

	for ladder in _ladders:
		_add_ladder(ladder)


func _add_spans(solid: Rect2) -> void:
	var top := solid.position.y
	# Arriba del techo del mapa no se está.
	if top < BODY.y:
		return
	var cuts: Array[Vector2] = []
	for other in _solids:
		var beside := other.end.x + BODY.x * 0.5 <= solid.position.x or other.position.x - BODY.x * 0.5 >= solid.end.x
		if other != solid and not beside and other.position.y < top and other.end.y > top - BODY.y:
			cuts.append(Vector2(other.position.x - BODY.x * 0.5, other.end.x + BODY.x * 0.5))
	cuts.sort()

	var from := solid.position.x
	for cut in cuts:
		if cut.x - from > 16.0:
			floors.append(Rect2(from, top, cut.x - from, 0))
		from = maxf(from, cut.y)
	if solid.end.x - from > 16.0:
		floors.append(Rect2(from, top, solid.end.x - from, 0))


func _links_from(index: int) -> Array:
	var span := floors[index]
	# Solo lo que un salto desde acá puede tocar.
	var near: Array[Rect2] = []
	var area := Rect2(span.position.x - 560.0, span.position.y - 260.0, span.size.x + 1120.0, 1500.0)
	for solid in _solids:
		if solid.intersects(area):
			near.append(solid)

	var best: Dictionary = {}
	var tries: Array[Array] = [[0, 200, false]]
	for delay in DELAYS:
		for release in RELEASES:
			if release > delay:
				tries.append([delay, release, true])

	var x := span.position.x + 6.0
	while x < span.end.x:
		if _stop:
			return []
		var close: Array[Rect2] = near.filter(func(r: Rect2) -> bool: return r.position.x < x + 560.0 and r.end.x > x - 560.0)
		for side: float in [-1.0, 1.0]:
			for how in tries:
				var landing := _fly(close, index, x, side, how[0], how[1], how[2])
				if landing.is_empty():
					continue
				var key := Vector2i(landing["to"], int(side))
				# De dos parecidos, el más corto; caminar y caer le gana a saltar.
				if best.has(key) and best[key]["cost"] <= landing["cost"]:
					continue
				# Tiene que salir también errándole un poco al punto: el bot no frena clavado.
				var firm := true
				for slip: float in [-SLOP, SLOP]:
					var again := _fly(close, index, clampf(x + slip, span.position.x, span.end.x), side, how[0], how[1], how[2])
					firm = firm and again.get("to", -1) == landing["to"]
				if firm:
					best[key] = {"to": landing["to"], "x": x, "side": side, "delay": how[0], "release": how[1],
						"jump": how[2], "ladder": false, "land": landing["x"], "cost": landing["cost"]}
		x += EVERY
	return best.values()


## Un vuelo. Devuelve `{to, x, cost}` si cae en otro piso.
func _fly(near: Array[Rect2], from: int, x: float, side: float, delay: int, release: int, jumps: bool) -> Dictionary:
	var box := Rect2(Vector2(x - BODY.x * 0.5, floors[from].position.y - BODY.y - 0.1), BODY)
	var velocity := Vector2(0.0, -_jump if jumps else 0.0)
	for tick in FLIGHT:
		var wanted := side * _speed if tick >= delay and tick < release else 0.0
		velocity.x = move_toward(velocity.x, wanted, (_friction if wanted == 0.0 else _accel) * STEP)
		if tick > 0 or not jumps:
			velocity.y += _gravity * STEP

		box.position.x += velocity.x * STEP
		for solid in near:
			if box.intersects(solid):
				box.position.x = solid.position.x - BODY.x - 0.1 if velocity.x > 0.0 else solid.end.x + 0.1
				velocity.x = 0.0

		var landed := false
		box.position.y += velocity.y * STEP
		for solid in near:
			if box.intersects(solid):
				landed = velocity.y > 0.0
				box.position.y = solid.position.y - BODY.y - 0.1 if landed else solid.end.y + 0.1
				velocity.y = 0.0

		if landed:
			var center := box.get_center()
			var to := floor_under(center)
			if to == from:
				if jumps:
					return {}
				continue
			if to == -1 or absf(floors[to].position.y - box.end.y) > 1.0:
				return {}
			return {"to": to, "x": center.x, "cost": float(tick) + (12.0 if jumps else 0.0)}
	return {}


func _add_ladder(zone: Rect2) -> void:
	var x := zone.get_center().x
	var bottom := -1
	var top := -1
	# La zona arranca un cuerpo y un poco más arriba de la superficie: ver ladder.gd.
	var surface := zone.position.y + BODY.y + 10.0
	for i in floors.size():
		var span := floors[i]
		if absf(span.position.y - zone.end.y) < 6.0 and x > span.position.x and x < span.end.x:
			bottom = i
		var gap := maxf(span.position.x - x, x - span.end.x)
		if absf(span.position.y - surface) < 8.0 and gap < LADDER_REACH:
			if top == -1 or gap < maxf(floors[top].position.x - x, x - floors[top].end.x):
				top = i
	if bottom == -1 or top == -1:
		return

	var side := signf(floors[top].get_center().x - x)
	links[bottom].append({"to": top, "x": x, "side": side, "delay": 0, "release": 200, "jump": false,
		"ladder": true, "land": x + side * 60.0, "cost": zone.size.y / Tuning.climb_speed * 60.0})
