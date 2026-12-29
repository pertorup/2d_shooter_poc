extends RefCounted
## La física de un cuerpo caído: puntos unidos por distancias (Verlet).
##
## [b]No son cuerpos rígidos de Godot, y se probó.[/b] Con piezas de 5 px, los topes de
## `PinJoint2D` meten energía: el cadáver se ponía a girar solo y salía volando. Acá una
## distancia solo puede corregir posiciones, así que el cuerpo siempre termina quieto.
##
## El choque es contra el escenario y nada más, con rayos. Un punto siempre arranca el
## paso en un lugar válido y su recorrido entero se revisa al final, después de resolver
## las distancias: por eso no puede quedar empujado del otro lado de un piso.

const WORLD_LAYER: int = 1
const GRAVITY: float = 1150.0
const DRAG: float = 0.995
const ITERATIONS: int = 6

## Cuánto conserva un punto apoyado de lo que corría a lo largo, y de lo que rebotaba.
const SLIDE: float = 0.72
const BOUNCE: float = 0.18

## Por debajo de este movimiento por paso, durante estos pasos, se da por quieto.
const STILL: float = 0.12
const STILL_STEPS: int = 18

var at: PackedVector2Array = []
var resting: bool = false

var _before: PackedVector2Array = []
var _size: PackedFloat32Array = []
var _light: PackedFloat32Array = []

## {a, b, length, floor}: con `floor` solo empuja si están más cerca que eso.
var _links: Array[Dictionary] = []
var _calm: int = 0


## [param size] es cuánto sobresale del punto hacia abajo; [param light], cuánto cede en
## una distancia frente al otro extremo.
func add(where: Vector2, size: float, light: float = 1.0) -> int:
	at.append(where)
	_before.append(where)
	_size.append(size)
	_light.append(light)
	return at.size() - 1


## Mantiene la distancia que tienen ahora.
func tie(a: int, b: int) -> void:
	_links.append({"a": a, "b": b, "length": at[a].distance_to(at[b]), "floor": false})


## Les impide acercarse más que [param length]. Es lo que hace de tope de una rodilla.
func keep_apart(a: int, b: int, length: float) -> void:
	_links.append({"a": a, "b": b, "length": length, "floor": true})


func push(i: int, velocity: Vector2, step: float) -> void:
	_before[i] = _before[i] - velocity * step


func speed(i: int, step: float) -> float:
	return at[i].distance_to(_before[i]) / step


## Trae adentro lo que haya nacido del otro lado de una pared: el caño del arma, una mano.
func pull_inside(space: PhysicsDirectSpaceState2D, center: Vector2) -> void:
	for i in at.size():
		var hit := _ray(space, center, at[i])
		if not hit.is_empty():
			at[i] = (hit["position"] as Vector2) + hit["normal"]
			_before[i] = at[i]


func step(space: PhysicsDirectSpaceState2D, delta: float) -> void:
	if resting:
		return

	var from := at.duplicate()
	for i in at.size():
		at[i] += (at[i] - _before[i]) * DRAG + Vector2(0, GRAVITY * delta * delta)

	for round in ITERATIONS:
		for link in _links:
			_solve(link)

	var moved := 0.0
	for i in at.size():
		_before[i] = from[i]
		_collide(space, i, from[i])
		moved = maxf(moved, at[i].distance_to(from[i]))

	_calm = _calm + 1 if moved < STILL else 0
	resting = _calm >= STILL_STEPS


func _solve(link: Dictionary) -> void:
	var a: int = link["a"]
	var b: int = link["b"]
	var gap := at[b] - at[a]
	var far := gap.length()
	var length: float = link["length"]
	if far < 0.001 or (link["floor"] and far >= length):
		return

	# El tope cede: entra de a poco en vez de pegar.
	var fix := gap * ((far - length) / far) * (0.25 if link["floor"] else 1.0) / (_light[a] + _light[b])
	at[a] += fix * _light[a]
	at[b] -= fix * _light[b]


func _collide(space: PhysicsDirectSpaceState2D, i: int, from: Vector2) -> void:
	var wanted := at[i] - from
	var hit := _ray(space, from, at[i])
	if hit.is_empty():
		# El grosor se mide solo hacia abajo: es donde se nota un brazo hundido.
		hit = _ray(space, at[i], at[i] + Vector2(0, _size[i]))
		if hit.is_empty():
			return
		at[i].y = (hit["position"] as Vector2).y - _size[i]
	else:
		var normal: Vector2 = hit["normal"]
		at[i] = (hit["position"] as Vector2) + normal * (_size[i] if normal.y < -0.5 else 0.5)

	var normal: Vector2 = hit["normal"]
	# Un punto apoyado llega con lo que le dio la gravedad en un paso: eso no rebota.
	var bounce := maxf(-wanted.dot(normal) - 1.0, 0.0) * BOUNCE
	_before[i] = at[i] - wanted.slide(normal) * SLIDE - normal * bounce


func _ray(space: PhysicsDirectSpaceState2D, from: Vector2, to: Vector2) -> Dictionary:
	return space.intersect_ray(PhysicsRayQueryParameters2D.create(from, to, WORLD_LAYER))
