extends SceneTree
## Dibuja el rig en varias poses y guarda un PNG. Se corre con:
##   godot --script res://scripts/preview_rig.gd
## (sin --headless: hace falta renderizar de verdad)
##
## check_rig.gd verifica los números; esto muestra el resultado. Hacen falta los
## dos: el z_index que dejaba el brazo de atrás detrás del escenario pasaba
## todas las cuentas y solo se vio mirando la imagen, porque probando el
## personaje solo contra el vacío no había nada atrás que lo tapara.
##
## Cuando lleguen los sprites este archivo sigue sirviendo igual: es la forma
## barata de ver una skin nueva sin levantar una partida.

const RIG_SCENE := preload("res://scenes/player_rig.tscn")
const Weapons := preload("res://scripts/weapons.gd")

const POSES: Array = [
	{"label": "der", "aim": Vector2(1, 0), "crouch": false},
	{"label": "der arriba", "aim": Vector2(0.6, -0.8), "crouch": false},
	{"label": "izq", "aim": Vector2(-1, 0), "crouch": false},
	{"label": "izq abajo", "aim": Vector2(-0.6, 0.8), "crouch": false},
	{"label": "agachado", "aim": Vector2(1, 0), "crouch": true},
]

const ZOOM: float = 4.0
const CELL: int = 220
const FLOOR_Y: int = 230
const OUTPUT := "user://rig_preview.png"

var _vp: SubViewport
var _rigs: Array[PlayerRig] = []
var _frames: int = 0


func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(CELL * POSES.size(), FLOOR_Y + 50)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)

	# Un fondo, y no el vacío, a propósito: es lo único que delata una parte que
	# quedó en z negativo.
	var bg := ColorRect.new()
	bg.size = _vp.size
	bg.color = Color(0.09, 0.10, 0.13)
	_vp.add_child(bg)

	for i in POSES.size():
		var line := ColorRect.new()
		line.position = Vector2(CELL * i + 10, FLOOR_Y)
		line.size = Vector2(CELL - 20, 1)
		line.color = Color(1, 1, 1, 0.25)
		_vp.add_child(line)

		var holder := Node2D.new()
		# El origen del personaje está en su centro y el cuerpo mide 48, así que
		# la planta de los pies cae media altura más abajo.
		holder.position = Vector2(CELL * (i + 0.5), FLOOR_Y - 24.0 * ZOOM)
		holder.scale = Vector2(ZOOM, ZOOM)
		_vp.add_child(holder)

		var rig: PlayerRig = RIG_SCENE.instantiate()
		holder.add_child(rig)
		_rigs.append(rig)

		var label := Label.new()
		label.position = Vector2(CELL * i + 8, FLOOR_Y + 10)
		label.text = POSES[i]["label"]
		_vp.add_child(label)


func _process(_delta: float) -> bool:
	_frames += 1

	# Las poses se aplican recién en el primer frame. Durante _initialize el
	# árbol todavía no corrió, así que los _ready() de los rigs no pasaron y
	# pedirles una pose no hace absolutamente nada — sin error, sin aviso.
	if _frames == 1:
		for i in _rigs.size():
			var rig := _rigs[i]
			rig.set_player_color(Color(0.35, 0.62, 0.95))
			rig.set_weapon(Weapons.DEFAULTS[1])
			rig.set_aim(POSES[i]["aim"])
			rig.set_crouched(POSES[i]["crouch"])
		return false

	# Un par de frames más para que el SubViewport tenga la textura al día.
	if _frames < 4:
		return false

	_vp.get_texture().get_image().save_png(OUTPUT)
	print("guardado en ", ProjectSettings.globalize_path(OUTPUT))
	quit()
	return true
