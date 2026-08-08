extends NetworkWeapon2D
class_name Weapon
## Arma del jugador, montada sobre NetworkWeapon2D.
##
## Flujo de un disparo: el cliente crea la bala al instante (para no esperar el
## ida y vuelta) y le pide permiso al servidor. El servidor revisa quién dispara,
## la cadencia y desde dónde sale; si cierra, la acepta y la replica a todos. Si
## no, la rechaza y la bala del cliente desaparece.

const BULLET_SCENE: PackedScene = preload("res://scenes/bullet.tscn")

## La cadencia vive en el autoload Tuning (ticks entre disparos; a 60 Hz, 12
## ticks son 5 balas por segundo).

## Distancia desde el centro del jugador a la que nace la bala, para que no
## salga adentro de su propio cuerpo.
# La distancia del caño la define cada arma en el catálogo: un rifle es más
# largo que una pistola y la bala tiene que nacer más lejos del cuerpo.

## Compensación de lag. Se puede apagar para comparar el efecto.
@export var lag_compensation: bool = true

## Techo de rebobinado. Es hasta qué ping el servidor está dispuesto a darle la
## razón al tirador; más allá, el jugador con lag tiene que liderar el tiro. Sin
## este límite, alguien con ping altísimo podría matar gente que ya se movió
## hace rato.
const MAX_COMPENSATION_TICKS: int = 30

var _last_fire_tick: int = -1000

@onready var _player: Player = get_parent()


func _ready() -> void:
	# El cliente predice y el servidor corrige, así que la posición desde donde
	# dice disparar nunca coincide exacto: el margen tiene que cubrir el
	# adelanto de la predicción sin permitir disparar desde la otra punta.
	distance_threshold = 64.0

	if OS.get_cmdline_user_args().has("--no-lag-comp"):
		lag_compensation = false


## Deja el tick del disparo escrito **antes** de que netfox llame a `_spawn()`.
##
## netfox hace `_spawn()` primero y recién después `_fired_tick = tick`, así que
## adentro de `_spawn()` `get_fired_tick()` todavía devuelve el tick del disparo
## **anterior**. Los otros dos caminos que llegan a `_spawn()` —el pedido que
## recibe el servidor y la aceptación que reciben los demás peers— sí lo dejan
## puesto antes, así que el desfase lo sufría únicamente la bala local del que
## dispara.
##
## Medido con la pistola: 12 ticks de desfase, que es exactamente su cadencia. O
## sea que cada bala salía con el apuntado de la anterior, 200 ms viejo. El
## primer disparo de la partida daba -1 y caía en el aim actual, que es correcto
## de casualidad — por eso un tiro suelto se veía bien y una ráfaga no.
##
## El síntoma era la bala doblando en el aire: salía con el ángulo viejo y, un
## RTT después, `_reconcile()` de netfox la encimaba sobre la del servidor, que
## sí tenía el ángulo bueno. Local no se notaba porque ahí ese RTT es cero.
func fire() -> Node2D:
	if not can_fire():
		return null

	_weapon._fired_tick = NetworkTime.tick
	return super()


## Solo el dueño del personaje puede disparar con esta arma.
func _can_peer_use(peer_id: int) -> bool:
	return peer_id == _player.input.get_multiplayer_authority()


## Qué se valida de un disparo que llega del cliente, y qué no.
##
## Lo que trae netfox compara el origen que declara el cliente contra el que
## calcula el servidor, y descarta el disparo si difieren más que
## distance_threshold. El problema es que ese origen es
## posición + dirección * muzzle_offset: cuando el apuntado del cliente y el del
## servidor no coinciden en el tick del disparo —justo lo que pasa cuando se
## pierde un input— los dos orígenes quedan separados hasta **dos veces** el
## largo del caño. Con el rifle son 84 px contra un umbral de 64, así que un giro
## brusco al disparar garantizaba perder el tiro.
##
## Y perderlo es literal: el servidor libera su bala y le manda decline al
## cliente, así que el disparo no ocurre en ninguna máquina. Medido con bots
## erráticos y 10% de pérdida, se descartaba casi la mitad de los tiros.
##
## Lo que hay que validar es que el tirador esté donde dice estar. El ángulo no
## es explotable —ya podés apuntar a donde quieras— pero la posición sí: sin este
## chequeo, un cliente modificado dispararía desde la otra punta del mapa.
##
## Se compara contra dónde estaba el jugador **en el tick del disparo**, no dónde
## está ahora: el pedido tarda un viaje en llegar y para entonces ya se movió.
func _is_reconcilable(_projectile: Node2D, request_data: Dictionary, _local_data: Dictionary) -> bool:
	var claimed: Vector2 = (request_data["global_transform"] as Transform2D).origin
	var was_at := _player.position_at_tick(get_fired_tick())
	var barrel := float(_player.weapon_def()["muzzle_offset"])

	return claimed.distance_to(was_at) <= barrel + distance_threshold


func _can_fire() -> bool:
	return NetworkTime.tick - _last_fire_tick >= int(_player.weapon_def()["cooldown_ticks"])


func _spawn() -> Node2D:
	var def := _player.weapon_def()

	var bullet: Bullet = BULLET_SCENE.instantiate()
	bullet.shooter = _player
	bullet.compensation_tick = _resolve_compensation_tick()

	# Se copian al proyectil en vez de consultarlas después: si el tirador cambia
	# de arma mientras la bala vuela, la bala tiene que seguir valiendo lo que
	# valía el arma con la que salió.
	bullet.damage = int(def["damage"])
	bullet.speed = def["bullet_speed"]
	bullet.max_range = def["bullet_range"]

	# La dirección sale del historial del tick en que se apretó, no del aim
	# actual: el servidor resuelve este disparo varios ticks más tarde, y para
	# entonces el tirador ya cambió de dirección. Sin esto, un giro rápido justo al
	# disparar hace que servidor y cliente manden la bala a lados distintos, y
	# la reconciliación la rechaza.
	var angle := _player.aim_at_tick(get_fired_tick()).angle()
	var direction := Vector2.RIGHT.rotated(angle)
	bullet.global_rotation = angle

	# El origen queda en la posición actual del arma, no en la histórica: se
	# probó sacarlo de position_at_tick() y los rechazos subieron de 2 a 65 por
	# corrida. distance_threshold ya está para tolerar esta diferencia.
	bullet.global_position = _muzzle_origin(direction, float(def["muzzle_offset"]))

	# La bala nace en la posición simulada —es la que vale para resolver
	# impactos— pero se **dibuja** con el mismo desfasaje que el tirador, así
	# sale del caño que el jugador está viendo y no de uno que está en otro lado.
	# Converge sola a su trayectoria real en los mismos ~200 ms.
	bullet.visual_offset = _player.visual_offset()

	_projectiles().add_child(bullet)
	return bullet


## Dónde nace la bala, sin dejar que el caño la meta del otro lado de una pared.
##
## El caño es largo (34 px la pistola, 42 el rifle) y el cuerpo mide 24 de centro
## a pies, así que apuntando hacia abajo parado sobre una plataforma la bala
## nacía **adentro** de la plataforma, o incluso del otro lado. Nacer adentro ya
## está cubierto por `hit_from_inside` en bullet.gd; esto además evita que se
## dibuje un instante donde no corresponde y que nazca directamente pasada la
## pared, que ningún rayo posterior podría corregir.
##
## El escenario es estático, así que cliente y servidor recortan igual. Y recorta
## siempre hacia el tirador, o sea que el origen queda más cerca de él: el
## chequeo antitrampa de `_is_reconcilable` es un techo, nunca lo puede violar.
func _muzzle_origin(direction: Vector2, barrel: float) -> Vector2:
	var from := global_position
	var to := from + direction * barrel

	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	# Solo el escenario: el tirador está en la capa 2 y no tiene que frenar su
	# propio caño.
	query.collision_mask = Bullet.WORLD_LAYER

	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return to

	# Un pelo antes de la pared, para que el rayo del tick siguiente la vea
	# entrar y la resuelva como el impacto que es.
	return (hit["position"] as Vector2) - direction * 0.5


## Tick del mundo contra el que el servidor va a resolver esta bala.
##
## Un cliente ve a los demás con retraso: cuando apunta, le está apuntando a
## dónde estaban cuando salió ese estado del servidor. Encima, su pedido de
## disparo tarda otro viaje en llegar. Entre las dos cosas se va un RTT
## completo, y eso es lo que hay que rebobinar para que el disparo valga por lo
## que el tirador vio y no por lo que ya pasó.
##
## El RTT lo mide ENet del lado del servidor, así que el cliente no puede
## inflarlo para que le compensen de más.
func _resolve_compensation_tick() -> int:
	if not multiplayer.is_server():
		return NetworkTime.tick

	var shooter_peer := _player.input.get_multiplayer_authority()
	if not lag_compensation or shooter_peer == multiplayer.get_unique_id():
		return NetworkTime.tick

	return NetworkTime.tick - _view_lag_ticks(shooter_peer)


func _view_lag_ticks(peer_id: int) -> int:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return 0

	var peer := enet.get_peer(peer_id)
	if peer == null:
		return 0

	var rtt_seconds: float = peer.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME) / 1000.0
	return clampi(NetworkTime.seconds_to_ticks(rtt_seconds), 0, MAX_COMPENSATION_TICKS)


func _after_fire(projectile: Node2D) -> void:
	# El tick en que se disparó, no el actual. En el servidor son cosas
	# distintas: el pedido tarda un viaje en llegar, así que arrancar el
	# enfriamiento al recibirlo se lo corre un RTT entero y el tirador termina
	# con menos cadencia real cuanto peor sea su ping. En el cliente coinciden.
	_last_fire_tick = get_fired_tick()

	# La bala nace en el pasado: en el tick del tirador si somos un peer que la
	# recibe replicada, o en el tick rebobinado si somos el servidor
	# compensando. Se la adelanta hasta el presente resolviendo cada tick
	# intermedio, así un impacto que ocurrió en ese hueco no se pierde.
	var start_tick: int = projectile.compensation_tick if multiplayer.is_server() else get_fired_tick()

	for tick in range(start_tick, NetworkTime.tick):
		if projectile.is_queued_for_deletion():
			break
		projectile.simulate_tick(NetworkTime.ticktime, tick)


func _projectiles() -> Node:
	return get_tree().current_scene.get_node("Projectiles")
