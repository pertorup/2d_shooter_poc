extends SceneTree
## Verificación de las rutas de los bots. Se corre con:
##   godot --headless --script res://scripts/check_bots.gd [-- --escenario X]
##
## Dos cosas: que las rutas calculadas valgan con la física de verdad, y que un bot de
## verdad llegue caminando a donde se lo manda.

const LEVELS: Array[String] = ["arena_01", "refineria_v2", "plantilla"]
const STEP: float = 1.0 / 60.0

## Cuánto se le da para cada viaje, en ticks.
const TRIP: int = 2700

## A dónde se manda al bot en la Refinería nueva: puntos de arriba, de adentro y de abajo.
const TRIPS: Array[Vector2] = [
	Vector2(2110, 316), Vector2(3340, 476), Vector2(3560, 946), Vector2(400, 966),
	Vector2(1030, 401), Vector2(2890, 1116),
]

var _failures: int = 0
var _frames: int = 0
var _pending: Array = LEVELS.duplicate()
var _level: Node2D
var _game: Node
var _bot: Node
var _trip: int = -1
var _since: int = 0
var _rutas: GDScript


func _initialize() -> void:
	_rutas = load("res://scripts/bots/rutas.gd")
	_load_next()


func _load_next() -> void:
	_frames = 0
	_level = null
	if _pending.is_empty():
		_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		root.add_child(_game)
		current_scene = _game
		return
	_level = (load("res://scenes/levels/%s.tscn" % _pending[0]) as PackedScene).instantiate()
	root.add_child(_level)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	if _level != null:
		_check_links(_pending.pop_front())
		_level.free()
		_load_next()
		return false
	return _drive()


## Cada enlace, volado con un cuerpo de verdad.
func _check_links(id: String) -> void:
	var routes: RefCounted = _rutas.build_now(_level)
	var tuning: Node = root.get_node("Tuning")
	var body := CharacterBody2D.new()
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = Vector2(32, 48)
	body.add_child(shape)
	body.collision_mask = 1
	root.add_child(body)

	var total := 0
	var wrong: Array = []
	for from in routes.floors.size():
		for link: Dictionary in routes.links[from]:
			if link["ladder"]:
				continue
			total += 1
			body.position = Vector2(link["x"], routes.floors[from].position.y - 24.5)
			body.velocity = Vector2(0.0, -tuning.jump_velocity if link["jump"] else 0.0)
			var landed := -1
			for tick in 140:
				var wanted: float = link["side"] * tuning.speed if tick >= link["delay"] and tick < link["release"] else 0.0
				body.velocity.x = move_toward(body.velocity.x, wanted, (tuning.friction if wanted == 0.0 else tuning.acceleration) * STEP)
				if tick > 0 or not link["jump"]:
					body.velocity.y += tuning.gravity * STEP
				body.move_and_slide()
				if tick > 2 and body.is_on_floor():
					landed = routes.floor_under(body.position)
					# Con medio cuerpo afuera del borde todavía no cayó.
					if landed != from and absf(routes.floors[landed].position.y - body.position.y - 24.0) < 3.0:
						break
			if landed != link["to"]:
				wrong.append([from, link["to"], landed])
	body.free()
	# Alguna que roza un borde se admite: el bot que la falla la encarece y busca otra.
	_check(total > 0 and wrong.size() <= ceili(total * 0.03), "%s: %d rutas, y con la física de verdad caen donde dicen (fallan %d)" % [id, total, wrong.size()])


func _drive() -> bool:
	var tick: int = root.get_node("NetworkTime").tick
	if _trip == -1:
		if _frames == 3:
			_game._port = 9263
			_game.escenarios.rotation.assign(["refineria_v2"])
			_game.host()
			_game.match_flow.start_now()
		if _frames > 4000:
			_check(false, "la partida arranca y las rutas se terminan de calcular")
			return _finish()
		if not _game.match_flow.is_live() or _rutas.ready() == null:
			return false
		for node in _game.get_node("Players").get_children():
			if node.name.to_int() < 0 and _bot == null:
				_bot = node
			elif node.name.to_int() < 0:
				node.queue_free()
		if _bot == null:
			return false
		_bot.input._is_peaceful = true
		root.get_node("Tuning").bots_loot = 0.0
		# La persona, donde el bot no la ve ni puede ir: que no lo distraiga.
		_game.get_node("Players/1")._respawn_to = Vector2(720, 126)
		_next_trip(tick)
		return false

	var routes: RefCounted = _rutas.ready()
	var goal: int = routes.floor_under(TRIPS[_trip])
	_bot.input._roam_slot = (tick + _bot.input._seed) / _bot.input.ROAM_TICKS
	_bot.input._roam_floor = goal
	var arrived: bool = _bot.is_on_floor() and routes.floor_under(_bot.position) == goal
	if arrived or tick - _since > TRIP:
		_check(arrived, "el bot llega a %s (%.1f s%s)" % [TRIPS[_trip], (tick - _since) / 60.0, "" if arrived else ", quedó en %s" % _bot.position])
		if _trip == TRIPS.size() - 1:
			return _finish()
		_next_trip(tick)
	return false


func _next_trip(tick: int) -> void:
	_trip += 1
	_since = tick


func _finish() -> bool:
	print("")
	if _failures == 0:
		print("OK: los bots conocen el mapa")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)
	quit(1 if _failures > 0 else 0)
	return true


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
