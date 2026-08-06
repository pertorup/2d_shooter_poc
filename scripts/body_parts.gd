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
	{"name": "Legs", "offset": Vector2(0, 17), "size": Vector2(20, 14), "shade": -0.25},
	{"name": "Torso", "offset": Vector2(0, -1), "size": Vector2(24, 22), "shade": 0.0},
	{"name": "Head", "offset": Vector2(0, -18), "size": Vector2(14, 12), "shade": 0.3},
]

## Tinte de cada parte del rig respecto del color del jugador. Positivo aclara,
## negativo oscurece. Las partes del fondo van más oscuras: es lo que da la
## sensación de profundidad sin tener dos juegos de arte.
const SHADES := {
	&"Head": 0.3,
	&"Torso": 0.0,
	&"FrontArm": -0.1,
	&"BackArm": -0.35,
	&"FrontLeg": -0.25,
	&"BackLeg": -0.4,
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
const ARM_OFFSET := Vector2(9, 0)
const ARM_SIZE := Vector2(16, 5)

## Dónde se engancha el arma, medido desde el hombro.
const GRIP := Vector2(17, 0)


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

## Torso: es la única parte que no cuelga de una articulación. Su ancla es el
## centro, como en la silueta.
const TORSO_OFFSET := Vector2(0, -1)
const TORSO_SIZE := Vector2(24, 22)

## Cuello. Borde de arriba del torso: la cabeza cuelga desde ahí hacia arriba,
## así que su ancla es (0.5, 0) y su centro cae justo en HEAD_OFFSET.
const NECK := Vector2(0, -12)

## Cuánto puede girar la cabeza. Es poco a propósito: la cabeza acompaña el
## apuntado, no lo sigue. Con más grados un tiro recto arriba deja al personaje
## mirando al cielo, que en un plataformero se lee como un bug de animación.
const HEAD_MAX_TILT_DEGREES: float = 22.0

## Caderas. Borde de abajo del torso. Las dos piernas de 9 de ancho separadas
## 11 cubren de -10 a +10: los mismos 20 que la franja "Legs" de la silueta.
const HIP_FRONT := Vector2(5.5, 10)
const HIP_BACK := Vector2(-5.5, 10)
const LEG_SIZE := Vector2(9, 14)

## Hombro del brazo de apoyo, el que no sostiene el arma. Va detrás del torso,
## un poco corrido hacia atrás respecto del otro.
const BACK_SHOULDER := Vector2(-3, -4)
const BACK_ARM_SIZE := Vector2(14, 5)

## Pose de reposo del brazo de apoyo, en grados desde el horizontal hacia
## adelante-abajo. Sin esto quedaría en cruz.
const BACK_ARM_REST_DEGREES: float = 70.0

## Dónde nace el brazo del arma, medido desde SHOULDER. El pivote se queda en
## SHOULDER —ahí es donde gira— y el dibujo arranca 1 px más adelante, que es lo
## que hace que la mano caiga en GRIP.
const ARM_ROOT := Vector2(1, 0)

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
const ANCHORS := {
	# Cuelga del cuello hacia arriba: el ancla es su borde de abajo.
	&"Head": Vector2(0.5, 1.0),
	# No cuelga de nada; se ancla por el centro, igual que en la silueta.
	&"Torso": Vector2(0.5, 0.5),
	# Salen del hombro hacia adelante: el ancla es su borde izquierdo.
	&"FrontArm": Vector2(0.0, 0.5),
	&"BackArm": Vector2(0.0, 0.5),
	# Cuelgan de la cadera hacia abajo: el ancla es su borde de arriba.
	&"FrontLeg": Vector2(0.5, 0.0),
	&"BackLeg": Vector2(0.5, 0.0),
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

const Z_ORDER := {
	&"BackSlot": -4,
	&"BackArmPivot": -3,
	&"BackLegPivot": -2,
	&"Torso": 0,
	&"FrontLegPivot": 1,
	&"HeadPivot": 2,
	&"WeaponPivot": 3,
	&"Effects": 10,
}
