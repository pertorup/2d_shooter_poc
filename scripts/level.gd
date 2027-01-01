@tool
extends Node2D
## Un escenario jugable: geometría, luces, escaleras y los puntos donde el juego
## hace aparecer cosas.
##
## [b]Un nivel es un archivo, no una parte de main.tscn.[/b] Antes la geometría
## vivía mezclada con la UI, los spawners y la lógica de sesión en una sola
## escena, así que no había dónde poner un segundo mapa ni forma de abrir uno sin
## abrir todo lo demás. Ahora `main.tscn` instancia un nivel y nada más: para
## hacer otro se duplica este archivo y se cambia el que está instanciado.
##
## [b]Lo que el juego necesita del nivel se pregunta acá, no se escribe en el
## código.[/b] Los puntos de aparición eran constantes en `game.gd`, así que cada
## mapa nuevo obligaba a editar GDScript y a mantener sincronizadas dos cosas que
## se ven en pantallas distintas. Son nodos del nivel: se arrastran en el editor
## y se ven encima del mapa que describen.
##
## [b]El orden de los hijos importa y por eso son contenedores y no grupos.[/b]
## Los puntos de aparición se reparten en orden de llegada alternando entre
## extremos del mapa, para que dos jugadores que entran juntos no aparezcan uno
## encima del otro. `get_nodes_in_group` no garantiza el orden de la escena; los
## hijos de un nodo sí.
##
## Estructura esperada:
##
##   Arena01           (este script)
##     Background      fondo
##     Penumbra        CanvasModulate: la oscuridad de base
##     Lights          las luces
##     Geometry        los cuerpos estáticos: piso, paredes, plataformas
##     Ladders         las escaleras (ver [Ladder])
##     Capsules        las cápsulas de teletransporte, de a pares (ver capsula.gd)
##     SpawnPoints     Marker2D, uno por punto de aparición, en orden
##     PickupPoints    Marker2D, uno por punto donde puede salir un objeto
##     ChestPoints     Marker2D, uno por cofre, apoyado sobre el piso
##     PrizePoints     Marker2D, uno por arma fuerte, apoyado donde cueste llegar
##     MachinePoints   Marker2D, uno por máquina de inyecciones, también en el piso
##     BarrelPoints    Marker2D, uno por tacho explosivo, en el piso
##
## Faltar un contenedor no es un error: un mapa sin escaleras simplemente no
## tiene `Ladders`. Faltar los puntos de aparición sí, y lo avisa en el editor.
##
## [b]Sin `class_name`, y se consume con preload.[/b] El caché de clases globales
## lo mantiene el editor, así que una clase recién creada no existe todavía para
## una corrida headless ni para un binario exportado: las pruebas fallaban con
## "Could not find type" antes de que nadie abriera el proyecto. Es la misma
## razón por la que `game.gd` carga la escena del jugador con preload.

## Hasta dónde llega el mapa, desde el origen. Es lo que la cámara no cruza.
##
## [b]Estaba escrito en `player.tscn`.[/b] Los límites de la cámara eran cuatro
## números fijos con la medida de la arena, metidos en la escena del personaje: la
## misma clase de error que los puntos de aparición en `game.gd`, y con la misma
## consecuencia —agrandar el mapa dejaba a la cámara frenando contra una pared que
## ya no estaba, y el segundo mapa era imposible. El personaje se lo pregunta al
## nivel al aparecer.
@export var size: Vector2 = Vector2(2560, 1200)

## Cómo se llama el escenario para el que juega. Se ve en la sala.
@export var title: String = ""

## Los contenedores que este script sabe leer.
const SPAWNS_NODE: StringName = &"SpawnPoints"
const PICKUPS_NODE: StringName = &"PickupPoints"
const CHESTS_NODE: StringName = &"ChestPoints"
const PRIZES_NODE: StringName = &"PrizePoints"
const MACHINES_NODE: StringName = &"MachinePoints"
const BARRELS_NODE: StringName = &"BarrelPoints"
const LADDERS_NODE: StringName = &"Ladders"
const LIGHTS_NODE: StringName = &"Lights"
const CAPSULES_NODE: StringName = &"Capsules"

## Cuánto tiene que haber entre un punto de aparición y uno de objeto para que
## reaparecer no equivalga a levantarlo.
##
## No es un número de gusto: es la suma de los medios anchos de las dos cajas que
## se tocarían. El objeto se junta cuando su rectángulo (44 x 48, ver
## `jetpack_pickup.gd`) se cruza con el del cuerpo (32 x 48, ver `body_parts.gd`), así
## que 22 + 16 de ancho y 24 + 24 de alto es exactamente el borde. Por debajo de
## eso el jugador se levanta el objeto al reaparecer, sin haber ido a buscarlo.
##
## Antes esto se comprobaba solo con igualdad exacta y desde una prueba headless:
## dos puntos separados por un píxel pasaban la prueba y se comían el objeto
## igual. Acá se ve mientras se diseña, que es cuando se puede arreglar barato.
const PICKUP_CLEARANCE: Vector2 = Vector2(38.0, 48.0)

## Huella de los puntos la última vez que se revisaron, solo en el editor.
var _last_signature: String = ""


## Las advertencias de configuración de Godot no se recalculan solas cuando se
## arrastra un hijo: el motor no avisa que un Marker2D se movió. Sin esto el
## triángulo amarillo aparece recién al reabrir la escena, que es justo cuando ya
## no se está mirando. Solo corre en el editor y solo compara una cadena.
func _process(_delta: float) -> void:
	if not Engine.is_editor_hint():
		set_process(false)
		return

	var signature := "%s|%s|%d" % [spawn_points(), pickup_points(), capsules().size()]
	if signature == _last_signature:
		return

	_last_signature = signature
	update_configuration_warnings()


## Dónde aparecen los jugadores, en orden. Coordenadas de mundo.
func spawn_points() -> Array[Vector2]:
	return _points(SPAWNS_NODE)


## Dónde puede aparecer un objeto.
##
## Son puntos elegidos a mano sobre las plataformas y no coordenadas al azar del
## mapa: un sorteo libre lo dejaría adentro de la geometría, colgado en el aire o
## en un rincón al que no se llega. Lo que se sortea es cuál de estos, que es lo
## que hace falta para que no sea predecible.
func pickup_points() -> Array[Vector2]:
	return _points(PICKUPS_NODE)


## Dónde hay un cofre. A diferencia de los objetos, están siempre en el mismo lugar: ir a
## buscar uno tiene que ser una decisión y no un hallazgo. El punto es la base.
func chest_points() -> Array[Vector2]:
	return _points(CHESTS_NODE)


## Dónde flota un arma fuerte con granadas. El punto es la base.
func prize_points() -> Array[Vector2]:
	return _points(PRIZES_NODE)


## Dónde hay una máquina de inyecciones. Fijas, por lo mismo que los cofres.
func machine_points() -> Array[Vector2]:
	return _points(MACHINES_NODE)


## Dónde hay un tacho explosivo. El punto es la base.
func barrel_points() -> Array[Vector2]:
	return _points(BARRELS_NODE)


## Las escaleras del mapa. Cualquier nodo bajo `Ladders` que sepa decir su zona
## de agarre cuenta, así que no hace falta que sean todas del mismo tipo.
func ladders() -> Array[Node2D]:
	var found: Array[Node2D] = []
	var root := get_node_or_null(NodePath(LADDERS_NODE))
	if root == null:
		return found

	for child in root.get_children():
		var node := child as Node2D
		if node != null and node.has_method(&"grab_rect"):
			found.append(node)

	return found


## Las cápsulas de teletransporte, en orden: la 0 lleva a la 1, la 2 a la 3, y al revés.
func capsules() -> Array[Node2D]:
	var found: Array[Node2D] = []
	var root := get_node_or_null(NodePath(CAPSULES_NODE))
	if root == null:
		return found

	for child in root.get_children():
		var node := child as Node2D
		if node != null and node.has_method(&"exit_point"):
			found.append(node)

	return found


## Las luces del mapa.
##
## [b]Dejaron de ser decorado.[/b] Desde que la oscuridad esconde, dónde está cada
## lámpara decide dónde se puede desaparecer: iluminar un rincón es cerrarlo y
## apagarlo es abrirlo. Es la propiedad del nivel que más cambia el juego por
## píxel movido, y por eso el juego se las pregunta al nivel en vez de ir a buscar
## nodos por la escena. Ver [Vision].
##
## No incluye el aura de los personajes, que no cuelga de acá: el resplandor propio
## no puede delatar a quien se escondió.
func lights() -> Array[PointLight2D]:
	var found: Array[PointLight2D] = []
	var root := get_node_or_null(NodePath(LIGHTS_NODE))
	if root == null:
		return found

	for child in root.get_children():
		var light := child as PointLight2D
		if light != null:
			found.append(light)

	return found


## Posiciones de mundo de los hijos de un contenedor, en orden de escena.
##
## Se usa `global_position` y no `position` porque el nivel puede estar corrido
## dentro de `main.tscn`; el juego trabaja siempre en coordenadas de mundo.
func _points(container: StringName) -> Array[Vector2]:
	var points: Array[Vector2] = []
	var root := get_node_or_null(NodePath(container))
	if root == null:
		return points

	for child in root.get_children():
		var node := child as Node2D
		if node != null:
			points.append(node.global_position)

	return points


## Lo que el editor muestra como advertencia sobre el nodo del nivel.
##
## Está acá y no en una prueba headless a propósito: un error de diseño de mapa
## se corrige mirando el mapa. Que aparezca el triángulo amarillo al lado del
## nodo mientras se arrastra un punto vale más que un fallo en la consola media
## hora después.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []

	var spawns := spawn_points()
	if spawns.is_empty():
		warnings.append(
			"No hay puntos de aparición: falta un nodo '%s' con Marker2D adentro. "
			% SPAWNS_NODE + "Sin esto no puede entrar ningún jugador."
		)

	for spawn in spawns:
		for pickup in pickup_points():
			var delta := (pickup - spawn).abs()
			if delta.x < PICKUP_CLEARANCE.x and delta.y < PICKUP_CLEARANCE.y:
				warnings.append(
					"El punto de objeto %s está encima del de aparición %s: " % [pickup, spawn]
					+ "quien reaparezca ahí se lo lleva puesto. Separalos al menos %s."
					% PICKUP_CLEARANCE
				)

	if capsules().size() % 2 != 0:
		warnings.append("Hay una cápsula sin pareja: van de a dos, y la última no lleva a ningún lado.")

	return warnings
