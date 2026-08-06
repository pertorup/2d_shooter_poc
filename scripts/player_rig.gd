extends Node2D
## Armado visual del personaje, por partes.
##
## Cada parte es un Sprite2D desde ahora, aunque todavía no haya arte: con una
## textura de 1x1 estirada al tamaño de la parte se ve un rectángulo, y el día
## que llegue el spritesheet alcanza con asignar `texture` y `region_rect` y
## sacar el `scale`. La jerarquía de nodos, que es lo que cuesta cambiar
## después, ya queda armada.
##
## El brazo cuelga de un pivote propio que sigue al apuntado, y el arma cuelga
## del brazo. Por eso cambiar de arma no toca al personaje.
##
## Esto es solo presentación: vive bajo Visuals, que absorbe las correcciones de
## red. La simulación (colisión, origen de las balas) no pasa por acá.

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

var _body_flip: Node2D
var _arm_pivot: Node2D
var _weapon_sprite: Sprite2D
var _parts: Array[Sprite2D] = []

## Una sola textura blanca de 1x1 compartida por todas las partes de todos los
## jugadores. Se tiñe con modulate.
static var _blank: ImageTexture


static func blank_texture() -> ImageTexture:
	if _blank == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_blank = ImageTexture.create_from_image(image)

	return _blank


func _ready() -> void:
	_body_flip = Node2D.new()
	_body_flip.name = "BodyFlip"
	add_child(_body_flip)

	for part in Parts.PARTS:
		var sprite := _make_sprite(part["name"], part["offset"], part["size"])
		sprite.set_meta("shade", part["shade"])
		_body_flip.add_child(sprite)
		_parts.append(sprite)

	# El brazo va aparte del cuerpo: el cuerpo mira a izquierda o derecha, el
	# brazo apunta exactamente a la dirección elegida.
	_arm_pivot = Node2D.new()
	_arm_pivot.name = "ArmPivot"
	_arm_pivot.position = Parts.SHOULDER
	add_child(_arm_pivot)

	var arm := _make_sprite("Arm", Parts.ARM_OFFSET, Parts.ARM_SIZE)
	arm.set_meta("shade", -0.1)
	_arm_pivot.add_child(arm)
	_parts.append(arm)

	_weapon_sprite = _make_sprite("Weapon", Parts.GRIP, Vector2.ONE)
	_arm_pivot.add_child(_weapon_sprite)


func _make_sprite(node_name: String, offset: Vector2, size: Vector2) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = node_name
	sprite.texture = blank_texture()
	sprite.position = offset
	sprite.scale = size
	return sprite


## Tiñe el personaje con el color del jugador. Cada parte se aclara u oscurece
## para que se distingan entre sí sin perder la identidad de color del peer.
func set_player_color(color: Color) -> void:
	for sprite in _parts:
		var shade: float = sprite.get_meta("shade", 0.0)
		if shade > 0.0:
			sprite.modulate = color.lightened(shade)
		elif shade < 0.0:
			sprite.modulate = color.darkened(-shade)
		else:
			sprite.modulate = color


## Cambia el arma que se ve. El personaje no se toca.
func set_weapon(def: Dictionary) -> void:
	if _weapon_sprite == null:
		return

	_weapon_sprite.scale = def["sprite_size"]
	_weapon_sprite.modulate = def["sprite_color"]
	# El mango se corre para que el arma nazca del puño y no de su centro.
	_weapon_sprite.position = Parts.GRIP + Vector2(def["sprite_size"].x * 0.5, 0.0)


## [param aim] apunta a donde mira el jugador, normalizado.
func set_aim(aim: Vector2) -> void:
	if _arm_pivot == null or aim.is_zero_approx():
		return

	_arm_pivot.rotation = aim.angle()

	# El brazo ya apunta solo; el resto del cuerpo solo elige lado para no quedar
	# caminando de espaldas. La regla vive en AimFacing para que el dibujo y la
	# lógica no puedan discrepar sobre para dónde mira el personaje.
	#
	# Se deriva del aim y no del movimiento porque esto corre también para los
	# personajes de los demás, de los que solo llega el aim replicado.
	_facing = AimFacing.from_aim(aim, _facing)
	_apply_pose()


## Achata el dibujo contra el piso. La postura la resuelve la simulación: acá
## llega ya decidida, igual que el apuntado.
func set_crouched(crouched: bool) -> void:
	if crouched == _crouched:
		return

	_crouched = crouched
	_apply_pose()


## Orientación y postura se escriben juntas porque las dos tocan los mismos dos
## nodos. Separadas, la última en correr le pisaba a la otra el hombro.
func _apply_pose() -> void:
	if _arm_pivot == null:
		return

	var facing := float(_facing)

	_body_flip.scale.x = facing
	# Achatar hacia el piso, no hacia el centro: sin bajar el nodo el mismo tanto,
	# el personaje se encogería levantando los pies.
	_body_flip.scale.y = Parts.CROUCH_SQUASH if _crouched else 1.0
	_body_flip.position.y = Parts.CROUCH_DROP if _crouched else 0.0

	# El hombro vive fuera de BodyFlip, así que no le llega ni el espejado ni el
	# achatado: hay que aplicarle los dos a mano. Sin el espejado el brazo nacería
	# del lado equivocado del torso; sin el achatado, agachado quedaría flotando.
	var shoulder: Vector2 = Parts.crouched_point(Parts.SHOULDER) if _crouched else Parts.SHOULDER
	_arm_pivot.position = Vector2(Parts.SHOULDER.x * facing, shoulder.y)
	# El brazo no se achata: el arma no cambia de tamaño al agacharse.
	_arm_pivot.scale.y = facing
