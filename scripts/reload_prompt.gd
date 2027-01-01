extends Control
## "Recargá": un cargador encendido sobre el personaje, con la tecla al lado.
##
## [b]Va sobre el personaje y no en la esquina[/b], que es donde está el contador: el que
## se queda seco en medio de un tiroteo no mira la esquina. Y es un dibujo porque se
## entiende de reojo; una frase hay que leerla.
##
## Aparece solo con el arma vacía. Si tampoco queda reserva, recargar no sirve y lo que
## muestra es la pistola con su tecla.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

## Qué se mete en cada arma, según cómo recarga. El resto lleva cargador.
const PICTURES: Dictionary = {"shell": "aviso_cartucho", "tube": "aviso_cohete", "tank": "aviso_tanque"}

## Arriba de la barra de vida; y más arriba si ahí está el cartel de un cofre.
const LIFT: float = 76.0
const LIFT_OVER_CHEST: float = 122.0

## Cuánto más grande que el arte del juego. Es lo único en pantalla que tiene que gritar.
const SIZE: float = 1.5

const BEATS_PER_SECOND: float = 2.2
const EMPTY := Color("#ff8a2a")
const SPENT := Color("#ff5548")

const CAP := Color("#f2efe6")
const CAP_SIDE := Color("#8b877c")
const CAP_TEXT := Color("#1b1d22")
const CAP_HEIGHT: float = 17.0

var _age: float = 0.0
var _glow: Brillo = null
var _picture: Texture2D = null
var _hint: Dictionary = {}
var _spent: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	if not Presentation.enabled():
		set_process(false)
		return

	_glow = Brillo.new()
	add_child(_glow)


func _process(delta: float) -> void:
	var player := _local_player()
	_picture = null
	if player != null and not player.dead:
		_choose(player)

	visible = _picture != null
	if not visible:
		_age = 0.0
		return

	_age += delta
	_place(player)
	queue_redraw()


## Qué dibujo toca ahora, si toca alguno.
func _choose(player: Player) -> void:
	if player.is_healing():
		return

	var info := player.weapon.hud_state()
	if info["melee"] or info["reloading"] or int(info["ammo"]) > 0:
		return

	_spent = int(info["reserve"]) == 0
	if _spent:
		_picture = Kit.piece("w_pistola")
		_hint = Controls.pistol_hint()
		return

	var style := String(player.weapon_def()["reload_style"])
	_picture = Kit.piece(PICTURES.get(style, "aviso_cargador"))
	_hint = Controls.hint("reload")


func _place(player: Player) -> void:
	var view := get_viewport().get_canvas_transform()
	var loot: Node = get_tree().current_scene.get("loot")
	var busy: bool = loot != null and loot.goal_at(player) != null
	scale = Vector2.ONE * view.get_scale().x * SIZE
	position = (view * (player.global_position - Vector2(0, LIFT_OVER_CHEST if busy else LIFT))).round()


## Latido: sube de golpe y baja despacio, que es lo que se ve con el rabillo del ojo.
func _beat() -> float:
	return pow(1.0 - fposmod(_age * BEATS_PER_SECOND, 1.0), 2.0)


func _draw() -> void:
	if _picture == null:
		return

	var beat := _beat()
	var art := _picture.get_size()
	var cap := cap_size(_hint)
	var gap := 5.0
	var left := -(art.x + gap + cap.x) * 0.5
	var center := Vector2(left + art.x * 0.5, 0)

	_glow.position = center
	_glow.shine(SPENT if _spent else EMPTY, 34.0 + 10.0 * beat, 0.55 + 0.45 * beat)

	var grown := art * (1.0 + 0.14 * beat)
	var lit := Color.WHITE.lerp(Color(1.7, 1.45, 1.15), beat)
	draw_texture_rect(_picture, Rect2(center - grown * 0.5, grown), false, lit)

	# La tecla se hunde con el latido: dice "apretame" sin decirlo.
	draw_cap(Vector2(left + art.x + gap + cap.x * 0.5, 0), _hint, beat > 0.35)


static func cap_size(hint: Dictionary) -> Vector2:
	if hint["shape"] != Controls.SHAPE_KEY:
		return Vector2.ONE * CAP_HEIGHT

	var width := BOLD.get_string_size(hint["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	return Vector2(maxf(CAP_HEIGHT, width + 8.0), CAP_HEIGHT)


## Una tecla, o un botón redondo de joystick.
func draw_cap(center: Vector2, hint: Dictionary, down: bool) -> void:
	var cap := cap_size(hint)
	var sink := Vector2(0, 2.0 if down else 0.0)
	var face := Rect2(center - cap * 0.5 + sink, cap)

	if hint["shape"] == Controls.SHAPE_KEY:
		var bottom := center.y + cap.y * 0.5 + 3.0
		draw_rect(Rect2(face.position.x - 1, face.position.y - 1, cap.x + 2, bottom - face.position.y + 2), CAP_TEXT)
		draw_rect(Rect2(face.position.x, face.position.y, cap.x, bottom - face.position.y), CAP_SIDE)
		draw_rect(face, CAP)
		_letter(face.get_center(), hint["text"], CAP_TEXT)
		return

	if hint["shape"] == Controls.SHAPE_DPAD_UP:
		var arm := cap.x / 3.0
		for grow: float in [1.0, 0.0]:
			var tone := CAP_TEXT if grow > 0.0 else CAP_SIDE
			draw_rect(Rect2(face.position + Vector2(arm, 0), Vector2(arm, cap.y)).grow(grow), tone)
			draw_rect(Rect2(face.position + Vector2(0, arm), Vector2(cap.x, arm)).grow(grow), tone)
		draw_rect(Rect2(face.position + Vector2(arm, 0), Vector2(arm, arm)), Color("#ffd166"))
		return

	var middle := center + sink
	var radius := cap.x * 0.5
	var color: Color = hint["color"]
	draw_circle(center + Vector2(0, 3), radius + 1.0, CAP_TEXT)
	draw_circle(middle, radius, Color("#2a2d35"))
	draw_arc(middle, radius - 1.0, 0.0, TAU, 32, color, 1.5, true)
	match hint["shape"]:
		Controls.SHAPE_CROSS:
			draw_line(middle - Vector2(4, 4), middle + Vector2(4, 4), color, 1.8, true)
			draw_line(middle - Vector2(4, -4), middle + Vector2(4, -4), color, 1.8, true)
		Controls.SHAPE_CIRCLE:
			draw_arc(middle, 4.2, 0.0, TAU, 24, color, 1.8, true)
		Controls.SHAPE_SQUARE:
			draw_rect(Rect2(middle - Vector2(3.8, 3.8), Vector2(7.6, 7.6)), color, false, 1.8)
		Controls.SHAPE_TRIANGLE:
			draw_polyline(PackedVector2Array([
				middle + Vector2(0, -5), middle + Vector2(4.6, 3.2),
				middle + Vector2(-4.6, 3.2), middle + Vector2(0, -5),
			]), color, 1.8, true)
		_:
			_letter(middle, hint["text"], color)


func _letter(center: Vector2, text: String, color: Color) -> void:
	var width := BOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	var drop := (BOLD.get_ascent(10) - BOLD.get_descent(10)) * 0.5
	draw_string(BOLD, center + Vector2(-width * 0.5, drop), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, color)


func _local_player() -> Player:
	var scene := get_tree().current_scene
	var players := scene.get_node_or_null("Players") if scene != null else null
	if players == null or not multiplayer.has_multiplayer_peer():
		return null

	var player := players.get_node_or_null(NodePath(str(multiplayer.get_unique_id()))) as Player
	return null if player == null or player.is_queued_for_deletion() else player
