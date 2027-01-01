extends SceneTree
## Verificación de que un escenario se puede recorrer. Se corre con:
##   godot --headless --script res://scripts/check_recorrido.gd [-- escenario]
##
## Tira cuerpos con la física de verdad desde cada piso, con muchos saltos distintos, y
## anota dónde caen. Con eso arma el mapa de por dónde se pasa, y busca pisos a los que no
## se llega o de los que no se sale. No sabe de jetpack ni de cápsulas: si hiciera falta
## una para salir de algún lado, sería una trampa.

const BODY := Vector2(32, 48)
const STEP: float = 1.0 / 60.0
const EVERY: float = 20.0
## Cuántos ticks se espera en el aire antes de ir para el costado, y cuándo se suelta.
const DELAYS: Array[int] = [0, 8, 16, 24, 32]
const RELEASES: Array[int] = [12, 24, 200]
const TICKS: int = 130

## Los que piden jetpack a propósito, por escenario.
const JETPACK_ONLY: Dictionary = {
	"arena_01": ["Platform16", "Platform17"],
	"refineria_v2": ["AltaIzq", "AltaDer"],
}

var _failures: int = 0
var _names: Array = []
var _level: Node2D
var _frames: int = 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	_names = args if not args.is_empty() else JETPACK_ONLY.keys()
	_load()


func _load() -> void:
	_level = (load("res://scenes/levels/%s.tscn" % _names[0]) as PackedScene).instantiate()
	root.add_child(_level)
	_frames = 0


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false

	_check_level(_names.pop_front())
	_level.free()
	if not _names.is_empty():
		_load()
		return false

	print("")
	if _failures == 0:
		print("OK: los escenarios se recorren enteros")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)
	quit(1 if _failures > 0 else 0)
	return true


func _check_level(id: String) -> void:
	print("%s:" % id)
	var tuning: Node = root.get_node("Tuning")
	var floors: Array[Node2D] = []
	for node: Node2D in _level.get_node("Geometry").get_children():
		if node.size.x > 40.0 and node.name != &"Ceiling":
			floors.append(node)

	var body := CharacterBody2D.new()
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = BODY
	body.add_child(shape)
	body.collision_mask = 1
	root.add_child(body)

	var ways: Dictionary = {}
	for from in floors:
		ways[from] = {}
	for from in floors:
		var top: float = from.position.y - from.size.y * 0.5
		var x: float = from.position.x - from.size.x * 0.5 + 4.0
		while x < from.position.x + from.size.x * 0.5:
			var at := Vector2(x, top - BODY.y * 0.5 - 0.5)
			x += EVERY
			body.position = at
			if body.test_move(Transform2D(0.0, at), Vector2.ZERO):
				continue
			for side: float in [-1.0, 1.0]:
				_fly(body, at, side, 0, 200, false, tuning, from, ways)
				for delay in DELAYS:
					for release in RELEASES:
						_fly(body, at, side, delay, release, true, tuning, from, ways)

	# Una escalera une todo piso que toque su zona de agarre.
	for ladder: Node2D in _level.ladders():
		var zone: Rect2 = ladder.grab_rect().grow_individual(16, 0, 16, 4)
		var joined: Array = floors.filter(func(f: Node2D) -> bool:
			var top: float = f.position.y - f.size.y * 0.5
			return top >= ladder.global_position.y - 2.0 and zone.intersects(Rect2(f.position - f.size * 0.5, Vector2(f.size.x, 1))))
		for a: Node2D in joined:
			for b: Node2D in joined:
				ways[a][b] = true
	body.free()

	var ground: Node2D = _level.get_node("Geometry/Ground")
	var reached := _walk(ground, ways)
	var allowed: Array = JETPACK_ONLY.get(id, [])
	var missing: Array = []
	var trapped: Array = []
	for f in floors:
		if not reached.has(f):
			missing.append(String(f.name))
		if not _walk(f, ways).has(ground):
			trapped.append(String(f.name))
	missing.sort()
	var wanted := allowed.duplicate()
	wanted.sort()
	_check(missing == wanted, "se llega a todo menos a lo que pide jetpack (no se llega a %s)" % [missing])
	_check(trapped.is_empty(), "y de todos lados se puede volver al suelo %s" % [trapped])
	_check_points(allowed)


## Que nada esté adentro de una pared, en el aire, ni encima de donde aparece la gente.
func _check_points(jetpack_only: Array) -> void:
	var space := _level.get_world_2d().direct_space_state
	var bad: Array = []
	var ray := func(at: Vector2, down: float) -> Dictionary:
		return space.intersect_ray(PhysicsRayQueryParameters2D.create(at, at + Vector2(0, down), 1))
	var fits := func(center: Vector2, size: Vector2) -> bool:
		var query := PhysicsShapeQueryParameters2D.new()
		query.shape = RectangleShape2D.new()
		query.shape.size = size
		query.transform.origin = center
		query.collision_mask = 1
		return space.intersect_shape(query, 1).is_empty()

	var points: Array = _level.spawn_points()
	# Un objeto puede estar medio hundido en el piso: lo que importa es que se lo alcance.
	for at: Vector2 in _level.pickup_points():
		points.append(at - Vector2(0, 20))
	for at: Vector2 in points:
		var under: Dictionary = ray.call(at, 80.0)
		if under.is_empty() or jetpack_only.has(String(under["collider"].name)) or not fits.call(at, Vector2(30, 40)):
			bad.append(at)
	var standing: Array = _level.chest_points() + _level.prize_points() + _level.machine_points() + _level.barrel_points()
	for capsule: Node2D in _level.capsules():
		standing.append(capsule.global_position)
	for at: Vector2 in standing:
		var under: Dictionary = ray.call(at - Vector2(0, 10), 20.0)
		if under.is_empty() or absf(under["position"].y - at.y) > 2.0 or not fits.call(at - Vector2(0, 24), Vector2(30, 44)):
			bad.append(at)
	for spawn: Vector2 in _level.spawn_points():
		for barrel: Vector2 in _level.barrel_points():
			if spawn.distance_to(barrel) < root.get_node("Tuning").barrel_radius + 20.0:
				bad.append(barrel)
	_check(bad.is_empty(), "todo apoya en un piso y entra en su lugar %s" % [bad])
	var warnings: PackedStringArray = _level._get_configuration_warnings()
	_check(warnings.is_empty(), "sin advertencias del editor %s" % [warnings])


func _fly(body: CharacterBody2D, at: Vector2, side: float, delay: int, release: int, jumps: bool,
		tuning: Node, from: Node2D, ways: Dictionary) -> void:
	body.position = at
	body.velocity = Vector2(0.0, -tuning.jump_velocity if jumps else 0.0)
	for tick in TICKS:
		var wanted: float = side * tuning.speed if tick >= delay and tick < release else 0.0
		var rate: float = tuning.friction if is_zero_approx(wanted) else tuning.acceleration
		body.velocity.y += tuning.gravity * STEP
		body.velocity.x = move_toward(body.velocity.x, wanted, rate * STEP)
		body.move_and_slide()
		if body.is_on_floor() and tick > 2:
			var under: Object = body.get_last_slide_collision().get_collider() if body.get_last_slide_collision() != null else null
			if under != from:
				if under != null and ways.has(under):
					ways[from][under] = true
				return
			if jumps:
				return


func _walk(start: Node2D, ways: Dictionary) -> Dictionary:
	var seen := {start: true}
	var queue: Array = [start]
	while not queue.is_empty():
		for next: Node2D in ways[queue.pop_back()]:
			if not seen.has(next):
				seen[next] = true
				queue.append(next)
	return seen


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
