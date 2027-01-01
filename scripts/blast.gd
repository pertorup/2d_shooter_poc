extends RefCounted
## Daño de una explosión según la distancia al centro.
##
## Está aparte de bullet.gd por la misma razón que correction_smoothing.gd está
## aparte de player.gd: es aritmética pura, así que check_weapons.gd puede
## probarla de verdad en vez de reimplementarla y probar su propia copia.


## Daño que recibe algo que está a [param distance] del centro.
##
## La caída es lineal: en el centro es el daño entero, en el borde exacto es
## cero. Lineal y no cuadrática a propósito — es la que se ajusta a ojo sin
## sorpresas, y en esta etapa lo que importa es poder mover el número y ver qué
## pasa. El día que haga falta otra curva, se cambia acá y nada más.
static func damage_at(distance: float, radius: float, max_damage: int) -> int:
	if radius <= 0.0 or max_damage <= 0:
		return 0

	if distance >= radius:
		return 0

	return roundi(float(max_damage) * (1.0 - maxf(0.0, distance) / radius))


## Distancia de un punto al rectángulo, contando 0 si está adentro.
##
## Se mide contra la caja y no contra el centro del jugador: un cohete que
## estalla contra los pies de alguien está a 24 px de su centro, y con un radio
## chico eso lo dejaba casi ileso a pesar de haberle explotado encima.
static func distance_to_rect(point: Vector2, rect: Rect2) -> float:
	var clamped := Vector2(
		clampf(point.x, rect.position.x, rect.end.x),
		clampf(point.y, rect.position.y, rect.end.y),
	)
	return point.distance_to(clamped)


## Si la explosión llega a [param rect] sin una pared o un piso en el medio. Alcanza con que
## asome arriba, el medio o abajo. Es la regla de todas: cohetes, granadas y tachos.
static func reaches(space: PhysicsDirectSpaceState2D, at: Vector2, rect: Rect2) -> bool:
	var middle := rect.get_center()
	for y: float in [middle.y, rect.position.y + 4.0, rect.end.y - 4.0]:
		if space.intersect_ray(
			PhysicsRayQueryParameters2D.create(at, Vector2(middle.x, y), Surface.WORLD_LAYER)
		).is_empty():
			return true

	return false
