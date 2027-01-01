extends SceneTree
## Verificación de los tipos de granada, el fuego y la muerte por fuego. Se corre con:
##   godot --headless --script res://scripts/check_fuego.gd

var _failures: int = 0
var _game: Node
var _me: Node
var _bot: Node
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _spot: Vector2
var _health: int = 0
var _wall: StaticBody2D
var _Muerte: GDScript


func _initialize() -> void:
	# Dibujando: es lo que arma las llamas y los cuerpos.
	load("res://scripts/presentation.gd")._enabled = 1
	load("res://scripts/gore/gore.gd")._enabled = 1
	_Muerte = load("res://scripts/gore/muerte.gd")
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
	var fuego: Node = _game.fuego
	var tuning := root.get_node("Tuning")
	match _step:
		0:
			_game._port = 9269
			if not _game.host():
				quit(1)
				return true
			tuning.jetpack_max_items = 0.0
			tuning.bots_loot = 0.0
			tuning.respawn_seconds = 2.0
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						if _bot == null:
							_bot = node
							node.input.profile = "humano"
							node.input._is_peaceful = true
						else:
							node.queue_free()
				_check_bag(world)
				_spot = _game.tachos.all()[0].global_position
				_me._respawn_to = _spot + Vector2(-420, -26)
				_bot._respawn_to = _spot + Vector2(-150, -26)
				_next()
		2:
			if _ticks() > 30:
				_check_spread(fuego)
				_me.health = 100
				_bot.health = 100
				_me.kills = 0
				_me.grenade_bag = 1 << 4
				# Derecho al pecho: se rompe en la persona, no la atraviesa.
				world._launch(_me, _net().tick, _me.position + Vector2(20, 0), Vector2(1, -0.25).normalized(), 1)
				_next()
		3:
			if world.all().is_empty():
				_check(_ticks() < 40, "se rompe al llegar, sin esperar mecha (%d ticks)" % _ticks())
				_check(fuego.fires().size() == 1, "y prende el piso")
				_check(_bot.is_burning(), "al que le pegó lo prende en el acto")
				_check(not _me.is_burning(), "al que la tiró, no")
				_health = _bot.health
				_next()
		4:
			if _ticks() == 60 or _ticks() == 61:
				var lost: int = _health - _bot.health
				_check(lost >= 18 and lost <= 30, "adentro del fuego pierde unos 25 por segundo (%d)" % lost)
				_bot._respawn_to = _spot + Vector2(-700, -26)
				_step += 1
				_waited = 0
				_started = _net().tick
		5:
			if _ticks() == 6:
				_health = _bot.health
			if _ticks() >= 66:
				var lost: int = _health - _bot.health
				_check(lost >= 7 and lost <= 13 and _bot.is_burning(), "afuera sigue prendido y pierde menos (%d)" % lost)
				_check(fuego._worn.has(_bot.name.to_int()), "se le ven las llamas encima")
				_next()
		6:
			if not _bot.is_burning():
				_check(absi(_ticks() + 66 - 180) < 12, "y se le apaga solo")
				_health = _bot.health
				_next()
		7:
			if _ticks() > 30:
				_check(_bot.health == _health, "apagado no duele")
				_bot.health = 5
				fuego.touch(_bot, 1)
				_next()
		8:
			if _bot.dead:
				_check(_me.kills == 1, "la baja es del que la tiró")
				var body: Node = _game._gore.body_of(_bot.name.to_int())
				_check(body != null and body.kind == _Muerte.FUEGO, "deja un cuerpo quemado")
				_check(body.joined_count() == 9, "entero")
				_check(body._flames != null, "y en llamas")
				_check(not _bot.is_burning(), "muerto ya no se quema")
				_next()
		9:
			var body: Node = _game._gore.body_of(_bot.name.to_int())
			if _bot.dead and _ticks() > 100:
				_check(body != null and body._flames.visible, "arde hasta que vuelve")
				_check(_game._gore.stain_count(_bot.name.to_int()) == 0, "sin sangre")
				_next()
		10:
			if not _bot.dead:
				_next()
		11:
			if _ticks() > 5:
				_check(_game._gore.body_of(_bot.name.to_int()) == null, "al volver se va el cuerpo")
				_check(_bot.health == 100 and not _bot.is_burning(), "y vuelve sano")
				_next()
		12:
			if fuego.fires().is_empty():
				_check(true, "el del piso se apaga")
				_game.tachos.clear_all()
				fuego.light(_spot + Vector2(-30, -10), Vector2.UP, 1)
				_next()
		13:
			if not _game.tachos.all()[0].whole:
				_check(_ticks() > 60, "a un tacho lo calienta y explota (%d ticks)" % _ticks())
				fuego.clear_all()
				_me._respawn_to = _spot + Vector2(-300, -26)
				_next()
		14:
			if _ticks() > 5:
				_me.health = 100
				fuego.light(_me.position + Vector2(20, 0), Vector2.UP, 1)
				_next()
		15:
			if _ticks() > 20:
				_check(_me.is_burning() and _me.health < 100, "el propio también quema (%d)" % _me.health)
				for i in _game.level.spawn_points().size() * 2:
					var point: Vector2 = _game.pick_spawn_point()
					if fuego.at(Rect2(point - Vector2(16, 24), Vector2(32, 48))) != null:
						_check(false, "aparece gente adentro del fuego")
				# Un bot de verdad, parado en el medio, se va.
				_bot.input.profile = "simulado"
				_bot._respawn_to = _me.position + Vector2(10, 0)
				_me._respawn_to = Vector2(200, 1100)
				_next()
		16:
			_bot.health = 100
			if _ticks() > 10 and fuego.at(_bot.hitbox_at_tick(_net().tick)) == null:
				_check(_ticks() < 120, "un bot sale del fuego (%d ticks)" % _ticks())
				fuego.clear_all()
				_check(fuego.fires().is_empty(), "al empezar otra partida no arde nada")
				_me.reset_for_match(_me.position)
				_check(not _me.is_burning() and _me.grenade_bag == 0, "ni nadie")
				print("")
				if _failures == 0:
					print("OK: fuego")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _check_bag(world: Node) -> void:
	_me.grenade_bag = 0
	_check(_me.receive_grenades(2, 1) == 2 and _me.receive_grenades(2, 0) == 1, "entran tres entre todos los tipos")
	_check(world.left_of(_me, 0) == 1 and world.left_of(_me, 1) == 2, "una común y dos molotovs")
	_me.grenade_pick = 0
	world.rotate_pick(_me)
	_check(world.picked(_me) == 1, "cambiar pasa a la otra")
	world.rotate_pick(_me)
	_check(world.picked(_me) == 0, "y vuelve")
	_me.grenade_bag = 2 << 4
	_check(world.picked(_me) == 1, "sin comunes, tira la que tiene")
	world.rotate_pick(_me)
	_check(world.picked(_me) == 1, "y cambiar no hace nada")
	_check(root.get_node("NetworkTime") != null and InputMap.action_get_events("grenade_next").size() >= 1, "hay tecla para cambiar")
	_me.grenade_bag = 0


## En el piso, contra una pared, y desde el aire.
func _check_spread(fuego: Node) -> void:
	var flat: PackedVector3Array = fuego.spread(_spot + Vector2(-200, -10), Vector2.UP)
	_check(flat.size() >= 12 and flat.size() <= 14, "en piso llano ocupa su ancho (%d pedazos)" % flat.size())
	var high: PackedVector3Array = fuego.spread(_spot + Vector2(-200, -120), Vector2.ZERO)
	_check(high.size() == flat.size() and absf(high[0].y - _spot.y) < 3.0, "roto en el aire, cae al piso")

	_wall = StaticBody2D.new()
	_wall.collision_layer = Surface.WORLD_LAYER
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = Vector2(20, 400)
	_wall.add_child(shape)
	_wall.position = _spot + Vector2(-240, -200)
	_game.add_child(_wall)
	_wall.force_update_transform()
	PhysicsServer2D.body_set_state(_wall.get_rid(), PhysicsServer2D.BODY_STATE_TRANSFORM, _wall.global_transform)
	var side: PackedVector3Array = fuego.spread(_wall.position + Vector2(17, 120), Vector2.RIGHT)
	var up := Array(side).filter(func(c: Vector3) -> bool: return c.z != 0.0)
	var behind := Array(side).filter(func(c: Vector3) -> bool: return c.x < _wall.position.x)
	_check(up.size() >= 5, "contra una pared arde la pared (%d pedazos)" % up.size())
	_check(side.size() > up.size() and behind.is_empty(), "chorrea al piso y no pasa del otro lado")
	_wall.free()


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
