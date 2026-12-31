extends SceneTree
## Verificación de la sala: nombres, "listo", revancha, inactivos y pausa. Se corre con:
##   godot --headless --script res://scripts/check_sala.gd
##
## Las personas son inventadas, como en check_match.gd: lo que se prueba es lo que decide
## el servidor. El plazo de la sala se deja largo a propósito, así que si la partida
## arranca es porque estaban todos listos.

const LIMIT: int = 900

var _failures: int = 0
var _game: Node
var _step: int = 0
var _waited: int = 0

## A quiénes echó la sala.
var _removed: Array[int] = []
var _afk_from: int = -1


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
	var sala: Node = _game.sala
	match _step:
		0:
			_check(sala.clean_name("  [b]Rulo[/b]\n ") == "bRulob", "el nombre pierde lo que no se puede dibujar")
			_check(sala.clean_name("¡¡!!") == sala.NAMELESS, "sin nada legible queda el de fábrica")
			_check(sala.clean_name("x".repeat(500)).length() == sala.MAX_NAME, "y tiene un largo máximo")
			var ranking: GDScript = load("res://scripts/menu/ranking.gd")
			_check(ranking.rows(6, 2).size() == 6, "el ranking muestra a todos si son pocos")
			_check(ranking.rows(16, 4).size() == 10, "y diez si son muchos")
			_check(ranking.rows(16, 12).size() == 11 and ranking.rows(16, 12)[10] == 12, "con la fila propia aparte si no entra")
			_game._port = 9253
			if not _game.host(true):
				quit(1)
				return true
			_next()
		1:
			if root.get_node("NetworkTime").tick > 5:
				flow.lobby_wait_seconds = 300.0
				flow.countdown_seconds = 0.2
				flow.results_seconds = 300.0
				_enter(7, "Rulo", 3)
				_enter(8, "rulo", 3)
				_next()
		2:
			if flow.phase == flow.Phase.LOBBY and _player(8) != null:
				_check(sala.name_of(7) == "Rulo" and sala.name_of(8) == "rulo 2", "dos con el mismo nombre se distinguen")
				_check(_game._color_of[&"7"] == 3, "el primero recibe el color que pidió")
				_check(_game._color_of[&"8"] != 3, "el segundo, otro")
				sala.set_ready(7, true)
				_check(not sala.everyone_ready(), "con uno listo no alcanza")
				_next()
		3:
			if _waited > 60:
				_check(flow.phase == flow.Phase.LOBBY, "y la sala sigue esperando")
				sala.set_ready(8, true)
				_next()
		4:
			if flow.is_live():
				_check(true, "con todos listos arranca sin esperar el plazo")
				_player(7).kills = flow.kill_limit
				_next()
		5:
			if flow.phase == flow.Phase.RESULTS:
				_check(not sala.is_ready(7), "el marcador final empieza sin nadie listo")
				_check(flow.accepts_joins(), "y ya se puede entrar")
				sala.set_ready(7, true)
				sala.set_ready(8, true)
				_next()
		6:
			# Con todos listos la sala dura un tick, y un cuadro atrasado procesa varios
			# juntos: la cuenta regresiva también vale, que es la misma sala.
			if flow.phase in [flow.Phase.LOBBY, flow.Phase.COUNTDOWN]:
				_check(_player(7) != null and _player(8) != null, "la revancha conserva a las personas")
				_check(_player(7).kills == 0 and not _player(7).dead, "de cero")
				_check(_game._bot_ids.is_empty(), "y sin bots en la sala")
				_next()
		7:
			if flow.is_live():
				_check(flow.serial == 2, "y arranca la segunda partida")
				sala.afk_seconds = 1.0
				sala.removed.connect(func(id: int) -> void: _removed.append(id))
				_player(7).input.movement = 1.0
				_next()
		8:
			# Uno se mueve y el otro no: solo se mira a quién echa.
			_player(7).input.movement = 1.0
			var tick: int = root.get_node("NetworkTime").tick
			if _afk_from < 0:
				_afk_from = tick
			# En ticks y no en cuadros: sin pantalla, los cuadros vuelan.
			if tick - _afk_from > 90:
				_check(tick - sala._last_active[7] < 5, "el que juega cuenta como activo")
				_check(_removed == [8], "el inactivo pierde el lugar, y solo él %s" % [_removed])
				_game.leave_session()
				_check(_game._menu.visible and sala.people.is_empty() and flow.phase == flow.Phase.IDLE,
					"al salir vuelve el menú y no queda nada de la partida")
				_next()
		9:
			if _waited > 10:
				# El mismo proceso, otra partida, ahora jugando.
				_check(_game.host(), "se puede volver a hostear")
				_next()
		10:
			if _player(1) != null:
				_check(not _game._menu.visible, "jugando no hay menú")
				_key(KEY_ESCAPE)
				_key(KEY_D)
				_next()
		11:
			if _waited > 20:
				_check(_game._menu.visible and Controls.paused, "Esc abre la pausa")
				_check(_player(1).input.movement == 0.0, "y el personaje no escucha las teclas")
				_key(KEY_ESCAPE)
				_next()
		12:
			if _waited > 20:
				_check(not _game._menu.visible, "Esc de nuevo la cierra")
				_check(_player(1).input.movement > 0.0, "y vuelve a escucharlas")
				_key(KEY_ENTER)
				_next()
		13:
			if flow.phase != flow.Phase.LOBBY:
				_check(true, "Enter marca listo, y solo alcanza para arrancar")
				_game.leave_session()
				root.get_node("Tuning").fill_with_bots = 0.0
				root.get_node("Tuning").match_size = 3.0
				sala.afk_seconds = 0.2
				_removed.clear()
				_next()
		14:
			if _waited == 10:
				_game.host(true)
			elif _waited == 40:
				_enter(7, "Uno", 0)
			elif _waited == 60:
				sala.set_ready(7, true)
				flow.countdown_seconds = 0.2
			elif _waited == 200:
				_check(flow.phase == flow.Phase.LOBBY and flow.phase_end_tick < 0,
					"sin bots, uno solo espera sin plazo aunque esté listo")
				_check(_removed.is_empty(), "y esperar quieto no es estar inactivo")
				_enter(8, "Dos", 1)
			elif _waited == 260:
				_check(flow.phase == flow.Phase.LOBBY, "con dos y uno sin marcar, sigue esperando")
				_enter(9, "Tres", 2)
				_next()
		15:
			if flow.is_live():
				_check(_game.human_count() == 3 and _game._bot_ids.is_empty(), "al llenarse arranca, sin bots")
				return _finish()

	return false


func _enter(id: int, wanted: String, color: int) -> void:
	_game.sala.note_request(id, wanted, color)
	_game.sala.add(id)
	_game._request_spawn(id)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	Input.parse_input_event(event)


func _player(id: int) -> Node:
	return _game.get_node("Players").get_node_or_null(NodePath(str(id)))


func _next() -> void:
	_step += 1
	_waited = 0


func _finish() -> bool:
	print("")
	if _failures == 0:
		print("OK: la sala junta gente, arranca cuando están listos y ofrece la revancha")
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
