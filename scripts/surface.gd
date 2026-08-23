extends RefCounted
class_name Surface
## De qué está hecha cada superficie del escenario.
##
## [b]Una sola definición para dos cosas que tienen que coincidir.[/b] La bala que
## pega contra una chapa y el pie que la pisa tienen que sonar al mismo material, y
## si cada uno lo decidiera por su lado se irían separando en el primer cambio de
## nivel. Acá está el dato y los dos lo consultan.
##
## [b]El material se declara en la escena, no acá.[/b] Cada cuerpo del escenario
## lleva una metadata `surface` con el nombre del material; en el editor es
## Inspector → Node → Metadata → `surface` = `"metal"`. Un cuerpo sin metadata es
## [constant DEFAULT], así que el escenario funciona completo sin tocar nada y
## tipificarlo es opcional y gradual.
##
## Se eligió metadata y no capas de física porque las capas son para decidir **con
## qué choca** cada cosa —hay 32 y ya están repartidas— y esto no cambia con qué
## choca nada: es información de presentación colgada de un cuerpo que ya existe.
##
## [b]Un material que no se ve no es una mecánica.[/b] La goma existe para que haya
## rincones sigilosos, y eso solo sirve si el jugador puede reconocerlos antes de
## pisarlos: por eso [method paint] tiñe cada superficie según su material. Es una
## decisión de diseño y se apaga poniendo [constant TINT_STRENGTH] en 0.

## Nombre de la metadata que lleva cada cuerpo del escenario.
const META: StringName = &"surface"

## Material de un cuerpo que no declara ninguno. El escenario entero es de esto
## mientras nadie diga lo contrario.
const DEFAULT: StringName = &"concreto"

## Los materiales.
##
##   volume_db  cuánto suma o resta este material sobre el volumen del sonido. No
##              reemplaza al sample —cada material tiene el suyo— sino que ajusta
##              cuánto **proyecta**: una chapa suena más lejos que una alfombra.
##   tint       hacia qué color se corre el dibujo de la superficie. Ver [method paint].
##
## [b]La goma es el material sigiloso y su número es grande a propósito.[/b] -11 dB
## es aproximadamente un tercio del volumen percibido: pisar goma no es "un poco más
## silencioso", es acercarse sin que te escuchen. Un material sigiloso que resta 3 dB
## no cambia ninguna decisión y entonces no es un material, es decoración.
const MATERIALS: Dictionary = {
	&"concreto": {"volume_db": 0.0, "tint": Color(0.42, 0.45, 0.50)},
	&"metal": {"volume_db": 2.0, "tint": Color(0.55, 0.60, 0.68)},
	&"madera": {"volume_db": -2.0, "tint": Color(0.52, 0.40, 0.27)},
	&"goma": {"volume_db": -11.0, "tint": Color(0.24, 0.26, 0.30)},
}

## Cuánto se corre el color de una superficie hacia el de su material, en [0, 1].
##
## Bajo a propósito: la paleta del nivel la eligió alguien y esto no la reemplaza,
## la matiza lo justo para que dos plataformas de distinto material no se vean
## idénticas. En 0 el escenario queda exactamente como estaba y el sonido sigue
## funcionando igual.
const TINT_STRENGTH: float = 0.35

## Nombre del nodo que dibuja cada cuerpo del escenario. Es la convención de
## main.tscn: un StaticBody2D con su forma de colisión y un ColorRect llamado así.
const VISUAL_NODE: StringName = &"Visual"


## El material de lo que devolvió un raycast, o [constant DEFAULT].
##
## Acepta cualquier cosa —lo que viene de `intersect_ray` es un Variant— y no
## revienta con null: una bala que pega contra algo que ya se liberó en el mismo
## cuadro tiene que sonar a concreto, no tumbar la partida.
static func of(collider: Variant) -> StringName:
	var node := collider as Node
	if node == null or not node.has_meta(META):
		return DEFAULT

	var name := StringName(str(node.get_meta(META)))
	return name if MATERIALS.has(name) else DEFAULT


## Capa del escenario, la misma contra la que se resuelven las balas y los
## casquillos. Está acá porque quien pregunta por un material está preguntando por
## el escenario: no hay otra cosa que tenga material.
const WORLD_LAYER: int = 1


## El material que hay debajo de [param from], hasta [param length] píxeles.
##
## Devuelve [constant DEFAULT] si no hay nada: un personaje que pisa el aire —un
## cuadro de desfasaje entre la simulación y el dibujo— tiene que sonar a algo, no
## quedarse mudo.
##
## [b]Se consulta cada vez en vez de recordar el último piso.[/b] Se puede correr de
## una plataforma a otra de distinto material sin dejar de tocar el piso, así que un
## material guardado se quedaría viejo justo cuando cambia. Es un rayo cada medio
## ciclo de paso, que es la misma clase de consulta que ya hace cada casquillo por
## cuadro.
static func below(context: Node2D, from: Vector2, length: float) -> StringName:
	if context == null or not context.is_inside_tree():
		return DEFAULT

	var query := PhysicsRayQueryParameters2D.create(from, from + Vector2(0.0, length))
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.collision_mask = WORLD_LAYER

	var hit := context.get_world_2d().direct_space_state.intersect_ray(query)
	return of(hit.get("collider")) if not hit.is_empty() else DEFAULT


## Cuánto suma o resta este material al volumen de un sonido.
static func volume_db(material: StringName) -> float:
	var entry: Dictionary = MATERIALS.get(material, {})
	return float(entry.get("volume_db", 0.0))


## Tiñe cada superficie de [param root] según su material.
##
## Corre una vez al arrancar el nivel y no sabe nada de sonido: es lo que hace que
## el material sea legible antes de pisarlo. Un cuerpo sin material declarado no se
## toca —el concreto es el color que ya eligió el nivel— así que esto solo se nota
## en lo que alguien tipificó a propósito.
static func paint(root: Node) -> void:
	if root == null or TINT_STRENGTH <= 0.0:
		return

	for child in root.get_children():
		var body := child as StaticBody2D
		if body == null or not body.has_meta(META):
			continue

		var entry: Dictionary = MATERIALS.get(of(body), {})
		if not entry.has("tint"):
			continue

		var visual := body.get_node_or_null(NodePath(VISUAL_NODE)) as ColorRect
		if visual == null:
			continue

		visual.color = visual.color.lerp(entry["tint"], TINT_STRENGTH)
