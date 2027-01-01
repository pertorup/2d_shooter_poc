extends SceneTree
## Verificación del cambio de arma por teclado con bots en la partida. Se corre con:
##   godot --headless --script res://scripts/check_weapon_switch.gd
##
## Existe por un bug concreto que se escapó de todas las demás pruebas: con bots,
## apretar 1..6 no cambiaba el arma; sin bots, sí.
##
## La causa era que el guardia de `_unhandled_key_input` preguntaba por la
## autoridad del input, y a los bots los maneja el servidor: en la máquina que
## hostea, esa pregunta contesta **true para los diez bots también**. Los once
## personajes escuchaban el teclado, y como el input no manejado se reparte de
## abajo hacia arriba del árbol, el que atendía era siempre un bot — se cambiaba
## el arma a sí mismo y consumía la tecla.
##
## Por eso esta prueba levanta la partida de verdad, con bots, e inyecta la tecla
## por el mismo camino que el teclado real. Probar el predicado suelto no habría
## servido: lo que fallaba era a quién le llegaba el evento.

const SLOT: int = 2  # la escopeta
const RIFLE: int = 3

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	# get_tree().current_scene lo consultan el arma, la bala y el HUD.
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			# Un puerto propio para no chocar con una partida de verdad abierta.
			_game._port = 9207
			if not _game.host():
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true
			# Sin sala de espera: esta prueba mide otra cosa y los veinticinco
			# segundos del ciclo normal la harian medir el reloj de la maquina.
			# Ver [method MatchFlow.start_now].
			_game.match_flow.start_now()
			_phase = 1

		1:
			# Esperar a que estén el personaje propio y los bots.
			# [b]Se espera a que la partida este EN JUEGO, no solo a que haya
			# personajes.[/b] El personaje propio aparece al abrir el servidor,
			# o sea durante la sala de espera, y el arranque de la partida
			# resetea a todo el mundo: cualquier cosa que esta prueba prepare
			# antes de ese momento queda borrada. Costo dos de cada cuatro
			# corridas de check_jetpack antes de verse.
			_waited += 1
			if _game.match_flow.is_live() and _players().get_child_count() > 1:
				_phase = 2
			elif _waited > 600:
				printerr("los jugadores nunca aparecieron")
				quit(1)
				return true

		2:
			_describe()
			# Se arranca solo con la pistola.
			_local().receive_weapon(RIFLE)
			_local().receive_weapon(SLOT)
			_local().equip(0)
			_press(KEY_3)
			_phase = 3
			_waited = 0

		3:
			# La tecla se procesa en el frame siguiente al de inyectarla.
			_waited += 1
			if _waited > 4:
				_verify()
				_phase = 4

		4:
			print("")
			if _failures == 0:
				print("OK: la tecla cambia el arma del jugador y no la de un bot")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


func _players() -> Node:
	return _game.get_node("Players")


func _local() -> Node:
	return _players().get_node_or_null(NodePath(str(_game.multiplayer.get_unique_id())))


func _describe() -> void:
	var bots := 0
	for player in _players().get_children():
		if player.name.to_int() < 0:
			bots += 1

	print("Partida de prueba: 1 persona (peer %d) y %d bots" % [
		_game.multiplayer.get_unique_id(), bots,
	])
	print("  todos los bots contestan is_multiplayer_authority()=%s en el host," % [
		_players().get_child(1).input.is_multiplayer_authority() if bots > 0 else "n/d"
	])
	print("  que es exactamente por qué ese guardia no servía.")


func _press(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	# El mismo camino que una tecla real: entra por el viewport y baja a los
	# _unhandled_key_input de todo el árbol.
	Input.parse_input_event(event)
	print("Apretando la tecla %d..." % (keycode - KEY_1 + 1))


func _verify() -> void:
	var local := _local()
	if local == null:
		_check(false, "el jugador propio existe")
		return

	# El nombre se lee del propio personaje y no del autoload Weapons: en una
	# corrida con --script los singletons no están resueltos en tiempo de
	# compilación, que es la misma razón por la que game.gd usa preload en vez de
	# class_name.
	_check(local.weapon_index == SLOT, "el jugador propio quedó con el arma %d (%s)" % [
		SLOT + 1, local.weapon_def()["name"],
	])

	# La rueda recorre las tres y da la vuelta, también en la misma tanda de eventos.
	local.equip(0)
	local._asked_tick = -1000
	var seen: Array[int] = []
	for button in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		var notch := InputEventMouseButton.new()
		notch.button_index = button
		notch.pressed = true
		Input.parse_input_event(notch)
		Input.flush_buffered_events()
		seen.append(local.weapon_index)
	_check(seen == [RIFLE, SLOT, 0, SLOT], "la rueda pasa de arma y da la vuelta %s" % [seen])

	# Lo que rompía antes: la tecla se la quedaba un bot.
	var moved: Array[String] = []
	for player in _players().get_children():
		if player.name.to_int() < 0 and player.weapon_index != 0:
			moved.append(String(player.name))

	_check(moved.is_empty(), "ningún bot cambió de arma%s" % (
		"" if moved.is_empty() else " (cambiaron: %s)" % ", ".join(moved)
	))

	# Y que el predicado distinga bien, que es el arreglo en sí.
	var locals := 0
	for player in _players().get_children():
		if player.is_local_player():
			locals += 1

	_check(locals == 1, "exactamente un personaje se declara local (son %d)" % locals)

	_verify_headshot()
	_verify_default_controls()


## Los controles de fábrica, que hoy son los únicos.
##
## Se comprueban porque son un índice dentro de una lista: agregar o mover un
## esquema los cambia sin que nada falle, y el síntoma —el personaje que no
## responde -sólo aparece jugando. El esquema 0 además tiene que coincidir con lo
## guardado en project.godot, que es lo que vale la primera vez que alguien abre
## el juego.
func _verify_default_controls() -> void:
	Controls.apply(Controls.DEFAULT_SCHEME)

	var expected := {
		"move_left": KEY_A, "move_right": KEY_D, "jump": KEY_W, "crouch": KEY_S,
		"reload": KEY_R,
	}
	for action in expected:
		_check(Controls.keycode_of(action) == expected[action],
			"%s está en %s" % [action, OS.get_keycode_string(expected[action])])

	var shoot := Controls.event_of("shoot") as InputEventMouseButton
	_check(shoot != null and shoot.button_index == MOUSE_BUTTON_LEFT,
		"disparar está en el clic izquierdo")
	var grenade := Controls.event_of("grenade") as InputEventMouseButton
	_check(grenade != null and grenade.button_index == MOUSE_BUTTON_RIGHT, "la granada, en el derecho")
	_check(Controls.aim_device == Controls.DEVICE_MOUSE, "se apunta con el mouse")


## El cartel de HEADSHOT es el mismo bug con otra ropa.
##
## Se avisaba usando la autoridad del input del tirador, que para un bot es el
## servidor: en la máquina que hostea, cada headshot de cada bot le encendía el
## cartel al jugador como si lo hubiera hecho él. Ahora el aviso va por el id del
## dueño del personaje, y los bots tienen id negativo.
func _verify_headshot() -> void:
	var label := _game.get_node("UI/Headshot")

	label.modulate.a = 0.0
	_game.notify_headshot(-3)
	_check(is_zero_approx(label.modulate.a),
		"el headshot de un bot no le enciende el cartel al jugador")

	label.modulate.a = 0.0
	_game.notify_headshot(_game.multiplayer.get_unique_id())
	_check(label.modulate.a > 0.5, "el headshot propio sí lo enciende")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
