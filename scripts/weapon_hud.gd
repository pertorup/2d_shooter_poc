extends RichTextLabel
## Arma equipada, cargador y estado de recarga del jugador local.
##
## Lee del propio personaje y no de un estado replicado aparte: la munición ya la
## calcula la máquina del jugador tick a tick, así que el contador responde al
## instante y no espera el viaje al servidor. Si el servidor no está de acuerdo,
## la corrección llega por `Weapon._sync_weapon` y el número se acomoda solo.
##
## El combustible del jetpack no está acá: es una barra dibujada aparte
## (jetpack_gauge.gd). Contar caracteres no sirve para algo que hay que mirar
## de reojo mientras se vuela y se dispara — por eso el cargador tampoco se cuenta
## acá con caracteres, sino con celdas de color (ver [method _ammo_bar]).
##
## Al lado del cargador va la reserva. La de la pistola es infinita y se muestra como "∞",
## para que se lea como una decisión y no como un contador roto.

## Debug del arma (F2): estado, cadencia y retroceso en números.
##
## Va acá y no en el panel de ajustes porque hay que verlo **mientras se
## dispara**, y el panel suelta el mouse y detiene el juego.
const DEBUG_KEY: Key = KEY_F2

## Cuántas celdas tiene la barra del cargador como máximo.
##
## Un cargador de 12 o menos se dibuja **bala por bala**: cada celda es un tiro y
## la cuenta se lee sin leer el número. De ahí para arriba la barra pasa a ser
## proporcional, porque 30 celdas ya no se cuentan de un vistazo y encima ocupan
## media pantalla.
const AMMO_CELLS: int = 12

## Colores de la barra según cuánto queda. Es la información que la barra existe
## para dar: si conviene recargar ahora o si todavía hay para un intercambio.
const AMMO_FULL := Color("#7fe08a")
const AMMO_LOW := Color("#ffd166")
const AMMO_CRITICAL := Color("#ff7b6b")
const AMMO_EMPTY_CELL := Color("#2f2f38")

## Debajo de estas fracciones del cargador la barra cambia de color.
const LOW_RATIO: float = 0.5
const CRITICAL_RATIO: float = 0.25

var _debug: bool = false
var _player: Player = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	bbcode_enabled = true
	scroll_active = false
	fit_content = true
	_debug = OS.get_cmdline_user_args().has("--weapon-debug")


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != DEBUG_KEY:
		return

	_debug = not _debug
	get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	var player := _local_player()
	if player == null:
		text = ""
		return

	var info := player.weapon.hud_state()
	var lines := PackedStringArray()

	lines.append("[b]%s[/b]   %s" % [
		String(info["name"]).to_upper(), _slot_strip(player)
	])
	var reserve := int(info["reserve"])
	if info["melee"]:
		lines.append("[font_size=40]∞[/font_size]")
		lines.append("[color=#8a8a95]CUERPO A CUERPO[/color]")
	else:
		lines.append("[font_size=40]%d[/font_size] / %s" % [
			int(info["ammo"]), "∞" if reserve < 0 else str(reserve),
		])
		lines.append(_ammo_bar(int(info["ammo"]), int(info["magazine"]), info["reloading"]))

	if info["melee"]:
		pass
	elif reserve == 0 and int(info["ammo"]) <= 0:
		lines.append("[color=#ff7b6b]SIN MUNICIÓN — 1 para la pistola[/color]")
	elif info["reloading"]:
		lines.append("[color=#ffd166]RECARGANDO[/color]")
	elif int(info["ammo"]) <= 0:
		lines.append("[color=#ff7b6b]SIN BALAS — R para recargar[/color]")
	else:
		lines.append(_reload_cost(info))

	if _debug:
		lines.append_array(_debug_lines(info))

	# Alineado a la derecha por bbcode y no por propiedad: RichTextLabel no tiene
	# horizontal_alignment, eso es de Label.
	text = "[right]%s[/right]" % "\n".join(lines)


## Las seis teclas: marcada la activa, clara la que tiene un arma y casi apagada la que
## todavía no. El hueco es información: es lo que falta conseguir.
func _slot_strip(player: Player) -> String:
	var parts := PackedStringArray()
	for slot in range(1, 7):
		if slot == Weapons.slot_of(player.weapon_index):
			parts.append("[color=#ffd166][b]%d[/b][/color]" % slot)
		elif Weapons.pick_for_slot(slot, player.owned, player.weapon_index) >= 0:
			parts.append("[color=#d8d8e0]%d[/color]" % slot)
		else:
			parts.append("[color=#4a4a52]%d[/color]" % slot)

	return " ".join(parts)


## El cargador como barra de celdas.
##
## [b]Reemplaza a la barra de progreso de recarga, y el cambio es de fondo.[/b] La
## barra vieja contestaba "cuánto falta para que termine algo que ya empecé", que
## es una pregunta que el jugador no tiene mientras la mira: ya sabe que está
## recargando, lo está mirando y no puede hacer nada al respecto. La pregunta que sí
## tiene, y que un número solo contesta mal, es **si le conviene recargar ahora**, y
## eso es cuánto queda del cargador.
##
## Recargando de a una bala, además, esta barra es la que muestra el progreso de
## verdad: se llena de a un cartucho, que es exactamente lo que está pasando.
##
## Las celdas se dibujan con `bgcolor` sobre espacios y no con caracteres de
## bloque: un `█` depende de que la fuente lo tenga, y una fuente que no lo tenga
## dibuja un cuadrito vacío que se lee como un bug. Un fondo de color no depende de
## nada.
func _ammo_bar(ammo: int, magazine: int, reloading: bool) -> String:
	if magazine <= 0:
		return ""

	var cells := mini(magazine, AMMO_CELLS)
	var ratio := clampf(float(ammo) / float(magazine), 0.0, 1.0)

	# Bala por bala mientras entren; de ahí para arriba, proporcional y redondeando
	# para arriba: con una bala en el cargador tiene que quedar una celda prendida,
	# porque una barra vacía con un tiro adentro es la peor información posible.
	var filled := ammo if magazine <= cells else ceili(ratio * cells)
	filled = clampi(filled, 0, cells)

	var color := AMMO_FULL
	if ratio <= CRITICAL_RATIO:
		color = AMMO_CRITICAL
	elif ratio <= LOW_RATIO:
		color = AMMO_LOW

	# Recargando se apaga un poco: la munición que se ve es la que hay ahora, y
	# ahora el arma no está lista. Es la misma información con menos peso visual.
	if reloading:
		color = color.darkened(0.35)

	var on := color.to_html(false)
	var off := AMMO_EMPTY_CELL.to_html(false)
	# Con el cuadrado de la tipografía y no con fondo de texto: el fondo llena todo el
	# renglón y pega las celdas entre sí.
	return "[color=#%s]%s[/color][color=#%s]%s[/color]" % [
		on, "■".repeat(filled), off, "■".repeat(cells - filled),
	]


## Cuánto costaría recargar **ahora**, en segundos.
##
## [b]Es la forma de enseñar la recarga táctica sin un tutorial.[/b] Recargar con
## bala en recámara es 25% más rápido (ver WeaponState.stage_ticks), y hasta acá eso
## no lo decía nada: se descubría jugando o no se descubría. Un cartel que explique
## la mecánica sería ruido permanente; un número que **cambia cuando te quedás en
## seco** enseña la misma cosa por contraste y sin decir una palabra.
##
## Se muestra solo cuando recargar tiene sentido: con el cargador lleno no aparece
## —apretar R no haría nada— y en seco el lugar lo ocupa el aviso de sin balas, que
## ahí es más urgente. Las armas que no distinguen muestran su único número, que
## sigue siendo información: cuánto vas a estar sin poder disparar.
func _reload_cost(info: Dictionary) -> String:
	if int(info["ammo"]) >= int(info["magazine"]) or int(info["reserve"]) == 0:
		return ""

	var seconds := float(info["reload_stage_ticks"]) / 60.0
	var suffix := " por bala" if info["reload_per_shell"] else ""
	var color := "#7fe08a" if info["reload_tactical"] else "#8a8a95"

	return "[color=%s][font_size=10]R · %.2f s%s[/font_size][/color]" % [
		color, seconds, suffix,
	]


## Lo que hace falta para ajustar números mirando la pantalla: en qué estado está
## el arma, cuánto le falta para poder volver a disparar y cuánto retroceso lleva
## encima. Sin esto, "la SMG se va de mano" es una impresión y no un número.
func _debug_lines(info: Dictionary) -> PackedStringArray:
	var names := ["Idle", "Firing", "Reloading"]
	var lines := PackedStringArray()

	lines.append("[color=#7fd1ff][font_size=10]estado %s · cooldown %d/%d ticks[/font_size][/color]" % [
		names[clampi(int(info["state"]), 0, 2)],
		int(info["cooldown_left"]), int(info["cooldown_ticks"]),
	])
	lines.append("[color=#7fd1ff][font_size=10]recarga %.2f de %d ticks · %s[/font_size][/color]" % [
		float(info["reload_progress"]), int(info["reload_stage_ticks"]),
		"tactica" if info["reload_tactical"] else "en seco",
	])
	lines.append("[color=#7fd1ff][font_size=10]retroceso %.1f° / %.1f°[/font_size][/color]" % [
		float(info["recoil"]), float(info["recoil_max"]),
	])
	# El cono es el número que hay que mirar para ajustar el bloom: `bloom` es lo
	# acumulado disparando y `cono` es lo que sale de verdad, o sea con la
	# dispersión propia del arma y con lo que suma estar corriendo. La diferencia
	# entre los dos es justamente el costo de moverse.
	lines.append("[color=#7fd1ff][font_size=10]bloom %.1f° / %.1f° · cono %.1f° · rafaga %d[/font_size][/color]" % [
		float(info["bloom"]), float(info["bloom_max"]),
		float(info["cone"]), int(info["burst"]),
	])

	return lines


## El personaje propio, o null si todavía no hay. Se re-busca cada vez que se
## perdió: al morir se respawnea el mismo nodo, pero al reconectar es otro.
func _local_player() -> Player:
	if _player != null and is_instance_valid(_player) and not _player.is_queued_for_deletion():
		return _player

	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null:
		return null

	_player = players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return _player
