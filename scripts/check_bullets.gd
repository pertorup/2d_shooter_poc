extends SceneTree
## Verificación de impactos contra el escenario. Se corre con:
##   godot --headless --script res://scripts/check_bullets.gd
##
## Arma un mundo mínimo con una plataforma del espesor real (24 px) y comprueba
## que una bala no la atraviese, incluida la que nace adentro — que es el caso
## que se colaba: disparando hacia abajo parado encima, el caño de 34 px pone el
## origen 10 px por debajo de la superficie.

const Parts := preload("res://scripts/body_parts.gd")

## Las mismas de scenes/main.tscn.
const PLATFORM_SIZE := Vector2(240, 24)
const WORLD_LAYER: int = 1

var _failures: int = 0
var _world: Node2D


func _initialize() -> void:
	var world := Node2D.new()
	root.add_child(world)
	_world = world

	var body := StaticBody2D.new()
	body.collision_layer = WORLD_LAYER
	body.position = Vector2.ZERO
	world.add_child(body)

	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = PLATFORM_SIZE
	shape.shape = rect
	body.add_child(shape)


func _process(_delta: float) -> bool:
	print("Plataforma de %s centrada en el origen (de y=%.0f a y=%.0f)" % [
		PLATFORM_SIZE, -PLATFORM_SIZE.y * 0.5, PLATFORM_SIZE.y * 0.5
	])

	# Desde arriba, hacia abajo: el caso normal, que siempre anduvo.
	_check_blocks(Vector2(0, -100), Vector2(0, 100), "una bala de arriba hacia abajo pega en la plataforma")

	# El caso del bug. El jugador está parado encima: sus pies en el borde de
	# arriba, su centro 24 px más alto. El caño lo pone adentro.
	var feet := -PLATFORM_SIZE.y * 0.5
	var center := feet - Parts.BODY_SIZE.y * 0.5
	for barrel in [34.0, 38.0, 42.0]:
		var origin := Vector2(0.0, center + barrel)
		var dentro := origin.y > feet and origin.y < PLATFORM_SIZE.y * 0.5
		print("  caño de %.0f px -> origen en y=%.1f  %s" % [
			barrel, origin.y, "(adentro de la plataforma)" if dentro else "(la atraviesa entera)"
		])
		_check_blocks(origin, origin + Vector2(0, 200), "un caño de %.0f px disparando hacia abajo no atraviesa" % barrel)

	# Que no se haya roto el caso contrario: al aire libre la bala tiene que
	# viajar. Si hit_from_inside rompiera esto, no habría más disparos.
	var libre := _cast(Vector2(0, -400), Vector2(0, -200))
	_check(libre.is_empty(), "en el aire la bala no choca contra nada")

	# Y que un tiro horizontal por arriba de la plataforma siga pasando limpio.
	var encima := _cast(Vector2(-300, -30), Vector2(300, -30))
	_check(encima.is_empty(), "un tiro horizontal por encima de la plataforma pasa limpio")

	print("")
	if _failures == 0:
		print("OK: las balas no atraviesan el escenario")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


func _cast(from: Vector2, to: Vector2) -> Dictionary:
	# El espacio de física se pide en el frame y no en _initialize: antes de la
	# primera iteración todavía no existe y devuelve null.
	var space := _world.get_world_2d().direct_space_state
	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.collision_mask = WORLD_LAYER
	# Lo mismo que hace bullet.gd. Sin esta línea fallan los tres casos de caño.
	query.hit_from_inside = true

	return space.intersect_ray(query)


func _check_blocks(from: Vector2, to: Vector2, description: String) -> void:
	_check(not _cast(from, to).is_empty(), description)


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
