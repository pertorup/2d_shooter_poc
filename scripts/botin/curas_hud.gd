extends Control
## Cuántas granadas y curaciones se llevan encima, y con qué tecla se usa cada una.

const Kit := preload("res://scripts/arte/kit.gd")
const Curas := preload("res://scripts/botin/curas.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")
const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const TRACK := Color(0.10, 0.11, 0.14, 0.72)
const GAP: float = 6.0
const TEXT := Color(1, 1, 1, 0.9)

## Las granadas van en un solo recuadro: una casilla por tipo, y con qué se tira y se cambia.
const GRENADE_WIDTH: float = 216.0
const KIND_WIDTH: float = 58.0

## Qué parte del dibujo de la mano se muestra: el resto es margen.
const ICONS: Dictionary = {
	Curas.SYRINGE: ["w_jeringa", Rect2(16, 6, 30, 13)],
	Curas.MEDKIT: ["w_botiquin", Rect2(20, 4, 24, 20)],
}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(Presentation.enabled())


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var player := _local_player()
	if player == null:
		return

	_grenades(player)

	var left := GRENADE_WIDTH + GAP
	var box := Vector2((size.x - left - GAP) * 0.5, size.y)
	for i in Curas.KINDS.size():
		var kind: int = Curas.KINDS[i]
		var count := player.heal_count(kind)
		_slot(
			Rect2(Vector2(left + (box.x + GAP) * i, 0), box), ICONS[kind], count, Curas.ACTIONS[kind],
			Curas.COLORS[kind], count > 0 and not player.dead and player.health < roundi(Tuning.max_health)
		)


func _grenades(player: Player) -> void:
	var granadas: Node = get_tree().current_scene.granadas
	var box := Rect2(0, 0, GRENADE_WIDTH, size.y)
	var picked: int = granadas.picked(player)
	var kinds := 0
	draw_rect(box, TRACK)
	draw_rect(box, Color(0, 0, 0, 0.55), false, 1.0)
	for kind in Tipos.ALL.size():
		var count: int = granadas.left_of(player, kind)
		kinds += 1 if count > 0 else 0
		var cell := Rect2(KIND_WIDTH * kind, 0, KIND_WIDTH, size.y)
		_item(cell.position, Tipos.ALL[kind]["icon"], count)
		if kind == picked and count > 0 and not player.dead:
			draw_rect(cell, Color(Tipos.ALL[kind]["color"], 0.14))
			draw_rect(cell, Tipos.ALL[kind]["color"], false, 1.0)

	# Cambiar solo se ofrece cuando hay entre qué elegir.
	var middle := size.y * 0.5 + 5.0
	draw_string(
		FONT, Vector2(KIND_WIDTH * Tipos.ALL.size() + 7.0, middle), Controls.hint("grenade")["name"],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("#ffd166", 1.0 if kinds > 0 else 0.28)
	)
	draw_string(
		FONT, Vector2(0, middle), Controls.hint("grenade_next")["name"],
		HORIZONTAL_ALIGNMENT_RIGHT, GRENADE_WIDTH - 6.0, 15, Color("#ffd166", 1.0 if kinds > 1 else 0.28)
	)


## [param useful] lo enciende: usarla ahora serviría de algo.
func _slot(box: Rect2, icon: Array, count: int, action: String, color: Color, useful: bool) -> void:
	var has := count > 0
	draw_rect(box, TRACK)
	draw_rect(box, color if useful else Color(0, 0, 0, 0.55), false, 1.0)

	_item(box.position, icon, count)
	var fade := Color(1, 1, 1, 1.0 if has else 0.28)
	var middle := box.position.y + box.size.y * 0.5 + 5.0
	draw_string(
		FONT, Vector2(box.position.x, middle), Controls.hint(action)["name"],
		HORIZONTAL_ALIGNMENT_RIGHT, box.size.x - 6.0, 15, Color("#ffd166", fade.a)
	)


## El dibujo y cuántas hay, arrancando en [param at].
func _item(at: Vector2, icon: Array, count: int) -> void:
	var fade := Color(1, 1, 1, 1.0 if count > 0 else 0.28)
	var art := Kit.piece(icon[0])
	var from: Rect2 = icon[1]
	if art != null:
		var grown := from.size * minf(26.0 / from.size.x, 21.0 / from.size.y)
		draw_texture_rect_region(
			art, Rect2(at + Vector2(18, size.y * 0.5) - grown * 0.5, grown), from, fade
		)

	var middle := at.y + size.y * 0.5 + 5.0
	draw_string(BOLD, Vector2(at.x + 34, middle), "x%d" % count, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(TEXT, fade.a))


func _local_player() -> Player:
	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null or not multiplayer.has_multiplayer_peer():
		return null

	var player := players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return null if player == null or player.is_queued_for_deletion() else player
