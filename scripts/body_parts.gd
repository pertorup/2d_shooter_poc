extends RefCounted
## Geometría del personaje, en coordenadas locales con el origen en el centro
## del cuerpo (el mismo que usa el CharacterBody2D).
##
## Este archivo es la única fuente de verdad: lo consume tanto el armado visual
## (player_rig.gd) como la detección de impactos (player.gd). Si el dibujo y el
## hitbox se definieran por separado, cualquier retoque de arte los haría
## divergir y quedaría una cabeza que se ve en un lugar y se golpea en otro.
##
## Cuando lleguen los sprites, estos tamaños pasan a ser el recorte del
## spritesheet y los offsets siguen valiendo igual.

## El cuerpo entero mide 32x48, así que va de y=-24 a y=+24.
const BODY_SIZE := Vector2(32, 48)

## Silueta: las tres franjas que tienen que cubrir el cuerpo sin huecos ni
## desbordes. Cabeza -24..-12, torso -12..+10, piernas +10..+24.
##
## No es la lista de nodos del rig —el rig parte las piernas en dos y agrega
## brazos— sino el **contrato con el hitbox**: es lo que verifica
## check_geometry.gd. Las partes del rig se acomodan adentro de estas franjas
## (ver la sección de articulaciones más abajo), así que mientras esto se
## cumpla, todo lo que se ve es golpeable y todo lo golpeable se ve.
const PARTS: Array[Dictionary] = [
	{"name": "Legs", "offset": Vector2(0, 17), "size": Vector2(18, 14), "shade": -0.25},
	{"name": "Torso", "offset": Vector2(0, -1), "size": Vector2(20, 22), "shade": 0.0},
	{"name": "Head", "offset": Vector2(0, -18), "size": Vector2(14, 12), "shade": 0.3},
]

## Tinte de cada parte del rig respecto del color del jugador. Positivo aclara,
## negativo oscurece. Las partes del fondo van más oscuras: es lo que da la
## sensación de profundidad sin tener dos juegos de arte.
## Los miembros van en dos segmentos, y el de abajo va un punto más oscuro que el
## de arriba: es lo que hace que la rodilla y el codo se lean como una
## articulación y no como una mancha del mismo color.
const SHADES := {
	&"Head": 0.3,
	&"Torso": 0.0,
	&"FrontArm": -0.2,
	&"FrontForearm": -0.28,
	# El brazo de apoyo va más oscuro que la pierna de atrás, y no por gusto: es el
	# único miembro que se mueve **por delante y por encima del torso**, y ahí un
	# tinte parecido lo hace desaparecer contra el cuerpo. Se vio recargando, que es
	# justo cuando ese brazo tiene toda la animación encima: la mano iba al cinturón
	# y a la boca del cargador y el gesto no se leía.
	&"BackArm": -0.52,
	&"BackForearm": -0.6,
	&"FrontLeg": -0.25,
	&"FrontShin": -0.32,
	&"FrontFoot": -0.42,
	&"BackLeg": -0.4,
	&"BackShin": -0.47,
	&"BackFoot": -0.55,
}

## Alto del cuerpo agachado. El personaje se achata **contra el piso**: los pies
## se quedan donde estaban y lo que baja es la cabeza. Es lo que hace que
## agacharse sirva para esquivar un tiro alto sin moverse.
const CROUCH_HEIGHT: float = 30.0

## Cuánto se comprime en vertical y cuánto hay que bajar el centro para que la
## planta de los pies no se mueva. Derivados de las dos medidas de arriba: el 48
## es BODY_SIZE.y, que no se puede leer en una constante.
const CROUCH_SQUASH: float = CROUCH_HEIGHT / 48.0
const CROUCH_DROP: float = (48.0 - CROUCH_HEIGHT) * 0.5


## Dónde queda un punto del cuerpo al agacharse.
##
## Es la única definición de la deformación: la usan el dibujo (para bajar el
## hombro y el brazo) y los hitboxes (para bajar la cabeza). Si cada uno la
## calculara por su lado, agachado se vería la cabeza en un lugar y se golpearía
## en otro.
static func crouched_point(point: Vector2) -> Vector2:
	return Vector2(point.x, point.y * CROUCH_SQUASH + CROUCH_DROP)


## Zona de headshot. Es deliberadamente angosta —14 de ancho contra 32 del
## cuerpo— para que acertarla cueste: son unos 170 px² sobre 1536 del total,
## alrededor del 11% de la silueta.
const HEAD_OFFSET := Vector2(0, -18)
const HEAD_SIZE := Vector2(14, 12)

## Hombro desde el que sale el brazo que sostiene el arma.
const SHOULDER := Vector2(2, -4)

## Dónde se engancha el arma, medido desde el hombro.
const GRIP := Vector2(17, 0)

## Dónde apoya la mano de atrás sobre el arma, medido desde el hombro del arma.
##
## [b]Es lo que hace que el personaje sostenga el arma con las dos manos.[/b] El
## brazo de apoyo no tiene una pose propia: se resuelve por IK hacia este punto,
## así que acompaña el apuntado solo y queda siempre sobre el guardamanos. Está
## adelante del codo del brazo del arma para que los dos brazos no se superpongan.
const FOREGRIP: float = 11.0


# ---------------------------------------------------------------------------
# Puntos de recarga
#
# Dónde va la mano de apoyo en cada etapa de una recarga. Están acá, al lado de
# GRIP y FOREGRIP, porque son la misma clase de dato: adónde tiene que llegar una
# mano. La diferencia es que estos **no siguen el apuntado**.
#
# Es una decisión, no una simplificación. El guardamanos está sobre el arma y por
# lo tanto gira con ella; el cargador de repuesto está en el cinturón del
# personaje y se queda quieto aunque el caño apunte al cielo. Además, durante la
# recarga el arma está bajada a una posición casi fija (ver reload_choreography.gd),
# así que un punto fijo en el cuerpo cae donde tiene que caer sin depender del aim.
#
# [b]Todos tienen que quedar dentro del alcance del brazo de apoyo[/b], que son
# UPPER_ARM_LENGTH + FOREARM_LENGTH = 17,2 px medidos desde BACK_SHOULDER. Un
# punto más lejos no rompe nada —LimbIK lo recorta— pero el brazo queda estirado
# y clavado, y la etapa se deja de leer.
# ---------------------------------------------------------------------------

## Boca del cargador, abajo del arma bajada. Es donde la mano saca el cargador
## vacío y mete el nuevo.
const MAG_WELL := Vector2(12, 2)

## Cinturón: de acá salen los cargadores y los cartuchos. Bien abajo y pegado al
## cuerpo, que es lo que hace legible el gesto de ir a buscar munición.
const POUCH := Vector2(2, 10)

## Palanca de carga, atrás y arriba del arma. Es el gesto de montar: corredera de
## la pistola, cerrojo del rifle.
const CHARGE_HANDLE := Vector2(9, -8)

## Portilla de carga de la escopeta, donde entra cada cartucho. Casi el mismo
## lugar que MAG_WELL —las dos son "abajo del receptor"— pero un punto aparte
## porque son gestos distintos y van a querer separarse.
const LOADING_PORT := Vector2(11, 3)

## Las dos posiciones del bombeo de la escopeta: atrás y adelante.
const PUMP_BACK := Vector2(9, -2)
const PUMP_FORWARD := Vector2(14, -4)

## Boca del tubo del lanzacohetes, atrás del hombro. Es por donde entra el cohete.
const TUBE_MOUTH := Vector2(3, -7)


# ---------------------------------------------------------------------------
# Articulaciones del rig
#
# Cada una es el punto **exacto por el que gira** la parte que cuelga de ella, en
# el mismo sistema de coordenadas que todo lo de arriba. Están acá y no en la
# escena para que la escena sea preview y esta sea la verdad: player_rig.gd las
# escribe sobre los nodos al arrancar, así que mover una articulación es editar
# un número acá y nada más.
#
# Las medidas del rig no se inventan: se derivan de la silueta de PARTS. El
# cuello es el borde de arriba del torso, las caderas el de abajo, y las dos
# piernas juntas miden el mismo ancho que la franja "Legs". Un cambio de arte
# que respete PARTS no puede desalinear el rig.
# ---------------------------------------------------------------------------

## Torso. Cuelga del cuello y baja hasta la cintura, así que se mide como los
## miembros: (largo, ancho) desde el cuello. Los 22 de largo son exactamente la
## franja de la silueta —del cuello en -12 a la cadera en +10— y los 20 de ancho su
## parte más gruesa.
##
## [b]Va afinado hacia abajo, y por eso es un segmento y no un rectángulo.[/b] Ancho
## en los hombros y angosto en la cintura es la diferencia entre una silueta de
## personaje y una caja con miembros pegados; es también lo que hace que las piernas
## flacas no se vean como palitos clavados en un cajón. El afinado lo pone
## [member LimbSegment.taper] y no toca la silueta: lo que verifica check_geometry.gd
## es el ancho máximo, que sigue siendo 20.
const TORSO_OFFSET := Vector2(0, -1)
const TORSO_SIZE := Vector2(22, 20)
const TORSO_TAPER: float = 0.82

## Y con las puntas casi rectas: en una parte de 20 de ancho, una punta redonda
## sobresale 10 px. Ver [member LimbSegment.cap].
const TORSO_CAP: float = 0.22

## Cuello. Borde de arriba del torso: la cabeza cuelga desde ahí hacia arriba,
## así que su ancla es (0.5, 0) y su centro cae justo en HEAD_OFFSET.
const NECK := Vector2(0, -12)

## Cuánto puede girar la cabeza siguiendo el apuntado.
##
## [b]Sigue siendo un tope y no un seguimiento libre.[/b] El personaje gira la
## cabeza hacia donde apunta el mouse —el lado sale del espejado del cuerpo y la
## inclinación de acá— pero con 90° un tiro recto arriba lo deja mirando al cielo
## con el cuello quebrado, que en un plataformero se lee como un bug de animación.
## 28° es lo máximo que se puede pedir sin que el cuello se separe del torso: la
## cabeza es un rectángulo de 14x12 anclado en el cuello.
const HEAD_MAX_TILT_DEGREES: float = 28.0

## Caderas. Borde de abajo del torso. Las dos piernas de 6 de ancho separadas 12
## cubren de -9 a +9: los mismos 18 que la franja "Legs" de la silueta.
##
## Más angostas y más separadas que antes (eran 9 de ancho a ±5.5): dos bloques de
## 9 pegados se leen como un pantalón, dos segmentos de 6 con una rodilla en el
## medio se leen como piernas. El ancho total de la silueta no cambia de forma
## arbitraria — sigue derivándose de PARTS, que es lo que verifica check_rig.
const HIP_FRONT := Vector2(6, 10)
const HIP_BACK := Vector2(-6, 10)

## [b]Los dos segmentos de la pierna suman un pelo más que el alcance en reposo.[/b]
## 7.1 + 7.1 = 14.2 contra los 14 que hay de la cadera a la planta del pie, así que
## parado la rodilla queda con unos 10° de flexión en vez de perfectamente
## estirada. Eso no es un detalle estético: con los dos segmentos exactamente
## estirados la IK queda en una singularidad y la rodilla decide su lado por el
## error de punto flotante, o sea que tiembla.
const THIGH_LENGTH: float = 7.1
const SHIN_LENGTH: float = 7.1

## Largo x ancho de cada segmento. El de abajo es más flaco que el de arriba, que
## es lo que le da forma de pierna a algo que sigue siendo geometría.
const THIGH_SIZE := Vector2(THIGH_LENGTH, 6.0)
const SHIN_SIZE := Vector2(SHIN_LENGTH, 5.0)
const FOOT_SIZE := Vector2(5.0, 2.6)

## De la cadera a la planta del pie, parado. Es el alcance que la IK tiene que
## resolver en reposo, y de acá sale también la altura del ciclo de carrera.
const LEG_REACH: float = 14.0

## Hombro del brazo de apoyo, el que no sostiene el arma. Va detrás del torso,
## un poco corrido hacia atrás respecto del otro.
const BACK_SHOULDER := Vector2(-3, -4)

## Igual que la pierna: dos segmentos que suman un poco más que la distancia al
## puño (17), así el codo siempre tiene para dónde doblar.
##
## [b]Ese "un poco" es todo.[/b] Con 9,2 + 9,2 = 18,4 contra 17, el codo tiene que
## doblar 23° para que la mano llegue al arma, y el brazo entero queda hecho una V
## metida adentro del torso: se ve en la vista previa como si el arma flotara al
## lado del cuerpo. Con 17,2 el codo dobla 10° y el brazo queda casi derecho,
## sosteniendo el arma hacia adelante — que es la pose que uno espera.
const UPPER_ARM_LENGTH: float = 8.6
const FOREARM_LENGTH: float = 8.6

const UPPER_ARM_SIZE := Vector2(UPPER_ARM_LENGTH, 5.0)
const FOREARM_SIZE := Vector2(FOREARM_LENGTH, 4.2)

## Para qué lado dobla cada articulación del medio.
##
## [b]Es un dato del cuerpo y no del movimiento[/b], y por eso vive acá: una rodilla
## dobla siempre para atrás y un codo siempre para adelante, esté el pie donde esté.
## Con el signo al revés el personaje camina con las rodillas invertidas, que es un
## error que se ve al instante pero solo si uno lo está mirando.
const KNEE_BEND: float = 1.0
const ELBOW_BEND: float = -1.0

## Cintura: por dónde se vuelca el torso al correr. Es el borde de abajo del torso,
## o sea la altura de las caderas — un torso que se inclina desde el centro del
## cuerpo se hunde en las piernas.
const WAIST := Vector2(0, 8)

## Espalda: mochila, jetpack, tanque. Detrás del torso y a la altura del pecho.
const BACK_ANCHOR := Vector2(-10, -4)

## Planta de los pies. Es de donde salen el polvo al caer y las pisadas.
const FEET := Vector2(0, 24)


## Qué punto del rectángulo de cada parte queda sobre su articulación, en
## coordenadas normalizadas. Ver [member BodyPart.anchor].
##
## Está acá y no solo en la escena porque un ancla mal puesta es el error más
## caro de esta arquitectura y el más difícil de ver: la parte se dibuja del
## tamaño correcto, en el lado correcto, y **crece para el lado equivocado**.
## Con la cabeza anclada arriba en vez de abajo, el personaje se ve entero y la
## cabeza queda pisando el torso, 12 px abajo de donde el hitbox de headshot la
## busca. Se encontró así, con una prueba, y no a ojo.
## [b]Todos los segmentos de miembro se anclan igual: (0, 0.5).[/b] Un hueso apunta
## a lo largo de su propio +X, así que el segmento nace en la articulación y crece
## hacia la siguiente, y el mismo número vale para un muslo, una pantorrilla, un
## brazo y un antebrazo. Antes las piernas se anclaban arriba (0.5, 0) y crecían
## hacia abajo porque no giraban: con articulaciones, "abajo" es solo el ángulo que
## la IK le da a la cadera.
const ANCHORS := {
	# Cuelga del cuello hacia arriba: el ancla es su borde de abajo.
	&"Head": Vector2(0.5, 1.0),
	# El torso también nace en el cuello y baja hasta la cintura, así que se ancla
	# como un segmento más.
	&"Torso": Vector2(0.0, 0.5),
	&"FrontArm": Vector2(0.0, 0.5),
	&"FrontForearm": Vector2(0.0, 0.5),
	&"BackArm": Vector2(0.0, 0.5),
	&"BackForearm": Vector2(0.0, 0.5),
	&"FrontLeg": Vector2(0.0, 0.5),
	&"FrontShin": Vector2(0.0, 0.5),
	&"FrontFoot": Vector2(0.0, 0.5),
	&"BackLeg": Vector2(0.0, 0.5),
	&"BackShin": Vector2(0.0, 0.5),
	&"BackFoot": Vector2(0.0, 0.5),
}


## Cuánto se afina cada parte hacia su punta, como fracción del ancho de la raíz.
## Ver [member LimbSegment.taper].
##
## Está acá y no solo en la escena por el mismo motivo que las anclas y los tintes:
## la escena es preview, esto es la verdad, y así se puede cambiar la silueta del
## personaje entero moviendo seis números en un archivo.
const TAPERS := {
	&"Torso": TORSO_TAPER,
	&"FrontArm": 0.86,
	&"BackArm": 0.86,
	&"FrontForearm": 0.78,
	&"BackForearm": 0.78,
	&"FrontLeg": 0.88,
	&"BackLeg": 0.88,
	&"FrontShin": 0.76,
	&"BackShin": 0.76,
	&"FrontFoot": 0.85,
	&"BackFoot": 0.85,
}


## Orden de dibujo dentro del rig, relativo al torso.
##
## Un shooter de perfil no tiene brazo izquierdo y brazo derecho: tiene brazo de
## adelante y brazo de atrás, y cuál es cuál depende de para dónde mira. Por eso
## las partes se llaman Front/Back y no Left/Right, y por eso el orden se decide
## una vez acá en vez de rehacerse en cada espejado.
##
## [b]El nodo Rig lleva z_index = RIG_Z_BASE para que estos números nunca den
## negativo en absoluto.[/b] En Godot el z_index de un hijo se suma al del
## padre, así que un -4 acá sin base es un -4 contra el mundo entero: el brazo de
## atrás y la mochila desaparecerían detrás del escenario, no detrás del torso.
## Es un error que solo se ve cuando hay algo dibujado atrás, o sea nunca
## mientras se prueba el personaje solo.
## Cuánto se levanta todo el rig para que la parte más de atrás (-4) siga
## quedando por encima del escenario.
const RIG_Z_BASE: int = 5

## El arma queda **entre** los dos brazos: el de atrás por detrás (-3) y el de
## adelante por delante (4). Es lo que hace que se lea que la está agarrando con
## las dos manos y no que la tiene apoyada encima.
const Z_ORDER := {
	&"BackSlot": -4,
	&"BackShoulder": -3,
	&"BackHip": -2,
	&"ChestPivot": 0,
	&"FrontHip": 1,
	&"HeadPivot": 2,
	&"WeaponPivot": 3,
	&"FrontShoulder": 4,
	&"Effects": 10,
}
