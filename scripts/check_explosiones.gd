extends SceneTree
## Una explosión no atraviesa pisos ni paredes, y una bala se ve por delante de lo suelto.
##   godot --headless --script res://scripts/check_explosiones.gd

const Blast := preload("res://scripts/blast.gd")

const RADIUS: float = 110.0

var _failures: int = 0
var _game: Node
var _me: Node
var _foe: Node
var _step: int = 0
var _waited: int = 0
var _started: int = 0
## La cara de arriba y la de abajo de una plataforma alta, en la misma vertical.
var _top: Vector2
var _under: Vector2
var _tacho: Node2D
var _index: int = -1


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

	match _step:
		0:
			_game._port = 9284
			if not _game.host():
				quit(1)
				return true
			root.get_node("Tuning").jetpack_max_items = 0.0
			root.get_node("Tuning").bots_loot = 0.0
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						# Nadie más dispara ni se mueve.
						_unplug(node.input)
						if _foe == null:
							_foe = node
						else:
							node._respawn_to = Vector2(200, 1100)
				_find_platform()
				_me._respawn_to = Vector2(300, 1100)
				_foe._respawn_to = _top - Vector2(0, 26)
				_next()
		2:
			# Lo que venía volando de antes ya llegó.
			if _ticks() > 90:
				_heal()
				_check(_foe.position.distance_to(_top) < 40.0, "el otro está parado en la plataforma")
				_check(_would_hurt(_under), "abajo está a distancia de que le pegue")
				_rocket(_under + Vector2(0, 60), Vector2.UP)
				_next()
		3:
			if _ticks() > 30:
				_check(_bullets() == 0, "el cohete pegó abajo de la plataforma")
				_check(_foe.health == 100, "al de arriba no le hace nada (%d)" % _foe.health)
				_check(_tacho.whole and _tacho.health == 60, "ni al tacho de arriba")
				_rocket(_top + Vector2(50, -60), Vector2.DOWN)
				_next()
		4:
			if _ticks() > 30:
				_check(_foe.health < 100, "el que pega en el mismo piso sí (%d)" % _foe.health)
				_heal()
				_grenade(_under + Vector2(0, 8))
				_next()
		5:
			if _ticks() > 30:
				_check(_foe.health == 100 and _tacho.health == 60, "una granada abajo, tampoco (%d, %d)" % [_foe.health, _tacho.health])
				# Un tacho colgado justo abajo del piso, y el de arriba entero.
				_other().position = _under + Vector2(0, 50)
				_check(_would_hurt(_other().center(), root.get_node("Tuning").barrel_radius), "un tacho abajo está a distancia")
				_game.tachos.damage(_game.tachos.all().find(_other()), 999, _me)
				_next()
		6:
			if _ticks() > 30:
				_check(not _other().whole, "el tacho de abajo explotó")
				_check(_foe.health == 100, "al de arriba no le hace nada (%d)" % _foe.health)
				_check(_tacho.whole, "ni hace saltar al de arriba")
				_game.tachos.damage(_index, 999, _me)
				_check(_foe.health < 100, "el de arriba sí lo lastima (%d)" % _foe.health)
				_check_layers()
				# El que tiró se fue con la bala en el aire.
				_game.tachos.clear_all()
				var gone := Node2D.new()
				var bullet := _rocket(_tacho.center() + Vector2(0, -60), Vector2.DOWN)
				bullet.shooter = gone
				gone.free()
				_next()
		7:
			if _ticks() > 30:
				_check(not _tacho.whole or _tacho.health < 60, "el cohete de uno que se fue igual lastima")
				print("")
				if _failures == 0:
					print("OK: explosiones")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


## La de un premio, al lado de su tacho: es donde se vio.
func _find_platform() -> void:
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	var prize: Node2D = _game.loot.prizes()[0]
	var closest := INF
	for i: int in _game.tachos.all().size():
		var away: float = _game.tachos.all()[i].global_position.distance_to(prize.global_position)
		if away < closest:
			closest = away
			_index = i
	_tacho = _game.tachos.all()[_index]
	var side := signf(prize.global_position.x - _tacho.global_position.x)
	var x := _tacho.global_position.x + 45.0 * side
	var y := _tacho.global_position.y
	_top = space.intersect_ray(PhysicsRayQueryParameters2D.create(Vector2(x, y - 20), Vector2(x, y + 20), 1))["position"]
	_under = space.intersect_ray(PhysicsRayQueryParameters2D.create(Vector2(x, y + 200), Vector2(x, y), 1))["position"]
	print("  plataforma de %.0f px de espesor" % (_under.y - _top.y))


func _would_hurt(at: Vector2, radius: float = RADIUS) -> bool:
	return Blast.damage_at(Blast.distance_to_rect(at, _foe.hitbox_at_tick(_tick())), radius, 70) > 0


func _other() -> Node2D:
	return _game.tachos.all()[0 if _index != 0 else 1]


func _check_layers() -> void:
	var bullet := _rocket(Vector2(300, 300), Vector2.RIGHT)
	var projectiles: Node = _game.get_node("Projectiles")
	for place: String in ["Loot", "Tachos", "Pickups"]:
		_check(_game.get_node(place).get_index() < projectiles.get_index(), "las balas van después de %s" % place)
	for thing: Node2D in [_game.loot.chests()[0], _game.loot.prizes()[0], _tacho]:
		_check(bullet.z_index >= thing.z_index, "y por delante (%d, %d)" % [bullet.z_index, thing.z_index])


func _rocket(from: Vector2, toward: Vector2) -> Node2D:
	var bullet := (load("res://scenes/bullet.tscn") as PackedScene).instantiate()
	bullet.shooter = _me
	bullet.damage = 45
	bullet.explosion_radius = RADIUS
	bullet.explosion_damage = 70
	bullet.speed = 420.0
	bullet.compensation_tick = _tick()
	_game.get_node("Projectiles").add_child(bullet)
	bullet.global_position = from
	bullet.global_rotation = toward.angle()
	return bullet


func _grenade(at: Vector2) -> void:
	_me.grenade_bag = 1
	_game.granadas._launch(_me, _tick(), at, Vector2.DOWN, 0)
	for grenade in _game.granadas.all():
		grenade.vuelo.speed = Vector2.ZERO
		grenade.ends = _tick() + 1


func _bullets() -> int:
	return _game.get_node("Projectiles").get_child_count()


func _heal() -> void:
	_foe.health = 100
	_game.tachos.clear_all()


func _unplug(input: Node) -> void:
	input._is_peaceful = true
	input._release_all()
	var loop: Signal = root.get_node("NetworkTime").before_tick_loop
	for link: Dictionary in loop.get_connections():
		if (link["callable"] as Callable).get_object() == input:
			loop.disconnect(link["callable"])


func _tick() -> int:
	return root.get_node("NetworkTime").tick


func _ticks() -> int:
	return _tick() - _started


func _next() -> void:
	_step += 1
	_waited = 0
	_started = _tick()


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok] %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
