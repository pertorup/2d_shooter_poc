class_name Controls
extends RefCounted
## Teclas del jugador: qué acción dispara cada una, reasignable en vivo.
##
## Reescribe el InputMap. Es deliberadamente **local**: a diferencia de los
## parámetros de Tuning, qué tecla usa cada uno no entra en la simulación, y
## replicarlo le cambiaría los controles al otro jugador en medio de una partida.
## Por eso tampoco va al archivo de configuración compartido, sino a uno propio en
## user://.
##
## Los nombres de las acciones no cambian nunca; lo único que cambia es qué tecla
## las dispara. Por eso ningún script se toca al reasignar: ni el apuntado, ni el
## movimiento, ni el disparo saben qué tecla los produjo.

## Acciones que este módulo administra, en el orden en que se muestran. Es la
## lista canónica: el panel se arma con ella, y reasignar una tecla solo la busca
## acá para resolver conflictos. Una acción que no esté en esta lista queda fuera
## del sistema (por ejemplo el F1 del panel, que es del panel y no del juego).
const ACTIONS: Array[Dictionary] = [
	{"name": "move_left", "label": "Izquierda"},
	{"name": "move_right", "label": "Derecha"},
	{"name": "jump", "label": "Saltar"},
	{"name": "crouch", "label": "Agacharse"},
	{"name": "aim_ccw", "label": "Mira antihorario"},
	{"name": "aim_cw", "label": "Mira horario"},
	{"name": "shoot", "label": "Disparar"},
	{"name": "reload", "label": "Recargar"},
	{"name": "interact", "label": "Levantar / abrir", "tunable": true},
	{"name": "syringe", "label": "Inyección", "tunable": true},
	{"name": "medkit", "label": "Botiquín", "tunable": true},
	{"name": "grenade", "label": "Granada", "tunable": true},
	{"name": "grenade_next", "label": "Cambiar granada", "tunable": true},
	# La única que el panel deja reasignar hoy. Ver `tunable`.
	{"name": "jetpack", "label": "Jetpack", "tunable": true},
]

## Si el panel de ajustes deja reasignar [param action].
##
## Los controles están fijos, pero el jetpack es lo que se está probando y su
## tecla todavía no está decidida. Marcar la acción es todo lo que hace falta
## para que aparezca en F1: el panel se arma con esta lista.
static func is_tunable(action: String) -> bool:
	for entry in ACTIONS:
		if entry["name"] == action:
			return entry.get("tunable", false)

	return false

## Con qué se apunta. Sale del esquema elegido —cada uno declara su dispositivo—,
## así que elegir "Mouse + WASD" es lo único que hace falta para apuntar con el
## mouse.
##
## Reasignar teclas a mano no lo cambia: se puede tomar el esquema de mouse y
## después mover el salto a otra tecla sin volver al teclado.
const DEVICE_KEYBOARD: int = 0
const DEVICE_MOUSE: int = 1

## Dispositivo de apuntado en uso. Lo lee el input del jugador para elegir origen.
##
## Arranca en mouse porque el esquema de fábrica es de mouse. Sin esto, la
## primera partida —antes de que exista archivo guardado— apuntaría con el
## teclado mientras las teclas ya están puestas para jugar con el mouse.
static var aim_device: int = DEVICE_MOUSE

## Con el menú de pausa abierto, las teclas son del menú y no del personaje.
static var paused: bool = false

## Combinaciones armadas, como punto de partida para no tener que asignar siete
## teclas de cero.
##
## Cada una declara para qué dispositivo es: el panel muestra las del dispositivo
## activo, porque ofrecer "flechas + A/D" apuntando con el mouse sería ofrecer algo
## que no hace nada.
##
## [b]Ojo:[/b] el esquema 0 tiene que ser el mismo que las teclas guardadas en
## project.godot, que es lo que vale la primera vez que se abre el juego.
const SCHEMES: Array[Dictionary] = [
	{
		# El esquema de fábrica y, por ahora, el único que se ofrece: el panel de
		# ajustes ya no muestra el resto (ver debug_panel.gd). Los demás siguen
		# acá porque no cuestan nada y "--scheme N" los sigue alcanzando para
		# probar, pero el juego se diseña sobre este.
		#
		# W salta y S se agacha en vez de las flechas: con el apuntado en el
		# mouse, la mano izquierda no tiene por qué salir de WASD.
		"label": "WASD + mouse",
		"device": DEVICE_MOUSE,
		"bindings": {
			"move_left": [KEY_A],
			"move_right": [KEY_D],
			"jump": [KEY_W],
			"crouch": [KEY_S],
			# Sin tecla: apuntando con el mouse, la mira no se gira con el teclado.
			"aim_ccw": [],
			"aim_cw": [],
			"shoot": [],
			"reload": [KEY_R],
			"interact": [KEY_E],
			"syringe": [KEY_Q],
			"medkit": [KEY_F],
			"grenade": [],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SPACE],
		},
		"mouse_bindings": {
			"shoot": [MOUSE_BUTTON_LEFT],
			"grenade": [MOUSE_BUTTON_RIGHT],
		},
	},
	{
		"label": "Flechas + A/D",
		"device": DEVICE_KEYBOARD,
		"bindings": {
			"move_left": [KEY_LEFT],
			"move_right": [KEY_RIGHT],
			"jump": [KEY_UP],
			"crouch": [KEY_DOWN],
			"aim_ccw": [KEY_A],
			"aim_cw": [KEY_D],
			"shoot": [KEY_SPACE],
			"reload": [KEY_R],
			"interact": [KEY_E],
			"syringe": [KEY_Z],
			"medkit": [KEY_X],
			"grenade": [KEY_G],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SHIFT],
		},
	},
	{
		"label": "Flechas + Q/E",
		"device": DEVICE_KEYBOARD,
		"bindings": {
			"move_left": [KEY_LEFT],
			"move_right": [KEY_RIGHT],
			"jump": [KEY_UP],
			"crouch": [KEY_DOWN],
			"aim_ccw": [KEY_Q],
			"aim_cw": [KEY_E],
			"shoot": [KEY_SPACE],
			"reload": [KEY_R],
			"interact": [KEY_F],
			"syringe": [KEY_Z],
			"medkit": [KEY_X],
			"grenade": [KEY_G],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SHIFT],
		},
	},
	{
		"label": "Flechas, mira ↑↓",
		"device": DEVICE_KEYBOARD,
		"bindings": {
			"move_left": [KEY_LEFT],
			"move_right": [KEY_RIGHT],
			"jump": [KEY_W],
			"crouch": [KEY_S],
			"aim_ccw": [KEY_UP],
			"aim_cw": [KEY_DOWN],
			"shoot": [KEY_SPACE],
			"reload": [KEY_R],
			"interact": [KEY_E],
			"syringe": [KEY_Z],
			"medkit": [KEY_X],
			"grenade": [KEY_G],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SHIFT],
		},
	},
	{
		"label": "WASD + flechas",
		"device": DEVICE_KEYBOARD,
		"bindings": {
			"move_left": [KEY_A],
			"move_right": [KEY_D],
			"jump": [KEY_W],
			"crouch": [KEY_S],
			"aim_ccw": [KEY_LEFT],
			"aim_cw": [KEY_RIGHT],
			"shoot": [KEY_SPACE],
			"reload": [KEY_R],
			"interact": [KEY_E],
			"syringe": [KEY_Z],
			"medkit": [KEY_X],
			"grenade": [KEY_G],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SHIFT],
		},
	},
	{
		"label": "Mouse + WASD",
		"device": DEVICE_MOUSE,
		"bindings": {
			"move_left": [KEY_A],
			"move_right": [KEY_D],
			# El salto va en la barra y no en W: con el disparo en el mouse, la barra
			# queda libre, y el pulgar es más rápido que sacar el índice de la D.
			"jump": [KEY_SPACE],
			"crouch": [KEY_S],
			# Sin tecla: apuntando con el mouse, la mira no se gira con el teclado.
			# Se dejan vacías en vez de dejarles una tecla que no hace nada, para que
			# el panel lo muestre como lo que es.
			"aim_ccw": [],
			"aim_cw": [],
			"shoot": [],
			"reload": [KEY_R],
			"interact": [KEY_E],
			"syringe": [KEY_Q],
			"medkit": [KEY_F],
			"grenade": [KEY_G],
			"grenade_next": [KEY_V],
			"jetpack": [KEY_SPACE],
		},
		"mouse_bindings": {
			"shoot": [MOUSE_BUTTON_RIGHT],
		},
	},
]

## Ningún esquema armado: alguien asignó teclas a mano.
const CUSTOM: int = -1

## El esquema con el que arranca el juego, y por ahora el único.
##
## Mientras los controles estén fijos se aplica siempre este y **no se lee el
## archivo guardado**. No es pereza: al agregar este esquema adelante, los
## índices de los demás se corrieron uno, así que un `controls.cfg` de una
## versión anterior aplicaría un esquema distinto del que su dueño eligió. Entre
## respetar una preferencia vieja y que todos jueguen con los controles que el
## juego espera, hoy gana lo segundo. El guardado y la lectura siguen enteros
## para cuando se vuelvan a ofrecer.
const DEFAULT_SCHEME: int = 0

## Archivo propio, separado del game_config.json compartido: las teclas son de
## esta máquina y de este teclado.
const SAVE_PATH: String = "user://controls.cfg"

## Esquema en uso, o [constant CUSTOM]. Estático porque los controles son del
## proceso, no de un personaje.
static var current: int = 0


static func count() -> int:
	return SCHEMES.size()


static func label(index: int) -> String:
	return SCHEMES[clampi(index, 0, count() - 1)]["label"]


## Deja el InputMap con las teclas de [param index].
##
## Se borran los eventos de cada acción antes de agregar los nuevos: sin eso, las
## teclas se irían acumulando y después de probar dos esquemas el personaje
## respondería a los dos a la vez.
static func apply(index: int) -> void:
	index = clampi(index, 0, count() - 1)
	var scheme: Dictionary = SCHEMES[index]
	var bindings: Dictionary = scheme["bindings"]

	for action in bindings:
		_ensure_action(action)
		InputMap.action_erase_events(action)
		for key in bindings[action]:
			InputMap.action_add_event(action, _key_event(key))

	# Los botones de mouse se agregan después de limpiar, no antes: si no, el
	# borrado de la tecla se los llevaría puestos.
	var mouse: Dictionary = scheme.get("mouse_bindings", {})
	for action in mouse:
		_ensure_action(action)
		for button in mouse[action]:
			InputMap.action_add_event(action, _button_event(button))

	for action: String in bindings:
		_add_pad(action)

	current = index
	# El dispositivo viene con el esquema: los dos no son intercambiables —apuntando
	# con el mouse el disparo está en un botón y con el teclado en una tecla— así que
	# elegir uno es elegir los dos.
	aim_device = scheme["device"]


## Deja [param action] en [param keycode] y devuelve la acción a la que se le
## quitó esa tecla, o "" si no había conflicto.
##
## La tecla se le saca a quien la tenía: dos acciones con la misma tecla no es un
## caso raro que se pueda ignorar —el personaje haría las dos cosas a la vez— y
## dejarlo pasar volvería imposible entender qué está mal.
static func bind(action: String, keycode: int) -> String:
	return _bind(action, _key_event(keycode))


## Lo mismo con un botón de mouse. Existe porque el disparo del esquema de mouse
## es un botón, y porque probar controles incluye probar qué botón se usa.
static func bind_mouse(action: String, button: int) -> String:
	return _bind(action, _button_event(button))


## Tecla o botón de mouse asignado a [param action], o null si quedó sin asignar. Los del
## joystick no cuentan: son fijos y van aparte.
static func event_of(action: String) -> InputEvent:
	if not InputMap.has_action(action):
		return null

	for event in InputMap.action_get_events(action):
		if event is InputEventKey or event is InputEventMouseButton:
			return event

	return null


## Tecla asignada a [param action], o 0 si no tiene una (puede tener un botón).
static func keycode_of(action: String) -> int:
	var key := event_of(action) as InputEventKey
	return key.keycode if key != null else 0


## Nombre corto de lo que dispara [param action], para mostrar en un botón.
static func binding_name(action: String) -> String:
	var event := event_of(action)

	var key := event as InputEventKey
	if key != null:
		return key_name(key.keycode)

	var button := event as InputEventMouseButton
	if button != null:
		return button_name(button.button_index)

	return "—"


## Formas de botón para dibujar en un aviso. Las cuatro del medio son de PlayStation, que
## no llevan letra.
const SHAPE_KEY: int = 0
const SHAPE_ROUND: int = 1
const SHAPE_CROSS: int = 2
const SHAPE_CIRCLE: int = 3
const SHAPE_SQUARE: int = 4
const SHAPE_TRIANGLE: int = 5
const SHAPE_DPAD_UP: int = 6

const PAD_COLORS: Array[Color] = [
	Color("#7ed957"), Color("#ff6b5e"), Color("#5aa9ff"), Color("#ffd34d"),
]

## Botones del joystick. Se suman a las teclas de cualquier esquema y no se reasignan.
##
## La palanca izquierda no está acá: ver [method pad_move]. La cruceta tampoco, porque
## elige armas y eso no es input de la simulación: ver `Player._unhandled_input`.
const PAD_BUTTONS: Dictionary = {
	"jump": JOY_BUTTON_A,
	"crouch": JOY_BUTTON_B,
	"reload": JOY_BUTTON_X,
	"interact": JOY_BUTTON_Y,
	# Apretando las palancas: son los únicos libres, y se puede caminar sin soltarlos.
	"syringe": JOY_BUTTON_LEFT_STICK,
	"medkit": JOY_BUTTON_RIGHT_STICK,
	# Las armas pasan con RB y vuelven con la cruceta a la izquierda.
	"grenade": JOY_BUTTON_LEFT_SHOULDER,
	"grenade_next": JOY_BUTTON_DPAD_RIGHT,
}
const PAD_TRIGGERS: Dictionary = {
	"shoot": JOY_AXIS_TRIGGER_RIGHT,
	"jetpack": JOY_AXIS_TRIGGER_LEFT,
}

## Hasta dónde la palanca izquierda no hace nada, y desde dónde ya es ir a fondo.
const PAD_DEADZONE: float = 0.25
const PAD_FULL: float = 0.85

## Cuánto hay que inclinarla para arriba o abajo para trepar o agacharse.
const PAD_VERTICAL: float = 0.6

## Cuántos píxeles de un tirón tiene que moverse el mouse para dejar el joystick: menos es
## alguien que rozó la mesa.
const MOUSE_WAKE: float = 8.0

## Con qué se está jugando: es el último aparato que se tocó. De esto salen los avisos y de
## dónde se apunta, así que se puede cambiar de uno a otro en cualquier momento.
static var pad_in_use: bool = false

## Qué mando es, si hay varios enchufados.
static var pad_device: int = 0

static var _pad_is_sony: bool = false


## Dos ejes crudos del mando en uso.
static func pad_axes(x: JoyAxis, y: JoyAxis) -> Vector2:
	return Vector2(Input.get_joy_axis(pad_device, x), Input.get_joy_axis(pad_device, y))


## La palanca izquierda, ya interpretada: x en [-1, 1] para caminar, y en -1, 0 o 1 para
## trepar o agacharse. Cero si no se está jugando con joystick.
##
## [b]Inclinada para arriba o para abajo no camina.[/b] Un pulgar nunca empuja derecho, y
## el poco de costado que siempre se cuela soltaba la escalera: ver `_resolve_ladder`.
static func pad_move() -> Vector2:
	if not pad_in_use:
		return Vector2.ZERO

	var stick := pad_axes(JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y)
	if absf(stick.y) >= PAD_VERTICAL and absf(stick.y) > absf(stick.x) * 1.5:
		return Vector2(0.0, signf(stick.y))

	var push := clampf((absf(stick.x) - PAD_DEADZONE) / (PAD_FULL - PAD_DEADZONE), 0.0, 1.0)
	return Vector2(push * signf(stick.x), 0.0)


static func _add_pad(action: String) -> void:
	if PAD_BUTTONS.has(action):
		var button := InputEventJoypadButton.new()
		button.device = -1
		button.button_index = PAD_BUTTONS[action]
		InputMap.action_add_event(action, button)
	elif PAD_TRIGGERS.has(action):
		var trigger := InputEventJoypadMotion.new()
		trigger.device = -1
		trigger.axis = PAD_TRIGGERS[action]
		trigger.axis_value = 1.0
		InputMap.action_add_event(action, trigger)


static func note_device(event: InputEvent) -> void:
	var stick := event as InputEventJoypadMotion
	var motion := event as InputEventMouseMotion
	if event is InputEventJoypadButton or (stick != null and absf(stick.axis_value) > 0.5):
		if not pad_in_use or pad_device != event.device:
			pad_device = event.device
			var pad := Input.get_joy_name(event.device).to_lower()
			_pad_is_sony = pad.contains("sony") or pad.contains("ps3") or pad.contains("ps4") \
				or pad.contains("ps5") or pad.contains("playstation") or pad.contains("dual")
		pad_in_use = true
	elif (
		event is InputEventKey or event is InputEventMouseButton
		or (motion != null and motion.relative.length() > MOUSE_WAKE)
	):
		pad_in_use = false


## Cómo dibujar lo que dispara [param action]: texto, forma y color. Con un joystick en la
## mano devuelve su botón, si la acción tiene uno; si no, la tecla.
static func hint(action: String) -> Dictionary:
	if pad_in_use and InputMap.has_action(action):
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadButton:
				return pad_hint(event.button_index, _pad_is_sony)
			if event is InputEventJoypadMotion:
				var right: bool = event.axis == JOY_AXIS_TRIGGER_RIGHT
				var trigger := ("R2" if right else "L2") if _pad_is_sony else ("RT" if right else "LT")
				return {"text": trigger, "name": trigger, "shape": SHAPE_KEY, "color": Color.WHITE}

	var key := binding_name(action).to_upper()
	return {"text": key, "name": key, "shape": SHAPE_KEY, "color": Color.WHITE}


## Lo mismo para volver a la pistola, que no es una acción.
static func pistol_hint() -> Dictionary:
	if pad_in_use:
		return pad_hint(JOY_BUTTON_DPAD_UP, _pad_is_sony)

	return {"text": "1", "name": "1", "shape": SHAPE_KEY, "color": Color.WHITE}


static func pad_hint(button: int, sony: bool) -> Dictionary:
	if button >= JOY_BUTTON_A and button <= JOY_BUTTON_Y:
		if not sony:
			return {"text": "ABXY"[button], "name": "ABXY"[button], "shape": SHAPE_ROUND, "color": PAD_COLORS[button]}

		# En el mismo lugar del mando, en PlayStation: cruz, círculo, cuadrado, triángulo.
		var colors: Array[Color] = [Color("#7fa8ff"), Color("#ff7b7b"), Color("#f29ad1"), Color("#5fd6b4")]
		var names: Array[String] = ["CRUZ", "CÍRCULO", "CUADRADO", "TRIÁNGULO"]
		return {"text": "", "name": names[button], "shape": SHAPE_CROSS + button, "color": colors[button]}

	if button == JOY_BUTTON_DPAD_UP:
		return {"text": "", "name": "CRUCETA ARRIBA", "shape": SHAPE_DPAD_UP, "color": Color.WHITE}

	if button == JOY_BUTTON_DPAD_RIGHT:
		return {"text": "", "name": "→", "shape": SHAPE_KEY, "color": Color.WHITE}

	var text := "B%d" % button
	match button:
		JOY_BUTTON_BACK: text = "SELECT"
		JOY_BUTTON_LEFT_SHOULDER: text = "L1" if sony else "LB"
		JOY_BUTTON_RIGHT_SHOULDER: text = "R1" if sony else "RB"
		JOY_BUTTON_LEFT_STICK: text = "L3" if sony else "LS"
		JOY_BUTTON_RIGHT_STICK: text = "R3" if sony else "RS"
	return {"text": text, "name": text, "shape": SHAPE_KEY, "color": Color.WHITE}


static func key_name(keycode: int) -> String:
	match keycode:
		0: return "—"
		KEY_LEFT: return "←"
		KEY_RIGHT: return "→"
		KEY_UP: return "↑"
		KEY_DOWN: return "↓"
		KEY_SPACE: return "espacio"

	return OS.get_keycode_string(keycode)


static func button_name(button: int) -> String:
	match button:
		MOUSE_BUTTON_LEFT: return "clic izq."
		MOUSE_BUTTON_RIGHT: return "clic der."
		MOUSE_BUTTON_MIDDLE: return "clic medio"
		MOUSE_BUTTON_WHEEL_UP: return "rueda ↑"
		MOUSE_BUTTON_WHEEL_DOWN: return "rueda ↓"

	return "botón %d" % button


## Guarda las teclas actuales. Se llama después de cada cambio: probar controles
## implica reiniciar el juego varias veces, y volver a asignar siete teclas cada
## vez haría que no valga la pena probar.
static func save() -> void:
	var file := ConfigFile.new()
	file.set_value("controls", "scheme", current)
	file.set_value("controls", "aim_device", aim_device)

	for entry in ACTIONS:
		var action: String = entry["name"]
		# Teclas y botones en secciones separadas: un 2 en "keys" y un 2 en
		# "buttons" no son lo mismo, y guardarlos juntos obligaría a inventar un
		# código que distinga cuál es cuál.
		var event := event_of(action)
		var key := event as InputEventKey
		var button := event as InputEventMouseButton
		file.set_value("keys", action, key.keycode if key != null else 0)
		file.set_value("buttons", action, button.button_index if button != null else 0)

	var err := file.save(SAVE_PATH)
	if err != OK:
		push_warning("No se pudieron guardar los controles: %s" % error_string(err))


## Vuelve a poner las teclas reasignables que el jugador haya guardado.
##
## Se llama **después** de aplicar el esquema de fábrica, y solo toca las
## acciones marcadas como reasignables. El resto queda como lo dejó el esquema,
## que es lo que hace que "los controles están fijos" y "la tecla del jetpack es
## tuya" puedan convivir sin que un archivo viejo reviva un esquema entero.
static func load_tunable() -> void:
	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return

	for entry in ACTIONS:
		if not entry.get("tunable", false):
			continue

		var action: String = entry["name"]
		var keycode := int(file.get_value("keys", action, 0))
		var button := int(file.get_value("buttons", action, 0))
		if keycode != 0:
			bind(action, keycode)
		elif button != 0:
			bind_mouse(action, button)

	# Reasignar marca el juego de teclas como personalizado, pero acá el esquema
	# sigue siendo el de fábrica: lo único distinto es una tecla que el propio
	# panel ofrece cambiar.
	current = DEFAULT_SCHEME


## Restaura lo guardado, si hay algo. Sin archivo no toca nada: las teclas de
## project.godot son el punto de partida.
static func load_saved() -> void:
	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return

	var scheme := int(file.get_value("controls", "scheme", 0))
	if scheme != CUSTOM:
		apply(scheme)
		return

	# Personalizado: se aplica evento por evento. Se recorre ACTIONS y no las claves
	# del archivo para no escribir en el InputMap un nombre de acción que venga de
	# un archivo editado a mano.
	for entry in ACTIONS:
		var action: String = entry["name"]
		var keycode := int(file.get_value("keys", action, 0))
		var button := int(file.get_value("buttons", action, 0))
		if keycode != 0:
			bind(action, keycode)
		elif button != 0:
			bind_mouse(action, button)

	current = CUSTOM
	# El dispositivo va aparte del esquema: con teclas personalizadas no hay
	# esquema del que deducirlo.
	aim_device = int(file.get_value("controls", "aim_device", DEVICE_KEYBOARD))


## "--scheme N" arranca con un esquema concreto, para probar de a dos sin tener
## que tocar el panel en cada máquina.
static func apply_cmdline() -> void:
	var args := OS.get_cmdline_user_args()
	var idx := args.find("--scheme")
	if idx == -1 or idx + 1 >= args.size() or not args[idx + 1].is_valid_int():
		return

	apply(args[idx + 1].to_int())


## Deja [param action] disparada por [param event] y nada más, y devuelve la
## acción a la que se le quitó ese evento, o "" si no había conflicto.
##
## El evento se le saca a quien lo tenía: dos acciones con la misma tecla no es un
## caso raro que se pueda ignorar —el personaje haría las dos cosas a la vez— y
## dejarlo pasar volvería imposible entender qué está mal.
static func _bind(action: String, event: InputEvent) -> String:
	var freed := ""

	for entry in ACTIONS:
		var other: String = entry["name"]
		if other == action or not InputMap.has_action(other):
			continue

		for existing in InputMap.action_get_events(other):
			if _same_input(existing, event):
				InputMap.action_erase_event(other, existing)
				freed = other

	_ensure_action(action)
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, event)
	_add_pad(action)

	# Ya no es ninguno de los esquemas armados, aunque por casualidad coincida:
	# afirmar lo contrario haría que el panel marcara como activo un esquema que
	# el jugador no eligió.
	current = CUSTOM
	return freed


## Si dos eventos son el mismo disparador. No se usa InputEvent.is_match() porque
## contesta true entre un evento de tecla y cualquier otro de la misma tecla con
## modificadores distintos, y acá hace falta la comparación exacta.
static func _same_input(a: InputEvent, b: InputEvent) -> bool:
	var key_a := a as InputEventKey
	var key_b := b as InputEventKey
	if key_a != null and key_b != null:
		return key_a.keycode == key_b.keycode

	var button_a := a as InputEventMouseButton
	var button_b := b as InputEventMouseButton
	if button_a != null and button_b != null:
		return button_a.button_index == button_b.button_index

	return false


static func _ensure_action(action: String) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)


static func _key_event(keycode: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	return event


static func _button_event(button: int) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button
	return event
