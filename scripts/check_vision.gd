extends SceneTree
## Verificación del fog of war. Se corre con:
##   godot --headless --script res://scripts/check_vision.gd
##
## Es una partida de verdad —dos personajes, servidor local— y no rectángulos
## sueltos, porque lo que puede salir mal acá no es la geometría sino la
## interacción entre dos cosas que apagan el mismo dibujo. La muerte oculta al
## personaje y el fog también; con dos lugares escribiendo `visible`, un rival que
## muere escondido y reaparece a la vista se queda invisible para siempre. Eso no se
## ve mirando `vision.gd`, se ve corriéndolo.
##
## Lo que **no** cubre: si el fantasma se ve bien y si perder de vista a alguien se
## siente justo. Eso es ojo y no se automatiza.

const Ghost := preload("res://scripts/ghost.gd")
const BLOCK: PackedScene = preload("res://scenes/pieces/block.tscn")

## Dónde se planta cada uno, y los obstáculos que la prueba les mete en el medio.
##
## [b]Los tres puntos del rival están elegidos contra la iluminación real del
## mapa.[/b] Desde que la oscuridad esconde, plantar a alguien en cualquier lado
## mide dos cosas a la vez y no se sabe cuál falló: [constant LIT_SPOT] está debajo
## del segundo farol del piso, [constant DARK_SPOT] cae adentro de la sala de bombas,
## donde no hay ninguno, y [constant FADING_SPOT] a mitad de camino. Si alguien mueve una lámpara
## de `refineria_v2`, esta prueba lo va a avisar, y eso es correcto: mover una lámpara
## es mover un escondite.
const WATCHER := Vector2(60, 1100)
const LIT_SPOT := Vector2(1160, 1100)
const FADING_SPOT := Vector2(1294, 1100)
const DARK_SPOT := Vector2(1500, 1100)

## Desde acá se mira al mismo punto oscuro, pero de cerca.
##
## Los tres puntos de arriba están todos más lejos que `Vision.NEAR_FADE`, porque si
## no la cercanía los mostraría igual y la prueba de la luz no mediría la luz.
const NEAR_WATCHER := Vector2(1400, 1100)

## En cuántos pasos camina el rival de la luz a la sombra al probar el desvanecido.
const FADE_STEPS: int = 12

## El obstáculo que la prueba mete entre los dos.
##
## [b]Es el mismo bloque para los dos casos, y esa es la idea.[/b] Primero con
## `blocks_sight` encendido y después apagado: si cambiara también la medida o el
## lugar, un resultado distinto no probaría nada sobre la propiedad. Mismo cuerpo,
## misma posición, una sola casilla de diferencia.
const WALL := Vector2(490, 1100)
const WALL_SIZE := Vector2(60, 400)

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0
var _vision: Node
var _mine: Node
var _other: Node
var _obstacle: Node


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			# Dos personajes y no los diez de una partida normal. No es por
			# velocidad: cada rival que se mueve deja sus propios fantasmas, y
			# contar fantasmas en una partida llena mide el deambular de los bots
			# en vez de medir el fog. Con uno solo, cada uno que aparece tiene una
			# causa conocida.
			_tuning().match_size = 2.0
			_game._port = 9211
			if not _game.host():
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true

			_game.match_flow.start_now()
			_phase = 1

		1:
			# Se esperan **dos**: uno propio y un rival al que ocultar. El segundo
			# lo pone el relleno con bots al arrancar la partida, que es el mismo
			# camino que usa una partida de verdad.
			_waited += 1
			if _game.match_flow.is_live() and _players().get_child_count() >= 2:
				_setup()
				_phase = 2
			elif _waited > 600:
				printerr("nunca hubo dos personajes en la partida")
				quit(1)
				return true

		2:
			_check_open()
			_phase = 3

		3:
			_check_blocked()
			_phase = 4

		4:
			_check_ghost()
			_phase = 5

		5:
			_check_shelf()
			_phase = 6

		6:
			_check_darkness()
			_phase = 7

		7:
			_check_reveal()
			_phase = 8

		8:
			_check_death()
			_phase = 9

		9:
			print("")
			if _failures == 0:
				print("OK: el fog oculta y muestra a quien corresponde")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


## Un rival de mentira al lado del propio, y la pared todavía sin poner.
func _setup() -> void:
	_vision = _game.get_node("Vision")

	# [b]Se le apaga el `_process` automático y se lo llama a mano.[/b] Si no, el
	# motor lo corre entre una comprobación y la siguiente, con el bot ya movido de
	# donde esta prueba lo plantó: el rival volvía a la vista y se volvía a esconder
	# por su cuenta, y aparecían fantasmas que ninguna línea de la prueba pidió. Una
	# prueba que compite con el juego por el mismo reloj no mide lo que cree.
	_vision.set_process(false)

	for node in _players().get_children():
		if node.is_local_player():
			_mine = node
		else:
			_other = node

	_check(_players().get_child_count() == 2,
		"la partida de prueba tiene exactamente dos personajes (tiene %d)"
		% _players().get_child_count())

	_pin()

	# [b]Y se barren los fantasmas que ya dejó la partida.[/b] El fog viene
	# funcionando desde que aparecieron los personajes: el bot nace en el otro
	# extremo del mapa y fuera de vista, así que para cuando esta prueba toma el
	# control ya hay uno legítimo dando vueltas. Contarlo haría fallar a la prueba
	# por algo que está bien.
	_clear_ghosts()


## Cuántos fantasmas hay ahora mismo en el mundo.
func _count_ghosts() -> int:
	var total := 0
	for node in _game.get_node("Projectiles").get_children():
		if node.get_script() == Ghost:
			total += 1

	return total


func _clear_ghosts() -> void:
	for node in _game.get_node("Projectiles").get_children():
		if node.get_script() == Ghost:
			node.free()


## Vuelve a plantar a los dos donde tienen que estar.
##
## [b]Hace falta antes de cada comprobación y no una sola vez al principio.[/b] El
## rival es un bot y el bot camina: entre un cuadro y el siguiente se corre solo, y
## una prueba que depende de dónde está alguien que se mueve falla de a ratos, que
## es peor que fallar siempre.
func _pin(where: Vector2 = LIT_SPOT, from: Vector2 = WATCHER) -> void:
	_mine.position = from
	_mine.force_update_transform()
	_other.position = where
	_other.force_update_transform()


## Pone un bloque entre los dos, sacando el anterior si había.
##
## Se usa `free()` y no `queue_free()` a propósito: la prueba avanza de a un cuadro
## y necesita que el obstáculo viejo ya no esté cuando arma el siguiente.
func _obstruct(at: Vector2, size: Vector2, blocks_sight: bool) -> void:
	if is_instance_valid(_obstacle):
		_obstacle.free()

	var block := BLOCK.instantiate()
	block.size = size
	block.position = at
	block.blocks_sight = blocks_sight
	_game.get_node("Level/Geometry").add_child(block)
	_obstacle = block


## Cuánto se está dibujando al rival, de 0 a 1.
##
## Es lo que se ve en pantalla y no lo que el fog cree: si el rig quedara prendido
## con alfa 0, o apagado con alfa 1, la prueba tiene que fallar igual.
func _drawn() -> float:
	return _rig().modulate.a if _rig().visible else 0.0


## A campo abierto se ve.
func _check_open() -> void:
	print("A campo abierto:")

	_pin()

	_vision._process(0.016)

	_check(is_equal_approx(_drawn(), 1.0),
		"un rival iluminado y sin nada en el medio se dibuja entero (alfa %.2f)" % _drawn())
	_check(_aura().visible, "y su aura también")

	# Y ahora la pared, para el cuadro siguiente.
	_obstruct(WALL, WALL_SIZE, true)


## Con una pared en el medio no.
func _check_blocked() -> void:
	print("Con una pared en el medio:")

	_pin()

	_vision._process(0.016)

	_check(_drawn() == 0.0, "un rival tapado por una pared no se dibuja")
	_check(not _aura().visible,
		"y su aura tampoco, que es lo que lo delataría a través de la pared")
	_check(_mine.get_node("Visuals/Rig").visible,
		"el personaje propio nunca se oculta a sí mismo")


## Perderlo de vista deja la última posición conocida.
func _check_ghost() -> void:
	print("Al perderlo de vista:")

	var ghosts := _count_ghosts()
	var at := Vector2.ZERO
	for node in _game.get_node("Projectiles").get_children():
		if node.get_script() == Ghost:
			at = node.global_position

	_check(ghosts == 1, "queda un fantasma en la última posición conocida (hay %d)" % ghosts)
	if ghosts == 1:
		_check(at.distance_to(LIT_SPOT) < 1.0,
			"y está donde estaba él, no donde está ahora (%s)" % at)

	# Y uno solo: el fantasma sale en la transición, no en cada cuadro que sigue
	# oculto. Sin esto se apilarían sesenta por segundo.
	_pin()
	_vision._process(0.016)
	_vision._process(0.016)

	var again := _count_ghosts()
	_check(again == 1, "y no se apila uno por cuadro mientras sigue escondido (hay %d)" % again)

	# El mismo bloque otra vez, ahora sin tapar la vista.
	_obstruct(WALL, WALL_SIZE, false)


## El mismo cuerpo que recién escondía, con `blocks_sight` apagado, deja de hacerlo.
##
## Es la regla que se pidió después de verlo funcionando: que a un rival no se lo
## vea porque hay un entrepiso en el medio se lee como una falla del juego y no como
## una posición. Frenar cuerpos y esconder gente dejaron de ser lo mismo.
func _check_shelf() -> void:
	print("El mismo bloque sin tapar la vista:")

	_pin()
	_vision._process(0.016)

	_check(is_equal_approx(_drawn(), 1.0),
		"con blocks_sight apagado deja de esconder (alfa %.2f)" % _drawn())
	_check(_obstacle.collision_layer & Surface.WORLD_LAYER != 0,
		"pero sigue frenando cuerpos y balas")
	_check(_obstacle.collision_layer & Surface.SIGHT_LAYER == 0,
		"y está fuera de la capa que mira la vista")

	_check_level_pieces()

	# Fuera todo: lo que sigue mide luz y no geometría.
	if is_instance_valid(_obstacle):
		_obstacle.free()


## Y el mapa de verdad tiene la casilla puesta donde corresponde.
##
## Sin esto la propiedad podría andar perfecto y el mapa seguir escondiendo gente
## debajo de cada plataforma, que es exactamente el síntoma que había que arreglar.
func _check_level_pieces() -> void:
	var platforms_hiding: Array[String] = []
	var walls_blind: Array[String] = []

	for node in _game.get_node("Level/Geometry").get_children():
		if node == _obstacle or not (node is StaticBody2D):
			continue

		var hides: bool = node.collision_layer & Surface.SIGHT_LAYER != 0
		# Un piso es chato y largo. El techo del mapa también, pero no es para pisar.
		var is_floor: bool = node.size.y == 24.0 and node.size.x > 24.0 and node.name != &"Ceiling"
		if is_floor and hides:
			platforms_hiding.append(String(node.name))
		elif not is_floor and not hides:
			walls_blind.append(String(node.name))

	_check(platforms_hiding.is_empty(),
		"ninguna plataforma del mapa esconde gente%s" % (
			"" if platforms_hiding.is_empty() else " (esconden: %s)" % ", ".join(platforms_hiding)))
	_check(walls_blind.is_empty(),
		"y el suelo y las paredes sí%s" % (
			"" if walls_blind.is_empty() else " (no tapan: %s)" % ", ".join(walls_blind)))


## La oscuridad esconde, y lo hace de a poco.
##
## Se miden los tres puntos sin nada en el medio, así que lo único que puede mover
## el resultado es cuánta luz les llega.
func _check_darkness() -> void:
	print("Sin nada en el medio, según la luz:")

	_pin(LIT_SPOT)
	_vision._process(0.016)
	var lit := _drawn()

	_pin(FADING_SPOT)
	_vision._process(0.016)
	var fading := _drawn()

	_pin(DARK_SPOT)
	_vision._process(0.016)
	var dark := _drawn()

	print("    alfa: bajo el farol %.2f · a mitad de camino %.2f · en el corredor %.2f"
		% [lit, fading, dark])

	_check(is_equal_approx(lit, 1.0), "bajo una lámpara se ve entero")
	_check(dark == 0.0, "lejos de toda lámpara desaparece")
	_check(fading > 0.0 and fading < 1.0,
		"y en el medio se va atenuando en vez de cortarse de golpe")
	_check(lit > fading and fading > dark, "cuanto más lejos de la luz, menos se ve")

	# [b]Y el mismo punto oscuro, de cerca, se ve entero.[/b] Es la regla que se
	# pidió después de jugarlo: un rival a dos cuerpos tuyo desapareciendo porque le
	# falta un farol no se lee como sigilo, se lee como que el juego se rompió.
	_pin(DARK_SPOT, NEAR_WATCHER)
	_vision._process(0.016)
	_check(is_equal_approx(_drawn(), 1.0),
		"pero de cerca se ve igual, aunque esté en el mismo rincón oscuro (alfa %.2f)"
		% _drawn())

	# [b]Y sin fantasma.[/b] Apagarse por oscuridad no deja marca: el fantasma es
	# para el corte seco de meterse detrás de algo, que es cuando el jugador sabe
	# dónde entró. De la oscuridad no sabe nada, y una marca sería regalarle una
	# posición que nadie vio.
	# [b]Y se lo camina, no se lo teletransporta.[/b] Saltar de un punto iluminado a
	# uno oscuro en un cuadro es un corte, y el fog lo trata como tal —con razón:
	# desde su lugar es indistinguible de meterse detrás de una pared. Lo que hay que
	# comprobar es lo que pasa de verdad, que es alguien alejándose caminando.
	_clear_ghosts()
	for i in range(FADE_STEPS + 1):
		_pin(FADING_SPOT.lerp(DARK_SPOT, float(i) / float(FADE_STEPS)))
		_vision._process(0.016)

	_check(_count_ghosts() == 0,
		"desvanecerse alejándose de la luz no deja fantasma (hay %d)" % _count_ghosts())


## El ítem de rayos X atraviesa la pared.
func _check_reveal() -> void:
	print("Con visión de rayos X:")

	_pin(DARK_SPOT)

	_vision.reveal(1.0)
	_vision._process(0.016)

	_check(is_equal_approx(_drawn(), 1.0),
		"revelar muestra entero al rival aunque esté a oscuras (alfa %.2f)" % _drawn())

	# Y se acaba solo.
	_vision._process(2.0)
	_check(not _vision.is_revealing(), "y se apaga cuando se le termina el tiempo")
	_check(_drawn() == 0.0, "y el rival vuelve a esconderse")


## Muerte y fog son dos razones distintas para el mismo dibujo.
##
## Es el caso que justifica que haya una sola función que decida: un rival que
## muere escondido y reaparece a la vista tiene que volver a verse.
func _check_death() -> void:
	print("Muerto y escondido a la vez:")

	_pin()

	_other.dead = true
	_other._apply_death_state()
	_check(_drawn() == 0.0, "un muerto no se dibuja")

	# Se lo destapa: sigue muerto, así que sigue sin verse.
	_vision.reveal(1.0)
	_vision._process(0.016)
	_check(_drawn() == 0.0, "destaparlo no resucita a un muerto")

	# Y vuelve a la vida estando revelado.
	_other.dead = false
	_other._apply_death_state()
	_check(is_equal_approx(_drawn(), 1.0), "y al revivir a la vista se vuelve a dibujar")


## El autoload de ajustes. Desde un script de `--script` no está el identificador
## global, así que se lo busca por nodo, igual que las otras pruebas.
func _tuning() -> Node:
	return root.get_node("Tuning")


func _players() -> Node:
	return _game.get_node("Players")


func _rig() -> Node2D:
	return _other.get_node("Visuals/Rig")


func _aura() -> Node2D:
	return _other.get_node("Visuals/Aura")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
	else:
		printerr("  [FALLA] %s" % description)
		_failures += 1
