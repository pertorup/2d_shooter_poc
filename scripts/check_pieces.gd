extends SceneTree
## Verificación de las piezas del escenario. Se corre con:
##   godot --headless --script res://scripts/check_pieces.gd
##
## La pieza es el primer nodo del mapa que **genera** lo que el juego usa —la
## colisión, el oclusor de luz, la metadata del material— en vez de tenerlo
## escrito en el archivo. Eso es lo que hace que diseñar sea barato y también lo
## que hace que un error no se vea: en el editor un bloque mal generado se dibuja
## igual que uno bien, porque el dibujo sale de la misma propiedad que salió bien.
##
## Lo que más importa acá es que la sombra y la colisión midan lo mismo. Si se
## separan, el mapa miente: te escondés detrás de una sombra que no es la pieza, o
## chocás con algo que no proyecta nada.

const BLOCK: PackedScene = preload("res://scenes/pieces/block.tscn")

## Medidas de prueba, distintas entre sí para que un eje cambiado por otro se note.
const SIZE := Vector2(240, 24)
const RESIZED := Vector2(310, 40)

var _failures: int = 0
var _world: Node2D
var _phase: int = 0
var _mover: CharacterBody2D


func _initialize() -> void:
	_world = Node2D.new()
	root.add_child(_world)


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_check_generated()
			_check_material()
			_prepare_one_way()
			_phase = 1

		1:
			# Un cuadro de física de por medio: sin él las formas recién agregadas
			# todavía no están en el espacio y cualquier consulta da vacío, que se
			# lee igual que "atraviesa".
			_check_one_way()
			_phase = 2

		2:
			print("")
			if _failures == 0:
				print("OK: las piezas generan colisión, oclusor y material como corresponde")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


## Lo que la pieza arma sola a partir de `size`.
func _check_generated() -> void:
	print("Lo generado a partir de size:")

	var block := BLOCK.instantiate()
	block.size = SIZE
	_world.add_child(block)

	var collision: CollisionShape2D = block.get_node_or_null("Collision")
	var occluder: LightOccluder2D = block.get_node_or_null("Occluder")

	_check(collision != null, "el bloque generó su forma de colisión")
	_check(occluder != null, "y su oclusor de luz")
	if collision == null or occluder == null:
		return

	var shape := collision.shape as RectangleShape2D
	_check(shape != null and shape.size == SIZE,
		"la colisión mide lo pedido (%s)" % (shape.size if shape != null else "sin forma"))

	_check_shadow_matches(occluder, shape, "recién creado")

	# Nada de esto puede terminar guardado en el archivo del nivel: un hijo con
	# owner se serializa, y el mapa volvería a tener las medidas escritas dos veces.
	_check(collision.owner == null and occluder.owner == null,
		"lo generado no tiene owner, así que no se guarda en el archivo del nivel")

	# Redimensionar después: es lo que pasa al arrastrar la pieza en el editor, y
	# es donde una de las dos formas se puede quedar con la medida vieja.
	block.size = RESIZED
	_check(shape.size == RESIZED, "al cambiar size la colisión lo sigue")
	_check_shadow_matches(occluder, shape, "después de redimensionar")

	block.casts_shadow = false
	_check(not occluder.visible, "casts_shadow apagado deja de tapar la luz")

	# Parado y no chato: es una pared, la luz le llega de costado y las dos caras
	# verticales están expuestas. Correr el oclusor sería elegir una.
	block.size = Vector2(16, 1200)
	_check(occluder.position == Vector2.ZERO,
		"un bloque parado proyecta su silueta entera, sin correr")

	block.queue_free()


## El oclusor tiene que ser la misma forma que la colisión, apoyado sobre su base.
##
## Son dos reglas y las dos importan. **La forma**, porque una sombra que no es la
## pieza es un escondite que no existe. **Y que esté apoyada abajo**, porque un
## oclusor encima del dibujo mete al bloque adentro de su propia sombra: medido,
## eso hundía el contraste de una plataforma contra el fondo de 18x a 4x y borraba
## la diferencia entre materiales. Ver `Block._occluder_offset`.
func _check_shadow_matches(occluder: LightOccluder2D, shape: RectangleShape2D, when: String) -> void:
	var polygon: PackedVector2Array = occluder.occluder.polygon
	if polygon.size() != 4:
		_check(false, "el oclusor es un rectángulo (%s): tiene %d puntos" % [when, polygon.size()])
		return

	var box := Rect2(polygon[0], Vector2.ZERO)
	for point in polygon:
		box = box.expand(point)

	var expected := Rect2(-shape.size * 0.5, shape.size)
	_check(box == expected,
		"la sombra tiene la forma de la colisión (%s): %s contra %s" % [when, box, expected])

	# El bloque de prueba es más ancho que alto, o sea un piso: la sombra tiene que
	# empezar donde termina el bloque, no encima de él.
	var top := occluder.position.y + box.position.y
	_check(is_equal_approx(top, shape.size.y * 0.5),
		"y arranca en la base del bloque (%s): y=%.0f, base en y=%.0f"
		% [when, top, shape.size.y * 0.5])


## El material se elige por propiedad y el juego lo lee por metadata.
func _check_material() -> void:
	print("Material:")

	var block := BLOCK.instantiate()
	block.surface = "goma"
	_world.add_child(block)

	_check(Surface.of(block) == &"goma", "la propiedad surface llega a la metadata que lee el juego")

	var plain := Surface.tinted(Color.WHITE, &"goma")
	_check(plain != Color.WHITE, "y tiñe el dibujo, así que se reconoce antes de pisarlo")

	block.surface = "concreto"
	_check(Surface.of(block) == &"concreto", "cambiarla después también llega")

	# Un material inventado no puede tumbar nada: el escenario entero funciona sin
	# que nadie tipifique una sola pieza.
	block.set_meta(Surface.META, "vidrio")
	_check(Surface.of(block) == Surface.DEFAULT, "un material desconocido cae en concreto")
	_check(Surface.tinted(Color.WHITE, &"vidrio") == Color.WHITE, "y no lo tiñe")

	block.queue_free()


## Una plataforma atravesable y un cuerpo para empujarla desde los dos lados.
func _prepare_one_way() -> void:
	var block := BLOCK.instantiate()
	block.size = SIZE
	block.one_way = true
	block.position = Vector2.ZERO
	_world.add_child(block)

	_mover = CharacterBody2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(32, 48)
	var collision := CollisionShape2D.new()
	collision.shape = shape
	_mover.add_child(collision)
	_world.add_child(_mover)


## Se atraviesa subiendo y frena bajando. Es la única parte que no se puede
## comprobar leyendo propiedades: quien decide es el servidor de física.
func _check_one_way() -> void:
	print("Plataforma atravesable:")

	# Debajo, subiendo: tiene que pasar de largo.
	_mover.position = Vector2(0, 80)
	_mover.force_update_transform()
	var going_up := _mover.move_and_collide(Vector2(0, -70))
	_check(going_up == null, "desde abajo se atraviesa")

	# Encima, cayendo: tiene que apoyarse.
	_mover.position = Vector2(0, -60)
	_mover.force_update_transform()
	var going_down := _mover.move_and_collide(Vector2(0, 70))
	_check(going_down != null, "desde arriba frena")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
	else:
		printerr("  [FALLA] %s" % description)
		_failures += 1
