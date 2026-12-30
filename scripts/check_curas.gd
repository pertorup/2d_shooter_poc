extends SceneTree
## Verificación de inyecciones, botiquines y máquinas. Se corre con:
##   godot --headless --script res://scripts/check_curas.gd
##
## Desde que empieza la partida se rehacen diez ticks por cuadro, que es lo que pasa contra
## un cliente de verdad: ver la nota de PROFUNDIDAD en check_jetpack.gd. Curarse frena al
## personaje, así que tiene que dar lo mismo la segunda vez.

const DEPTH: int = 10

var _failures: int = 0
var _game: Node
var _step: int = 0
var _waited: int = 0
var _me: Node
var _bot: Node
var _machine: Node2D
var _started: int = 0
var _y: float = 0.0
var _ammo: int = 0
var _kit: Node2D
var _seen: Dictionary = {}


func _initialize() -> void:
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	_waited += 1
	if _waited > 1000:
		printerr("  [FALLA] el paso %d no terminó nunca" % _step)
		quit(1)
		return true

	match _step:
		0:
			_game._port = 9233
			if not _game.host():
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true
			var tuning := root.get_node("Tuning")
			tuning.bots_loot = 0.0
			tuning.syringe_seconds = 0.5
			tuning.medkit_seconds = 1.0
			tuning.machine_hold_seconds = 0.5
			tuning.machine_recharge_seconds = 2.0
			tuning.medkit_spawn_min = 100.0
			tuning.medkit_spawn_max = 100.0
			tuning.jetpack_max_items = 0.0
			_game.match_flow.start_now()
			_next()

		1:
			var players := _game.get_node("Players").get_children()
			for node in players:
				if node.name.to_int() < 0:
					node.input._is_peaceful = true
					_bot = node
			if _game.match_flow.is_live() and players.size() > 3 and _waited > 60:
				_me = _game.get_node("Players/1")
				_redo_past()
				_check_places()
				_check(_me.syringes == 0 and _me.medkits == 0, "se arranca sin curaciones")
				_machine = _game.loot.machines()[1]
				_move(_machine.global_position - Vector2(0, 30))
				_next()

		2:
			if _ticks() > 20:
				_check(_game.loot.goal_at(_me) == _machine, "se llega a la máquina parado adelante")
				Input.action_press("interact")
				_next()

		3:
			if _me.syringes == 1:
				_check(absi(_ticks() - 30) <= 6, "la máquina tardó lo configurado (%d ticks de 30)" % _ticks())
				_check(not _machine.charged(_tick()), "y quedó vacía")
				_next()

		4:
			if _at(60):
				_check(absf(_machine.charge(_tick()) - 0.5) < 0.05, "la barra va por la mitad a mitad de camino")
				_check(_me.syringes == 1, "vacía no da otra aunque se deje apretado")
			if _me.syringes == 2:
				_check(absi(_ticks() - 150) <= 8, "recargada, vuelve a dar (%d ticks de 150)" % _ticks())
				_next()

		5:
			if _ticks() > 160:
				_check(_me.syringes == 2 and _machine.charged(_tick()), "con dos encima no da más ni se gasta")
				Input.action_release("interact")
				_hold("syringe")

		6:
			if _ticks() > 40:
				_check(_me.heal_kind == 0 and _me.syringes == 2, "con la vida completa no se gasta")
				Input.action_release("syringe")
				_me.health = 30
				_next()

		7:
			if _at(5):
				_hold("syringe")
		8:
			if _ticks() >= 15:
				_check(_me.is_healing(), "se está curando")
				Input.action_release("syringe")
				_next()
		9:
			if _ticks() > 10:
				_check(_me.health == 30 and _me.syringes == 2 and not _me.is_healing(), "soltar a la mitad no cura ni gasta")
				_y = _me.position.y
				for action in ["shoot", "jump", "move_right"]:
					Input.action_press(action)
				_hold("syringe")
		10:
			# El primer tick puede llegar a saltar o tirar: todavía no se estaba curando.
			if _at(5):
				_check(_me.is_healing(), "se cura apretando todo a la vez")
				_ammo = _me.weapon.state.ammo()
			if _at(24):
				var top: float = root.get_node("Tuning").speed * root.get_node("Tuning").crouch_speed_scale
				_check(absf(_me.velocity.x - top) < 2.0, "camina lento (%.0f px/s)" % _me.velocity.x)
				_check(absf(_me.position.y - _y) < 3.0, "no salta (%.1f px)" % (_me.position.y - _y))
				_check(_me.weapon.state.ammo() == _ammo, "no dispara")
				_check(_me.health == 30, "y la vida llega recién al final")
			if _me.health > 30:
				_check(absi(_ticks() - 30) <= 6, "la inyección tardó lo configurado (%d ticks de 30)" % _ticks())
				_check(_me.health == 70 and _me.syringes == 1, "dio 40 de vida y se gastó una")
				for action in ["shoot", "jump", "move_right"]:
					Input.action_release(action)
				_next()
		11:
			if _ticks() > 80:
				_check(_me.syringes == 1 and _me.health == 70, "dejarla apretada no gasta la otra")
				Input.action_release("syringe")
				_game.loot.spawn_kit()
				_kit = _game.loot.kits()[0]
				_check(_game.level.pickup_points().has(_kit.position), "el botiquín aparece en un punto del mapa")
				_check(not _game.free_pickup_points().has(_kit.position), "y ese punto queda ocupado")
				_move(_kit.position)
				_next()
		12:
			if _me.medkits == 1:
				_check(_game.loot.kits().is_empty(), "agarrarlo lo saca del mapa")
				_game.loot.spawn_kit()
				_move(_game.loot.kits()[0].position)
				_next()
		13:
			if _ticks() > 20:
				_check(_me.medkits == 1 and _game.loot.kits().size() == 1, "con uno encima, el otro queda para los demás")
				_me.health = 7
				_me.weapon.state.set_ammo(3)
				_me.weapon.state.request_reload(_tick(), _me.weapon_def())
				_check(_me.weapon.reload_active(), "estaba recargando")
				_hold("medkit")
		14:
			if _at(20):
				_check(not _me.weapon.reload_active(), "curarse corta la recarga")
				_me.take_damage(5, _bot)
				_check(_me.health == 2 and _me.is_healing(), "un tiro no corta la curación")
			if _me.health > 7:
				_check(absi(_ticks() - 60) <= 6, "el botiquín tardó lo configurado (%d ticks de 60)" % _ticks())
				_check(_me.health == 100, "y llenó la vida entera")
				Input.action_release("medkit")
				_next()
		15:
			if _at(5):
				_me.health = 20
				_hold("syringe")
		16:
			if _at(15):
				_check(_me.is_healing(), "curándose de nuevo")
				_me.take_damage(999, _bot)
				_next()
		17:
			if _at(40):
				_check(_me.dead and _me.heal_kind == 0 and _me.health == 0, "morir la corta")
				_check(_me.syringes == 1, "y lo que llevaba no se pierde")
				Input.action_release("syringe")
				_check_bot()
				_next()
		18:
			if _bot.health > 30:
				_check(_bot.health == 70 and _bot.syringes == 0, "un bot lastimado se cura solo")
				print("")
				if _failures == 0:
					print("OK: inyecciones, botiquines y máquinas")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _check_places() -> void:
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	var machines: Array = _game.loot.machines()
	_check(machines.size() == 3, "el nivel trae %d máquinas" % machines.size())
	for machine: Node2D in machines:
		var at := machine.global_position
		for side: float in [-22.0, 22.0]:
			var from := at + Vector2(side, -20)
			var hit := space.intersect_ray(PhysicsRayQueryParameters2D.create(from, from + Vector2(0, 28), 1))
			_check(not hit.is_empty() and absf(hit["position"].y - at.y) < 3.0, "%s apoya en el piso" % machine.name)
		var box := RectangleShape2D.new()
		box.size = Vector2(48, 74)
		var room := PhysicsShapeQueryParameters2D.new()
		room.shape = box
		room.transform = Transform2D(0.0, at - Vector2(0, 40))
		room.collision_mask = 1
		_check(space.intersect_shape(room).is_empty(), "y entra sin tocar nada")
		for chest: Node2D in _game.loot.chests():
			_check_silent(not chest.reach_rect().intersects(machine.reach_rect()), "%s no se pisa con un cofre" % machine.name)


## Un bot solo, lejos de todos, con poca vida y una inyección.
func _check_bot() -> void:
	for node in _game.get_node("Players").get_children():
		if node != _bot and node != _me:
			node.queue_free()
	_bot._respawn_to = Vector2(200, 1100)
	_move(Vector2(3200, 1100))
	_bot.health = 30
	_bot.syringes = 1


func _redo_past() -> void:
	var rollback := root.get_node("NetworkRollback")
	rollback.before_loop.connect(func() -> void:
		var from: int = _tick() - DEPTH
		rollback.notify_resimulation_start(from)
		rollback.mutate(_me, from)
	)


func _hold(action: String) -> void:
	Input.action_press(action)
	_next()


func _move(to: Vector2) -> void:
	_me._respawn_to = to


func _tick() -> int:
	return root.get_node("NetworkTime").tick


func _ticks() -> int:
	return _tick() - _started


## Una sola vez por paso: en headless hay varios cuadros por tick.
func _at(ticks: int) -> bool:
	if _ticks() < ticks or _seen.has(ticks):
		return false

	_seen[ticks] = true
	return true


func _next() -> void:
	_seen.clear()
	_step += 1
	_waited = 0
	_started = _tick()


func _check_silent(condition: bool, description: String) -> void:
	if not condition:
		_check(false, description)


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
