extends Node2D
## Todas las gotas de sangre en el aire. Vuelan, y donde pegan dejan una mancha.
##
## Es un solo nodo con listas y no uno por gota: una explosión larga más de cien. El
## escenario se consulta con un rayo por gota, igual que los casquillos.

const CELL: float = 2.0
const WORLD_LAYER: int = 1

## Techo entre todos los jugadores: es lo que acota los rayos por cuadro.
const MAX_ALIVE: int = 240
const LIFE: float = 1.8
const GRAVITY: float = 950.0

const TONES: Array[Color] = [
	Color(0.86, 0.07, 0.08), Color(0.68, 0.035, 0.05), Color(0.5, 0.02, 0.035),
]

## Avisa que una gota llegó al escenario.
signal landed(victim: int, at: Vector2, normal: Vector2, big: bool)

var _at: PackedVector2Array = []
var _speed: PackedVector2Array = []
var _left: PackedFloat32Array = []
var _victim: PackedInt64Array = []
var _look: PackedByteArray = []


func count() -> int:
	return _at.size()


## [param spread] es la apertura total alrededor de [param direction], en radianes.
func burst(
	victim: int, at: Vector2, direction: Vector2, amount: int, spread: float, slow: float, fast: float
) -> void:
	for i in mini(amount, MAX_ALIVE - _at.size()):
		_at.append(at + Vector2(randf_range(-2, 2), randf_range(-2, 2)))
		_speed.append(direction.rotated(randf_range(-0.5, 0.5) * spread) * randf_range(slow, fast))
		_left.append(LIFE * randf_range(0.7, 1.0))
		_victim.append(victim)
		# Los dos bits bajos son el tono; el tercero, si es una gota gorda.
		_look.append(randi() % TONES.size() | (4 if randf() < 0.3 else 0))


func clear() -> void:
	_at = PackedVector2Array()
	_speed = PackedVector2Array()
	_left = PackedFloat32Array()
	_victim = PackedInt64Array()
	_look = PackedByteArray()
	queue_redraw()


func _process(delta: float) -> void:
	if _at.is_empty():
		return

	var space := get_world_2d().direct_space_state
	# De atrás para adelante: quitar una trae la última a su lugar, que ya se movió.
	for i in range(_at.size() - 1, -1, -1):
		_speed[i] = _speed[i] * exp(-0.9 * delta) + Vector2(0, GRAVITY * delta)
		_left[i] -= delta
		var to := _at[i] + _speed[i] * delta
		var hit := space.intersect_ray(PhysicsRayQueryParameters2D.create(_at[i], to, WORLD_LAYER))
		_at[i] = to
		if not hit.is_empty():
			landed.emit(_victim[i], hit["position"], hit["normal"], _look[i] & 4 != 0)
			_remove(i)
		elif _left[i] <= 0.0:
			_remove(i)

	queue_redraw()


func _remove(i: int) -> void:
	var last := _at.size() - 1
	_at[i] = _at[last]
	_speed[i] = _speed[last]
	_left[i] = _left[last]
	_victim[i] = _victim[last]
	_look[i] = _look[last]
	_at.resize(last)
	_speed.resize(last)
	_left.resize(last)
	_victim.resize(last)
	_look.resize(last)


func _draw() -> void:
	for i in _at.size():
		var tone := TONES[_look[i] & 3]
		var side := CELL * (2.0 if _look[i] & 4 != 0 else 1.0)
		var back := _speed[i].normalized() * CELL
		for k in 1 + int(minf(_speed[i].length() * 0.012 / CELL, 4.0)):
			draw_rect(
				Rect2(((_at[i] - back * k) / CELL).floor() * CELL, Vector2(side, side)),
				tone.darkened(0.15 * k)
			)
