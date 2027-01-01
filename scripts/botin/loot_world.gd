extends Node2D
## Los cofres, las máquinas de inyecciones, los botiquines y las armas que quedan en el
## piso al morir.
##
## [b]Qué sale de un cofre y quién se lleva un arma lo decide solo el servidor.[/b] Lo que
## cada máquina calcula por su cuenta es el avance de la apertura: sale del mismo input
## replicado, así que el círculo se llena sin esperar el viaje de ida y vuelta, y se ve
## igual el de un rival que está abriendo uno.
##
## Un cofre no se crea ni se destruye por red: están en puntos fijos del nivel y cada
## máquina arma los suyos. Lo único que viaja es "se abrió, y se renueva en tal tick".

const Cofre := preload("res://scripts/botin/cofre.gd")
const ArmaCaida := preload("res://scripts/botin/arma_caida.gd")
const Maquina := preload("res://scripts/botin/maquina.gd")
const Botiquin := preload("res://scripts/botin/botiquin.gd")
const Premio := preload("res://scripts/botin/premio.gd")
const Curas := preload("res://scripts/botin/curas.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")

## Cuánto tarda en poder agarrarse un arma recién caída, en ticks. Sin esto, el que mata
## de cerca se la lleva en el mismo cuadro y nadie llega a verla.
const DROP_GRACE_TICKS: int = 20

## Hasta dónde se busca el piso para apoyar un arma, y a qué altura queda flotando.
const FLOOR_PROBE: float = 1400.0
const HOVER: float = 22.0

## Algo que contarle al jugador de esta máquina. Lo escucha loot_hud.gd.
signal notice(text: String, color: Color)

const GOOD := Color("#ffd166")
const MORE := Color("#7fe08a")
const BAD := Color("#ff7b6b")

var _chests: Array[Cofre] = []
var _machines: Array[Maquina] = []
var _prizes: Array[Premio] = []

## Botiquines en el mapa, por número. El reloj del próximo lo lleva solo el servidor.
var _kits: Dictionary = {}
var _kit_serial: int = 0
var _next_kit: int = NOT_YET
const NOT_YET: int = -1

## Arma caída de cada muerto, por id de su dueño. Uno muere con una sola en la mano.
var _drops: Dictionary = {}


func _ready() -> void:
	# Al nivel se lo busca por nodo: los hijos se preparan antes que el padre, y
	# `Game.level` todavía no existe.
	build(get_parent().get_node("Level"))
	NetworkTime.on_tick.connect(_on_tick)


## Arma los cofres, las máquinas y los premios de [param level], y tira los del anterior.
func build(level: Node) -> void:
	clear_all()
	var olds: Array[Node] = []
	olds.append_array(_chests)
	olds.append_array(_machines)
	olds.append_array(_prizes)
	for old in olds:
		remove_child(old)
		old.queue_free()
	_chests.clear()
	_machines.clear()
	_prizes.clear()

	for at: Vector2 in level.chest_points():
		var chest := Cofre.new()
		chest.name = "Cofre%d" % _chests.size()
		chest.position = at
		_chests.append(chest)
		add_child(chest)

	for at: Vector2 in level.machine_points():
		var machine := Maquina.new()
		machine.name = "Maquina%d" % _machines.size()
		machine.position = at
		_machines.append(machine)
		add_child(machine)

	for at: Vector2 in level.prize_points():
		var prize := Premio.new()
		prize.name = "Premio%d" % _prizes.size()
		prize.position = at
		_prizes.append(prize)
		add_child(prize)


func chests() -> Array[Cofre]:
	return _chests


func machines() -> Array[Maquina]:
	return _machines


func prizes() -> Array[Premio]:
	return _prizes


## El cofre cerrado al que llega alguien parado en [param at], o null.
func chest_at(at: Vector2) -> Cofre:
	for chest in _chests:
		if chest.closed and chest.reach_rect().has_point(at):
			return chest

	return null


## La máquina a la que llega alguien parado en [param at], cargada o no, o null.
func machine_at(at: Vector2) -> Maquina:
	for machine in _machines:
		if machine.reach_rect().has_point(at):
			return machine

	return null


## Lo que [param player] puede usar desde donde está: un cofre, o una máquina que tenga
## algo para darle.
func goal_at(player: Player) -> Node2D:
	var chest := chest_at(player.position)
	if chest != null:
		return chest

	var machine := machine_at(player.position)
	return machine if machine != null and _serves(machine, player) else null


func _serves(machine: Maquina, player: Player) -> bool:
	return machine.charged(NetworkTime.tick) and player.can_carry(Curas.SYRINGE)


## Lo más cercano que le sirve, a la misma altura. Lo usan los bots para ir a buscarlo.
func goal_nearby(player: Player, reach: float) -> Node2D:
	var at := player.position
	var best: Node2D = null
	var closest := reach
	var useful: Array[Node2D] = []
	useful.assign(_chests.filter(func(c: Cofre) -> bool: return c.closed))
	useful.append_array(_machines.filter(func(m: Maquina) -> bool: return _serves(m, player)))
	for goal in useful:
		var away := goal.global_position - at
		if absf(away.x) < closest and away.y > -10.0 and away.y < 50.0:
			closest = absf(away.x)
			best = goal

	return best


static func ticks_to_use(goal: Node2D) -> int:
	return maxi(1, NetworkTime.seconds_to_ticks(
		Tuning.machine_hold_seconds if goal is Maquina else Tuning.chest_open_seconds
	))


func _on_tick(_delta: float, tick: int) -> void:
	var live: bool = get_parent().match_flow.is_live()
	for chest in _chests:
		chest.renew(tick)
	for prize in _prizes:
		prize.renew(tick)

	for node in _players():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			_channel(player, live, tick)

	if live and multiplayer.is_server():
		if not _drops.is_empty():
			_collect_drops(tick)
		_collect_prizes(tick)
		_tick_kits(tick)


## Un tick de mantener la tecla. Soltarla, disparar, alejarse o morir empieza de cero.
func _channel(player: Player, live: bool, tick: int) -> void:
	var goal: Node2D = null
	if live and player.input.interact and not player.input.shoot and not player.dead and not player.is_healing():
		goal = goal_at(player)

	if goal == null:
		player.opening = null
		player.opening_ticks = 0
		return

	if player.opening != goal:
		player.opening = goal
		player.opening_ticks = 0

	var needed := ticks_to_use(goal)
	player.opening_ticks = mini(needed, player.opening_ticks + 1)
	if player.opening_ticks < needed or not multiplayer.is_server():
		return

	if goal is Maquina:
		var refilled := tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.machine_recharge_seconds))
		player.receive_heal(Curas.SYRINGE)
		_dispense.rpc(_machines.find(goal), tick, refilled, player.name.to_int())
		return

	var weapon := Weapons.roll_chest(player.owned, randf())
	var renews := tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.chest_respawn_seconds))
	_open_chest.rpc(_chests.find(goal), weapon, renews)
	if weapon >= 0:
		player.receive_weapon(weapon)
	give_chest_grenades(player)


## Las granadas de un cofre.
##
## [b]El tipo va por turnos y no por sorteo.[/b] Como entran pocas, solo cuentan los
## primeros cofres: sorteando cada uno, a uno de cada cuatro jugadores no le tocaba nunca
## una molotov. Cada cofre suma `molotov_chance` a la cuenta del jugador, y al llegar a uno
## sale molotov. Empieza en cualquier lado, así la primera no se sabe cuál es.
func give_chest_grenades(player: Player) -> void:
	var amount := int(Tuning.grenade_per_chest)
	if amount <= 0:
		return

	var kind := Tipos.FRAG
	var turn := player.molotov_turn + Tuning.molotov_chance
	if turn >= 1.0:
		kind = Tipos.MOLOTOV
		turn -= 1.0
	var got := player.receive_grenades(amount, kind)
	# Con la bolsa llena no gasta el turno.
	if got > 0:
		player.molotov_turn = turn
	_report_grenades(player, kind, got)


func _report_grenades(player: Player, kind: int, amount: int) -> void:
	if player.name.to_int() > 0:
		_tell_grenades.rpc_id(player.name.to_int(), kind, amount)


@rpc("authority", "call_local", "reliable")
func _open_chest(index: int, weapon: int, renews: int) -> void:
	if index < 0 or index >= _chests.size():
		return

	_chests[index].open(weapon, renews)
	# Al que entra tarde le llegan juntos los que ya estaban abiertos: sin sonido.
	if weapon >= 0:
		AUDIO.play(self, _chests[index].global_position, AUDIO.LOOT, &"abrir")


@rpc("authority", "call_local", "reliable")
func _tell_grenades(kind: int, amount: int) -> void:
	if amount <= 0:
		notice.emit("NO TE ENTRAN MÁS GRANADAS", Color("#c9ccd4"))
		return
	notice.emit(Tipos.text(kind, amount), Tipos.ALL[kind]["color"])


## La máquina dio una inyección a [param taker] y se vacía. Sin nadie (0) es la puesta al
## día de quien entra tarde: sin sonido.
@rpc("authority", "call_local", "reliable")
func _dispense(index: int, from: int, until: int, taker: int) -> void:
	if index < 0 or index >= _machines.size():
		return

	_machines[index].empty(from, until)
	if taker != 0:
		AUDIO.play(self, _machines[index].global_position, AUDIO.LOOT, &"maquina")
		_tell_heal(taker, "+1 INYECCIÓN", Curas.COLORS[Curas.SYRINGE])


# ---------------------------------------------------------------------------
# Premios
# ---------------------------------------------------------------------------

## Quién se lleva el arma fuerte. Solo el servidor.
func _collect_prizes(tick: int) -> void:
	for i in _prizes.size():
		if not _prizes[i].available:
			continue
		for node in _players():
			var player := node as Player
			if player == null or player.dead or player.is_queued_for_deletion():
				continue
			if player.name.to_int() < 0 and Tuning.bots_loot < 0.5:
				continue
			if not _prizes[i].pickup_rect().intersects(player.hitbox_at_tick(tick)) or not _wants_prize(player):
				continue

			_take_prize.rpc(i, tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.prize_respawn_seconds)), true)
			player.receive_weapon(Premio.weapon())
			for kind in Tipos.ALL.size():
				var got := player.receive_grenades(Premio.EACH, kind)
				if got > 0:
					_report_grenades(player, kind, got)
			break


## Al que ya tiene el arma con todas las balas no se le gasta: lo deja para otro.
func _wants_prize(player: Player) -> bool:
	var weapon := Premio.weapon()
	return weapon >= 0 and (
		not player.owns(weapon)
		or player.weapon.state.reserves[weapon] < int(Weapons.get_def(weapon)["ammo_max"])
	)


@rpc("authority", "call_local", "reliable")
func _take_prize(index: int, until: int, loud: bool) -> void:
	if index < 0 or index >= _prizes.size():
		return

	_prizes[index].take(until)
	if loud:
		AUDIO.play(self, _prizes[index].global_position, AUDIO.LOOT, &"agarrar")


# ---------------------------------------------------------------------------
# Botiquines
# ---------------------------------------------------------------------------

## Reloj de aparición y quién los agarra. Solo el servidor.
func _tick_kits(tick: int) -> void:
	_collect_kits(tick)
	if _next_kit != NOT_YET and tick < _next_kit:
		return

	var due := _next_kit != NOT_YET
	var low := minf(Tuning.medkit_spawn_min, Tuning.medkit_spawn_max)
	var high := maxf(Tuning.medkit_spawn_min, Tuning.medkit_spawn_max)
	_next_kit = tick + maxi(1, NetworkTime.seconds_to_ticks(randf_range(low, high)))
	if due and _kits.size() < int(Tuning.medkit_max_items):
		spawn_kit()


## Pone un botiquín en un punto libre al azar.
func spawn_kit() -> void:
	var points: Array[Vector2] = get_parent().free_pickup_points()
	if points.is_empty():
		return

	_kit_serial += 1
	_add_kit.rpc(_kit_serial, points.pick_random())


func kits() -> Array:
	return _kits.values()


func kit_positions() -> Array[Vector2]:
	var found: Array[Vector2] = []
	for kit: Botiquin in _kits.values():
		found.append(kit.position)

	return found


func _collect_kits(tick: int) -> void:
	for id: int in _kits.keys():
		var kit: Botiquin = _kits[id]
		for node in _players():
			var player := node as Player
			if player == null or player.dead or player.is_queued_for_deletion():
				continue
			if player.name.to_int() < 0 and Tuning.bots_loot < 0.5:
				continue
			# El que ya lleva uno lo deja para otro.
			if not player.can_carry(Curas.MEDKIT) or not kit.pickup_rect().intersects(player.hitbox_at_tick(tick)):
				continue

			player.receive_heal(Curas.MEDKIT)
			_take_kit.rpc(id, player.name.to_int())
			break


@rpc("authority", "call_local", "reliable")
func _add_kit(id: int, at: Vector2) -> void:
	_forget_kit(id)
	var kit := Botiquin.new()
	kit.position = at
	_kits[id] = kit
	add_child(kit)


@rpc("authority", "call_local", "reliable")
func _take_kit(id: int, taker: int) -> void:
	if _kits.has(id):
		AUDIO.play(self, _kits[id].global_position, AUDIO.LOOT, &"agarrar")
	_forget_kit(id)
	_tell_heal(taker, "+1 BOTIQUÍN", Curas.COLORS[Curas.MEDKIT])


func _forget_kit(id: int) -> void:
	if _kits.has(id):
		(_kits[id] as Node).queue_free()
		_kits.erase(id)


func _tell_heal(who: int, text: String, color: Color) -> void:
	if who == multiplayer.get_unique_id():
		notice.emit(text, color)


## Alguien terminó de curarse. Solo el servidor.
func announce_heal(player: Player, kind: int) -> void:
	_healed.rpc(player.global_position, kind)


@rpc("authority", "call_local", "unreliable")
func _healed(at: Vector2, kind: int) -> void:
	AUDIO.play(self, at, AUDIO.LOOT, &"botiquin" if kind == Curas.MEDKIT else &"inyeccion")


# ---------------------------------------------------------------------------
# Armas en el piso
# ---------------------------------------------------------------------------

## Deja en el piso el arma de [param victim]. Solo el servidor.
func drop_weapon(victim: Player, weapon: int) -> void:
	if not multiplayer.is_server() or Tuning.drop_on_death < 0.5:
		return

	_spawn_drop.rpc(victim.name.to_int(), weapon, _above_floor(victim.global_position), NetworkTime.tick)


func _above_floor(from: Vector2) -> Vector2:
	var query := PhysicsRayQueryParameters2D.create(
		from, from + Vector2(0.0, FLOOR_PROBE), Bullet.WORLD_LAYER
	)
	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	return from if hit.is_empty() else (hit["position"] as Vector2) - Vector2(0.0, HOVER)


@rpc("authority", "call_local", "reliable")
func _spawn_drop(victim: int, weapon: int, at: Vector2, tick: int) -> void:
	_forget_drop(victim)
	var drop := ArmaCaida.new()
	drop.setup(Weapons.get_def(weapon), Player.color_for_peer(victim))
	drop.weapon = weapon
	drop.born = tick
	drop.position = at
	_drops[victim] = drop
	add_child(drop)


func _collect_drops(tick: int) -> void:
	for victim: int in _drops.keys():
		var drop: ArmaCaida = _drops[victim]
		if tick - drop.born < DROP_GRACE_TICKS:
			continue

		for node in _players():
			var thief := node as Player
			if thief == null or thief.dead or thief.is_queued_for_deletion():
				continue
			if thief.name.to_int() == victim:
				continue
			if thief.name.to_int() < 0 and Tuning.bots_loot < 0.5:
				continue
			if not drop.pickup_rect().intersects(thief.hitbox_at_tick(tick)):
				continue

			var owner_node := _player(victim)
			if owner_node != null:
				owner_node.stolen_weapon = drop.weapon
			var weapon: int = drop.weapon
			_steal_drop.rpc(victim, weapon)
			thief.receive_weapon(weapon)
			break


## Alguien se llevó el arma de [param victim]. Al dueño se le avisa ya, mientras mira la
## cuenta regresiva; perderla, la pierde al volver.
@rpc("authority", "call_local", "reliable")
func _steal_drop(victim: int, weapon: int) -> void:
	var drop: ArmaCaida = _drops.get(victim)
	if drop != null:
		AUDIO.play(self, drop.global_position, AUDIO.LOOT, &"agarrar")
	_forget_drop(victim)
	if victim == multiplayer.get_unique_id():
		notice.emit("TE ROBARON: %s" % _weapon_name(weapon), BAD)


## El dueño volvió, o se fue: lo que nadie agarró se desvanece.
func retire_drop(victim: int) -> void:
	if multiplayer.is_server() and _drops.has(victim):
		_vanish_drop.rpc(victim)


@rpc("authority", "call_local", "reliable")
func _vanish_drop(victim: int) -> void:
	_forget_drop(victim)


func _forget_drop(victim: int) -> void:
	if _drops.has(victim):
		(_drops[victim] as ArmaCaida).leave()
		_drops.erase(victim)


func drop_of(victim: int) -> Node2D:
	return _drops.get(victim)


# ---------------------------------------------------------------------------

## Le cuenta al jugador de esta máquina qué le tocó.
func tell(weapon: int, fresh: bool, bullets: int) -> void:
	var name := _weapon_name(weapon)
	if fresh:
		notice.emit("%s  [%d]" % [name, Weapons.slot_of(weapon)], GOOD)
	elif bullets > 0:
		notice.emit("+%d BALAS  %s" % [bullets, name], MORE)
	else:
		notice.emit("%s: YA LA TENÍAS" % name, MORE)


static func _weapon_name(weapon: int) -> String:
	return String(Weapons.get_def(weapon)["name"]).to_upper()


## Todo como al empezar. Corre en cada máquina con el cambio de fase, no viaja.
func clear_all() -> void:
	for victim: int in _drops.keys():
		_forget_drop(victim)
	for id: int in _kits.keys():
		_forget_kit(id)
	_next_kit = NOT_YET
	for chest in _chests:
		chest.close()
	for machine in _machines:
		machine.refill()
	for prize in _prizes:
		prize.restore()


## Pone al día a quien entra con la partida empezada: los avisos ya pasaron.
func push_to_peer(peer: int) -> void:
	for i in _chests.size():
		if not _chests[i].closed:
			_open_chest.rpc_id(peer, i, -1, _chests[i].renews)
	for i in _machines.size():
		if not _machines[i].charged(NetworkTime.tick):
			_dispense.rpc_id(peer, i, _machines[i].emptied, _machines[i].ready_at, 0)
	for i in _prizes.size():
		if not _prizes[i].available:
			_take_prize.rpc_id(peer, i, _prizes[i].renews, false)
	for id: int in _kits:
		_add_kit.rpc_id(peer, id, _kits[id].position)
	for victim: int in _drops:
		var drop: ArmaCaida = _drops[victim]
		_spawn_drop.rpc_id(peer, victim, drop.weapon, drop.position, drop.born)
	for node in _players():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			player.weapon.push_inventory(peer)


func _players() -> Array[Node]:
	return get_parent().get_node("Players").get_children()


func _player(id: int) -> Player:
	return get_parent().get_node("Players").get_node_or_null(NodePath(str(id))) as Player
