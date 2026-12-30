extends Control
## El círculo de abrir un cofre, qué tecla apretar, y qué te tocó.
##
## Vive en la interfaz pero se ubica sobre el cofre: en el mundo lo oscurecería la
## penumbra del mapa, que es justo donde hay cofres.

const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const RING_RADIUS: float = 24.0
const RING_WIDTH: float = 7.0
const LIFT: float = 84.0

const TRACK := Color(0.05, 0.06, 0.08, 0.78)
const FILL := Color("#ffd166")
const DONE := Color("#7fe08a")
const OUTLINE := Color(0, 0, 0, 0.85)

const NOTICE_SECONDS: float = 2.6

## {text, color, age}
var _notices: Array[Dictionary] = []
var _loot: Node = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not Presentation.enabled():
		set_process(false)
		return

	_loot = get_tree().root.find_child("Loot", true, false)
	_loot.notice.connect(func(text: String, color: Color) -> void:
		_notices.append({"text": text, "color": color, "age": 0.0})
		if _notices.size() > 3:
			_notices.pop_front()
	)


func _process(delta: float) -> void:
	for notice in _notices:
		notice["age"] += delta
	_notices = _notices.filter(func(n: Dictionary) -> bool: return n["age"] < NOTICE_SECONDS)
	queue_redraw()


func _draw() -> void:
	var scene := get_tree().current_scene
	if scene == null or _loot == null:
		return

	for node in scene.get_node("Players").get_children():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion():
			continue

		if player.opening != null:
			# El de un rival se ve solo si se lo ve a él.
			if player.is_local_player() or player.is_seen():
				var needed: int = _loot.ticks_to_open()
				_draw_ring(player.opening.global_position, float(player.opening_ticks) / needed)
		elif player.is_local_player() and scene.match_flow.is_live():
			var chest: Node2D = _loot.chest_at(player.position)
			if chest != null:
				_draw_hint(chest.global_position)

	_draw_notices()


func _to_screen(at: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform() * (at - Vector2(0, LIFT))


func _draw_ring(at: Vector2, progress: float) -> void:
	var center := _to_screen(at)
	var part := clampf(progress, 0.0, 1.0)
	draw_circle(center, RING_RADIUS + RING_WIDTH, TRACK)
	draw_arc(center, RING_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.14), RING_WIDTH, true)
	if part > 0.0:
		draw_arc(
			center, RING_RADIUS, -PI * 0.5, -PI * 0.5 + TAU * part, 48,
			FILL.lerp(DONE, smoothstep(0.85, 1.0, part)), RING_WIDTH, true
		)
	_text(BOLD, center + Vector2(0, 5), "%d" % floori(part * 100.0), 10, Color.WHITE)


func _draw_hint(at: Vector2) -> void:
	_text(
		FONT, _to_screen(at) + Vector2(0, 14),
		"MANTENÉ %s PARA ABRIR" % Controls.binding_name("interact").to_upper(), 20, FILL
	)


func _draw_notices() -> void:
	var y := size.y * 0.68
	for i in range(_notices.size() - 1, -1, -1):
		var notice := _notices[i]
		var age: float = notice["age"]
		var alpha := clampf((NOTICE_SECONDS - age) * 2.0, 0.0, 1.0)
		var pop := 14.0 * maxf(0.0, 1.0 - age * 7.0)
		_text(BOLD, Vector2(size.x * 0.5, y + pop), notice["text"], 30, Color(notice["color"], alpha))
		y += 38.0


func _text(font: Font, center: Vector2, text: String, points: int, color: Color) -> void:
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
	var at := (center - Vector2(width * 0.5, 0)).round()
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, points, 6, Color(OUTLINE, OUTLINE.a * color.a))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, points, color)
