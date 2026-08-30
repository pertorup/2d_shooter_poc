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
## pisarlos: por eso cada bloque del escenario se tiñe hacia su material con
## [method tinted]. Es una decisión de diseño y se apaga poniendo
## [constant TINT_STRENGTH] en 0.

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

## Capa aparte de lo que además tapa la **vista**.
##
## [b]No todo lo que frena un cuerpo esconde a una persona.[/b] Una plataforma para
## una bala y sostiene un personaje, pero que a alguien no se lo vea porque tiene un
## piso en el medio se lee como una falla y no como un escondite: esconderse se
## entiende detrás de una pared, no debajo de un entrepiso. Las paredes están acá y
## las plataformas no, y lo decide cada pieza (ver `blocks_sight` en `block.gd`).
##
## Es la capa 3. La 1 es el escenario y la 2 son los jugadores; esto no cambia con
## qué choca nada, solo a qué le pregunta la vista.
const SIGHT_LAYER: int = 4


## Si el escenario corta el segmento entre [param from] y [param to].
##
## [b]Es la pregunta que hacen el oído y la vista, y es la misma.[/b] Si un disparo
## llega tapado y si un rival se ve son el mismo cálculo con distinta consecuencia,
## así que la consulta vive una sola vez y acá, que es donde ya vive el resto de lo
## que se le pregunta al escenario. Quien llama decide a cuántos puntos tira, contra
## qué capa y qué hace con el resultado: el oído reparte los rayos a los costados de
## la línea y le pregunta a todo el escenario, la vista los reparte sobre el cuerpo
## del otro y solo le pregunta a lo que tapa de verdad ([constant SIGHT_LAYER]).
##
## Nunca mira a los jugadores: los cuerpos de los jugadores no
## tapan ni el sonido ni la vista, que es lo que hace que esconderse **detrás de
## alguien** no sea una mecánica accidental.
static func blocks(context: Node, from: Vector2, to: Vector2, mask: int = WORLD_LAYER) -> bool:
	if context == null or not context.is_inside_tree():
		return false

	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.collision_mask = mask

	# Se pide por el viewport y no con `get_world_2d()` para que sirva desde
	# cualquier nodo y no solo desde un Node2D: quien pregunta por la vista es un
	# nodo suelto colgado de la escena principal.
	var space := context.get_viewport().find_world_2d().direct_space_state
	return not space.intersect_ray(query).is_empty()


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


## El color de una superficie de [param base] hecha de [param material].
##
## Es la fórmula del teñido y nada más: quién la aplica y cuándo es problema de
## quien dibuja. Hoy la usa cada bloque del escenario en su `_draw`, así que el
## material se ve **mientras se diseña el mapa**, no recién al arrancar la partida.
##
## Antes esto era un `paint()` que recorría el nivel al abrirlo y le cambiaba el
## color a un `ColorRect` por cuerpo. Funcionaba, pero en el editor el mapa se veía
## de un color y en la partida de otro, que es la peor manera de elegir una paleta.
##
## Un material desconocido devuelve el color tal cual: el escenario funciona
## completo sin que nadie tipifique nada.
static func tinted(base: Color, material: StringName) -> Color:
	var entry: Dictionary = MATERIALS.get(material, {})
	if TINT_STRENGTH <= 0.0 or not entry.has("tint"):
		return base

	return base.lerp(entry["tint"], TINT_STRENGTH)
