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
## Lo que responde al input tick a tick —apuntado, lado, postura— entra por acá,
## porque tiene que quedar resuelto en el mismo tick en que el input llega y
## valer igual para el personaje propio y para los replicados. Lo cíclico
## —caminar, saltar, retroceso, recarga— va en un AnimationPlayer sobre las
## rotaciones de los pivotes de piernas y del brazo de apoyo, que este script no
## toca justamente para dejárselos libres.

const Parts := preload("res://scripts/body_parts.gd")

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

@onready var _body_root: Node2D = $BodyRoot
@onready var _posture: Node2D = $BodyRoot/Posture
@onready var _weapon_pivot: RigPivot = $BodyRoot/WeaponPivot
@onready var _head_pivot: RigPivot = $BodyRoot/Posture/HeadPivot
@onready var _weapon_holder: RigSlot = $BodyRoot/WeaponPivot/WeaponHolder
@onready var _muzzle_point: Marker2D = $BodyRoot/WeaponPivot/WeaponHolder/MuzzlePoint
@onready var _effects: Node2D = $Effects

## Todas las partes dibujables, por nombre de nodo. Se arma recorriendo el árbol
## en vez de listarlas: agregar una parte a la escena es agregarla al sistema,
## sin registrarla en ningún lado.
var _parts: Dictionary = {}

## Todos los enganches, por slot_id. Misma idea.
var _slots: Dictionary = {}

## Placeholder del arma, mientras no haya escenas de arma con arte propio.
var _weapon_placeholder: BodyPart = null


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
	_place(&"Torso", Parts.TORSO_OFFSET)
	_place(&"FrontLegPivot", Parts.HIP_FRONT)
	_place(&"BackLegPivot", Parts.HIP_BACK)
	_place(&"BackArmPivot", Parts.BACK_SHOULDER)
	_place(&"WeaponPivot", Parts.SHOULDER)
	_place(&"BackSlot", Parts.BACK_ANCHOR)

	_resize(&"Head", Parts.HEAD_SIZE)
	_resize(&"Torso", Parts.TORSO_SIZE)
	_resize(&"FrontLeg", Parts.LEG_SIZE)
	_resize(&"BackLeg", Parts.LEG_SIZE)
	_resize(&"FrontArm", Parts.ARM_SIZE)
	_resize(&"BackArm", Parts.BACK_ARM_SIZE)

	for part_name in _parts:
		var part: BodyPart = _parts[part_name]
		if Parts.ANCHORS.has(part_name):
			part.anchor = Parts.ANCHORS[part_name]
		if Parts.SHADES.has(part_name):
			part.shade = Parts.SHADES[part_name]

	var arm: BodyPart = _parts.get(&"FrontArm")
	if arm != null:
		arm.position = Parts.ARM_ROOT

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


## Cuánto se abre cada pierna y cuánto sube el brazo libre al trepar. Grados.
const CLIMB_LEG_SWING: float = 26.0
const CLIMB_ARM_UP: float = -95.0
const CLIMB_ARM_SWING: float = 18.0


## El brazo de apoyo y las piernas, alternando con el ciclo de subida.
##
## Estos tres pivotes son justamente los que `_apply_pose` no toca en el resto de
## las poses, para dejárselos libres a un AnimationPlayer (ver la cabecera). Acá
## se escriben porque todavía no hay ninguno; el día que lo haya, esto se
## reemplaza por una animación y nada más de este archivo cambia.
func _apply_climb_pose() -> void:
	var back_arm := find_child("BackArmPivot", true, false) as RigPivot
	var front_leg := find_child("FrontLegPivot", true, false) as RigPivot
	var back_leg := find_child("BackLegPivot", true, false) as RigPivot

	if not _climbing:
		if back_arm != null:
			back_arm.reset()
		if front_leg != null:
			front_leg.reset()
		if back_leg != null:
			back_leg.reset()
		return

	var swing := sin(_climb_phase * TAU)

	if back_arm != null:
		# Estirado hacia arriba, agarrando un travesaño, subiendo y bajando con el
		# ciclo. El de adelante queda libre para el arma.
		back_arm.set_local_angle(deg_to_rad(CLIMB_ARM_UP + CLIMB_ARM_SWING * swing))
	if front_leg != null:
		front_leg.set_local_angle(deg_to_rad(CLIMB_LEG_SWING * swing))
	if back_leg != null:
		back_leg.set_local_angle(deg_to_rad(-CLIMB_LEG_SWING * swing))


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


## Cambia el arma que se ve. El personaje no se toca.
##
## [param def] es una entrada del catálogo de armas (weapons.gd).
func set_weapon(def: Dictionary) -> void:
	if _weapon_placeholder == null:
		return

	var size: Vector2 = def.get("sprite_size", Vector2(16, 5))
	_weapon_placeholder.part_size = size
	_weapon_placeholder.self_modulate = def.get("sprite_color", Color.WHITE)

	# La punta del caño para el fogonazo. No es de donde sale la bala: eso lo
	# decide el nodo Weapon, que es simulación y vive fuera de Visuals.
	_muzzle_point.position = Vector2(size.x, 0.0)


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

	# Achatar hacia el piso, no hacia el centro: sin bajar el nodo el mismo tanto,
	# el personaje se encogería levantando los pies.
	_posture.scale.y = Parts.CROUCH_SQUASH if _crouched else 1.0
	_posture.position.y = Parts.CROUCH_DROP if _crouched else 0.0

	# El brazo del arma cuelga de BodyRoot y no de Posture, así que le llega el
	# espejado pero no el achatado: agachado hay que bajarlo a mano. Es a
	# propósito — el arma no cambia de tamaño al agacharse.
	_weapon_pivot.position = (
		Parts.crouched_point(Parts.SHOULDER) if _crouched else Parts.SHOULDER
	)
	# El único lugar donde entra el retroceso: el brazo del arma, y nada más.
	_weapon_pivot.aim_at(_aim.rotated(_recoil), _facing)

	_apply_climb_pose()

	# La cabeza acompaña el apuntado en vertical, recortada por el tope del
	# pivote. El factor de facing está porque bajo el espejado una rotación
	# local se dibuja invertida: sin él, mirando a la izquierda la cabeza se
	# inclinaría al revés que el arma.
	_head_pivot.set_local_angle(
		deg_to_rad(Parts.HEAD_MAX_TILT_DEGREES) * clampf(_aim.y, -1.0, 1.0) * facing
	)
