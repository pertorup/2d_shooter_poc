@tool
extends StaticBody2D
## Un bloque rectangular del escenario: piso, pared, plataforma o cobertura.
##
## [b]Es una sola pieza y no cuatro.[/b] Todo lo que hoy compone un mapa —el
## suelo, las paredes, las doce plataformas— es el mismo rectángulo macizo con
## distinta medida. Lo que de verdad los distingue no es el tipo de nodo, es el
## material y el largo, y esos son propiedades. Tres escenas casi idénticas serían
## tres lugares donde arreglar el mismo error.
##
## [b]Una medida, no dos.[/b] Antes cada plataforma se editaba dos veces: el
## `RectangleShape2D` de la colisión y un `ColorRect` gemelo con los mismos
## números escritos a mano y con signo cambiado. Nada obligaba a que coincidieran,
## así que una plataforma podía verse donde no estaba. Acá se pone `size` y de ahí
## salen las dos cosas.
##
## [b]Lo generado no se guarda en el archivo.[/b] La colisión se crea por código y
## se agrega **sin owner**, que es la forma de decirle a Godot que no la serialice:
## el nodo del nivel queda con las tres o cuatro líneas que alguien eligió a mano y
## nada más. El dibujo va por `_draw()` y no por un `ColorRect`, igual que la
## escalera. Un mapa se lee de un vistazo en el archivo, que es lo que permite
## revisarlo en un diff.
##
## [b]El oclusor de luz también sale de `size`.[/b] Es lo que convierte al bloque
## en algo detrás de lo que esconderse: sin él la penumbra es un filtro de color
## uniforme y no hay un solo lugar del mapa donde no te vean. Ver [member casts_shadow].
##
## [b]Pero corrido, o el bloque se tapa a sí mismo.[/b] Las sombras 2D de Godot no
## saben de caras: un oclusor encima del dibujo deja al dibujo entero adentro de su
## propia sombra. Puesto ingenuamente, el contraste de una plataforma contra el
## fondo cayó de 18x a 4x y los materiales pasaron de luma 182 y 123 a 41 y 35 —o
## sea, dejaron de distinguirse, que es justo lo que la pieza existe para mostrar.
## Ver [method _occluder_offset].
##
## Lo que falta y entra acá, apareciendo en todos los mapas de una vez: el skin de
## arte por material.

const PLATFORM: Color = Color(0.3529412, 0.41960785, 0.49019608, 1)
## El color de lo que sostiene el mapa —suelo y paredes— más apagado que una
## plataforma a propósito: la estructura no es donde mirás, es contra lo que
## medís todo lo demás.
const STRUCTURE: Color = Color(0.22745098, 0.2784314, 0.3372549, 1)

## Ancho y alto del bloque, en píxeles, centrado en el origen del nodo.
@export var size: Vector2 = Vector2(240, 24):
	set(value):
		size = value
		_apply()

## De qué está hecho. Cambia cuánto se escuchan los pasos y los impactos, y tiñe
## el dibujo para que se reconozca antes de pisarlo. Ver [Surface].
##
## [b]Escribe la metadata `surface`, que es lo que lee el juego.[/b] La propiedad
## existe para poder elegirlo de una lista en el Inspector en vez de tipear el
## nombre a mano en un campo de metadata, donde una errata es un material que no
## existe y nadie se entera. El dato sigue siendo uno solo.
@export_enum("concreto", "metal", "madera", "goma") var surface: String = "concreto":
	set(value):
		surface = value
		_apply()

## El color que eligió el nivel, antes de que el material lo matice. Ver
## [constant PLATFORM] y [constant STRUCTURE].
@export var base_color: Color = PLATFORM:
	set(value):
		base_color = value
		queue_redraw()

## Se atraviesa de abajo hacia arriba y frena por arriba.
##
## [b]Es lo que más abre un mapa, y por eso es una casilla y no una escena.[/b]
## Una plataforma maciza obliga a rodearla; una atravesable convierte la misma
## geometría en dos rutas, y quien persigue tiene que elegir cuál.
##
## Lo resuelve el servidor de física con la normal de la forma, o sea a partir de
## la posición y la velocidad del tick que se está simulando: es la misma cuenta
## en las dos puntas y no agrega estado de rollback. [b]Bajarse a propósito sí lo
## agregaría[/b] —hace falta recordar por cuántos ticks este jugador ignora esta
## plataforma— así que por ahora se desciende por el borde o por una escalera.
@export var one_way: bool = false:
	set(value):
		one_way = value
		_apply()

## Si tapa la luz y proyecta sombra.
##
## Encendido por omisión: un mapa donde nada tapa la luz no tiene un solo rincón
## oscuro, y sin rincones no hay dónde esconderse. Se apaga por pieza porque a
## veces una plataforma bien puesta deja un pasillo entero en negro, y eso no es
## misterio, es no ver.
##
## La sombra es **de cliente**: cada máquina la calcula para su propia pantalla y
## no viaja por la red ni entra en la simulación. Lo que uno ve y el otro no
## todavía no cambia lo que el servidor sabe; eso es fog of war, y va aparte.
@export var casts_shadow: bool = true:
	set(value):
		casts_shadow = value
		_apply()

## Si además de frenar cuerpos esconde a quien esté detrás.
##
## [b]Encendido por omisión y apagado en las plataformas.[/b] Una pared tapa: es lo
## que uno entiende por esconderse. Un piso no, aunque frene una bala igual —que a
## un rival no se lo vea porque hay un entrepiso en el medio se lee como una falla
## del juego, no como una posición. La diferencia no la puede adivinar el código
## mirando la medida, porque una plataforma gruesa y una pared baja se parecen
## demasiado; la decide quien diseña el mapa, pieza por pieza.
##
## No cambia con qué choca nada: agrega el cuerpo a [constant Surface.SIGHT_LAYER],
## que es la única capa que mira la vista. Las balas, los pies y el sonido siguen
## preguntándole a [constant Surface.WORLD_LAYER] igual que antes, así que apagar
## esto no vuelve a la pieza atravesable ni silenciosa.
@export var blocks_sight: bool = true:
	set(value):
		blocks_sight = value
		_apply()

## Lo generado. No se guarda en el archivo del nivel: ver la nota de arriba sobre
## el owner.
var _shape: RectangleShape2D
var _collision: CollisionShape2D
var _polygon: OccluderPolygon2D
var _occluder: LightOccluder2D


func _ready() -> void:
	if not is_instance_valid(_collision):
		_shape = RectangleShape2D.new()
		_collision = CollisionShape2D.new()
		_collision.name = "Collision"
		_collision.shape = _shape
		add_child(_collision)

	if not is_instance_valid(_occluder):
		_polygon = OccluderPolygon2D.new()
		# Sin cull: el bloque tapa la luz venga de donde venga. Recortar por cara
		# ahorraría trabajo, pero una plataforma que solo hace sombra hacia abajo
		# se ve como un agujero cuando la luz viene de al lado.
		_polygon.cull_mode = OccluderPolygon2D.CULL_DISABLED
		_occluder = LightOccluder2D.new()
		_occluder.name = "Occluder"
		_occluder.occluder = _polygon
		add_child(_occluder)

	_apply()


## Vuelca las propiedades sobre lo generado.
##
## Tolera que todavía no exista nada: los setters de las propiedades exportadas
## corren mientras se carga la escena, o sea antes de [method _ready], y ahí no
## hay forma ni metadata que actualizar todavía.
func _apply() -> void:
	if _shape != null:
		_shape.size = size

	if _collision != null:
		_collision.one_way_collision = one_way

	if _polygon != null:
		var half := size * 0.5
		_polygon.polygon = PackedVector2Array([
			Vector2(-half.x, -half.y),
			Vector2(half.x, -half.y),
			half,
			Vector2(-half.x, half.y),
		])

	if _occluder != null:
		_occluder.visible = casts_shadow
		_occluder.position = _occluder_offset()

	collision_layer = Surface.WORLD_LAYER
	if blocks_sight:
		collision_layer |= Surface.SIGHT_LAYER

	set_meta(Surface.META, surface)
	queue_redraw()


## Cuánto se corre el oclusor respecto del bloque que representa.
##
## [b]Un bloque chato es un piso y uno parado es una pared, y no se iluminan
## igual.[/b] Al piso la luz le llega por arriba, así que su cara expuesta es la
## de arriba: el oclusor baja hasta quedar apoyado en su base, la superficie
## queda iluminada y la sombra arranca exactamente en el canto de abajo, que es
## donde la arrancaría de verdad. A la pared la luz le llega de costado y las dos
## caras verticales están expuestas; correrla hacia un lado sería elegir uno, así
## que se queda quieta y proyecta su silueta entera.
##
## La forma del oclusor sigue siendo la misma que la de la colisión —lo comprueba
## `check_pieces.gd`— porque una sombra que no es la pieza es un escondite que no
## existe. Lo único que cambia es dónde se apoya.
func _occluder_offset() -> Vector2:
	return Vector2(0.0, size.y) if size.x > size.y else Vector2.ZERO


func _draw() -> void:
	draw_rect(Rect2(-size * 0.5, size), Surface.tinted(base_color, StringName(surface)))


func _get_configuration_warnings() -> PackedStringArray:
	if size.x <= 0.0 or size.y <= 0.0:
		return PackedStringArray([
			"El bloque mide %s: con un lado en cero no choca contra nada y no se ve." % size
		])

	return PackedStringArray()
