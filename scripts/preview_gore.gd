extends SceneTree
## Fotografía cada muerte del modo gore en la partida de verdad. Se corre con:
##   godot --script res://scripts/preview_gore.gd -- --peaceful --windowed
## (sin --headless: hace falta renderizar de verdad)
##
## Mata a un bot de cada forma y guarda una tira por muerte: los cuerpos los mueve la
## física, así que lo que hay que mirar es cómo caen y no solo cómo quedan. La primera
## fila es un personaje herido, todavía en pie.

const OUTPUT := "user://gore_preview.png"
const MOMENTS: Array[float] = [0.06, 0.25, 0.6, 1.4, 3.4]
const CELL := Vector2i(384, 260)
const ZOOM: float = 2.4

## Tipo, golpe y dirección. Los tipos son los de muerte.gd, en orden; -1 es una herida.
const SHOTS: Array = [
	[-1, Vector2(-7, -2), Vector2(1, 0.1)],
	[0, Vector2(-7, -4), Vector2(1, 0.1)],
	[1, Vector2(-7, 0), Vector2(1, -0.1)],
	[2, Vector2(-7, -18), Vector2(1, 0.05)],
	[3, Vector2.ZERO, Vector2(0.7, -0.7)],
]

var _game: Node
var _camera: Camera2D
var _sheet: Image
var _started: bool = false


func _initialize() -> void:
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	if not _started:
		_started = true
		_run()
	return false


func _run() -> void:
	load("res://scripts/gore/gore.gd")._enabled = 1
	_game._port = 9231
	_game.host()
	_game.match_flow.start_now()
	var players := _game.get_node("Players")
	while not _game.match_flow.is_live() or players.get_child_count() < SHOTS.size():
		await process_frame

	root.get_node("Tuning").respawn_seconds = 5.0
	_game.get_node("Vision").set_process(false)
	_game.get_node("UI").visible = false
	_camera = Camera2D.new()
	_camera.zoom = Vector2.ONE * ZOOM
	_game.add_child(_camera)
	_sheet = Image.create_empty(CELL.x * MOMENTS.size(), CELL.y * SHOTS.size(), false, Image.FORMAT_RGB8)
	await create_timer(1.5).timeout

	var bots := players.get_children().filter(func(p: Node) -> bool: return p.name.to_int() < 0)
	for row in SHOTS.size():
		await _shoot(bots[row % bots.size()], row)

	_sheet.save_png(OUTPUT)
	print("guardado en ", ProjectSettings.globalize_path(OUTPUT))
	quit()


func _shoot(victim: Node, row: int) -> void:
	victim.set_seen(1.0)
	for other in _game.get_node("Players").get_children():
		other.get_node("Visuals").visible = other == victim
	_camera.global_position = victim.global_position + Vector2(20, -10)
	_camera.make_current()
	await process_frame

	var kind: int = SHOTS[row][0]
	var wound := {"kind": kind, "offset": SHOTS[row][1], "direction": (SHOTS[row][2] as Vector2).normalized()}
	if kind == -1:
		for i in 3:
			wound["offset"] = Vector2(-7, -14 + i * 11)
			victim.take_damage(16, null, false, wound)
	else:
		victim.take_damage(100000, null, kind == 2, wound)

	var elapsed := 0.0
	for column in MOMENTS.size():
		await create_timer(MOMENTS[column] - elapsed).timeout
		elapsed = MOMENTS[column]
		var body: Node2D = _game.get_node("Gore").body_of(victim.name.to_int())
		_camera.global_position = (body.torso_at() if body != null else victim.drawn_position()) + Vector2(10, -20)
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		image.convert(Image.FORMAT_RGB8)
		var from := (image.get_size() - CELL * 2) / 2
		var cut := image.get_region(Rect2i(from, CELL * 2))
		cut.resize(CELL.x, CELL.y, Image.INTERPOLATE_LANCZOS)
		_sheet.blit_rect(cut, Rect2i(Vector2i.ZERO, CELL), Vector2i(CELL.x * column, CELL.y * row))
