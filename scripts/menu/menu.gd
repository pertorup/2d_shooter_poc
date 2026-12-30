extends Control
## El menú principal, las opciones y la pausa.
##
## Mientras está a la vista no se juega: game.gd suelta el cursor mirando `visible`, y en
## pausa el personaje deja de escuchar las teclas (`Controls.paused`). La partida sigue.
##
## No sabe de red: avisa qué se pidió y game.gd lo hace.

const Ajustes := preload("res://scripts/menu/ajustes.gd")
const Estilo := preload("res://scripts/menu/estilo.gd")
const Config := preload("res://scripts/game_config.gd")
const Gore := preload("res://scripts/gore/gore.gd")
const Sala := preload("res://scripts/sala.gd")

## Provisorio: el juego todavía no tiene nombre.
const TITLE: String = "SHOOTER 2D"

const COLUMN: float = 380.0
const LEFT: float = 64.0

## Por dónde pasea la cámara detrás del menú, y cuánto tarda en ir y volver.
const TOUR_SECONDS: float = 90.0
const VIEW := Vector2(1280, 720)

signal join_asked(address: String)
signal host_asked
signal leave_asked

enum Page { MAIN, ADVANCED, OPTIONS, CONNECTING, PAUSE }

var _page: Page = Page.MAIN
var _column: VBoxContainer
var _message: Label
var _shade: ColorRect
var _camera: Camera2D
var _tour: float = 0.0

## De dónde se entró a las opciones: es a donde vuelven.
var _options_from: Page = Page.MAIN
var _connecting_to: String = ""

## Acción esperando tecla nueva, y el botón que la muestra.
var _capturing: String = ""
var _capture_button: Button = null


func _ready() -> void:
	theme = Estilo.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP

	_shade = ColorRect.new()
	_shade.color = Estilo.PANEL
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade)

	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", 10)
	add_child(_column)

	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.add_theme_color_override("font_color", Estilo.AMBER)
	_message.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM

	if Presentation.enabled():
		_camera = Camera2D.new()
		# Main todavía se está armando.
		get_parent().get_parent().add_child.call_deferred(_camera)

	show_main()


func _exit_tree() -> void:
	Controls.paused = false


func show_main() -> void:
	_message.text = ""
	_open(Page.MAIN)


func show_connecting(address: String) -> void:
	_connecting_to = address
	_open(Page.CONNECTING)


## A jugar.
func close() -> void:
	_stop_capture()
	hide()
	Controls.paused = false
	if _camera != null:
		_camera.enabled = false


## Lo que haya que decirle al jugador. Con el menú cerrado lo muestra el estado de abajo.
func notice(text: String) -> void:
	_message.text = text


func _playing() -> bool:
	return _page == Page.PAUSE or (_page == Page.OPTIONS and _options_from == Page.PAUSE)


func _open(page: Page) -> void:
	_stop_capture()
	_page = page
	Controls.paused = _playing()
	if _camera != null:
		_camera.enabled = not _playing()

	if _message.get_parent() == _column:
		_column.remove_child(_message)
	for child in _column.get_children():
		_column.remove_child(child)
		child.queue_free()

	match page:
		Page.MAIN: _build_main()
		Page.ADVANCED: _build_advanced()
		Page.OPTIONS: _build_options()
		Page.CONNECTING: _build_connecting()
		Page.PAUSE: _build_pause()

	_column.add_child(_message)
	show()
	# Con el mouse no hace falta que haya algo elegido, y un recuadro prendido confunde.
	if Controls.pad_in_use:
		_focus_first()


func _process(delta: float) -> void:
	if not visible:
		return

	# En pausa alcanza con oscurecer; en el menú el fondo es parte de la pantalla.
	_shade.position = Vector2.ZERO
	_shade.size = Vector2(LEFT * 2.0 + COLUMN, size.y)
	_column.size = Vector2(COLUMN, 0)
	_column.position = Vector2(LEFT, maxf(24.0, (size.y - _column.size.y) * 0.5)).round()

	if _camera != null and _camera.enabled and _camera.is_inside_tree():
		_tour += delta
		var level: Node = get_tree().current_scene.get("level")
		if level != null:
			var area: Vector2 = level.size
			var sway := 0.5 - 0.5 * cos(_tour / TOUR_SECONDS * TAU)
			_camera.position = Vector2(
				lerpf(VIEW.x * 0.5, area.x - VIEW.x * 0.5, sway), area.y - VIEW.y * 0.5
			)


# ---------------------------------------------------------------------------
# Páginas
# ---------------------------------------------------------------------------

func _build_main() -> void:
	_title(TITLE, 60)
	_gap(10)

	_caption("Tu nombre")
	var who := _field(Ajustes.player_name, "")
	who.max_length = Sala.MAX_NAME
	who.text_changed.connect(func(text: String) -> void: Ajustes.player_name = text)
	# Se limpia recién al salir del campo: mientras se escribe, corregir molesta.
	who.focus_exited.connect(func() -> void:
		Ajustes.player_name = Sala.clean_name(who.text)
		Ajustes.save()
		if is_instance_valid(who):
			who.text = Ajustes.player_name
	)
	who.text_submitted.connect(func(_text: String) -> void: who.release_focus())

	_caption("Tu color, si está libre")
	_build_colors()
	_gap(6)

	var play := _button("JUGAR", _on_play)
	play.add_theme_font_override("font", Estilo.BOLD)
	play.add_theme_font_size_override("font_size", 30)
	_button("Opciones", func() -> void: _open_options(Page.MAIN))
	_button("Avanzado", func() -> void: _open(Page.ADVANCED))
	_button("Salir", func() -> void: get_tree().quit())


func _build_colors() -> void:
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	_column.add_child(grid)

	var group := ButtonGroup.new()
	for index in Player.COLORS.size():
		var tint: Color = Player.COLORS[index]
		var swatch := Button.new()
		swatch.toggle_mode = true
		swatch.button_group = group
		swatch.custom_minimum_size = Vector2(56, 28)
		swatch.set_pressed_no_signal(index == Ajustes.color)
		swatch.add_theme_stylebox_override("normal", Estilo.box(tint.darkened(0.45), Color.TRANSPARENT))
		swatch.add_theme_stylebox_override("hover", Estilo.box(tint, Color.TRANSPARENT))
		swatch.add_theme_stylebox_override("pressed", Estilo.box(tint, Color.WHITE))
		swatch.add_theme_stylebox_override("hover_pressed", Estilo.box(tint, Color.WHITE))
		swatch.pressed.connect(func() -> void:
			Ajustes.color = index
			Ajustes.save()
		)
		grid.add_child(swatch)


func _build_advanced() -> void:
	_title("Avanzado", 40)
	_gap(10)
	_caption("Servidor: IP, o IP:puerto")
	var address := _field("127.0.0.1", "192.168.0.10:9000")
	address.text_submitted.connect(func(text: String) -> void: join_asked.emit(text))
	_button("Unirse", func() -> void: join_asked.emit(address.text))
	_gap(10)
	_caption("Abrir una partida en esta máquina")
	_button("Hostear partida", func() -> void: host_asked.emit())
	_gap(10)
	_button("Volver", show_main)


func _build_connecting() -> void:
	_title("Conectando", 40)
	_gap(10)
	_caption(_connecting_to)
	_button("Cancelar", func() -> void: leave_asked.emit())


func _build_pause() -> void:
	_title("Pausa", 40)
	_caption("La partida sigue mientras tanto.")
	_gap(10)
	_button("Seguir jugando", close)
	_button("Opciones", func() -> void: _open_options(Page.PAUSE))
	var hosting := multiplayer.has_multiplayer_peer() and multiplayer.is_server()
	_button("Cerrar la partida" if hosting else "Salir de la partida",
		func() -> void: leave_asked.emit())
	if hosting:
		_caption("Sos quien hostea: al cerrarla salen todos.")


func _open_options(from: Page) -> void:
	_options_from = from
	_message.text = ""
	_open(Page.OPTIONS)


func _build_options() -> void:
	_title("Opciones", 40)
	_gap(4)
	_volume_row()
	_toggle("Pantalla completa", Ajustes.fullscreen, func(on: bool) -> void:
		Ajustes.fullscreen = on
		Ajustes.save()
		Ajustes.apply_window()
	)
	_toggle("Modo gore", Gore.enabled(), func(on: bool) -> void: Gore.set_enabled(on))

	_gap(4)
	_caption("Teclas")
	for entry in Controls.ACTIONS:
		if not entry.get("tunable", false):
			continue
		var action: String = entry["name"]
		var row := _button("", Callable())
		row.text = _key_text(action)
		row.pressed.connect(func() -> void: _start_capture(action, row))

	_gap(4)
	_button("Volver", _back)


func _volume_row() -> void:
	var label := _caption("")
	var write := func() -> void: label.text = "Volumen  %d%%" % roundi(Ajustes.volume * 100.0)
	write.call()

	var slider := HSlider.new()
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = Ajustes.volume
	slider.custom_minimum_size.y = 24
	slider.value_changed.connect(func(value: float) -> void:
		Ajustes.volume = value
		Ajustes.apply_volume()
		write.call()
	)
	# Al soltarlo y no en cada paso: es un archivo.
	slider.tree_exiting.connect(func() -> void: Ajustes.save())
	_column.add_child(slider)


# ---------------------------------------------------------------------------
# Piezas
# ---------------------------------------------------------------------------

func _title(text: String, points: int) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", Estilo.BOLD)
	label.add_theme_font_size_override("font_size", points)
	_column.add_child(label)


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", Estilo.DIM)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_column.add_child(label)
	return label


func _gap(height: float) -> void:
	var space := Control.new()
	space.custom_minimum_size.y = height
	_column.add_child(space)


func _field(text: String, hint: String) -> LineEdit:
	var field := LineEdit.new()
	field.text = text
	field.placeholder_text = hint
	_column.add_child(field)
	return field


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	if action.is_valid():
		button.pressed.connect(action)
	_column.add_child(button)
	return button


func _toggle(text: String, value: bool, action: Callable) -> void:
	var state := [value]
	var button := _button("", Callable())
	var write := func() -> void: button.text = "%s: %s" % [text, "Sí" if state[0] else "No"]
	write.call()
	button.pressed.connect(func() -> void:
		state[0] = not state[0]
		action.call(state[0])
		write.call()
	)


func _focus_first() -> void:
	for child in _column.get_children():
		if child is Button:
			child.grab_focus()
			return


# ---------------------------------------------------------------------------
# Entrada
# ---------------------------------------------------------------------------

func _on_play() -> void:
	var server := Config.section("server")
	var address := str(server.get("address", ""))
	if address.is_empty():
		notice("Falta server.address en game_config.json. Podés entrar por Avanzado.")
		return

	var ports: Array = server.get("match_ports", [])
	join_asked.emit(address if ports.is_empty() else "%s:%d" % [address, int(ports[0])])


func _back() -> void:
	match _page:
		Page.MAIN: pass
		Page.ADVANCED: show_main()
		Page.OPTIONS: _open(_options_from)
		Page.CONNECTING: leave_asked.emit()
		Page.PAUSE: close()


func _input(event: InputEvent) -> void:
	if not _capturing.is_empty():
		_capture(event)
		return

	# Lo que venga de un joystick necesita que haya algo elegido desde donde moverse. Ese
	# primer botón solo elige: si siguiera de largo, apretaría lo que recién se enfocó.
	if (
		visible and event is InputEventJoypadButton and event.is_pressed()
		and event.button_index not in [JOY_BUTTON_START, JOY_BUTTON_B]
		and get_viewport().gui_get_focus_owner() == null
	):
		_focus_first()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	var button := event as InputEventJoypadButton
	var escape := key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE
	var start := button != null and button.pressed and button.button_index == JOY_BUTTON_START
	var cancel := button != null and button.pressed and button.button_index == JOY_BUTTON_B
	if not (escape or start or (cancel and visible)):
		return

	get_viewport().set_input_as_handled()
	if visible:
		_back()
	else:
		_message.text = ""
		_open(Page.PAUSE)


func _key_text(action: String) -> String:
	for entry in Controls.ACTIONS:
		if entry["name"] == action:
			return "%s: %s" % [entry["label"], Controls.binding_name(action)]

	return action


func _start_capture(action: String, button: Button) -> void:
	_stop_capture()
	_capturing = action
	_capture_button = button
	button.text = "Apretá la tecla nueva..."


func _stop_capture() -> void:
	if not _capturing.is_empty() and is_instance_valid(_capture_button):
		_capture_button.text = _key_text(_capturing)
	_capturing = ""
	_capture_button = null


## Mismas reglas que el panel de F1: Esc cancela, y F1 no se puede asignar.
func _capture(event: InputEvent) -> void:
	var key := event as InputEventKey
	var mouse := event as InputEventMouseButton
	if not ((key != null and key.pressed and not key.echo) or (mouse != null and mouse.pressed)):
		return

	get_viewport().set_input_as_handled()
	if key != null and key.keycode in [KEY_ESCAPE, KEY_F1]:
		_stop_capture()
		return

	if key != null:
		Controls.bind(_capturing, key.keycode)
	else:
		Controls.bind_mouse(_capturing, mouse.button_index)
	Controls.save()
	# Una tecla que ya se usaba se le saca a la otra acción: se rehacen todas las filas.
	_open(Page.OPTIONS)
