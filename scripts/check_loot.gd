extends SceneTree
## Verificación de cofres, inventario, armas del piso y armas de mano. Se corre con:
##   godot --headless --script res://scripts/check_loot.gd
##
## Levanta una partida de verdad con bots quietos: lo que hay que comprobar es quién se
## queda con qué después de abrir, matar, robar y revivir, y eso pasa por varios scripts.

const SMG: int = 1
const RIFLE: int = 3
const KATANA: int = 8

var _failures: int = 0
var _game: Node
var _step: int = 0
var _waited: int = 0
var _me: Node
var _bots: Array[Node] = []
var _chest: Node2D
var _started: int = 0
var _spot := Vector2.ZERO


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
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
			_game._port = 9231
			if not _game.host():
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true
			var tuning := root.get_node("Tuning")
			tuning.bots_loot = 0.0
			tuning.respawn_seconds = 2.0
			tuning.chest_open_seconds = 1.0
			tuning.chest_respawn_seconds = 3.0
			_game.match_flow.start_now()
			_next()

		1:
			var players := _game.get_node("Players").get_children()
			for node in players:
				if node.name.to_int() < 0:
					node.input._is_peaceful = true
			if _game.match_flow.is_live() and players.size() > 3 and _waited > 60:
				_me = _game.get_node("Players/1")
				for node in players:
					if node.name.to_int() < 0:
						_bots.append(node)
				_check_rules()
				_check_start()
				_chest = _game.loot.chests()[1]
				_move(_me, _chest.global_position - Vector2(0, 30))
				_next()

		2:
			# Soltar a mitad de camino empieza de cero.
			if _waited == 30:
				Input.action_press("interact")
			if _me.opening_ticks > 25:
				Input.action_release("interact")
				_check(_chest.closed, "a medio abrir el cofre sigue cerrado")
				_next()

		3:
			if _waited > 20:
				_check(_me.opening_ticks == 0 and _me.opening == null, "soltar la tecla empieza de cero")
				_started = _tick()
				Input.action_press("interact")
				_next()

		4:
			if not _chest.closed:
				Input.action_release("interact")
				var took := _tick() - _started
				_check(absi(took - 60) <= 8, "abrir llevó lo configurado (%d ticks de 60)" % took)
				_check(_me.owned != 1, "el cofre dio un arma (%s)" % _me.weapon_def()["name"])
				_check(_me.weapon_index != 0, "con la pistola en la mano, la nueva se equipa sola")
				_check(_game.loot.chest_at(_me.position) == null, "un cofre abierto no se puede volver a abrir")
				_started = _tick()
				_next()

		5:
			if _chest.closed:
				var took := _tick() - _started
				_check(absi(took - 180) <= 12, "el cofre se renovó a tiempo (%d ticks de 180)" % took)
				_check_ammo()
				_spot = _me.global_position
				_me.take_damage(9999, _bots[0])
				_check(_me.dead, "el jugador murió")
				_check(_game.loot.drop_of(1) != null, "el arma que tenía en la mano quedó en el piso")
				_next()

		6:
			if not _me.dead and _waited > 30:
				_check(_me.owns(RIFLE), "revivir conserva las armas que nadie robó")
				_check(_me.weapon.state.magazines[RIFLE] == 7 and _me.weapon.state.reserves[RIFLE] == 11,
					"y no recarga las balas (%d / %d)" % [
						_me.weapon.state.magazines[RIFLE], _me.weapon.state.reserves[RIFLE]])
				_check(_me.weapon.state.magazines[0] == root.get_node("Weapons").magazine_sizes()[0],
					"la pistola sí vuelve llena")
				_check(_game.loot.drop_of(1) == null, "el arma del piso desapareció al revivir su dueño")

				# Con la pistola no cae nada.
				_bots[0].equip(0)
				_bots[0].take_damage(9999, _me)
				_check(_game.loot.drop_of(_bots[0].name.to_int()) == null, "la pistola no cae al piso")

				_bots[1].receive_weapon(SMG)
				_bots[1].take_damage(9999, _me)
				var drop: Node2D = _game.loot.drop_of(_bots[1].name.to_int())
				_check(drop != null and drop.weapon == SMG, "la del bot sí")
				_check(not _bots[1].dead or _bots[1].owns(SMG), "mientras nadie la agarre, sigue siendo suya")
				_me.owned = 1
				_me.equip(0)
				_move(_me, drop.global_position - Vector2(0, 12))
				_next()

		7:
			if _me.owns(SMG):
				_check(_game.loot.drop_of(_bots[1].name.to_int()) == null, "agarrarla la saca del piso")
				_check(_me.weapon.state.magazines[SMG] == 30 or _me.weapon.state.magazines[SMG] > 0,
					"y viene cargada")
				_next()

		8:
			if not _bots[1].dead and _waited > 10:
				_check(not _bots[1].owns(SMG), "al revivir, al dueño ya no le queda")
				_check(_bots[1].weapon_index == 0 and _bots[1].owns(0), "y vuelve con la pistola")
				_face_off()
				_me.receive_weapon(KATANA)
				_me.equip(KATANA)
				_next()

		9:
			if _tick() - _started > 8:
				_bots[2].health = 100
				_me.input.aim = (_bots[2].global_position - _me.global_position).normalized()
				_check(_me.weapon.fire() != null, "la katana pega sin munición")
				_next()

		10:
			if _waited > 15:
				var lost: int = 100 - _bots[2].health
				_check(lost == int(_me.weapon_def()["damage"]), "y lastima al que tiene al lado (%d)" % lost)
				_bots[2].health = 100
				_face_off()
				_next()

		11:
			if _tick() - _started > 40:
				_face_off()
				_next()

		12:
			if _tick() - _started > 8:
				_check(absf(_me.global_position.x - _bots[2].global_position.x) < 60.0, "sigue al lado")
				_me.input.aim = (_me.global_position - _bots[2].global_position).normalized()
				_check(_me.weapon.fire() != null, "vuelve a pegar")
				_next()

		13:
			if _waited > 15:
				_check(_bots[2].health == 100, "de espaldas no pega")
				_next()

		14:
			print("")
			if _failures == 0:
				print("OK: cofres, inventario, armas del piso y armas de mano")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)
			quit(1 if _failures > 0 else 0)
			return true

	return false


func _check_rules() -> void:
	print("Catálogo:")
	var weapons := root.get_node("Weapons")
	_check(not weapons.differs_from_defaults(), "game_config.json y el catálogo de fábrica coinciden")

	var all: int = (1 << weapons.count()) - 1
	_check(weapons.pick_for_slot(6, 1, 0) == -1, "el 6 no hace nada sin un arma de mano")
	var seen: Array[int] = []
	var current := 0
	for i in 4:
		current = weapons.pick_for_slot(6, all, current)
		seen.append(current)
	_check(seen == [5, 6, 7, 8], "el 6 recorre las cuatro armas de mano %s" % [seen])
	_check(weapons.pick_for_slot(6, all, 8) == 5, "y da la vuelta")

	var given := {}
	for i in 400:
		given[weapons.roll_chest(1, i / 400.0)] = true
	_check(given.size() == 8 and not given.has(0), "de un cofre sale cualquiera menos la pistola")
	given.clear()
	for i in 400:
		given[weapons.roll_chest(all, i / 400.0)] = true
	_check(given.size() == 4 and not given.has(KATANA), "teniendo todo, solo munición")

	# Hay que llegar hasta el otro: cada una tiene que rendir mucho más que la pistola.
	var pistol: Dictionary = weapons.get_def(0)
	for i in weapons.count():
		var def: Dictionary = weapons.get_def(i)
		if def["melee"]:
			var per_hit: float = float(def["damage"]) / pistol["damage"]
			var per_second: float = per_hit * pistol["cooldown_ticks"] / def["cooldown_ticks"]
			_check(per_hit >= 1.5 and maxf(per_hit, per_second) >= 3.0,
				"%s lastima mucho más que la pistola (x%.1f por golpe, x%.1f por segundo)" % [
					def["name"], per_hit, per_second])

	_check(Controls.hint("reload")["text"] == "R", "el aviso de recarga muestra la tecla asignada")
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_X
	InputMap.action_add_event("reload", pad)
	Controls.note_device(pad)
	_check(Controls.hint("reload")["text"] == "X", "y el botón si se está usando un joystick")
	Controls.note_device(InputEventKey.new())
	_check(Controls.hint("reload")["text"] == "R", "y vuelve a la tecla al tocar el teclado")
	InputMap.action_erase_event("reload", pad)

	var bullet: GDScript = load("res://scripts/bullet.gd")
	var body := Rect2(40, -24, 28, 48)
	_check(bullet.strike_point(Vector2.ZERO, Vector2.RIGHT, 60.0, 1.8, body) != Vector2.INF, "un golpe de frente llega")
	_check(bullet.strike_point(Vector2.ZERO, Vector2.LEFT, 60.0, 1.8, body) == Vector2.INF, "uno de espaldas no")
	_check(bullet.strike_point(Vector2.ZERO, Vector2.RIGHT, 30.0, 1.8, body) == Vector2.INF, "uno de lejos tampoco")


func _check_start() -> void:
	print("Partida:")
	var only_pistol := true
	for node in _game.get_node("Players").get_children():
		if node.owned != 1 or node.weapon_index != 0:
			only_pistol = false
	_check(only_pistol, "todos arrancan solo con la pistola")
	_me.equip(RIFLE)
	_check(_me.weapon_index == 0, "no se puede equipar un arma que no se tiene")

	var chests: Array = _game.loot.chests()
	_check(chests.size() >= 6, "el nivel trae %d cofres" % chests.size())
	var space: PhysicsDirectSpaceState2D = _game.get_world_2d().direct_space_state
	for chest: Node2D in chests:
		var at := chest.global_position
		var floor_hit := space.intersect_ray(PhysicsRayQueryParameters2D.create(at - Vector2(0, 20), at + Vector2(0, 8), 1))
		_check(not floor_hit.is_empty() and absf(floor_hit["position"].y - at.y) < 3.0,
			"%s está apoyado en el piso" % chest.name)
		var box := RectangleShape2D.new()
		box.size = Vector2(50, 50)
		var room := PhysicsShapeQueryParameters2D.new()
		room.shape = box
		room.transform = Transform2D(0.0, at - Vector2(0, 29))
		room.collision_mask = 1
		_check(space.intersect_shape(room).is_empty(), "y tiene lugar para pararse adelante")


func _check_ammo() -> void:
	var def: Dictionary = root.get_node("Weapons").get_def(RIFLE)
	if not _me.owns(RIFLE):
		_me.receive_weapon(RIFLE)
	_me.equip(RIFLE)
	var state = _me.weapon.state
	state.reserves[RIFLE] = 0
	_me.receive_weapon(RIFLE)
	_check(state.reserves[RIFLE] == int(def["ammo_pickup"]), "un arma repetida suma munición")
	for i in 9:
		_me.receive_weapon(RIFLE)
	_check(state.reserves[RIFLE] == int(def["ammo_max"]), "hasta el tope")
	state.magazines[RIFLE] = 7
	state.reserves[RIFLE] = 11


func _tick() -> int:
	return root.get_node("NetworkTime").tick


func _move(who: Node, to: Vector2) -> void:
	who._respawn_to = to


## Los dos frente a frente. Se rehace antes de cada golpe: un bot pacífico no dispara,
## pero camina.
func _face_off() -> void:
	_move(_bots[2], _chest.global_position + Vector2(35, -26))
	_move(_me, _chest.global_position + Vector2(-5, -26))
	_started = _tick()


func _next() -> void:
	_step += 1
	_waited = 0


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
