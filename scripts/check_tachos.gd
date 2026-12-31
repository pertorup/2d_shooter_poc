extends SceneTree
## Verificación de los tachos explosivos. Se corre con:
##   godot --headless --script res://scripts/check_tachos.gd

var _failures: int = 0
var _game: Node
var _me: Node
var _bot: Node
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _spot: Vector2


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
			_game._port = 9262
			if not _game.host():
				quit(1)
				return true
			var tuning := root.get_node("Tuning")
			tuning.barrel_respawn_seconds = 3.0
			tuning.jetpack_max_items = 0.0
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						if _bot == null:
							_bot = node
							# Sin perfil de bot lee el teclado, que nadie toca: se queda quieto.
							node.input.profile = "humano"
							node.input._is_peaceful = true
						else:
							node.queue_free()
				_check_places()
				_spot = _tacho(0).global_position
				# El tirador lejos, y la víctima al lado del tacho.
				_me._respawn_to = _spot + Vector2(-260, -30)
				_next()
		2:
			if _ticks() > 25:
				_shoot(_me, _spot + Vector2(-200, -20), 20)
				_next()
		3:
			if _ticks() > 20:
				_check(_tacho(0).health == 40 and _tacho(0).whole, "un tiro de pistola lo lastima (%d)" % _tacho(0).health)
				_shoot(_me, _spot + Vector2(0, -20), 20)
				_next()
		4:
			if _ticks() > 20:
				_check(_tacho(0).health == 40, "parado adelante se puede tirar sin pegarle")
				_shoot(_me, _spot + Vector2(-200, -20), 20)
				_next()
		5:
			if _ticks() > 20:
				_bot._respawn_to = _spot + Vector2(50, -26)
				_next()
		6:
			if _ticks() > 3:
				_bot.health = 60
				_me.kills = 0
				_me.health = 100
				_shoot(_me, _spot + Vector2(-200, -20), 20)
				_next()
		7:
			if not _tacho(0).whole:
				_check(not _tacho(0).visible, "al tercero explota y desaparece")
				_check(_bot.dead and _me.kills == 1, "mata al que estaba al lado y la baja es del que tiró (vida %d)" % _bot.health)
				_check(_me.health == 100, "al que tiró de lejos no le hace nada")
				_next()
		8:
			if _tacho(0).whole:
				_check(absi(_ticks() - 180) <= 6, "vuelve a su tiempo (%d ticks de 180)" % _ticks())
				_check(_tacho(0).health == 60 and _tacho(0).visible, "entero")
				_me._respawn_to = _spot + Vector2(-40, -26)
				_next()
		9:
			if _ticks() > 3:
				_me.health = 100
				_game.tachos.damage(0, 60, _me)
				_check(_me.health < 100, "al que lo explota de cerca también le pega (%d)" % _me.health)
				_check(_me.kills == 1, "sin contarse una baja")
				_me._respawn_to = Vector2(200, 1100)
				_next()
		10:
			if _tacho(0).whole:
				# Dos juntos: el segundo salta un rato después, no en el mismo tick.
				_tacho(1).position = _spot + Vector2(90, 0)
				_game.tachos.damage(0, 60, _me)
				_check(_tacho(1).whole, "el de al lado no salta en el mismo instante")
				_next()
		11:
			if not _tacho(1).whole:
				_check(absi(_ticks() - 12) <= 2, "salta en cadena (%d ticks)" % _ticks())
				_game.tachos.clear_all()
				_check(_game.tachos.all().all(func(t: Node) -> bool: return t.whole and t.health == 60),
					"al empezar otra partida están todos enteros")
				_game.tachos.blast(_spot + Vector2(-30, -20), 110.0, 70, _me)
				_check(_tacho(0).health < 60 or not _tacho(0).whole, "un cohete también les pega")
				print("")
				if _failures == 0:
					print("OK: tachos explosivos")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _check_places() -> void:
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	var radius: float = root.get_node("Tuning").barrel_radius
	var all: Array = _game.tachos.all()
	_check(all.size() >= 6, "el nivel trae %d tachos" % all.size())
	for tacho: Node2D in all:
		var at := tacho.global_position
		var hit := space.intersect_ray(PhysicsRayQueryParameters2D.create(at - Vector2(0, 20), at + Vector2(0, 20), 1))
		_check(not hit.is_empty() and absf(hit["position"].y - at.y) < 3.0, "%s apoya en el piso" % tacho.name)
		for spawn: Vector2 in _game.level.spawn_points():
			if spawn.distance_to(at) < radius + 40.0:
				_check(false, "%s está encima de donde se aparece %s" % [tacho.name, spawn])


## Una bala de verdad, por el mismo camino que las del juego.
func _shoot(who: Node, from: Vector2, amount: int) -> void:
	var bullet := (load("res://scenes/bullet.tscn") as PackedScene).instantiate()
	bullet.shooter = who
	bullet.damage = amount
	bullet.compensation_tick = root.get_node("NetworkTime").tick
	_game.get_node("Projectiles").add_child(bullet)
	bullet.global_position = from


func _tacho(index: int) -> Node2D:
	return _game.tachos.all()[index]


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
