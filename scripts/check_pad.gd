extends SceneTree
## Verificación del joystick en una partida de verdad. Se corre con:
##   godot --headless --script res://scripts/check_pad.gd
##
## Los eventos entran por el mismo camino que los de un mando enchufado, así que se
## comprueba desde el botón hasta lo que hace el personaje.

var _failures: int = 0
var _game: Node
var _me: Node
var _step: int = 0
var _since: int = 0
var _x: float = 0.0


func _initialize() -> void:
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game
	# Headless nunca tiene el foco.
	Input.ignore_joypad_on_unfocused_application = false


func _process(_delta: float) -> bool:
	var tick: int = root.get_node("NetworkTime").tick
	match _step:
		0:
			_button(JOY_BUTTON_A, true)
			_button(JOY_BUTTON_A, false)
			Input.flush_buffered_events()
			_check(root.gui_get_focus_owner() != null, "en el menú, el joystick enfoca un botón")
			_game._port = 9247
			if not _game.host():
				quit(1)
				return true
			root.get_node("Tuning").bots_loot = 0.0
			_game.match_flow.start_now()
			_next(tick)
		1:
			if _game.match_flow.is_live() and tick - _since > 60:
				_me = _game.get_node("Players/1")
				for node in _game.get_node("Players").get_children():
					node.input._is_peaceful = node != _me
				for i in [1, 5, 8]:
					_me.receive_weapon(i, true)
				_me.equip(0)
				_me._respawn_to = Vector2(1750, 1110)
				_axis(JOY_AXIS_RIGHT_X, -0.7)
				_axis(JOY_AXIS_RIGHT_Y, -0.7)
				_next(tick)
		2:
			if tick - _since > 30:
				_check(Controls.pad_in_use, "tocarlo pasa a jugar con joystick")
				_check(_me.input.aim.distance_to(Vector2(-1, -1).normalized()) < 0.02,
					"la mira copia el ángulo de la palanca %s" % _me.input.aim)
				_axis(JOY_AXIS_RIGHT_X, 0.0)
				_axis(JOY_AXIS_RIGHT_Y, 0.0)
				_next(tick)
		3:
			if tick - _since > 10:
				_check(_me.input.aim.x < -0.6 and _me.input.aim.y < -0.6, "soltarla deja la mira donde estaba")
				_x = _me.position.x
				_axis(JOY_AXIS_LEFT_X, 1.0)
				_next(tick)
		4:
			if tick - _since > 45:
				_check(_me.position.x > _x + 30.0, "la palanca izquierda camina")
				_check(_me.input.aim.is_equal_approx(Vector2.RIGHT), "y al rato la mira va hacia adelante")
				_axis(JOY_AXIS_LEFT_X, 0.4)
				_next(tick)
		5:
			if tick - _since > 5:
				_check(_me.input.movement > 0.1 and _me.input.movement < 0.5, "a medias, camina despacio")
				_axis(JOY_AXIS_LEFT_X, 0.4)
				_axis(JOY_AXIS_LEFT_Y, 0.9)
				_next(tick)
		6:
			if tick - _since > 5:
				_check(_me.input.crouch and is_zero_approx(_me.input.movement), "para abajo se agacha sin caminar")
				_axis(JOY_AXIS_LEFT_Y, -0.9)
				_next(tick)
		7:
			if tick - _since > 5:
				_check(_me.input.up and not _me.input.jump and is_zero_approx(_me.input.movement),
					"para arriba trepa, sin saltar ni soltar la escalera")
				_axis(JOY_AXIS_LEFT_X, 0.0)
				_axis(JOY_AXIS_LEFT_Y, 0.0)
				_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
				_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
				_button(JOY_BUTTON_Y, true)
				_next(tick)
		8:
			if tick - _since > 8:
				_check(_me.input.shoot and _me.weapon.state.magazines[0] < 12, "el gatillo derecho dispara")
				_check(_me.input.jetpack, "el izquierdo es el jetpack")
				_check(_me.input.interact, "Y abre cofres")
				_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
				_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
				_button(JOY_BUTTON_Y, false)
				_button(JOY_BUTTON_X, true)
				_next(tick)
		9:
			if tick - _since > 5:
				_check(_me.weapon.reload_active(), "X recarga")
				_button(JOY_BUTTON_X, false)
				var seen: Array[int] = []
				for button in [JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER,
						JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_DPAD_UP,
						JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN]:
					_button(button, true)
					_button(button, false)
					Input.flush_buffered_events()
					seen.append(_me.weapon_index)
				_check(seen == [1, 5, 8, 0, 8, 0, 5, 8], "RB, LB y la cruceta eligen arma %s" % [seen])

				Controls.bind("reload", KEY_T)
				_check(Controls.keycode_of("reload") == KEY_T and Controls.hint("reload")["text"] == "X",
					"reasignar una tecla no le saca el botón al joystick")
				Controls.apply(Controls.DEFAULT_SCHEME)

				var motion := InputEventMouseMotion.new()
				motion.relative = Vector2(2, 0)
				Controls.note_device(motion)
				_check(Controls.pad_in_use, "rozar el mouse no cambia nada")
				motion.relative = Vector2(30, 0)
				Controls.note_device(motion)
				_check(not Controls.pad_in_use, "moverlo de verdad vuelve al mouse")
				_check(Controls.pad_move() == Vector2.ZERO, "y la palanca deja de contar")

				print("")
				if _failures == 0:
					print("OK: el joystick maneja todo el juego")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _button(index: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = index
	event.pressed = pressed
	event.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(event)


func _axis(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)


func _next(tick: int) -> void:
	_step += 1
	_since = tick


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
