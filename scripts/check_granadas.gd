extends SceneTree
## Verificación de las granadas. Se corre con:
##   godot --headless --script res://scripts/check_granadas.gd

var _failures: int = 0
var _game: Node
var _me: Node
var _bot: Node
var _other: Node
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _spot: Vector2
var _wall: StaticBody2D
var _round: int = -1
var _knocks: int = 0
var _from: Vector2
var _to: Vector2
var _notices: Array[String] = []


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

	var world: Node = _game.granadas
	var tuning := root.get_node("Tuning")
	match _step:
		0:
			_game._port = 9264
			if not _game.host():
				quit(1)
				return true
			tuning.jetpack_max_items = 0.0
			tuning.bots_loot = 0.0
			tuning.molotov_chance = 0.0
			_game.loot.notice.connect(func(text: String, _c: Color) -> void: _notices.append(text))
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						if _bot == null:
							_bot = node
							# Sin perfil de bot lee el teclado, y este no maneja a nadie.
							node.input.profile = "humano"
							node.input._is_peaceful = true
							node.set_process(false)
						elif _other == null:
							_other = node
						else:
							node.queue_free()
				_other.input._is_peaceful = true
				_check(_me.grenade_bag == 0, "se arranca sin granadas")
				_me._respawn_to = _game.loot.chests()[0].global_position - Vector2(0, 26)
				_press("interact", true)
				tuning.chest_open_seconds = 0.5
				_next()
		2:
			if not _game.loot.chests()[0].closed:
				_press("interact", false)
				_check(_me.grenade_bag == 2, "un cofre trae dos (%d)" % _me.grenade_bag)
				_check(_notices.has("+2 GRANADAS"), "y lo avisa")
				_check(_me.receive_grenades(5) == 1 and _me.grenade_bag == 3, "no entran más de tres")
				# Un lugar despejado en el piso, al lado de un tacho.
				_spot = _game.tachos.all()[0].global_position
				_me._respawn_to = _spot + Vector2(-300, -30)
				_next()
		3:
			if _ticks() > 30:
				_me.input.aim = Vector2(1, -0.3)
				_press("grenade", true)
				_next()
		4:
			if _ticks() > 12:
				_check(_me.aiming_grenade and world.all().is_empty(), "apretada, apunta y no tira")
				_game.get_node("Players/1").input._release_all()
				_check(not _me.aiming_grenade, "el menú de pausa la guarda")
				_next()
		5:
			if _ticks() > 5:
				_press("grenade", false)
				_next()
		6:
			if world.all().size() == 1:
				_check(_me.grenade_bag == 2, "al soltarla sale y queda una menos")
				_me.health = 100
				_next()
			elif _ticks() > 20:
				_check(false, "al soltarla no salió")
				_next()
		7:
			for grenade in world.all():
				if grenade.vuelo.knock > 0.0:
					_knocks += 1
			if world.all().is_empty():
				_check(absi(_ticks() - 108) <= 6, "explota al terminar la mecha (%d ticks de 108)" % _ticks())
				_check(_knocks > 0, "después de picar")
				_check(not _me.dead, "lejos del que la tiró")
				_bot._respawn_to = _spot + Vector2(-60, -26)
				_me._respawn_to = _spot + Vector2(-400, -26)
				# El otro, donde no lo alcance nada de esto.
				_other._respawn_to = Vector2(200, 1100)
				_next()
		8:
			if _ticks() > 10:
				_bot.health = 100
				_me.health = 100
				_me.kills = 0
				_game.tachos.clear_all()
				_drop(_me, _bot.position + Vector2(0, 14))
				_next()
		9:
			if world.all().is_empty():
				_check(_bot.dead and _me.kills == 1, "al lado mata, y la baja es del que la tiró (vida %d, bajas %d)" % [_bot.health, _me.kills])
				_check(_me.health == 100, "al que está lejos no le hace nada")
				_check(not _game.tachos.all()[0].whole or _game.tachos.all()[0].health < 60, "lastima a los tachos")
				_drop(_me, _me.position + Vector2(40, 14))
				_next()
		10:
			if world.all().is_empty():
				_check(_me.health < 100, "al que la tiró también le pega (%d)" % _me.health)
				_check(_me.kills == 1, "sin contarse una baja")
				_wall = StaticBody2D.new()
				_wall.collision_layer = Surface.WORLD_LAYER
				var shape := CollisionShape2D.new()
				shape.shape = RectangleShape2D.new()
				shape.shape.size = Vector2(10, 200)
				_wall.add_child(shape)
				_wall.position = _me.position + Vector2(40, 0)
				_game.add_child(_wall)
				_next()
		11:
			if _ticks() > 5:
				_me.health = 100
				_drop(_me, _wall.position + Vector2(20, 14))
				_next()
		12:
			if world.all().is_empty():
				_check(_me.health == 100, "atrás de una pared no llega (%d)" % _me.health)
				_wall.queue_free()
				_next()
		13:
			if _ticks() > 5:
				_check_solve(world)
				_me.dead = false
				_me.grenade_bag = 1
				_me.syringes = 1
				_me.health = 20
				_press("grenade", true)
				_next()
		14:
			if _ticks() > 5:
				_press("syringe", true)
				_next()
		15:
			if _ticks() > 5:
				_press("grenade", false)
				_next()
		16:
			if _ticks() > 5:
				_check(_me.grenade_bag == 1 and world.all().is_empty(), "curándose no se tira")
				_press("syringe", false)
				# El bot de verdad, con el jugador escondido atrás de una pared.
				_check(_from != Vector2.ZERO, "hay tiros a alguien tapado")
				_other.grenade_bag = 3
				_other.input._is_peaceful = false
				tuning.max_health = 1000.0
				_me.health = 100000
				_next()
		17:
			_other.health = 1000
			# Por vuelta y no por tick justo: un cuadro lento puede saltearse el tick.
			if _ticks() / 90 != _round:
				_round = _ticks() / 90
				_other._respawn_to = _from
				_me._respawn_to = _to
			if _other.grenade_bag < 3:
				_check(true, "un bot las usa (a los %d ticks)" % _ticks())
				_check(not world.all().is_empty(), "y la suya vuela igual que cualquiera")
				world.clear_all()
				_check(world.all().is_empty(), "al empezar otra partida no queda ninguna")
				_me.reset_for_match(_me.position)
				_check(_me.grenade_bag == 0, "ni en el bolsillo")
				print("")
				if _failures == 0:
					print("OK: granadas")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


## Una quieta y ya por explotar en [param at].
func _drop(owner_node: Node, at: Vector2) -> void:
	owner_node.grenade_bag = 1
	_game.granadas._launch(owner_node, _net().tick, at, Vector2.DOWN, 0)
	for grenade in _game.granadas.all():
		grenade.vuelo.speed = Vector2.ZERO
		grenade.ends = _net().tick + 6


## Lo que resuelve para los bots tiene que llegar de verdad, desde varios lugares del mapa.
func _check_solve(world: Node) -> void:
	var tuning := root.get_node("Tuning")
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	var points: Array[Vector2] = _game.free_pickup_points()
	var found := 0
	var tried := 0
	var good := true
	var spent := 0
	for from in points:
		for to in points:
			var away := from.distance_to(to)
			if away < 220.0 or away > 640.0:
				continue
			tried += 1
			_me.position = from
			var aim := Vector2.ZERO
			for option in world.LOBS.size():
				var before := Time.get_ticks_usec()
				aim = world.solve(_me, to, option)
				spent = maxi(spent, Time.get_ticks_usec() - before)
				if aim != Vector2.ZERO:
					break
			if aim == Vector2.ZERO:
				continue
			found += 1
			if _from == Vector2.ZERO and not _clear(from, to):
				_from = from
				_to = to
			var vuelo: RefCounted = load("res://scripts/granadas/vuelo.gd").new(from + aim * 20.0, aim * tuning.grenade_speed)
			for i in 108:
				vuelo.step(space, _net().ticktime)
			good = good and vuelo.at.distance_to(to) < tuning.grenade_radius
	_check(found > 0 and good, "encuentra tiro en %d de %d pares, y llegan" % [found, tried])
	print("       lo más caro que costó pensarlo: %d us" % spent)


func _clear(from: Vector2, to: Vector2) -> bool:
	var ray := PhysicsRayQueryParameters2D.create(from, to, Surface.WORLD_LAYER)
	return _game.get_world_2d().direct_space_state.intersect_ray(ray).is_empty()


func _press(action: String, down: bool) -> void:
	if down:
		Input.action_press(action)
	else:
		Input.action_release(action)


func _net() -> Node:
	return root.get_node("NetworkTime")


func _ticks() -> int:
	return _net().tick - _started


func _next() -> void:
	_step += 1
	_waited = 0
	_started = _net().tick


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  [ok] ", what)
	else:
		_failures += 1
		printerr("  [FALLA] ", what)
