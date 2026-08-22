extends SceneTree
## Verificación del movimiento del personaje. Se corre con:
##   godot --headless --script res://scripts/check_locomotion.gd
##
## Cubre las dos cuentas de las que depende que el personaje se mueva bien, y las
## dos son aritmética pura justamente para poder probarlas acá en vez de mirar la
## pantalla y opinar:
##
##   [b]la IK[/b]         que la punta del miembro caiga donde se pidió, que la
##                        articulación doble siempre para el mismo lado, y que un
##                        objetivo imposible no devuelva NaN — un NaN en una
##                        rotación no se ve como un error, se ve como una pierna
##                        que desapareció.
##   [b]el ciclo[/b]      que el pie apoyado no patine ni flote, que el ciclo
##                        avance con la velocidad y se detenga al frenar, y que
##                        ninguna pose le pida a la pierna más de lo que alcanza.
##
## Lo que no cubre, y para eso está preview_rig.gd: si **se ve** bien.

const Parts := preload("res://scripts/body_parts.gd")

var _failures: int = 0


func _process(_delta: float) -> bool:
	_check_ik()
	_check_ik_limits()
	_check_bend_side()
	_check_stance()
	_check_reach()
	_check_cadence()
	_check_air()

	print("")
	if _failures == 0:
		print("OK: el movimiento del personaje se comporta como está especificado")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


# ---------------------------------------------------------------------------

## La punta tiene que caer donde se pidió. Es la única prueba que importa de una
## IK: si esto falla, el pie no está donde el ciclo cree que está.
func _check_ik() -> void:
	print("Cinemática inversa:")

	var upper := Parts.THIGH_LENGTH
	var lower := Parts.SHIN_LENGTH

	var targets: Array[Vector2] = [
		Vector2(0.0, 14.0),      # parado
		Vector2(6.5, 12.5),      # pie adelante
		Vector2(-6.5, 12.5),     # pie atrás
		Vector2(4.0, 8.0),       # recogido, salto
		Vector2(0.0, 10.0),      # rodilla muy flexionada
	]

	for target in targets:
		for bend in [1.0, -1.0]:
			var angles := LimbIK.solve(target, upper, lower, bend)
			var tip := LimbIK.tip(angles, upper, lower)
			var error := tip.distance_to(target)
			_check_silent(error < 0.001, "la punta cae en %s (error %.4f)" % [target, error])

		var angles_shown := LimbIK.solve(target, upper, lower, Parts.KNEE_BEND)
		print("    objetivo %-14s muslo %6.1f°  rodilla %6.1f°" % [
			target, rad_to_deg(angles_shown.x), rad_to_deg(angles_shown.y),
		])

	_check(true, "la punta del miembro cae en el objetivo para todas las poses")


## Un objetivo fuera de alcance no puede devolver NaN: la ley del coseno se va de
## rango y `acos` no avisa. Tiene que quedarse estirado apuntando hacia allá.
func _check_ik_limits() -> void:
	print("Objetivos imposibles:")

	var upper := Parts.UPPER_ARM_LENGTH
	var lower := Parts.FOREARM_LENGTH
	var span := upper + lower

	for target in [Vector2(200.0, 0.0), Vector2(0.0, 0.001), Vector2.ZERO, Vector2(-500.0, 300.0)]:
		var angles := LimbIK.solve(target, upper, lower, Parts.ELBOW_BEND)
		_check_silent(
			is_finite(angles.x) and is_finite(angles.y),
			"el objetivo %s no produce NaN" % target
		)

		var tip := LimbIK.tip(angles, upper, lower)
		_check_silent(tip.length() <= span + 0.01, "y la punta no se estira más que el miembro")

	# Lejísimos: el miembro tiene que quedar casi recto y mirando hacia el objetivo.
	var far := LimbIK.solve(Vector2(200.0, 0.0), upper, lower, Parts.ELBOW_BEND)
	var reach := LimbIK.tip(far, upper, lower)
	print("    a 200 px alcanza %.2f de %.2f, en dirección %.1f°" % [
		reach.length(), span, rad_to_deg(reach.angle()),
	])
	_check(reach.length() > span - 0.1, "un objetivo lejano deja el miembro casi estirado")
	_check(absf(reach.angle()) < 0.01, "y apuntando hacia él")
	_check(true, "ningún objetivo imposible produce NaN")


## La rodilla dobla para atrás y el codo para adelante, siempre, esté el objetivo
## donde esté. Con el signo al revés el personaje camina con las piernas invertidas.
func _check_bend_side() -> void:
	print("Lado de las articulaciones:")

	# La rodilla: con el pie bajo la cadera o adelante o atrás, la rodilla siempre
	# queda **adelante** del segmento cadera-pie (que es lo que significa que la
	# pantorrilla va hacia atrás).
	var feet: Array[Vector2] = [Vector2(0.0, 14.0), Vector2(6.0, 12.6), Vector2(-6.0, 12.6)]
	for foot in feet:
		var angles := LimbIK.solve(foot, Parts.THIGH_LENGTH, Parts.SHIN_LENGTH, Parts.KNEE_BEND)
		var knee := Vector2.RIGHT.rotated(angles.x) * Parts.THIGH_LENGTH
		# De qué lado del segmento cadera-pie cayó la rodilla.
		var side := foot.cross(knee)
		_check_silent(side < 0.0, "con el pie en %s la rodilla queda adelante" % foot)

	_check(true, "la rodilla dobla siempre hacia adelante")

	# El codo: con la mano al frente, el codo queda **abajo** de la línea
	# hombro-mano. Un codo que apunta para arriba es la pose de un insecto.
	var hands: Array[Vector2] = [Vector2(17.0, 0.0), Vector2(12.0, -10.0), Vector2(10.0, 8.0)]
	for hand in hands:
		var angles := LimbIK.solve(
			hand, Parts.UPPER_ARM_LENGTH, Parts.FOREARM_LENGTH, Parts.ELBOW_BEND
		)
		var elbow := Vector2.RIGHT.rotated(angles.x) * Parts.UPPER_ARM_LENGTH
		var along := hand.normalized()
		# Componente perpendicular, con +Y hacia abajo: positiva es "por debajo".
		var offset := elbow - along * elbow.dot(along)
		_check_silent(offset.y > 0.0, "con la mano en %s el codo queda abajo" % hand)

	_check(true, "el codo dobla siempre hacia abajo")


# ---------------------------------------------------------------------------

## [b]La prueba más importante del ciclo.[/b] Durante la mitad de apoyo el pie está
## en el piso: su altura no puede cambiar y su avance tiene que ser exactamente
## lineal. Cualquier otra cosa se ve como patinaje o como un pie que flota, que es
## el defecto que delata a una caminata hecha a ojo.
func _check_stance() -> void:
	print("Apoyo del pie:")

	var pose := Locomotion.Pose.new()
	var heights: Array[float] = []
	var advances: Array[float] = []
	var previous := INF

	# La pierna de adelante apoya en la primera mitad del ciclo.
	for step in 21:
		var phase := 0.5 * float(step) / 20.0
		Locomotion.running(pose, phase, 1.0)
		heights.append(pose.front_foot.y + pose.body_drop)
		if previous != INF:
			advances.append(pose.front_foot.x - previous)
		previous = pose.front_foot.x

	var lowest: float = heights.min()
	var highest: float = heights.max()
	print("    altura del pie apoyado: %.4f a %.4f" % [lowest, highest])
	_check(
		is_equal_approx(lowest, highest),
		"el pie apoyado no cambia de altura respecto del piso"
	)

	var min_advance: float = advances.min()
	var max_advance: float = advances.max()
	print("    avance por muestra: %.4f a %.4f px" % [min_advance, max_advance])
	_check(
		absf(max_advance - min_advance) < 0.001,
		"y avanza a velocidad constante (no patina)"
	)
	_check(max_advance < 0.0, "hacia atrás, que es lo que hace avanzar al cuerpo")

	# Y la otra pierna hace lo mismo medio ciclo después: si no, el personaje
	# renguea.
	var front := Locomotion.Pose.new()
	var back := Locomotion.Pose.new()
	Locomotion.running(front, 0.13, 1.0)
	Locomotion.running(back, 0.63, 1.0)
	_check(
		front.front_foot.distance_to(back.back_foot) < 0.001,
		"las dos piernas hacen el mismo ciclo, medio ciclo corridas"
	)


## Ninguna pose puede pedirle a la pierna más de lo que alcanza: ahí la IK recorta,
## el pie se queda corto y deja de coincidir con el piso — se ve como que el
## personaje flota o como que se le clava una pierna.
func _check_reach() -> void:
	print("Alcance de la pierna:")

	var span := Parts.THIGH_LENGTH + Parts.SHIN_LENGTH
	var pose := Locomotion.Pose.new()
	var worst := 0.0
	var worst_phase := 0.0

	for step in 121:
		var phase := float(step) / 120.0
		Locomotion.running(pose, phase, 1.0)
		for foot in [pose.front_foot, pose.back_foot]:
			if foot.length() > worst:
				worst = foot.length()
				worst_phase = phase

	print("    el peor caso corriendo pide %.2f de %.2f (fase %.2f)" % [worst, span, worst_phase])
	_check(worst <= span, "corriendo, ningún pie queda fuera del alcance de la pierna")

	# El aire también: la pose de caída estira las piernas hacia el piso.
	var air := Locomotion.Pose.new()
	for vertical in [-700.0, -350.0, 0.0, 350.0, 700.0]:
		Locomotion.airborne(air, vertical)
		_check_silent(
			air.front_foot.length() <= span and air.back_foot.length() <= span,
			"en el aire a %.0f px/s los pies están dentro del alcance" % vertical
		)

	_check(true, "en el aire, tampoco")


## El ciclo avanza con la velocidad y se detiene al frenar. Es lo que hace que las
## piernas no queden pedaleando cuando el personaje ya está quieto.
func _check_cadence() -> void:
	print("Cadencia:")

	var top := 420.0
	var tick := 1.0 / 60.0

	_check(
		is_zero_approx(Locomotion.phase_step(0.0, top, tick)),
		"quieto, el ciclo no avanza"
	)
	_check(
		is_zero_approx(Locomotion.phase_step(top * 0.02, top, tick)),
		"a paso de hormiga tampoco (umbral de reposo)"
	)

	# Un ciclo entero tiene que costar lo que dice la constante: es lo que hace que
	# el pie apoyado se mueva a la misma velocidad que el piso.
	for ratio in [0.35, 0.7, 1.0]:
		var speed: float = top * ratio
		var phase := 0.0
		var seconds := 0.0
		while phase < 1.0 and seconds < 10.0:
			phase += Locomotion.phase_step(speed, top, tick)
			seconds += tick

		var travelled: float = speed * seconds
		var wanted: float = lerpf(Locomotion.WALK_CYCLE, Locomotion.RUN_CYCLE, ratio)
		print("    a %3.0f px/s: un ciclo cada %.2f s y %.0f px (pedido %.0f)" % [
			speed, seconds, travelled, wanted,
		])
		_check_silent(
			absf(travelled - wanted) < speed * tick * 1.5,
			"a %.0f px/s el ciclo mide lo que dice RUN/WALK_CYCLE" % speed
		)

	_check(true, "un ciclo cuesta la distancia declarada, a cualquier velocidad")

	# Y la cadencia a fondo tiene que quedar en algo que se pueda mirar: por arriba
	# de unos cinco ciclos por segundo las piernas se ven como un borrón.
	var per_second: float = top / Locomotion.RUN_CYCLE
	print("    a fondo son %.1f ciclos por segundo (%.1f pasos)" % [per_second, per_second * 2.0])
	_check(per_second < 5.0, "a fondo la cadencia sigue siendo legible")


## El salto es una pose continua sacada de la velocidad vertical: recogido subiendo,
## estirado cayendo, y sin saltos entre las dos.
func _check_air() -> void:
	print("Salto:")

	var pose := Locomotion.Pose.new()

	Locomotion.airborne(pose, -700.0)
	var rising := pose.front_foot.y
	var rising_lean := pose.lean

	Locomotion.airborne(pose, 700.0)
	var falling := pose.front_foot.y
	var falling_lean := pose.lean

	print("    subiendo el pie está a %.1f; cayendo, a %.1f" % [rising, falling])
	_check(rising < falling - 2.0, "subiendo recoge las piernas y cayendo las estira")
	_check(rising_lean > 0.0 and falling_lean < 0.0, "y el torso se vuelca al revés en cada mitad")

	# Continuidad: dos velocidades verticales parecidas no pueden dar poses
	# distintas, o el personaje pega un tirón al pasar por el vértice del salto.
	var previous := Vector2.INF
	var biggest := 0.0
	for step in 141:
		var vertical := lerpf(-700.0, 700.0, float(step) / 140.0)
		Locomotion.airborne(pose, vertical)
		if previous != Vector2.INF:
			biggest = maxf(biggest, previous.distance_to(pose.front_foot))
		previous = pose.front_foot

	print("    el mayor salto de pose entre dos velocidades vecinas es %.3f px" % biggest)
	_check(biggest < 0.5, "la pose de salto no tiene escalones (pasa por el vértice sin tirón)")


# ---------------------------------------------------------------------------

func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)


## Para los chequeos que van adentro de un bucle: solo se reportan si fallan, o la
## salida se vuelve ilegible.
func _check_silent(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		printerr("  [FALLA] %s" % description)
