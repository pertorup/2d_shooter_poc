extends RefCounted
## Qué cápsula lleva a cuál. Aritmética pura, por lo mismo que climbing.gd: corre adentro
## de `_rollback_tick`.


## La pareja de [param index]: 0 con 1, 2 con 3. O -1 si no tiene.
static func partner(index: int, count: int) -> int:
	if index < 0:
		return -1

	var other := index ^ 1
	return other if other < count else -1


static func nearest(exits: Array[Vector2], at: Vector2) -> int:
	var best := -1
	for i in exits.size():
		if best == -1 or exits[i].distance_squared_to(at) < exits[best].distance_squared_to(at):
			best = i

	return best
