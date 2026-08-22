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

	_check_legs_cover_silhouette(rig)


## Las dos piernas juntas tienen que cubrir la franja "Legs" de la silueta, que es
## la que verifica check_geometry.gd contra el hitbox del cuerpo, y ninguna parte de
## ellas puede sobresalir del cuerpo.
##
## [b]Se mide el ancho **dibujado**, sacado de la transform.[/b] Antes se sumaba el
## borde del rectángulo a la posición del nodo, que daba lo mismo mientras las
## piernas fueran bloques sin rotar: con articulaciones, el muslo es un segmento
## girado 90° y ese cálculo devuelve su **largo** en vez de su ancho. La prueba
## seguía en verde por casualidad y se rompió al cambiar el rig, que es exactamente
## cuando tenía que hablar.
func _check_legs_cover_silhouette(rig: PlayerRig) -> void:
	var strip := 0.0
	for part in Parts.PARTS:
		if part["name"] == "Legs":
			strip = part["size"].x

	# [b]Cubrir es un piso, no una igualdad.[/b] Parado, la rodilla queda con unos 10°
	# de flexión —a propósito: ver THIGH_LENGTH— así que el muslo va apenas
	# inclinado y su ancho dibujado da un poco más que el de la franja. Lo que no
	# puede es quedar **corto**, que dejaría un hueco entre lo que se ve y lo que se
	# golpea, ni pasarse tanto como para que la silueta ya no describa al personaje.
	const SLACK: float = 2.0
	var thighs := _drawn_span(rig, ["FrontLeg", "BackLeg"])
	var width: float = thighs.y - thighs.x
	_check(
		width >= strip - 0.01 and width <= strip + SLACK,
		"los muslos cubren el ancho de la silueta (%.1f, franja %.1f)" % [width, strip]
	)

	# Los segmentos de abajo y los pies pueden pasarse de la franja —un pie apunta
	# hacia adelante— pero no del cuerpo: lo que sobresale del hitbox se ve y no se
	# puede golpear.
	var legs := _drawn_span(rig, [
		"FrontLeg", "BackLeg", "FrontShin", "BackShin", "FrontFoot", "BackFoot",
	])
	var half: float = Parts.BODY_SIZE.x * 0.5
	print("  piernas dibujadas de x %.1f a %.1f (cuerpo ±%.0f)" % [legs.x, legs.y, half])
	_check(
		legs.x >= -half and legs.y <= half,
		"ninguna parte de las piernas se sale del hitbox del cuerpo"
	)


## Franja horizontal que ocupan varias partes, ya dibujadas: (x mínimo, x máximo).
##
## Sale de pasar las cuatro esquinas del rectángulo por la transform, así que vale
## para una parte girada, espejada o achatada.
func _drawn_span(rig: PlayerRig, part_names: Array) -> Vector2:
	var low := INF
	var high := -INF

	for part_name in part_names:
		var part := rig.find_child(part_name, true, false) as BodyPart
		if part == null:
			continue

		var rect: Rect2 = part.placeholder_rect()
		for corner in [
			rect.position, rect.end,
			Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.position.y),
		]:
			var x: float = (part.global_transform * corner).x
			low = minf(low, x)
			high = maxf(high, x)

	return Vector2(low, high)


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
		# Los huesos entran en la misma regla y por un motivo más fuerte: la IK
		# resuelve con los largos de body_parts.gd, así que un hueso escalado dibuja
		# un miembro de otro largo que el que se calculó — y la mano deja de llegar
		# al arma sin que nada avise.
		if node is RigPivot or node is Bone2D:
			_check(
				(node as Node2D).scale.is_equal_approx(Vector2.ONE),
				"la articulación %s no escala" % node.name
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
