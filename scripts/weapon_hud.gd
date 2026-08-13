extends RichTextLabel
## Arma equipada, cargador y estado de recarga del jugador local.
##
## Lee del propio personaje y no de un estado replicado aparte: la munición ya la
## calcula la máquina del jugador tick a tick, así que el contador responde al
## instante y no espera el viaje al servidor. Si el servidor no está de acuerdo,
## la corrección llega por `Weapon._sync_weapon` y el número se acomoda solo.
##
## El combustible del jetpack no está acá: es una barra dibujada aparte
## (jetpack_gauge.gd). Contar caracteres `=` no sirve para algo que hay que mirar
## de reojo mientras se vuela y se dispara.
##
## [b]La reserva es infinita a propósito.[/b] En esta etapa hay cargador, hay que
## recargar y quedarse en seco cuesta, pero no hay que administrar munición: eso
## necesita pickups, y todavía no es lo que se está probando. El "∞" está para que
## se lea como una decisión y no como un contador roto.

## Debug del arma (F2): estado, cadencia y retroceso en números.
##
## Va acá y no en el panel de ajustes porque hay que verlo **mientras se
## dispara**, y el panel suelta el mouse y detiene el juego.
const DEBUG_KEY: Key = KEY_F2

const RELOAD_BAR_CELLS: int = 12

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
		String(info["name"]).to_upper(), _slot_strip(player.weapon_index)
	])
	lines.append("[font_size=30]%d[/font_size] / ∞" % int(info["ammo"]))

	if info["reloading"]:
		lines.append("[color=#ffd166]RECARGANDO %s[/color]" % _bar(info["reload_progress"]))
	elif int(info["ammo"]) <= 0:
		lines.append("[color=#ff7b6b]SIN BALAS — R para recargar[/color]")

	if _debug:
		lines.append_array(_debug_lines(info))

	# Alineado a la derecha por bbcode y no por propiedad: RichTextLabel no tiene
	# horizontal_alignment, eso es de Label.
	text = "[right]%s[/right]" % "\n".join(lines)


## Los seis slots, con el activo marcado. Los que el catálogo no llena se
## muestran igual y en gris: el hueco es información —es el arma que todavía no
## existe— y verlo evita la duda de si la tecla no anduvo.
func _slot_strip(active: int) -> String:
	var parts := PackedStringArray()
	for i in 6:
		if i >= Weapons.count():
			parts.append("[color=#4a4a52]%d[/color]" % (i + 1))
		elif i == active:
			parts.append("[color=#ffd166][b]%d[/b][/color]" % (i + 1))
		else:
			parts.append("[color=#8a8a95]%d[/color]" % (i + 1))

	return " ".join(parts)


func _bar(progress: float) -> String:
	var filled := roundi(clampf(progress, 0.0, 1.0) * RELOAD_BAR_CELLS)
	return "[%s%s]" % ["=".repeat(filled), ".".repeat(RELOAD_BAR_CELLS - filled)]


## Lo que hace falta para ajustar números mirando la pantalla: en qué estado está
## el arma, cuánto le falta para poder volver a disparar y cuánto retroceso lleva
## encima. Sin esto, "la SMG se va de mano" es una impresión y no un número.
func _debug_lines(info: Dictionary) -> PackedStringArray:
	var names := ["Idle", "Firing", "Reloading"]
	var lines := PackedStringArray()

	lines.append("[color=#7fd1ff][font_size=13]estado %s · cooldown %d/%d ticks[/font_size][/color]" % [
		names[clampi(int(info["state"]), 0, 2)],
		int(info["cooldown_left"]), int(info["cooldown_ticks"]),
	])
	lines.append("[color=#7fd1ff][font_size=13]retroceso %.1f° / %.1f°[/font_size][/color]" % [
		float(info["recoil"]), float(info["recoil_max"]),
	])
	# El cono es el número que hay que mirar para ajustar el bloom: `bloom` es lo
	# acumulado disparando y `cono` es lo que sale de verdad, o sea con la
	# dispersión propia del arma y con lo que suma estar corriendo. La diferencia
	# entre los dos es justamente el costo de moverse.
	lines.append("[color=#7fd1ff][font_size=13]bloom %.1f° / %.1f° · cono %.1f° · rafaga %d[/font_size][/color]" % [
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
