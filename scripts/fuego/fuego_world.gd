extends Node2D
## El fuego de la partida: el que queda en el piso y las paredes, y la gente prendida.
##
## No sabe de granadas. Cualquier cosa que queme llama a [method light] para prender el
## escenario o a [method touch] para prender a alguien.
##
## [b]Dónde se derrama y a quién quema lo decide el servidor.[/b] Viajan los pedazos que
## arden, una vez por fuego. Que alguien esté prendido viaja con su estado, en
## `Player.burn_until`.

const Hoguera := preload("res://scripts/fuego/hoguera.gd")
const Llamas := preload("res://scripts/fuego/llamas.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")

const CELL: float = 16.0

## Cuánto baja por una pared, y cuánto trepa.
const WALL_DOWN: int = 9
const WALL_UP: int = 2

## Hasta dónde cae buscando piso, y desde el borde de una plataforma.
const FALL: float = 1400.0
const SPILL: float = 420.0

## Cada cuántos ticks se mira quién lo toca, y cada cuántos duele. De a un golpe por tick
## serían sesenta avisos por segundo para lo mismo.
const TOUCH_EVERY: int = 3
const HURT_EVERY: int = 12

## Apagándose ya no quema: lo que se ve es humo.
const EMBER_TICKS: int = 30

## Techo de fuegos a la vez. El más viejo se apaga.
const MAX_FIRES: int = 12

## Lo que deja prendido el lanzallamas: un pedazo corto donde pega. Van en cuenta aparte,
## que si no apagarían las molotovs. Pegando a menos de esto de uno que ya arde, lo renueva.
const MAX_SCORCHES: int = 16
const SCORCH_WIDTH: float = 48.0
const SCORCH_NEAR: float = 28.0
## Cuánto se tiene que haber gastado para renovarlo: es un aviso por red.
const SCORCH_SPENT: int = 30

const BODY_FLAME := Vector2(46, 74)

## Cuánto más abajo llega en el aire, para envolver los pies.
const BODY_DROP: float = 14.0
const BODY_SPREAD: float = 12.0

var _fires: Dictionary = {}
var _serial: int = 0

## Los que se están quemando: id -> {who, debt, inside}. Solo el servidor.
var _burning: Dictionary = {}

## Las llamas que lleva puesta la gente: id -> nodo.
var _worn: Dictionary = {}


func _ready() -> void:
	NetworkTime.on_tick.connect(_on_tick)
	set_process(Presentation.enabled())


func fires() -> Array:
	return _fires.values()


## El fuego que toca [param body], o null.
func at(body: Rect2) -> Hoguera:
	for fire: Hoguera in _fires.values():
		if NetworkTime.tick < fire.ends - EMBER_TICKS and fire.touches(body):
			return fire

	return null


## Prende el escenario donde algo pegó. [param normal] es la de la superficie, o cero si fue
## en el aire: entonces cae al piso. Solo el servidor.
func light(where: Vector2, normal: Vector2, who: int) -> void:
	if not multiplayer.is_server():
		return

	var cells := spread(where, normal)
	_serial += 1
	var now := NetworkTime.tick
	_ignite.rpc(
		_serial, who, cells, now, now + maxi(1, NetworkTime.seconds_to_ticks(Tuning.fire_seconds)), where, false
	)


## Donde pega el lanzallamas. Solo el servidor.
func scorch(where: Vector2, normal: Vector2, shooter: Node2D) -> void:
	if not multiplayer.is_server() or Tuning.scorch_seconds <= 0.0 or shooter == null:
		return

	var who := shooter.name.to_int()
	var ends := NetworkTime.tick + maxi(EMBER_TICKS + 1, NetworkTime.seconds_to_ticks(Tuning.scorch_seconds))
	for id: int in _fires:
		var fire: Hoguera = _fires[id]
		if fire.small and fire.who == who and fire.near(where, SCORCH_NEAR):
			if ends - fire.ends >= SCORCH_SPENT:
				_prolong.rpc(id, ends)
			return

	var cells := _patch(where, normal)
	if cells.is_empty():
		return
	_serial += 1
	_ignite.rpc(_serial, who, cells, NetworkTime.tick, ends, Vector2.INF, true)


@rpc("authority", "call_local", "reliable")
func _prolong(id: int, ends: int) -> void:
	if _fires.has(id):
		_fires[id].ends = ends


## Un pedazo chico pegado a la superficie: no chorrea ni cae de un borde.
func _patch(where: Vector2, normal: Vector2) -> PackedVector3Array:
	var cells := PackedVector3Array()
	var start := where + normal * 3.0
	if normal.y < -0.5:
		var ground := _down(start, 24.0)
		if ground != Vector2.INF:
			cells.append(Vector3(ground.x, ground.y, 0.0))
			for side: float in [-1.0, 1.0]:
				_run(cells, ground, side, int(SCORCH_WIDTH * 0.5 / CELL), 0.0)
	elif absf(normal.x) > 0.5:
		_climb(cells, start, signf(normal.x), 2, 1)
	return cells


@rpc("authority", "call_local", "reliable")
func _ignite(
	id: int, who: int, cells: PackedVector3Array, born: int, ends: int, where: Vector2, small: bool
) -> void:
	# Al que entra tarde le llegan los que ya ardían: sin el ruido del vidrio.
	if where.is_finite():
		AUDIO.play(self, where, AUDIO.LOOT, &"molotov_rompe")
	if cells.is_empty():
		return
	_put_out(id)
	var alike := _fires.keys().filter(func(other: int) -> bool: return _fires[other].small == small)
	if alike.size() >= (MAX_SCORCHES if small else MAX_FIRES):
		_put_out(alike[0])
	var fire := Hoguera.new()
	fire.small = small
	fire.who = who
	fire.cells = cells
	fire.born = born
	fire.ends = ends
	_fires[id] = fire
	add_child(fire)


func _put_out(id: int) -> void:
	if _fires.has(id):
		_fires[id].queue_free()
		_fires.erase(id)


# ---------------------------------------------------------------------------
# Por dónde se derrama
# ---------------------------------------------------------------------------

## Los pedazos que arden si algo se rompe en [param where]. Corre por el piso para los dos
## lados, se frena en las paredes y en un borde cae a lo que haya abajo.
func spread(where: Vector2, normal: Vector2) -> PackedVector3Array:
	var cells := PackedVector3Array()
	var start := where + normal * 3.0
	if absf(normal.x) > 0.5:
		_climb(cells, start, signf(normal.x))

	var ground := _down(start, FALL)
	if ground == Vector2.INF:
		return cells
	cells.append(Vector3(ground.x, ground.y, 0.0))
	for side: float in [-1.0, 1.0]:
		_run(cells, ground, side, int(Tuning.fire_width * 0.5 / CELL))
	return cells


func _climb(
	cells: PackedVector3Array, start: Vector2, side: float, down: int = WALL_DOWN, up: int = WALL_UP
) -> void:
	for step: int in [-1, 1]:
		for i in range(0 if step == 1 else 1, down if step == 1 else up + 1):
			var here := start + Vector2(0.0, i * step * CELL)
			if i > 0 and not _clear(start, here):
				break
			var wall := _ray(here, here - Vector2(side * 16.0, 0.0))
			if wall.is_empty():
				break
			cells.append(Vector3((wall["position"] as Vector2).x, here.y, side))


func _run(cells: PackedVector3Array, from: Vector2, side: float, left: int, spill: float = SPILL) -> void:
	var here := from
	while left > 0:
		var above := here - Vector2(0.0, 10.0)
		var next := above + Vector2(side * CELL, 0.0)
		if not _clear(above, next):
			return
		var ground := _down(next, 24.0)
		if ground == Vector2.INF:
			# Un borde. Lo que cae llega con menos.
			ground = _down(next, spill) if spill > 0.0 else Vector2.INF
			left -= 2
			if ground == Vector2.INF:
				return
		here = ground
		cells.append(Vector3(here.x, here.y, 0.0))
		left -= 1


func _down(from: Vector2, length: float) -> Vector2:
	var hit := _ray(from, from + Vector2(0.0, length))
	return Vector2.INF if hit.is_empty() else hit["position"]


func _clear(from: Vector2, to: Vector2) -> bool:
	return _ray(from, to).is_empty()


func _ray(from: Vector2, to: Vector2) -> Dictionary:
	return get_world_2d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters2D.create(from, to, Surface.WORLD_LAYER)
	)


# ---------------------------------------------------------------------------
# Quemar
# ---------------------------------------------------------------------------

func _on_tick(_delta: float, tick: int) -> void:
	for id: int in _fires.keys():
		if tick >= _fires[id].ends:
			_put_out(id)
	if not multiplayer.is_server():
		return

	if tick % TOUCH_EVERY == 0 and not (_fires.is_empty() and _burning.is_empty()):
		for player in _players():
			var fire := at(player.hitbox_at_tick(tick)) if not player.dead else null
			if fire != null:
				touch(player, fire.who)
			elif _burning.has(player.name.to_int()):
				_burning[player.name.to_int()]["inside"] = false

	for player in _players():
		if _burning.has(player.name.to_int()):
			_burn(player, tick)
	if tick % HURT_EVERY == 0 and not _fires.is_empty():
		_burn_barrels()


## Prende a alguien, o le renueva el fuego que ya tenía. La baja es del último que lo
## prendió. Con [param inside] en false solo queda prendido: es una llamarada que pasa, no
## un fuego en el que se está parado. Solo el servidor.
func touch(player: Player, who: int, inside: bool = true) -> void:
	if not multiplayer.is_server() or player.dead:
		return

	var id := player.name.to_int()
	var debt: float = _burning[id]["debt"] if _burning.has(id) else 0.0
	var was_inside: bool = _burning.has(id) and _burning[id]["inside"]
	_burning[id] = {"who": who, "debt": debt, "inside": inside or was_inside}
	player.burn_until = NetworkTime.tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.burn_seconds))


func _burn(player: Player, tick: int) -> void:
	var id := player.name.to_int()
	if player.dead or tick >= player.burn_until:
		player.burn_until = 0
		_burning.erase(id)
		return

	var burn: Dictionary = _burning[id]
	burn["debt"] += (Tuning.fire_damage if burn["inside"] else Tuning.burn_damage) * NetworkTime.ticktime
	if tick % HURT_EVERY != 0 or burn["debt"] < 1.0:
		return

	var amount := int(burn["debt"])
	burn["debt"] -= amount
	player.take_damage(amount, _player(burn["who"]), false, {"kind": Muerte.FUEGO})


## A un tacho lo va calentando: aguanta un rato y explota.
func _burn_barrels() -> void:
	var tachos: Node = get_parent().tachos
	var amount := maxi(1, roundi(Tuning.fire_damage * HURT_EVERY * NetworkTime.ticktime))
	for i: int in tachos.all().size():
		if tachos.all()[i].whole:
			var fire := at(tachos.all()[i].rect())
			if fire != null:
				tachos.damage(i, amount, _player(fire.who))


# ---------------------------------------------------------------------------

## Las llamas encima de la gente. Se ven solo si se lo ve: si no, lo delatarían a través de
## una pared.
func _process(delta: float) -> void:
	for id: int in _worn.keys():
		if not is_instance_valid(_worn[id]):
			_worn.erase(id)
	for player in _players():
		var id := player.name.to_int()
		var lit := player.is_burning()
		if not lit and not _worn.has(id):
			continue
		if not _worn.has(id):
			var made := Llamas.new()
			made.z_index = 9
			made.position = Vector2(0, 26)
			made.set_meta("fuerza", 0.0)
			made.set_meta("aire", 0.0)
			made.setup(BODY_FLAME, 0.0, 0.62)
			player.wear(made)
			_worn[id] = made
		var flames: Llamas = _worn[id]
		var strength := move_toward(flames.get_meta("fuerza"), 0.9 if lit else 0.0, delta * 4.0)
		if player.dead or not player.is_seen():
			strength = 0.0
		flames.set_meta("fuerza", strength)
		flames.burn(strength)
		var air := move_toward(flames.get_meta("aire"), 0.0 if player.stands() else 1.0, delta * 9.0)
		if air != flames.get_meta("aire"):
			flames.set_meta("aire", air)
			var drop := roundf(BODY_DROP * air * 0.5) * 2.0
			flames.position.y = 26.0 + drop
			flames.setup(BODY_FLAME + Vector2(roundf(BODY_SPREAD * air * 0.5) * 2.0, drop), 0.0, 0.62)
			flames.loosen(air)


## Una llamarada que se apaga sola: es la muerte por fuego con el gore apagado.
func puff(where: Vector2) -> void:
	if not Presentation.enabled():
		return
	var flames := Llamas.new()
	flames.z_index = 9
	flames.position = where + Vector2(0, 26)
	flames.setup(Vector2(60, 90))
	flames.loosen(1.0)
	add_child(flames)
	var fade := create_tween()
	fade.tween_method(flames.burn, 1.0, 0.0, 1.1)
	fade.tween_callback(flames.queue_free)


## Todo como al empezar. Corre en cada máquina con el cambio de fase, no viaja.
func clear_all() -> void:
	for id: int in _fires.keys():
		_put_out(id)
	_burning.clear()


## Pone al día a quien entra con la partida empezada.
func push_to_peer(peer: int) -> void:
	for id: int in _fires:
		var fire: Hoguera = _fires[id]
		_ignite.rpc_id(peer, id, fire.who, fire.cells, fire.born, fire.ends, Vector2.INF, fire.small)


func _players() -> Array[Player]:
	var found: Array[Player] = []
	for node in get_parent().get_node("Players").get_children():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			found.append(player)
	return found


func _player(id: int) -> Player:
	return get_parent().get_node("Players").get_node_or_null(NodePath(str(id))) as Player
