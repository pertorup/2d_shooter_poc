extends SceneTree
## Verificación de las escaleras. Se corre con:
##   godot --headless --script res://scripts/check_ladders.gd
##
## Dos partes. Primero las reglas de agarre contra rectángulos, que son
## aritmética y se prueban solas. Después la partida de verdad, porque lo que
## importa —que el personaje suba, que se detenga al soltar, que se pueda
## disparar trepando— solo se ve simulando.
##
## La regla que más vale la pena tener escrita es la del conflicto entre subir y
## saltar: W es la misma tecla para las dos cosas. Parado al pie de la escalera
## tiene que subir, y parado arriba de todo tiene que saltar. Un cambio en los
## márgenes de `climbing.gd` rompe una de las dos sin tocar la otra.

const Climbing := preload("res://scripts/climbing.gd")
const Ladder := preload("res://scripts/ladder.gd")

## Las mismas medidas del personaje.
const HALF: float = 24.0

var _failures: int = 0
var _game: Node
var _phase: int = 0
var _waited: int = 0
var _victim: Node
var _start_y: float = 0.0
var _climbed_y: float = 0.0


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	match _phase:
		0:
			_check_rules()
			_game._port = 9209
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
			_press_up()
			_phase = 3

		3:
			# Un cuadro después: _process ya corrió y armó el buffer del salto.
			_check_input_semantics()
			_start_climbing()
			_check_climbed()
			_check_release()
			_phase = 5

		5:
			print("")
			if _failures == 0:
				print("OK: las escaleras se agarran, se suben y se sueltan como corresponde")
			else:
				printerr("FALLARON %d comprobaciones" % _failures)

			quit(1 if _failures > 0 else 0)
			return true

	return false


# ---------------------------------------------------------------------------

## Las reglas de agarre, contra una escalera de prueba que va de una plataforma a
## 688 hasta el piso a 1140.
func _check_rules() -> void:
	print("Reglas de agarre:")

	var surface := 688.0
	var floor_y := 1140.0
	var top := surface - Ladder.BODY_HEIGHT - Ladder.HEAD_ROOM
	var rect := Rect2(Vector2(430, top), Vector2(96, floor_y - top))

	var at_floor := Vector2(478, floor_y - HALF)
	var at_top := Vector2(478, surface - HALF)
	var midway := Vector2(478, 900)

	# El conflicto W: subir contra saltar.
	_check(Climbing.can_climb_up(rect, at_floor, HALF),
		"al pie de la escalera, W agarra para subir")
	_check(not Climbing.can_climb_up(rect, at_top, HALF),
		"parado arriba de todo, W NO agarra (salta como en cualquier lado)")

	# El conflicto S: bajar contra agacharse.
	_check(Climbing.can_climb_down(rect, at_top, HALF),
		"parado arriba, S agarra para bajar")
	_check(not Climbing.can_climb_down(rect, at_floor, HALF),
		"parado en el piso, S NO agarra (se agacha)")

	# Estando en la escalera se puede ir para los dos lados.
	_check(Climbing.can_climb_up(rect, midway, HALF), "a mitad de escalera se puede subir")
	_check(Climbing.can_climb_down(rect, midway, HALF), "a mitad de escalera se puede bajar")

	# Pasar corriendo por delante no engancha: la zona no toca a quien va por el
	# piso fuera de su ancho.
	_check(Climbing.ladder_at([rect], Vector2(300, floor_y - HALF)) == -1,
		"corriendo por afuera de la escalera no hay agarre")
	_check(Climbing.ladder_at([rect], at_floor) == 0, "al pie sí lo hay")

	# Los topes: arriba los pies quedan sobre la superficie, no clavados en ella.
	var top_y := Climbing.clamp_y(rect, -10000.0, HALF)
	var feet := top_y + HALF
	print("    tope de arriba: pies en y=%.0f, superficie en y=%.0f (%.0f px de luz)" % [
		feet, surface, surface - feet,
	])
	_check(feet < surface, "arriba de todo los pies quedan por encima de la plataforma")
	_check(surface - feet <= 20.0, "pero no tan alto como para quedar flotando")

	var bottom_y := Climbing.clamp_y(rect, 10000.0, HALF)
	_check(is_equal_approx(bottom_y + HALF, floor_y),
		"el tope de abajo deja los pies en el piso")


# ---------------------------------------------------------------------------

func _players() -> Node:
	return _game.get_node("Players")


func _net() -> Node:
	return root.get_node("NetworkTime")


## Aprieta W de verdad, por el mismo camino que el teclado.
func _press_up() -> void:
	_victim = _players().get_child(0)

	var event := InputEventKey.new()
	event.keycode = KEY_W
	event.pressed = true
	Input.parse_input_event(event)


## [b]La comprobación que faltaba.[/b]
##
## Subir usaba `jump`, que es de flanco: se arma con `is_action_just_pressed`, se
## consume en el gather y vale un solo tick por pulsación. Sostener W subía un
## tirón y se frenaba; había que golpear la tecla. Bajar con S andaba bien porque
## `crouch` sí es sostenida.
##
## El test anterior no podía verlo: escribía el input replicado directo y se
## salteaba `_gather()`, que es donde está la diferencia. Por eso este mira las
## dos señales después de dos gathers seguidos con la tecla apretada.
func _check_input_semantics() -> void:
	print("Señales de la tecla de subir (W apretada):")

	_victim.input._gather()
	var jump_first: bool = _victim.input.jump
	var up_first: bool = _victim.input.up

	_victim.input._gather()
	var jump_second: bool = _victim.input.jump
	var up_second: bool = _victim.input.up

	print("    gather 1: jump=%s up=%s · gather 2: jump=%s up=%s" % [
		jump_first, up_first, jump_second, up_second,
	])

	_check(up_first and up_second,
		"`up` se mantiene mientras la tecla esté apretada (es la que trepa)")
	_check(not jump_second,
		"`jump` no se sostiene: sigue siendo de flanco, para no saltar en loop")

	# Soltarla para no ensuciar lo que sigue.
	var release := InputEventKey.new()
	release.keycode = KEY_W
	release.pressed = false
	Input.parse_input_event(release)


## Pone al jugador al pie de una escalera de verdad del mapa y le aprieta W.
func _start_climbing() -> void:
	var ladders: Array = _game.get_node("Ladders").get_children()
	var rect: Rect2 = ladders[0].grab_rect()
	print("Escalera del mapa: %s" % rect)

	# Al pie, con los pies en el piso.
	_victim.position = Vector2(rect.get_center().x, rect.end.y - HALF)
	_victim.force_update_transform()
	_start_y = _victim.position.y

	print("Sube desde y=%.0f apretando W" % _start_y)

	# La simulación se llama a mano en vez de dejar correr el tick loop: el input
	# de un personaje lo reescribe su propio _gather() en cada tick —del teclado
	# si es de una persona, sintético si es un bot— así que escribirlo desde acá
	# y esperar no serviría de nada. Llamando _rollback_tick() se ejercita
	# exactamente el mismo código que corre en la partida.
	for i in 40:
		_victim.input.up = true
		_victim.input.movement = 0.0
		_victim._rollback_tick(1.0 / 60.0, _net().tick, true)


func _check_climbed() -> void:
	_climbed_y = _victim.position.y
	var subio: float = _start_y - _climbed_y

	print("Después de 40 ticks: y=%.0f (subió %.0f px)" % [_climbed_y, subio])
	_check(_victim.on_ladder, "quedó agarrado a la escalera")
	_check(subio > 20.0, "subió mientras W estaba apretada")
	_check(is_zero_approx(_victim.velocity.x), "no se desplaza de costado trepando")

	# Disparar desde la escalera tiene que funcionar igual que parado en el piso:
	# es lo que hace que subir sea una jugada y no una pausa.
	var def: Dictionary = _victim.weapon_def()
	var before_ammo: int = _victim.weapon.state.ammo()
	_victim.weapon.fire()
	_check(_victim.weapon.state.ammo() == before_ammo - 1,
		"pudo disparar trepando (%d/%d)" % [
			_victim.weapon.state.ammo(), int(def["magazine_size"]),
		])
	_check(_victim.on_ladder, "y disparar no lo soltó de la escalera")


## Soltar la tecla frena; A o D suelta la escalera.
func _check_release() -> void:
	_victim.input.up = false
	_victim.input.shoot = false

	# Un par de ticks quieto.
	var before: float = _victim.position.y
	for i in 4:
		_victim._rollback_tick(1.0 / 60.0, _net().tick, true)

	print("Soltando W: y=%.0f -> y=%.0f" % [before, _victim.position.y])
	_check(absf(_victim.position.y - before) < 2.0,
		"soltando la tecla se queda quieto en la escalera")
	_check(_victim.on_ladder, "y sigue agarrado")

	# Ahora A: tiene que soltarse.
	_victim.input.movement = -1.0
	_victim._rollback_tick(1.0 / 60.0, _net().tick, true)
	_check(not _victim.on_ladder, "A o D suelta la escalera")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
