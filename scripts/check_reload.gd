extends SceneTree
## Verificación de la coreografía de recarga. Se corre con:
##   godot --headless --script res://scripts/check_reload.gd
##
## Es el mismo trato que check_locomotion.gd tiene con la pose de caminar: la
## animación de recarga se puede mirar y opinar, pero lo que la hace correcta o
## incorrecta es aritmética —los instantes en orden, la pose continua, los golpes
## saliendo una sola vez— y eso se prueba acá en vez de a ojo.
##
## Lo que **no** cubre, y hay que mirar en pantalla: si el gesto se lee, si el
## brazo llega donde tiene que llegar y si el cargador cae en un lugar creíble.
## Eso es arte y no tiene forma de verificarse en headless.
##
## El sonido de cada golpe se verifica aparte, en check_audio.gd: acá solo se
## comprueba que los nombres que el juego consume existan.

const Choreo := preload("res://scripts/reload_choreography.gd")
const Catalog := preload("res://scripts/weapons.gd")
const Parts := preload("res://scripts/body_parts.gd")

## Alcance del brazo de apoyo, desde su hombro. Un punto de recarga más lejos que
## esto no rompe nada —LimbIK lo recorta— pero deja el brazo estirado y clavado, y
## la etapa se deja de leer.
const ARM_REACH: float = Parts.UPPER_ARM_LENGTH + Parts.FOREARM_LENGTH

var _failures: int = 0


func _process(_delta: float) -> bool:
	_check_styles()
	_check_catalog_styles()
	_check_empty_variants()
	_check_continuity()
	_check_hand_reach()
	_check_beats()
	_check_shell_cycle()
	_check_beat_names()

	print("")
	if _failures == 0:
		print("OK: la coreografía de recarga se comporta como está especificada")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


# ---------------------------------------------------------------------------

## Cada coreografía tiene que tener sus instantes en orden y adentro de [0, 1).
##
## El orden no es prolijidad: `sample` busca el tramo recorriendo la lista hacia
## atrás y da por sentado que los `at` crecen. Con dos desordenados, la pose salta
## para atrás en medio de la recarga.
func _check_styles() -> void:
	print("Coreografías:")

	for style in Choreo.styles():
		var keys: Array = Choreo.styles()[style]["keys"]
		_check(not keys.is_empty(), "%s tiene instantes" % style)

		var previous := -1.0
		var ordered := true
		var bounded := true
		for key in keys:
			var at := float(key["at"])
			if at <= previous:
				ordered = false
			# 1.0 no se declara: el final de la cola es reposo (ver sample).
			if at < 0.0 or at >= 1.0:
				bounded = false

			previous = at

		_check(ordered, "%s tiene los instantes en orden" % style)
		_check(bounded, "%s tiene todos los instantes en [0, 1)" % style)

		var beats := PackedStringArray()
		for key in keys:
			if key["beat"] != &"":
				beats.append("%s@%.2f" % [key["beat"], float(key["at"])])

		print("    %-12s %s" % [style, " ".join(beats)])


## Toda arma del catálogo tiene que resolver a una coreografía que exista, y las
## que cargan de a una bala tienen que tener las dos variantes: la del medio y la
## del último, que es la que bombea.
func _check_catalog_styles() -> void:
	print("Catálogo:")

	var weapons := Catalog.new()
	for i in weapons.count():
		var def := weapons.get_def(i)
		var normal := Choreo.stage_style(def, false, false)
		var last := Choreo.stage_style(def, true, false)
		var empty := Choreo.stage_style(def, false, true)

		_check(Choreo.styles().has(normal),
			"%s resuelve a una coreografía que existe (%s)" % [def["id"], normal])
		_check(Choreo.styles().has(last),
			"%s resuelve la última etapa a %s" % [def["id"], last])
		_check(Choreo.styles().has(empty),
			"%s resuelve la recarga en seco a %s" % [def["id"], empty])

		if def["reload_per_shell"]:
			_check(normal != last,
				"%s carga de a una y el último cartucho es distinto" % def["id"])

		print("    %-16s %-12s dip %.0f° · pull %.1f px%s" % [
			def["id"], def["reload_style"],
			float(def["reload_dip_degrees"]), float(def["reload_pull"]),
			" · tira cargador" if def["reload_drop_mag"] else "",
		])

	weapons.free()


## La recarga en seco tiene que montar el arma y la táctica no.
##
## Es la razón de ser de la variante: montar un arma que nunca se trabó no existe,
## y si las dos coreografías tuvieran los mismos golpes, la variante sería un
## archivo más grande sin una diferencia que se vea.
##
## Un arma sin variante declarada cae en la base y eso está bien —el lanzacohetes
## tiene cargador de una sola bala, así que toda recarga es en seco y la distinción
## no significa nada— pero entonces no puede tener el gesto de montar en la base:
## lo haría también con bala en recámara, que es el error que esto vino a arreglar.
func _check_empty_variants() -> void:
	print("Cargador vacío:")

	var charging := [Choreo.SLIDE, Choreo.BOLT]
	var weapons := Catalog.new()

	for i in weapons.count():
		var def := weapons.get_def(i)
		if def["reload_per_shell"]:
			continue

		var tactical := Choreo.stage_style(def, true, false)
		var empty := Choreo.stage_style(def, true, true)
		var in_tactical := Choreo.beats_between(tactical, -1.0, 1.0)
		var in_empty := Choreo.beats_between(empty, -1.0, 1.0)

		var mounts_tactical := false
		var mounts_empty := false
		for beat in charging:
			mounts_tactical = mounts_tactical or in_tactical.has(beat)
			mounts_empty = mounts_empty or in_empty.has(beat)

		_check(not mounts_tactical,
			"%s no monta el arma con bala en recámara (%s)" % [def["id"], tactical])

		if empty == tactical:
			# Sin variante propia: es el caso del lanzacohetes. Que no monte alcanza.
			print("    %-16s sin variante en seco, usa %s" % [def["id"], tactical])
			continue

		_check(mounts_empty,
			"%s en seco sí monta el arma (%s)" % [def["id"], empty])
		print("    %-16s %s → %s" % [def["id"], tactical, empty])

	weapons.free()


## La pose no puede pegar saltos.
##
## Es lo único que se ve al instante si está mal y lo más difícil de encontrar
## mirando: un salto de un cuadro se lee como un parpadeo del brazo, no como un
## error de interpolación. Se recorre la recarga entera en pasos chicos y se
## verifica que nada se mueva más de lo que puede moverse en ese paso.
##
## La sacudida de un golpe está exceptuada a propósito: es un chasquido y tiene
## que ser brusca. Lo que se verifica ahí es que sea acotada.
func _check_continuity() -> void:
	print("Continuidad:")

	const STEPS: int = 400
	const STAGE_SECONDS: float = 1.0

	for style in Choreo.styles():
		var motion := Choreo.Motion.new()
		var previous_hand := Vector2.INF
		var worst_hand := 0.0
		var worst_dip := 0.0
		var previous_dip := INF

		for step in STEPS + 1:
			var p := float(step) / float(STEPS)
			Choreo.sample(motion, style, p, STAGE_SECONDS)

			if previous_hand != Vector2.INF:
				worst_hand = maxf(worst_hand, previous_hand.distance_to(motion.hand))
			if previous_dip != INF:
				worst_dip = maxf(worst_dip, absf(motion.dip - previous_dip))

			previous_hand = motion.hand
			previous_dip = motion.dip

		# En 1/400 de la recarga, la mano no puede cruzar el cuerpo: los puntos más
		# lejanos entre sí están a unos 20 px.
		_check_silent(worst_hand < 2.0,
			"%s mueve la mano %.2f px en un paso (máximo 2)" % [style, worst_hand])
		# El dip sí puede pegar un salto, pero solo el de una sacudida entrando.
		_check_silent(worst_dip < 0.8,
			"%s salta %.2f de dip en un paso (máximo 0,8)" % [style, worst_dip])
		print("    %-12s mano %.2f px/paso · dip %.2f/paso" % [style, worst_hand, worst_dip])



## Al final de la recarga el arma tiene que estar en la mira y la mano libre.
##
## Sin esto, un estilo con el último instante mal puesto deja el arma apuntando al
## piso hasta el disparo siguiente, y eso no se ve como un error de animación: se
## ve como que el juego se colgó.
func _check_hand_reach() -> void:
	print("Reposo y alcance:")

	var motion := Choreo.Motion.new()
	for style in Choreo.styles():
		Choreo.sample(motion, style, 1.0, 1.0)
		var loops: bool = Choreo.styles()[style].get("loop", false)

		if loops:
			# Los estilos que dan la vuelta terminan donde empiezan: el arma sigue
			# abajo porque falta otro cartucho.
			_check(motion.dip > 0.0,
				"%s da la vuelta con el arma todavía abajo" % style)
		else:
			_check(is_zero_approx(motion.dip) and is_zero_approx(motion.pull),
				"%s termina con el arma en la mira" % style)
			_check(is_zero_approx(motion.grip),
				"%s termina con la mano en el guardamanos" % style)

	for style in Choreo.styles():
		var keys: Array = Choreo.styles()[style]["keys"]
		for key in keys:
			var hand: Vector2 = key["hand"]
			var reach := Parts.BACK_SHOULDER.distance_to(hand)
			_check_silent(reach <= ARM_REACH,
				"%s: el punto %s queda a %.1f px del hombro (alcance %.1f)" % [
					style, key["beat"], reach, ARM_REACH,
				])

	print("    todos los puntos de recarga entran en los %.1f px del brazo" % ARM_REACH)


## Cada golpe tiene que salir exactamente una vez recorriendo la recarga, incluido
## el que está en 0.0.
##
## Es lo que impide que un sonido suene dos veces o que se caigan dos cargadores
## de una sola recarga. Se recorre en pasos como lo haría el rig por cuadro.
func _check_beats() -> void:
	print("Golpes:")

	const STEPS: int = 240

	for style in Choreo.styles():
		var counted := {}
		var cursor := -1.0

		for step in STEPS + 1:
			var p := float(step) / float(STEPS)
			for beat in Choreo.beats_between(style, cursor, p):
				counted[beat] = int(counted.get(beat, 0)) + 1

			cursor = p

		var declared := {}
		for key in Choreo.styles()[style]["keys"]:
			if key["beat"] != &"":
				declared[key["beat"]] = true

		var once := true
		for beat in declared:
			if int(counted.get(beat, 0)) != 1:
				once = false
				printerr("  [FALLA] %s: el golpe %s salió %d veces" % [
					style, beat, int(counted.get(beat, 0)),
				])

		_check(once, "%s avisa cada golpe una sola vez" % style)


## La escopeta carga de a un cartucho, y el ciclo de un cartucho del medio no
## puede terminar con el arma en la mira: son seis ciclos seguidos.
##
## Es la diferencia que hace que sostener R con la escopeta se vea como una
## operación continua y no como el arma golpeando hacia arriba seis veces.
func _check_shell_cycle() -> void:
	print("Escopeta:")

	var weapons := Catalog.new()
	var shotgun := weapons.get_def(2)
	_check(shotgun["reload_per_shell"], "la escopeta carga de a un cartucho")

	var middle := Choreo.stage_style(shotgun, false, false)
	var last := Choreo.stage_style(shotgun, true, false)
	var motion := Choreo.Motion.new()

	# El final de un cartucho del medio y el arranque del siguiente tienen que
	# coincidir: es lo que hace que el empalme no se vea.
	Choreo.sample(motion, middle, 1.0, 0.33)
	var tail_dip := motion.dip
	var tail_hand := motion.hand
	Choreo.sample(motion, middle, 0.0, 0.33)

	_check(is_equal_approx(tail_dip, motion.dip),
		"el ciclo del cartucho del medio empalma con el siguiente")
	_check(tail_hand.distance_to(motion.hand) < 0.01,
		"la mano no salta entre un cartucho y el siguiente")

	var beats := Choreo.beats_between(last, -1.0, 1.0)
	_check(beats.has(Choreo.PUMP_FORWARD),
		"el último cartucho termina bombeando")
	_check(not Choreo.beats_between(middle, -1.0, 1.0).has(Choreo.PUMP_FORWARD),
		"los cartuchos del medio no bombean")

	weapons.free()


## Los nombres de golpe no pueden desincronizarse entre archivos.
##
## [b]Es el punto flojo de tener eventos con nombre, y por eso se prueba.[/b] Un
## golpe es un StringName que viaja de la coreografía al rig, del rig al personaje y
## del personaje al banco de sonido. Nada obliga a que los tres escriban lo mismo:
## un `pump_fordward` en la lista de impactos del personaje no es un error de
## compilación, es un temblor que no ocurre nunca y que nadie va a buscar ahí.
func _check_beat_names() -> void:
	print("Nombres de golpe:")

	var declared := {}
	for style in Choreo.styles():
		for key in Choreo.styles()[style]["keys"]:
			if key["beat"] != &"":
				declared[key["beat"]] = true

	var impacts: Array = Choreo.IMPACTS
	var known := true
	for beat in impacts:
		if not declared.has(beat):
			known = false
			printerr("  [FALLA] %s sacude la cámara y no existe en ninguna coreografía" % beat)

	_check(known, "los %d golpes que sacuden la cámara existen" % impacts.size())

	# Al revés no se exige: un golpe puede existir para el sonido y no sacudir nada,
	# que es justamente el caso de los tres de tela.
	print("    %d golpes declarados · %d sacuden la cámara" % [declared.size(), impacts.size()])


# ---------------------------------------------------------------------------

func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)


## Para los chequeos que van adentro de un bucle: solo se reportan si fallan, o
## la salida se vuelve ilegible.
func _check_silent(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		printerr("  [FALLA] %s" % description)
