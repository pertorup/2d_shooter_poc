extends SceneTree
## Verificación del jetpack. Se corre con:
##   godot --headless --script res://scripts/check_jetpack.gd
##
## Primero las reglas puras —cuándo empuja, cómo acelera, cómo se gasta— y
## después la partida de verdad, porque lo que importa es que aparezca uno en el
## mapa, que levantarlo lo saque del piso y se lo dé al jugador, que volar gaste
## el tanque y que al morir se pierda.
##
## El jetpack tiene tecla propia (la barra espaciadora por defecto, reasignable
## en F1), así que ya no compite con el salto ni con trepar: anda apretada, se
## corta al soltarla, y da igual estar en el piso o en el aire.

const Jetpack := preload("res://scripts/jetpack.gd")

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0
var _victim: Node

## Cuantos ticks atras se fuerza a rehacer el rollback.
##
## [b]Es lo que separa esta prueba de la realidad.[/b] En un listen server sin
## clientes, netfox rehace UN solo tick por cuadro: el tick mas viejo del bucle y
## el tick nuevo son el mismo. Contra un servidor de verdad no: el bucle arranca
## en el tick mas viejo que trajo el paquete de input —unos diez con la
## redundancia puesta, y hasta sesenta con jitter— asi que cada cuadro se rehacen
## decenas de ticks ya simulados.
##
## Esa diferencia escondio una regresion real: el jetpack se aplicaba en el tick
## nuevo, y al cuadro siguiente el rollback restauraba un estado anterior al
## pickup y lo borraba. Todas las pruebas pasaban y el jetpack estaba roto en
## produccion. Diez ticks alcanzan para reproducirlo.
##
## [b]Y hay que encenderlo ANTES de levantar el jetpack.[/b] Encendido despues, el
## bucle arranca en un tick que YA tiene el jetpack grabado, restaura eso y no
## rompe nada: la prueba pasa con el bug puesto. Tambien comprobado.
const PROFUNDIDAD: int = 10

var _rollback_desde: int = 0
var _fuel_antes: float = 0.0


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_check_rules()
			_game._port = 9213
			if not _game.host():
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true
			# Sin sala de espera: esta prueba mide otra cosa y los veinticinco
			# segundos del ciclo normal la harian medir el reloj de la maquina.
			# Ver [method MatchFlow.start_now].
			_game.match_flow.start_now()
			_phase = 1

		1:
			# [b]Se espera a que la partida este EN JUEGO, no solo a que haya
			# personajes.[/b] El personaje propio aparece al abrir el servidor,
			# o sea durante la sala de espera, y el arranque de la partida
			# resetea a todo el mundo: cualquier cosa que esta prueba prepare
			# antes de ese momento queda borrada. Costo dos de cada cuatro
			# corridas de check_jetpack antes de verse.
			_waited += 1
			if _game.match_flow.is_live() and _players().get_child_count() > 0:
				_phase = 2
			elif _waited > 600:
				printerr("los jugadores nunca aparecieron")
				quit(1)
				return true

		2:
			_check_spawn()
			# [b]Se enciende ANTES de levantar el jetpack, y ese orden es todo.[/b]
			# Ver _forzar_rollback_profundo.
			_forzar_rollback_profundo()
			_phase = 3

		3:
			# El spawn viaja por MultiplayerSpawner: el nodo aparece al frame
			# siguiente de pedirlo.
			_check_pickup()
			_waited = 0
			_phase = 4

		4:
			# Unos ticks con el tick loop de netfox corriendo de verdad: es lo
			# que comprueba que el estado sobreviva al rollback.
			#
			# [b]Se espera al tick y no a un numero de cuadros.[/b] Contando
			# cuadros esta prueba fallaba una de cada dos corridas y no por el
			# jetpack: headless corre los cuadros que puede, y veinte de ellos no
			# garantizan un solo tick de red. Cuando el tick loop no llegaba a
			# correr, el pickup seguia agendado y la prueba lo leia como "el
			# jetpack se perdio". Es el mismo error que el proyecto ya documenta
			# —un cero en una metrica puede querer decir que nada se ejecuto— y
			# la misma solucion que usa check_respawn: medir en ticks de red.
			_waited += 1
			if not _victim._pickup_pending and _victim.has_jetpack:
				_check_survives_rollback()
				_phase = 5
			elif _waited > 900:
				# Se llego al techo: se comprueba igual, para que la falla diga
				# que el jetpack no se aplico y no que la prueba se colgo.
				_check_survives_rollback()
				_phase = 5

		5:
			# Un rato mas rehaciendo el pasado, para que el bucle pase por el tick
			# del pickup muchas veces y no una sola.
			_waited += 1
			if _net().tick > _rollback_desde + PROFUNDIDAD * 4:
				_check_sobrevive_rollback_profundo()
				_soltar_rollback_profundo()
				_phase = 6

		6:
			_check_flight()
			_phase = 8

		8:
			_check_lost_on_death()
			_phase = 9

		9:
			print("")
			if _failures == 0:
				print("OK: el jetpack aparece, se levanta, vuela, se gasta y se pierde al morir")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


# ---------------------------------------------------------------------------

func _check_rules() -> void:
	print("Reglas del empuje:")

	# Tecla propia: ya no importa dónde esté parado.
	_check(Jetpack.can_thrust(true, 3.0, true), "con tanque y el acelerador apretado, empuja")
	_check(Jetpack.can_thrust(true, 0.2, true),
		"también apoyado en el piso: despegar es apretar el acelerador")
	_check(not Jetpack.can_thrust(true, 3.0, false),
		"soltando la tecla deja de empujar y vuelve a caer")
	_check(not Jetpack.can_thrust(true, 0.0, true), "sin combustible no empuja")
	_check(not Jetpack.can_thrust(false, 3.0, true), "sin jetpack tampoco")

	# El degradé de la barra: verde lleno, rojo vacío, y el medio amarillo.
	var Gauge := load("res://scripts/jetpack_gauge.gd")
	var lleno: Color = Gauge.fuel_color(1.0)
	var medio: Color = Gauge.fuel_color(0.5)
	var vacio: Color = Gauge.fuel_color(0.0)
	print("    barra: lleno %s · medio %s · vacío %s" % [lleno.to_html(false), medio.to_html(false), vacio.to_html(false)])
	_check(lleno.g > lleno.r, "con el tanque lleno la barra es verde")
	_check(vacio.r > vacio.g, "vacía es roja")
	_check(medio.r > 0.9 and medio.g > 0.7, "y a la mitad pasa por amarillo, no por marrón")
	_check(Gauge.fuel_color(0.75).r < medio.r, "el cambio es progresivo, no por escalones")

	# De menor a mayor, con techo.
	var delta := 1.0 / 60.0
	var top := 360.0
	var accel := 1500.0
	var v := 0.0
	var first := absf(Jetpack.climb_velocity(v, delta, top, accel))

	for i in 200:
		v = Jetpack.climb_velocity(v, delta, top, accel)

	print("    primer tick: %.1f px/s · sostenido: %.1f px/s (techo %.0f)" % [first, absf(v), top])
	_check(first < top * 0.25, "arranca despacio, no salta al tope de una")
	_check(is_equal_approx(absf(v), top), "sostenido llega exactamente al techo")

	# Y frena una caída en vez de sumarse a ella.
	var falling := Jetpack.climb_velocity(600.0, delta, top, accel)
	_check(falling < 600.0, "empujando durante una caída, la frena")

	# El tanque.
	var fuel := 1.0
	for i in 30:
		fuel = Jetpack.burn(fuel, delta)

	print("    medio segundo de uso deja %.2f s de tanque" % fuel)
	_check(is_equal_approx(fuel, 0.5), "el tanque se mide en segundos de uso")
	_check(is_equal_approx(Jetpack.burn(0.01, 1.0), 0.0), "no queda combustible negativo")

	_check(is_equal_approx(Jetpack.level(1.5, 3.0), 0.5), "la barra muestra la mitad a mitad de tanque")
	_check(is_equal_approx(Jetpack.level(9.0, 3.0), 1.0), "y nunca se pasa de lleno")


# ---------------------------------------------------------------------------

func _players() -> Node:
	return _game.get_node("Players")


func _pickups() -> Node:
	return _game.get_node("Pickups")


func _tuning() -> Node:
	return root.get_node("Tuning")


func _net() -> Node:
	return root.get_node("NetworkTime")


## Fuerza la aparición de uno en vez de esperar hasta un minuto.
func _check_spawn() -> void:
	print("Aparición en el mapa:")

	_victim = _players().get_child(0)
	_game._pickup_seconds_left = 0.0
	_game._tick_pickups(0.0)


func _check_pickup() -> void:
	_check(_pickups().get_child_count() > 0, "apareció un jetpack en el mapa")
	if _pickups().get_child_count() == 0:
		return

	var pickup: Node = _pickups().get_child(0)
	var known: Array = _game.level.pickup_points()
	_check(known.has(pickup.position),
		"apareció en un punto del mapa previsto (%s)" % pickup.position)

	_check(not _victim.has_jetpack, "el jugador todavía no tiene")

	# Ningún jetpack puede aparecer donde alguien reaparece: si no, se levanta
	# solo al respawnear, sin haberlo ido a buscar.
	var choques: Array = []
	for punto in known:
		if _game.level.spawn_points().has(punto):
			choques.append(str(punto))

	_check(choques.is_empty(), "ningún punto de aparición coincide con uno de respawn%s" % (
		"" if choques.is_empty() else " (chocan: %s)" % ", ".join(choques)
	))

	# Encima del objeto: es todo lo que hace falta, sin tecla de agarrar.
	#
	# [b]Y acá se lo deja ahí.[/b] La simulación no se llama a mano a propósito:
	# lo que hay que comprobar es el camino de verdad —el servidor agenda, el tick
	# loop de netfox aplica y graba— porque es el único que sobrevive al rollback.
	_victim.position = pickup.position
	_victim.force_update_transform()
	_game._collect_pickups()

	_check(_victim._pickup_pending, "tocarlo deja el pickup agendado")
	# queue_free() saca el nodo recién al final del frame, así que se pregunta por
	# la marca y no por el recuento.
	_check(pickup.is_queued_for_deletion(), "y el objeto desaparece del mapa")


## [b]La comprobación que de verdad valida el diseño.[/b]
##
## `has_jetpack` y `jetpack_fuel` son estado de rollback, así que netfox los graba
## y los restaura en cada re-simulación. Si el pickup se aplicara desde afuera de
## `_rollback_tick` —que es lo natural, porque el que decide es el servidor y lo
## decide fuera del tick— la próxima corrección restauraría el valor viejo y el
## jetpack se perdería solo unos cuadros después de levantarlo.
##
## Por eso se agenda en `_pickup_pending` y se aplica adentro de la simulación,
## igual que el respawn. Esto deja correr el tick loop de verdad para confirmarlo.
func _check_survives_rollback() -> void:
	print("Con la simulacion corriendo (%d ticks de red):" % _net().tick)
	_check(_victim.has_jetpack, "el jetpack quedó puesto y sobrevive al rollback")
	_check(is_equal_approx(_victim.jetpack_fuel, _tuning().jetpack_fuel),
		"con el tanque lleno (%.2f s)" % _victim.jetpack_fuel)


## Obliga a netfox a rehacer los ultimos PROFUNDIDAD ticks en cada bucle.
##
## `notify_resimulation_start` es la misma via por la que los sincronizadores le
## dicen a netfox desde donde rehacer; pedirlo a mano es exactamente lo que hace
## un paquete de input que llega con ticks viejos.
func _forzar_rollback_profundo() -> void:
	_rollback_desde = _net().tick
	_fuel_antes = _victim.jetpack_fuel
	var rollback := root.get_node("NetworkRollback")
	rollback.before_loop.connect(func():
		var desde: int = _net().tick - PROFUNDIDAD
		rollback.notify_resimulation_start(desde)
		# Las dos cosas, y hace falta explicar por que: `notify_resimulation_start`
		# solo agranda el rango del bucle. Quien decide si un nodo se re-simula en
		# un tick viejo es `_can_simulate`, y para el personaje propio de un listen
		# server contesta "no" —no hay input remoto que haga retroceder su tick mas
		# viejo—. Sin `mutate` el bucle recorre diez ticks y no toca a nadie: la
		# prueba pasaba igual con el bug puesto. Comprobado.
		rollback.mutate(_victim, desde)
	)
	print("Rehaciendo %d ticks por cuadro desde el tick %d:" % [PROFUNDIDAD, _rollback_desde])


## Deja de forzarlo: lo que sigue llama a `_rollback_tick` a mano y no tiene por
## que pelearse con un bucle que reescribe el pasado.
func _soltar_rollback_profundo() -> void:
	var rollback := root.get_node("NetworkRollback")
	for c in rollback.before_loop.get_connections():
		rollback.before_loop.disconnect(c["callable"])


## Lo que de verdad importa: que el jetpack sobreviva a que el rollback reescriba
## el pasado por el que se lo levanto.
func _check_sobrevive_rollback_profundo() -> void:
	_check(_victim.has_jetpack,
		"el jetpack sigue puesto despues de %d ticks rehaciendo %d ticks cada cuadro"
		% [_net().tick - _rollback_desde, PROFUNDIDAD])
	_check(_victim.jetpack_fuel > 0.0,
		"y con tanque (%.2f s)" % _victim.jetpack_fuel)


func _check_flight() -> void:
	print("Vuelo:")

	# Se vuelve a garantizar el tanque en este mismo cuadro: lo que sigue llama a
	# _rollback_tick a mano, fuera del loop de netfox, así que no puede depender
	# de lo que haya quedado grabado en el cuadro anterior.
	_victim.give_jetpack()
	_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	# En el aire y con caída libre por delante: sobre Platform8, que está 450 px
	# más abajo, y lejos de las tres escaleras —adentro de una, W agarraría en vez
	# de volar, que es lo correcto pero no es lo que se está midiendo acá.
	_victim.position = Vector2(1700, 250)
	_victim.velocity = Vector2.ZERO
	_victim.force_update_transform()

	var fuel_before: float = _victim.jetpack_fuel
	var y_before: float = _victim.position.y

	for i in 30:
		_victim.input.jetpack = true
		_victim.input.movement = 0.0
		_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	var subio: float = y_before - _victim.position.y
	var gastado: float = fuel_before - _victim.jetpack_fuel
	print("    medio segundo de empuje: subió %.0f px, gastó %.2f s" % [subio, gastado])

	_check(subio > 20.0, "empujando sube")
	_check(gastado > 0.4 and gastado < 0.6, "y gasta medio segundo de tanque")
	_check(_victim._thrusting, "el fuego queda encendido mientras empuja")

	# Soltar: vuelve a caer. Hace falta darle tiempo a la gravedad a revertir el
	# impulso acumulado —soltando a 360 px/s de subida tarda unos 17 ticks solo en
	# frenar— y eso es correcto: el personaje conserva su inercia, no se clava en
	# el aire al soltar la tecla.
	var apex: float = _victim.position.y
	for i in 60:
		_victim.input.jetpack = false
		_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	_check(_victim.velocity.y > 0.0, "soltando W la gravedad lo vuelve a tirar abajo")
	_check(_victim.position.y > apex, "y termina más abajo de donde soltó")
	_check(not _victim._thrusting, "el fuego se apaga")

	# Hasta agotarlo. Se lo vuelve a poner en el aire y sin inercia antes de
	# medir: viniendo de la caída anterior aterrizaba en una plataforma a mitad
	# de camino, y apoyado en el piso deja de gastar —que es lo correcto, pero
	# entonces lo que se estaría midiendo es el aterrizaje y no el tanque.
	_victim.position = Vector2(1700, 250)
	_victim.velocity = Vector2.ZERO
	_victim.force_update_transform()

	for i in 400:
		_victim.input.jetpack = true
		_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	_check(is_zero_approx(_victim.jetpack_fuel), "el tanque se agota con el uso")
	_check(_victim.has_jetpack, "pero el jetpack se conserva vacío (otro lo recarga)")
	_check(not _victim._thrusting, "y sin combustible deja de empujar")


func _check_lost_on_death() -> void:
	print("Al morir:")

	_victim.give_jetpack()
	_victim._rollback_tick(1.0 / 60.0, _net().tick, true)
	_check(_victim.has_jetpack and _victim.jetpack_fuel > 0.0,
		"levantar otro le rellena el tanque")

	_victim.take_damage(100000)
	# El teleport y la pérdida se aplican en el tick de la simulación.
	_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	_check(not _victim.has_jetpack, "morir lo hace perder el jetpack")
	_check(is_zero_approx(_victim.jetpack_fuel), "y el tanque queda en cero")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
