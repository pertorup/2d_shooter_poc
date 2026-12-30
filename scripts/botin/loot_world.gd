extends Node2D
## Los cofres del mapa y las armas que quedan en el piso al morir.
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

## Arma caída de cada muerto, por id de su dueño. Uno muere con una sola en la mano.
var _drops: Dictionary = {}


func _ready() -> void:
	# Al nivel se lo busca por nodo: los hijos se preparan antes que el padre, y
	# `Game.level` todavía no existe.
	var level := get_parent().get_node("Level")
	for at: Vector2 in level.chest_points():
		var chest := Cofre.new()
		chest.name = "Cofre%d" % _chests.size()
		chest.position = at
		_chests.append(chest)
		add_child(chest)

	NetworkTime.on_tick.connect(_on_tick)


func chests() -> Array[Cofre]:
	return _chests


## El cofre cerrado al que llega alguien parado en [param at], o null.
func chest_at(at: Vector2) -> Cofre:
	for chest in _chests:
		if chest.closed and chest.reach_rect().has_point(at):
			return chest

	return null


## El cofre cerrado más cercano a la misma altura. Lo usan los bots para ir a buscarlo.
func chest_nearby(at: Vector2, reach: float) -> Cofre:
	var best: Cofre = null
	var closest := reach
	for chest in _chests:
		var away := chest.global_position - at
		if chest.closed and absf(away.x) < closest and away.y > -10.0 and away.y < 50.0:
			closest = absf(away.x)
			best = chest

	return best


static func ticks_to_open() -> int:
	return maxi(1, NetworkTime.seconds_to_ticks(Tuning.chest_open_seconds))


func _on_tick(_delta: float, tick: int) -> void:
	var live: bool = get_parent().match_flow.is_live()
	for chest in _chests:
		chest.renew(tick)

	for node in _players():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion():
			_channel(player, live, tick)

	if live and multiplayer.is_server() and not _drops.is_empty():
		_collect_drops(tick)


## Un tick de mantener la tecla. Soltarla, disparar, alejarse o morir empieza de cero.
func _channel(player: Player, live: bool, tick: int) -> void:
	var chest: Cofre = null
	if live and player.input.interact and not player.input.shoot and not player.dead:
		chest = chest_at(player.position)

	if chest == null:
		player.opening = null
		player.opening_ticks = 0
		return

	if player.opening != chest:
		player.opening = chest
		player.opening_ticks = 0

	var needed := ticks_to_open()
	player.opening_ticks = mini(needed, player.opening_ticks + 1)
	if player.opening_ticks < needed or not multiplayer.is_server():
		return

	var weapon := Weapons.roll_chest(player.owned, randf())
	var renews := tick + maxi(1, NetworkTime.seconds_to_ticks(Tuning.chest_respawn_seconds))
	_open_chest.rpc(_chests.find(chest), weapon, renews)
	if weapon >= 0:
		player.receive_weapon(weapon)


@rpc("authority", "call_local", "reliable")
func _open_chest(index: int, weapon: int, renews: int) -> void:
	if index < 0 or index >= _chests.size():
		return

	_chests[index].open(weapon, renews)
	# Al que entra tarde le llegan juntos los que ya estaban abiertos: sin sonido.
	if weapon >= 0:
		AUDIO.play(self, _chests[index].global_position, AUDIO.LOOT, &"abrir")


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
	for chest in _chests:
		chest.close()


## Pone al día a quien entra con la partida empezada: los avisos ya pasaron.
func push_to_peer(peer: int) -> void:
	for i in _chests.size():
		if not _chests[i].closed:
			_open_chest.rpc_id(peer, i, -1, _chests[i].renews)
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
