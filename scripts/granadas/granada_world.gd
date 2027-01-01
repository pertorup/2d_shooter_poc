extends Node2D
## Las granadas de la partida: apuntarlas, tirarlas y que exploten.
##
## Con la tecla apretada se ve por dónde va a ir, y sale al soltarla.
##
## [b]El que la tira la ve salir en el acto; que exista lo decide el servidor.[/b] Viaja el
## lanzamiento, una sola vez, y cada máquina simula el recorrido: ver vuelo.gd. La del que
## tiró arranca antes de la respuesta y se queda con el número que le den, o se borra si se
## la rechazan. Cuándo y dónde explota, y a quién le pega, es solo del servidor.

const Granada := preload("res://scripts/granadas/granada.gd")
const Tipos := preload("res://scripts/granadas/tipos.gd")
const Vuelo := preload("res://scripts/granadas/vuelo.gd")
const Blast := preload("res://scripts/blast.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")
const AUDIO := preload("res://scripts/weapon_audio.gd")

## Una que se rompe al tocar algo no tiene mecha: esto es por si nunca toca nada.
const MAX_FLIGHT: float = 6.0

## A cuánto del que la tira no se la hace explotar un bot.
const TOO_CLOSE: float = 200.0

## Lo mínimo entre una y otra, y cuánto se le perdona al que llega apretado por la red.
const COOLDOWN_TICKS: int = 30
const COOLDOWN_GRACE: int = 6

## Cuánto del vuelo se le adelanta a una que llegó tarde. Más que esto y saldría de la nada
## en el medio del aire.
const MAX_LATE: int = 20
const MAX_EARLY: int = 6

## A qué distancia del cuerpo sale, y cuánto puede diferir de donde lo tiene el servidor.
const HAND: float = 20.0
const HAND_SLACK: float = 100.0

## Cuánto dura el movimiento del brazo.
const THROW_SECONDS: float = 0.2

var _live: Dictionary = {}
var _serial: int = 0

## Las que tiró el jugador de esta máquina y el servidor todavía no contestó: tick -> nodo.
var _waiting: Dictionary = {}

var _guide_points := PackedVector2Array()
var _guide_fire := PackedVector3Array()
var _guide_kind: int = Tipos.FRAG


func _ready() -> void:
	z_index = 7
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = plain
	NetworkTime.on_tick.connect(_on_tick)


func all() -> Array:
	return _live.values() + _waiting.values()


## Cuántas le quedan a [param player] de un tipo, descontando las que todavía no confirmó el
## servidor.
func left_of(player: Player, kind: int) -> int:
	var sent := 0
	if player.is_local_player():
		for grenade: Granada in _waiting.values():
			sent += 1 if grenade.kind == kind else 0
	return maxi(0, Tipos.count(player.grenade_bag, kind) - sent)


## Cuál tira ahora: la elegida, o la que tenga si de esa no le quedan.
func picked(player: Player) -> int:
	for i in Tipos.ALL.size():
		var kind := (player.grenade_pick + i) % Tipos.ALL.size()
		if left_of(player, kind) > 0:
			return kind

	return player.grenade_pick


## Pasa a la que sigue, entre las que tiene.
func rotate_pick(player: Player) -> void:
	player.grenade_pick = (picked(player) + 1) % Tipos.ALL.size()
	player.grenade_pick = picked(player)


func _process(_delta: float) -> void:
	if not multiplayer.has_multiplayer_peer() or Controls.paused:
		return
	var player := _player(multiplayer.get_unique_id())
	if player != null and Input.is_action_just_pressed("grenade_next"):
		rotate_pick(player)


func _can_throw(player: Player, tick: int) -> bool:
	return (
		not player.dead and not player.is_healing()
		and tick >= player.grenade_ready_at and left_of(player, picked(player)) > 0
	)


func _on_tick(_delta: float, tick: int) -> void:
	for node in _players():
		var player := node as Player
		if player != null and not player.is_queued_for_deletion() and player.input.is_multiplayer_authority():
			_hold(player, tick)

	var space := get_world_2d().direct_space_state
	for grenade: Granada in all():
		grenade.advance(tick, space)
	if multiplayer.is_server():
		for id: int in _live.keys():
			if _live.has(id) and (tick >= _live[id].ends or _live[id].broken):
				_explode(id)


## Apretar apunta, soltar tira. Morir, curarse o pausar en el medio la guarda.
func _hold(player: Player, tick: int) -> void:
	var able := _can_throw(player, tick)
	if player.input.grenade:
		player.aiming_grenade = able
	elif player.aiming_grenade:
		player.aiming_grenade = false
		if able:
			_throw(player, tick)

	if player.is_local_player():
		_show_path(player)


## De dónde sale: de la mano, o del cuerpo si la mano quedó adentro de una pared.
func _hand(player: Player) -> Vector2:
	var body: Vector2 = player.position + Vector2(0.0, player.weapon.position.y)
	var out: Vector2 = body + player.input.aim * HAND
	return out if _clear(body, out) else body


func _throw(player: Player, tick: int) -> void:
	player.grenade_ready_at = tick + COOLDOWN_TICKS
	var at := _hand(player)
	var aim := player.input.aim.normalized()
	var kind := picked(player)
	if multiplayer.is_server():
		_launch(player, tick, at, aim, kind)
		return

	_waiting[tick] = _make(player.name.to_int(), at, aim * Tuning.grenade_speed, tick, tick + _fuse(kind), kind)
	_throw_show(player)
	_request_throw.rpc_id(1, tick, at, aim, kind)


@rpc("any_peer", "call_remote", "reliable")
func _request_throw(tick: int, at: Vector2, aim: Vector2, kind: int) -> void:
	if not multiplayer.is_server():
		return

	var sender := multiplayer.get_remote_sender_id()
	var player := _player(sender)
	var valid := (
		player != null and not player.dead
		and kind >= 0 and kind < Tipos.ALL.size() and Tipos.count(player.grenade_bag, kind) > 0
		and not player.was_healing_at(tick)
		and tick >= player.grenade_ready_at - COOLDOWN_GRACE
		and absi(tick - NetworkTime.tick) < NetworkTime.tickrate
		and at.is_finite() and aim.is_finite() and not aim.is_zero_approx()
	)
	if valid:
		var body := player.position_at_tick(tick)
		valid = at.distance_to(body) <= HAND + HAND_SLACK and _clear(body, at)
	if not valid:
		_reject.rpc_id(sender, tick)
		return

	player.grenade_ready_at = maxi(tick, NetworkTime.tick - MAX_LATE) + COOLDOWN_TICKS
	_launch(player, tick, at, aim.normalized(), kind)


func _launch(player: Player, sent: int, at: Vector2, aim: Vector2, kind: int) -> void:
	player.grenade_bag = Tipos.add(player.grenade_bag, kind, -1)
	_serial += 1
	var born := clampi(sent, NetworkTime.tick - MAX_LATE, NetworkTime.tick + MAX_EARLY)
	_spawn.rpc(
		_serial, player.name.to_int(), sent, at, aim * Tuning.grenade_speed, born, born + _fuse(kind), kind
	)


static func _fuse(kind: int) -> int:
	return maxi(1, NetworkTime.seconds_to_ticks(MAX_FLIGHT if kind == Tipos.MOLOTOV else Tuning.grenade_fuse))


@rpc("authority", "call_local", "reliable")
func _spawn(
	id: int, who: int, sent: int, at: Vector2, speed: Vector2, born: int, ends: int, kind: int
) -> void:
	_forget(id)
	if who == multiplayer.get_unique_id() and _waiting.has(sent):
		var mine: Granada = _waiting[sent]
		_waiting.erase(sent)
		# La misma que ya se estaba viendo, salvo que haya llegado tan tarde que el servidor
		# la haya hecho arrancar después.
		if sent == born:
			mine.ends = ends
			_live[id] = mine
			return
		mine.queue_free()
	elif sent >= 0:
		var player := _player(who)
		if player != null:
			_throw_show(player)

	_live[id] = _make(who, at, speed, born, ends, kind)


@rpc("authority", "call_remote", "reliable")
func _reject(sent: int) -> void:
	if _waiting.has(sent):
		_waiting[sent].queue_free()
		_waiting.erase(sent)


func _make(who: int, at: Vector2, speed: Vector2, born: int, ends: int, kind: int) -> Granada:
	var grenade := Granada.new()
	grenade.who = who
	grenade.kind = kind
	if kind == Tipos.MOLOTOV and multiplayer.is_server():
		grenade.strikes = _strikes
	grenade.vuelo = Vuelo.new(at, speed)
	grenade.tick = born
	grenade.ends = ends
	add_child(grenade)
	return grenade


func _throw_show(player: Player) -> void:
	if not Presentation.enabled():
		return
	player.show_throw(THROW_SECONDS)
	AUDIO.play(self, player.global_position, AUDIO.LOOT, &"granada_tirar")


## Si una que se rompe le da a alguien por el camino. Lo prende en el acto.
func _strikes(grenade: Granada, from: Vector2, to: Vector2) -> bool:
	for node in _players():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion() or player.name.to_int() == grenade.who:
			continue
		var rect := player.hitbox_at_tick(NetworkTime.tick)
		if rect.has_point(from) or Bullet._segment_rect_entry(from, to, rect) >= 0.0:
			get_parent().fuego.touch(player, grenade.who)
			return true

	return false


func _explode(id: int) -> void:
	var grenade: Granada = _live[id]
	if grenade.kind == Tipos.MOLOTOV:
		_boom.rpc(id)
		get_parent().fuego.light(grenade.vuelo.at, grenade.broke_on, grenade.who)
	else:
		_blast(id)


## Le pega también al que la tiró, igual que un tacho. Lo que está atrás de una pared o de
## un piso se salva: por eso se tira adentro del escondite y no contra él.
func _blast(id: int) -> void:
	var grenade: Granada = _live[id]
	var at := grenade.vuelo.at
	var radius: float = Tuning.grenade_radius
	var damage := roundi(Tuning.grenade_damage)
	# Sin tipo de dueño: puede haberse ido.
	var shooter := _player(grenade.who)
	_boom.rpc(id)
	get_parent().play_explosion.rpc(at, radius)
	get_parent().tachos.blast(at, radius, damage, shooter)

	for node in _players():
		var player := node as Player
		if player == null or player.dead or player.is_queued_for_deletion():
			continue
		var rect := player.hitbox_at_tick(NetworkTime.tick)
		var dealt := Blast.damage_at(Blast.distance_to_rect(at, rect), radius, damage)
		if dealt > 0 and _reaches(at, rect):
			player.take_damage(dealt, shooter, false, {
				"kind": Muerte.EXPLOSION, "direction": at.direction_to(player.position),
			})


## Alcanza con que asome la cabeza, el pecho o los pies.
func _reaches(at: Vector2, rect: Rect2) -> bool:
	var middle := rect.get_center()
	for y: float in [middle.y, rect.position.y + 4.0, rect.end.y - 4.0]:
		if _clear(at, Vector2(middle.x, y)):
			return true

	return false


func _clear(from: Vector2, to: Vector2) -> bool:
	return get_world_2d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters2D.create(from, to, Surface.WORLD_LAYER)
	).is_empty()


@rpc("authority", "call_local", "reliable")
func _boom(id: int) -> void:
	_forget(id)


func _forget(id: int) -> void:
	if _live.has(id):
		_live[id].queue_free()
		_live.erase(id)


## Todo como al empezar. Corre en cada máquina con el cambio de fase, no viaja.
func clear_all() -> void:
	for grenade: Granada in all():
		grenade.queue_free()
	_live.clear()
	_waiting.clear()
	_guide_points.clear()
	_guide_fire.clear()
	queue_redraw()


## Pone al día a quien entra con la partida empezada.
func push_to_peer(peer: int) -> void:
	for id: int in _live:
		var grenade: Granada = _live[id]
		_spawn.rpc_id(
			peer, id, grenade.who, -1, grenade.vuelo.at, grenade.vuelo.speed, grenade.tick,
			grenade.ends, grenade.kind
		)


# ---------------------------------------------------------------------------
# Apuntar
# ---------------------------------------------------------------------------

## Maneras de tirarle a algo: por abajo o por arriba, y a donde está o un poco antes, por lo
## que rueda después de picar.
const LOBS: Array[Vector2] = [Vector2(-1, 1.0), Vector2(1, 1.0), Vector2(-1, 0.75), Vector2(1, 0.75)]


## Hacia dónde tirarla para que termine cerca de [param target] con la manera [param option]
## de [constant LOBS], o cero si así no llega. La usan los bots.
##
## Simula el vuelo entero, con rebotes. Se prueba de a una por tick y no las cuatro juntas:
## en el servidor chico, eso solo se comería un tick.
func solve(player: Player, target: Vector2, option: int, kind: int = Tipos.FRAG) -> Vector2:
	var from := player.position
	var lob := LOBS[option]
	var launch: float = Tuning.grenade_speed
	var away := Vector2((target.x - from.x) * lob.y, from.y - target.y)
	var square := launch * launch
	var under: float = square * square - Tuning.gravity * (
		Tuning.gravity * away.x * away.x + 2.0 * away.y * square
	)
	if under < 0.0 or is_zero_approx(away.x):
		return Vector2.ZERO

	var rise := (square + lob.x * sqrt(under)) / (Tuning.gravity * absf(away.x))
	var aim := Vector2(signf(away.x), -rise).normalized()
	var vuelo := Vuelo.new(from + aim * HAND, aim * launch)
	var space := get_world_2d().direct_space_state
	if kind == Tipos.MOLOTOV:
		var body := Rect2(target - Vector2(16, 24), Vector2(32, 48))
		for i in _fuse(kind):
			vuelo.step(space, NetworkTime.ticktime)
			if vuelo.normal != Vector2.ZERO or body.has_point(vuelo.at):
				break
		var gap := (vuelo.at - target).abs()
		var hits := gap.x < Tuning.fire_width * 0.4 and gap.y < 50.0 and vuelo.at.distance_to(from) > TOO_CLOSE
		return aim if hits else Vector2.ZERO

	for i in _fuse(kind):
		vuelo.step(space, NetworkTime.ticktime)

	var lands := (
		vuelo.at.distance_to(target) < Tuning.grenade_radius * 0.55
		and vuelo.at.distance_to(from) > Tuning.grenade_radius
	)
	return aim if lands else Vector2.ZERO


func _show_path(player: Player) -> void:
	if not Presentation.enabled() or (not player.aiming_grenade and _guide_points.is_empty()):
		return

	_guide_points.clear()
	_guide_fire.clear()
	if player.aiming_grenade:
		_guide_kind = picked(player)
		var space := get_world_2d().direct_space_state
		var vuelo := Vuelo.new(_hand(player), player.input.aim.normalized() * Tuning.grenade_speed)
		for i in _fuse(_guide_kind):
			vuelo.step(space, NetworkTime.ticktime)
			_guide_points.append(vuelo.at)
			if _guide_kind == Tipos.MOLOTOV and vuelo.normal != Vector2.ZERO:
				_guide_fire = get_parent().fuego.spread(vuelo.at, vuelo.normal)
				break
	queue_redraw()


## Puntos cada tanto, y al final hasta dónde va a hacer daño: el radio, o lo que va a arder.
const DOT_EVERY: int = 4

func _draw() -> void:
	var count := _guide_points.size()
	if count == 0:
		return
	var color: Color = Tipos.ALL[_guide_kind]["color"]
	for i in range(DOT_EVERY, count, DOT_EVERY):
		var fade := lerpf(0.9, 0.3, float(i) / count)
		var at := _guide_points[i].snapped(Vector2(2, 2))
		draw_rect(Rect2(at - Vector2(4, 4), Vector2(8, 8)), Color(0, 0, 0, fade * 0.5))
		draw_rect(Rect2(at - Vector2(3, 3), Vector2(6, 6)), Color(color, fade))
	var end := _guide_points[count - 1]
	draw_circle(end, 5.0, Color(color, 0.9))
	if _guide_kind == Tipos.FRAG:
		draw_arc(end, Tuning.grenade_radius, 0.0, TAU, 64, Color(color, 0.28), 2.0)
	for cell in _guide_fire:
		var lit := Rect2(cell.x - 8.0, cell.y - 6.0, 16.0, 6.0)
		if cell.z != 0.0:
			lit = Rect2(cell.x if cell.z > 0.0 else cell.x - 6.0, cell.y - 8.0, 6.0, 16.0)
		draw_rect(lit, Color(color, 0.5))


# ---------------------------------------------------------------------------

func _players() -> Array[Node]:
	return get_parent().get_node("Players").get_children()


func _player(id: int) -> Player:
	return get_parent().get_node("Players").get_node_or_null(NodePath(str(id))) as Player
