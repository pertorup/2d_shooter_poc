extends Control
## Los primeros diez, a la izquierda y siempre a la vista durante la partida.
##
## La fila propia va en otro color y con fondo: la pregunta que contesta de reojo es "en
## qué puesto estoy". Por eso, si uno no entra entre los diez, su fila va igual, abajo y
## separada, con el puesto que le toca. La tabla completa es la de Tab: ver tabla.gd.

const Estilo := preload("res://scripts/menu/estilo.gd")

const TOP: int = 10
const ROW: float = 21.0
const FONT_SIZE: int = 15
const PAD: float = 6.0
const BACK := Color(0.05, 0.06, 0.09, 0.45)

@onready var _game: Node = get_parent().get_parent()
@onready var _table: Control = get_parent().get_node("Tabla")


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(Presentation.enabled())


func _process(_delta: float) -> void:
	queue_redraw()


## Qué puestos se muestran, contando desde cero. [param mine] es el propio, o -1.
static func rows(count: int, mine: int) -> Array[int]:
	var shown: Array[int] = []
	for i in mini(count, TOP):
		shown.append(i)
	if mine >= TOP:
		shown.append(mine)
	return shown


func _draw() -> void:
	# En la sala y en el marcador final la tabla ya está a la vista.
	if _game.get_node("UI/Menu").visible or not _game.match_flow.is_live():
		return

	var all: Array = _table.sorted(true)
	if all.is_empty():
		return

	var me := multiplayer.get_unique_id()
	var mine := -1
	for i in all.size():
		if all[i].name.to_int() == me:
			mine = i

	var shown := rows(all.size(), mine)
	var gap := 8.0 if mine >= TOP else 0.0
	draw_rect(Rect2(0, 0, size.x, shown.size() * ROW + PAD * 2.0 + gap), BACK)

	var y := PAD
	for place in shown:
		if place >= TOP:
			draw_rect(Rect2(PAD, y + 3.0, size.x - PAD * 2.0, 1), Color(1, 1, 1, 0.25))
			y += gap
		_row(place, all[place], place == mine, y)
		y += ROW


func _row(place: int, player: Node, mine: bool, y: float) -> void:
	var id := player.name.to_int()
	var ink := Estilo.AMBER if mine else Estilo.INK
	if mine:
		draw_rect(Rect2(0, y, size.x, ROW), Color(Estilo.AMBER, 0.2))
		draw_rect(Rect2(0, y, 3, ROW), Estilo.AMBER)

	var base := y + ROW * 0.5 + 5.0
	var number := str(place + 1)
	Estilo.write(self, number, Vector2(30.0 - Estilo.width(number, FONT_SIZE), base), ink if mine else Estilo.DIM, FONT_SIZE, mine)
	draw_rect(Rect2(38, y + 5.0, 11, 11), Player.color_for_peer(id))

	var kills := str(player.kills)
	var right := size.x - 8.0 - Estilo.width(kills, FONT_SIZE)
	var name := String(_game.sala.name_of(id))
	while name.length() > 1 and 56.0 + Estilo.width(name, FONT_SIZE) > right - 8.0:
		name = name.left(-1)
	Estilo.write(self, name, Vector2(56, base), ink, FONT_SIZE, mine)
	Estilo.write(self, kills, Vector2(right, base), ink, FONT_SIZE, mine)
