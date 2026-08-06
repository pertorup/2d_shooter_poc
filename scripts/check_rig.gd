extends SceneTree
## Verificación del rig del personaje. Se corre con:
##   godot --headless --script res://scripts/check_rig.gd
##
## Comprueba que la jerarquía esté completa, que cada parte quede donde dice la
## geometría, y las dos reglas que sostienen todo el diseño: que los pivotes no
## escalen, y que el espejado del cuerpo no dé vuelta el apuntado. Las dos son
## invisibles hasta que hay arte, y para entonces ya están rotas.

const Parts := preload("res://scripts/body_parts.gd")
const RIG_SCENE := preload("res://scenes/player_rig.tscn")

## Nombres que el resto del proyecto —skins, animaciones, efectos— usa para
## encontrar cosas. Renombrar uno es romper contratos externos.
const REQUIRED_PARTS: Array[StringName] = [
	&"Head", &"Torso", &"FrontArm", &"BackArm", &"FrontLeg", &"BackLeg",
]
const REQUIRED_SLOTS: Array[StringName] = [&"head", &"torso", &"back", &"weapon"]

var _failures: int = 0
var _rig: PlayerRig


func _initialize() -> void:
	_rig = RIG_SCENE.instantiate()
	root.add_child(_rig)


## Las comprobaciones corren en el primer frame y no en _initialize.
##
## Un Node2D recién agregado al árbol tiene la transform global sin calcular
## hasta que el canvas procesa una vez: antes de eso global_position devuelve la
## posición de antes de aplicar la pose, y la prueba mide cualquier cosa. Se
## descubrió midiendo un espejado que sí estaba aplicado y leyéndolo sin aplicar.
func _process(_delta: float) -> bool:
	_check_parts(_rig)
	_check_slots(_rig)
	_check_no_scaled_pivots(_rig)
	_check_draw_order(_rig)
	_check_aim(_rig)
	_check_crouch(_rig)

	print("")
	if _failures == 0:
		print("OK: rig consistente")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


func _check_parts(rig: PlayerRig) -> void:
	print("Partes:")
	for part_name in REQUIRED_PARTS:
		var node := rig.find_child(String(part_name), true, false)
		if not _check(node is BodyPart, "existe la parte %s" % part_name):
			continue

		var part := node as BodyPart
		var rect: Rect2 = part.placeholder_rect()
		print("  %-9s %s  ancla %s" % [part_name, part.part_size, part.anchor])
		_check(rect.size.x > 0.0 and rect.size.y > 0.0, "%s tiene tamaño" % part_name)
		_check(
			part.shade == Parts.SHADES.get(part_name, 0.0),
			"%s toma su tinte de body_parts.gd" % part_name
		)

	# La cabeza es la que comparte geometría con el hitbox de headshot: si el
	# dibujo y el hitbox se separan, hay una cabeza que se ve donde no se golpea.
	var head := rig.find_child("Head", true, false) as BodyPart
	if head != null:
		var center := _drawn_center(head)
		_check(
			center.is_equal_approx(Parts.HEAD_OFFSET),
			"la cabeza dibujada cae sobre HEAD_OFFSET (%s vs %s)" % [center, Parts.HEAD_OFFSET]
		)
		_check(head.part_size.is_equal_approx(Parts.HEAD_SIZE), "la cabeza mide HEAD_SIZE")

	# Las dos piernas juntas tienen que cubrir la franja "Legs" de la silueta,
	# que es la que verifica check_geometry.gd contra el hitbox del cuerpo.
	var front := rig.find_child("FrontLeg", true, false) as BodyPart
	var back := rig.find_child("BackLeg", true, false) as BodyPart
	if front != null and back != null:
		var span: float = absf(
			(front.global_position.x + front.placeholder_rect().end.x)
			- (back.global_position.x + back.placeholder_rect().position.x)
		)
		_check(is_equal_approx(span, 20.0), "las dos piernas cubren el ancho de la silueta (%.1f)" % span)


func _check_slots(rig: PlayerRig) -> void:
	print("Enganches:")
	for slot_id in REQUIRED_SLOTS:
		var found: RigSlot = null
		for node in rig.find_children("*", "Node2D", true, false):
			if node is RigSlot and (node as RigSlot).slot_id == slot_id:
				found = node
				break

		_check(found != null, "existe el enganche '%s'" % slot_id)
		if found != null:
			print("  %-8s en %s" % [slot_id, found.global_position])


## Un pivote que escala le deforma el arma a la mano y el casco a la cabeza. Es
## la regla más fácil de romper sin darse cuenta al mover cosas en el editor.
func _check_no_scaled_pivots(rig: PlayerRig) -> void:
	for node in rig.find_children("*", "Node2D", true, false):
		if node is RigPivot:
			_check(
				(node as RigPivot).scale.is_equal_approx(Vector2.ONE),
				"el pivote %s no escala" % node.name
			)


## Ninguna parte puede quedar en z negativo respecto del mundo.
##
## El z_index de un hijo se suma al del padre, así que el -4 de la mochila no es
## "detrás del torso" sino "detrás de todo", escenario incluido. Se encontró
## renderizando el rig sobre un fondo: el brazo de atrás y una pierna
## desaparecían. Probando el personaje solo, contra el vacío, se ve perfecto.
func _check_draw_order(rig: PlayerRig) -> void:
	print("Orden de dibujo:")
	_check(rig.z_index == Parts.RIG_Z_BASE, "el rig arranca en z = %d" % Parts.RIG_Z_BASE)

	var lowest: int = 1 << 30
	var lowest_name := ""

	for node in rig.find_children("*", "Node2D", true, false):
		var z := _effective_z(node)
		if z < lowest:
			lowest = z
			lowest_name = node.name

	print("  la parte más de atrás es %s, en z = %d" % [lowest_name, lowest])
	_check(lowest > 0, "ninguna parte queda detrás del escenario (%s en z=%d)" % [lowest_name, lowest])


## z absoluto de un nodo: se suma hacia arriba mientras los padres sean
## relativos, que es como lo resuelve el motor.
func _effective_z(node: Node2D) -> int:
	var z: int = node.z_index
	var parent := node.get_parent() as Node2D

	while node.z_as_relative and parent != null:
		z += parent.z_index
		node = parent
		parent = node.get_parent() as Node2D

	return z


## El cuerpo se espeja con scale.x = -1, y bajo un espejado una rotación local se
## dibuja invertida. Si la compensación estuviera mal, el personaje apuntaría a
## un lado y dispararía al otro — y las balas salen del nodo Weapon, que no se
## espeja, así que el error sería solo visual y nadie lo vería en un test de red.
func _check_aim(rig: PlayerRig) -> void:
	print("Apuntado:")
	var holder := rig.find_child("WeaponHolder", true, false) as Node2D

	var aims: Array[Vector2] = [
		Vector2.RIGHT,
		Vector2.LEFT,
		Vector2(0.6, -0.8),
		Vector2(-0.6, -0.8),
		Vector2(0.6, 0.8),
	]

	for aim in aims:
		rig.set_aim(aim)

		# Dónde queda el puño respecto del hombro, contra dónde debería quedar si
		# el brazo apuntara exactamente al aim. El hombro se espeja con el
		# cuerpo, así que hay que espejarlo también para restarlo.
		var shoulder := Parts.SHOULDER * Vector2(float(rig.facing()), 1.0)
		var hand: Vector2 = holder.global_position - shoulder
		var expected: Vector2 = aim * Parts.GRIP.x
		var error: float = hand.distance_to(expected)
		print("  aim %s -> puño %s (esperado %s)" % [aim, hand.snapped(Vector2.ONE * 0.01), expected.snapped(Vector2.ONE * 0.01)])
		_check(error < 0.01, "el puño sigue al apuntado %s (error %.3f px)" % [aim, error])


func _check_crouch(rig: PlayerRig) -> void:
	print("Agachado:")
	var arm := rig.find_child("FrontArm", true, false) as BodyPart
	rig.set_aim(Vector2.RIGHT)
	rig.set_crouched(true)

	# El arma no se achata al agacharse: si el brazo escalara, el arma cambiaría
	# de largo y la bala nacería en otro lado que el caño dibujado.
	var arm_scale: Vector2 = arm.global_transform.get_scale()
	_check(
		is_equal_approx(absf(arm_scale.y), 1.0),
		"el brazo del arma no se achata al agacharse (%.3f)" % arm_scale.y
	)

	# El puño baja lo mismo que el cuerpo, aunque no se achate.
	var holder := rig.find_child("WeaponHolder", true, false) as Node2D
	var grip_y: float = holder.global_position.y
	var grip_expected: float = Parts.crouched_point(Parts.SHOULDER).y
	_check(
		is_equal_approx(grip_y, grip_expected),
		"agachado el arma baja con el cuerpo (%.1f vs %.1f)" % [grip_y, grip_expected]
	)

	var head := rig.find_child("Head", true, false) as BodyPart
	var center := _drawn_center(head)
	var expected: Vector2 = Parts.crouched_point(Parts.HEAD_OFFSET)
	_check(
		center.distance_to(expected) < 0.01,
		"agachado la cabeza cae donde la busca el hitbox (%s vs %s)" % [center.snapped(Vector2.ONE * 0.01), expected]
	)

	rig.set_crouched(false)


## Centro de lo que se dibuja de una parte, en coordenadas del personaje. Sale
## de la transform real, así que incluye el espejado y el achatado.
func _drawn_center(part: BodyPart) -> Vector2:
	return part.global_transform * part.placeholder_rect().get_center()


func _check(condition: bool, description: String) -> bool:
	if condition:
		print("  [ok]    %s" % description)
		return true

	_failures += 1
	printerr("  [FALLA] %s" % description)
	return false
