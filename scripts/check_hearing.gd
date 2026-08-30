extends SceneTree
## Verificación de qué se escucha a través de qué. Se corre con:
##   godot --headless --script res://scripts/check_hearing.gd
##
## `check_audio.gd` mide los archivos: que cada sonido tenga energía y cuerpo. Esto
## mide lo otro, que es de juego y no de assets: **que la forma del mapa cambie lo
## que se oye.** Un disparo detrás de una pared tiene que llegar tapado y uno en el
## mismo pasillo limpio, porque la diferencia entre las dos cosas es lo que dice
## dónde está el otro sin verlo.
##
## No se puede escuchar en una prueba, así que se mide lo único que sí es objetivo:
## cuántos decibeles le saca el escenario a un sonido según dónde esté. Si esto da
## cero con una pared en el medio, la mecánica no existe por más que suene bien.

const Audio := preload("res://scripts/weapon_audio.gd")
const BLOCK: PackedScene = preload("res://scenes/pieces/block.tscn")

## Dónde escucha el oyente y dónde ocurre el sonido, con la pared justo en el medio.
const EAR := Vector2(0, 0)
const SOURCE := Vector2(600, 0)
const WALL := Vector2(300, 0)

## Una pared alta y angosta: tapa los tres rayos sin importar cómo se separen.
const WALL_SIZE := Vector2(40, 600)

## Y una columna finita: tapa el rayo del centro y deja pasar los de los costados,
## que es el caso de asomarse por una esquina.
const PILLAR_SIZE := Vector2(40, 6)

var _failures: int = 0
var _world: Node2D
var _camera: Camera2D
var _phase: int = 0


func _initialize() -> void:
	_world = Node2D.new()
	root.add_child(_world)

	# El oyente es la cámara encendida, igual que en el juego: es por definición lo
	# que el jugador está mirando, y un servidor dedicado no tiene ninguna.
	#
	# Se crea acá pero se enciende recién en el primer cuadro: `make_current` exige
	# estar adentro del árbol y durante `_initialize` todavía no lo está del todo.
	_camera = Camera2D.new()
	_camera.position = EAR
	_world.add_child(_camera)


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_camera.make_current()
			_check_open()
			_phase = 1

		1:
			# Un cuadro de física de por medio: sin él la pared recién agregada
			# todavía no está en el espacio y los rayos pasan de largo, que se lee
			# igual que "no tapa".
			_check_wall()
			_phase = 2

		2:
			_check_partial()
			_phase = 3

		3:
			_check_no_listener()
			_phase = 4

		4:
			print("")
			if _failures == 0:
				print("OK: el escenario tapa el sonido como corresponde")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


## Sin nada en el medio no hay nada que tapar.
func _check_open() -> void:
	print("Campo abierto:")

	_check(is_equal_approx(Audio.occlusion(_world, SOURCE), 0.0),
		"sin geometría en el medio la oclusión es cero")
	_check(is_equal_approx(Audio.muffle_db(_world, SOURCE), 0.0),
		"y el sonido no pierde un solo dB")

	# A la misma altura la penalización vertical tampoco entra: si entrara acá, no
	# se podría distinguir cuál de las dos está midiendo qué.
	_check(is_equal_approx(Audio.vertical_db(_world, SOURCE), 0.0),
		"a la misma altura la penalización vertical tampoco")

	_add_wall(WALL_SIZE)


## Con una pared entera en el medio, tapado del todo.
func _check_wall() -> void:
	print("Con una pared en el medio:")

	var blocked := Audio.occlusion(_world, SOURCE)
	_check(is_equal_approx(blocked, 1.0),
		"los tres rayos dan contra la pared (oclusión %.2f)" % blocked)

	var db := Audio.muffle_db(_world, SOURCE)
	_check(is_equal_approx(db, -Audio.OCCLUSION_MAX_DB),
		"el sonido pierde los %.0f dB completos (perdió %.1f)" % [Audio.OCCLUSION_MAX_DB, db])

	# El sonido de este lado de la pared no se toca: la oclusión mide lo que hay en
	# el camino, no la distancia, y eso ya lo hace AudioStreamPlayer2D.
	_check(is_equal_approx(Audio.occlusion(_world, Vector2(150, 0)), 0.0),
		"y un sonido de este lado de la pared llega limpio")

	_clear_geometry()
	_add_wall(PILLAR_SIZE)


## Asomarse por una esquina no es una llave de luz.
func _check_partial() -> void:
	print("Asomándose por una esquina:")

	var blocked := Audio.occlusion(_world, SOURCE)
	_check(blocked > 0.0 and blocked < 1.0,
		"una columna finita tapa algunos rayos y no todos (oclusión %.2f)" % blocked)

	var db := Audio.muffle_db(_world, SOURCE)
	_check(db < 0.0 and db > -Audio.OCCLUSION_MAX_DB,
		"así que el sonido se apaga en parte y no de golpe (%.1f dB)" % db)


## Sin cámara no hay quien escuche, y eso no puede romper nada.
##
## Es el caso del servidor dedicado: resuelve impactos y pasos igual que un cliente
## porque es la misma simulación, y no tiene una sola cámara encendida.
func _check_no_listener() -> void:
	print("Sin oyente (servidor dedicado):")

	# Se saca del árbol y no solo se apaga: es lo más parecido a un proceso que
	# nunca tuvo una.
	_world.remove_child(_camera)
	_camera.queue_free()

	_check(is_equal_approx(Audio.occlusion(_world, SOURCE), 0.0),
		"sin cámara la oclusión es cero y no consulta la física")
	_check(is_equal_approx(Audio.muffle_db(_world, SOURCE), 0.0),
		"y no se apaga nada")


func _add_wall(size: Vector2) -> void:
	var block := BLOCK.instantiate()
	block.size = size
	block.position = WALL
	_world.add_child(block)


func _clear_geometry() -> void:
	for child in _world.get_children():
		if child is StaticBody2D:
			_world.remove_child(child)
			child.queue_free()


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
	else:
		printerr("  [FALLA] %s" % description)
		_failures += 1
