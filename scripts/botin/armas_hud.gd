extends Control
## Las armas que se llevan: un casillero por tecla, con el dibujo y las balas que quedan.
##
## Un lugar vacío se dibuja igual: es lo que dice que se puede levantar algo sin soltar nada.

const Kit := preload("res://scripts/arte/kit.gd")
const Bolso := preload("res://scripts/botin/bolso.gd")
const WeaponState := preload("res://scripts/weapon_state.gd")
const FONT := preload("res://resources/fuentes/refineria.ttf")
const BOLD := preload("res://resources/fuentes/refineria_gruesa.ttf")

const TRACK := Color(0.10, 0.11, 0.14, 0.72)
const HELD := Color("#ffd166")
const EMPTY := Color("#ff7b6b")
const GAP: float = 6.0

## Más de estos casilleros —solo pasa con "--arsenal"— y se achican.
const WIDTH: float = 124.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(Presentation.enabled())


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	var player := get_tree().current_scene.get_node_or_null(
		"Players/%d" % multiplayer.get_unique_id()
	) as Player
	if player == null or player.is_queued_for_deletion():
		return

	var all: Array[int] = [Weapons.sidearm()]
	var places := int(Tuning.weapon_slots)
	for weapon in Bolso.weapons(player.carried):
		places = maxi(places, Bolso.find(player.carried, weapon) + 1)
	for place in places:
		all.append(Bolso.at(player.carried, place))

	var width := minf(WIDTH, (size.x + GAP) / all.size() - GAP)
	var left := size.x - (width + GAP) * all.size() + GAP
	for i in all.size():
		_place(Rect2(left + (width + GAP) * i, 0, width, size.y), i + 1, all[i], player)


func _place(box: Rect2, key: int, weapon: int, player: Player) -> void:
	var held := weapon >= 0 and weapon == player.weapon_index
	draw_rect(box, TRACK)
	if held:
		draw_rect(box, Color(HELD, 0.14))
	draw_rect(box, HELD if held else Color(0, 0, 0, 0.55), false, 1.0)
	draw_string(
		BOLD, box.position + Vector2(6, 15), str(key), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
		HELD if held else Color(1, 1, 1, 0.8 if weapon >= 0 else 0.28)
	)
	if weapon < 0:
		return

	var def := Weapons.get_def(weapon)
	var fade := 1.0 if held else 0.7
	var art := Kit.piece("w_" + String(def["id"]))
	if art != null:
		var room := Vector2(box.size.x - 24.0, box.size.y - 16.0)
		var grown := art.get_size() * minf(1.0, minf(room.x / art.get_width(), room.y / art.get_height()))
		var center := box.position + Vector2(18.0 + room.x * 0.5, room.y * 0.5 + 2.0)
		draw_texture_rect(art, Rect2((center - grown * 0.5).round(), grown), false, Color(1, 1, 1, fade))

	var state := player.weapon.state
	var text := "∞"
	var color := Color(1, 1, 1, fade)
	if WeaponState.uses_ammo(def):
		var spare := state.reserves[weapon]
		text = "%d / %s" % [state.magazines[weapon], "∞" if spare < 0 else str(spare)]
		if state.magazines[weapon] <= 0 and spare == 0:
			color = EMPTY
	draw_string(
		FONT, box.position + Vector2(0, box.size.y - 5.0), text,
		HORIZONTAL_ALIGNMENT_RIGHT, box.size.x - 6.0, 13, color
	)
