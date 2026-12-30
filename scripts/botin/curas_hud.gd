extends Control
## Cuántas curaciones se llevan encima y con qué tecla se aplica cada una.

const Kit := preload("res://scripts/arte/kit.gd")
const Curas := preload("res://scripts/botin/curas.gd")
const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const TRACK := Color(0.10, 0.11, 0.14, 0.72)
const GAP: float = 8.0
const TEXT := Color(1, 1, 1, 0.9)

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

	var box := Vector2((size.x - GAP) * 0.5, size.y)
	for i in Curas.KINDS.size():
		var kind: int = Curas.KINDS[i]
		_slot(Rect2(Vector2((box.x + GAP) * i, 0), box), kind, player.heal_count(kind), player)


func _slot(box: Rect2, kind: int, count: int, player: Player) -> void:
	var has := count > 0
	draw_rect(box, TRACK)
	# Encendido cuando sirve usarla: hay una y falta vida.
	var useful := has and not player.dead and player.health < roundi(Tuning.max_health)
	draw_rect(box, Curas.COLORS[kind] if useful else Color(0, 0, 0, 0.55), false, 2.0)

	var fade := Color(1, 1, 1, 1.0 if has else 0.28)
	var art := Kit.piece(ICONS[kind][0])
	var from: Rect2 = ICONS[kind][1]
	if art != null:
		var grown := from.size * minf(34.0 / from.size.x, 28.0 / from.size.y)
		draw_texture_rect_region(
			art, Rect2(box.position + Vector2(24, box.size.y * 0.5) - grown * 0.5, grown), from, fade
		)

	var middle := box.position.y + box.size.y * 0.5 + 7.0
	draw_string(BOLD, Vector2(box.position.x + 46, middle), "x%d" % count, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(TEXT, fade.a))
	draw_string(
		FONT, Vector2(box.position.x, middle), Controls.hint(Curas.ACTIONS[kind])["name"],
		HORIZONTAL_ALIGNMENT_RIGHT, box.size.x - 8.0, 20, Color("#ffd166", fade.a)
	)


func _local_player() -> Player:
	var players := get_tree().current_scene.get_node_or_null("Players")
	if players == null or not multiplayer.has_multiplayer_peer():
		return null

	var player := players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return null if player == null or player.is_queued_for_deletion() else player
