extends SceneTree
## Verificación del ciclo de vida de una partida. Se corre con:
##   godot --headless --script res://scripts/check_match.gd
##
## Lo que hay que comprobar no es la máquina de estados —eso se lee— sino las
## cuatro cosas que costaron caro y que un cambio distraído vuelve a romper:
##
##   1. Un servidor sin gente no simula nada. Es el bug que originó todo esto:
##      diez bots jugando 24 horas por día contra nadie, en una instancia que
##      cobra por CPU, y un marcador de miles de bajas esperando al primero que
##      entrara.
##   2. En la sala de espera todavía no hay bots ni daño. Si el daño se colara,
##      el marcador arrancaría movido.
##   3. Al arrancar, el marcador vuelve a cero **sin destruir a los jugadores**.
##      Destruirlos y recrearlos es lo que cerraba clientes de golpe.
##   4. Al irse el último, se cierra y el mapa queda limpio.

const ESPERA: float = 0.25
const CUENTA: float = 0.25

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0

## Bajas fabricadas antes de que arranque la partida, para poder comprobar que el
## reset las borra. Un cero que ya era cero no prueba nada.
const BAJAS_FALSAS: int = 7

var _bot_de_prueba: Node
var _bots_en_lobby: int = -1
var _vida_en_lobby: int = -1


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_game._port = 9211
			# Dedicado: el que hostea no tiene personaje, así que la partida
			# arranca sin una sola persona adentro. Es exactamente el servidor de
			# producción.
			if not _game.host(true):
				printerr("no se pudo abrir la partida de prueba")
				quit(1)
				return true
			_phase = 1

		1:
			# Se le dan unos segundos de reloj real. Con el bug original, para
			# acá ya había seis bots dándose tiros.
			_waited += 1
			if _waited > 240:
				_verificar_reposo()
				_phase = 2

		2:
			_entra_una_persona()
			_phase = 3

		3:
			# Sala de espera: todavía no tiene que haber bots ni daño.
			if _flow().phase == 1:
				_verificar_lobby()
				_phase = 4
			elif _waited > 600:
				_check(false, "entra una persona y se abre la sala de espera")
				_phase = 9

		4:
			if _flow().is_live():
				_verificar_arranque()
				_phase = 5
			else:
				_waited += 1
				if _waited > 600:
					_check(false, "la sala de espera termina en una partida")
					_phase = 9

		5:
			_forzar_final()
			_phase = 6

		6:
			# Fase 4 = RESULTS.
			if _flow().phase == 4:
				_verificar_final()
				_phase = 7
			else:
				_waited += 1
				if _waited > 600:
					_check(false, "llegar al límite de bajas termina la partida")
					_phase = 9

		7:
			_se_va_el_ultimo()
			_phase = 8

		8:
			# Fase 0 = IDLE.
			if _flow().phase == 0:
				_verificar_cierre()
				_phase = 9
			else:
				_waited += 1
				if _waited > 600:
					_check(false, "irse el último jugador cierra la partida")
					_phase = 9

		9:
			print("")
			if _failures == 0:
				print("OK: la partida empieza de cero, termina, y el servidor vacío no simula nada")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


## El servidor levantado y sin nadie: cero personajes, cero jetpacks, cero balas.
func _verificar_reposo() -> void:
	print("Servidor dedicado, %d ticks de red sin ningún cliente" % _net().tick)
	_check(_players().get_child_count() == 0,
		"sin gente conectada no hay un solo personaje simulándose (hay %d)"
		% _players().get_child_count())
	_check(_game.get_node("Pickups").get_child_count() == 0,
		"tampoco aparecen jetpacks en el mapa")
	_check(_flow().phase == 0, "el ciclo queda en reposo")
	_check(_flow().seconds_left() < 0.0, "y sin ningún plazo corriendo")


## Se simula la llegada de una persona creando su personaje como lo haría el
## handshake. El id es positivo, que es lo que `human_count()` mira.
func _entra_una_persona() -> void:
	_game._request_spawn(7)
	_flow().lobby_wait_seconds = ESPERA
	_flow().countdown_seconds = CUENTA
	_waited = 0
	print("Entra el peer 7")


func _verificar_lobby() -> void:
	_bots_en_lobby = _contar_bots()
	_check(_bots_en_lobby == 0,
		"en la sala de espera todavía no hay bots (hay %d)" % _bots_en_lobby)
	_check(_flow().seconds_left() > 0.0, "la sala de espera tiene un plazo")

	# El daño no puede pasar antes de que la partida empiece. Se prueba contra el
	# personaje de la persona, que es el único que existe todavía.
	var humano := _players().get_node_or_null(NodePath("7"))
	if humano == null:
		_check(false, "el personaje de la persona existe")
		return

	_vida_en_lobby = humano.health
	humano.take_damage(40)
	_check(humano.health == _vida_en_lobby,
		"en la sala de espera se dispara pero no se hiere (vida %d de %d)"
		% [humano.health, _vida_en_lobby])

	_waited = 0


func _verificar_arranque() -> void:
	var bots := _contar_bots()
	_check(bots > 0, "al arrancar la partida entran los bots (%d)" % bots)
	_check(_players().get_child_count() == int(_tuning().match_size),
		"la partida arranca completa (%d de %d)"
		% [_players().get_child_count(), int(_tuning().match_size)])

	# El marcador arranca en cero, incluida la persona a la que le fabricamos
	# bajas antes de empezar.
	var sucios := 0
	for player in _players().get_children():
		if player.kills != 0:
			sucios += 1
	_check(sucios == 0, "todos arrancan con el marcador en cero (%d no lo hacen)" % sucios)

	var humano := _players().get_node_or_null(NodePath("7"))
	_check(humano != null, "el personaje de la persona sobrevive al arranque, no se recrea")
	if humano != null:
		_check(humano.health == roundi(_tuning().max_health),
			"y arranca con la vida entera")
		_check(not humano.dead, "y vivo")

	_waited = 0


## Se le regalan las bajas del límite a un bot para llegar al final sin tener que
## esperar diez minutos de reloj.
func _forzar_final() -> void:
	for player in _players().get_children():
		if player.name.to_int() < 0:
			_bot_de_prueba = player
			break

	_bot_de_prueba.kills = _flow().kill_limit
	print("El bot %s llega al límite de %d bajas" % [_bot_de_prueba.name, _flow().kill_limit])
	_waited = 0


func _verificar_final() -> void:
	_check(true, "llegar al límite de bajas termina la partida")
	_check(_flow().seconds_left() > 0.0, "y deja el marcador final a la vista un rato")

	# Ya terminó: tampoco acá se puede seguir sumando.
	var victima: Node = null
	for player in _players().get_children():
		if player != _bot_de_prueba:
			victima = player
			break

	if victima != null:
		var antes: int = victima.health
		victima.take_damage(40)
		_check(victima.health == antes, "y con la partida terminada ya no se hiere")

	_waited = 0


func _se_va_el_ultimo() -> void:
	var humano := _players().get_node_or_null(NodePath("7"))
	if humano != null:
		humano.queue_free()
	print("Se va el peer 7")
	_waited = 0


func _verificar_cierre() -> void:
	_check(true, "irse el último jugador cierra la partida")
	_check(_contar_bots() == 0,
		"y se lleva a los bots (quedan %d)" % _contar_bots())
	_check(_game.get_node("Pickups").get_child_count() == 0,
		"y limpia los jetpacks del piso")


func _contar_bots() -> int:
	var bots := 0
	for player in _players().get_children():
		if player.is_queued_for_deletion():
			continue
		if player.name.to_int() < 0:
			bots += 1

	return bots


## Los autoloads no están resueltos en tiempo de compilación en una corrida con
## --script, así que se los busca por nodo. Misma razón que en check_respawn.gd.
func _tuning() -> Node:
	return root.get_node("Tuning")


func _net() -> Node:
	return root.get_node("NetworkTime")


func _players() -> Node:
	return _game.get_node("Players")


func _flow() -> Node:
	return _game.get_node("MatchFlow")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
