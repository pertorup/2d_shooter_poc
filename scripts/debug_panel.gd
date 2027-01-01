extends PanelContainer
## Panel de ajuste en vivo. Se abre y cierra con F1.
##
## Los controles se generan a partir de Tuning.PARAMS, así que sumar un
## parámetro ajustable no requiere tocar este archivo ni la escena.
##
## Nada de acá escribe valores directo: todo pasa por Tuning.request_change(),
## que los hace viajar por red. Un panel que modificara el estado local sería
## una fábrica de desincronizaciones.
##
## La única excepción es el juego de teclas: es del teclado de cada uno, no del
## juego, y mandarlo por red le cambiaría los controles al otro en medio de una
## partida.

## Si el panel ofrece elegir entre los esquemas armados.
##
## Apagado: los controles quedaron fijos (WASD + mouse). Lo que sí se muestra son
## las teclas marcadas como reasignables en `Controls.ACTIONS` —hoy solo la del
## jetpack—, porque son las que todavía se están probando. Todo el armado sigue
## acá entero para volver a encenderlo con una línea.
const SHOW_SCHEMES: bool = false

const ROW_MIN_WIDTH: float = 330.0
const Config := preload("res://scripts/game_config.gd")
const Gore := preload("res://scripts/gore/gore.gd")

var _sliders: Dictionary = {}
var _values: Dictionary = {}

## Botón por esquema de control, para poder marcar cuál está activo.
var _scheme_buttons: Array[Button] = []

## Botón por acción, el que muestra y cambia su tecla.
var _key_buttons: Dictionary = {}

## Acción esperando tecla, o "" si no estamos capturando. Mientras tenga algo, el
## panel se queda con cualquier tecla que llegue.
var _capturing: String = ""

var _controls_note: Label = null
var _device_label: Label = null

## Evita el ida y vuelta: al llegar un cambio por red se mueve el slider, y eso
## dispara su propia señal, que volvería a pedir el mismo cambio.
var _applying_remote: bool = false


func _ready() -> void:
	# "--panel" lo deja abierto desde el arranque. Es para poder revisarlo con
	# "--shot", que saca la foto sin que haya nadie para apretar F1.
	visible = OS.get_cmdline_user_args().has("--panel")
	_build()
	Tuning.changed.connect(_refresh)

	# Al abrirlo se relee todo. Los sliders ya se enteran por Tuning.changed, pero
	# las teclas no tienen señal: las puede haber cambiado la línea de comandos o el
	# archivo guardado, y el panel se armó antes de eso.
	visibility_changed.connect(_on_visibility_changed)


func _on_visibility_changed() -> void:
	if not visible:
		# Cerrarlo con una captura a medias dejaría el panel esperando una tecla que
		# el jugador va a apretar para jugar.
		_capturing = ""
		return

	_refresh()
	_refresh_controls()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return

	if key.keycode == KEY_F1:
		visible = not visible
		get_viewport().set_input_as_handled()


## Captura de la tecla o botón que se está reasignando.
##
## Va en _input y no en _unhandled_key_input porque tiene que llegar primero:
## esperando una tecla, cualquier tecla es para el panel y no para el juego.
##
## El clic izquierdo también se puede asignar: el que abre la captura ya lo consumió
## el botón del panel —BaseButton emite `pressed` al soltar— así que el siguiente
## clic es uno nuevo y no se asigna solo.
func _input(event: InputEvent) -> void:
	if _capturing.is_empty():
		return

	var key := event as InputEventKey
	var button := event as InputEventMouseButton

	if key != null and (not key.pressed or key.echo):
		return

	if button != null and not button.pressed:
		return

	if key == null and button == null:
		return

	get_viewport().set_input_as_handled()
	var action := _capturing
	_capturing = ""

	if key != null and key.keycode == KEY_ESCAPE:
		_controls_note.text = "Sin cambios."
		_refresh_controls()
		return

	# F1 abre y cierra este panel. Dejarlo asignar sería quedarse sin forma de
	# volver a abrirlo justo cuando hace falta para arreglarlo.
	if key != null and key.keycode == KEY_F1:
		_controls_note.text = "F1 está reservada para abrir el panel."
		_refresh_controls()
		return

	var freed := ""
	var name := ""
	if key != null:
		freed = Controls.bind(action, key.keycode)
		name = Controls.key_name(key.keycode)
	else:
		freed = Controls.bind_mouse(action, button.button_index)
		name = Controls.button_name(button.button_index)

	Controls.save()

	if freed.is_empty():
		_controls_note.text = "%s → %s" % [_action_label(action), name]
	else:
		# Avisar de dónde salió la tecla: si no, el jugador ve que otra acción se
		# quedó sin nada y no entiende por qué.
		_controls_note.text = "%s → %s (se la quitó a %s)" % [
			_action_label(action), name, _action_label(freed),
		]

	_refresh_controls()


func _build() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)

	# El panel tiene un alto fijo en la escena y ya lleva quince filas. Con scroll,
	# sumar un parámetro o una acción no lo hace crecer fuera de la pantalla.
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(scroll)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)

	var title := Label.new()
	title.text = "Ajustes (F1 para ocultar)"
	column.add_child(title)

	column.add_child(HSeparator.new())

	# Los controles van arriba de los sliders porque son lo que se está probando, y
	# lo que queda abajo es lo que hay que ir a buscar con el scroll. Con los quince
	# sliders primero, el esquema de mouse caía abajo del borde y no se encontraba.
	_build_gore(column)
	column.add_child(HSeparator.new())
	_build_controls(column)
	column.add_child(HSeparator.new())

	for param in Tuning.PARAMS:
		# Los ocultos siguen replicándose y leyéndose del archivo; simplemente no
		# se ajustan desde acá. Ver Tuning.PARAMS.
		if param.get("hidden", false):
			continue

		column.add_child(_build_row(param))

	column.add_child(HSeparator.new())

	var buttons := HBoxContainer.new()
	column.add_child(buttons)

	var reload := Button.new()
	reload.text = "Recargar archivo"
	reload.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reload.pressed.connect(_on_reload)
	buttons.add_child(reload)

	var reset := Button.new()
	reset.text = "Valores de fábrica"
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.pressed.connect(func(): Tuning.reset_all())
	buttons.add_child(reset)

	var note := Label.new()
	note.text = "Los cambios se aplican a todos los jugadores.\n%s" % Config.path()
	note.add_theme_font_size_override("font_size", 11)
	note.modulate = Color(1, 1, 1, 0.6)
	column.add_child(note)


## El modo gore. Tampoco viaja por red: es de quien mira. Ver scripts/gore/gore.gd.
func _build_gore(column: VBoxContainer) -> void:
	var toggle := CheckButton.new()
	toggle.text = "Modo gore (solo esta máquina)"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.button_pressed = Gore.enabled()
	toggle.toggled.connect(func(on: bool) -> void: Gore.set_enabled(on))
	column.add_child(toggle)


## Teclas del jugador. Tampoco viajan por red.
##
## Nada de acá toma foco a propósito: con foco, al cerrar el panel las teclas de
## movimiento seguirían moviéndose entre botones en vez de mover al personaje.
func _build_controls(column: VBoxContainer) -> void:
	var title := Label.new()
	title.text = "Teclas (solo esta máquina)"
	column.add_child(title)

	if SHOW_SCHEMES:
		# Con qué se apunta es lo que decide qué significan las filas de abajo, así
		# que va arriba de todo. Es un estado y no un botón: lo elige el esquema.
		_device_label = Label.new()
		_device_label.add_theme_font_size_override("font_size", 11)
		column.add_child(_device_label)

	# Dos pares por fila: siete acciones en una sola columna harían el panel
	# demasiado largo para leerlo de un vistazo.
	var grid := GridContainer.new()
	grid.columns = 4
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(grid)

	for entry in Controls.ACTIONS:
		var action: String = entry["name"]
		# Solo las que se pueden reasignar. El resto están fijas y mostrarlas sería
		# ofrecer un botón que no hace nada.
		if not entry.get("tunable", false):
			continue

		var label := Label.new()
		label.text = entry["label"]
		label.add_theme_font_size_override("font_size", 11)
		grid.add_child(label)

		var button := Button.new()
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.x = 70.0
		button.add_theme_font_size_override("font_size", 11)
		button.pressed.connect(func() -> void: _on_capture(action))
		grid.add_child(button)
		_key_buttons[action] = button

	# Dos por fila: en una sola no entran, y esconder los del otro dispositivo —que
	# es lo que hacía antes— dejaba el esquema de mouse imposible de encontrar.
	var presets := GridContainer.new()
	presets.columns = 2
	presets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(presets)

	for index in (range(Controls.count()) if SHOW_SCHEMES else []):
		var button := Button.new()
		button.text = Controls.label(index)
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 10)
		button.pressed.connect(func() -> void: _on_scheme(index))
		presets.add_child(button)
		_scheme_buttons.append(button)

	var pad := Label.new()
	pad.add_theme_font_size_override("font_size", 11)
	pad.modulate = Color(1, 1, 1, 0.7)
	pad.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pad.custom_minimum_size.x = ROW_MIN_WIDTH
	pad.text = (
		"Joystick (Xbox): palancas mover y apuntar · RT disparar · LT jetpack · A saltar"
		+ " · B agacharse · X recargar · Y levantar arma, cofre o máquina · L3 inyección · R3 botiquín · LB granada · RB cambiar de arma"
		+ " · cruceta arriba pistola, abajo la última arma"
	)
	column.add_child(pad)

	_controls_note = Label.new()
	_controls_note.add_theme_font_size_override("font_size", 11)
	_controls_note.modulate = Color(1, 1, 1, 0.7)
	_controls_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_controls_note.custom_minimum_size.x = ROW_MIN_WIDTH
	_controls_note.text = "Clic en una tecla y apretá la nueva (o un botón del mouse) · Esc cancela"
	column.add_child(_controls_note)

	_refresh_controls()


## Empieza a esperar la tecla nueva para [param action].
func _on_capture(action: String) -> void:
	_capturing = action
	_refresh_controls()
	_key_buttons[action].text = "…"
	_controls_note.text = "Apretá la tecla para %s · Esc cancela" % _action_label(action)


func _on_scheme(index: int) -> void:
	# Un esquema armado pisa lo que se estuviera esperando: si no, la tecla del
	# clic anterior se aplicaría sobre el esquema nuevo sin que nadie lo pida.
	_capturing = ""
	Controls.apply(index)
	Controls.save()
	_controls_note.text = "Esquema: %s" % Controls.label(index)
	_refresh_controls()


func _refresh_controls() -> void:
	if _device_label != null:
		_device_label.text = "Apuntando con: %s" % _device_name(Controls.aim_device)

	for index in range(_scheme_buttons.size()):
		# El activo queda deshabilitado: es la forma más barata de que se vea
		# distinto sin inventar un tema aparte, y volver a apretarlo no haría nada.
		_scheme_buttons[index].disabled = index == Controls.current

	for action in _key_buttons:
		_key_buttons[action].text = Controls.binding_name(action)


static func _device_name(device: int) -> String:
	return "mouse" if device == Controls.DEVICE_MOUSE else "teclado"


func _action_label(action: String) -> String:
	for entry in Controls.ACTIONS:
		if entry["name"] == action:
			return entry["label"]

	return action


func _on_reload() -> void:
	Tuning.load_from_file()
	_refresh()


func _build_row(param: Dictionary) -> Control:
	var name: String = param["name"]

	var row := HBoxContainer.new()
	row.custom_minimum_size.x = ROW_MIN_WIDTH

	var label := Label.new()
	label.text = param["label"]
	label.custom_minimum_size.x = 120.0
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = param["min"]
	slider.max_value = param["max"]
	slider.step = param["step"]
	slider.value = Tuning.get(name)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.x = 140.0
	slider.value_changed.connect(func(v: float): _on_slider(name, v))
	row.add_child(slider)

	var value := Label.new()
	value.text = _format(Tuning.get(name))
	value.custom_minimum_size.x = 52.0
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)

	_sliders[name] = slider
	_values[name] = value
	return row


func _on_slider(param: String, value: float) -> void:
	if _applying_remote:
		return

	Tuning.request_change(param, value)


## Refleja el estado real de Tuning, que puede haber cambiado por un ajuste del
## otro jugador y no por este panel.
func _refresh() -> void:
	_applying_remote = true
	for param in Tuning.PARAMS:
		var name: String = param["name"]
		# Un parámetro oculto no tiene fila que refrescar.
		if not _sliders.has(name):
			continue

		var current: float = Tuning.get(name)
		_sliders[name].value = current
		_values[name].text = _format(current)
	_applying_remote = false


static func _format(value: float) -> String:
	return Tuning.format_value(value)
