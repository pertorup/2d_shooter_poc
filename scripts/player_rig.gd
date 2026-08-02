extends Node2D
## Armado visual del personaje, por partes.
##
## Cada parte es un Sprite2D desde ahora, aunque todavía no haya arte: con una
## textura de 1x1 estirada al tamaño de la parte se ve un rectángulo, y el día
## que llegue el spritesheet alcanza con asignar `texture` y `region_rect` y
## sacar el `scale`. La jerarquía de nodos, que es lo que cuesta cambiar
## después, ya queda armada.
##
## El brazo cuelga de un pivote propio que apunta al mouse, y el arma cuelga del
## brazo. Por eso cambiar de arma no toca al personaje.
##
## Esto es solo presentación: vive bajo Visuals, que absorbe las correcciones de
## red. La simulación (colisión, origen de las balas) no pasa por acá.

const Parts := preload("res://scripts/body_parts.gd")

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
	# brazo apunta exactamente a donde está el mouse.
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

	# El brazo ya apunta solo; esto da vuelta al resto del cuerpo para que no
	# quede caminando de espaldas.
	var facing := -1.0 if aim.x < 0.0 else 1.0
	_body_flip.scale.x = facing
	# Sin esto el arma quedaría espejada y saliendo del lado equivocado.
	_arm_pivot.scale.y = facing
	# El hombro también se espeja: vive fuera de BodyFlip, así que sin esto el
	# brazo nacería del lado equivocado del torso al mirar hacia la izquierda.
	_arm_pivot.position.x = Parts.SHOULDER.x * facing
