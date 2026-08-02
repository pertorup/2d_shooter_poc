extends PanelContainer
## Panel de ajuste en vivo. Se abre y cierra con F1.
##
## Los controles se generan a partir de Tuning.PARAMS, así que sumar un
## parámetro ajustable no requiere tocar este archivo ni la escena.
##
## Nada de acá escribe valores directo: todo pasa por Tuning.request_change(),
## que los hace viajar por red. Un panel que modificara el estado local sería
## una fábrica de desincronizaciones.

const ROW_MIN_WIDTH: float = 330.0
const Config := preload("res://scripts/game_config.gd")

var _sliders: Dictionary = {}
var _values: Dictionary = {}

## Evita el ida y vuelta: al llegar un cambio por red se mueve el slider, y eso
## dispara su propia señal, que volvería a pedir el mismo cambio.
var _applying_remote: bool = false


func _ready() -> void:
	visible = false
	_build()
	Tuning.changed.connect(_refresh)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return

	if key.keycode == KEY_F1:
		visible = not visible
		get_viewport().set_input_as_handled()


func _build() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	margin.add_child(column)

	var title := Label.new()
	title.text = "Ajustes (F1 para ocultar)"
	column.add_child(title)

	var separator := HSeparator.new()
	column.add_child(separator)

	for param in Tuning.PARAMS:
		column.add_child(_build_row(param))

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
		var current: float = Tuning.get(name)
		_sliders[name].value = current
		_values[name].text = _format(current)
	_applying_remote = false


static func _format(value: float) -> String:
	return Tuning.format_value(value)
