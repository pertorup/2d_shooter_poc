extends Control
## El círculo de abrir un cofre, usar una máquina o curarse, qué tecla apretar, y qué te
## tocó.
##
## Vive en la interfaz pero se ubica sobre el cofre: en el mundo lo oscurecería la
## penumbra del mapa, que es justo donde hay cofres.

const Maquina := preload("res://scripts/botin/maquina.gd")
const Curas := preload("res://scripts/botin/curas.gd")
const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const RING_RADIUS: float = 24.0
const RING_WIDTH: float = 7.0

## A qué altura del personaje va el círculo de curarse: libra la barra de vida.
const HEAL_LIFT: float = 84.0

const TRACK := Color(0.05, 0.06, 0.08, 0.78)
const FILL := Color("#ffd166")
const DONE := Color("#7fe08a")
const DIM := Color("#c9ccd4")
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
	_explain_heal()
	queue_redraw()


func _draw() -> void:
	var scene := get_tree().current_scene
	if scene == null or _loot == null:
		return

	for node in scene.get_node("Players").get_children():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion():
			continue

		# El de un rival se ve solo si se lo ve a él.
		var visible_here := player.is_local_player() or player.is_seen()
		if player.is_healing():
			if visible_here:
				_draw_ring(
					_to_screen(player.drawn_position(), HEAL_LIFT), player.heal_progress(),
					Curas.COLORS[player.heal_kind]
				)
		elif player.opening != null:
			if visible_here:
				var needed: int = _loot.ticks_to_use(player.opening)
				_draw_ring(
					_to_screen(player.opening.global_position, player.opening.LIFT),
					float(player.opening_ticks) / needed, FILL
				)
		elif player.is_local_player() and _draw_capsule(player, scene.level):
			pass
		elif player.is_local_player() and scene.match_flow.is_live():
			_draw_offer(player)

	_draw_notices()


## Por qué no pasa nada al apretar la tecla de curarse. Callado parece roto.
func _explain_heal() -> void:
	var player := get_tree().current_scene.get_node_or_null(
		"Players/%d" % multiplayer.get_unique_id()
	) as Player if multiplayer.has_multiplayer_peer() else null
	if player == null or player.dead or player.is_healing():
		return

	for kind in Curas.KINDS:
		if not Input.is_action_just_pressed(Curas.ACTIONS[kind]):
			continue
		if player.heal_count(kind) <= 0:
			_loot.notice.emit("NO TENÉS %s" % Curas.NAMES[kind], DIM)
		elif player.health >= roundi(Tuning.max_health):
			_loot.notice.emit("VIDA COMPLETA", DIM)
	var granadas: Node = get_tree().current_scene.granadas
	if Input.is_action_just_pressed("grenade") and granadas.left_of(player, granadas.picked(player)) <= 0:
		_loot.notice.emit("NO TENÉS GRANADAS: BUSCÁ UN COFRE", DIM)


## Qué se puede hacer con lo que hay al lado.
func _draw_offer(player: Player) -> void:
	var goal: Node2D = _loot.goal_at(player)
	var thing: Node2D = _loot.pick_at(player)
	if thing != null:
		# Con un cofre al lado van los dos carteles, uno arriba del otro.
		_draw_hint(thing, _pick_text(player, _loot.weapon_in(thing)), DONE, 38.0 if goal != null else 0.0)
	if goal != null:
		var what := "UNA INYECCIÓN" if goal is Maquina else "ABRIR"
		_draw_hint(goal, "MANTENÉ %s PARA %s" % [Controls.hint("interact")["name"], what], FILL)
		return

	var machine: Node2D = _loot.machine_at(player.position)
	if machine != null and not player.can_carry(Curas.SYRINGE):
		_draw_hint(machine, "YA LLEVÁS %d INYECCIONES" % Curas.MAX_SYRINGES, DIM)


func _pick_text(player: Player, weapon: int) -> String:
	var key: String = Controls.hint("interact")["name"]
	var new_name: String = _loot._weapon_name(weapon)
	if player.has_room(weapon):
		return "TOCÁ %s: LLEVAR %s" % [key, new_name]

	var old: int = player.Bolso.at(player.carried, player.swap_place())
	return "TOCÁ %s: CAMBIAR %s POR %s" % [key, _loot._weapon_name(old), new_name]


## El cartel de la cápsula. Se usa también en la sala, a diferencia de un cofre.
func _draw_capsule(player: Player, level: Node) -> bool:
	var index := player.capsule_here()
	var all: Array[Node2D] = level.capsules()
	if index < 0 or index >= all.size() or player.capsule_wait > 0:
		return false

	_draw_hint(all[index], "TOCÁ %s PARA TELETRANSPORTARTE" % Controls.hint("interact")["name"], DONE)
	return true


func _to_screen(at: Vector2, lift: float) -> Vector2:
	return get_viewport().get_canvas_transform() * (at - Vector2(0, lift))


func _draw_ring(center: Vector2, progress: float, color: Color) -> void:
	var part := clampf(progress, 0.0, 1.0)
	draw_circle(center, RING_RADIUS + RING_WIDTH, TRACK)
	draw_arc(center, RING_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.14), RING_WIDTH, true)
	if part > 0.0:
		draw_arc(
			center, RING_RADIUS, -PI * 0.5, -PI * 0.5 + TAU * part, 48,
			color.lerp(DONE, smoothstep(0.85, 1.0, part)), RING_WIDTH, true
		)
	_text(BOLD, center + Vector2(0, 5), "%d" % floori(part * 100.0), 10, Color.WHITE)


func _draw_hint(goal: Node2D, text: String, color: Color, rise: float = 0.0) -> void:
	# Contra los bordes del mapa la cámara se frena y el cartel se saldría de la pantalla.
	var half := FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x * 0.5 + 12.0
	var at := _to_screen(goal.global_position, goal.LIFT) + Vector2(0, 14.0 - rise)
	at.x = clampf(at.x, half, maxf(half, size.x - half))
	_text(FONT, at, text, 20, color)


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
