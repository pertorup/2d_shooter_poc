extends SceneTree
## Verificación de impactos contra el escenario. Se corre con:
##   godot --headless --script res://scripts/check_bullets.gd
##
## Arma un mundo mínimo con una plataforma del espesor real (24 px) y comprueba
## que una bala no la atraviese, incluida la que nace adentro — que es el caso
## que se colaba: disparando hacia abajo parado encima, el caño de 34 px pone el
## origen 10 px por debajo de la superficie.

const Parts := preload("res://scripts/body_parts.gd")

## Las mismas de scenes/levels/arena_01.tscn.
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
	# Los caños del catálogo, del más corto al más largo. El del lanzacohetes son
	# 46 px, casi el doble del espesor de la plataforma: cuanto más largo el caño,
	# más adentro nace la bala disparando hacia abajo parado encima.
	for barrel in [34.0, 38.0, 40.0, 42.0, 46.0]:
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

	_check_penetration()

	print("")
	if _failures == 0:
		print("OK: las balas no atraviesan el escenario")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


## Cuánto se mete la bala en la plataforma, contando el dibujo y no solo la
## posición.
##
## Hay dos formas de meterse y las dos importaban:
##
## 1. **La simulación.** El impacto lo resolvía solo el servidor, así que la bala
##    del cliente seguía volando hasta que llegaba el RPC de despawn: un RTT.
##    A 50 ms y 900 px/s son 45 px adentro de la pared.
## 2. **El dibujo.** El rectángulo estaba centrado en la posición, así que 8 px
##    de sprite quedaban siempre por delante del punto de impacto.
##
## Acá se simula la bala tick a tick como lo hace bullet.gd, resolviendo en cada
## peer, y se mide dónde termina el borde delantero del dibujo.
func _check_penetration() -> void:
	print("Penetración (simulando tick a tick, resolviendo en el peer):")

	var superficie := -PLATFORM_SIZE.y * 0.5
	var center := superficie - Parts.BODY_SIZE.y * 0.5

	# Las de la pistola y el rifle: la más lenta y la más rápida del catálogo.
	var velocidades: Array[float] = [900.0, 1500.0]
	for velocidad in velocidades:
		# Igual que weapon.gd: el origen del caño se recorta contra el escenario.
		var origen := Vector2(0.0, center)
		var punta := origen + Vector2(0.0, 34.0)
		var recorte := _cast(origen, punta)
		var pos: Vector2 = ((recorte["position"] as Vector2) - Vector2(0.0, 0.5)) if not recorte.is_empty() else punta

		# Y ahora los ticks, hasta que choque.
		var paso := velocidad / 60.0
		var ticks := 0
		while ticks < 20:
			var hasta := pos + Vector2(0.0, paso)
			var choque := _cast(pos, hasta)
			if not choque.is_empty():
				pos = choque["position"]
				break
			pos = hasta
			ticks += 1

		# El dibujo va de -16 a 0 sobre el eje de avance, o sea que su borde
		# delantero cae justo en la posición. Centrado, sobresaldría 8 px.
		var borde := pos.y
		var dentro := borde - superficie

		print("  a %.0f px/s -> impacto en y=%.1f, borde del dibujo %.1f px %s la superficie" % [
			velocidad, pos.y, absf(dentro), "adentro de" if dentro > 0.0 else "antes de"
		])
		_check(dentro <= 0.5, "a %.0f px/s el dibujo no cruza la superficie" % velocidad)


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
