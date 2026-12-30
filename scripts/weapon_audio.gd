extends RefCounted
class_name WeaponAudio
## Sonido del arma: un archivo por evento.
##
## [b]El banco se indexa por nombre y nada más.[/b] El golpe `mag_in` de la recarga
## suena `res://audio/reload/mag_in.wav`; el disparo de la pistola suena
## `res://audio/shot/pistola_fire.wav`. Esa es toda la convención. Reemplazar un
## sonido es reemplazar el archivo: no hay tabla que actualizar, escena que
## reimportar ni código que tocar. De dónde salió cada archivo está en
## `audio/FUENTES.md`: los disparos, las explosiones y los impactos son grabaciones
## reales, y la recarga y los pasos siguen siendo placeholders sintetizados.
##
## [b]Un evento puede tener varias tomas:[/b] `rifle_fire.wav`, `rifle_fire_2.wav`,
## `rifle_fire_3.wav`... Se alternan solas; agregar una es agregar el archivo.
##
## Un evento sin archivo simplemente no suena. Eso hace que agregar un golpe nuevo a
## la coreografía no rompa nada y que borrar un `.wav` sea una decisión válida y no
## un error en consola.
##
## [b]Es local y no entra en la simulación.[/b] No viaja por red, no se replica y la
## partida se juega igual si esto falla entero. Suena para **todos** los personajes
## y no solo para el propio, por el mismo motivo que el fogonazo: escuchar que el
## tipo de al lado está recargando —o disparando— es información de tiroteo, y de
## hecho es la mejor que hay, porque llega sin tener que estar mirándolo.
##
## [b]Un servidor dedicado no carga un solo byte de audio.[/b] Los archivos se
## cargan la primera vez que se piden, no al arrancar, y quien pide son señales que
## solo se conectan en un proceso que dibuja (ver `Player._ready`).

## Raíz del banco. Cada categoría es una carpeta adentro.
const BASE: String = "res://audio/"

## Cómo suena cada categoría.
##
## [b]Un disparo y una recarga no se mezclan igual, y la diferencia es de juego.[/b]
## Un disparo tiene que llegar de la otra punta del mapa —saber que hay un tiroteo
## en otro lado es información táctica— y una recarga no: si se escuchara igual de
## lejos, con la partida llena habria cinco recargas sonando encima y ninguna diria
## nada. De ahí que el alcance sea tres veces mayor, y la curva más suave para que
## no se apague apenas te alejás.
##
##   volume_db     nivel de la categoría entera
##   max_distance  a partir de acá no se escucha, en píxeles
##   attenuation   con qué curva se apaga
const CATEGORIES: Dictionary = {
	&"reload": {"volume_db": -3.0, "max_distance": 700.0, "attenuation": 1.3},
	&"shot": {"volume_db": -1.0, "max_distance": 2200.0, "attenuation": 1.1},
	&"impact": {"volume_db": -5.0, "max_distance": 1200.0, "attenuation": 1.2},
	&"blast": {"volume_db": 2.0, "max_distance": 2800.0, "attenuation": 1.0},
	&"loot": {"volume_db": -4.0, "max_distance": 900.0, "attenuation": 1.2},
	# El paso es el sonido más contenido del juego, y en tres frentes a la vez: el
	# sample es corto y sin cola, el volumen es el más bajo de la tabla y el alcance
	# es un tercio del de un disparo. Con seis jugadores corriendo, cualquiera de los
	# tres flojo convierte la partida en un redoble.
	&"step": {"volume_db": -13.0, "max_distance": 420.0, "attenuation": 1.5},
}

## Nombres de las categorías, para que quien llama no escriba el string a mano.
const RELOAD := &"reload"
const SHOT := &"shot"
const IMPACT := &"impact"
const BLAST := &"blast"
const STEP := &"step"
const LOOT := &"loot"

## Los loops no pasan por [method play] —no son un evento, son un estado— pero viven
## en el mismo banco y comparten el modelo espacial. Ver `jetpack_rig.gd`.
const LOOP := &"loop"

## El evento del disparo. Es uno solo: lo que cambia entre armas es el archivo, no
## el evento.
const FIRE := &"fire"

## El único evento de la categoría `blast`: una explosión suena igual contra
## cualquier cosa. Es deliberado y no una simplificación — una explosión no consulta
## de qué está hecha la pared, y el lanzacohetes tiene que sonar reconocible pegue
## donde pegue.
const EXPLOSION := &"explosion"

## Cuánto se apaga un sonido por cada 100 px de diferencia **vertical** con el
## oyente, y hasta cuánto.
##
## [b]Esto es aparte de la atenuación por distancia, y hace falta.[/b]
## AudioStreamPlayer2D ya baja el volumen con la distancia, pero trata igual 300 px
## al costado que 300 px abajo, y no es lo mismo: entre dos pisos hay una plataforma
## de hormigón. Sin esta penalización, un tiroteo en la planta baja se escucha como
## si estuviera al lado y deja de servir para ubicarlo.
##
## Se mide contra el centro de la cámara —que es lo que el jugador está mirando— y se
## calcula una sola vez, al nacer el sonido: son 200 ms, no una sirena. Los loops sí
## lo recalculan por cuadro, porque justamente lo que hacen es cambiar de altura (ver
## `jetpack_rig.gd`).
##
## [b]Es una estimación a ciegas y ya no está sola.[/b] Supone que una diferencia de
## altura implica un piso en el medio, que era lo único que se podía suponer sin
## consultar el escenario. [method occlusion] ahora lo mide, y las dos no se suman:
## ver [method muffle_db].
const VERTICAL_DB_PER_100PX: float = 2.2
const VERTICAL_MAX_DB: float = 14.0

## Cuánto se apaga un sonido que tiene el escenario en el medio, y con cuántos
## rayos se mide.
##
## [b]Es lo que vuelve audible la forma del mapa.[/b] Hasta acá un sonido llegaba
## igual de claro a través de una pared que por un pasillo abierto: la distancia era
## lo único que contaba, así que la geometría no cambiaba nada de lo que se escucha.
## Con esto, un tiroteo detrás de una pared se oye tapado y uno en el mismo pasillo
## se oye limpio — y la diferencia entre las dos cosas dice dónde está el otro. Es
## la contraparte de la sombra: el mismo bloque que te esconde, te tapa.
##
## [b]Tres rayos y no uno, porque uno es una llave de luz.[/b] Con una sola consulta
## el sonido se apaga y se prende de golpe cuando alguien asoma en una esquina, y ese
## salto se escucha como un error. Los rayos van separados perpendicularmente a la
## línea oyente-sonido, así que asomarse pasa por estados intermedios como en la
## realidad. [constant OCCLUSION_SPREAD] es medio cuerpo: menos que eso y los tres
## rayos ven siempre lo mismo.
##
## Es **de cliente**, igual que la sombra: se mide desde la cámara encendida y no
## viaja por la red. Que uno escuche algo y el otro no todavía no cambia lo que el
## servidor sabe.
const OCCLUSION_RAYS: int = 3
const OCCLUSION_SPREAD: float = 26.0
const OCCLUSION_MAX_DB: float = 11.0

## [b]La mezcla entre sonidos de una misma categoría no se hace acá.[/b] Que un
## cargador entrando pese más que un roce de tela, o que la SMG pese menos por
## disparo que el rifle, es una propiedad de los sonidos y no del sistema: cada
## archivo viene con su energía ya decidida (ver `LEVELS` y `SHOT_LEVELS` en el
## generador). Un volumen por evento acá sería la misma información en dos lugares.
##
## [b]Y acá no hay techo de voces, al revés que en el casquillo.[/b] El casquillo se
## acota porque cada uno cuesta un rayo de física por cuadro mientras vive; un
## sonido de 200 ms no cuesta nada por cuadro y ya está acotado por cuántos
## jugadores hay y por `max_distance`. Un contador sería complejidad que hay que
## mantener sincronizada —y que si se desincroniza deja el juego mudo— a cambio de
## nada.

## Los dos extremos del tono, y el ancho de arma que le corresponde a cada uno.
##
## [b]Esto diferencia armas que comparten un sample, y solo eso.[/b] El tono se
## deriva del largo del sprite del arma —el mismo dato que ya escala el fogonazo y
## el salto del casquillo— así que el cerrojo de la pistola suena chico y el del
## lanzacohetes grande sin grabar catorce sonidos por arma. No es un truco: un
## mecanismo más grande **suena** más grave.
##
## [b]Un arma con archivo propio se reproduce a tono natural.[/b] Bajarle el tono a
## un disparo que ya se grabó para esa arma sería aplicar dos veces la misma idea, y
## además el disparo es justo donde el truco no alcanza: una escopeta no es una
## pistola en grave. Por eso el disparo tiene un archivo por arma y la recarga no.
const PITCH_HIGH: float = 1.15
const PITCH_LOW: float = 0.82
const SIZE_SMALL: float = 16.0
const SIZE_LARGE: float = 34.0

## Cuánto se desafina cada repetición, como fracción.
##
## [b]Sin esto la escopeta delata el truco.[/b] Mete seis cartuchos seguidos con el
## mismo sonido, y seis reproducciones idénticas del mismo archivo no suenan a seis
## cartuchos: suenan a un archivo repitiéndose. Con el disparo de un arma automática
## es peor todavía. Un 3% alcanza para que el oído las tome como eventos distintos.
const DETUNE: float = 0.03

## Tomas ya cargadas de cada sonido, por nombre de archivo. Guarda también los que no
## existen —como lista vacía— para no volver a preguntar por el disco en cada golpe.
static var _bank: Dictionary = {}

## Qué toma sonó última de cada sonido, para no repetirla.
static var _last_take: Dictionary = {}


## Suena [param event] de [param category] para el arma [param def], en [param at].
##
## [param parent] es dónde vive el sonido: el mismo contenedor del mundo que usan
## los casquillos y las balas. Va ahí y no colgado del personaje a propósito — un
## sonido de 200 ms no necesita seguir a nadie, y colgado del rig se moriría con él
## si el personaje desaparece a mitad de la recarga, o si lo matan en el disparo.
## [param def] es el arma, y es opcional: un paso y una explosión no tienen arma.
## Cuando está, se busca primero un archivo propio de esa arma.
##
## [param extra_db] es lo que suma el contexto: hoy, cuánto proyecta el material de
## la superficie (ver [Surface]). Va como parámetro y no adentro porque el material
## lo conoce quien resolvió el impacto, no el banco.
static func play(
	parent: Node, at: Vector2, category: StringName, event: StringName,
	def: Dictionary = {}, extra_db: float = 0.0
) -> void:
	if parent == null or not _audible():
		return

	var mix: Dictionary = CATEGORIES.get(category, {})
	if mix.is_empty():
		push_warning("Categoría de audio desconocida: %s" % category)
		return

	# Se prueba primero el archivo propio del arma y después el general. Cuál de los
	# dos salió decide el tono: ver la nota en PITCH_HIGH.
	var own: AudioStream = null
	if not def.is_empty():
		own = _load(category, "%s_%s" % [def.get("id", "arma"), event])

	var stream := own if own != null else _load(category, str(event))
	if stream == null:
		return

	var voice := AudioStreamPlayer2D.new()
	voice.stream = stream
	voice.volume_db = float(mix["volume_db"]) + extra_db + muffle_db(parent, at)
	voice.pitch_scale = _detuned(1.0 if own != null else _pitch(def))
	voice.max_distance = mix["max_distance"]
	voice.attenuation = mix["attenuation"]

	# Se libera solo al terminar. Es la misma forma del fogonazo: un nodo por
	# evento, que se va cuando el evento se acabó, sin nada que administrar.
	voice.finished.connect(voice.queue_free)

	parent.add_child(voice)
	voice.global_position = at
	voice.play()


## Una toma del sonido, o null si no hay ninguna.
##
## [b]Al azar pero nunca la misma dos veces seguidas.[/b] Con grabaciones reales el
## oído reconoce el archivo repetido enseguida, y en una ráfaga suena a ametralladora
## de juguete. El azar puro repite una de cada cuatro; la rotación fija se aprende.
static func _load(category: StringName, name: String) -> AudioStream:
	var key := "%s/%s" % [category, name]
	var takes := _takes(category, name)
	if takes.size() < 2:
		return null if takes.is_empty() else takes[0]

	var pick := randi() % takes.size()
	if _last_take.has(key):
		pick = (int(_last_take[key]) + 1 + randi() % (takes.size() - 1)) % takes.size()

	_last_take[key] = pick
	return takes[pick]


## Todas las tomas de un sonido: `nombre.wav`, `nombre_2.wav`, `nombre_3.wav`... hasta
## la primera que falte. Vacía si no está ninguna. Cachea también las ausencias: si no
## están hoy no van a estar en el golpe siguiente, y preguntarle al disco por cada
## disparo de un arma automática son quince consultas por segundo a cambio de nada.
static func _takes(category: StringName, name: String) -> Array[AudioStream]:
	var key := "%s/%s" % [category, name]
	if _bank.has(key):
		return _bank[key]

	# `exists` y no un load a ciegas: un load que falla escribe un error en consola
	# por cada golpe de cada recarga, y la ausencia de un archivo acá es un caso
	# normal, no una falla.
	var takes: Array[AudioStream] = []
	var path := "%s%s/%s.wav" % [BASE, category, name]
	while ResourceLoader.exists(path):
		takes.append(load(path) as AudioStream)
		path = "%s%s/%s_%d.wav" % [BASE, category, name, takes.size() + 1]

	_bank[key] = takes
	return takes


## Tono que le toca a un arma que comparte el sample con las demás.
static func _pitch(def: Dictionary) -> float:
	var size: Vector2 = def.get("sprite_size", Vector2(22, 5))
	var weight := clampf(
		(size.x - SIZE_SMALL) / maxf(1.0, SIZE_LARGE - SIZE_SMALL), 0.0, 1.0
	)
	return lerpf(PITCH_HIGH, PITCH_LOW, weight)


static func _detuned(pitch: float) -> float:
	return pitch * (1.0 + randf_range(-DETUNE, DETUNE))


## Cuánto se apaga un sonido que ocurre en [param at] por estar en otro nivel que
## el oyente. Siempre negativo o cero.
##
## [b]Se le pregunta al viewport por la cámara encendida[/b], igual que el temblor
## de la explosión: la cámara encendida es por definición lo que el jugador está
## mirando, un servidor dedicado no tiene ninguna, y el día que haya cámara de
## espectador esto la sigue sin enterarse.
static func vertical_db(context: Node, at: Vector2) -> float:
	if context == null or not context.is_inside_tree():
		return 0.0

	var camera := context.get_viewport().get_camera_2d()
	if camera == null:
		return 0.0

	var drop := absf(at.y - camera.get_screen_center_position().y)
	return -minf(VERTICAL_MAX_DB, drop / 100.0 * VERTICAL_DB_PER_100PX)


## Qué fracción del escenario hay entre el oyente y [param at], de 0 a 1.
##
## Devuelve 0 sin cámara —un servidor dedicado no tiene ninguna— igual que
## [method vertical_db]: acá nadie escucha, así que no hay nada que tapar.
static func occlusion(context: Node, at: Vector2) -> float:
	if context == null or not context.is_inside_tree():
		return 0.0

	var camera := context.get_viewport().get_camera_2d()
	if camera == null:
		return 0.0

	var ear := camera.get_screen_center_position()
	var line := at - ear
	if line.length_squared() < 1.0:
		return 0.0

	# Perpendicular a la línea y no vertical fijo: asomarse por el costado de una
	# columna y asomarse por el borde de una plataforma tienen que medirse igual.
	var side := line.orthogonal().normalized() * OCCLUSION_SPREAD

	var blocked := 0
	for i in range(OCCLUSION_RAYS):
		var spread := 0.0
		if OCCLUSION_RAYS > 1:
			spread = float(i) / float(OCCLUSION_RAYS - 1) * 2.0 - 1.0

		var offset := side * spread
		if Surface.blocks(context, ear + offset, at + offset):
			blocked += 1

	return float(blocked) / float(OCCLUSION_RAYS)


## Cuánto se apaga un sonido en [param at] por tener algo en el medio. Siempre
## negativo o cero.
##
## [b]Las dos penalizaciones no se suman, se toma la más fuerte.[/b] Miden el mismo
## fenómeno —que haya algo macizo entre uno y el sonido— y sumarlas contaría dos
## veces una sola pared. La vertical es la estimación vieja y a ciegas: supone que
## una diferencia de altura implica un piso de hormigón en el medio. La oclusión lo
## mide de verdad. Tomar el mínimo hace que la nueva solo pueda corregir hacia
## donde la vieja no veía —el plano horizontal— y que nada suene más tapado que
## antes.
##
## Por eso mismo un hueco vertical abierto ahora se escucha claro: no hay piso en el
## medio, y la penalización vertical sola lo apagaba igual. Eso es una mejora, no
## una regresión — el mapa suena como se ve.
static func muffle_db(context: Node, at: Vector2) -> float:
	return minf(vertical_db(context, at), -OCCLUSION_MAX_DB * occlusion(context, at))


## Si este proceso tiene con qué sonar.
##
## [b]La guardia va acá y no en cada quien llama, y eso es lo que la hace cierta.[/b]
## Un servidor dedicado resuelve impactos y pasos igual que un cliente —es la misma
## simulación— así que la promesa de "no carga un solo byte de audio" no puede
## depender de qué señales se conectaron: se cumple en la puerta.
static func _audible() -> bool:
	return Presentation.extras()

