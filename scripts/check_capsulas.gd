extends SceneTree
## Verificación de las cápsulas de teletransporte y de las plataformas de jetpack. Con:
##   godot --headless --script res://scripts/check_capsulas.gd
##
## Se rehacen diez ticks por cuadro, como contra un cliente de verdad: un viaje que se
## aplicara dos veces dejaría al personaje donde empezó. Ver check_curas.gd.

const DEPTH: int = 10

## Las que solo se alcanzan volando.
const HIGH: Array[String] = ["AltaIzq", "AltaDer"]

var _failures: int = 0
var _game: Node
var _me: Node
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _ends: Array[Vector2] = []
var _trips: int = 0
var _last: Vector2


func _initialize() -> void:
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	_waited += 1
	if _waited > 1500:
		printerr("  [FALLA] el paso %d no terminó nunca" % _step)
		quit(1)
		return true

	if _me != null:
		if _me.position.distance_to(_last) > 2000.0:
			_trips += 1
		_last = _me.position

	match _step:
		0:
			_game._port = 9261
			if not _game.host():
				quit(1)
				return true
			root.get_node("Tuning").jetpack_max_items = 0.0
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						node.input._is_peaceful = true
				_me = _game.get_node("Players/1")
				_redo_past()
				_check_places()
				_check_high()
				_last = _ends[0]
				_me._respawn_to = _ends[0]
				_next()
		2:
			if _ticks() > 20:
				_check(_me.capsule_here() == 0, "parado adelante, está en la cápsula")
				_trips = 0
				Input.action_press("interact")
				_next()
		3:
			if _near(1):
				_check(_ticks() <= 4, "E lleva al otro extremo en el acto (%d ticks)" % _ticks())
				_next()
		4:
			if _ticks() > 120:
				_check(_near(1) and _trips == 1, "con la tecla apretada no va y viene (%d viajes)" % _trips)
				_check(_me._is_grounded(), "y queda parado en el piso")
				Input.action_release("interact")
				_next()
		5:
			if _ticks() > 5:
				Input.action_press("interact")
				_next()
		6:
			if _near(0):
				_check(true, "soltando y apretando de nuevo, vuelve")
				Input.action_release("interact")
				_next()
		7:
			if _ticks() > 60:
				_me.health = 30
				_me.syringes = 1
				Input.action_press("syringe")
				_next()
		8:
			if _me.is_healing():
				Input.action_press("interact")
				_next()
		9:
			if _ticks() > 8:
				_check(_me.is_healing() and _near(0), "curándose no se viaja")
				Input.action_release("interact")
				Input.action_release("syringe")
				# Fuera del alcance de la cápsula.
				_me._respawn_to = _ends[0] + Vector2(60, 0)
				_next()
		10:
			if _ticks() > 20:
				Input.action_press("interact")
				_next()
		11:
			if _ticks() > 20:
				_check(_me.capsule_here() == -1 and not _near(1), "al costado de la cápsula no pasa nada")
				Input.action_release("interact")
				# El borde de la primera plataforma, que no tiene nada encima hasta el techo.
				_me._respawn_to = Vector2(300, 960)
				_next()
		12:
			if _ticks() > 20:
				_me.give_jetpack()
				Input.action_press("jetpack")
				_next()
		13:
			if _me.position.y < 110.0:
				Input.action_press("move_right")
				_next()
		14:
			if _me.position.x > 660.0:
				Input.action_release("move_right")
				Input.action_release("jetpack")
				_next()
		15:
			if _ticks() > 60:
				_check(absf(_me.position.y - 126.0) < 4.0 and _me._is_grounded(),
					"con jetpack se llega de la plataforma más baja a la más alta con un tanque (y=%.0f)" % _me.position.y)
				print("")
				if _failures == 0:
					print("OK: cápsulas y plataformas de jetpack")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _check_places() -> void:
	var level: Node = _game.level
	var all: Array = level.capsules()
	_check(all.size() == 2, "el nivel trae un par de cápsulas")
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	for capsule: Node2D in all:
		_ends.append(capsule.exit_point())
		var from := capsule.global_position - Vector2(0, 20)
		var hit := space.intersect_ray(PhysicsRayQueryParameters2D.create(from, from + Vector2(0, 40), 1))
		_check(not hit.is_empty() and absf(hit["position"].y - capsule.global_position.y) < 3.0,
			"%s apoya en el piso" % capsule.name)
		for other: Node2D in _game.loot.chests() + _game.loot.machines():
			if other.reach_rect().intersects(capsule.reach_rect()):
				_check(false, "%s se pisa con %s: la misma tecla haría dos cosas" % [capsule.name, other.name])


## Nada pisable queda a un salto, y ahí no aparece nadie ni nada.
##
## Cuenta lo que está cerca: un techo casi igual de alto en la otra punta del mapa no
## acerca a nadie. Que con la física de verdad no se llegue lo prueba `check_recorrido.gd`.
func _check_high() -> void:
	var tops: Dictionary = {}
	for block in _game.get_node("Level/Geometry").get_children():
		if block.name != &"Ceiling" and not String(block.name).begins_with("Wall"):
			tops[String(block.name)] = Rect2(block.position - block.size * 0.5, block.size)

	var points: Array = _game.level.spawn_points() + _game.level.pickup_points()
	for name in HIGH:
		var high: Rect2 = tops[name]
		var near: Array[String] = []
		for other: String in tops:
			var span: Rect2 = tops[other]
			var apart := maxf(span.position.x - high.end.x, high.position.x - span.end.x)
			if not HIGH.has(other) and _jumps(span.position.y - high.position.y, apart):
				near.append(other)
		for ladder in _game.level.ladders():
			var x: float = ladder.global_position.x
			if _jumps(ladder.global_position.y - ladder.HEAD_ROOM - high.position.y, maxf(x - high.end.x, high.position.x - x)):
				near.append(String(ladder.name))
		_check(near.is_empty(), "%s no se alcanza saltando desde nada%s" % [
			name, "" if near.is_empty() else " (se llega desde %s)" % ", ".join(near)])
		var above := Rect2(high.position.x, 0.0, high.size.x, high.position.y)
		_check(points.all(func(at: Vector2) -> bool: return not above.has_point(at)),
			"arriba de %s no aparece gente ni objetos sueltos" % name)


## Si un salto sube [param rise] y a la vez cruza [param apart] de costado.
func _jumps(rise: float, apart: float) -> bool:
	var tuning := root.get_node("Tuning")
	# El primer tick sube sin gravedad: por eso llega un poco más que v²/2g.
	var top: float = tuning.jump_velocity ** 2 / (2.0 * tuning.gravity) + tuning.jump_velocity / 60.0
	if rise > top:
		return false
	var air: float = (sqrt(2.0 * tuning.gravity * top) + sqrt(2.0 * tuning.gravity * (top - rise))) / tuning.gravity
	# Alcanza con que se toquen los bordes: medio cuerpo de cada lado.
	return apart - 32.0 < tuning.speed * air


func _redo_past() -> void:
	var rollback := root.get_node("NetworkRollback")
	rollback.before_loop.connect(func() -> void:
		var from: int = root.get_node("NetworkTime").tick - DEPTH
		rollback.notify_resimulation_start(from)
		rollback.mutate(_me, from)
	)


func _near(end: int) -> bool:
	return _me.position.distance_to(_ends[end]) < 30.0


func _ticks() -> int:
	return root.get_node("NetworkTime").tick - _started


func _next() -> void:
	_step += 1
	_waited = 0
	_started = root.get_node("NetworkTime").tick


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
