extends SceneTree
## Verificación de la muerte y la reaparición. Se corre con:
##   godot --headless --script res://scripts/check_respawn.gd
##
## Levanta la partida de verdad con bots y mata a uno, porque lo que hay que
## comprobar no es aritmética: es que el personaje quede oculto, que el cuerpo se
## mueva **mientras** está oculto, que las balas dejen de pegarle y que vuelva
## entero. Nada de eso se puede ver desde un objeto suelto.
##
## El teletransporte al morir en vez de al revivir es lo que arregla el parpadeo:
## antes el respawn era instantáneo y el cuerpo cruzaba el mapa mientras se lo
## estaba dibujando, así que entre la corrección del servidor, la re-simulación
## del rollback y la interpolación entre ticks el personaje aparecía en varios
## lugares en unos pocos cuadros.

## Espera corta para que la prueba no dure lo que dura una partida.
const ESPERA: float = 1.0

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0

var _victim: Node
var _died_at: Vector2
var _hidden_while_dead: bool = true
var _moved_while_hidden: bool = false

## Se mide en ticks de red y no en cuadros: headless corre a los cuadros que
## puede, así que contar iteraciones de _process mediría la velocidad de la
## máquina y no la espera configurada.
var _death_tick: int = 0

var _view_stayed: bool = true


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_game._port = 9208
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
			if _game.match_flow.is_live() and _players().get_child_count() > 1:
				_tuning().respawn_seconds = ESPERA
				_phase = 2
			elif _waited > 600:
				printerr("los jugadores nunca aparecieron")
				quit(1)
				return true

		2:
			_kill_a_bot()
			_phase = 3

		3:
			_watch_while_dead()
			if not _victim.dead:
				_verify_back()
				_kill_local()
				_phase = 5
			elif _waited > 900:
				_check(false, "el personaje volvió a la vida dentro del plazo")
				_phase = 4

		5:
			_waited += 1
			if not _victim.dead:
				_verify_view_back()
				_phase = 4
			elif _waited > 900:
				_check(false, "el jugador propio volvió a la vida dentro del plazo")
				_phase = 4
			elif _victim.view_position().distance_to(_died_at) > 1.0:
				_view_stayed = false

		4:
			print("")
			if _failures == 0:
				print("OK: la muerte oculta al personaje y la reaparición lo devuelve entero")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


## Los autoloads no están resueltos en tiempo de compilación en una corrida con
## --script, así que se los busca por nodo. Es la misma razón por la que game.gd
## usa preload en vez de class_name.
func _tuning() -> Node:
	return root.get_node("Tuning")


func _net() -> Node:
	return root.get_node("NetworkTime")


func _players() -> Node:
	return _game.get_node("Players")


func _kill_a_bot() -> void:
	for player in _players().get_children():
		if player.name.to_int() < 0:
			_victim = player
			break

	# [b]Se apaga el fog para esta prueba.[/b] Acá se mide una sola cosa: que morir
	# esconda el cuerpo, que el salto al punto de aparición ocurra mientras está
	# escondido, y que al volver se dibuje. Desde que la oscuridad y las paredes
	# también esconden, un bot que reaparece lejos o en un rincón sin luz sigue sin
	# verse —correctamente— y esta prueba fallaba por algo que está bien. El cruce
	# entre las dos razones tiene su propia prueba en `check_vision.gd`.
	_game.get_node("Vision").set_process(false)
	for player in _players().get_children():
		player.set_seen(1.0)

	print("Matando al bot %s (espera de %.1f s)" % [_victim.name, ESPERA])
	_died_at = _victim.global_position
	_victim.weapon.state.set_ammo(0)
	_victim.take_damage(100000)
	_waited = 0
	_death_tick = _net().tick

	_check(_victim.dead, "queda marcado como muerto")
	_check(_victim.health <= 0, "queda sin vida")
	_check(_victim.respawn_tick > _net().tick, "tiene agendada la vuelta")

	# El punto clave: el cuerpo ya se movió, pero el dibujo está oculto. Es lo que
	# hace que el salto no se vea.
	_check(not _victim.get_node("Visuals/Rig").visible,
		"el dibujo queda oculto apenas muere")


## La cámara es solo del jugador de esta máquina, así que hay que matarlo a él.
func _kill_local() -> void:
	_victim = _players().get_node(str(_game.multiplayer.get_unique_id()))
	print("Matando al jugador propio")
	_waited = 0
	# Donde se lo dibujaba: es donde tiene que quedarse mirando.
	_died_at = _victim.drawn_position()
	_victim.take_damage(100000)
	_check(_victim.dead, "queda marcado como muerto")


func _verify_view_back() -> void:
	_check(_view_stayed, "la cámara se queda donde murió toda la espera")
	_check(_victim.global_position.distance_to(_died_at) > 1.0, "aunque el cuerpo ya se haya ido")
	_check(not _victim.get_node("Visuals/Camera2D").top_level, "y vuelve a seguirlo al revivir")


func _watch_while_dead() -> void:
	_waited += 1
	if not _victim.dead:
		return

	if _victim.get_node("Visuals/Rig").visible:
		_hidden_while_dead = false

	if _victim.global_position.distance_to(_died_at) > 1.0:
		_moved_while_hidden = true


func _verify_back() -> void:
	# Tipo explícito: _net() devuelve Node, así que su .tick es Variant.
	var elapsed: int = _net().tick - _death_tick
	print("Volvió a los %d ticks de red (%.2f s)" % [elapsed, float(elapsed) / 60.0])

	_check(_hidden_while_dead, "estuvo oculto durante toda la espera")
	_check(_moved_while_hidden,
		"el cuerpo se teletransportó **mientras** estaba oculto (a %.0f px de donde murió)" % [
			_victim.global_position.distance_to(_died_at)
		])

	_check(_victim.get_node("Visuals/Rig").visible, "vuelve a verse al reaparecer")
	_check(_victim.health == roundi(_tuning().max_health), "vuelve con la vida entera")

	# Lo pedido: reaparecer recarga el arma sola. Se lo dejó en 0 antes de morir.
	var def: Dictionary = _victim.weapon_def()
	_check(_victim.weapon.state.ammo() == int(def["magazine_size"]),
		"vuelve con el cargador lleno (%d/%d de %s)" % [
			_victim.weapon.state.ammo(), int(def["magazine_size"]), def["name"],
		])

	# La espera configurada tiene que ser la que se cumplió, con margen de unos
	# pocos ticks por el redondeo.
	var esperados := int(ESPERA * 60.0)
	_check(absi(elapsed - esperados) <= 4,
		"la espera duró lo configurado (%d ticks de red contra %d)" % [elapsed, esperados])


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
