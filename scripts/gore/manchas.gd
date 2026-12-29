extends Node2D
## La sangre que queda en el escenario por culpa de **un** jugador.
##
## Hay un nodo de estos por víctima, porque el suelo se limpia cuando esa víctima
## vuelve: con todas las manchas juntas habría que ir a buscar cuáles eran suyas.
##
## Se redibuja solo mientras algo gotea o se expande. Quieta, el motor repite lo que ya
## tiene y no cuesta nada.

const CELL: float = 2.0
const WORLD_LAYER: int = 1

## Techo de manchas por víctima. Quien pasa toda la partida sin morir va perdiendo las
## más viejas.
const MAX_STAINS: int = 260

## Cuánto tarda una gota en terminar de chorrear, y un charco en llegar a su ancho.
const DRIP_SECONDS: float = 2.2
const POOL_SECONDS: float = 2.6

const POOL_HALF: float = 26.0

const TONES: Array[Color] = [
	Color(0.62, 0.03, 0.05), Color(0.48, 0.02, 0.035), Color(0.74, 0.06, 0.07),
]


class Stain:
	var at: Vector2
	var width: float
	var drip: float
	var drip_x: float
	var tone: Color
	var born: float


class Pool:
	var at: Vector2
	var left: float
	var right: float
	var born: float


var _stains: Dictionary = {}
var _pools: Array[Pool] = []
var _now: float = 0.0
var _busy_until: float = 0.0


func count() -> int:
	return _stains.size() + _pools.size()


func _process(delta: float) -> void:
	_now += delta
	if _now <= _busy_until:
		queue_redraw()


## Una gota que llegó a una superficie. [param normal] dice si es piso, pared o techo.
func add(at: Vector2, normal: Vector2, big: bool) -> void:
	var cell := (at / CELL).round() * CELL
	var wall := absf(normal.x) > 0.5
	if wall and normal.x > 0.0:
		# La superficie es el borde: la mancha va del lado de la pared.
		cell.x -= CELL
	elif normal.y > 0.5:
		cell.y -= CELL

	# Otra gota en el mismo lugar no es otra mancha: es la misma, que chorrea más.
	var known: Stain = _stains.get(cell)
	if known != null:
		known.drip = minf(known.drip + CELL, 14.0)
		_keep_drawing(0.1)
		return

	if _stains.size() >= MAX_STAINS:
		_stains.erase(_stains.keys()[0])

	var stain := Stain.new()
	stain.at = cell
	stain.width = CELL if wall else CELL * randi_range(1, 3 if big else 2)
	stain.drip = CELL * randi_range(1, 6 if wall else 3) if wall or randf() < 0.4 else 0.0
	stain.drip_x = 0.0 if wall else CELL * randi_range(0, int(stain.width / CELL) - 1)
	stain.tone = TONES[randi() % TONES.size()]
	stain.born = _now
	_stains[cell] = stain
	_keep_drawing(DRIP_SECONDS)


## Un charco debajo de [param from]. Devuelve false si no hay piso cerca.
func add_pool(from: Vector2) -> bool:
	var floor_hit := _down(from, 40.0)
	if floor_hit.is_empty():
		return false

	var pool := Pool.new()
	pool.at = ((floor_hit["position"] as Vector2) / CELL).round() * CELL
	pool.left = _reach(pool.at, -1.0)
	pool.right = _reach(pool.at, 1.0)
	pool.born = _now
	_pools.append(pool)
	_keep_drawing(POOL_SECONDS)
	return true


## Hasta dónde puede correr el charco sin colgar del borde de la plataforma.
func _reach(at: Vector2, side: float) -> float:
	var reach := 0.0
	var limit := POOL_HALF * randf_range(0.7, 1.0)
	while reach < limit:
		var next := reach + CELL * 2.0
		var hit := _down(at + Vector2(side * next, -4.0), 8.0)
		if hit.is_empty() or absf((hit["position"] as Vector2).y - at.y) > CELL:
			break
		reach = next

	return reach


func _down(from: Vector2, length: float) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from, from + Vector2(0, length), WORLD_LAYER)
	return get_world_2d().direct_space_state.intersect_ray(query)


func _keep_drawing(seconds: float) -> void:
	_busy_until = maxf(_busy_until, _now + seconds + 0.1)


func _draw() -> void:
	for pool in _pools:
		# Rápido al principio y cada vez más lento, como un líquido que se queda sin caudal.
		var t := 1.0 - pow(1.0 - clampf((_now - pool.born) / POOL_SECONDS, 0.0, 1.0), 2.0)
		var left := snappedf(pool.left * t, CELL)
		var right := snappedf(pool.right * t, CELL)
		draw_rect(Rect2(pool.at - Vector2(left, 0), Vector2(left + right + CELL, CELL)), TONES[0])
		draw_rect(
			Rect2(pool.at + Vector2(-left * 0.6, CELL).snappedf(CELL), Vector2(snappedf((left + right) * 0.6, CELL), CELL)),
			TONES[1]
		)

	for stain: Stain in _stains.values():
		draw_rect(Rect2(stain.at, Vector2(stain.width, CELL)), stain.tone)
		var drip := snappedf(stain.drip * clampf((_now - stain.born) / DRIP_SECONDS, 0.0, 1.0), CELL)
		if drip > 0.0:
			draw_rect(Rect2(stain.at + Vector2(stain.drip_x, CELL), Vector2(CELL, drip)), stain.tone.darkened(0.2))
