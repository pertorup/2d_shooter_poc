extends SceneTree
## Verificación de la rotación de escenarios. Se corre con:
##   godot --headless --script res://scripts/check_escenarios.gd
##
## Lo que puede salir mal no es elegir el siguiente, sino que quede algo del anterior: un
## piso, un cofre, una escalera o una luz que ya no están.

const LIMIT: int = 900
const FIRST: String = "arena_01"
const SECOND: String = "plantilla"

var _failures: int = 0
var _game: Node
var _step: int = 0
var _waited: int = 0
var _landed: float = 0.0


func _initialize() -> void:
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	_waited += 1
	if _waited > LIMIT:
		_check(false, "el paso %d no terminó" % _step)
		return _finish()

	var flow: Node = _game.match_flow
	var maps: Node = _game.escenarios
	match _step:
		0:
			_check(not maps.exists("../../main") and not maps.exists("no_existe"), "un nombre inventado no carga nada")
			maps.rotation.assign([FIRST, SECOND])
			_game._port = 9257
			if not _game.host(true):
				quit(1)
				return true
			_next()
		1:
			if root.get_node("NetworkTime").tick > 5:
				_check(maps.current == FIRST, "se empieza por el primero")
				flow.start_now()
				_game.sala.add(7)
				_game._request_spawn(7)
				_next()
		2:
			if flow.is_live():
				_check(_me()._ladders.size() > 0, "el primero tiene escaleras")
				_game.get_node("Vision")._level_lights()
				_me().kills = flow.kill_limit
				flow.results_seconds = 0.2
				flow.lobby_wait_seconds = 300.0
				_next()
		3:
			if flow.phase == flow.Phase.LOBBY:
				var level: Node = _game.level
				_check(maps.current == SECOND and level.title == "Plantilla", "al terminar se pasa al segundo")
				_check(_game.get_node("Level") == level and level.get_index() == 0, "en el mismo lugar de la escena")
				_check(_game.loot.chests().size() == level.chest_points().size()
					and _game.loot.chests()[0].position == level.chest_points()[0], "con sus propios cofres")
				_check(_game.loot.machines().size() == 1, "y su máquina")
				_check(_me()._ladders.is_empty(), "sin las escaleras del anterior")
				_check(_game.get_node("Vision")._level_lights() == level.lights(), "ni sus luces")
				_check(level.spawn_points().any(func(at: Vector2) -> bool: return at.distance_to(_me().position) < 60.0),
					"y la gente aparece en sus puntos %s" % _me().position)
				_next()
		4:
			if _waited > 150:
				_landed = _me().position.y
				_check(_landed > 700.0 and _landed < 940.0, "parada sobre el piso nuevo (y=%.0f)" % _landed)
				flow.start_now()
				flow._to_lobby()
				_next()
		5:
			if flow.is_live():
				_me().queue_free()
				_game.sala.remove(7)
				_next()
		6:
			if flow.phase == flow.Phase.IDLE:
				_check(maps.current == FIRST, "si se van todos también rota, y después del último vuelve el primero")
				maps.rotation.assign([FIRST])
				var before: Node = _game.level
				maps.advance()
				_check(_game.level == before, "con uno solo no se recarga nada")
				return _finish()

	return false


func _me() -> Node:
	return _game.get_node("Players").get_node("7")


func _next() -> void:
	_step += 1
	_waited = 0


func _finish() -> bool:
	print("")
	if _failures == 0:
		print("OK: cada partida va al escenario siguiente y no queda nada del anterior")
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
