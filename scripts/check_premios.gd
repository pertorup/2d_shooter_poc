extends SceneTree
## Verificación del arma de las plataformas altas y de qué granadas dan los cofres:
##   godot --headless --script res://scripts/check_premios.gd

var _failures: int = 0
var _game: Node
var _me: Node
var _prize: Node2D
var _rocket: int = -1
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _told: Array[String] = []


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

	var tuning := root.get_node("Tuning")
	match _step:
		0:
			_game._port = 9275
			if not _game.host():
				quit(1)
				return true
			tuning.bots_loot = 0.0
			tuning.prize_respawn_seconds = 3.0
			tuning.jetpack_max_items = 0.0
			_game.match_flow.start_now()
			_started = _tick()
			_next()
		1:
			if _game.match_flow.is_live():
				_check(_tick() - _started < 30, "arranque directo: se juega a los %d ticks" % (_tick() - _started))
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					if node.name.to_int() < 0:
						node.input._is_peaceful = true
				_game.loot.notice.connect(func(text: String, _color: Color) -> void: _told.append(text))
				_check_turns(tuning)
				_check_place()
				_me.grenade_bag = 0
				_told.clear()
				_me._respawn_to = _prize.global_position - Vector2(0, 26)
				_next()
		2:
			if _waited == 40:
				_check(_prize.available, "parado encima no se levanta solo")
				Input.action_press("interact")
			if not _prize.available:
				Input.action_release("interact")
				_check(_me.owns(_rocket) and _me.weapon_index == _rocket, "con la tecla da el lanzacohetes, en la mano")
				_check(_me.grenade_bag == 1 + (1 << 4), "y una granada de cada tipo")
				_check(_told.size() == 3, "lo avisa %s" % [_told])
				_check(_game.loot.prizes()[1].available, "la otra plataforma sigue con lo suyo")
				_started = _tick()
				# Parado ahí lo volvería a agarrar en el mismo tick en que vuelve.
				_me._respawn_to = Vector2(200, 1100)
				_next()
		3:
			if _prize.available:
				_check(absi(_tick() - _started - 180) < 12, "vuelve a su tiempo (%d ticks de 180)" % (_tick() - _started))
				_check(_prize.offer() == "lanzallamas", "con la otra arma (%s)" % _prize.offer())
				_check(_game.loot.prizes()[1].offer() == "lanzallamas", "la que nadie tocó sigue con la suya")
				# Para lo que sigue hace falta la que ya tiene.
				_prize.turn = 0
				_me._respawn_to = _prize.global_position - Vector2(0, 26)
				_next()
		4:
			if not _prize.available:
				var state = _me.weapon.state
				_check(state.reserves[_rocket] > 0, "al que ya lo tiene le suma balas (%d)" % state.reserves[_rocket])
				state.reserves[_rocket] = int(root.get_node("Weapons").get_def(_rocket)["ammo_max"])
				_started = _tick()
				_next()
		5:
			if _tick() - _started > 260:
				_check(_prize.available, "al que lo tiene lleno no se le gasta")
				_game.loot._take_prize(0, _tick() + 9999, 1, false)
				_game.loot.clear_all()
				_check(_prize.available and _prize.offer() == "rocket", "en otra partida está de nuevo, desde la primera")
				print("")
				if _failures == 0:
					print("OK: premios y granadas de los cofres")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _check_place() -> void:
	_check(_game.loot.prizes().size() == 2, "hay una en cada plataforma alta")
	_prize = _game.loot.prizes()[0]
	_rocket = _prize.weapon()
	_check(_rocket > 0 and _game.loot.prizes()[1].weapon() > 0, "las dos armas existen en el catálogo")
	_check(_rocket != _game.loot.prizes()[1].weapon(), "y empiezan con una distinta")
	for prize: Node2D in _game.loot.prizes():
		for chest: Node2D in _game.loot.chests():
			if chest.global_position.distance_to(prize.global_position) < 200.0:
				_check(false, "quedó un cofre al lado")


## Abriendo cofres como alguien que no tira ninguna, que es cuando se notaba.
func _check_turns(tuning: Node) -> void:
	var without := 0
	var first := 0
	for i in 400:
		_me.grenade_bag = 0
		_me.molotov_turn = randf()
		_game.loot.give_chest_grenades(_me)
		first += 1 if _me.grenade_bag >> 4 > 0 else 0
		_game.loot.give_chest_grenades(_me)
		if _me.grenade_bag >> 4 == 0 or _me.grenade_bag & 15 == 0:
			without += 1
	_check(without == 0, "con dos cofres siempre hay de los dos tipos (%d de 400 sin alguno)" % without)
	_check(first > 140 and first < 260, "y el primero no se sabe cuál trae (molotov %d de 400)" % first)

	var turn: float = _me.molotov_turn
	_told.clear()
	_game.loot.give_chest_grenades(_me)
	_check(_me.molotov_turn == turn and _told.size() == 1, "con la bolsa llena avisa y no gasta el turno %s" % [_told])

	for chance: float in [0.0, 1.0]:
		tuning.molotov_chance = chance
		var fire := 0
		for i in 20:
			_me.grenade_bag = 0
			_game.loot.give_chest_grenades(_me)
			fire += 1 if _me.grenade_bag >> 4 > 0 else 0
		_check(fire == int(20 * chance), "con la proporción en %d, %d de 20" % [chance, fire])
	tuning.molotov_chance = 0.5


func _tick() -> int:
	return root.get_node("NetworkTime").tick


func _next() -> void:
	_step += 1
	_waited = 0


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  [ok] ", what)
	else:
		_failures += 1
		printerr("  [FALLA] ", what)
