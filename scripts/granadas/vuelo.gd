extends RefCounted
## Por dónde va una granada: caída, rebotes y rodar hasta frenarse.
##
## [b]Es la misma cuenta en todas las máquinas[/b], y también la que dibuja la trayectoria
## antes de tirar y la que usan los bots para elegir el ángulo. Solo depende de dónde
## arrancó y del escenario, que está quieto: por eso alcanza con mandar el lanzamiento.

const RADIUS: float = 7.0

## Cuánta velocidad le queda después de pegar: contra una pared, contra el piso, y de
## costado cuando pica en el piso.
const WALL_BOUNCE: float = 0.5
const FLOOR_BOUNCE: float = 0.42
const FLOOR_GRIP: float = 0.72

## Picando más despacio que esto se queda en el piso, y rodando frena de a poco.
const SETTLE_SPEED: float = 110.0
const ROLL: float = 0.93

var at: Vector2
var speed: Vector2

## Con qué fuerza golpeó en el último tick, o 0. Es para el sonido.
var knock: float = 0.0

## La superficie que tocó en el último tick, o cero. Es para las que se rompen al llegar.
var normal: Vector2 = Vector2.ZERO


## Uno para todas: son dos rayos por tick, y armarlo cuesta casi lo mismo que tirarlo.
static var _ray := PhysicsRayQueryParameters2D.create(Vector2.ZERO, Vector2.ZERO, Surface.WORLD_LAYER)


func _init(from: Vector2, launch: Vector2) -> void:
	at = from
	speed = launch


## Un eje por vez: el mapa son cajas derechas, y así una esquina no la traba.
func step(space: PhysicsDirectSpaceState2D, delta: float) -> void:
	knock = 0.0
	normal = Vector2.ZERO
	speed.y += Tuning.gravity * delta

	var side := signf(speed.x)
	if side != 0.0:
		var wall := _hit(space, Vector2(speed.x * delta + side * RADIUS, 0.0))
		if wall.is_empty():
			at.x += speed.x * delta
		else:
			at.x = wall["position"].x - side * RADIUS
			knock = absf(speed.x)
			normal = Vector2(-side, 0.0)
			speed.x *= -WALL_BOUNCE

	var fall := signf(speed.y)
	if fall == 0.0:
		return
	var ground := _hit(space, Vector2(0.0, speed.y * delta + fall * RADIUS))
	if ground.is_empty():
		at.y += speed.y * delta
		return

	at.y = ground["position"].y - fall * RADIUS
	if normal == Vector2.ZERO:
		normal = Vector2(0.0, -fall)
	if fall > 0.0 and speed.y < SETTLE_SPEED:
		speed = Vector2(speed.x * ROLL, 0.0)
		return
	knock = maxf(knock, absf(speed.y))
	speed.y *= -FLOOR_BOUNCE
	speed.x *= FLOOR_GRIP


func _hit(space: PhysicsDirectSpaceState2D, reach: Vector2) -> Dictionary:
	_ray.from = at
	_ray.to = at + reach
	return space.intersect_ray(_ray)
