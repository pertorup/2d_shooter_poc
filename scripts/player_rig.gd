class_name PlayerRig
extends Node2D
## Armado visual del personaje, por partes.
##
## Este script **ya no construye la jerarquía: la maneja.** Los nodos viven en
## player_rig.tscn, donde se ven, se editan y se le pueden enganchar
## AnimationPlayer o AnimationTree sin tocar código. Acá solo queda lo que un
## animador no puede resolver: qué lado mira el personaje, hacia dónde apunta el
## brazo y qué arma tiene en la mano.
##
## Es presentación pura: vive bajo Visuals, que absorbe las correcciones de red.
## La simulación —colisión, hitboxes, origen de las balas— no pasa por acá y no
## puede depender de nada de este archivo.
##
## [b]Las tres reglas de la jerarquía[/b]
##
## 1. [b]Los pivotes rotan; las hojas escalan.[/b] Un [RigPivot] nunca lleva
##    escala, porque le deformaría el arma a la mano y el casco a la cabeza. El
##    estiramiento del placeholder es asunto de cada [BodyPart].
## 2. [b]El espejado es uno solo[/b], en BodyRoot. Antes el brazo colgaba fuera
##    del cuerpo para no espejarse, y había que re-espejarle el hombro a mano en
##    cada cambio de pose. Ahora vive adentro y compensa con un ángulo
##    (ver [method RigPivot.aim_at]).
## 3. [b]El agachado vive en Posture, no en BodyRoot[/b], porque el brazo del
##    arma no se achata: el arma no cambia de tamaño al agacharse.
##
## [b]Qué se anima desde dónde[/b]
##
## Todo lo que se ve sale del estado de la simulación: apuntado, lado, postura,
## velocidad y contacto con el piso. No hay AnimationPlayer y no es por falta de
## ganas — es la única forma de que un rival se mueva igual en todas las pantallas
## **sin replicar un solo dato de animación**. La velocidad y la posición ya viajan
## porque la simulación las necesita; derivar la pose de ellas sale gratis, y un
## AnimationPlayer habría necesitado que alguien mandara en qué estado y en qué
## cuadro está cada personaje.
##
## Eso no significa que la pose esté escrita acá. Las dos cuentas que la definen
## viven en archivos de aritmética pura —[Locomotion] para el ciclo y [LimbIK] para
## las articulaciones— por el mismo motivo que el retroceso y el daño de área: así
## se pueden probar en headless (check_locomotion.gd) en vez de mirarlas y opinar.
## Acá queda solo el cableado: qué hueso recibe qué ángulo.
##
## [b]El esqueleto son dos [Skeleton2D], y la división tiene un motivo.[/b] Las
## piernas cuelgan de Posture, así que se achatan al agacharse igual que el torso y
## la cabeza —es lo que mantiene el dibujo pegado al hitbox—. Los brazos cuelgan de
## BodyRoot, fuera del achatado, porque sostienen el arma y el arma no cambia de
## tamaño al agacharse. Es la misma razón por la que WeaponPivot ya vivía afuera.

const Parts := preload("res://scripts/body_parts.gd")
const Choreo := preload("res://scripts/reload_choreography.gd")
const Kit := preload("res://scripts/arte/kit.gd")
const Figura := preload("res://scripts/arte/figura.gd")

## Un golpe de la recarga: el cargador que sale, el que entra, la corredera, el
## bombeo. Ver [ReloadChoreography].
##
## [b]El rig avisa, no actúa.[/b] Un cargador que cae al piso se queda en el
## mundo y no colgado del personaje —igual que un casquillo— así que quien lo
## instancia es el personaje (ver `Player._on_reload_beat`), que es el que sabe
## dónde vive lo que se queda en el escenario. Acá está el reloj de la animación,
## que es lo único que sabe cuándo ocurre cada golpe.
##
## Sale para todos los personajes y no solo para el propio: ver la recarga de un
## rival es información de tiroteo, igual que su fogonazo. Cuando haya sonido, es
## esta señal la que lo dispara y no hay que tocar nada de la pose.
signal reload_beat(beat: StringName)

## Un pie que toca el piso.
##
## [b]Sale del ciclo de paso, no de un temporizador.[/b] La fase 0 y la fase 0,5 son
## los dos momentos de doble apoyo del ciclo —un pie bien adelante y el otro bien
## atrás, ver [method Locomotion.running]— o sea que son exactamente cuándo un pie
## está apoyado. Un reloj aparte se desfasaría del dibujo en cuanto el personaje
## acelera o frena, y se escucharía la pisada separada de la pierna.
##
## Como la fase se integra de la velocidad replicada, esto ocurre en el mismo
## instante en todas las máquinas y para todos los personajes, sin replicar nada. Es
## el mismo argumento que la pose entera.
signal footstep()

## Con cuánta rapidez entra y sale la pose de recarga, en unidades de peso por
## segundo. Entrar es más rápido que salir: el arma se baja de golpe —es un
## movimiento decidido— y volver a la mira es un acomodarse.
const RELOAD_ATTACK: float = 16.0
const RELOAD_RELEASE: float = 7.0

## Hacia dónde se acerca el arma al cuerpo durante la recarga, en el espacio del
## cuerpo (+X es adelante). Atrás y un poco abajo: es el gesto de descolgarla de la
## mira, no de bajarla como una palanca.
const RELOAD_PULL_DIR := Vector2(-0.94, 0.34)

## Cuánto tiene que caer el progreso para tomarlo como una etapa nueva y no como
## una corrección. Solo pasa cargando de a una bala, donde cada bala reinicia el
## ciclo: media etapa es de sobra —una corrección nunca es tan grande— y no puede
## confundirse con el reloj local yendo unos ticks adelante.
const RELOAD_STAGE_RESET: float = 0.5

## Última orientación horizontal. Se guarda porque apuntando recto arriba o
## abajo el aim no dice para qué lado mirar, y hay que conservar la anterior.
##
## No se replica: todos los peers reciben la misma secuencia de aim y derivan la
## misma orientación. Un peer que entra justo mientras otro apunta a la vertical
## puede arrancar mirando al lado contrario hasta el siguiente cambio, y eso es
## aceptable — es un espejado del dibujo, no afecta la simulación.
var _facing: int = AimFacing.RIGHT

## Postura actual. La decide la simulación; acá solo se dibuja.
var _crouched: bool = false

## Último aim recibido. Se guarda porque la cabeza y el brazo hay que volver a
## escribirlos cuando cambia la postura, y para entonces el aim ya no llega.
var _aim: Vector2 = Vector2.RIGHT

## Desvío del arma por retroceso, en radianes. Se guarda por el mismo motivo que
## el aim, y se aplica en el mismo lugar.
var _recoil: float = 0.0

# ---------------------------------------------------------------------------
# Recarga
#
# [b]El reloj de la animación es local y por cuadro; el de la simulación es
# autoritativo y por tick.[/b] Los dos existen y no es redundancia: la recarga
# avanza de a ticks enteros en todas las máquinas —es lo que hace que dos
# pantallas lleguen al mismo cargador— pero una pose que solo se actualiza 60
# veces por segundo se ve a escalones a 144 Hz, y los golpes secos de la
# coreografía duran menos que dos ticks.
#
# Así que el rig integra su propio progreso por cuadro y el tick lo corrige. Es
# exactamente lo mismo que ya hace `_phase` con el ciclo de paso, y por el mismo
# motivo.
# ---------------------------------------------------------------------------

## Si la simulación dice que está recargando, y cuánto de la etapa en curso pasó.
var _reloading: bool = false
var _reload_progress: float = 0.0

## Cuánto avanza el progreso por segundo, y cuánto dura la etapa. Lo segundo se
## guarda porque la coreografía necesita segundos de verdad para que un chasquido
## dure lo mismo en la pistola y en el lanzacohetes.
var _reload_rate: float = 0.0
var _reload_stage_seconds: float = 1.0

## Cuánto pesa la pose de recarga, en [0, 1].
##
## [b]No es un booleano, y eso es lo que evita el salto.[/b] Disparar corta la
## recarga en el mismo tick (ver WeaponState.note_fire), así que con la escopeta
## el arma pasa de estar abajo cargando a tener que estar en la mira de un cuadro
## al otro. Con un peso que sube y baja, vuelve a la mira en un instante corto pero
## visible, que es lo que se lee como que el personaje la levantó.
var _reload_weight: float = 0.0

## Coreografía de la etapa en curso y los números del arma que la escalan.
var _reload_style: StringName = &""
var _reload_dip: float = 0.0
var _reload_pull: float = 0.0

## Hasta dónde ya se avisaron los golpes. Arranca negativo para que el golpe que
## está en 0.0 —el cargador saliendo— también salga.
var _beat_cursor: float = -1.0

## Dónde va la mano de apoyo por la recarga y cuánto pesa contra el guardamanos.
var _reload_hand: Vector2 = Vector2.ZERO
var _reload_hand_weight: float = 0.0

## Golpe de un arma de mano: hace cuánto arrancó y cuánto dura. Con duración 0 el arma no
## se revolea, tiembla: es la motosierra.
var _melee: bool = false
var _swing_age: float = 100.0
var _swing_seconds: float = 0.0

## La pose de recarga de este cuadro. Se reescribe, igual que `_pose`.
var _motion := Choreo.Motion.new()

## Si está trepando una escalera, y en qué punto del ciclo.
##
## El ciclo sale de la altura del personaje y no de un reloj: así todas las
## máquinas dibujan la misma pose para la misma posición, sin replicar nada, y
## además queda atado al movimiento real — parado en la escalera el ciclo se
## detiene solo, que es exactamente lo que tiene que pasar.
var _climbing: bool = false
var _climb_phase: float = 0.0

## Color del equipo, para poder reaplicarlo al cambiar de skin.
var _tint: Color = Color.WHITE

var _skin: PlayerSkin = null

## Velocidad, contacto con el piso y tope de velocidad, tal como los ve la
## simulación. De estos tres sale toda la locomoción.
var _velocity: Vector2 = Vector2.ZERO
var _grounded: bool = true
var _top_speed: float = 420.0

## Fase del ciclo de paso, en vueltas [0, 1).
##
## Se **integra a partir de la velocidad**, no se saca del reloj. Es lo que hace
## que las piernas se detengan en el mismo instante en que el personaje frena, que
## un rival corra igual en todas las pantallas sin replicar animación, y que
## acelerar o frenar no produzca saltos de fase: la velocidad es continua, y la
## posición —que sería la otra opción— pega saltos cada vez que llega una
## corrección del servidor.
var _phase: float = 0.0

## Aterrizaje en curso: hace cuánto y con cuánta velocidad se tocó el piso.
var _landing_age: float = Locomotion.LANDING_TIME
var _landing_impact: float = 0.0

## La pose de este cuadro. Se crea una sola vez por rig y se reescribe: ver
## [Locomotion.Pose].
var _pose := Locomotion.Pose.new()

## Cuánto está desplazado el esqueleto de los brazos respecto de la geometría de
## body_parts.gd: el achatado del agachado más el hundimiento del paso.
##
## Los objetivos de la IK **no** lo necesitan —van medidos desde el hombro, y el
## desplazamiento del esqueleto ya los lleva— pero sí lo necesita cualquiera que
## quiera saber dónde cayó una mano en el mundo, que es de donde tiene que salir
## el cargador que se suelta.
var _hand_offset: Vector2 = Vector2.ZERO

@onready var _body_root: Node2D = $BodyRoot
@onready var _posture: Node2D = $BodyRoot/Posture
@onready var _weapon_pivot: RigPivot = $BodyRoot/WeaponPivot
@onready var _head_pivot: RigPivot = $BodyRoot/Posture/HeadPivot
@onready var _chest_pivot: RigPivot = $BodyRoot/Posture/ChestPivot
@onready var _weapon_holder: RigSlot = $BodyRoot/WeaponPivot/WeaponHolder
@onready var _muzzle_point: Marker2D = $BodyRoot/WeaponPivot/WeaponHolder/MuzzlePoint
@onready var _effects: Node2D = $Effects

## Los dos esqueletos y sus articulaciones. Se buscan una vez: la pose se escribe
## una vez por tick y por personaje, y `find_child` ahí sería recorrer el árbol
## sesenta veces por segundo por cada jugador de la partida.
@onready var _leg_skeleton: Skeleton2D = $BodyRoot/Posture/LegSkeleton
@onready var _arm_skeleton: Skeleton2D = $BodyRoot/ArmSkeleton

@onready var _front_hip: Bone2D = $BodyRoot/Posture/LegSkeleton/FrontHip
@onready var _front_knee: Bone2D = $BodyRoot/Posture/LegSkeleton/FrontHip/FrontKnee
@onready var _front_ankle: Bone2D = $BodyRoot/Posture/LegSkeleton/FrontHip/FrontKnee/FrontAnkle
@onready var _back_hip: Bone2D = $BodyRoot/Posture/LegSkeleton/BackHip
@onready var _back_knee: Bone2D = $BodyRoot/Posture/LegSkeleton/BackHip/BackKnee
@onready var _back_ankle: Bone2D = $BodyRoot/Posture/LegSkeleton/BackHip/BackKnee/BackAnkle

@onready var _front_shoulder: Bone2D = $BodyRoot/ArmSkeleton/FrontShoulder
@onready var _front_elbow: Bone2D = $BodyRoot/ArmSkeleton/FrontShoulder/FrontElbow
@onready var _back_shoulder: Bone2D = $BodyRoot/ArmSkeleton/BackShoulder
@onready var _back_elbow: Bone2D = $BodyRoot/ArmSkeleton/BackShoulder/BackElbow

## Todas las partes dibujables, por nombre de nodo. Se arma recorriendo el árbol
## en vez de listarlas: agregar una parte a la escena es agregarla al sistema,
## sin registrarla en ningún lado.
var _parts: Dictionary = {}

## Todos los enganches, por slot_id. Misma idea.
var _slots: Dictionary = {}

## Placeholder del arma, mientras no haya escenas de arma con arte propio.
var _weapon_placeholder: BodyPart = null

## El dibujo del personaje, o null donde no hay a quién mostrárselo.
var _figura: Figura = null


## Blanco de 1x1 para dibujos provisorios. Sigue acá, y no en [BodyPart], porque
## lo usa death_burst.gd, que no tiene nada que ver con el rig.
static func blank_texture() -> ImageTexture:
	return BodyPart.blank_texture()


func _ready() -> void:
	_collect(self)
	_apply_geometry()

	# El arma arranca como un rectángulo colgado del puño. Cuando haya escenas de
	# arma con arte propio, set_weapon() las instancia en el mismo slot y este
	# placeholder desaparece sin que cambie nada más.
	_weapon_placeholder = BodyPart.new()
	_weapon_placeholder.name = "WeaponPlaceholder"
	_weapon_placeholder.anchor = Vector2(0.0, 0.5)
	_weapon_placeholder.tintable = false
	_weapon_holder.attach_node(_weapon_placeholder)

	if Kit.enabled():
		_figura = Figura.new()
		add_child(_figura)
		_figura.setup(_parts, _weapon_placeholder)

	# El ciclo de paso solo tiene sentido donde hay pantalla. En un servidor
	# dedicado el rig existe —el personaje es la misma escena en todas las
	# máquinas— pero no se dibuja, y resolver cuatro IK por jugador y por cuadro
	# ahí sería gastar la CPU que justamente anda escasa.
	# Sin nadie mirando, el ciclo de paso y la IK de la pose son puro costo: son la
	# parte más cara de este archivo y corren por cuadro y por personaje. Ver
	# [Presentation] — la pregunta no es si hay pantalla, es si hay alguien.
	set_process(Presentation.enabled())

	_apply_pose()


## Recorre el árbol una vez y se queda con lo que sabe manejar.
func _collect(node: Node) -> void:
	for child in node.get_children():
		if child is BodyPart:
			_parts[StringName(child.name)] = child
		elif child is RigSlot and child.slot_id != &"":
			_slots[child.slot_id] = child

		_collect(child)


## Escribe sobre los nodos la geometría de body_parts.gd.
##
## La escena trae los mismos números para que se vea bien en el editor, pero la
## verdad es el .gd: de ahí salen también los hitboxes y la deformación al
## agacharse. Sin este paso serían dos fuentes que se pueden desincronizar, y el
## síntoma —una cabeza que se ve en un lugar y se golpea en otro— es de los que
## no se notan hasta que alguien se queja de que no le pegó un tiro claro.
func _apply_geometry() -> void:
	_place(&"HeadPivot", Parts.NECK)
	# El torso se vuelca desde la cintura pero **nace en el cuello**: es un segmento
	# que baja de uno al otro, así que su posición es la del cuello medida desde la
	# cintura, que es su padre.
	_place(&"ChestPivot", Parts.WAIST)
	_place(&"Torso", Parts.NECK - Parts.WAIST)
	_place(&"BackSlot", Parts.BACK_ANCHOR)

	# Articulaciones. Cada una en el punto exacto por el que gira lo que le cuelga,
	# y las del medio a la distancia que mide el segmento de arriba: si el codo no
	# está a UPPER_ARM_LENGTH del hombro, la IK resuelve para un brazo que no es el
	# que se dibuja y la mano no llega al arma.
	_place(&"FrontHip", Parts.HIP_FRONT)
	_place(&"BackHip", Parts.HIP_BACK)
	_place(&"FrontKnee", Vector2(Parts.THIGH_LENGTH, 0.0))
	_place(&"BackKnee", Vector2(Parts.THIGH_LENGTH, 0.0))
	_place(&"FrontAnkle", Vector2(Parts.SHIN_LENGTH, 0.0))
	_place(&"BackAnkle", Vector2(Parts.SHIN_LENGTH, 0.0))

	_place(&"FrontShoulder", Parts.SHOULDER)
	_place(&"BackShoulder", Parts.BACK_SHOULDER)
	_place(&"FrontElbow", Vector2(Parts.UPPER_ARM_LENGTH, 0.0))
	_place(&"BackElbow", Vector2(Parts.UPPER_ARM_LENGTH, 0.0))

	_place(&"WeaponPivot", Parts.SHOULDER)

	_resize(&"Head", Parts.HEAD_SIZE)
	_resize(&"Torso", Parts.TORSO_SIZE)
	_resize(&"FrontLeg", Parts.THIGH_SIZE)
	_resize(&"BackLeg", Parts.THIGH_SIZE)
	_resize(&"FrontShin", Parts.SHIN_SIZE)
	_resize(&"BackShin", Parts.SHIN_SIZE)
	_resize(&"FrontFoot", Parts.FOOT_SIZE)
	_resize(&"BackFoot", Parts.FOOT_SIZE)
	_resize(&"FrontArm", Parts.UPPER_ARM_SIZE)
	_resize(&"BackArm", Parts.UPPER_ARM_SIZE)
	_resize(&"FrontForearm", Parts.FOREARM_SIZE)
	_resize(&"BackForearm", Parts.FOREARM_SIZE)

	for part_name in _parts:
		var part: BodyPart = _parts[part_name]
		if Parts.ANCHORS.has(part_name):
			part.anchor = Parts.ANCHORS[part_name]
		if Parts.SHADES.has(part_name):
			part.shade = Parts.SHADES[part_name]
		# El afinado también sale de body_parts.gd: la escena es preview y el .gd es
		# la verdad, igual que con las anclas y los tintes.
		if part is LimbSegment and Parts.TAPERS.has(part_name):
			(part as LimbSegment).taper = Parts.TAPERS[part_name]

	# El torso es el único segmento con las puntas achatadas, y por eso va suelto en
	# vez de en una tabla: en los miembros la punta redonda **es** la articulación,
	# en una parte de 20 de ancho es una cúpula que tapa la cabeza.
	var torso: BodyPart = _parts.get(&"Torso")
	if torso is LimbSegment:
		(torso as LimbSegment).cap = Parts.TORSO_CAP

	_weapon_holder.position = Parts.GRIP

	var head_slot: RigSlot = _slots.get(&"head")
	if head_slot != null:
		# El sombrero se apoya en la coronilla, no en el cuello.
		head_slot.position = Vector2(0.0, -Parts.HEAD_SIZE.y)

	var feet: Marker2D = _effects.get_node_or_null("FeetPoint")
	if feet != null:
		feet.position = Parts.FEET

	# El orden de dibujo también sale de body_parts.gd. La base va en el nodo
	# raíz porque el z_index de un hijo se suma al del padre: sin ella, el -4 de
	# la mochila no la pone detrás del torso sino detrás del escenario.
	z_index = Parts.RIG_Z_BASE
	for node_name in Parts.Z_ORDER:
		var node := find_child(String(node_name), true, false) as Node2D
		if node != null:
			node.z_index = Parts.Z_ORDER[node_name]


## Cuánto se separa cada pie del travesaño y cuánto sube la mano libre al trepar.
##
## Los pies van bastante recogidos —11 de los 14 que da la pierna— porque trepando
## las rodillas están flexionadas: con los pies estirados el personaje se ve
## colgando de la escalera en vez de subiéndola.
const CLIMB_FOOT_REACH: float = 11.0
const CLIMB_FOOT_SWING: float = 3.2
const CLIMB_HAND_UP: float = 14.0
const CLIMB_HAND_SWING: float = 2.2


func _place(node_name: StringName, where: Vector2) -> void:
	var node := find_child(String(node_name), true, false) as Node2D
	if node != null:
		node.position = where


func _resize(part_name: StringName, size: Vector2) -> void:
	var part: BodyPart = _parts.get(part_name)
	if part != null:
		part.part_size = size


# ---------------------------------------------------------------------------
# Lo que llama el personaje. Esta es toda la superficie que ve player.gd, y no
# cambió al reorganizar la jerarquía: por eso reorganizarla no costó nada.
# ---------------------------------------------------------------------------

## Tiñe el personaje con el color del jugador. Cada parte se aclara u oscurece
## para que se distingan entre sí sin perder la identidad de color del peer.
func set_player_color(color: Color) -> void:
	_tint = color

	if _skin != null and not _skin.accepts_team_tint:
		return

	for part in _parts.values():
		(part as BodyPart).apply_tint(color)

	if _figura != null:
		_figura.set_tint(color)


## Mancha de sangre el dibujo alrededor de [param at], en coordenadas globales.
func stain(at: Vector2, radius: float) -> void:
	if _figura != null:
		_figura.stain(at, radius)


## Le saca la sangre de encima y la devuelve, o null si este proceso no dibuja.
func take_blood() -> RefCounted:
	return _figura.take_blood() if _figura != null else null


## La pose de este instante, parte por parte. Ver `Figura.snapshot`.
func snapshot() -> Array[Dictionary]:
	return _figura.snapshot() if _figura != null else [] as Array[Dictionary]


## Cambia el arma que se ve. El personaje no se toca.
##
## [param def] es una entrada del catálogo de armas (weapons.gd).
func set_weapon(def: Dictionary) -> void:
	if _weapon_placeholder == null:
		return

	# Los dos números que escalan la pose de recarga se guardan acá y no se
	# consultan por cuadro: el arma cambia cuando el jugador aprieta una tecla, la
	# pose se resuelve sesenta veces por segundo o más.
	_reload_dip = float(def.get("reload_dip_degrees", 0.0))
	_reload_pull = float(def.get("reload_pull", 0.0))

	# La que se revolea se lleva en alto; la motosierra, apuntando.
	_melee = bool(def.get("melee", false)) and int(def.get("swing_ticks", 0)) > 0
	_swing_age = 100.0

	var size: Vector2 = def.get("sprite_size", Vector2(16, 5))
	_weapon_placeholder.part_size = size
	_weapon_placeholder.self_modulate = def.get("sprite_color", Color.WHITE)
	if _figura != null:
		_figura.set_weapon_id(String(def.get("id", "")))

	# La punta del caño para el fogonazo. No es de donde sale la bala: eso lo
	# decide el nodo Weapon, que es simulación y vive fuera de Visuals.
	_muzzle_point.position = Vector2(size.x, 0.0)


## Cuánto en alto se lleva un arma de mano, desde dónde baja y hasta dónde, en grados
## respecto de la mira.
const SWING_REST: float = -38.0
const SWING_FROM: float = -80.0
const SWING_TO: float = 62.0

## Cuánto tarda en volver a la guardia, y cuánto tiembla la motosierra cortando.
const SWING_RETURN: float = 0.16
const RATTLE_SECONDS: float = 0.12
const RATTLE_PIXELS: float = 1.6


## Un golpe que dura [param seconds], o un temblor si es 0.
func swing(seconds: float) -> void:
	_swing_age = 0.0
	_swing_seconds = seconds
	_apply_pose()


func _apply_swing_pose() -> void:
	if not _melee:
		if _swing_age < RATTLE_SECONDS:
			_pose.weapon_offset += Vector2(sin(_swing_age * 260.0), cos(_swing_age * 210.0)) * RATTLE_PIXELS
		return

	var degrees := SWING_REST
	if _swing_age < _swing_seconds:
		# Rápido al principio: el golpe pega cuando arranca, no cuando termina.
		degrees = lerpf(SWING_FROM, SWING_TO, ease(_swing_age / _swing_seconds, 0.35))
	elif _swing_age < _swing_seconds + SWING_RETURN:
		degrees = lerpf(SWING_TO, SWING_REST, smoothstep(0.0, 1.0, (_swing_age - _swing_seconds) / SWING_RETURN))

	_pose.weapon_sway += (1.0 if _facing == AimFacing.RIGHT else -1.0) * deg_to_rad(degrees)


## [param aim] apunta a donde mira el jugador, normalizado.
##
## [param recoil] es el desvío del arma en radianes, y se aplica **solo al brazo
## del arma**. No entra en la orientación del cuerpo a propósito: apuntando casi
## recto arriba unos pocos grados deciden para qué lado mira el personaje, y sin
## esta separación cada tiro hacia arriba lo daría vuelta.
func set_aim(aim: Vector2, recoil: float = 0.0) -> void:
	if aim.is_zero_approx():
		return

	_aim = aim
	_recoil = recoil

	# El brazo ya apunta solo; el resto del cuerpo solo elige lado para no quedar
	# caminando de espaldas. La regla vive en AimFacing para que el dibujo y la
	# lógica no puedan discrepar sobre para dónde mira el personaje.
	#
	# Se deriva del aim y no del movimiento porque esto corre también para los
	# personajes de los demás, de los que solo llega el aim replicado.
	_facing = AimFacing.from_aim(aim, _facing)
	_apply_pose()


## Estado de movimiento del personaje, tal como lo dejó la simulación.
##
## [param velocity] y [param grounded] son estado de rollback o derivado de él, o
## sea que valen igual en todas las máquinas y para todos los personajes: de ahí
## sale que un rival corra, salte y aterrice igual en todas las pantallas **sin que
## viaje un solo dato de animación**.
##
## Se aplica en el acto y además se sigue refrescando por cuadro (ver [method
## _process]): el estado cambia sesenta veces por segundo, pero la pose se
## interpola entre medio, que es lo que hace que a 144 Hz no se vea a saltos.
func set_locomotion(velocity: Vector2, grounded: bool, top_speed: float) -> void:
	# El aterrizaje se detecta acá y no en el personaje porque es puro dibujo: es el
	# cuadro en que `grounded` pasa a true, y la fuerza del golpe es la velocidad
	# vertical que traía justo antes. Después de aplicarla ya no está.
	if grounded and not _grounded:
		_landing_age = 0.0
		_landing_impact = maxf(0.0, _velocity.y)

	_velocity = velocity
	_grounded = grounded
	_top_speed = top_speed
	_apply_pose()


## Avanza el ciclo de paso y el amortiguado del aterrizaje.
##
## [b]Corre por cuadro y no por tick, y eso no rompe nada.[/b] Lo que avanza acá no
## es estado: es la fase de un ciclo cuya velocidad la dicta la velocidad replicada
## del personaje. Dos máquinas con distinta cantidad de cuadros por segundo llegan a
## la misma fase porque integran la misma velocidad —el paso es
## `velocidad * delta`— y si una se desviara medio paso, lo único que se vería
## distinto es con qué pierna arrancó la corrida.
func _process(delta: float) -> void:
	# La fase se envuelve para guardarla, pero el paso se busca **antes** de
	# envolver: entre 0,98 y 0,02 el ciclo pasó por el apoyo, y con el número ya
	# envuelto eso se ve como que retrocedió.
	var step := Locomotion.phase_step(_velocity.x, _top_speed, delta)
	var advanced := _phase + step
	_phase = fposmod(advanced, 1.0)

	if step > 0.0:
		_check_footstep(advanced - step, advanced)

	if _landing_age < Locomotion.LANDING_TIME:
		_landing_age += delta

	_swing_age += delta
	_advance_reload(delta)
	_apply_pose()


## Avisa una pisada si el ciclo cruzó uno de sus dos apoyos.
##
## Los apoyos están en 0 y en 0,5 del ciclo; como acá se mira el tramo sin envolver,
## el de 0 se busca como 1,0. No hace falta filtrar por velocidad: `phase_step`
## devuelve 0 por debajo del umbral de quieto, y con paso 0 no se llega hasta acá.
func _check_footstep(from: float, to: float) -> void:
	# Trepando los pies no golpean nada, y en el aire tampoco hay piso que pisar.
	if not _grounded or _climbing:
		return

	if (from < 0.5 and to >= 0.5) or to >= 1.0:
		footstep.emit()


## Clava el ciclo de paso en [param phase] y deja de avanzarlo.
##
## Es para la vista previa y las pruebas, que necesitan una pose fija y
## reproducible: en el juego el ciclo lo mueve la velocidad del personaje y nadie
## elige la fase.
func freeze_gait(phase: float) -> void:
	_phase = fposmod(phase, 1.0)
	set_process(false)
	_apply_pose()


## Pone o saca la pose de trepar. [param phase] es el ciclo, en vueltas.
##
## [b]El brazo del arma no se toca.[/b] Sigue apuntando a donde apunta el
## jugador, así que trepando se dispara igual y el personaje queda sosteniéndose
## con el brazo de atrás mientras tira con el otro — que es lo que se pidió y lo
## que hace que la escalera sea una posición jugable y no una pausa.
func set_climbing(climbing: bool, phase: float) -> void:
	# La fase solo significa algo trepando. Comparándola siempre, como la saca de
	# la altura del personaje, cambiaba en cada tick y rehacía la pose completa
	# aunque estuviera caminando por el piso.
	if not climbing and not _climbing:
		return

	if climbing == _climbing and is_equal_approx(phase, _climb_phase):
		return

	_climbing = climbing
	_climb_phase = phase
	_apply_pose()


## Pone o saca la mochila del jetpack. [param scene] en null la saca.
##
## Va por el slot "back", que ya está ubicado y con el z_index puesto para quedar
## detrás del torso: colgar algo ahí no requiere tocar nada del cuerpo.
func set_jetpack(scene: PackedScene) -> void:
	var slot: RigSlot = _slots.get(&"back")
	if slot == null:
		return

	# Volver a colgar la misma escena reiniciaría las partículas en cada cambio
	# de estado que pase por acá.
	if scene == null:
		slot.clear()
	elif slot.is_empty():
		slot.attach(scene)


## Prende o apaga el fuego del jetpack. Si no hay mochila puesta no hace nada.
func set_thrusting(thrusting: bool) -> void:
	var slot: RigSlot = _slots.get(&"back")
	if slot == null:
		return

	var pack := slot.current()
	if pack != null and pack.has_method("set_thrusting"):
		pack.set_thrusting(thrusting)


## Achata el dibujo contra el piso. La postura la resuelve la simulación: acá
## llega ya decidida, igual que el apuntado.
func set_crouched(crouched: bool) -> void:
	if crouched == _crouched:
		return

	_crouched = crouched
	_apply_pose()


## Estado de la recarga, tal como lo dejó la simulación.
##
## [param progress] es cuánto de la **etapa en curso** ya pasó, en [0, 1]: con
## recarga de a una bala, la etapa es cada bala. [param stage_seconds] es cuánto
## dura esa etapa.
##
## [param style] es la coreografía que le toca (ver [ReloadChoreography]). Viene
## decidida de afuera y no se resuelve acá porque depende de la munición —si el
## arma quedó en seco, si es el último cartucho— y el rig no mira el cargador: mira
## poses. Quien la elige es el personaje, que tiene el arma y el estado a mano.
##
## Todo sale de WeaponState, que corre igual en todas las máquinas: por eso la
## recarga de un rival se ve igual en todas las pantallas sin que viaje un solo
## dato de animación. Es el mismo argumento que la locomoción.
func set_reloading(
	active: bool, progress: float, stage_seconds: float, style: StringName
) -> void:
	_reload_stage_seconds = maxf(0.0001, stage_seconds)
	_reload_rate = 1.0 / _reload_stage_seconds

	if not active:
		_reloading = false
		return

	# Etapa nueva: la primera de una recarga, o la bala siguiente de una que carga
	# de a una. Ahí se toma la coreografía nueva, porque el último cartucho de la
	# escopeta no se carga como los del medio.
	if not _reloading or progress < _reload_progress - RELOAD_STAGE_RESET:
		_reload_style = style
		_reload_progress = progress
		_beat_cursor = -1.0
	else:
		# El reloj local va por cuadro y este por tick, así que lo normal es que el
		# local esté adelante por menos de un tick. Solo se lo empuja cuando se
		# atrasó —un tirón de cuadros—: hacerlo retroceder repetiría un golpe.
		_reload_progress = maxf(_reload_progress, progress)

	_reloading = true


## Desde dónde cae el cargador vacío, en coordenadas globales. Es la boca del
## cargador del arma tal como está dibujada ahora: bajada por la recarga, agachada
## si el personaje está agachado y espejada según para dónde mira.
func mag_drop_position() -> Vector2:
	if _body_root == null:
		return global_position

	return _body_root.to_global(Parts.MAG_WELL + _pose.weapon_offset + _hand_offset)


## Reemplaza el arte de las partes que la skin defina, y deja las demás como
## están. Ver [PlayerSkin].
func apply_skin(skin: PlayerSkin) -> void:
	_skin = skin

	for slot in _slots.values():
		if (slot as RigSlot).slot_id != &"weapon":
			(slot as RigSlot).clear()

	if skin == null:
		for part in _parts.values():
			(part as BodyPart).texture = null
		set_player_color(_tint)
		return

	for part_name in _parts:
		var part: BodyPart = _parts[part_name]
		var art := skin.part_for(part_name)
		if art == null:
			continue

		part.region_enabled = art.region_enabled
		part.region_rect = art.region_rect
		part.fit_to_part_size = art.fit_to_part_size
		part.tintable = art.tintable

		if art.part_size_override != Vector2.ZERO:
			part.part_size = art.part_size_override
		if art.anchor_override.x >= 0.0:
			part.anchor = art.anchor_override

		# Última: dispara el reencuadre con todo lo demás ya escrito.
		part.texture = art.texture

	for slot_id in skin.attachments:
		var slot: RigSlot = _slots.get(slot_id)
		if slot != null:
			slot.attach(skin.attachments[slot_id])

	set_player_color(_tint)


## Cuelga algo de un enganche ("head", "torso", "back", "weapon"). Devuelve lo
## instanciado, o null si el slot no existe.
func attach(slot_id: StringName, scene: PackedScene) -> Node:
	var slot: RigSlot = _slots.get(slot_id)
	return slot.attach(scene) if slot != null else null


## Dónde poner un fogonazo. En coordenadas globales, ya con el arma actual, el
## apuntado actual y el espejado aplicados.
func muzzle_position() -> Vector2:
	return _muzzle_point.global_position


## Padre para efectos de una sola vez: polvo, chispas, casquillos. Está fuera de
## BodyRoot a propósito, para que el espejado del cuerpo no le dé vuelta las
## partículas.
func effects_root() -> Node2D:
	return _effects


func facing() -> int:
	return _facing


# ---------------------------------------------------------------------------

## Orientación, postura y apuntado se escriben juntas porque las tres tocan los
## mismos nodos. Separadas, la última en correr le pisaba a las otras el hombro.
func _apply_pose() -> void:
	if _body_root == null:
		return

	var facing := float(_facing)

	# Un solo espejado para todo el personaje, incluidas las cosas colgadas de
	# los slots. Es lo que hace que un sombrero no necesite saber para qué lado
	# mira nadie.
	_body_root.scale.x = facing

	_resolve_pose()
	# La recarga se suma **encima** de lo que haya resuelto la locomoción, no en su
	# lugar: se puede recargar corriendo, saltando o cayendo, y en todos esos casos
	# el cuerpo sigue haciendo lo suyo mientras el arma está abajo.
	_apply_reload_pose()
	_apply_swing_pose()

	var drop := _pose.body_drop

	# Achatar hacia el piso, no hacia el centro: sin bajar el nodo el mismo tanto,
	# el personaje se encogería levantando los pies.
	#
	# El hundimiento del paso se suma acá, o sea que baja el cuerpo **y las
	# caderas**: es lo que le permite al pie de adelante llegar al piso con la
	# pierna casi estirada. Los pies ya vienen compensados (ver Locomotion._foot).
	_posture.scale.y = Parts.CROUCH_SQUASH if _crouched else 1.0
	_posture.position.y = (Parts.CROUCH_DROP if _crouched else 0.0) + drop

	# Los brazos y el arma cuelgan de BodyRoot y no de Posture, así que les llega el
	# espejado pero no el achatado: agachado hay que bajarlos a mano. Es a
	# propósito — el arma no cambia de tamaño al agacharse.
	var shoulder := Parts.crouched_point(Parts.SHOULDER) if _crouched else Parts.SHOULDER
	_arm_skeleton.position.y = shoulder.y - Parts.SHOULDER.y + drop
	_hand_offset = Vector2(0.0, _arm_skeleton.position.y)

	_weapon_pivot.position = shoulder + Vector2(0.0, drop) + _pose.weapon_offset
	# El único lugar donde entran el retroceso y el balanceo del paso: el arma, y de
	# ahí los brazos, que van a buscarla.
	var aimed := _aim.rotated(_recoil + _pose.weapon_sway)
	_weapon_pivot.aim_at(aimed, _facing)

	# El torso se vuelca desde la cintura. El factor de facing está porque bajo el
	# espejado una rotación local se dibuja invertida.
	_chest_pivot.set_local_angle(_pose.lean * facing)

	_apply_legs()
	_apply_arms(aimed, facing)

	# La cabeza acompaña el apuntado en vertical, recortada por el tope del
	# pivote. El factor de facing está por lo mismo que el torso: sin él, mirando a
	# la izquierda la cabeza se inclinaría al revés que el arma.
	#
	# [b]La cabeza no se vuelca con el torso a propósito.[/b] El hitbox de headshot es
	# un rectángulo fijo alrededor de HEAD_OFFSET; si la cabeza se inclinara con la
	# corrida, se dibujaría en un lugar y se golpearía en otro, que es exactamente lo
	# que body_parts.gd existe para impedir.
	_head_pivot.set_local_angle(
		deg_to_rad(Parts.HEAD_MAX_TILT_DEGREES) * clampf(_aim.y, -1.0, 1.0) * facing
	)

	if _figura != null:
		_figura.refresh()


## Avanza el reloj de la recarga y el peso de su pose. Corre por cuadro.
##
## El progreso solo sube: la simulación lo corrige hacia arriba cuando el reloj
## local se atrasó, y una etapa nueva lo reinicia desde [method set_reloading].
## Hacerlo retroceder acá repetiría un golpe ya avisado.
func _advance_reload(delta: float) -> void:
	_reload_weight = move_toward(
		_reload_weight,
		1.0 if _reloading else 0.0,
		delta * (RELOAD_ATTACK if _reloading else RELOAD_RELEASE)
	)

	if not _reloading:
		return

	_reload_progress = minf(1.0, _reload_progress + delta * _reload_rate)

	for beat in Choreo.beats_between(_reload_style, _beat_cursor, _reload_progress):
		reload_beat.emit(beat)

	_beat_cursor = _reload_progress


## Baja el arma y suelta la mano de apoyo según en qué instante de la recarga esté.
##
## [b]El caño baja del lado del cuerpo y no de la pantalla.[/b] El desvío se aplica
## rotando el apuntado, así que el signo depende de para qué lado mira el
## personaje: con el mismo ángulo, mirando a la izquierda el arma subiría. Se usa
## `_facing` y no el signo del aim porque apuntando casi vertical el aim cambia de
## signo con unos pocos grados y el arma se daría vuelta sola, mientras el cuerpo
## sigue mirando para el mismo lado.
func _apply_reload_pose() -> void:
	_reload_hand_weight = 0.0
	if _reload_weight <= 0.0:
		return

	Choreo.sample(_motion, _reload_style, _reload_progress, _reload_stage_seconds)

	var side := 1.0 if _facing == AimFacing.RIGHT else -1.0
	_pose.weapon_sway += side * deg_to_rad(_reload_dip * _motion.dip) * _reload_weight
	_pose.weapon_offset += RELOAD_PULL_DIR * (_reload_pull * _motion.pull * _reload_weight)

	# Trepando, la mano de atrás está agarrada del travesaño y no hay mano libre
	# para el cargador (ver _apply_arms). El arma igual se descuelga: el personaje
	# está recargando y tiene que verse.
	if not _climbing:
		_reload_hand = _motion.hand
		_reload_hand_weight = _motion.grip * _reload_weight


## Qué está haciendo el personaje, y por lo tanto qué pose le toca.
##
## El orden importa y no es arbitrario: trepar gana porque mientras se trepa no hay
## piso ni velocidad horizontal que signifiquen nada, y el aire gana sobre el paso
## porque un personaje que salta corriendo tiene que saltar, no seguir corriendo en
## el aire.
func _resolve_pose() -> void:
	if _climbing:
		_climb_pose()
		return

	if not _grounded:
		Locomotion.airborne(_pose, _velocity.y)
		return

	var ratio := Locomotion.speed_ratio(_velocity.x, _top_speed)
	if ratio < Locomotion.IDLE_RATIO:
		Locomotion.standing(_pose)
	else:
		Locomotion.running(_pose, _phase, ratio)

	# El amortiguado del aterrizaje se suma a lo que ya haga el paso: se puede caer
	# en movimiento, y ahí las dos cosas ocurren juntas.
	_pose.body_drop += Locomotion.landing_dip(_landing_age, _landing_impact)


## Pose de trepar: los pies en travesaños alternos y el cuerpo derecho.
##
## [b]El brazo del arma no se toca.[/b] Sigue apuntando a donde apunta el jugador,
## así que trepando se dispara igual y el personaje queda sosteniéndose con el brazo
## de atrás mientras tira con el otro — que es lo que se pidió y lo que hace que la
## escalera sea una posición jugable y no una pausa.
func _climb_pose() -> void:
	var swing := sin(_climb_phase * TAU)

	_pose.front_foot = Vector2(2.0, CLIMB_FOOT_REACH + CLIMB_FOOT_SWING * swing)
	_pose.back_foot = Vector2(-2.0, CLIMB_FOOT_REACH - CLIMB_FOOT_SWING * swing)
	_pose.body_drop = 0.0
	_pose.lean = 0.0
	_pose.weapon_offset = Vector2.ZERO
	_pose.weapon_sway = 0.0


## Las dos piernas, resueltas por IK hacia donde va cada pie.
func _apply_legs() -> void:
	_solve_leg(_front_hip, _front_knee, _front_ankle, _pose.front_foot)
	_solve_leg(_back_hip, _back_knee, _back_ankle, _pose.back_foot)


## Una pierna. [param target] es dónde va la planta del pie, medido desde la cadera.
func _solve_leg(hip: Bone2D, knee: Bone2D, ankle: Bone2D, target: Vector2) -> void:
	var angles := LimbIK.solve(target, Parts.THIGH_LENGTH, Parts.SHIN_LENGTH, Parts.KNEE_BEND)
	hip.rotation = angles.x
	knee.rotation = angles.y
	# El pie se mantiene horizontal sin importar cómo quedó la pierna: se le resta
	# todo lo que rotaron el muslo y la pantorrilla. Es lo que hace que la planta
	# apoye plana en el piso en vez de acompañar el ángulo de la pantorrilla, que es
	# lo que delata a un rig sin tobillo.
	ankle.rotation = -(angles.x + angles.y)


## Los dos brazos, resueltos por IK hacia el arma.
##
## [b]Ninguno de los dos tiene pose propia: los dos van a buscar el arma.[/b] El de
## adelante al puño y el de atrás al guardamanos, así que el personaje la sostiene
## con las dos manos y los brazos acompañan solos el apuntado, el retroceso y el
## balanceo del paso — sin una sola línea que los anime.
func _apply_arms(aimed: Vector2, facing: float) -> void:
	# El apuntado, pasado al espacio del cuerpo: adentro de BodyRoot el +X es
	# "adelante" para los dos lados, porque el espejado ya está aplicado ahí.
	var forward := Vector2(aimed.x * facing, aimed.y)

	if _climbing:
		# Trepando, la mano de atrás agarra el travesaño de arriba en vez del arma.
		var swing := sin(_climb_phase * TAU)
		_solve_arm(
			_back_shoulder, _back_elbow,
			Vector2(2.0, -CLIMB_HAND_UP + CLIMB_HAND_SWING * swing)
		)
	else:
		var foregrip := Parts.SHOULDER + forward * Parts.FOREGRIP + _pose.weapon_offset
		# Recargando, la mano de apoyo se va del guardamanos a lo que esté haciendo:
		# el cinturón, la boca del cargador, la palanca de carga. Es una mezcla y no
		# un cambio seco para que el brazo viaje entre los dos puntos en vez de
		# aparecer en el otro.
		# El punto va crudo, sin compensar el agachado: el esqueleto de brazos ya
		# está desplazado por el achatado (ver _apply_pose), así que sumárselo acá
		# lo contaría dos veces y agachado la mano se iría 10 px abajo del cinturón.
		# Es la misma razón por la que el guardamanos se mide desde el hombro de pie.
		if _reload_hand_weight > 0.0:
			foregrip = foregrip.lerp(_reload_hand, _reload_hand_weight)

		_solve_arm(_back_shoulder, _back_elbow, foregrip - Parts.BACK_SHOULDER)

	# El puño de adelante cae exactamente donde está el arma: el mismo GRIP que usa
	# WeaponHolder, para que la mano no quede flotando al lado de la culata.
	var grip := Parts.SHOULDER + forward * Parts.GRIP.x + _pose.weapon_offset
	_solve_arm(_front_shoulder, _front_elbow, grip - Parts.SHOULDER)


## Un brazo. [param target] es dónde va la mano, medido desde el hombro.
func _solve_arm(shoulder: Bone2D, elbow: Bone2D, target: Vector2) -> void:
	var angles := LimbIK.solve(
		target, Parts.UPPER_ARM_LENGTH, Parts.FOREARM_LENGTH, Parts.ELBOW_BEND
	)
	shoulder.rotation = angles.x
	elbow.rotation = angles.y
