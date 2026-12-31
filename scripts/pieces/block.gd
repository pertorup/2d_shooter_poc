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
## [b]El arte va en dos lugares y ninguno es este archivo.[/b] La textura de la
## pieza ([member texture]) es la superficie: se repite a lo largo, así que una
## pared de 1200 px y una de 80 se ven del mismo material sin tener que dibujar
## ninguna de las dos. Lo que no es superficie —un cartel, una reja, un caño, una
## mancha— va suelto como `Sprite2D` bajo el nodo `Decor` del nivel, sin colisión y
## sin relación uno a uno con la geometría. Separarlos es lo que permite cambiar el
## arte sin rehacer los niveles, y es como se arman los 2D de gama alta.

const PLATFORM: Color = Color(0.3529412, 0.41960785, 0.49019608, 1)
## El color de lo que sostiene el mapa —suelo y paredes— más apagado que una
## plataforma a propósito: la estructura no es donde mirás, es contra lo que
## medís todo lo demás.
const STRUCTURE: Color = Color(0.22745098, 0.2784314, 0.3372549, 1)

## Ancho y alto del bloque, en píxeles, centrado en el origen del nodo.
##
## Se estira arrastrando las manijas en el editor, como un `ColorRect`: eso lo
## habilita [method _edit_use_rect]. Una pared es esta misma pieza parada.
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

## Con qué chapa se dibuja el relleno, si no es la de su material: "azul", "verde" u
## "ocre" para un contenedor. Es solo dibujo: el sonido lo sigue poniendo [member surface].
@export_enum("propia", "azul", "verde", "ocre") var paint: String = "propia":
	set(value):
		paint = value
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

## La superficie del bloque. Se repite; si no hay, queda el color plano.
##
## [b]Se repite en vez de estirarse.[/b] Estirar una imagen sobre un bloque de
## medida libre deforma el dibujo: la misma pared se vería con ladrillos anchos o
## finitos según cuánto mida, y eso delata el truco enseguida. Repitiéndola, la
## escala del material es siempre la misma y el bloque puede medir lo que quiera.
##
## [b]Conviene que sea gris.[/b] El color se lo pone el material a través de
## [member base_color] y [method Surface.tinted], así que una sola imagen sirve
## para concreto, metal, madera y goma. Cuatro texturas de gris cubren el mapa
## entero; cuatro por material serían dieciséis dibujos para el mismo resultado.
@export var texture: Texture2D = null:
	set(value):
		texture = value
		queue_redraw()

## Cuántos píxeles de mundo ocupa cada píxel de la textura.
##
## Sube o baja el tamaño del patrón sin tocar la imagen: el mismo ladrillo puede
## ser un muro de contención o una pared de interior.
@export_range(0.25, 8.0, 0.05) var texture_scale: float = 1.0:
	set(value):
		texture_scale = maxf(0.01, value)
		queue_redraw()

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

const Kit := preload("res://scripts/arte/kit.gd")
const BlockSkin := preload("res://scripts/arte/block_skin.gd")

## Los tramos de arte de este bloque. Vacío donde no hay a quién mostrárselos: el
## servidor y las pruebas headless. Ver [BlockSkin].
var _skin: Array[Node2D] = []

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

	# Sin esto `draw_texture_rect` con repetición dibuja un solo tile y estira el
	# resto: es la línea que hace que una pared larga no se vea como una imagen
	# aplastada.
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED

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

	# [b]La capa y la metadata no se tocan dentro del editor.[/b] Son datos derivados
	# de `surface` y `blocks_sight`: escribirlos deja la escena marcada como
	# modificada apenas se abre —el asterisco en la pestaña sin que nadie haya
	# tocado nada— y termina guardándolos en el archivo del nivel, que es
	# exactamente el ruido que la pieza vino a sacar. En la partida sí, que es
	# donde los leen las balas, los pasos y la vista.
	if not Engine.is_editor_hint():
		set_meta(Surface.META, surface)
		collision_layer = Surface.WORLD_LAYER
		if blocks_sight:
			collision_layer |= Surface.SIGHT_LAYER

	_apply_skin()
	queue_redraw()


## Rehace el arte a la medida nueva. Se llama también al estirar en el editor.
func _apply_skin() -> void:
	if not is_node_ready() and _collision == null or not Kit.enabled():
		return

	for piece in _skin:
		piece.queue_free()

	_skin = BlockSkin.build(size, surface, paint)
	for piece in _skin:
		add_child(piece)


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
	if not _skin.is_empty():
		return

	var tint := Surface.tinted(base_color, StringName(surface))
	if texture == null:
		draw_rect(Rect2(-size * 0.5, size), tint)
		return

	# La textura se dibuja repetida y **teñida** por el material: gris por debajo,
	# color por encima. Así el mismo dibujo es una chapa o un tablón según la pieza.
	draw_set_transform(-size * 0.5, 0.0, Vector2(texture_scale, texture_scale))
	draw_texture_rect(texture, Rect2(Vector2.ZERO, size / texture_scale), true, tint)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
