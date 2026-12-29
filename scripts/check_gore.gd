extends SceneTree
## Verificación del modo gore. Se corre con:
##   godot --headless --script res://scripts/check_gore.gd
##
## Cómo se ve lo muestra preview_gore.gd. Acá se comprueba lo que una foto no dice: que
## cada arma mate de la forma que le toca, que el cuerpo dure hasta que el jugador vuelve
## y ni un cuadro más, que nadie choque contra un cadáver, y que apagado no quede nada.
##
## El juego headless no dibuja y por lo tanto no crea sangre: se le dice a [Presentation]
## que sí hay alguien mirando.

const ESPERA: float = 1.0

var _failures: int = 0
var _game: Node
var _gore: Node
var _started: bool = false

var Muerte: GDScript
var Setting: GDScript
var Shown: GDScript


func _initialize() -> void:
	Muerte = load("res://scripts/gore/muerte.gd")
	Setting = load("res://scripts/gore/gore.gd")
	Shown = load("res://scripts/presentation.gd")
	Shown._enabled = 1
	# Directo y no por `set_enabled`, que pisaría lo que eligió quien juega acá.
	Setting._enabled = 1
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_game)
	current_scene = _game


func _process(_delta: float) -> bool:
	if not _started:
		_started = true
		_run()
	return false


func _run() -> void:
	_game._port = 9232
	_game.host()
	_game.match_flow.start_now()
	_gore = _game.get_node("Gore")
	while not _game.match_flow.is_live() or _bots().size() < 4:
		await process_frame

	root.get_node("Tuning").respawn_seconds = ESPERA
	_game.get_node("Vision").set_process(false)
	for player in _game.get_node("Players").get_children():
		player.set_seen(1.0)

	await _wound()
	await _deaths()
	await _until_respawn()
	await _turned_off()

	print("")
	if _failures == 0:
		print("OK: cada muerte deja lo suyo, y se limpia cuando el jugador vuelve")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)
	quit(1 if _failures > 0 else 0)


func _bots() -> Array:
	return _game.get_node("Players").get_children().filter(
		func(p: Node) -> bool: return p.name.to_int() < 0 and not p.dead
	)


## Le pega a [param victim] con una bala de verdad, para pasar por el mismo camino que un
## disparo: es la bala la que decide de qué murió.
func _hit(victim: Node, damage: int, headshot: bool, pellets: int, blast: float) -> void:
	var bullet: Node2D = (load("res://scenes/bullet.tscn") as PackedScene).instantiate()
	bullet.damage = damage
	bullet.pellets = pellets
	bullet.explosion_radius = blast
	bullet.explosion_damage = damage if blast > 0.0 else 0
	bullet.compensation_tick = root.get_node("NetworkTime").tick
	_game.get_node("Projectiles").add_child(bullet)
	bullet.global_position = victim.global_position + Vector2(-16, 0)
	bullet.explode(bullet.global_position, {
		"player": victim, "headshot": headshot, "offset": Vector2(-16, -18 if headshot else 0),
	})
	# No en el mismo cuadro: netfox conecta sus señales diferido y las desconecta al salir.
	create_timer(0.1).timeout.connect(bullet.queue_free)


func _wound() -> void:
	print("Una herida")
	var victim: Node = _bots()[0]
	victim.health = 100
	_hit(victim, 5, false, 1, 0.0)
	_check(not victim.dead, "sigue vivo")
	_check(_gore._drops.count() > 0, "salpica (%d gotas)" % _gore._drops.count())
	_check(not victim._rig._figura._blood.is_empty(), "le queda sangre en el cuerpo")
	_check(_gore.body_of(victim.name.to_int()) == null, "no deja cadáver")
	await create_timer(1.0).timeout
	_check(_gore.stain_count(victim.name.to_int()) > 0,
		"las gotas manchan el escenario (%d manchas)" % _gore.stain_count(victim.name.to_int()))


func _deaths() -> void:
	print("Las cuatro muertes")
	# Nombre, tiro en la cabeza, perdigones, radio, y el tipo que tiene que salir.
	var cases := [
		["bala", false, 1, 0.0, Muerte.BALA], ["escopeta", false, 8, 0.0, Muerte.ESCOPETA],
		["cabeza", true, 1, 0.0, Muerte.CABEZA], ["cohete", true, 1, 8.0, Muerte.EXPLOSION],
	]
	for case in cases:
		while _bots().is_empty():
			await process_frame
		var victim: Node = _bots()[0]
		_hit(victim, 1000, case[1], case[2], case[3])
		var body: Node = _gore.body_of(victim.name.to_int())
		if body == null:
			_check(false, "%s deja un cuerpo" % case[0])
			continue

		_check(body.kind == case[4], "%s mata como %s" % [case[0], case[0]])
		var joints: int = body.joined_count()
		match case[0]:
			"bala":
				_check(joints == 9, "  el cuerpo queda entero (%d articulaciones)" % joints)
			"escopeta":
				_check(joints == 8, "  se le desprende un miembro (%d articulaciones)" % joints)
			"cabeza":
				_check(not body.has_bone(&"Head") and joints == 8, "  se queda sin cabeza")
			"cohete":
				_check(joints <= 4, "  vuelan los miembros (%d articulaciones)" % joints)

		_check(body.find_children("*", "CollisionObject2D", true, false).is_empty(),
			"  nadie puede chocar contra los pedazos")


func _until_respawn() -> void:
	print("Hasta que vuelve")
	while _bots().is_empty():
		await process_frame
	var victim: Node = _bots()[0]
	var id: int = victim.name.to_int()
	# Más larga: un cuerpo que cae desde arriba tarda en quedarse quieto.
	root.get_node("Tuning").respawn_seconds = 5.0
	_hit(victim, 1000, false, 1, 0.0)
	var body: Node = _gore.body_of(id)
	var start: float = body.torso_at().y
	var stayed := true
	var highest: float = body.torso_at().y
	var rested := false
	root.get_node("Tuning").respawn_seconds = ESPERA
	while victim.dead:
		if is_instance_valid(body):
			rested = body.is_resting()
			highest = minf(highest, body.torso_at().y)
		stayed = stayed and _gore.body_of(id) == body and is_instance_valid(body)
		await process_frame

	_check(rested, "se queda quieto")
	_check(start - highest < 60.0, "no sale volando solo (subió %.0f px)" % (start - highest))
	_check(stayed, "el cuerpo estuvo todo el tiempo que duró la espera")
	_check(_gore.body_of(id) == null and _gore.stain_count(id) == 0, "al volver se van el cuerpo y la sangre")
	_check(victim._rig._figura._blood.is_empty(), "vuelve limpio")
	await create_timer(0.6).timeout
	_check(not is_instance_valid(body), "el cadáver se libera")


func _turned_off() -> void:
	print("Apagado")
	var victim: Node = _bots()[0]
	_hit(victim, 1000, false, 1, 0.0)
	Setting._enabled = 0
	await process_frame
	await process_frame
	_check(_gore._bodies.is_empty() and _gore._stains.is_empty() and _gore._drops.count() == 0,
		"apagarlo en medio de la partida limpia lo que había")

	while _bots().is_empty():
		await process_frame
	victim = _bots()[0]
	_hit(victim, 1000, false, 1, 0.0)
	_check(victim.dead and _gore._bodies.is_empty(), "una muerte no deja cuerpo")

	Setting._enabled = 1
	Shown._enabled = 0
	while _bots().is_empty():
		await process_frame
	victim = _bots()[0]
	_hit(victim, 1000, false, 1, 0.0)
	_check(victim.dead and _gore._bodies.is_empty(), "un servidor dedicado no arma cadáveres")


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
