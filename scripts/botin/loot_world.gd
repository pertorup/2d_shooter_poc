extends Node2D
## Los cofres, las máquinas de inyecciones, los botiquines y las armas que quedan en el
## piso.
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
const Bolso := preload("res://scripts/botin/bolso.gd")

## Desde cuánto más lejos que tocándola se levanta un arma con la tecla, y cuánto más le
## perdona el servidor a quien la pidió corriendo: cuando le llega, ya siguió de largo.
const PICK_MARGIN: float = 20.0
const PICK_LAG_MARGIN: float = 90.0

## Con un cofre al lado la misma tecla abre y levanta: un toque más corto que esto levanta.
const TAP_SECONDS: float = 0.25

## Cuánto tarda en poder sacársele las balas a un arma recién caída, en ticks. Sin esto, el
## que mata de cerca se las lleva en el mismo cuadro y nadie llega a verla.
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

## Armas en el piso, por número.
var _drops: Dictionary = {}
var _drop_serial: int = 0

## Lo que se va a levantar si se suelta rápido la tecla, y desde cuándo está apretada.
var _tapped: Node2D = null
var _tap_age: float = 0.0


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
		prize.first = _prizes.size()
		prize.turn = prize.first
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
			_expire_drops(tick)
		_collect_prizes(tick)
		_bots_pick()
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

	var weapon := Weapons.roll_chest(Bolso.weapons(player.carried), randf())
	var renews := tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.chest_respawn_seconds))
	_open_chest.rpc(_chests.find(goal), weapon, renews)
	if weapon >= 0 and not _hand_over(player, weapon):
		var def := Weapons.get_def(weapon)
		_put_down(0, weapon, int(def["magazine_size"]), int(def["ammo_pickup"]), goal.global_position)
	give_chest_grenades(player)


## Le da a [param player] lo que salió del cofre. Si no le entra queda en el piso y elige.
func _hand_over(player: Player, weapon: int) -> bool:
	# Un bot no sabe pelear de cerca: le ocuparía el lugar para nada.
	if player.name.to_int() < 0 and Weapons.get_def(weapon)["melee"]:
		return false

	return player.receive_weapon(weapon)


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

## Al que ya lleva el arma fuerte le da balas con pasar por encima. Solo el servidor.
func _collect_prizes(tick: int) -> void:
	for prize in _prizes:
		if not prize.available:
			continue
		for player in _looters():
			if (
				player.owns(prize.weapon()) and prize.pickup_rect().intersects(player.hitbox_at_tick(tick))
				and _fits_ammo(player, prize.weapon())
			):
				_give_prize(player, prize)
				break


func _give_prize(player: Player, prize: Premio) -> void:
	var weapon := prize.weapon()
	var def := Weapons.get_def(weapon)
	var renews := NetworkTime.tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.prize_respawn_seconds))
	_take_prize.rpc(_prizes.find(prize), renews, prize.turn + 1, true)
	if player.owns(weapon):
		player.receive_ammo(weapon, int(def["ammo_pickup"]))
	else:
		_hold(player, weapon, int(def["magazine_size"]), int(def["ammo_pickup"]), player.global_position)
	for kind in Tipos.ALL.size():
		var got := player.receive_grenades(Premio.EACH, kind)
		if got > 0:
			_report_grenades(player, kind, got)


## Si le sirven balas de [param weapon]. Al que las tiene todas no se le gastan.
func _fits_ammo(player: Player, weapon: int) -> bool:
	return player.weapon.state.reserves[weapon] < int(Weapons.get_def(weapon)["ammo_max"])


@rpc("authority", "call_local", "reliable")
func _take_prize(index: int, until: int, next: int, loud: bool) -> void:
	if index < 0 or index >= _prizes.size():
		return

	_prizes[index].take(until, next)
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

## Deja en el piso el arma de [param victim], que murió. Solo el servidor.
func drop_weapon(victim: Player, weapon: int) -> void:
	if not multiplayer.is_server() or Tuning.drop_on_death < 0.5:
		return

	var state := victim.weapon.state
	_put_down(
		victim.name.to_int(), weapon, state.magazines[weapon], state.reserves[weapon],
		victim.global_position
	)


## [param victim] es el muerto al que se le cayó, o 0 si no es de nadie.
func _put_down(victim: int, weapon: int, magazine: int, reserve: int, at: Vector2) -> void:
	_drop_serial += 1
	_spawn_drop.rpc(
		_drop_serial, victim, weapon, magazine, reserve,
		_above_floor(at - Vector2(0, 8)), NetworkTime.tick
	)


func _above_floor(from: Vector2) -> Vector2:
	var query := PhysicsRayQueryParameters2D.create(
		from, from + Vector2(0.0, FLOOR_PROBE), Bullet.WORLD_LAYER
	)
	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	return from if hit.is_empty() else (hit["position"] as Vector2) - Vector2(0.0, HOVER)


@rpc("authority", "call_local", "reliable")
func _spawn_drop(
	id: int, victim: int, weapon: int, magazine: int, reserve: int, at: Vector2, tick: int
) -> void:
	_forget_drop(id)
	var drop := ArmaCaida.new()
	drop.setup(Weapons.get_def(weapon), Player.color_for_peer(victim) if victim != 0 else GOOD)
	drop.victim = victim
	drop.weapon = weapon
	drop.magazine = magazine
	drop.reserve = reserve
	drop.born = tick
	drop.position = at
	_drops[id] = drop
	add_child(drop)


## Al que ya lleva esa misma arma le da las balas con pasar por encima.
func _collect_drops(tick: int) -> void:
	for id: int in _drops.keys():
		var drop: ArmaCaida = _drops[id]
		var bullets := drop.magazine + maxi(0, drop.reserve)
		if tick - drop.born < DROP_GRACE_TICKS or bullets <= 0:
			continue

		for player in _looters():
			if (
				player.name.to_int() != drop.victim and player.owns(drop.weapon)
				and _fits_ammo(player, drop.weapon)
				and drop.pickup_rect().intersects(player.hitbox_at_tick(tick))
			):
				_remove_drop(id, drop)
				player.receive_ammo(drop.weapon, bullets)
				break


## Las que no son de nadie se van solas. La de un muerto espera a que vuelva.
func _expire_drops(tick: int) -> void:
	for id: int in _drops.keys():
		var drop: ArmaCaida = _drops[id]
		if drop.victim == 0 and tick - drop.born > NetworkTime.seconds_to_ticks(Tuning.drop_seconds):
			_vanish_drop.rpc(id)


## Los que pueden llevarse algo del piso.
func _looters() -> Array[Player]:
	var found: Array[Player] = []
	for node in _players():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion():
			continue
		if player.name.to_int() > 0 or Tuning.bots_loot >= 0.5:
			found.append(player)

	return found


## Alguien se lleva [param drop]. Solo el servidor.
func _remove_drop(id: int, drop: ArmaCaida) -> void:
	var owner_node := _player(drop.victim) if drop.victim != 0 else null
	if owner_node != null:
		owner_node.stolen_weapon = drop.weapon
	_steal_drop.rpc(id, drop.victim, drop.weapon)


## Al dueño se le avisa ya, mientras mira la cuenta regresiva; perderla, la pierde al volver.
@rpc("authority", "call_local", "reliable")
func _steal_drop(id: int, victim: int, weapon: int) -> void:
	var drop: ArmaCaida = _drops.get(id)
	if drop != null:
		AUDIO.play(self, drop.global_position, AUDIO.LOOT, &"agarrar")
	_forget_drop(id)
	if victim != 0 and victim == multiplayer.get_unique_id():
		notice.emit("TE ROBARON: %s" % _weapon_name(weapon), BAD)


## El dueño volvió, o se fue: lo que nadie agarró se desvanece.
func retire_drop(victim: int) -> void:
	if not multiplayer.is_server():
		return
	for id: int in _drops.keys():
		if _drops[id].victim == victim:
			_vanish_drop.rpc(id)


@rpc("authority", "call_local", "reliable")
func _vanish_drop(id: int) -> void:
	_forget_drop(id)


func _forget_drop(id: int) -> void:
	if _drops.has(id):
		(_drops[id] as ArmaCaida).leave()
		_drops.erase(id)


func drop_of(victim: int) -> Node2D:
	for drop: ArmaCaida in _drops.values():
		if drop.victim == victim:
			return drop

	return null


func drops() -> Array:
	return _drops.values()


# ---------------------------------------------------------------------------
# Levantar con la tecla
# ---------------------------------------------------------------------------

## El arma del piso o de un premio que [param player] puede levantar desde donde está: la más
## cercana de las que no lleva. En una cápsula la tecla es para viajar.
func pick_at(player: Player) -> Node2D:
	if player.dead or player.is_healing() or player.capsule_here() >= 0:
		return null

	var best: Node2D = null
	var closest := INF
	for thing in _pickables():
		var away := thing.global_position.distance_to(player.global_position)
		if away < closest and _can_pick(player, thing, PICK_MARGIN):
			closest = away
			best = thing

	return best


func _pickables() -> Array[Node2D]:
	var all: Array[Node2D] = []
	all.assign(_drops.values())
	all.append_array(_prizes.filter(func(p: Premio) -> bool: return p.available))
	return all


func weapon_in(thing: Node2D) -> int:
	return (thing as Premio).weapon() if thing is Premio else (thing as ArmaCaida).weapon


func _can_pick(player: Player, thing: Node2D, margin: float) -> bool:
	return (
		not player.owns(weapon_in(thing))
		and thing.pickup_rect().grow(margin).intersects(player.hitbox_at_tick(NetworkTime.tick))
	)


## La tecla de esta máquina. Se pide por mensaje y no por el input replicado: de un toque
## corto el servidor puede no ver ningún tick, y además así viaja cuál vio el jugador.
func _process(delta: float) -> void:
	if not multiplayer.has_multiplayer_peer() or Controls.paused or not get_parent().match_flow.is_live():
		_tapped = null
		return
	var player := _player(multiplayer.get_unique_id())
	if player == null:
		return

	_tap_age += delta
	if Input.is_action_just_pressed("interact"):
		_tap_age = 0.0
		_tapped = pick_at(player)
		if _tapped != null and goal_at(player) == null:
			_ask_pick(player, _tapped)
			_tapped = null
	elif _tapped != null and not Input.is_action_pressed("interact"):
		if is_instance_valid(_tapped) and _tap_age < TAP_SECONDS:
			_ask_pick(player, _tapped)
		_tapped = null


## Un arma del piso viaja por su número; un premio, por el suyo en negativo.
func _ask_pick(player: Player, thing: Node2D) -> void:
	if multiplayer.is_server():
		pick_up(player, thing)
	elif thing is Premio:
		_request_pick.rpc_id(1, -1 - _prizes.find(thing))
	elif _drops.values().has(thing):
		_request_pick.rpc_id(1, _drops.find_key(thing))


@rpc("any_peer", "reliable")
func _request_pick(id: int) -> void:
	if not multiplayer.is_server():
		return

	var player := _player(multiplayer.get_remote_sender_id())
	var thing: Node2D = _drops.get(id)
	if id < 0 and -1 - id < _prizes.size():
		thing = _prizes[-1 - id]
	if player != null and thing != null:
		pick_up(player, thing)


## [param player] se lleva [param thing], y si no le entraba deja otra en su lugar. Solo el
## servidor.
func pick_up(player: Player, thing: Node2D) -> void:
	if (
		not multiplayer.is_server() or not get_parent().match_flow.is_live()
		or player.dead or player.is_healing() or player.is_queued_for_deletion()
		or not _can_pick(player, thing, PICK_LAG_MARGIN)
	):
		return

	if thing is Premio:
		if thing.available:
			_give_prize(player, thing)
		return

	var drop := thing as ArmaCaida
	var id: Variant = _drops.find_key(drop)
	if id == null or drop.victim == player.name.to_int():
		return
	_remove_drop(id, drop)
	_hold(player, drop.weapon, drop.magazine, drop.reserve, drop.global_position)


## Le da un arma que no tenía; si no le entraba, la que cede queda en [param at].
func _hold(player: Player, weapon: int, magazine: int, reserve: int, at: Vector2) -> void:
	var place := Bolso.free_place(player.carried, int(Tuning.weapon_slots))
	if place < 0:
		place = _spent_place(player) if player.name.to_int() < 0 else player.swap_place()
		var old := Bolso.at(player.carried, place)
		var state := player.weapon.state
		_put_down(0, old, state.magazines[old], state.reserves[old], at)
	player.put_weapon(weapon, place, magazine, reserve)


## En qué lugar lleva un arma sin una bala, o -1.
func _spent_place(player: Player) -> int:
	var state := player.weapon.state
	for weapon in Bolso.weapons(player.carried):
		if not Weapons.get_def(weapon)["melee"] and state.magazines[weapon] + state.reserves[weapon] <= 0:
			return Bolso.find(player.carried, weapon)

	return -1


## Los bots levantan lo que pisan si les entra, o si es para reemplazar una vacía.
func _bots_pick() -> void:
	if _drops.is_empty() and _prizes.is_empty():
		return
	for player in _looters():
		if player.name.to_int() > 0 or not (
			player.has_room(-1) or _spent_place(player) >= 0
		):
			continue
		for thing in _pickables():
			var weapon := weapon_in(thing)
			var loaded: bool = thing is Premio or thing.magazine + thing.reserve > 0
			if loaded and not Weapons.get_def(weapon)["melee"] and _can_pick(player, thing, 0.0):
				pick_up(player, thing)
				break


# ---------------------------------------------------------------------------

## Le cuenta al jugador de esta máquina qué le tocó.
func tell(weapon: int, fresh: bool, bullets: int) -> void:
	var name := _weapon_name(weapon)
	if fresh:
		notice.emit(name, GOOD)
	elif bullets > 0:
		var what := "COMBUSTIBLE" if Weapons.get_def(weapon)["flame_radius"] > 0.0 else "BALAS"
		notice.emit("+%d %s  %s" % [bullets, what, name], MORE)
	else:
		notice.emit("%s: YA LA TENÍAS" % name, MORE)


static func _weapon_name(weapon: int) -> String:
	return String(Weapons.get_def(weapon)["name"]).to_upper()


## Todo como al empezar. Corre en cada máquina con el cambio de fase, no viaja.
func clear_all() -> void:
	for id: int in _drops.keys():
		_forget_drop(id)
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
	# Todos, también los que están: puede tocarles la otra arma. El que ya volvió viaja con
	# su plazo vencido y reaparece solo en el tick siguiente.
	for i in _prizes.size():
		_take_prize.rpc_id(peer, i, _prizes[i].renews, _prizes[i].turn, false)
	for id: int in _kits:
		_add_kit.rpc_id(peer, id, _kits[id].position)
	for id: int in _drops:
		var drop: ArmaCaida = _drops[id]
		_spawn_drop.rpc_id(
			peer, id, drop.victim, drop.weapon, drop.magazine, drop.reserve, drop.position, drop.born
		)
	for node in _players():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			player.weapon.push_inventory(peer)


func _players() -> Array[Node]:
	return get_parent().get_node("Players").get_children()


func _player(id: int) -> Player:
	return get_parent().get_node("Players").get_node_or_null(NodePath(str(id))) as Player
