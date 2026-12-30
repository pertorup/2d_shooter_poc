extends Control
## Quiénes están. Una sola tabla para tres momentos:
##
##   sala        al costado y siempre a la vista: quién está listo, y qué falta para arrancar
##   partida     en el medio, mientras se mantiene Tab
##   resultados  en el medio: quién ganó, y la revancha
##
## En la sala va al costado porque ahí se está jugando: el medio de la pantalla es del
## calentamiento.

const Estilo := preload("res://scripts/menu/estilo.gd")
const Flow := preload("res://scripts/match_flow.gd")

const ROW: float = 30.0
const PAD: float = 16.0
const ROOM_WIDTH: float = 360.0
const SCORE_WIDTH: float = 560.0

var _game: Node
var _held: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_game = get_parent().get_parent()
	if not Presentation.enabled():
		set_process(false)


func _process(_delta: float) -> void:
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	var button := event as InputEventJoypadButton
	var select := button != null and button.button_index == JOY_BUTTON_BACK
	var tab := key != null and key.keycode == KEY_TAB
	if (tab and not key.echo) or select:
		_held = event.is_pressed()

	if Controls.paused or not _playing() or not _game.match_flow.takes_ready():
		return

	var enter := key != null and key.pressed and not key.echo and key.keycode in [KEY_ENTER, KEY_KP_ENTER]
	if enter or (select and button.pressed):
		_game.sala.toggle_ready()
		get_viewport().set_input_as_handled()


func _playing() -> bool:
	return _game.players_node().has_node(NodePath(str(multiplayer.get_unique_id())))


func _draw() -> void:
	if not _playing():
		return

	match _game.match_flow.phase:
		Flow.Phase.LOBBY, Flow.Phase.COUNTDOWN: _draw_room()
		Flow.Phase.RESULTS: _draw_scores(true)
		Flow.Phase.LIVE:
			if _held:
				_draw_scores(false)


# ---------------------------------------------------------------------------

func _draw_room() -> void:
	var flow: Node = _game.match_flow
	var people := _sorted(false)
	var free := maxi(0, int(Tuning.match_size) - people.size())
	var shown := mini(people.size(), _room_for_rows(200.0))
	var at := Vector2(size.x - ROOM_WIDTH - 24.0, 24.0)
	var height := PAD * 2.0 + 40.0 + shown * ROW + (ROW if free > 0 or shown < people.size() else 0.0) + 74.0
	_panel(Rect2(at, Vector2(ROOM_WIDTH, height)))

	var left := at.x + PAD
	var right := at.x + ROOM_WIDTH - PAD
	var y := at.y + PAD + 20.0
	Estilo.write(self, _game.level.title if not _game.level.title.is_empty() else "SALA",
		Vector2(left, y), Estilo.INK, 20, true)
	_right("%d/%d" % [people.size(), int(Tuning.match_size)], right, y, Estilo.DIM)
	y += 40.0

	for i in shown:
		var id: int = people[i].name.to_int()
		var ready: bool = _game.sala.is_ready(id)
		_who(id, left, y)
		_right("LISTO" if ready else "...", right, y, Estilo.GREEN if ready else Estilo.DIM)
		_ping(id, right - 84.0, y)
		y += ROW

	if shown < people.size():
		Estilo.write(self, "Y %d MÁS" % (people.size() - shown), Vector2(left, y), Estilo.DIM)
		y += ROW
	elif free > 0:
		Estilo.write(self, "FALTA 1 JUGADOR" if free == 1 else "FALTAN %d JUGADORES" % free, Vector2(left, y), Estilo.DIM)
		y += ROW

	y += 14.0
	draw_rect(Rect2(left, y - 26.0, ROOM_WIDTH - PAD * 2.0, 2), Color(1, 1, 1, 0.12))
	if flow.phase == Flow.Phase.COUNTDOWN:
		Estilo.write(self, "ARRANCA EN %d" % ceili(flow.seconds_left()), Vector2(left, y + 10.0), Estilo.AMBER, 20, true)
		return

	var mine: bool = _game.sala.is_ready(multiplayer.get_unique_id())
	var alone := people.size() == 1
	if alone and flow.waits_to_fill():
		Estilo.write(self, "ESPERANDO JUGADORES", Vector2(left, y + 8.0), Estilo.AMBER, 20, true)
	else:
		_prompt("ESPERANDO AL RESTO" if mine else ("EMPEZAR YA" if alone else "LISTO"), left, y, mine)
	Estilo.write(self,
		"ARRANCA AL LLENARSE" if flow.waits_to_fill() else "EN %s COMPLETAN BOTS" % flow.clock(),
		Vector2(left, y + 32.0), Estilo.DIM)


func _draw_scores(final: bool) -> void:
	var flow: Node = _game.match_flow
	var all := _sorted(true)
	var shown := mini(all.size(), _room_for_rows(230.0))
	var height := PAD * 2.0 + 70.0 + shown * ROW + (78.0 if final else 0.0)
	var at := Vector2((size.x - SCORE_WIDTH) * 0.5, maxf(20.0, (size.y - height) * 0.4)).round()
	_panel(Rect2(at, Vector2(SCORE_WIDTH, height)))

	var left := at.x + PAD
	var right := at.x + SCORE_WIDTH - PAD
	var y := at.y + PAD + 22.0
	Estilo.write(self, _headline(all) if final else "MARCADOR", Vector2(left, y),
		Estilo.AMBER if final else Estilo.INK, 20, true)
	y += 32.0
	_right("PING", right, y, Estilo.DIM)
	_right("BAJAS", right - 110.0, y, Estilo.DIM)
	y += ROW

	for i in shown:
		var player: Node = all[i]
		var id := player.name.to_int()
		if id == multiplayer.get_unique_id():
			draw_rect(Rect2(at.x + 6.0, y - 21.0, SCORE_WIDTH - 12.0, ROW - 2.0), Color(1, 1, 1, 0.08))
		_right(str(i + 1), left + 26.0, y, Estilo.DIM)
		_who(id, left + 42.0, y)
		_right(str(player.kills), right - 110.0, y, Estilo.INK)
		if id > 0:
			_ping(id, right, y)
			if final and _game.sala.is_ready(id):
				_right("LISTO", right - 220.0, y, Estilo.GREEN)
		else:
			_right("BOT", right, y, Estilo.DIM)
		y += ROW

	if final:
		y += 14.0
		var mine: bool = _game.sala.is_ready(multiplayer.get_unique_id())
		_prompt("ESPERANDO AL RESTO" if mine else "REVANCHA", left, y, mine)
		Estilo.write(self, "A LA SALA EN %d" % ceili(flow.seconds_left()), Vector2(left, y + 32.0), Estilo.DIM)


func _headline(sorted: Array) -> String:
	if sorted.is_empty():
		return "FIN DE LA PARTIDA"
	if sorted.size() > 1 and sorted[0].kills == sorted[1].kills:
		return "EMPATE"

	var id: int = sorted[0].name.to_int()
	return "GANASTE" if id == multiplayer.get_unique_id() else "GANÓ %s" % _game.sala.name_of(id).to_upper()


func _sorted(with_bots: bool) -> Array:
	var all: Array = _game.players_node().get_children().filter(func(node: Node) -> bool:
		return not node.is_queued_for_deletion() and (with_bots or node.name.to_int() > 0)
	)
	# Con las mismas bajas manda el id, o las filas bailarían de un cuadro al otro.
	all.sort_custom(func(a: Node, b: Node) -> bool:
		if with_bots and a.kills != b.kills:
			return a.kills > b.kills
		return a.name.to_int() > b.name.to_int() if with_bots else a.name.to_int() < b.name.to_int()
	)
	return all


func _room_for_rows(taken: float) -> int:
	return maxi(1, int((size.y - taken) / ROW))


func _panel(rect: Rect2) -> void:
	draw_rect(rect, Estilo.PANEL)
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, 2)), Estilo.AMBER)


func _who(id: int, x: float, y: float) -> void:
	draw_rect(Rect2(x, y - 14.0, 14, 14), Player.color_for_peer(id))
	var mine := id == multiplayer.get_unique_id()
	Estilo.write(self, _game.sala.name_of(id), Vector2(x + 24.0, y), Color.WHITE if mine else Estilo.INK, 20, mine)


func _ping(id: int, right: float, y: float) -> void:
	var ping: int = _game.sala.ping_of(id)
	if ping > 0:
		_right(str(ping), right, y, Estilo.DIM if ping < 120 else (Estilo.AMBER if ping < 200 else Estilo.RED))


## La tecla en un recuadro, y qué hace.
func _prompt(text: String, x: float, y: float, done: bool) -> void:
	var key := String(Controls.pad_hint(JOY_BUTTON_BACK, false)["text"]) if Controls.pad_in_use else "ENTER"
	var wide := Estilo.width(key) + 14.0
	draw_rect(Rect2(x, y - 12.0, wide, 26), Estilo.HOVER)
	Estilo.write(self, key, Vector2(x + 7.0, y + 8.0), Estilo.INK)
	Estilo.write(self, text, Vector2(x + wide + 12.0, y + 8.0), Estilo.GREEN if done else Estilo.AMBER, 20, true)


func _right(text: String, x: float, y: float, color: Color) -> void:
	Estilo.write(self, text, Vector2(x - Estilo.width(text), y), color)
