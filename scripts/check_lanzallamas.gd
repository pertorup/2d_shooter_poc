extends SceneTree
## Verificación del lanzallamas: a quién quema, qué prende y qué no atraviesa. Se corre con:
##   godot --headless --script res://scripts/check_lanzallamas.gd

var _failures: int = 0
var _game: Node
var _me: Node
var _near: Node
var _far: Node
var _index: int = -1
var _step: int = 0
var _waited: int = 0
var _started: int = 0
var _spot: Vector2
var _mark: int = 0
var _wall: StaticBody2D
var _Muerte: GDScript
var _links: Dictionary = {}
var _done: Dictionary = {}


func _initialize() -> void:
	# Dibujando: es lo que arma el chorro y las llamas.
	load("res://scripts/presentation.gd")._enabled = 1
	load("res://scripts/gore/gore.gd")._enabled = 1
	_Muerte = load("res://scripts/gore/muerte.gd")
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	_waited += 1
	if _waited > 1500:
		printerr("  [FALLA] el paso %d no terminó nunca" % _step)
		quit(1)
		return true

	var fuego: Node = _game.fuego
	var tuning := root.get_node("Tuning")
	match _step:
		0:
			_game._port = 9283
			if not _game.host():
				quit(1)
				return true
			tuning.jetpack_max_items = 0.0
			tuning.bots_loot = 0.0
			# Sin puntero: la mira queda donde se la pone.
			tuning.aim_mouse_free = 0.0
			tuning.respawn_seconds = 2.0
			_game.match_flow.start_now()
			_next()
		1:
			if _game.match_flow.is_live() and _waited > 60:
				_setup_people()
				_next()
		2:
			if _ticks() > 30:
				_aim(Vector2.RIGHT)
				# Lo que venía volando de antes de la prueba ya llegó.
				_near.health = 100
				_far.health = 100
				_me.health = 100
				_me.burn_until = 0
				_check(_me.weapon_index == _index, "lo tiene en la mano")
				_mark = _me.weapon.state.ammo()
				_hold(true)
				_next()
		3:
			if _ticks() >= 60:
				_hold(false)
				var spent: int = _mark - _me.weapon.state.ammo()
				_check(spent >= 9 and spent <= 11, "gasta diez de combustible por segundo (%d)" % spent)
				_check(_me._jet != null and not _me._jet._puffs.is_empty(), "se ve el chorro")
				_check(_near.health <= 50 and _near.health >= 10, "de cerca, en un segundo deja en %d" % _near.health)
				_check(_near.is_burning() and _far.is_burning(), "atraviesa: quema al de atrás también (%d)" % _far.health)
				_check(absi(_near.health - _far.health) <= 9, "y a los dos parejo")
				_check(_me.health == 100 and not _me.is_burning(), "al que tira no le hace nada")
				_check(fuego.fires().is_empty(), "al aire no prende el piso")
				_mark = _near.health
				_next()
		4:
			if _ticks() > 45:
				_check(_near.health < _mark and _near.is_burning(), "sigue ardiendo después (%d)" % _near.health)
				_check(not _me._jet.is_on(), "el chorro se corta al soltar")
				_near.health = 5
				_me.kills = 0
				_hold(true)
				_next()
		5:
			if _near.dead:
				_hold(false)
				_check(_me.kills == 1, "la baja es del que tira")
				var body: Node = _game._gore.body_of(_near.name.to_int())
				_check(body != null and body.kind == _Muerte.FUEGO, "deja un cuerpo quemado")
				_far._respawn_to = Vector2(200, 1100)
				_next()
		6:
			# Una pared finita entre los dos, y el otro pegado del lado de atrás.
			if not _near.dead and _ticks() > 200:
				_put_wall()
				_near._respawn_to = _spot + Vector2(150, -26)
				_near.health = 100
				_next()
		7:
			if _once(20):
				_near.health = 100
				_near.burn_until = 0
				_hold(true)
			if _ticks() >= 80:
				_check(_near.health == 100 and not _near.is_burning(), "no atraviesa una pared (%d)" % _near.health)
				var fires: Array = fuego.fires()
				_check(fires.size() == 1 and fires[0].small, "prende un solo pedazo de la pared (%d)" % fires.size())
				if not fires.is_empty():
					_check(fires[0].area.size.y < 80.0 and fires[0].area.end.x <= _wall.position.x + 1.0, "chico y del lado que pegó %s" % fires[0].area.size)
					_check(fires[0].ends - _tick() > 80, "y mientras le pega se renueva")
				_hold(false)
				_next()
		8:
			if fuego.fires().is_empty():
				_check(_ticks() > 80 and _ticks() < 150, "se apaga a los dos segundos (%d ticks)" % _ticks())
				_wall.free()
				_near._respawn_to = Vector2(200, 1100)
				_me.burn_until = 0
				_aim(Vector2(1, 0.35).normalized())
				_hold(true)
				_next()
		9:
			if _ticks() > 30:
				_hold(false)
				var fires: Array = fuego.fires()
				_check(not fires.is_empty() and absf(fires[0].cells[0].y - _spot.y) < 3.0, "apuntando abajo prende el piso")
				# Las molotovs van en cuenta aparte.
				fuego.light(_spot + Vector2(-60, -10), Vector2.UP, 1)
				for i in 30:
					fuego.scorch(_spot + Vector2(-900 + i * 60, 0), Vector2.UP, _me)
				var small: int = fuego.fires().filter(func(f: Node) -> bool: return f.small).size()
				_check(small <= fuego.MAX_SCORCHES and fuego.fires().size() == small + 1, "barriendo hay un tope (%d) y no apaga una molotov" % small)
				fuego.clear_all()
				_me._respawn_to = _spot + Vector2(0, -26)
				_game.tachos.clear_all()
				_next()
		10:
			if _once(20):
				_me.health = 100
				_me.burn_until = 0
				var tacho: Node2D = _game.tachos.all()[0]
				_me._respawn_to = tacho.global_position + Vector2(-190, -26)
			if _once(40):
				_aim(Vector2.RIGHT)
				_hold(true)
			if _ticks() > 40 and not _game.tachos.all()[0].whole:
				_check(_ticks() - 40 < 130, "a un tacho lo hace explotar (%d ticks)" % (_ticks() - 40))
				_hold(false)
				_me.weapon.state.magazines[_index] = 1
				_me.weapon.state.reserves[_index] = 60
				_me.health = 100
				_next()
		11:
			if _once(10):
				_hold(true)
			if _once(30):
				_hold(false)
				_check(_me.weapon.state.ammo() == 0 and not _me._jet.is_on(), "sin combustible no sale nada")
				Input.action_press("reload")
			if _once(40):
				Input.action_release("reload")
			if _ticks() > 40 and _me.weapon.state.ammo() == 60:
				_check(_me.weapon.state.reserve() == 0, "recarga el tanque de repuesto (%d ticks)" % (_ticks() - 30))
				tuning.scorch_seconds = 0.0
				fuego.clear_all()
				fuego.scorch(_spot, Vector2.UP, _me)
				_check(fuego.fires().is_empty(), "en 0 no prende el escenario")
				_check_bot()
				_next()
		12:
			if _ticks() > 20 and (_me.health < 100 or _ticks() > 900):
				_check(_me.health < 100, "un bot se acerca y lo usa (%d ticks)" % _ticks())
				print("")
				if _failures == 0:
					print("OK: lanzallamas")
				else:
					printerr("FALLARON %d comprobaciones" % _failures)
				quit(1 if _failures > 0 else 0)
				return true

	return false


func _setup_people() -> void:
	_me = _game.get_node("Players/1")
	for node in _game.get_node("Players").get_children():
		if node.name.to_int() >= 0:
			continue
		# Quietos y no afuera: el servidor repone los que faltan. Y sin leer nada: con el
		# perfil "humano" siguen las teclas de esta máquina y dispararían conmigo.
		node.input._is_peaceful = true
		node.input._release_all()
		_unplug(node.input)
		if _near == null:
			_near = node
		elif _far == null:
			_far = node
		else:
			node._respawn_to = Vector2(200, 1100)

	var weapons := root.get_node("Weapons")
	for i: int in weapons.count():
		if weapons.get_def(i)["id"] == "lanzallamas":
			_index = i
	_me.receive_weapon(_index)
	_me.equip(_index)
	# Piso largo y sin nada encima: a la izquierda del primer tacho.
	_spot = _game.tachos.all()[0].global_position + Vector2(-500, 0)
	_me._respawn_to = _spot + Vector2(0, -26)
	_near._respawn_to = _spot + Vector2(70, -26)
	_far._respawn_to = _spot + Vector2(190, -26)
	_near.health = 100
	_far.health = 100


func _unplug(input: Node) -> void:
	var loop: Signal = root.get_node("NetworkTime").before_tick_loop
	for link: Dictionary in loop.get_connections():
		if (link["callable"] as Callable).get_object() == input:
			_links[input] = link["callable"]
	_check(_links.has(input), "los demás quedan quietos")
	loop.disconnect(_links[input])


func _check_bot() -> void:
	_me._respawn_to = _spot + Vector2(0, -26)
	_me.health = 100
	_me.burn_until = 0
	_near._respawn_to = _spot + Vector2(300, -26)
	_near.receive_weapon(_index)
	_near.equip(_index)
	root.get_node("NetworkTime").before_tick_loop.connect(_links[_near.input])
	_near.input.profile = "simulado"
	_near.input._is_peaceful = false


func _aim(to: Vector2) -> void:
	_me.input._aim.force_aim(1, asin(to.y))


func _hold(on: bool) -> void:
	if on:
		Input.action_press("shoot")
	else:
		Input.action_release("shoot")


func _put_wall() -> void:
	_wall = StaticBody2D.new()
	_wall.collision_layer = Surface.WORLD_LAYER
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = Vector2(8, 400)
	_wall.add_child(shape)
	_wall.position = _spot + Vector2(124, -200)
	_game.add_child(_wall)


func _tick() -> int:
	return root.get_node("NetworkTime").tick


func _ticks() -> int:
	return _tick() - _started


## Una vez por paso, al llegar a [param tick]. Un cuadro lento puede saltearse el tick justo.
func _once(tick: int) -> bool:
	if _ticks() < tick or _done.has(tick):
		return false
	_done[tick] = true
	return true


func _next() -> void:
	_done.clear()
	_step += 1
	_waited = 0
	_started = _tick()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  [ok] ", what)
	else:
		_failures += 1
		printerr("  [FALLA] ", what)
