extends Node2D
## Los tachos explosivos del nivel. Un punto de `BarrelPoints` es un tacho.
##
## [b]Que una bala muera contra un tacho lo resuelve cada máquina; cuánto daño lleva y
## cuándo explota, solo el servidor.[/b] Es el mismo reparto que con el escenario y los
## jugadores. Viaja cuánta vida le queda, y "explotó, y vuelve en tal tick".

const Tacho := preload("res://scripts/tachos/tacho.gd")
const Blast := preload("res://scripts/blast.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")

## Cuánto tarda en saltar el que alcanzó la explosión de otro. Se tiene que ver la cadena.
const CHAIN_TICKS: int = 12

var _all: Array[Tacho] = []

## Los que están por saltar: número -> {tick, shooter}. Solo el servidor.
var _fuses: Dictionary = {}


func _ready() -> void:
	# Por nodo: ver la misma nota en loot_world.gd.
	build(get_parent().get_node("Level"))
	NetworkTime.on_tick.connect(_on_tick)


func build(level: Node) -> void:
	for old in _all:
		remove_child(old)
		old.queue_free()
	_all.clear()
	for at: Vector2 in level.barrel_points():
		var tacho := Tacho.new()
		tacho.name = "Tacho%d" % _all.size()
		tacho.position = at
		_all.append(tacho)
		add_child(tacho)
	clear_all()


func all() -> Array[Tacho]:
	return _all


## Todo como al empezar. Corre en cada máquina con el cambio de fase, no viaja.
func clear_all() -> void:
	_fuses.clear()
	for tacho in _all:
		tacho.restore(_full())


static func _full() -> int:
	return maxi(1, roundi(Tuning.barrel_health))


## El primer tacho que cruza un tiro: `{index, at}`, donde `at` es la fracción del tramo.
## Vacío si no hay ninguno antes de [param reach].
##
## El que arranca adentro no cuenta: parado adelante de un tacho se tiene que poder tirar.
func first_hit(from: Vector2, to: Vector2, reach: float) -> Dictionary:
	var found := {}
	for i in _all.size():
		var tacho := _all[i]
		if not tacho.whole or tacho.rect().has_point(from):
			continue
		var entry := Bullet._segment_rect_entry(from, to, tacho.rect())
		if entry >= 0.0 and entry <= reach:
			reach = entry
			found = {"index": i, "at": entry}

	return found


## Solo el servidor.
func damage(index: int, amount: int, shooter: Node2D) -> void:
	if not multiplayer.is_server() or not _all[index].whole or amount <= 0:
		return

	var left := _all[index].health - amount
	if left > 0:
		_hurt.rpc(index, left)
	else:
		_explode(index, shooter)


## Una explosión que no salió de un tacho —un cohete— también les pega. Solo el servidor.
func blast(at: Vector2, radius: float, amount: int, shooter: Node2D) -> void:
	for i in _all.size():
		var dealt := Blast.damage_at(Blast.distance_to_rect(at, _all[i].rect()), radius, amount)
		if dealt > 0 and _reaches(at, _all[i].rect()):
			damage(i, dealt, shooter)


func _reaches(at: Vector2, rect: Rect2) -> bool:
	return Blast.reaches(get_world_2d().direct_space_state, at, rect)


## Le pega también al que lo hizo explotar, a diferencia de un cohete: pararse al lado de
## un tacho tiene que ser un riesgo para todos.
func _explode(index: int, shooter: Node2D) -> void:
	var at := _all[index].center()
	var radius: float = Tuning.barrel_radius
	_fuses.erase(index)
	_burst.rpc(index, NetworkTime.tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.barrel_respawn_seconds)))
	get_parent().play_explosion.rpc(at, radius)

	for i in _all.size():
		if (
			_all[i].whole and not _fuses.has(i)
			and Blast.distance_to_rect(at, _all[i].rect()) < radius and _reaches(at, _all[i].rect())
		):
			_fuses[i] = {"tick": NetworkTime.tick + CHAIN_TICKS, "shooter": shooter}

	for node in get_parent().get_node("Players").get_children():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion():
			continue
		var rect := player.hitbox_at_tick(NetworkTime.tick)
		var dealt := Blast.damage_at(Blast.distance_to_rect(at, rect), radius, roundi(Tuning.barrel_damage))
		if dealt > 0 and _reaches(at, rect):
			player.take_damage(dealt, shooter, false, {
				"kind": Muerte.EXPLOSION, "direction": at.direction_to(player.position),
			})


func _on_tick(_delta: float, tick: int) -> void:
	for tacho in _all:
		if not tacho.whole and tick >= tacho.renews:
			tacho.restore(_full())

	for index: int in _fuses.keys():
		if tick >= int(_fuses[index]["tick"]):
			# Sin tipo: el que lo prendió puede haberse ido.
			var shooter: Variant = _fuses[index]["shooter"]
			_explode(index, shooter if is_instance_valid(shooter) else null)


@rpc("authority", "call_local", "reliable")
func _hurt(index: int, left: int) -> void:
	if index >= 0 and index < _all.size():
		_all[index].hurt(left, _full())


@rpc("authority", "call_local", "reliable")
func _burst(index: int, until: int) -> void:
	if index >= 0 and index < _all.size():
		_all[index].burst(until)


## Pone al día a quien entra con la partida empezada.
func push_to_peer(peer: int) -> void:
	for i in _all.size():
		if not _all[i].whole:
			_burst.rpc_id(peer, i, _all[i].renews)
		elif _all[i].health < _full():
			_hurt.rpc_id(peer, i, _all[i].health)
