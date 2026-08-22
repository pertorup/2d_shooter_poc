extends SceneTree
## Dibuja el rig en varias poses y guarda un PNG. Se corre con:
##   godot --script res://scripts/preview_rig.gd
## (sin --headless: hace falta renderizar de verdad)
##
## check_rig.gd y check_locomotion.gd verifican los números; esto muestra el
## resultado. Hacen falta los dos, y hay un ejemplo de cada lado: el z_index que
## dejaba el brazo de atrás detrás del escenario pasaba todas las cuentas y solo se
## vio mirando la imagen; el hundimiento del cuerpo que estaba en contrafase con el
## paso se veía "raro pero pasable" y lo delató una cuenta de alcance.
##
## [b]La tira de carrera es el motivo por el que esto existe ahora.[/b] Un ciclo de
## paso no se puede juzgar en movimiento —a cuatro pasos por segundo el ojo no
## distingue una pose mala de una buena— pero sí cuadro por cuadro, uno al lado del
## otro, que es como se dibuja un run cycle desde siempre.
##
## Cuando lleguen los sprites este archivo sigue sirviendo igual: es la forma
## barata de ver una skin nueva sin levantar una partida.

const RIG_SCENE := preload("res://scenes/player_rig.tscn")
const Weapons := preload("res://scripts/weapons.gd")

## Velocidad a la que se dibuja la tira de carrera: la máxima del juego.
const TOP_SPEED: float = 420.0

## Cada celda es una pose. `phase` solo significa algo con `run`; `air` es la
## velocidad vertical, negativa hacia arriba.
const POSES: Array = [
	{"label": "der", "aim": Vector2(1, 0)},
	{"label": "der arriba", "aim": Vector2(0.6, -0.8)},
	{"label": "izq", "aim": Vector2(-1, 0)},
	{"label": "izq abajo", "aim": Vector2(-0.6, 0.8)},
	{"label": "agachado", "aim": Vector2(1, 0), "crouch": true},

	{"label": "corre 0/6", "aim": Vector2(1, 0), "run": true, "phase": 0.0},
	{"label": "corre 1/6", "aim": Vector2(1, 0), "run": true, "phase": 1.0 / 6.0},
	{"label": "corre 2/6", "aim": Vector2(1, 0), "run": true, "phase": 2.0 / 6.0},
	{"label": "corre 3/6", "aim": Vector2(1, 0), "run": true, "phase": 3.0 / 6.0},
	{"label": "corre 4/6", "aim": Vector2(1, 0), "run": true, "phase": 4.0 / 6.0},

	{"label": "corre 5/6", "aim": Vector2(1, 0), "run": true, "phase": 5.0 / 6.0},
	{"label": "corre apunta", "aim": Vector2(0.5, -0.86), "run": true, "phase": 0.25},
	{"label": "sube", "aim": Vector2(1, 0), "air": -700.0},
	{"label": "vertice", "aim": Vector2(1, 0), "air": 0.0},
	{"label": "cae", "aim": Vector2(1, 0), "air": 650.0},
]

const COLUMNS: int = 5

const ZOOM: float = 4.0
const CELL: int = 220
const ROW: int = 260
const FLOOR_Y: int = 210
const OUTPUT := "user://rig_preview.png"

var _vp: SubViewport
var _rigs: Array[PlayerRig] = []
var _frames: int = 0


func _initialize() -> void:
	var rows: int = ceili(float(POSES.size()) / float(COLUMNS))

	_vp = SubViewport.new()
	_vp.size = Vector2i(CELL * COLUMNS, ROW * rows)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)

	# Un fondo, y no el vacío, a propósito: es lo único que delata una parte que
	# quedó en z negativo.
	var bg := ColorRect.new()
	bg.size = _vp.size
	bg.color = Color(0.09, 0.10, 0.13)
	_vp.add_child(bg)

	for i in POSES.size():
		var column: int = i % COLUMNS
		var row: int = i / COLUMNS
		var origin := Vector2(CELL * column, ROW * row)

		# La línea del piso es la referencia de todo: un pie que no la toca o que la
		# atraviesa se ve al instante, y es justo el defecto que una IK mal resuelta
		# produce.
		var line := ColorRect.new()
		line.position = origin + Vector2(10, FLOOR_Y)
		line.size = Vector2(CELL - 20, 1)
		line.color = Color(1, 1, 1, 0.25)
		_vp.add_child(line)

		var holder := Node2D.new()
		# El origen del personaje está en su centro y el cuerpo mide 48, así que la
		# planta de los pies cae media altura más abajo.
		holder.position = origin + Vector2(CELL * 0.5, FLOOR_Y - 24.0 * ZOOM)
		holder.scale = Vector2(ZOOM, ZOOM)
		_vp.add_child(holder)

		var rig: PlayerRig = RIG_SCENE.instantiate()
		holder.add_child(rig)
		_rigs.append(rig)

		var label := Label.new()
		label.position = origin + Vector2(8, FLOOR_Y + 10)
		label.text = POSES[i]["label"]
		_vp.add_child(label)


func _process(_delta: float) -> bool:
	_frames += 1

	# Las poses se aplican recién en el primer frame. Durante _initialize el árbol
	# todavía no corrió, así que los _ready() de los rigs no pasaron y pedirles una
	# pose no hace absolutamente nada — sin error, sin aviso.
	if _frames == 1:
		for i in _rigs.size():
			_apply(_rigs[i], POSES[i])
		return false

	# Un par de frames más para que el SubViewport tenga la textura al día.
	if _frames < 4:
		return false

	_vp.get_texture().get_image().save_png(OUTPUT)
	print("guardado en ", ProjectSettings.globalize_path(OUTPUT))
	quit()
	return true


func _apply(rig: PlayerRig, pose: Dictionary) -> void:
	rig.set_player_color(Color(0.35, 0.62, 0.95))
	rig.set_weapon(Weapons.DEFAULTS[1])
	rig.set_aim(pose["aim"])
	rig.set_crouched(pose.get("crouch", false))

	if pose.get("run", false):
		# El ciclo se clava antes de dar la velocidad: si avanzara solo, la tira
		# saldría con las fases corridas y dejaría de ser comparable entre corridas.
		rig.freeze_gait(pose["phase"])
		rig.set_locomotion(Vector2(TOP_SPEED, 0.0), true, TOP_SPEED)
		return

	if pose.has("air"):
		rig.freeze_gait(0.0)
		rig.set_locomotion(Vector2(TOP_SPEED * 0.6, pose["air"]), false, TOP_SPEED)
		return

	rig.freeze_gait(0.0)
	rig.set_locomotion(Vector2.ZERO, true, TOP_SPEED)
